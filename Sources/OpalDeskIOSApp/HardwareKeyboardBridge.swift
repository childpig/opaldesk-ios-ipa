#if canImport(OpalDeskCore)
import OpalDeskCore
#endif
import SwiftUI
import UIKit

extension IOSModifierFlags {
    init(uiKeyModifierFlags flags: UIKeyModifierFlags) {
        var result: IOSModifierFlags = []
        if flags.contains(.shift) { result.insert(.shift) }
        if flags.contains(.control) { result.insert(.control) }
        if flags.contains(.alternate) { result.insert(.alternate) }
        if flags.contains(.command) { result.insert(.command) }
        if flags.contains(.alphaShift) { result.insert(.capsLock) }
        self = result
    }
}

/// Captures physical keyboard events from `UIPress`/`UIKey` on iPhone and iPad
/// and forwards translated `INPUT_KEY` frames to the remote Android desktop.
final class KeyboardResponderViewController: UIViewController {
    var onKeyEvent: ((_ action: OpalCastKeyAction, _ keyCode: Int32, _ metaState: Int32, _ repeatCount: Int32) -> Void)?
    var onUnmappedText: ((String) -> Void)?
    var mapCommandToCtrl: Bool = true
    var isForwardingEnabled: Bool = true

    private var pressedModifierUsages: Set<UInt16> = []
    private var activeRepeat: (usage: UInt16, keyCode: Int32, metaState: Int32)?
    private var repeatTimer: Timer?
    private var focusObserver: NSObjectProtocol?

    override var canBecomeFirstResponder: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.isOpaque = false
        focusObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.becomeFirstResponder()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopRepeat()
        pressedModifierUsages.removeAll()
    }

    deinit {
        repeatTimer?.invalidate()
        if let focusObserver {
            NotificationCenter.default.removeObserver(focusObserver)
        }
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard isForwardingEnabled else {
            super.pressesBegan(presses, with: event)
            return
        }
        for press in presses {
            guard let uiKey = press.key else { continue }
            let usage = UInt16(truncatingIfNeeded: uiKey.keyCode.rawValue)
            let flags = IOSModifierFlags(uiKeyModifierFlags: uiKey.modifierFlags)
            let isModifier = HIDKeyMapper.isModifierUsage(usage)
            if isModifier { pressedModifierUsages.insert(usage) }

            if HIDKeyMapper.isImeToggleShortcut(usage: usage, flags: flags) {
                super.pressesBegan([press], with: event)
                continue
            }

            guard let mapped = HIDKeyMapper.map(
                hidUsage: usage,
                flags: flags,
                pressedModifierUsages: pressedModifierUsages,
                mapCommandToCtrl: mapCommandToCtrl
            ) else {
                // Unmapped physical key (e.g. CJK IME or layout-specific symbol):
                // fall back to the INPUT_TEXT clipboard channel.
                let characters = uiKey.characters
                if !characters.isEmpty {
                    onUnmappedText?(characters)
                }
                continue
            }

            onKeyEvent?(.down, mapped.androidKeyCode, mapped.metaState, 0)
            if !isModifier {
                startRepeat(usage: usage, keyCode: mapped.androidKeyCode, metaState: mapped.metaState)
            }
        }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        handleRelease(presses, with: event)
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        handleRelease(presses, with: event)
    }

    private func handleRelease(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard isForwardingEnabled else {
            super.pressesEnded(presses, with: event)
            return
        }
        for press in presses {
            guard let uiKey = press.key else { continue }
            let usage = UInt16(truncatingIfNeeded: uiKey.keyCode.rawValue)
            let flags = IOSModifierFlags(uiKeyModifierFlags: uiKey.modifierFlags)
            if HIDKeyMapper.isModifierUsage(usage) {
                pressedModifierUsages.remove(usage)
            } else if activeRepeat?.usage == usage {
                stopRepeat()
            }
            guard let mapped = HIDKeyMapper.map(
                hidUsage: usage,
                flags: flags,
                pressedModifierUsages: pressedModifierUsages,
                mapCommandToCtrl: mapCommandToCtrl
            ) else { continue }
            onKeyEvent?(.up, mapped.androidKeyCode, mapped.metaState, 0)
        }
    }

    private func startRepeat(usage: UInt16, keyCode: Int32, metaState: Int32) {
        stopRepeat()
        activeRepeat = (usage, keyCode, metaState)
        var tick = 0
        repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.07, repeats: true) { [weak self] timer in
            guard let self, let active = self.activeRepeat, self.isForwardingEnabled else {
                timer.invalidate()
                return
            }
            tick += 1
            if tick < 7 { return } // ~0.49 s key-repeat delay
            self.onKeyEvent?(.down, active.keyCode, active.metaState, Int32(tick - 6))
        }
    }

    private func stopRepeat() {
        repeatTimer?.invalidate()
        repeatTimer = nil
        activeRepeat = nil
    }
}

struct HardwareKeyboardBridge: UIViewControllerRepresentable {
    let controller: CastSessionController
    let mapCommandToCtrl: Bool
    var isEnabled: Bool = true

    func makeUIViewController(context: Context) -> KeyboardResponderViewController {
        let vc = KeyboardResponderViewController()
        vc.mapCommandToCtrl = mapCommandToCtrl
        vc.isForwardingEnabled = isEnabled
        vc.onKeyEvent = { [weak controller] action, keyCode, metaState, repeatCount in
            controller?.sendKey(
                action: action,
                androidKeyCode: keyCode,
                metaState: metaState,
                repeatCount: repeatCount
            )
        }
        vc.onUnmappedText = { [weak controller] text in
            controller?.sendText(text)
        }
        return vc
    }

    func updateUIViewController(_ uiViewController: KeyboardResponderViewController, context: Context) {
        uiViewController.mapCommandToCtrl = mapCommandToCtrl
        uiViewController.isForwardingEnabled = isEnabled
        if isEnabled && !uiViewController.isFirstResponder {
            uiViewController.becomeFirstResponder()
        }
    }
}
