import Foundation

/// iOS-side lightweight localization bridge for the keys referenced by OpalDeskCore.
public enum OpalL10n {
    public static func text(_ key: String) -> String {
        switch key {
        case "app.manual.invalid_port":
            return "端口无效，请填写 1–65535 之间的数字"
        case "app.companion.timeout":
            return "连接超时，请确认 Android 端 OpalDesk 已开启并允许本次连接"
        case "profile.badge.clone":
            return "分身"
        case "profile.badge.work":
            return "工作"
        case "profile.badge.private":
            return "私密"
        default:
            return key
        }
    }

    public static func format(_ key: String, _ arguments: Any...) -> String {
        switch key {
        case "profile.badge.secondary_fmt":
            return arguments.first.map { "用户 \($0)" } ?? ""
        default:
            return ([key] + arguments.map { String(describing: $0) }).joined(separator: " ")
        }
    }
}

/// Minimal iOS display presets matching `Input/DisplayPresets.swift` constants.
public enum DisplayPresets {
    public static let defaultDPI: Int = 240
    public static let defaultFPS: Int = 60
    public static let defaultBitrateKbps: Int = 0
    public static let defaultSingleWidthDp: Int = 460
    public static let singleWidthDpRange: ClosedRange<Int> = 320...1200
    public static let pairingPinLength: Int = 6

    public static func clampSingleWidthDp(_ value: Int) -> Int {
        min(max(value, singleWidthDpRange.lowerBound), singleWidthDpRange.upperBound)
    }
}
