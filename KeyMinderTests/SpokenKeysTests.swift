// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import KeyMinder

final class SpokenKeysTests: XCTestCase {
    private func englishSpokenKeys(_ keys: String) -> String { spokenKeys(keys, localize: { $0 }) }

    func testSpecialKeysUseTheLocalizationLookup() {
        let names = ["Page Up": "Bild auf", "Keypad Enter": "Ziffernblock-Eingabetaste", "Home": "Pos1"]
        XCTAssertEqual(spokenKeys("⇞⌅↖", localize: { names[$0] ?? $0 }),
                       "Bild auf Ziffernblock-Eingabetaste Pos1")
    }


    // MARK: - Empty input

    func testEmpty() {
        XCTAssertEqual(englishSpokenKeys(""), "")
    }

    // MARK: - Modifier glyphs

    func testCommand() {
        XCTAssertEqual(englishSpokenKeys("⌘"), "Command")
    }

    func testMicrophoneKey() {
        XCTAssertEqual(englishSpokenKeys("🎤"), "Dictation")
    }

    func testGlobeModifier() {
        XCTAssertEqual(englishSpokenKeys("🌐⌃F"), "Globe Control F")
    }

    func testShift() {
        XCTAssertEqual(englishSpokenKeys("⇧"), "Shift")
    }

    func testOption() {
        XCTAssertEqual(englishSpokenKeys("⌥"), "Option")
    }

    func testControl() {
        XCTAssertEqual(englishSpokenKeys("⌃"), "Control")
    }

    // MARK: - Modifier + key combinations

    func testShiftCommandN() {
        XCTAssertEqual(englishSpokenKeys("⇧⌘N"), "Shift Command N")
    }

    func testAllFourModifiers() {
        XCTAssertEqual(englishSpokenKeys("⌃⌥⇧⌘X"), "Control Option Shift Command X")
    }

    // MARK: - Special keys

    func testReturn() {
        XCTAssertEqual(englishSpokenKeys("↩"), "Return")
    }

    func testEscape() {
        XCTAssertEqual(englishSpokenKeys("⎋"), "Escape")
    }

    func testDelete() {
        XCTAssertEqual(englishSpokenKeys("⌫"), "Delete")
    }

    func testTab() {
        XCTAssertEqual(englishSpokenKeys("⇥"), "Tab")
    }

    func testUpArrow() {
        XCTAssertEqual(englishSpokenKeys("↑"), "Up Arrow")
    }

    func testDownArrow() {
        XCTAssertEqual(englishSpokenKeys("↓"), "Down Arrow")
    }

    func testLeftArrow() {
        XCTAssertEqual(englishSpokenKeys("←"), "Left Arrow")
    }

    func testRightArrow() {
        XCTAssertEqual(englishSpokenKeys("→"), "Right Arrow")
    }

    // MARK: - Space token (multi-character word, not a space character)

    func testSpaceAlone() {
        XCTAssertEqual(englishSpokenKeys("Space"), "Space")
    }

    func testCommandSpace() {
        XCTAssertEqual(englishSpokenKeys("⌘Space"), "Command Space")
    }

    func testControlSpace() {
        XCTAssertEqual(englishSpokenKeys("⌃Space"), "Control Space")
    }

    // MARK: - Fn keys

    func testF1() {
        XCTAssertEqual(englishSpokenKeys("F1"), "F1")
    }

    func testF5() {
        XCTAssertEqual(englishSpokenKeys("F5"), "F5")
    }

    func testCommandF5() {
        XCTAssertEqual(englishSpokenKeys("⌘F5"), "Command F5")
    }

    func testF12() {
        XCTAssertEqual(englishSpokenKeys("F12"), "F12")
    }

    func testCommandF12() {
        XCTAssertEqual(englishSpokenKeys("⌘F12"), "Command F12")
    }

    // MARK: - Regular letters and digits

    func testLetter_uppercased() {
        XCTAssertEqual(englishSpokenKeys("n"), "N")
    }

    func testCommandLetter() {
        XCTAssertEqual(englishSpokenKeys("⌘S"), "Command S")
    }

    func testDigit() {
        XCTAssertEqual(englishSpokenKeys("⌘1"), "Command 1")
    }

    // MARK: - Row label

    func testRowLabelSaysDeactivated() {
        let active = Shortcut(title: "Mission Control", keys: "⌃↑", isDisabled: false)
        let deactivated = Shortcut(title: "Mission Control", keys: "⌃↑", isDisabled: true)
        XCTAssertEqual(shortcutAccessibilityLabel(active, conflictHelp: "Also: Copy"),
                       "Mission Control, Control Up Arrow, Also: Copy")
        XCTAssertEqual(shortcutAccessibilityLabel(deactivated, conflictHelp: nil),
                       "Mission Control, Control Up Arrow, deactivated")
    }
}
