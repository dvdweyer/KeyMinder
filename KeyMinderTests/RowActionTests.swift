// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
import ApplicationServices
@testable import KeyMinder

final class RowActionTests: XCTestCase {
    private var menuItem: Shortcut {
        var shortcut = Shortcut(title: "Print…", keys: "⌘P", axElement: AXUIElementCreateSystemWide(), isDisabled: false)
        shortcut.parents = ["File"]
        return shortcut
    }

    private func editor(needsFullDiskAccess: Bool = false, customized: Bool = false) -> NativeShortcutEditor {
        let keys = customized ? UserKeyEquivalent.menuPathKey(for: menuItem).map { [$0] } ?? [] : []
        return NativeShortcutEditor(needsFullDiskAccess: needsFullDiskAccess, customizedKeys: Set(keys),
                                    record: { _ in }, restoreDefault: { _ in })
    }

    private func actions(_ shortcut: Shortcut, appName: String? = "TextEdit", canHide: Bool = true,
                         editor: NativeShortcutEditor? = nil, hasCustomShortcuts: Bool = false) -> [RowAction] {
        RowAction.list(for: shortcut, appName: appName, isFavourite: false, canHide: canHide,
                       editing: RowEditing(shortcut, editor: editor, hasCustomShortcuts: hasCustomShortcuts))
    }

    func testMenuItemWithACustomizedShortcutGetsEverything() {
        XCTAssertEqual(actions(menuItem, editor: editor(customized: true), hasCustomShortcuts: true), [
            .run, .toggleFavourite(isFavourite: false), .copy, .hide(inApp: "TextEdit"), .hideInAllApps,
            .setShortcut(hasShortcut: true), .restoreDefault, .export, .settings, .cancel,
        ])
    }

    func testSystemShortcutCantRunHideOrChange() {
        let system = Shortcut(title: "Mission Control", keys: "⌃↑")
        XCTAssertEqual(actions(system, canHide: false, editor: editor(), hasCustomShortcuts: true),
                       [.toggleFavourite(isFavourite: false), .copy, .export, .settings, .cancel])
    }

    func testAppWithoutBundleIDHidesOnlyEverywhere() {
        XCTAssertEqual(actions(menuItem, appName: nil),
                       [.run, .toggleFavourite(isFavourite: false), .copy, .hideInAllApps, .export, .settings, .cancel])
    }

    func testCustomShortcutsCoversWhatKeyMinderCantEdit() {
        XCTAssertTrue(actions(menuItem, hasCustomShortcuts: true).contains(.customize))
        XCTAssertTrue(actions(menuItem, editor: editor(needsFullDiskAccess: true), hasCustomShortcuts: true).contains(.customize))
        XCTAssertFalse(actions(menuItem, editor: editor(), hasCustomShortcuts: true).contains(.customize))
        XCTAssertFalse(actions(menuItem, editor: editor(needsFullDiskAccess: true)).contains(.customize))
    }

    func testFocusWrapsAround() {
        var list = RowActionList(shortcut: menuItem, actions: actions(menuItem))
        XCTAssertEqual(list.focused, .run)
        list.moveFocus(backwards: true)
        XCTAssertEqual(list.focused, .cancel)
        list.moveFocus(backwards: false)
        XCTAssertEqual(list.focused, .run)
    }
}
