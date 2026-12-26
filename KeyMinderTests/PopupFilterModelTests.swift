// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import KeyMinder

@MainActor
final class PopupFilterModelTests: XCTestCase {

    // MARK: - Fixtures

    private func makeShortcut(title: String, keys: String) -> Shortcut {
        Shortcut(title: title, keys: keys)
    }

    private func makeSection(_ title: String, shortcuts: [Shortcut]) -> MenuSection {
        MenuSection(title: title, groups: [ShortcutGroup(title: nil, shortcuts: shortcuts)])
    }

    private func makeModel(
        sections: [MenuSection],
        includesWithoutShortcuts: Bool = false
    ) -> PopupFilterModel {
        let app = AppShortcuts(
            appName: "TestApp",
            bundleIdentifier: nil,
            icon: nil,
            sections: sections,
            includesItemsWithoutShortcuts: includesWithoutShortcuts
        )
        let columns: [[MenuSection]] = sections.isEmpty ? [] : [sections]
        return PopupFilterModel(app: app, columns: columns)
    }

    // MARK: - visibleShortcuts

    func testVisibleShortcuts_emptyQuery_returnsAllKeyedShortcuts() {
        let section = makeSection("File", shortcuts: [
            makeShortcut(title: "Save", keys: "⌘S"),
            makeShortcut(title: "Open", keys: "⌘O"),
        ])
        let model = makeModel(sections: [section])
        XCTAssertEqual(model.visibleShortcuts.count, 2)
    }

    func testSelectNext_skipsSeparators() {
        let section = makeSection("File", shortcuts: [
            .separator(),
            makeShortcut(title: "Save", keys: "⌘S"),
            .separator(),
            makeShortcut(title: "Open", keys: "⌘O"),
        ])
        let model = makeModel(sections: [section])
        XCTAssertFalse(model.visibleShortcuts.contains(where: \.isSeparator))
        model.selectNext()
        XCTAssertEqual(model.selectedShortcut?.title, "Save")
        model.selectNext()
        XCTAssertEqual(model.selectedShortcut?.title, "Open")
    }

    func testVisibleShortcuts_excludesEmptyKeys_whenShowsAllItemsFalse() {
        let section = makeSection("File", shortcuts: [
            makeShortcut(title: "Save",      keys: "⌘S"),
            makeShortcut(title: "No Hotkey", keys: ""),
        ])
        // includesWithoutShortcuts=true but query is empty → activeQuery.count < 2 → showsAllItems=false
        let model = makeModel(sections: [section], includesWithoutShortcuts: true)
        XCTAssertEqual(model.visibleShortcuts.count, 1)
        XCTAssertEqual(model.visibleShortcuts[0].title, "Save")
    }

    func testVisibleShortcuts_includesMatchingEmptyKeys_whenShowsAllItemsTrue() {
        let section = makeSection("File", shortcuts: [
            makeShortcut(title: "Export", keys: ""),    // no shortcut; matches "ex"
            makeShortcut(title: "Save",   keys: "⌘S"), // has shortcut; doesn't match "ex"
        ])
        let model = makeModel(sections: [section], includesWithoutShortcuts: true)
        model.query = "ex"  // 2 chars → showsAllItems = true
        XCTAssertEqual(model.visibleShortcuts.count, 1)
        XCTAssertEqual(model.visibleShortcuts[0].title, "Export")
    }

    func testVisibleShortcuts_whitespaceOnlyQuery_treatedAsEmpty() {
        let section = makeSection("File", shortcuts: [
            makeShortcut(title: "Save",      keys: "⌘S"),
            makeShortcut(title: "No Hotkey", keys: ""),
        ])
        let model = makeModel(sections: [section], includesWithoutShortcuts: true)
        model.query = "  "  // trimmed activeQuery is empty → showsAllItems = false
        XCTAssertEqual(model.visibleShortcuts.count, 1)
    }

    func testVisibleShortcuts_updatesOnQueryChange() {
        let section = makeSection("Edit", shortcuts: [
            makeShortcut(title: "Cut",   keys: "⌘X"),
            makeShortcut(title: "Copy",  keys: "⌘C"),
            makeShortcut(title: "Paste", keys: "⌘V"),
        ])
        let model = makeModel(sections: [section])
        XCTAssertEqual(model.visibleShortcuts.count, 3)
        model.query = "cut"
        XCTAssertEqual(model.visibleShortcuts.count, 1)
        XCTAssertEqual(model.visibleShortcuts[0].title, "Cut")
    }

    // MARK: - selectNext / selectPrevious

    func testSelectNext_fromNil_selectsFirst() {
        let section = makeSection("File", shortcuts: [
            makeShortcut(title: "A", keys: "⌘A"),
            makeShortcut(title: "B", keys: "⌘B"),
        ])
        let model = makeModel(sections: [section])
        XCTAssertNil(model.selectedIndex)
        model.selectNext()
        XCTAssertEqual(model.selectedIndex, 0)
    }

    func testSelectNext_wrapsFromLastToFirst() {
        let section = makeSection("File", shortcuts: [
            makeShortcut(title: "A", keys: "⌘A"),
            makeShortcut(title: "B", keys: "⌘B"),
            makeShortcut(title: "C", keys: "⌘C"),
        ])
        let model = makeModel(sections: [section])
        model.selectedIndex = 2
        model.selectNext()
        XCTAssertEqual(model.selectedIndex, 0)
    }

    func testSelectPrevious_fromNil_selectsLast() {
        let section = makeSection("File", shortcuts: [
            makeShortcut(title: "A", keys: "⌘A"),
            makeShortcut(title: "B", keys: "⌘B"),
            makeShortcut(title: "C", keys: "⌘C"),
        ])
        let model = makeModel(sections: [section])
        XCTAssertNil(model.selectedIndex)
        model.selectPrevious()
        XCTAssertEqual(model.selectedIndex, 2)
    }

    func testSelectPrevious_wrapsFromFirstToLast() {
        let section = makeSection("File", shortcuts: [
            makeShortcut(title: "A", keys: "⌘A"),
            makeShortcut(title: "B", keys: "⌘B"),
            makeShortcut(title: "C", keys: "⌘C"),
        ])
        let model = makeModel(sections: [section])
        model.selectedIndex = 0
        model.selectPrevious()
        XCTAssertEqual(model.selectedIndex, 2)
    }

    func testSelectNext_emptyVisible_isNoOp() {
        let model = makeModel(sections: [])
        model.selectNext()
        XCTAssertNil(model.selectedIndex)
    }

    // MARK: - selectedShortcut

    func testSelectedShortcut_nilWhenNoSelection() {
        let section = makeSection("File", shortcuts: [makeShortcut(title: "A", keys: "⌘A")])
        let model = makeModel(sections: [section])
        XCTAssertNil(model.selectedShortcut)
    }

    func testSelectedShortcut_returnsCorrectItem() {
        let section = makeSection("File", shortcuts: [
            makeShortcut(title: "A", keys: "⌘A"),
            makeShortcut(title: "B", keys: "⌘B"),
        ])
        let model = makeModel(sections: [section])
        model.selectedIndex = 1
        XCTAssertEqual(model.selectedShortcut?.title, "B")
    }

    func testActionListRequiresASelection() {
        let model = makeModel(sections: [makeSection("File", shortcuts: [makeShortcut(title: "Save", keys: "⌘S")])])
        XCTAssertFalse(model.canOpenActionList)
        model.selectNext()
        XCTAssertTrue(model.canOpenActionList)
    }

    func testActionListIsNotAvailableWhenTheFilterContainsText() {
        let model = makeModel(sections: [makeSection("File", shortcuts: [makeShortcut(title: "Save", keys: "⌘S")])])
        for query in ["sa", "  "] {
            model.query = query
            model.selectNext()
            XCTAssertNotNil(model.selectedShortcut)
            XCTAssertFalse(model.canOpenActionList)
        }
    }

    // MARK: - displayableCount / matchCount

    func testDisplayableCount_excludesEmptyKeys_byDefault() {
        let section = makeSection("File", shortcuts: [
            makeShortcut(title: "Save",   keys: "⌘S"),
            makeShortcut(title: "Open",   keys: "⌘O"),
            makeShortcut(title: "No Key", keys: ""),
        ])
        let model = makeModel(sections: [section], includesWithoutShortcuts: true)
        // query empty → showsAllItems false → only keyed items counted
        XCTAssertEqual(model.displayableCount, 2)
    }

    func testMatchCount_withQuery() {
        let section = makeSection("File", shortcuts: [
            makeShortcut(title: "Save",    keys: "⌘S"),
            makeShortcut(title: "Save As", keys: "⇧⌘S"),
            makeShortcut(title: "Open",    keys: "⌘O"),
        ])
        let model = makeModel(sections: [section])
        model.query = "save"
        XCTAssertEqual(model.matchCount, 2)
    }

    func testMatchCount_noMatch_returnsZero() {
        let section = makeSection("File", shortcuts: [makeShortcut(title: "Save", keys: "⌘S")])
        let model = makeModel(sections: [section])
        model.query = "xyz"
        XCTAssertEqual(model.matchCount, 0)
    }

    func testCountsRespectDeactivatedSystemShortcutsSetting() {
        let defaults = UserDefaults.standard
        let key = "showDeactivatedSystemShortcuts"
        let prior = defaults.object(forKey: key)
        defer { defaults.set(prior, forKey: key) }
        let section = makeSection("System", shortcuts: [
            Shortcut(title: "Move Left", keys: "⌃←", isDisabled: true),
        ])
        let model = makeModel(sections: [section])
        defaults.showDeactivatedSystemShortcuts = false
        XCTAssertEqual(model.displayableCount, 0)
        XCTAssertEqual(model.matchCount, 0)
        defaults.showDeactivatedSystemShortcuts = true
        model.heldModifiers = ["⌘"]
        XCTAssertEqual(model.displayableCount, 1)
        XCTAssertEqual(model.matchCount, 1)
        model.query = "right"
        XCTAssertEqual(model.matchCount, 0)
    }

    // MARK: - always-shown favourites

    /// Runs `body` with "Always show favourites" on and `pinned` as a favourite, then puts the
    /// stored values back.
    private func withPinnedFavourite(_ pinned: Shortcut, then body: () -> Void) {
        let defaults = UserDefaults.standard
        let keys = ["alwaysShowFavourites", "pinnedShortcuts"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
            FavouritesStore.shared.reload()
        }
        defaults.set([String](), forKey: "pinnedShortcuts")
        FavouritesStore.shared.reload()
        defaults.alwaysShowFavourites = true
        FavouritesStore.shared.toggle(pinned, appID: "TestApp")
        body()
    }

    private func makeRunnable(title: String, keys: String) -> Shortcut {
        Shortcut(title: title, keys: keys, axElement: AXUIElementCreateSystemWide(), isDisabled: false)
    }

    func testReturn_skipsPinnedFavouriteThatDoesNotMatch() {
        let pinned = makeRunnable(title: "New Window", keys: "⌘N")
        let section = makeSection("File", shortcuts: [pinned, makeRunnable(title: "Print…", keys: "⌘P")])
        withPinnedFavourite(pinned) {
            let model = makeModel(sections: [section])
            model.query = "print"
            XCTAssertEqual(model.visibleShortcuts.map(\.title), ["New Window", "Print…"])
            XCTAssertEqual(model.returnShortcut?.title, "Print…")
            XCTAssertEqual(model.matchCount, 1)
            XCTAssertEqual(model.displayableCount, 2)
            XCTAssertFalse(model.hasNoMatches)
        }
    }

    func testReturn_respectsTheModifierFilterForPinnedFavourites() {
        let pinned = makeRunnable(title: "Save", keys: "⌘S")
        let section = makeSection("File", shortcuts: [pinned, makeRunnable(title: "Save As…", keys: "⇧⌘S")])
        withPinnedFavourite(pinned) {
            let model = makeModel(sections: [section])
            model.query = "save"
            XCTAssertEqual(model.returnShortcut?.title, "Save")
            model.toggleModifier("⇧")
            model.toggleModifier("⌘")
            XCTAssertEqual(model.returnShortcut?.title, "Save As…")
        }
    }

    func testReturn_runsNothingWhenOnlyPinnedFavouritesAreLeft() {
        let pinned = makeRunnable(title: "New Window", keys: "⌘N")
        withPinnedFavourite(pinned) {
            let model = makeModel(sections: [makeSection("File", shortcuts: [pinned])])
            model.query = "xyz"
            XCTAssertEqual(model.visibleShortcuts.map(\.title), ["New Window"])
            XCTAssertNil(model.returnShortcut)
            XCTAssertEqual(model.matchCount, 0)
            XCTAssertTrue(model.hasNoMatches)
        }
    }

    func testReturn_runsASelectedFavouriteThatDoesNotMatch() {
        let pinned = makeRunnable(title: "New Window", keys: "⌘N")
        let section = makeSection("File", shortcuts: [pinned, makeRunnable(title: "Print…", keys: "⌘P")])
        withPinnedFavourite(pinned) {
            let model = makeModel(sections: [section])
            model.query = "print"
            model.selectNext()
            XCTAssertEqual(model.returnShortcut?.title, "New Window")
        }
    }

    // MARK: - returnTarget

    func testReturnTarget_followsTheFilterAndGivesWayToASelection() {
        let section = makeSection("File", shortcuts: [
            makeRunnable(title: "New Window", keys: "⌘N"),
            makeRunnable(title: "Print…", keys: "⌘P"),
            makeRunnable(title: "Page Setup…", keys: "⇧⌘P"),
        ])
        let model = makeModel(sections: [section])
        XCTAssertNil(model.returnTarget)
        model.query = "p"
        XCTAssertEqual(model.returnTarget?.title, "Print…")
        XCTAssertFalse(model.canOpenActionList)
        model.query = "pa"
        XCTAssertEqual(model.returnTarget?.title, "Page Setup…")
        XCTAssertEqual(model.returnTarget, model.returnShortcut)
        model.selectNext()
        XCTAssertNil(model.returnTarget)
        XCTAssertNotNil(model.returnShortcut)
        model.query = ""
        XCTAssertNil(model.returnTarget)
    }

    func testReturnTarget_hiddenWhileRecordingOrDisambiguating() {
        let print = makeRunnable(title: "Print…", keys: "⌘P")
        let model = makeModel(sections: [makeSection("File", shortcuts: [print])])
        model.query = "print"
        model.recording = ShortcutRecording(shortcutID: print.id)
        XCTAssertNil(model.returnTarget)
        model.recording = nil
        model.disambiguation = DisambiguationState(shortcuts: [print], appName: "TestApp", keyMinderAction: nil)
        XCTAssertNil(model.returnTarget)
        model.disambiguation = nil
        XCTAssertEqual(model.returnTarget, print)
    }

    // MARK: - query change resets selectedIndex

    func testQueryChange_resetsSelectedIndex() {
        let section = makeSection("File", shortcuts: [makeShortcut(title: "Save", keys: "⌘S")])
        let model = makeModel(sections: [section])
        model.selectedIndex = 0
        model.query = "x"
        XCTAssertNil(model.selectedIndex)
    }

    func testSameQueryAssignment_doesNotResetSelectedIndex() {
        let section = makeSection("File", shortcuts: [makeShortcut(title: "Save", keys: "⌘S")])
        let model = makeModel(sections: [section])
        model.selectedIndex = 0
        model.query = ""  // same as initial value — guard oldValue != query fires
        XCTAssertEqual(model.selectedIndex, 0)
    }

    // MARK: - modifierFilter (exact-match)

    func testModifierFilter_commandOnly_showsExactMatches() {
        let section = makeSection("File", shortcuts: [
            makeShortcut(title: "Save",    keys: "⌘S"),    // ⌘ only — should match
            makeShortcut(title: "Save As", keys: "⇧⌘S"),   // ⌘ + ⇧ — should not match
            makeShortcut(title: "Open",    keys: "⌘O"),    // ⌘ only — should match
            makeShortcut(title: "Undo",    keys: "⌃Z"),    // ⌃ only — should not match
        ])
        let model = makeModel(sections: [section])
        model.heldModifiers = ["⌘"]
        XCTAssertEqual(model.visibleShortcuts.map(\.title), ["Save", "Open"])
    }

    func testModifierFilter_twoModifiers_requiresBothExactly() {
        let section = makeSection("Edit", shortcuts: [
            makeShortcut(title: "Save As",     keys: "⇧⌘S"),   // exact ⇧⌘ — match
            makeShortcut(title: "Save",        keys: "⌘S"),    // ⌘ only — no match
            makeShortcut(title: "Triple",      keys: "⌃⇧⌘T"),  // three modifiers — no match
        ])
        let model = makeModel(sections: [section])
        model.heldModifiers = ["⇧", "⌘"]
        XCTAssertEqual(model.visibleShortcuts.map(\.title), ["Save As"])
    }

    func testModifierFilter_empty_showsAll() {
        let section = makeSection("File", shortcuts: [
            makeShortcut(title: "Save", keys: "⌘S"),
            makeShortcut(title: "Open", keys: "⌥⌘O"),
        ])
        let model = makeModel(sections: [section])
        model.heldModifiers = []
        XCTAssertEqual(model.visibleShortcuts.count, 2)
    }

    func testHeldModifiers_resetsSelectedIndex() {
        let section = makeSection("File", shortcuts: [makeShortcut(title: "Save", keys: "⌘S")])
        let model = makeModel(sections: [section])
        model.selectedIndex = 0
        model.heldModifiers = ["⌘"]
        XCTAssertNil(model.selectedIndex)
    }

    func testHeldModifiers_sameValueAssignment_doesNotResetSelectedIndex() {
        let section = makeSection("File", shortcuts: [makeShortcut(title: "Save", keys: "⌘S")])
        let model = makeModel(sections: [section])
        model.selectedIndex = 0
        model.heldModifiers = []  // same as initial — guard fires
        XCTAssertEqual(model.selectedIndex, 0)
    }

    func testMatchCount_withModifierFilter() {
        let section = makeSection("File", shortcuts: [
            makeShortcut(title: "Save",    keys: "⌘S"),
            makeShortcut(title: "Save As", keys: "⇧⌘S"),
            makeShortcut(title: "Open",    keys: "⌘O"),
        ])
        let model = makeModel(sections: [section])
        model.heldModifiers = ["⌘"]
        XCTAssertEqual(model.matchCount, 2)
    }

    func testMatchCount_modifierAndTextQuery_intersects() {
        let section = makeSection("File", shortcuts: [
            makeShortcut(title: "Save",    keys: "⌘S"),
            makeShortcut(title: "Open",    keys: "⌘O"),
            makeShortcut(title: "Save As", keys: "⇧⌘S"),
        ])
        let model = makeModel(sections: [section])
        model.heldModifiers = ["⌘"]
        model.query = "save"
        XCTAssertEqual(model.matchCount, 1)
        XCTAssertEqual(model.visibleShortcuts[0].title, "Save")
    }

    func testToggleModifier_addsAndRemoves() {
        let model = makeModel(sections: [])
        XCTAssertFalse(model.hasModifierFilter)
        model.toggleModifier("⌘")
        XCTAssertTrue(model.modifierFilter.contains("⌘"))
        model.toggleModifier("⌘")
        XCTAssertFalse(model.hasModifierFilter)
    }

    func testModifierFilter_unionOfToggledAndHeld() {
        let section = makeSection("File", shortcuts: [
            makeShortcut(title: "Save",    keys: "⌘S"),    // ⌘ only
            makeShortcut(title: "Save As", keys: "⇧⌘S"),   // ⇧⌘
            makeShortcut(title: "Undo",    keys: "⌃Z"),    // ⌃ only
        ])
        let model = makeModel(sections: [section])
        model.toggleModifier("⌘")   // persistent: ⌘
        model.heldModifiers = ["⇧", "⌘"]  // held: ⇧⌘ — union = ⇧⌘
        // exact match against union {⌘, ⇧}
        XCTAssertEqual(model.visibleShortcuts.map(\.title), ["Save As"])
    }

    func testHeldFilter_shiftAloneIsNoFilter() {
        XCTAssertEqual(PopupFilterModel.heldFilter(for: ["⇧"]), [])
        XCTAssertEqual(PopupFilterModel.heldFilter(for: []), [])
        XCTAssertEqual(PopupFilterModel.heldFilter(for: ["⌘"]), ["⌘"])
        XCTAssertEqual(PopupFilterModel.heldFilter(for: ["⇧", "⌘"]), ["⇧", "⌘"])
    }

    func testShiftTab_stepsBackWhileShiftIsHeld() {
        let section = makeSection("File", shortcuts: [
            makeShortcut(title: "New",  keys: "⌘N"),
            makeShortcut(title: "Open", keys: "⌘O"),
            makeShortcut(title: "Save", keys: "⌘S"),
        ])
        let model = makeModel(sections: [section])
        model.selectNext()
        model.selectNext()
        model.selectNext()
        model.heldModifiers = PopupFilterModel.heldFilter(for: ["⇧"])
        model.selectPrevious()
        XCTAssertEqual(model.selectedShortcut?.title, "Open")
        XCTAssertEqual(model.visibleShortcuts.count, 3)
        model.heldModifiers = PopupFilterModel.heldFilter(for: [])
        XCTAssertEqual(model.selectedShortcut?.title, "Open")
    }

    func testShiftToggle_stillFiltersToShiftOnly() {
        let section = makeSection("Edit", shortcuts: [
            makeShortcut(title: "Next", keys: "⇧F3"),
            makeShortcut(title: "Copy", keys: "⌘C"),
        ])
        let model = makeModel(sections: [section])
        model.toggleModifier("⇧")
        XCTAssertEqual(model.visibleShortcuts.map(\.title), ["Next"])
    }

    func testHasToggledModifiers_falseWhenOnlyHeld() {
        let model = makeModel(sections: [])
        model.heldModifiers = ["⌘"]
        XCTAssertFalse(model.hasToggledModifiers)
        XCTAssertTrue(model.hasModifierFilter)
    }

    func testClearToggledModifiers_leavesHeldIntact() {
        let section = makeSection("File", shortcuts: [makeShortcut(title: "Save", keys: "⌘S")])
        let model = makeModel(sections: [section])
        model.toggleModifier("⌘")
        model.heldModifiers = ["⌘"]
        model.clearToggledModifiers()
        XCTAssertFalse(model.hasToggledModifiers)
        // heldModifiers still active — filter is still {⌘}
        XCTAssertTrue(model.hasModifierFilter)
        XCTAssertEqual(model.visibleShortcuts.map(\.title), ["Save"])
    }

    // MARK: - showWhenFiltering

    private var savedRequireFilter = false
    /// Raw UserDefaults values of every key these tests write (directly, or via
    /// IgnoreListStore's didSet). The test host is the real app with the user's real
    /// prefs domain, so an originally-absent key must be removed again, not left as an
    /// explicit `false` (which SettingsSync would treat as a change and push to iCloud).
    private static let touchedKeys = ["requireFilterForAllMenuItems",
                                      "popupTipIndex", "ignoreList", "ignoreListEnabled", "ignoreListShowWhenFiltering"]
    private var savedRawDefaults: [String: Any] = [:]

    override func setUp() {
        super.setUp()
        savedRawDefaults = [:]
        for key in Self.touchedKeys {
            if let value = UserDefaults.standard.object(forKey: key) { savedRawDefaults[key] = value }
        }
        savedRequireFilter      = UserDefaults.standard.requireFilterForAllMenuItems
        // Tests that check showsAllItems behaviour depend on requireFilterForAllMenuItems
        // being on so that an empty / short query does not enable all-entries mode.
        UserDefaults.standard.requireFilterForAllMenuItems = true
    }

    override func tearDown() {
        UserDefaults.standard.requireFilterForAllMenuItems = savedRequireFilter
        for key in Self.touchedKeys {
            if let value = savedRawDefaults[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        IgnoreListStore.shared.reload()
        super.tearDown()
    }

    func testVisibleShortcuts_showWhenFiltering_ignoredHiddenWhileIdle() {
        IgnoreListStore.shared.isEnabled      = true
        IgnoreListStore.shared.showWhenFiltering = true
        IgnoreListStore.shared.globalTitles   = ["Minimize"]

        let section = makeSection("Window", shortcuts: [
            makeShortcut(title: "Minimize",   keys: "⌘M"),
            makeShortcut(title: "New Window", keys: "⌘N"),
        ])
        let model = makeModel(sections: [section])
        // Empty query: "Minimize" is ignored and must be absent from the navigable set.
        XCTAssertEqual(model.visibleShortcuts.map(\.title), ["New Window"])
    }

    func testVisibleShortcuts_showWhenFiltering_ignoredRevealedWhenQueryMatches() {
        IgnoreListStore.shared.isEnabled      = true
        IgnoreListStore.shared.showWhenFiltering = true
        IgnoreListStore.shared.globalTitles   = ["Minimize"]

        let section = makeSection("Window", shortcuts: [
            makeShortcut(title: "Minimize",   keys: "⌘M"),
            makeShortcut(title: "New Window", keys: "⌘N"),
        ])
        let model = makeModel(sections: [section])
        model.query = "mini"
        // "Minimize" matches the query and is revealed as a fully-interactive result.
        XCTAssertEqual(model.visibleShortcuts.map(\.title), ["Minimize"])
    }

    func testVisibleShortcuts_showWhenFiltering_nonMatchingQueryKeepsIgnoredHidden() {
        IgnoreListStore.shared.isEnabled      = true
        IgnoreListStore.shared.showWhenFiltering = true
        IgnoreListStore.shared.globalTitles   = ["Minimize"]

        let section = makeSection("Window", shortcuts: [
            makeShortcut(title: "Minimize",   keys: "⌘M"),
            makeShortcut(title: "New Window", keys: "⌘N"),
        ])
        let model = makeModel(sections: [section])
        model.query = "new"
        // "Minimize" doesn't match "new" and must stay absent.
        XCTAssertEqual(model.visibleShortcuts.map(\.title), ["New Window"])
    }

    func testVisibleShortcuts_showWhenFiltering_disabled_ignoredNotHidden() {
        IgnoreListStore.shared.isEnabled      = false
        IgnoreListStore.shared.showWhenFiltering = true
        IgnoreListStore.shared.globalTitles   = ["Minimize"]

        let section = makeSection("Window", shortcuts: [
            makeShortcut(title: "Minimize",   keys: "⌘M"),
            makeShortcut(title: "New Window", keys: "⌘N"),
        ])
        let model = makeModel(sections: [section])
        // Ignore list is off: "Minimize" is treated like any other shortcut.
        XCTAssertEqual(model.visibleShortcuts.count, 2)
    }

    func testMatchCount_showWhenFiltering_includesRevealedIgnoredItems() {
        IgnoreListStore.shared.isEnabled      = true
        IgnoreListStore.shared.showWhenFiltering = true
        IgnoreListStore.shared.globalTitles   = ["Minimize"]

        let section = makeSection("Window", shortcuts: [
            makeShortcut(title: "Minimize",  keys: "⌘M"),
            makeShortcut(title: "Miniature", keys: "⌘A"),
            makeShortcut(title: "New Window", keys: "⌘N"),
        ])
        let model = makeModel(sections: [section])
        model.query = "mini"
        // Both "Minimize" (ignored but revealed) and "Miniature" (not ignored) match.
        XCTAssertEqual(model.matchCount, 2)
        XCTAssertEqual(model.displayableCount, 3)
        XCTAssertEqual(model.visibleShortcuts.map(\.title), ["Minimize", "Miniature"])
    }

    func testDisplayableCount_showWhenFiltering_excludesIgnoredItems() {
        IgnoreListStore.shared.isEnabled      = true
        IgnoreListStore.shared.showWhenFiltering = true
        IgnoreListStore.shared.globalTitles   = ["Minimize"]

        let section = makeSection("Window", shortcuts: [
            makeShortcut(title: "Minimize",   keys: "⌘M"),
            makeShortcut(title: "New Window", keys: "⌘N"),
        ])
        let model = makeModel(sections: [section])
        // "Minimize" is always excluded from the displayable denominator.
        XCTAssertEqual(model.displayableCount, 1)
    }

    // MARK: - Hiding a command

    func testHideCommand_removesTheRowAndUndoBringsItBack() {
        IgnoreListStore.shared.isEnabled = true
        IgnoreListStore.shared.showWhenFiltering = false
        let element = AXUIElementCreateSystemWide()
        let print = Shortcut(title: "Print…", keys: "⌘P", axElement: element, isDisabled: false)
        let save = Shortcut(title: "Save", keys: "⌘S", axElement: element, isDisabled: false)
        let model = makeModel(sections: [makeSection("File", shortcuts: [print, save])])
        var changes = 0
        model.onMenuDataChanged = { changes += 1 }

        model.hideCommand(print, inAllApps: true)
        XCTAssertEqual(model.visibleShortcuts.map(\.title), ["Save"])
        XCTAssertEqual(model.lastHidden?.title, "Print…")

        model.undoHide()
        XCTAssertEqual(model.visibleShortcuts.map(\.title), ["Print…", "Save"])
        XCTAssertNil(model.lastHidden)
        XCTAssertFalse(IgnoreListStore.shared.globalTitles.contains("Print…"))
        XCTAssertEqual(changes, 2)

        model.hideCommand(print, inAllApps: true)
        model.dismissHiddenNotice()
        XCTAssertNil(model.lastHidden)
        XCTAssertEqual(model.visibleShortcuts.map(\.title), ["Save"])
    }

    // MARK: - Action list

    func testOpenActionList_offersTheSelectedRowAndBlocksASecondOne() {
        let model = makeModel(sections: [makeSection("File", shortcuts: [
            makeRunnable(title: "New", keys: "⌘N"), makeRunnable(title: "Print…", keys: "⌘P"),
        ])])
        model.openActionList()
        XCTAssertNil(model.actionList)

        model.selectedIndex = 1
        model.openActionList()
        XCTAssertEqual(model.actionList?.shortcut.title, "Print…")
        XCTAssertEqual(model.actionList?.focused, .run)
        XCTAssertFalse(model.canOpenActionList)
    }

    // MARK: - Tips

    func testTips_continueForUsersWhoFinishedTheFirstThree() {
        UserDefaults.standard.popupTipIndex = 3
        let model = makeModel(sections: [])
        XCTAssertEqual(model.currentTip, .returnKey)
        model.advanceTip()
        XCTAssertEqual(model.currentTip, .actions)
        model.advanceTip()
        XCTAssertNil(model.currentTip)
    }

    // MARK: - Moving between columns

    private func makeColumnsModel() -> PopupFilterModel {
        func section(_ name: String, _ count: Int) -> MenuSection {
            makeSection(name, shortcuts: (1...count).map { makeShortcut(title: "\(name)\($0)", keys: "⌘\($0)") })
        }
        let columns = [[section("a", 3), section("b", 3)], [section("c", 8)], [section("d", 2)]]
        let app = AppShortcuts(appName: "TestApp", bundleIdentifier: nil, icon: nil,
                               sections: columns.flatMap { $0 }, includesItemsWithoutShortcuts: false)
        return PopupFilterModel(app: app, columns: columns)
    }

    private func select(_ title: String, in model: PopupFilterModel) {
        model.selectedIndex = model.visibleShortcuts.firstIndex { $0.title == title }
    }

    func testSelectColumn_staysAtTheSameHeightAndWraps() {
        let model = makeColumnsModel()
        model.selectColumn(after: true)
        XCTAssertEqual(model.selectedShortcut?.title, "a1")

        select("a2", in: model)
        for expected in ["c2", "d2", "a2"] {
            model.selectColumn(after: true)
            XCTAssertEqual(model.selectedShortcut?.title, expected)
        }
        for expected in ["d2", "c2", "a2"] {
            model.selectColumn(after: false)
            XCTAssertEqual(model.selectedShortcut?.title, expected)
        }
        // The second section's header and gap push "b1" down from the 4th row to about the 6th.
        select("b1", in: model)
        model.selectColumn(after: true)
        XCTAssertEqual(model.selectedShortcut?.title, "c6")
        model.selectColumn(after: true)
        XCTAssertEqual(model.selectedShortcut?.title, "d2")
    }

    func testSelectColumn_skipsColumnsWithoutMatches() {
        let model = makeColumnsModel()
        model.query = "2"
        XCTAssertFalse(model.movesBetweenColumns, "the arrows edit the text until a row is selected")
        model.selectNext()
        XCTAssertTrue(model.movesBetweenColumns)
        XCTAssertEqual(model.selectedShortcut?.title, "a2")

        model.query = "3"
        select("b3", in: model)
        for expected in ["c3", "a3"] {
            model.selectColumn(after: true)
            XCTAssertEqual(model.selectedShortcut?.title, expected)
        }
    }

    func testSelectColumn_staysPutInASingleColumn() {
        let model = makeModel(sections: [makeSection("File", shortcuts: [
            makeShortcut(title: "A", keys: "⌘A"), makeShortcut(title: "B", keys: "⌘B"),
        ])])
        model.selectedIndex = 1
        model.selectColumn(after: true)
        XCTAssertEqual(model.selectedIndex, 1)
    }
}
