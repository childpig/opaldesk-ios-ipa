import Foundation
#if canImport(OpalDeskCore)
import OpalDeskCore
#endif
import SwiftUI
import UIKit

enum TouchControlMode: String, CaseIterable, Identifiable {
    case directTouch = "画面触控"
    case trackpad = "触控板"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .directTouch: return "hand.tap"
        case .trackpad: return "cursor.rays"
        }
    }
}

/// Maps an aspect-fitted video canvas into the remote Android display rectangle.
func aspectFittedRect(in viewSize: CGSize, videoWidth: Int, videoHeight: Int) -> CGRect {
    guard videoWidth > 0, videoHeight > 0,
          viewSize.width > 0, viewSize.height > 0 else {
        return CGRect(origin: .zero, size: viewSize)
    }
    let scale = min(viewSize.width / CGFloat(videoWidth), viewSize.height / CGFloat(videoHeight))
    let w = CGFloat(videoWidth) * scale
    let h = CGFloat(videoHeight) * scale
    return CGRect(
        x: (viewSize.width - w) / 2,
        y: (viewSize.height - h) / 2,
        width: w,
        height: h
    )
}

@MainActor
final class TouchInputUIView: UIView {
    var onTouchesBegan: ((Set<UITouch>) -> Void)?
    var onTouchesMoved: ((Set<UITouch>) -> Void)?
    var onTouchesEnded: ((Set<UITouch>, Set<UITouch>?) -> Void)?
    var onTouchesCancelled: ((Set<UITouch>, Set<UITouch>?) -> Void)?
    var onDetach: ((UIView) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isUserInteractionEnabled = true
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            onDetach?(self)
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        onTouchesBegan?(touches)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        onTouchesMoved?(touches)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        onTouchesEnded?(touches, event?.allTouches)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        onTouchesCancelled?(touches, event?.allTouches)
    }
}

struct TouchSurfaceView: UIViewRepresentable {
    let mode: TouchControlMode
    let controller: CastSessionController
    let remoteWidth: Int
    let remoteHeight: Int
    @Binding var cursorPosition: CGPoint
    var onInteraction: (() -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(
            mode: mode,
            controller: controller,
            remoteWidth: remoteWidth,
            remoteHeight: remoteHeight,
            cursorPosition: $cursorPosition
        )
    }

    func makeUIView(context: Context) -> TouchInputUIView {
        let view = TouchInputUIView(frame: .zero)
        view.onTouchesBegan = { touches in
            onInteraction?()
            context.coordinator.began(touches)
        }
        view.onTouchesMoved = context.coordinator.moved
        view.onTouchesEnded = context.coordinator.ended
        view.onTouchesCancelled = context.coordinator.cancelled
        let coordinator = context.coordinator
        view.onDetach = { [weak coordinator] view in
            coordinator?.detach(from: view)
        }
        return view
    }

    func updateUIView(_ uiView: TouchInputUIView, context: Context) {
        context.coordinator.prepareModeSwitch(from: uiView, to: mode)
        context.coordinator.remoteWidth = remoteWidth
        context.coordinator.remoteHeight = remoteHeight
    }

    @MainActor
    final class Coordinator {
        private struct ActivePointer {
            let pointerId: Int32
            var location: CGPoint
            var pressure: CGFloat
        }

        var mode: TouchControlMode
        var remoteWidth: Int
        var remoteHeight: Int
        private let controller: CastSessionController
        private let cursorPosition: Binding<CGPoint>

        /// Keyed by UITouch identity so hash collisions or reuse never corrupt pointer tracking.
        private var activePointers: [ObjectIdentifier: ActivePointer] = [:]
        private var lastTrackpadPoint: CGPoint?
        private var tapStartPoint: CGPoint?
        private var tapStartDate: Date?
        private var didDrag = false
        private var longPressFired = false

        init(
            mode: TouchControlMode,
            controller: CastSessionController,
            remoteWidth: Int,
            remoteHeight: Int,
            cursorPosition: Binding<CGPoint>
        ) {
            self.mode = mode
            self.controller = controller
            self.remoteWidth = remoteWidth
            self.remoteHeight = remoteHeight
            self.cursorPosition = cursorPosition
        }

        func resetTransientState() {
            activePointers.removeAll()
            lastTrackpadPoint = nil
            tapStartPoint = nil
            tapStartDate = nil
            didDrag = false
            longPressFired = false
        }

        func prepareModeSwitch(from view: UIView, to newMode: TouchControlMode) {
            guard mode != newMode else { return }
            // Cancel any in-flight contacts before switching protocols so the host never
            // keeps a stale pointer that would reject all subsequent touches.
            if mode == .directTouch && !activePointers.isEmpty {
                controller.sendTouch(action: .cancel, actionIndex: 0, pointers: orderedPointers(in: view))
            }
            resetTransientState()
            mode = newMode
        }

        func detach(from view: UIView) {
            if mode == .directTouch && !activePointers.isEmpty {
                controller.sendTouch(action: .cancel, actionIndex: 0, pointers: orderedPointers(in: view))
            }
            resetTransientState()
        }

        private func allocatePointerId() -> Int32 {
            let used = Set(activePointers.values.map { $0.pointerId })
            var candidate: Int32 = 0
            while used.contains(candidate) { candidate += 1 }
            return candidate
        }

        // MARK: - Touch lifecycle

        func began(_ touches: Set<UITouch>) {
            guard let view = touches.first?.view else { return }
            if mode == .directTouch {
                guard remoteWidth > 0, remoteHeight > 0 else { return }
                let sorted = touches.sorted { ObjectIdentifier($0) < ObjectIdentifier($1) }
                for touch in sorted {
                    let key = ObjectIdentifier(touch)
                    guard activePointers[key] == nil else { continue }
                    let id = allocatePointerId()
                    let location = touch.location(in: view)
                    activePointers[key] = ActivePointer(pointerId: id, location: location, pressure: touch.force)

                    // actionIndex is the index of the changed pointer in the sorted pointers array.
                    let pointers = orderedPointers(in: view)
                    guard let insertedIndex = pointers.firstIndex(where: { $0.pointerId == id }) else { continue }
                    if pointers.count == 1 {
                        controller.sendTouch(action: .down, actionIndex: 0, pointers: pointers)
                    } else {
                        controller.sendTouch(action: .pointerDown, actionIndex: UInt8(insertedIndex), pointers: pointers)
                    }
                }
            } else {
                if touches.count == 1, let touch = touches.first {
                    let point = touch.location(in: view)
                    if cursorPosition.wrappedValue.x < 0 || cursorPosition.wrappedValue.y < 0 {
                        let fitted = aspectFittedRect(in: view.bounds.size, videoWidth: remoteWidth, videoHeight: remoteHeight)
                        let nx = fitted.width > 0 ? clamp01((point.x - fitted.minX) / fitted.width) : 0.5
                        let ny = fitted.height > 0 ? clamp01((point.y - fitted.minY) / fitted.height) : 0.5
                        cursorPosition.wrappedValue = CGPoint(x: nx, y: ny)
                        controller.sendMouse(
                            action: .moveAbs,
                            x: Float(nx * CGFloat(remoteWidth)),
                            y: Float(ny * CGFloat(remoteHeight))
                        )
                    }
                    tapStartPoint = point
                    tapStartDate = Date()
                    lastTrackpadPoint = point
                    didDrag = false
                    longPressFired = false
                } else {
                    lastTrackpadPoint = nil
                    tapStartPoint = nil
                    didDrag = true
                }
            }
        }

        func moved(_ touches: Set<UITouch>) {
            guard let view = touches.first?.view else { return }
            if mode == .directTouch {
                var changed = false
                for touch in touches {
                    let key = ObjectIdentifier(touch)
                    guard activePointers[key] != nil else { continue }
                    activePointers[key]?.location = touch.location(in: view)
                    activePointers[key]?.pressure = touch.force
                    changed = true
                }
                guard changed else { return }
                let all = orderedPointers(in: view)
                guard !all.isEmpty else { return }
                controller.sendTouch(action: .move, actionIndex: 0, pointers: all)
                return
            }

            guard let touch = touches.first else { return }
            let point = touch.location(in: view)
            if let start = tapStartPoint,
               hypot(point.x - start.x, point.y - start.y) > 10 {
                didDrag = true
            }
            guard let previous = lastTrackpadPoint else {
                lastTrackpadPoint = point
                return
            }
            let dx = point.x - previous.x
            let dy = point.y - previous.y
            lastTrackpadPoint = point

            if cursorPosition.wrappedValue.x < 0 || cursorPosition.wrappedValue.y < 0 {
                let fitted = aspectFittedRect(in: view.bounds.size, videoWidth: remoteWidth, videoHeight: remoteHeight)
                cursorPosition.wrappedValue = CGPoint(
                    x: fitted.width > 0 ? clamp01((point.x - fitted.minX) / fitted.width) : 0.5,
                    y: fitted.height > 0 ? clamp01((point.y - fitted.minY) / fitted.height) : 0.5
                )
            }

            let cursorX = cursorPosition.wrappedValue.x * CGFloat(remoteWidth)
            let cursorY = cursorPosition.wrappedValue.y * CGFloat(remoteHeight)
            if touches.count >= 2 {
                controller.sendMouse(
                    action: .scroll,
                    x: Float(cursorX),
                    y: Float(cursorY),
                    hScroll: Float(-dx / 12.0),
                    vScroll: Float(-dy / 12.0)
                )
            } else {
                let sensitivity: CGFloat = 1.8
                let nx = clamp01(cursorPosition.wrappedValue.x + dx / max(1, view.bounds.width) * sensitivity)
                let ny = clamp01(cursorPosition.wrappedValue.y + dy / max(1, view.bounds.height) * sensitivity)
                cursorPosition.wrappedValue = CGPoint(x: nx, y: ny)
                controller.sendMouse(
                    action: .moveAbs,
                    x: Float(nx * CGFloat(remoteWidth)),
                    y: Float(ny * CGFloat(remoteHeight))
                )
            }
        }

        func ended(_ touches: Set<UITouch>, allTouches: Set<UITouch>?) {
            guard let view = touches.first?.view else { return }
            if mode == .directTouch {
                // Refresh coordinates of still-active pointers from the same event before emitting.
                if let all = allTouches {
                    for touch in all {
                        let key = ObjectIdentifier(touch)
                        guard activePointers[key] != nil else { continue }
                        activePointers[key]?.location = touch.location(in: view)
                        activePointers[key]?.pressure = touch.force
                    }
                }
                let sorted = touches.sorted { ObjectIdentifier($0) < ObjectIdentifier($1) }
                for touch in sorted {
                    let key = ObjectIdentifier(touch)
                    guard let entry = activePointers.removeValue(forKey: key) else { continue }
                    let endedPointer = makePointer(
                        id: entry.pointerId,
                        location: touch.location(in: view),
                        pressure: 0,
                        in: view
                    )
                    let before = (orderedPointers(in: view) + [endedPointer])
                        .sorted { $0.pointerId < $1.pointerId }
                    guard let removedIndex = before.firstIndex(where: { $0.pointerId == entry.pointerId }) else { continue }
                    if before.count == 1 {
                        controller.sendTouch(action: .up, actionIndex: 0, pointers: before)
                    } else {
                        controller.sendTouch(action: .pointerUp, actionIndex: UInt8(removedIndex), pointers: before)
                    }
                }
                return
            }

            guard touches.count == 1, !didDrag, let startDate = tapStartDate else {
                lastTrackpadPoint = nil
                tapStartPoint = nil
                return
            }
            let elapsed = Date().timeIntervalSince(startDate)
            let x = Float(cursorPosition.wrappedValue.x * CGFloat(remoteWidth))
            let y = Float(cursorPosition.wrappedValue.y * CGFloat(remoteHeight))
            if elapsed < 0.25 {
                controller.sendMouse(action: .buttonDown, x: x, y: y, buttons: .primary)
                controller.sendMouse(action: .buttonUp, x: x, y: y, buttons: .primary)
            } else if !longPressFired {
                controller.sendMouse(action: .buttonDown, x: x, y: y, buttons: .secondary)
                controller.sendMouse(action: .buttonUp, x: x, y: y, buttons: .secondary)
            }
            lastTrackpadPoint = nil
            tapStartPoint = nil
            tapStartDate = nil
            longPressFired = false
        }

        func cancelled(_ touches: Set<UITouch>, allTouches: Set<UITouch>?) {
            guard let view = touches.first?.view ?? allTouches?.first?.view else {
                resetTransientState()
                return
            }
            if mode == .directTouch {
                let pointers = orderedPointers(in: view)
                if !pointers.isEmpty {
                    controller.sendTouch(action: .cancel, actionIndex: 0, pointers: pointers)
                }
            }
            resetTransientState()
        }

        // MARK: - Helpers

        /// Always returns pointers sorted by pointerId, matching the host's actionIndex semantics.
        private func orderedPointers(in view: UIView) -> [TouchPointer] {
            activePointers.values.sorted { $0.pointerId < $1.pointerId }.map {
                makePointer(id: $0.pointerId, location: $0.location, pressure: $0.pressure, in: view)
            }
        }

        private func makePointer(id: Int32, location: CGPoint, pressure: CGFloat, in view: UIView) -> TouchPointer {
            let fitted = aspectFittedRect(in: view.bounds.size, videoWidth: remoteWidth, videoHeight: remoteHeight)
            let nx = fitted.width > 0 ? (location.x - fitted.minX) / fitted.width : 0.5
            let ny = fitted.height > 0 ? (location.y - fitted.minY) / fitted.height : 0.5
            return TouchPointer(
                pointerId: id,
                x: Float(clamp01(nx) * CGFloat(remoteWidth)),
                y: Float(clamp01(ny) * CGFloat(remoteHeight)),
                pressure: Float(pressure > 0 ? pressure : 1.0)
            )
        }

        private func clamp01(_ value: CGFloat) -> CGFloat {
            min(max(value, 0), 1)
        }
    }
}
