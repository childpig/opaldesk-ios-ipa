#if canImport(OpalDeskCore)
import OpalDeskCore
#endif
import SwiftUI

struct CastView: View {
    @ObservedObject var controller: CastSessionController
    let onDisconnect: () -> Void

    @State private var controlMode: TouchControlMode = .directTouch
    // 负值表示尚未移动过触控板指针，避免默认在画面正中出现虚拟光标
    @State private var cursorPosition = CGPoint(x: -1, y: -1)
    @State private var showToolbar = true
    @State private var showTextInput = false
    @State private var showDisplaySettings = false
    @State private var showSettings = false
    @State private var draftText = ""
    @State private var selectedPreset = 0
    @AppStorage("opaldesk.ios.mapCommandToCtrl") private var mapCommandToCtrl = true

    private var audioSummary: String {
        guard let config = controller.audioConfig else { return "音频待命" }
        let codec = config.codec == .aacLC ? "AAC-LC" : (config.codec == .opus ? "Opus" : "PCM16")
        let rate = config.sampleRate > 0 ? String(format: "%.1fkHz", Double(config.sampleRate) / 1000.0) : "—"
        return "\(codec) \(rate) \(config.channels)ch\(controller.isAudioMuted ? " · 静音" : "")"
    }

    private let presets: [(title: String, width: Int, height: Int, dpi: Int, fps: Int)] = [
        ("跟随屏幕", 0, 0, 240, 60),
        ("1080p · 240dpi", 1920, 1080, 240, 60),
        ("1280×720 · 240dpi", 1280, 720, 240, 60),
        ("1080p · 160dpi", 1920, 1080, 160, 60),
        ("1080p · 90fps", 1920, 1080, 240, 90)
    ]

    var body: some View {
        GeometryReader { geo in
            ZStack {
                HardwareKeyboardBridge(
                    controller: controller,
                    mapCommandToCtrl: mapCommandToCtrl,
                    isEnabled: !showTextInput && !showDisplaySettings && !showSettings
                )
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)

                VideoHostView(renderer: controller.renderer)
                    .ignoresSafeArea()

                TouchSurfaceView(
                    mode: controlMode,
                    controller: controller,
                    remoteWidth: controller.remoteWidth,
                    remoteHeight: controller.remoteHeight,
                    cursorPosition: $cursorPosition
                )
                .ignoresSafeArea()

                if controlMode == .trackpad {
                    cursorOverlay(in: geo.size)
                        .allowsHitTesting(false)
                }

                VStack {
                    if showToolbar {
                        topBar
                            .transition(.move(edge: .top))
                            .allowsHitTesting(true)
                    }
                    Spacer()
                    if showToolbar {
                        bottomBar
                            .transition(.move(edge: .bottom))
                            .allowsHitTesting(true)
                    }
                }
                .allowsHitTesting(false)
                .animation(.easeInOut(duration: 0.18), value: showToolbar)

                if !showToolbar {
                    immersiveExitBar
                        .transition(.opacity)
                }
            }
        }
        .animation(.easeInOut(duration: 0.18), value: showToolbar)
        .statusBarHidden(!showToolbar)
        .sheet(isPresented: $showTextInput) {
            textInputSheet
        }
        .sheet(isPresented: $showDisplaySettings) {
            displaySettingsSheet
        }
        .sheet(isPresented: $showSettings) {
            settingsSheet
        }
    }

    private func cursorOverlay(in viewSize: CGSize) -> some View {
        let fitted = aspectFittedRect(
            in: viewSize,
            videoWidth: controller.remoteWidth,
            videoHeight: controller.remoteHeight
        )
        let x = fitted.minX + cursorPosition.x * fitted.width
        let y = fitted.minY + cursorPosition.y * fitted.height
        return Circle()
            .fill(Color.white.opacity(0.16))
            .stroke(Color.white.opacity(0.85), lineWidth: 1.5)
            .frame(width: 26, height: 26)
            .position(x: x, y: y)
            .opacity(cursorPosition.x < 0 || cursorPosition.y < 0 ? 0 : 1)
    }

    /// 沉浸（隐藏工具栏）模式下的常驻逃生入口，避免进入全屏后找不到返回方式。
    private var immersiveExitBar: some View {
        HStack {
            Spacer()
            HStack(spacing: 6) {
                Button {
                    withAnimation { showToolbar = true }
                } label: {
                    Label("退出全屏", systemImage: "eye")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("显示工具栏并退出全屏")

                Divider()
                    .frame(height: 16)

                Button {
                    onDisconnect()
                } label: {
                    Image(systemName: "xmark.circle")
                        .font(.system(size: 15))
                        .frame(width: 34, height: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("断开连接")
            }
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule().stroke(Color.white.opacity(0.2), lineWidth: 0.5)
            )
            .allowsHitTesting(true)
            .padding(.trailing, 14)
        }
        .padding(.top, 14)
        .allowsHitTesting(false)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(controller.statusMessage.isEmpty ? "OpalCast 桌面" : controller.statusMessage)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                Text("\(controller.remoteWidth)×\(controller.remoteHeight) · \(Int(controller.metrics.currentFPS)) fps · \(Int(controller.rttMs)) ms · \(controller.metrics.codec?.displayName ?? "—")")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                Text(audioSummary)
                    .font(.caption2.monospaced())
                    .foregroundStyle(controller.isAudioMuted ? .orange : .secondary)
            }
            Spacer()
            Button {
                withAnimation { showToolbar.toggle() }
            } label: {
                Image(systemName: "eye.slash")
            }
            .accessibilityLabel("隐藏工具栏，进入全屏")
            Button(role: .destructive) {
                onDisconnect()
            } label: {
                Image(systemName: "xmark.circle")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private var bottomBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Picker("输入模式", selection: $controlMode) {
                    ForEach(TouchControlMode.allCases) { mode in
                        Label(mode.rawValue, systemImage: mode.symbol).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            HStack(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        systemButton("house", title: "Home") { controller.sendSystemAction(.home) }
                        systemButton("arrow.left", title: "返回") { controller.sendSystemAction(.back) }
                        systemButton("square.stack.3d.up", title: "多任务") { controller.sendSystemAction(.recents) }
                        systemButton("rectangle.2.swap", title: "显示模式") { controller.toggleDisplayMode(current: .dex) }
                        systemButton("textformat", title: "输入文字") { showTextInput = true }
                        systemButton("slider.horizontal.3", title: "分辨率") { showDisplaySettings = true }
                        systemButton(
                            controller.isAudioMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                            title: controller.isAudioMuted ? "取消静音" : "静音"
                        ) { controller.toggleAudioMuted() }
                        systemButton("gearshape", title: "设置") { showSettings = true }
                    }
                }
                Button {
                    withAnimation { showToolbar.toggle() }
                } label: {
                    Image(systemName: "chevron.down")
                        .frame(width: 38, height: 36)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("隐藏工具栏，进入全屏")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private func systemButton(_ icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: 17))
                Text(title).font(.caption2)
            }
            .frame(minWidth: 40, minHeight: 36)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel(title)
    }

    private var textInputSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("输入到远端 Android 桌面")
                    .font(.headline)
                TextEditor(text: $draftText)
                    .frame(minHeight: 140)
                    .padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                Text("通过 INPUT_TEXT 剪贴板通道提交，适用于 iOS 无法直接发送系统按键的场景。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("发送") {
                    controller.sendText(draftText)
                    draftText = ""
                    showTextInput = false
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .frame(maxWidth: .infinity)
            }
            .padding()
            .navigationTitle("文字输入")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { showTextInput = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var displaySettingsSheet: some View {
        NavigationStack {
            List {
                Section("分辨率与帧率") {
                    ForEach(presets.indices, id: \.self) { index in
                        Button {
                            selectedPreset = index
                            applyPreset(presets[index])
                            showDisplaySettings = false
                        } label: {
                            HStack {
                                Text(presets[index].title)
                                Spacer()
                                if selectedPreset == index {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                }
                Section {
                    Button("请求关键帧 (IDR)") {
                        controller.requestIDR()
                        showDisplaySettings = false
                    }
                } footer: {
                    Text("切换分辨率后主端会重建虚拟显示并重新编码；部分 ROM 可能限制可切换的分辨率。")
                }
            }
            .navigationTitle("显示设置")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { showDisplaySettings = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var settingsSheet: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("远端声音", isOn: Binding(
                        get: { !controller.isAudioMuted },
                        set: { controller.setAudioMuted(!$0) }
                    ))
                    HStack {
                        Text("当前格式")
                        Spacer()
                        Text(audioSummary).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("音频")
                } footer: {
                    Text("音频走主机 AAC-LC / PCM-16 流，由 AVAudioEngine 低延迟解码；静音时会同时通知 Android 端停止采集以节省带宽。")
                }

                Section {
                    Toggle("⌘ 映射为 Ctrl", isOn: $mapCommandToCtrl)
                } header: {
                    Text("外接键盘")
                } footer: {
                    Text("开启后 ⌘C/⌘V/⌘A/⌘Z 等常用快捷键自动转成 Android Ctrl 组合键；关闭后 ⌘ 发送为 Meta 键。支持左右 Shift/Ctrl/Alt/⌘ 区分与长按连发。")
                }
            }
            .navigationTitle("控制设置")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { showSettings = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func applyPreset(_ preset: (title: String, width: Int, height: Int, dpi: Int, fps: Int)) {
        if preset.width == 0 {
            let screen = UIScreen.main.bounds.size
            let scale = min(UIScreen.main.nativeScale, 3.0)
            var w = Int((screen.width * scale).rounded())
            var h = Int((screen.height * scale).rounded())
            let long = max(w, h)
            if long > 1920 {
                let k = 1920.0 / Double(long)
                w = Int((Double(w) * k).rounded())
                h = Int((Double(h) * k).rounded())
            }
            controller.resize(width: w, height: h, dpi: preset.dpi, fps: preset.fps, bitrateKbps: 0)
        } else {
            controller.resize(width: preset.width, height: preset.height, dpi: preset.dpi, fps: preset.fps, bitrateKbps: 0)
        }
    }
}
