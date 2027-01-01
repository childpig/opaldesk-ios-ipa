import Foundation
import Network
#if canImport(OpalDeskCore)
import OpalDeskCore
#endif
import SwiftUI
import UIKit

@MainActor
final class AppState: ObservableObject {
    struct PairingCandidate: Identifiable {
        let id = UUID()
        let displayName: String
        let model: String
        let fingerprint: String
        let target: OpalCastEndpoint.Target
        let host: String?
        let port: UInt16?
    }

    @Published private(set) var discovered: [DiscoveredBonjourDevice] = []
    @Published private(set) var trusted: [TrustedDevice] = []
    @Published var activeSession: CastSessionController?
    @Published var pairingCandidate: PairingCandidate?
    @Published var errorMessage: String?
    @Published var isProbing = false
    @Published var manualHost = ""
    @Published var manualPort = String(OpalCastProtocol.defaultWifiPort)

    let trustStore = TrustStore()
    private let browser = BonjourBrowser()

    init() {
        reloadTrusted()
    }

    func reloadTrusted() {
        trusted = trustStore.allDevices()
    }

    func startDiscovery() {
        browser.start(onUpdate: { [weak self] devices in
            Task { @MainActor in self?.discovered = devices }
        })
    }

    func stopDiscovery() {
        browser.stop()
    }

    // MARK: - Device selection & TOFU pairing

    func select(_ device: DiscoveredBonjourDevice) {
        probe(
            target: .bonjour(serviceName: device.serviceName, domain: device.domain),
            displayName: device.displayName,
            model: device.model,
            host: nil,
            port: nil,
            endpointForProbe: device.nwEndpoint
        )
    }

    func connectManual() {
        let host = manualHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else {
            errorMessage = "请输入 Android 设备的 IP 地址"
            return
        }
        guard let port = UInt16(manualPort), port > 0,
              let nwPort = NWEndpoint.Port(rawValue: port) else {
            errorMessage = OpalL10n.text("app.manual.invalid_port")
            return
        }
        let target = OpalCastEndpoint.Target.hostPort(host: host, port: port)
        probe(
            target: target,
            displayName: host,
            model: "手动添加",
            host: host,
            port: port,
            endpointForProbe: .hostPort(host: NWEndpoint.Host(host), port: nwPort)
        )
    }

    private func probe(
        target: OpalCastEndpoint.Target,
        displayName: String,
        model: String,
        host: String?,
        port: UInt16?,
        endpointForProbe: NWEndpoint
    ) {
        guard !isProbing else { return }
        isProbing = true
        errorMessage = nil
        Task { @MainActor in
            defer { isProbing = false }
            do {
                let fingerprint = try await OpalCastTLSConfiguration.probeCertificateFingerprint(
                    nwEndpoint: endpointForProbe
                )
                if let known = trustStore.find(byFingerprint: fingerprint) {
                    startSession(
                        target: target,
                        displayName: known.deviceName.isEmpty ? displayName : known.deviceName,
                        model: model,
                        fingerprint: fingerprint,
                        host: host,
                        port: port,
                        authToken: known.authToken,
                        pin: ""
                    )
                } else {
                    pairingCandidate = PairingCandidate(
                        displayName: displayName,
                        model: model,
                        fingerprint: fingerprint,
                        target: target,
                        host: host,
                        port: port
                    )
                }
            } catch {
                errorMessage = "无法读取设备证书：\(error.localizedDescription)"
            }
        }
    }

    func confirmPairing(pin: String) {
        guard let candidate = pairingCandidate else { return }
        pairingCandidate = nil
        let trimmedPin = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        startSession(
            target: candidate.target,
            displayName: candidate.displayName,
            model: candidate.model,
            fingerprint: candidate.fingerprint,
            host: candidate.host,
            port: candidate.port,
            authToken: "",
            pin: trimmedPin
        )
    }

    func cancelPairing() {
        pairingCandidate = nil
    }

    func revokeTrust(_ device: TrustedDevice) {
        try? trustStore.revoke(id: device.id)
        reloadTrusted()
    }

    func disconnect() {
        activeSession?.stop()
        activeSession = nil
        reloadTrusted()
    }

    // MARK: - Session bootstrap

    private func startSession(
        target: OpalCastEndpoint.Target,
        displayName: String,
        model: String,
        fingerprint: String,
        host: String?,
        port: UInt16?,
        authToken: String,
        pin: String
    ) {
        let endpoint = OpalCastEndpoint(
            target: target,
            security: .tlsPinned(expectedFingerprint: fingerprint),
            autoReconnect: true
        )
        let (width, height) = Self.targetDimensions()
        let hello = HelloPayload(
            clientName: UIDevice.current.name,
            clientId: trustStore.clientId,
            preferredCodec: OpalCastVideoCodec.hevc.preferredName,
            width: width,
            height: height,
            dpi: DisplayPresets.defaultDPI,
            fps: DisplayPresets.defaultFPS,
            bitrateKbps: DisplayPresets.defaultBitrateKbps,
            displayMode: Int(OpalCastDisplayMode.dex.rawValue),
            audioEnabled: true,
            authToken: authToken,
            pinCode: pin,
            transportHint: OpalCastTransportHint.wifiTls.rawValue,
            clientPlatform: "ios",
            sessionRole: OpalCastSessionRole.desktop.rawValue,
            companionEvents: false,
            // Reliable TLS stream by default. To enable low-latency UDP video feedback:
            // 1) allow "ios" in bridge/.../RemoteAuthHandshakeHandler.java:411 and
            //    macos/.../OpalUdpVideoGate.swift:14;
            // 2) set udpFrameAck: true, udpFecPct: OpalUdpProtocol.defaultFecPct and
            //    wire OpalCastUdpMediaReceiver in CastSessionController.
            udpFrameAck: nil
        )

        let controller = CastSessionController(
            endpoint: endpoint,
            hello: hello,
            trustStore: trustStore
        )
        controller.onAuthenticated = { [weak self] token, fullFingerprint in
            guard let self else { return }
            guard FingerprintUtil.isValidFullHex(fullFingerprint) else { return }
            let device = TrustedDevice(
                id: fullFingerprint,
                deviceName: displayName,
                model: model,
                certFingerprint: fullFingerprint,
                authToken: token,
                lastHost: host,
                lastPort: port
            )
            try? self.trustStore.upsert(device)
            self.reloadTrusted()
        }
        controller.onSessionEnded = { [weak self] in
            guard let self, self.activeSession === controller else { return }
            self.activeSession = nil
            self.reloadTrusted()
        }

        activeSession = controller
        controller.start()
    }

    /// Screen-fitted, even-aligned desktop resolution (long edge capped at 1920 for encoder stability).
    private static func targetDimensions() -> (Int, Int) {
        let screen = UIScreen.main
        let bounds = screen.bounds.size
        let scale = min(screen.nativeScale, 3.0)
        var width = Int((bounds.width * scale).rounded())
        var height = Int((bounds.height * scale).rounded())
        let maxLongEdge = 1920
        let longEdge = max(width, height)
        if longEdge > maxLongEdge {
            let ratio = Double(maxLongEdge) / Double(longEdge)
            width = Int((Double(width) * ratio).rounded())
            height = Int((Double(height) * ratio).rounded())
        }
        width -= width % 2
        height -= height % 2
        return (max(640, width), max(360, height))
    }
}
