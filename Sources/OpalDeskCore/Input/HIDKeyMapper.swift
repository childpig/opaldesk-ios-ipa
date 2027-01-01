import Foundation

/// Android `android.view.KeyEvent` META_* bitmasks.
public enum AndroidMetaState {
    public static let shiftOn: Int32 = 0x0000_0001
    public static let shiftLeftOn: Int32 = 0x0000_0040
    public static let shiftRightOn: Int32 = 0x0000_0080
    public static let altOn: Int32 = 0x0000_0002
    public static let altLeftOn: Int32 = 0x0000_0010
    public static let altRightOn: Int32 = 0x0000_0020
    public static let ctrlOn: Int32 = 0x0000_1000
    public static let ctrlLeftOn: Int32 = 0x0000_2000
    public static let ctrlRightOn: Int32 = 0x0000_4000
    public static let metaOn: Int32 = 0x0001_0000
    public static let metaLeftOn: Int32 = 0x0002_0000
    public static let metaRightOn: Int32 = 0x0004_0000
    public static let capsLockOn: Int32 = 0x0010_0000
}

/// Platform-neutral modifier flags translated from `UIKeyModifierFlags`.
public struct IOSModifierFlags: OptionSet, Sendable, Hashable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let shift = IOSModifierFlags(rawValue: 1 << 0)
    public static let control = IOSModifierFlags(rawValue: 1 << 1)
    public static let alternate = IOSModifierFlags(rawValue: 1 << 2)
    public static let command = IOSModifierFlags(rawValue: 1 << 3)
    public static let capsLock = IOSModifierFlags(rawValue: 1 << 4)
}

/// Translated Android key event ready to encode as `0x25 INPUT_KEY`.
public struct MappedAndroidKey: Sendable, Equatable {
    public let androidKeyCode: Int32
    public let metaState: Int32

    public init(androidKeyCode: Int32, metaState: Int32) {
        self.androidKeyCode = androidKeyCode
        self.metaState = metaState
    }
}

/// Maps USB HID Keyboard/Keypad Page (0x07) usage codes reported by `UIKey.keyCode`
/// to Android `KeyEvent.KEYCODE_*` and `META_*` masks.
public enum HIDKeyMapper {
    /// HID usages for left/right Shift, Ctrl, Alt, GUI (Command/Win) and CapsLock.
    public enum ModifierUsage {
        public static let leftControl: UInt16 = 0xE0
        public static let leftShift: UInt16 = 0xE1
        public static let leftAlt: UInt16 = 0xE2
        public static let leftGUI: UInt16 = 0xE3
        public static let rightControl: UInt16 = 0xE4
        public static let rightShift: UInt16 = 0xE5
        public static let rightAlt: UInt16 = 0xE6
        public static let rightGUI: UInt16 = 0xE7
        public static let capsLock: UInt16 = 0x39

        public static let all: Set<UInt16> = [
            leftControl, leftShift, leftAlt, leftGUI,
            rightControl, rightShift, rightAlt, rightGUI, capsLock
        ]
    }

    /// Editing/navigation shortcuts where macOS/iPadOS `⌘` should map to Android `Ctrl`.
    private static let commandToCtrlUsages: Set<UInt16> = [
        0x04, 0x05, 0x06, // A, B, C
        0x08, 0x09, 0x0B, // F, I, K
        0x0C, 0x0E, 0x0F, // L, N, O
        0x10, 0x12, 0x13, // P, R, S
        0x14, 0x15, 0x16, // T, U, V
        0x17, 0x18, 0x1A, 0x1B, 0x1D, // W, X, Y, Z
        0x2D, 0x2E, // Minus, Equal
        0x1E, 0x1F, 0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26, 0x27 // 1..0
    ]

    public static func androidKeyCode(for usage: UInt16) -> Int32? {
        hidUsageToAndroidKeyCode[usage]
    }

    public static func isModifierUsage(_ usage: UInt16) -> Bool {
        ModifierUsage.all.contains(usage)
    }

    /// Returns `true` for OS/IME shortcuts that iOS must keep for itself.
    public static func isImeToggleShortcut(usage: UInt16, flags: IOSModifierFlags) -> Bool {
        if flags.contains(.control) && !flags.contains(.command) && usage == 0x2C { return true }
        if flags.contains(.command) && !flags.contains(.control) && !flags.contains(.alternate) && usage == 0x2C { return true }
        if flags.contains(.control) && !flags.contains(.alternate) && !flags.contains(.command) && usage == 0x37 { return true }
        return false
    }

    public static func map(
        hidUsage: UInt16,
        flags: IOSModifierFlags,
        pressedModifierUsages: Set<UInt16> = [],
        mapCommandToCtrl: Bool = true
    ) -> MappedAndroidKey? {
        guard let androidKeyCode = hidUsageToAndroidKeyCode[hidUsage] else { return nil }
        let promoteCommandToCtrl = mapCommandToCtrl
            && flags.contains(.command)
            && !flags.contains(.control)
            && commandToCtrlUsages.contains(hidUsage)
        let meta = mapModifiers(
            flags,
            pressedModifierUsages: pressedModifierUsages,
            promoteCommandToCtrl: promoteCommandToCtrl
        )
        return MappedAndroidKey(androidKeyCode: androidKeyCode, metaState: meta)
    }

    public static func mapModifiers(
        _ flags: IOSModifierFlags,
        pressedModifierUsages: Set<UInt16> = [],
        promoteCommandToCtrl: Bool = false
    ) -> Int32 {
        var meta: Int32 = 0
        let hasSideInfo = !pressedModifierUsages.isEmpty

        if flags.contains(.shift) {
            meta |= AndroidMetaState.shiftOn
            if !hasSideInfo || pressedModifierUsages.contains(ModifierUsage.leftShift) {
                meta |= AndroidMetaState.shiftLeftOn
            }
            if pressedModifierUsages.contains(ModifierUsage.rightShift) {
                meta |= AndroidMetaState.shiftRightOn
            }
        }
        if flags.contains(.alternate) {
            meta |= AndroidMetaState.altOn
            if !hasSideInfo || pressedModifierUsages.contains(ModifierUsage.leftAlt) {
                meta |= AndroidMetaState.altLeftOn
            }
            if pressedModifierUsages.contains(ModifierUsage.rightAlt) {
                meta |= AndroidMetaState.altRightOn
            }
        }
        if flags.contains(.control) || (promoteCommandToCtrl && flags.contains(.command)) {
            meta |= AndroidMetaState.ctrlOn
            if !hasSideInfo || pressedModifierUsages.contains(ModifierUsage.leftControl) {
                meta |= AndroidMetaState.ctrlLeftOn
            }
            if pressedModifierUsages.contains(ModifierUsage.rightControl) {
                meta |= AndroidMetaState.ctrlRightOn
            }
        }
        if flags.contains(.command) && !promoteCommandToCtrl {
            meta |= AndroidMetaState.metaOn
            if !hasSideInfo || pressedModifierUsages.contains(ModifierUsage.leftGUI) {
                meta |= AndroidMetaState.metaLeftOn
            }
            if pressedModifierUsages.contains(ModifierUsage.rightGUI) {
                meta |= AndroidMetaState.metaRightOn
            }
        }
        if flags.contains(.capsLock) {
            meta |= AndroidMetaState.capsLockOn
        }
        return meta
    }

    /// USB HID usage page 0x07 -> Android `KeyEvent.KEYCODE_*`.
    private static let hidUsageToAndroidKeyCode: [UInt16: Int32] = {
        var map: [UInt16: Int32] = [:]
        // 0x04..0x1D : A..Z (KEYCODE_A = 29 ... KEYCODE_Z = 54)
        for offset in 0...25 {
            map[0x04 + UInt16(offset)] = 29 + Int32(offset)
        }
        // 0x1E..0x27 : 1..9, 0
        for offset in 0...8 {
            map[0x1E + UInt16(offset)] = 8 + Int32(offset)
        }
        map[0x27] = 7
        // F1..F12 (0x3A..0x45) -> KEYCODE_F1..F12 (131..142)
        for offset in 0...11 {
            map[0x3A + UInt16(offset)] = 131 + Int32(offset)
        }
        // Keypad 1..9 (0x59..0x61) -> KEYCODE_NUMPAD_1..9 (145..153)
        for offset in 0...8 {
            map[0x59 + UInt16(offset)] = 145 + Int32(offset)
        }

        let fixed: [UInt16: Int32] = [
            0x28: 66,   // Return / Enter
            0x29: 111,  // Escape
            0x2A: 67,   // Backspace (KEYCODE_DEL)
            0x2B: 61,   // Tab
            0x2C: 62,   // Space
            0x2D: 69,   // Minus
            0x2E: 70,   // Equal
            0x2F: 71,   // LeftBracket
            0x30: 72,   // RightBracket
            0x31: 73,   // Backslash
            0x33: 74,   // Semicolon
            0x34: 75,   // Apostrophe
            0x35: 68,   // GraveAccent
            0x36: 55,   // Comma
            0x37: 56,   // Period
            0x38: 76,   // Slash
            0x39: 115,  // CapsLock
            0x46: 120,  // PrintScreen (KEYCODE_SYSRQ)
            0x47: 116,  // ScrollLock
            0x48: 121,  // Pause
            0x49: 124,  // Insert
            0x4A: 122,  // Home
            0x4B: 92,   // PageUp
            0x4C: 112,  // ForwardDelete
            0x4D: 123,  // End
            0x4E: 93,   // PageDown
            0x4F: 22,   // RightArrow
            0x50: 21,   // LeftArrow
            0x51: 20,   // DownArrow
            0x52: 19,   // UpArrow
            0x53: 143,  // NumLock
            0x54: 154,  // KeypadDivide
            0x55: 155,  // KeypadMultiply
            0x56: 156,  // KeypadMinus
            0x57: 157,  // KeypadPlus
            0x58: 160,  // KeypadEnter
            0x62: 144,  // Keypad0
            0x63: 158,  // KeypadDecimal
            0x64: 73,   // Non-US Backslash
            0x65: 82,   // Application / ContextMenu (KEYCODE_MENU)
            // UIKit media-key HID usages (Apple-specific extension values)
            0x7F: 164,  // keyboardMute -> KEYCODE_MUTE
            0x80: 24,   // keyboardVolumeUp -> KEYCODE_VOLUME_UP
            0x81: 25,   // keyboardVolumeDown -> KEYCODE_VOLUME_DOWN
            // Sided modifiers
            0xE0: 113,  // LeftControl
            0xE1: 59,   // LeftShift
            0xE2: 57,   // LeftAlt
            0xE3: 117,  // LeftGUI (Meta / Command)
            0xE4: 114,  // RightControl
            0xE5: 60,   // RightShift
            0xE6: 58,   // RightAlt
            0xE7: 118   // RightGUI (Meta / Command)
        ]
        for (usage, code) in fixed { map[usage] = code }
        return map
    }()
}
