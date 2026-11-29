// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import KeyMinder

final class ConflictDetectorTests: XCTestCase {

    private func app(_ sections: [MenuSection]) -> AppShortcuts {
        AppShortcuts(appName: "TestApp", bundleIdentifier: nil, icon: nil,
                     sections: sections, includesItemsWithoutShortcuts: false)
    }

    private func section(_ shortcuts: [Shortcut]) -> MenuSection {
        MenuSection(title: "Menu", groups: [ShortcutGroup(title: nil, shortcuts: shortcuts)])
    }

    func testNoShortcuts_noConflicts() {
        let a = app([section([])])
        XCTAssertTrue(a.conflictingKeys.isEmpty)
    }

    func testAllUnique_noConflicts() {
        let a = app([section([
            Shortcut(title: "New",  keys: "⌘N"),
            Shortcut(title: "Open", keys: "⌘O"),
            Shortcut(title: "Save", keys: "⌘S"),
        ])])
        XCTAssertTrue(a.conflictingKeys.isEmpty)
    }

    func testTwoShortcutsShareKey_bothFlagged() {
        let a = app([section([
            Shortcut(title: "New",      keys: "⌘N"),
            Shortcut(title: "Also New", keys: "⌘N"),
            Shortcut(title: "Open",     keys: "⌘O"),
        ])])
        XCTAssertEqual(a.conflictingKeys, ["⌘N"])
    }

    func testThreeShortcutsShareKey_keyFlaggedOnce() {
        let a = app([section([
            Shortcut(title: "A", keys: "⌘K"),
            Shortcut(title: "B", keys: "⌘K"),
            Shortcut(title: "C", keys: "⌘K"),
        ])])
        XCTAssertEqual(a.conflictingKeys, ["⌘K"])
    }

    func testGreyedOutItemNotCounted() {
        var greyed = Shortcut(title: "Paste and Match Style", keys: "⌥⇧⌘V")
        greyed.isGreyedOut = true
        let a = app([section([Shortcut(title: "Paste Style", keys: "⌥⇧⌘V"), greyed])])
        XCTAssertTrue(a.conflictingKeys.isEmpty)
    }

    func testConflictAcrossSections() {
        let s1 = section([Shortcut(title: "Cut",   keys: "⌘X")])
        let s2 = section([Shortcut(title: "Close", keys: "⌘X")])
        let a = app([s1, s2])
        XCTAssertEqual(a.conflictingKeys, ["⌘X"])
    }

    func testEmptyKeysNotFlagged() {
        // Items without a key binding (all-entries mode) must not count as conflicts,
        // even when two such items have the same empty string.
        let a = app([section([
            Shortcut(title: "No-key A", keys: ""),
            Shortcut(title: "No-key B", keys: ""),
        ])])
        XCTAssertTrue(a.conflictingKeys.isEmpty)
    }

    func testMixedEmptyAndConflicting() {
        let a = app([section([
            Shortcut(title: "No-key", keys: ""),
            Shortcut(title: "Alpha",  keys: "⌘A"),
            Shortcut(title: "Also A", keys: "⌘A"),
        ])])
        XCTAssertEqual(a.conflictingKeys, ["⌘A"])
    }

    // MARK: - Not counted

    func testDisabledShortcutNotFlagged() {
        let a = app([section([
            Shortcut(title: "Switch to Desktop 1", keys: "⌃1", isDisabled: true),
            Shortcut(title: "Tab 1", keys: "⌃1"),
        ])])
        XCTAssertTrue(a.conflictingKeys.isEmpty)
    }

    func testIgnoredItemsNotFlagged() {
        let a = app([section([
            Shortcut(title: "Hidden", keys: "⌘H"),
            Shortcut(title: "Hide App", keys: "⌘H"),
        ])])
        XCTAssertTrue(a.conflicts(hiddenPatterns: ["Hidden"]).isEmpty)
        XCTAssertEqual(Set(a.conflicts().keys), ["⌘H"])
    }

    func testAppShortcutsGroupNotFlagged() {
        // An "All Applications" App Shortcut renames the menu item it targets, so the
        // scraped item already shows its keys; the two are one command.
        let menu = section([Shortcut(title: "Export", keys: "⌥⌘E")])
        let system = MenuSection(title: "System", groups: [
            ShortcutGroup(title: SystemShortcutsProvider.appShortcutsGroupTitle,
                          shortcuts: [Shortcut(title: "File › Export", keys: "⌥⌘E")]),
        ])
        XCTAssertTrue(app([menu, system]).conflictingKeys.isEmpty)
    }

    // MARK: - Tooltip

    private func menuItem(_ title: String, _ keys: String, in parents: [String]) -> Shortcut {
        var s = Shortcut(title: title, keys: keys)
        s.parents = parents
        return s
    }

    func testHelpNamesTheOtherCommands() throws {
        let export = menuItem("Export", "⌘E", in: ["File"])
        let share = menuItem("Email", "⌘E", in: ["File", "Share"])
        let entries = try XCTUnwrap(app([section([export, share])]).conflicts()["⌘E"])
        let help = try XCTUnwrap(Shortcut.conflictHelp(for: export.id, among: entries))
        XCTAssertTrue(help.contains("Email (File › Share)"), help)
        XCTAssertFalse(help.contains("Export"), help)
    }

    func testHelpForAppItemShadowedBySystemShortcut() throws {
        let item = menuItem("Spaces", "⌃↑", in: ["View"])
        let mc = Shortcut(title: "Mission Control", keys: "⌃↑")
        let system = MenuSection(title: "System", groups: [ShortcutGroup(title: "Mission Control", shortcuts: [mc])])
        let entries = try XCTUnwrap(app([section([item]), system]).conflicts()["⌃↑"])

        let appHelp = try XCTUnwrap(Shortcut.conflictHelp(for: item.id, among: entries))
        XCTAssertTrue(appHelp.contains("Mission Control (System › Mission Control)"), appHelp)
        XCTAssertNotEqual(appHelp, Shortcut.conflictHelp(for: mc.id, among: entries))
        let systemHelp = try XCTUnwrap(Shortcut.conflictHelp(for: mc.id, among: entries))
        XCTAssertTrue(systemHelp.contains("Spaces (View)"), systemHelp)
    }

    func testNoHelpForUnlistedShortcut() {
        let a = Shortcut(title: "A", keys: "⌘A"), b = Shortcut(title: "B", keys: "⌘A")
        let entries = app([section([a, b])]).conflicts()["⌘A"] ?? []
        XCTAssertNil(Shortcut.conflictHelp(for: UUID(), among: entries))
    }
}
