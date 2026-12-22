// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
import AppKit
@testable import KeyMinder

final class UserKeyEquivalentTests: XCTestCase {

    func testUpdatingAppShortcutsPreservesOtherEntries() {
        let added = UserKeyEquivalentStore.updating(["Other": 42], key: "Open", value: "@o")
        XCTAssertEqual(added?["Open"] as? String, "@o")
        let replaced = UserKeyEquivalentStore.updating(added ?? [:], key: "Open", value: "@$o")
        XCTAssertEqual(replaced?["Open"] as? String, "@$o")
        let removed = UserKeyEquivalentStore.updating(replaced ?? [:], key: "Open", value: nil)
        XCTAssertNil(removed?["Open"])
        XCTAssertEqual(removed?["Other"] as? Int, 42)
        XCTAssertNil(UserKeyEquivalentStore.updating(["Open": "@o"], key: "Open", value: nil))
    }

    private func encode(_ keyCode: UInt16, _ flags: NSEvent.ModifierFlags, _ char: String?) -> String? {
        UserKeyEquivalent.encode(keyCode: keyCode, modifierFlags: flags, character: char)
    }

    func testMenuPathKey() {
        XCTAssertEqual(UserKeyEquivalent.menuPathKey(parents: ["Format", "Font"], title: "Bigger"),
                       "\u{1b}Format\u{1b}Font\u{1b}Bigger")
    }

    func testLettersAreLowercasedWithShiftFlag() {
        XCTAssertEqual(encode(0x28, [.command], "k"), "@k")
        XCTAssertEqual(encode(0x28, [.command, .shift], "k"), "$@k")
        XCTAssertEqual(encode(0x28, [.control, .option, .shift, .command], "K"), "^~$@k")
    }

    func testSymbolsKeepTheUnshiftedCharacter() {
        XCTAssertEqual(encode(0x2C, [.command, .shift], "/"), "$@/")
        XCTAssertEqual(encode(0x18, [.command, .option], "="), "~@=")
    }

    func testSpecialAndFunctionKeys() {
        XCTAssertEqual(encode(0x7E, [.command], nil), "@\u{f700}")
        XCTAssertEqual(encode(0x24, [.command], "\r"), "@\r")
        XCTAssertEqual(encode(0x7A, [], nil), "\u{f704}")       // bare F1
        XCTAssertEqual(encode(0x6F, [.shift], nil), "$\u{f70f}") // ⇧F12
        XCTAssertEqual(encode(0x53, [.command], "1"), "@#1")     // keypad 1
    }

    func testRequiresAModifierExceptForFunctionKeys() {
        XCTAssertNil(encode(0x28, [], "k"))
        XCTAssertNil(encode(0x28, [.shift], "k"))
        XCTAssertNil(encode(0x28, [.command], nil))
    }

    func testRoundTripsThroughTheDisplayFormatter() {
        let value = encode(0x28, [.command, .shift], "k")!
        XCTAssertEqual(SystemShortcutsProvider.formatUserKeyEquivalent(value), "⇧⌘K")
        let arrow = encode(0x7B, [.option, .command], nil)!
        XCTAssertEqual(SystemShortcutsProvider.formatUserKeyEquivalent(arrow), "⌥⌘←")
    }

    func testRecorderActions() {
        XCTAssertEqual(UserKeyEquivalent.action(keyCode: 0x35, modifierFlags: [], character: "\u{1b}"), .cancel)
        XCTAssertEqual(UserKeyEquivalent.action(keyCode: 0x33, modifierFlags: [], character: "\u{7f}"), .clear)
        XCTAssertEqual(UserKeyEquivalent.action(keyCode: 0x28, modifierFlags: [], character: "k"), .invalid)
        XCTAssertEqual(UserKeyEquivalent.action(keyCode: 0x35, modifierFlags: [.command], character: "\u{1b}"),
                       .record("@\u{1b}"))
    }
}
