// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
import AppKit
@testable import KeyMinder

final class PopupKeyRoleTests: XCTestCase {
    private let tab: UInt16 = 48, returnKey: UInt16 = 36, enter: UInt16 = 76
    private let down: UInt16 = 125, up: UInt16 = 126

    private func role(_ keyCode: UInt16, _ flags: NSEvent.ModifierFlags = []) -> PopupKeyRole {
        PopupKeyRole(keyCode: keyCode, modifierFlags: flags)
    }

    func testPlainKeysNavigateAndRun() {
        XCTAssertEqual(role(tab), .move(backwards: false))
        XCTAssertEqual(role(tab, .shift), .move(backwards: true))
        XCTAssertEqual(role(down), .move(backwards: false))
        XCTAssertEqual(role(up), .move(backwards: true))
        XCTAssertEqual(role(returnKey), .run)
        XCTAssertEqual(role(enter), .run)
        XCTAssertEqual(role(49), .actions)
        XCTAssertEqual(role(123, [.numericPad, .function]), .moveColumn(right: false))
        XCTAssertEqual(role(124, [.numericPad, .function]), .moveColumn(right: true))
    }

    func testSpaceWithModifiersIsLeftToTheAppAndTheFilter() {
        for flags: NSEvent.ModifierFlags in [.command, .control, .option, .shift] {
            XCTAssertEqual(role(49, flags), .other)
        }
    }

    func testReturnAndTabWithModifiersAreLeftToTheApp() {
        for flags: NSEvent.ModifierFlags in [.command, .control, .option, [.command, .shift], [.control, .shift]] {
            for key in [tab, returnKey, enter, down, up, 123, 124] {
                XCTAssertEqual(role(key, flags), .other, "\(key) \(flags)")
            }
        }
        XCTAssertEqual(role(returnKey, .shift), .other)
    }

    func testCapsLockKeypadAndFunctionFlagsDontCount() {
        XCTAssertEqual(role(enter, [.numericPad, .capsLock]), .run)
        XCTAssertEqual(role(down, [.numericPad, .function]), .move(backwards: false))
        XCTAssertEqual(role(tab, [.shift, .capsLock]), .move(backwards: true))
    }

    func testEscapeAlwaysCounts() {
        XCTAssertEqual(role(53), .escape)
        XCTAssertEqual(role(53, .command), .escape)
    }

    func testPressedKeysReadLikeTheScrapedShortcuts() {
        XCTAssertEqual(ShortcutFormatter.keys(keyCode: returnKey, modifierFlags: .command, charactersIgnoringModifiers: "\r"),
                       ShortcutFormatter.format(cmdChar: "\r", virtualKey: nil, glyph: nil, modifiers: 0))
        XCTAssertEqual(ShortcutFormatter.keys(keyCode: tab, modifierFlags: .control, charactersIgnoringModifiers: "\t"),
                       ShortcutFormatter.format(cmdChar: "\t", virtualKey: nil, glyph: nil, modifiers: 4 | 8))
    }
}
