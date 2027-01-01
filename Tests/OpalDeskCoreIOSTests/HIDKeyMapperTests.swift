import XCTest
@testable import OpalDeskCore

final class HIDKeyMapperTests: XCTestCase {
    func testLettersDigitsAndPunctuation() {
        XCTAssertEqual(HIDKeyMapper.androidKeyCode(for: 0x04), 29)  // A
        XCTAssertEqual(HIDKeyMapper.androidKeyCode(for: 0x1D), 54)  // Z
        XCTAssertEqual(HIDKeyMapper.androidKeyCode(for: 0x1E), 8)   // 1
        XCTAssertEqual(HIDKeyMapper.androidKeyCode(for: 0x27), 7)   // 0
        XCTAssertEqual(HIDKeyMapper.androidKeyCode(for: 0x28), 66)  // Enter
        XCTAssertEqual(HIDKeyMapper.androidKeyCode(for: 0x2A), 67)  // Backspace
        XCTAssertEqual(HIDKeyMapper.androidKeyCode(for: 0x2C), 62)  // Space
        XCTAssertEqual(HIDKeyMapper.androidKeyCode(for: 0x3A), 131) // F1
        XCTAssertEqual(HIDKeyMapper.androidKeyCode(for: 0x45), 142) // F12
        XCTAssertEqual(HIDKeyMapper.androidKeyCode(for: 0x4F), 22)  // RightArrow
        XCTAssertEqual(HIDKeyMapper.androidKeyCode(for: 0x59), 145) // Numpad1
        XCTAssertEqual(HIDKeyMapper.androidKeyCode(for: 0x62), 144) // Numpad0
        XCTAssertEqual(HIDKeyMapper.androidKeyCode(for: 0x80), 24)  // VolumeUp
        XCTAssertEqual(HIDKeyMapper.androidKeyCode(for: 0xE3), 117) // LeftGUI
        XCTAssertEqual(HIDKeyMapper.androidKeyCode(for: 0xE7), 118) // RightGUI
        XCTAssertNil(HIDKeyMapper.androidKeyCode(for: 0x12))
    }

    func testCommandPromotedToCtrlForShortcuts() {
        let c = HIDKeyMapper.map(hidUsage: 0x06, flags: .command) // Cmd+C
        XCTAssertEqual(c?.androidKeyCode, 31)
        XCTAssertEqual(c?.metaState, AndroidMetaState.ctrlOn | AndroidMetaState.ctrlLeftOn)
        XCTAssertEqual(c?.metaState & AndroidMetaState.metaOn, 0)

        let shiftZ = HIDKeyMapper.map(hidUsage: 0x1D, flags: [.command, .shift])
        XCTAssertEqual(shiftZ?.androidKeyCode, 54)
        XCTAssertEqual(
            shiftZ?.metaState,
            AndroidMetaState.ctrlOn | AndroidMetaState.ctrlLeftOn
                | AndroidMetaState.shiftOn | AndroidMetaState.shiftLeftOn
        )
    }

    func testCommandNotPromotedWhenDisabledOrNonShortcut() {
        let disabled = HIDKeyMapper.map(hidUsage: 0x06, flags: .command, mapCommandToCtrl: false)
        XCTAssertEqual(
            disabled?.metaState,
            AndroidMetaState.metaOn | AndroidMetaState.metaLeftOn
        )

        let metaOnly = HIDKeyMapper.map(hidUsage: 0x33, flags: .command) // Cmd+; not a desktop shortcut
        XCTAssertEqual(
            metaOnly?.metaState,
            AndroidMetaState.metaOn | AndroidMetaState.metaLeftOn
        )
    }

    func testSidedModifiersArePreserved() {
        let rightShiftFlags = IOSModifierFlags.shift
        let mapped = HIDKeyMapper.map(
            hidUsage: 0x1D, // Z
            flags: rightShiftFlags,
            pressedModifierUsages: [HIDKeyMapper.ModifierUsage.rightShift]
        )
        XCTAssertEqual(mapped?.metaState, AndroidMetaState.shiftOn | AndroidMetaState.shiftRightOn)
        XCTAssertEqual(mapped?.metaState & AndroidMetaState.shiftLeftOn, 0)
        XCTAssertTrue(HIDKeyMapper.isModifierUsage(HIDKeyMapper.ModifierUsage.rightGUI))
    }

    func testImeToggleShortcutsAreExcluded() {
        XCTAssertTrue(HIDKeyMapper.isImeToggleShortcut(usage: 0x2C, flags: .control))
        XCTAssertTrue(HIDKeyMapper.isImeToggleShortcut(usage: 0x2C, flags: .command))
        XCTAssertTrue(HIDKeyMapper.isImeToggleShortcut(usage: 0x37, flags: .control))
        XCTAssertFalse(HIDKeyMapper.isImeToggleShortcut(usage: 0x2C, flags: []))
    }

    func testInputKeyPayloadEncodesRepeatCount() {
        let payload = InputKeyPayload(
            action: .down,
            androidKeyCode: 29,
            metaState: AndroidMetaState.shiftOn,
            repeatCount: 3
        )
        XCTAssertEqual(payload.encode().count, 13)
        XCTAssertEqual(payload.repeatCount, 3)
    }
}
