import Foundation
#if canImport(OpalDeskCore)
import OpalDeskCore
#endif
import SwiftUI
import UIKit

/// Owns one OpalCast desktop session: TLS transport, HELLO handshake,
/// VideoToolbox-backed display renderer, and uplink input frames.
@MainActor
final class CastSessionController: ObservableObject {
    @Published private(set) var state: OpalCastSessionState = .idle
    @Published private(set) var isAuthenticated = false
    @Published private(set) var authMessage = ""
    @Published private(set) var deviceState: DeviceStatePayload?
    @Published private(set) var metrics = VideoRendererMetrics()
    @Published private(set) var rttMs: Double = 0
    @Published private(set) var resolvedFingerprint = ""
    @Published private(set) var audioConfig: AudioConfigPayload?
    @Published private(set) var isAudioMuted = false
    @Published var statusMessage = ""

    let renderer: VideoDisplayRenderer
    let audioPlayer = AudioStreamPlayer()
    private let session: OpalCastSession
    private let endpoint: OpalCastEndpoint
    private let hello: HelloPayload
    private let trustStore: TrustStore
    private var helloSent = false
    private var textSeq: Int64 = 1

    var onAuthenticated: ((_ authToken: String, _ fingerprint: String) -> Void)?
    var onSessionEnded: (() -> Void)?

    var remoteWidth: Int {
        max(1, deviceState?.width ?? Int(metrics.width))
    }

    var remoteHeight: Int {
        max(1, deviceState?.height ?? Int(metrics.height))
    }

    var isConnected: Bool {
        if case .connected = state { return true }
        return false
    }

    init(
        endpoint: OpalCastEndpoint,
        hello: HelloPayload,
        trustStore: TrustStore
    ) {
        self.endpoint = endpoint
        self.hello = hello
        self.trustStore = trustStore
        self.session = OpalCastSession(trustStore: trustStore)
        self.renderer = VideoDisplayRenderer()
        self.resolvedFingerprint = Self.expectedFingerprint(from: endpoint)

        renderer.setCallbacks(
            onRequestIDR: { [weak self] in
                Task { @MainActor in self?.requestIDR() }
            },
            onMetricsUpdate: { [weak self] update in
                Task { @MainActor in self?.metrics = update }
            },
            onAv1DecodeFailed: { [weak self] in
                Task { @MainActor in
                    self?.statusMessage = "当前设备无法硬解 AV1，已请求主机切换 HEVC"
                    self?.send(.av1DecodeFailed())
                }
            }
        )
    }

    private static func expectedFingerprint(from endpoint: OpalCastEndpoint) -> String {
        if case let .tlsPinned(fp) = endpoint.security { return fp }
        return ""
    }

    func start() {
        statusMessage = "正在连接 \(hello.clientName)…"
        session.connect(to: endpoint, acceptsDesktopEnd: true) { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
    }

    func stop() {
        session.disconnect()
        renderer.reset(removingDisplayedImage: true)
        audioPlayer.stop()
        audioConfig = nil
    }

    private func handle(_ event: OpalCastSessionEvent) {
        switch event {
        case let .stateChanged(newState):
            state = newState
            switch newState {
            case .connected:
                statusMessage = "已建立安全连接，正在握手…"
                sendHelloIfNeeded()
            case let .reconnecting(attempt):
                statusMessage = "连接中断，第 \(attempt) 次重连…"
                isAuthenticated = false
                helloSent = false
                audioPlayer.stop()
                audioConfig = nil
            case let .failed(reason):
                statusMessage = reason
                isAuthenticated = false
                audioPlayer.stop()
                audioConfig = nil
            case .disconnected:
                isAuthenticated = false
                audioPlayer.stop()
                audioConfig = nil
                onSessionEnded?()
            default:
                break
            }

        case let .verifiedPeerFingerprint(fingerprint):
            resolvedFingerprint = fingerprint

        case let .frame(frame):
            handleFrame(frame)

        case let .rttUpdated(rtt):
            rttMs = rtt

        case let .error(error):
            statusMessage = error.localizedDescription
        }
    }

    private func sendHelloIfNeeded() {
        guard !helloSent else { return }
        helloSent = true
        do {
            send(try OpalCastFrame.hello(hello))
        } catch {
            statusMessage = "HELLO 编码失败：\(error.localizedDescription)"
        }
    }

    private func handleFrame(_ frame: OpalCastFrame) {
        switch frame.type {
        case .videoConfig:
            do {
                let config = try VideoConfigPayload.decode(from: frame.payload)
                renderer.configure(config)
                statusMessage = "视频已就绪 · \(config.codec.displayName) \(config.width)×\(config.height)"
            } catch {
                statusMessage = "VIDEO_CONFIG 解析失败：\(error.localizedDescription)"
            }

        case .videoFrame:
            let flags = OpalCastVideoFrameFlags(rawValue: frame.flags)
            renderer.enqueueFrame(
                payload: frame.payload,
                flags: flags,
                timestampUs: frame.timestampUs
            )

        case .audioConfig:
            do {
                let config = try AudioConfigPayload.decode(from: frame.payload)
                audioConfig = config
                audioPlayer.configure(config)
            } catch {
                statusMessage = "AUDIO_CONFIG 解析失败：\(error.localizedDescription)"
            }

        case .audioFrame:
            audioPlayer.enqueuePacket(frame.payload)

        case .deviceState:
            deviceState = try? DeviceStatePayload.decode(from: frame.payload)

        case .authResult:
            guard let result = try? AuthResultPayload.decode(from: frame.payload) else { return }
            if result.ok {
                isAuthenticated = true
                authMessage = result.message
                statusMessage = "已连接 \(result.deviceName.isEmpty ? hello.clientName : result.deviceName)"
                let fingerprint = resolvedFingerprint.isEmpty ? result.certFingerprint : resolvedFingerprint
                onAuthenticated?(result.authToken, fingerprint)
            } else {
                isAuthenticated = false
                authMessage = result.message.isEmpty ? "主机拒绝了本次连接" : result.message
                statusMessage = authMessage
                stop()
            }

        case .pong, .ping:
            break // handled by OpalCastSession transport

        default:
            break
        }
    }

    // MARK: - Uplink frames

    private func send(_ frame: OpalCastFrame, allowDropOnCongestion: Bool = false) {
        session.send(frame, allowDropOnCongestion: allowDropOnCongestion)
    }

    func requestIDR() {
        send(.requestIdr())
    }

    func sendTouch(
        action: OpalCastTouchAction,
        actionIndex: UInt8,
        pointers: [TouchPointer]
    ) {
        send(.inputTouch(InputTouchPayload(action: action, actionIndex: actionIndex, pointers: pointers)))
    }

    func sendMouse(
        action: OpalCastMouseAction,
        x: Float,
        y: Float,
        buttons: OpalCastMouseButtons = [],
        hScroll: Float = 0,
        vScroll: Float = 0
    ) {
        let payload = InputMousePayload(
            action: action,
            x: x,
            y: y,
            buttons: buttons,
            hScroll: hScroll,
            vScroll: vScroll
        )
        send(.inputMouse(payload), allowDropOnCongestion: action == .moveAbs)
    }

    func sendKey(
        action: OpalCastKeyAction,
        androidKeyCode: Int32,
        metaState: Int32 = 0,
        repeatCount: Int32 = 0
    ) {
        send(.inputKey(InputKeyPayload(
            action: action,
            androidKeyCode: androidKeyCode,
            metaState: metaState,
            repeatCount: repeatCount
        )))
    }

    func sendText(_ text: String) {
        guard !text.isEmpty else { return }
        let payload = InputTextPayload(mode: .commitTextPaste, seq: textSeq, text: text)
        textSeq &+= 1
        send(.inputText(payload))
    }

    func sendSystemAction(_ kind: OpalCastSystemActionKind, arg: Int32 = 0) {
        send(.systemAction(SystemActionPayload(action: kind, arg: arg)))
    }

    /// Local mute plus host-side capture toggle (`SYS_SET_AUDIO_ENABLED`) to save bandwidth.
    func setAudioMuted(_ muted: Bool) {
        isAudioMuted = muted
        audioPlayer.setMuted(muted)
        sendSystemAction(.setAudioEnabled, arg: muted ? 0 : 1)
    }

    func toggleAudioMuted() {
        setAudioMuted(!isAudioMuted)
    }

    func resize(width: Int, height: Int, dpi: Int, fps: Int, bitrateKbps: Int) {
        let evenWidth = UInt16(clamping: max(320, width - (width % 2)))
        let evenHeight = UInt16(clamping: max(320, height - (height % 2)))
        let payload = ResizeConfigPayload(
            width: evenWidth,
            height: evenHeight,
            dpi: UInt16(clamping: dpi),
            fpsX100: UInt16(clamping: fps * 100),
            bitrateKbps: UInt32(clamping: bitrateKbps),
            displayMode: ResizeConfigPayload.unchangedByte,
            rotation: ResizeConfigPayload.unchangedByte
        )
        send(.resizeConfig(payload))
        renderer.requestIDR(bypassThrottle: true)
    }

    func toggleDisplayMode(current: OpalCastDisplayMode) {
        sendSystemAction(.toggleDisplayMode)
        _ = current
    }
}
