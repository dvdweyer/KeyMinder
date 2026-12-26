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

    // MARK: - Preferences files (temporary home folders only)

    private let openKey = "\u{1b}File\u{1b}Open"
    private let closeKey = "\u{1b}File\u{1b}Close"

    /// A home folder with an empty container for a bundle ID no other test uses.
    private func withHome(_ body: (_ bundleID: String, _ home: URL, _ container: URL, _ old: URL) throws -> Void) throws {
        let id = "org.example.KM" + UUID().uuidString
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let container = home.appendingPathComponent("Library/Containers/\(id)/Data/Library/Preferences")
        let old = home.appendingPathComponent("Old")
        for folder in [container, old] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try body(id, home, container.appendingPathComponent(id + ".plist"), old.appendingPathComponent(id + ".plist"))
    }

    /// In the temporary folder: a named suite leaves an empty file in ~/Library/Preferences.
    private func makeDefaults(in home: URL) throws -> UserDefaults {
        try XCTUnwrap(UserDefaults(suiteName: home.appendingPathComponent("KeyMinderTests").path))
    }

    private func plant(_ entries: [String: Any], at file: URL) throws {
        try PropertyListSerialization.data(fromPropertyList: ["NSUserKeyEquivalents": entries, "Marker": "keep"],
                                           format: .xml, options: 0).write(to: file)
    }

    /// Read through CFPreferences: cfprefsd writes the file itself a little later.
    private func entries(at file: URL) -> [String: Any]? {
        let name = file.deletingPathExtension().path as CFString
        CFPreferencesSynchronize(name, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        return CFPreferencesCopyValue("NSUserKeyEquivalents" as CFString, name,
                                      kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String: Any]
    }

    func testLinkedPreferencesFilesAreRefused() throws {
        try withHome { id, home, container, _ in
            let secret = home.appendingPathComponent("secret.plist")
            try plant([:], at: secret)
            // The file was fine when the popup opened and is swapped before the change.
            let domain = try XCTUnwrap(UserKeyEquivalentStore.containerDomain(for: id, home: home))

            try FileManager.default.createSymbolicLink(at: container, withDestinationURL: secret)
            XCTAssertNil(UserKeyEquivalentStore.containerDomain(for: id, home: home))
            XCTAssertFalse(UserKeyEquivalentStore.save("@o", for: openKey, in: domain))
            XCTAssertNoThrow(try FileManager.default.destinationOfSymbolicLink(atPath: container.path))

            try FileManager.default.removeItem(at: container)
            try FileManager.default.linkItem(at: secret, to: container)
            XCTAssertNil(UserKeyEquivalentStore.containerDomain(for: id, home: home))
            XCTAssertFalse(UserKeyEquivalentStore.save("@o", for: openKey, in: domain))
        }
    }

    func testLinkedPreferencesFilesOfUnsandboxedAppsAreRefused() throws {
        try withHome { id, home, _, _ in
            let file = home.appendingPathComponent("Library/Preferences/\(id).plist")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let secret = home.appendingPathComponent("secret.plist")
            try plant([:], at: secret)
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: secret)
            let domain = UserKeyEquivalentStore.plainDomain(for: id, home: home)
            XCTAssertFalse(UserKeyEquivalentStore.save("@o", for: openKey, in: domain))
        }
    }

    func testSwappedContainerFolderIsRefused() throws {
        try withHome { id, home, container, old in
            let domain = try XCTUnwrap(UserKeyEquivalentStore.containerDomain(for: id, home: home))
            let folder = container.deletingLastPathComponent()
            try FileManager.default.removeItem(at: folder)
            try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: old.deletingLastPathComponent())
            XCTAssertFalse(UserKeyEquivalentStore.save("@o", for: openKey, in: domain))
        }
    }

    func testSavingKeepsOtherEntriesAndRemovesItsOwn() throws {
        try withHome { id, home, container, _ in
            try plant([closeKey: "@w"], at: container)
            let domain = try XCTUnwrap(UserKeyEquivalentStore.containerDomain(for: id, home: home))
            XCTAssertTrue(UserKeyEquivalentStore.save("@o", for: openKey, in: domain))
            XCTAssertEqual(UserKeyEquivalentStore.equivalents(in: domain), [openKey: "@o", closeKey: "@w"])
            XCTAssertTrue(UserKeyEquivalentStore.save(nil, for: openKey, in: domain))
            XCTAssertEqual(UserKeyEquivalentStore.equivalents(in: domain), [closeKey: "@w"])
        }
    }

    func testOnlyFullMenuPathsWithValidShortcutsAreMovable() {
        XCTAssertEqual(UserKeyEquivalentStore.movable([
            openKey: "@o", "Close": "@w", "\u{1b}File": "@f", "\u{1b}File\u{1b}": "@g", "\u{1b}\u{1b}Save": "@s",
            closeKey: 42, "\u{1b}File\u{1b}Print": "@print", "\u{1b}File\u{1b}New": "",
        ]), [openKey: "@o"])
    }

    func testMisplacedEntriesMoveOnceAndTheAppsOwnWin() throws {
        try withHome { id, home, container, old in
            let defaults = try makeDefaults(in: home)
            try plant([openKey: "@o", closeKey: "@w", "Plain": "@p"], at: old)
            try plant([openKey: "@$o"], at: container)
            let domain = try XCTUnwrap(UserKeyEquivalentStore.containerDomain(
                for: id, home: home, oldFolder: old.deletingLastPathComponent()))
            UserKeyEquivalentStore.moveMisplacedEntries(in: domain, defaults: defaults)
            XCTAssertEqual(UserKeyEquivalentStore.equivalents(in: domain), [openKey: "@$o", closeKey: "@w"])
            XCTAssertEqual(entries(at: old) as? [String: String], ["Plain": "@p"])
        }
    }

    func testAFailedCleanUpDoesNotBringBackRemovedShortcuts() throws {
        try withHome { id, home, _, old in
            let defaults = try makeDefaults(in: home)
            try plant([openKey: "@o"], at: old)
            let domain = try XCTUnwrap(UserKeyEquivalentStore.containerDomain(
                for: id, home: home, oldFolder: old.deletingLastPathComponent()))
            var writes = 0
            UserKeyEquivalentStore.moveMisplacedEntries(in: domain, defaults: defaults) { dictionary, location in
                writes += 1
                return writes == 1 && UserKeyEquivalentStore.write(dictionary, to: location)
            }
            XCTAssertEqual(writes, 2)
            XCTAssertNotNil(entries(at: old))
            XCTAssertTrue(UserKeyEquivalentStore.save(nil, for: openKey, in: domain))
            UserKeyEquivalentStore.moveMisplacedEntries(in: domain, defaults: defaults)
            XCTAssertEqual(UserKeyEquivalentStore.equivalents(in: domain), [:])
        }
    }

    func testAnUnconfirmedMoveKeepsTheOldEntriesAndRunsAgain() throws {
        try withHome { id, home, _, old in
            let defaults = try makeDefaults(in: home)
            try plant([openKey: "@o"], at: old)
            let domain = try XCTUnwrap(UserKeyEquivalentStore.containerDomain(
                for: id, home: home, oldFolder: old.deletingLastPathComponent()))
            // Claims success without writing.
            UserKeyEquivalentStore.moveMisplacedEntries(in: domain, defaults: defaults) { _, _ in true }
            XCTAssertNotNil(entries(at: old))
            UserKeyEquivalentStore.moveMisplacedEntries(in: domain, defaults: defaults)
            XCTAssertEqual(UserKeyEquivalentStore.equivalents(in: domain), [openKey: "@o"])
            XCTAssertNil(entries(at: old))
        }
    }

    func testNothingToMoveLeavesBothFilesAlone() throws {
        try withHome { id, home, container, old in
            let defaults = try makeDefaults(in: home)
            let domain = try XCTUnwrap(UserKeyEquivalentStore.containerDomain(
                for: id, home: home, oldFolder: old.deletingLastPathComponent()))
            UserKeyEquivalentStore.moveMisplacedEntries(in: domain, defaults: defaults) { _, _ in
                XCTFail("nothing to write")
                return false
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: container.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
            // Entries that turn up later weren't written by KeyMinder 1.1.
            try plant([openKey: "@o"], at: old)
            UserKeyEquivalentStore.moveMisplacedEntries(in: domain, defaults: defaults)
            XCTAssertEqual(UserKeyEquivalentStore.equivalents(in: domain), [:])
        }
    }

    func testUpdatingAppShortcutsPreservesOtherEntries() {
        let added = UserKeyEquivalentStore.updating(["Other": 42], key: "Open", value: "@o")
        XCTAssertEqual(added["Open"] as? String, "@o")
        let replaced = UserKeyEquivalentStore.updating(added, key: "Open", value: "@$o")
        XCTAssertEqual(replaced["Open"] as? String, "@$o")
        let removed = UserKeyEquivalentStore.updating(replaced, key: "Open", value: nil)
        XCTAssertNil(removed["Open"])
        XCTAssertEqual(removed["Other"] as? Int, 42)
        XCTAssertTrue(UserKeyEquivalentStore.updating(["Open": "@o"], key: "Open", value: nil).isEmpty)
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
