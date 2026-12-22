// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
import AppKit
import Security
@testable import KeyMinder

final class UserKeyEquivalentTests: XCTestCase {

    func testAppleAppRequirementParses() {
        var requirement: SecRequirement?
        XCTAssertEqual(
            SecRequirementCreateWithString(UserKeyEquivalentStore.appleAppRequirement as CFString, [], &requirement),
            errSecSuccess
        )
        XCTAssertNotNil(requirement)
    }

    func testNativeEditingRejectsReservedAndMalformedDomains() {
        for domain in [".GlobalPreferences", "NSGlobalDomain", "kCFPreferencesAnyApplication",
                       "com.apple.universalaccess", "COM.APPLE.UniversalAccess", "foo..bar", "/tmp/file.plist"] {
            XCTAssertFalse(UserKeyEquivalentStore.isAppPreferenceDomain(domain), domain)
        }
        XCTAssertTrue(UserKeyEquivalentStore.isAppPreferenceDomain("org.example.my-app"))
    }

    func testSandboxedAppsUseTheirContainer() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        XCTAssertNil(UserKeyEquivalentStore.containerDomain(for: "org.example.App", home: home))

        let data = home.appendingPathComponent("Library/Containers/org.example.App/Data/Library")
        try FileManager.default.createDirectory(at: data.appendingPathComponent("Preferences"),
                                                withIntermediateDirectories: true)
        XCTAssertNotNil(UserKeyEquivalentStore.containerDomain(for: "org.example.App", home: home))

        let linked = home.appendingPathComponent("Library/Containers/org.example.Link/Data/Library")
        try FileManager.default.createDirectory(at: linked, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: linked.appendingPathComponent("Preferences"),
                                                   withDestinationURL: data.appendingPathComponent("Preferences"))
        XCTAssertNil(UserKeyEquivalentStore.containerDomain(for: "org.example.Link", home: home))
    }

    func testMisplacedEntriesDontReplaceTheAppsOwn() {
        let merged = UserKeyEquivalentStore.merging(misplaced: ["Open": "@o", "Close": "@w"], into: ["Open": "@$o"])
        XCTAssertEqual(merged as? [String: String], ["Open": "@$o", "Close": "@w"])
    }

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

    func testNativeMenuPathKeepsOriginalTitlesAndRejectsPathDelimiters() {
        var shortcut = Shortcut(title: "Café", keys: "⌘K")
        shortcut.rawMenuPath = ["\u{200F}File", "Cafe\u{301}"]
        let path = UserKeyEquivalent.menuPathKey(for: shortcut)
        XCTAssertEqual(path.map { Array($0.utf8) }, Array("\u{1b}\u{200F}File\u{1b}Cafe\u{301}".utf8))
        shortcut.rawMenuPath = ["File", "\u{1b}Edit"]
        XCTAssertNil(UserKeyEquivalent.menuPathKey(for: shortcut))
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

    func testSpecialKeysRoundTripWithTheSameDisplayAsEvents() throws {
        let keys: [UInt16] = [
            0x24, 0x30, 0x31, 0x33, 0x35, 0x75, 0x73, 0x77, 0x74, 0x79, 0x7E, 0x7D, 0x7B, 0x7C,
            0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D, 0x67, 0x6F, 0x69, 0x6B,
            0x71, 0x6A, 0x40, 0x4F, 0x50, 0x5A, 0x4C,
        ]
        let keypad: [UInt16: String] = [
            0x52: "0", 0x53: "1", 0x54: "2", 0x55: "3", 0x56: "4", 0x57: "5", 0x58: "6",
            0x59: "7", 0x5B: "8", 0x5C: "9", 0x41: ".", 0x43: "*", 0x45: "+", 0x4B: "/",
            0x4E: "-", 0x51: "=",
        ]
        for key in keys + keypad.keys.sorted() {
            let value = try XCTUnwrap(encode(key, .command, keypad[key]))
            let display = try XCTUnwrap(SystemShortcutsProvider.formatUserKeyEquivalent(value))
            XCTAssertEqual(display, ShortcutFormatter.keys(
                keyCode: key, modifierFlags: .command, charactersIgnoringModifiers: keypad[key]))
        }
    }

    func testModifierMarkersCannotBeUsedAsTheRecordedKey() {
        for marker in ["#", "^", "@", "$", "~"] {
            XCTAssertNil(SystemShortcutsProvider.formatUserKeyEquivalent("@" + marker))
            XCTAssertEqual(UserKeyEquivalent.action(keyCode: 0x0A, modifierFlags: .command, character: marker),
                           .unsupportedKey)
        }
        XCTAssertEqual(SystemShortcutsProvider.formatUserKeyEquivalent("@#1"), "⌘1")
    }

    func testRecorderActions() {
        XCTAssertEqual(UserKeyEquivalent.action(keyCode: 0x35, modifierFlags: [], character: "\u{1b}"), .cancel)
        XCTAssertEqual(UserKeyEquivalent.action(keyCode: 0x33, modifierFlags: [], character: "\u{7f}"), .clear)
        XCTAssertEqual(UserKeyEquivalent.action(keyCode: 0x28, modifierFlags: [], character: "k"), .invalid)
        XCTAssertEqual(UserKeyEquivalent.action(keyCode: 0x35, modifierFlags: [.command], character: "\u{1b}"),
                       .record("@\u{1b}"))
    }
}
