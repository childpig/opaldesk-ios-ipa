#if canImport(OpalDeskCore)
import OpalDeskCore
#endif
import SwiftUI

struct DeviceListView: View {
    @ObservedObject var state: AppState

    var body: some View {
        NavigationStack {
            List {
                if let error = state.errorMessage {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                            .font(.footnote)
                    }
                }

                Section {
                    if state.discovered.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在搜索同一 Wi-Fi 下的 Android 设备…")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                    } else {
                        ForEach(state.discovered) { device in
                            Button {
                                state.select(device)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "iphone.and.arrow.forward")
                                        .font(.title2)
                                        .foregroundStyle(.tint)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(device.displayName)
                                            .font(.headline)
                                        Text("\(device.model.isEmpty ? "Android 设备" : device.model) · 证书 \(device.shortFingerprint)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if state.isProbing {
                                        ProgressView()
                                    } else {
                                        Image(systemName: "chevron.right")
                                            .font(.caption)
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(state.isProbing)
                        }
                    }
                } header: {
                    Text("局域网设备")
                } footer: {
                    Text("需要 Android 端 OpalDesk 已激活并开启无线大屏服务，且两台设备在同一局域网。")
                }

                if !state.trusted.isEmpty {
                    Section("已信任设备") {
                        ForEach(state.trusted) { device in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(device.deviceName)
                                        .font(.subheadline.weight(.medium))
                                    Text(device.shortFingerprint)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let host = device.lastHost {
                                    Button("连接") {
                                        state.manualHost = host
                                        if let port = device.lastPort {
                                            state.manualPort = String(port)
                                        }
                                        state.connectManual()
                                    }
                                    .buttonStyle(.bordered)
                                    .font(.caption)
                                }
                                Button(role: .destructive) {
                                    state.revokeTrust(device)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                }

                Section("手动连接") {
                    TextField("Android 设备 IP", text: $state.manualHost)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("端口", text: $state.manualPort)
                        .keyboardType(.numberPad)
                    Button {
                        state.connectManual()
                    } label: {
                        HStack {
                            if state.isProbing { ProgressView() }
                            Text("验证证书并连接")
                        }
                    }
                    .disabled(state.isProbing)
                }
            }
            .navigationTitle("OpalDesk")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        state.stopDiscovery()
                        state.startDiscovery()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .task {
                state.startDiscovery()
            }
            .onDisappear {
                state.stopDiscovery()
            }
            .sheet(item: $state.pairingCandidate) { candidate in
                PairingSheet(candidate: candidate, state: state)
            }
        }
    }
}

struct PairingSheet: View {
    let candidate: AppState.PairingCandidate
    @ObservedObject var state: AppState
    @State private var pin = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Label("首次连接需要核对设备指纹", systemImage: "shield.checkered")
                    .font(.headline)

                VStack(alignment: .leading, spacing: 6) {
                    Text(candidate.displayName)
                        .font(.title2.weight(.semibold))
                    if !candidate.model.isEmpty {
                        Text(candidate.model)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("TLS 证书指纹（请与 Android 端显示核对）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(FingerprintUtil.formatShort(candidate.fingerprint))
                        .font(.title3.monospaced().weight(.bold))
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("配对 PIN（若 Android 端已显示 6 位码）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("留空则在 Android 端点「允许」", text: $pin)
                        .keyboardType(.numberPad)
                        .textFieldStyle(.roundedBorder)
                    Text("确认指纹一致后再继续；连接成功后会自动保存信任凭证。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    state.confirmPairing(pin: pin)
                    dismiss()
                } label: {
                    Text("确认并连接")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding(20)
            .navigationTitle("设备配对")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") {
                        state.cancelPairing()
                        dismiss()
                    }
                }
            }
        }
    }
}
