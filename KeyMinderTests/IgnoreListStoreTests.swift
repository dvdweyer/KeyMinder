// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import KeyMinder

/// Tests `IgnoreListStore.isIgnored(title:patterns:)` — the pure, nonisolated matcher.
final class IgnoreListStoreTests: XCTestCase {

    // MARK: Exact-match fast path

    func testExactMatch() {
        XCTAssertTrue(IgnoreListStore.isIgnored(title: "Minimize", patterns: ["Minimize"]))
    }

    func testExactMatchIsCaseInsensitive() {
        XCTAssertTrue(IgnoreListStore.isIgnored(title: "minimize", patterns: ["MINIMIZE"]))
    }

    func testExactMatchIsDiacriticInsensitive() {
        XCTAssertTrue(IgnoreListStore.isIgnored(title: "Centre", patterns: ["Céntre"]))
    }

    func testExactMatchNoMatch() {
        XCTAssertFalse(IgnoreListStore.isIgnored(title: "Zoom", patterns: ["Minimize"]))
    }

    func testExactMatchDoesNotSubstringMatch() {
        // "Zoom All" should not match a pattern of just "Zoom" under exact-match semantics.
        XCTAssertFalse(IgnoreListStore.isIgnored(title: "Zoom All", patterns: ["Zoom"]))
    }

    // MARK: Wildcard fallback

    func testWildcardStarMatch() {
        XCTAssertTrue(IgnoreListStore.isIgnored(title: "Zoom All Windows", patterns: ["Zoom*"]))
    }

    func testWildcardQuestionMarkMatch() {
        XCTAssertTrue(IgnoreListStore.isIgnored(title: "Tab 1", patterns: ["Tab ?"]))
    }

    func testWildcardIsCaseInsensitive() {
        XCTAssertTrue(IgnoreListStore.isIgnored(title: "MINIMIZE ALL", patterns: ["minimize*"]))
    }

    func testWildcardNoMatch() {
        XCTAssertFalse(IgnoreListStore.isIgnored(title: "Fullscreen", patterns: ["Zoom*"]))
    }

    // MARK: Multiple patterns / empty input

    func testMatchesAnyPatternInList() {
        XCTAssertTrue(IgnoreListStore.isIgnored(title: "Fill", patterns: ["Minimize", "Fill", "Move*"]))
    }

    func testNoPatternsNeverMatches() {
        XCTAssertFalse(IgnoreListStore.isIgnored(title: "Anything", patterns: []))
    }

    func testEmptyTitleNoMatch() {
        XCTAssertFalse(IgnoreListStore.isIgnored(title: "", patterns: ["Minimize"]))
    }

    // MARK: Loading

    private let keys = ["ignoreList", "ignoreListEnabled", "ignoreListShowWhenFiltering"]

    private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let suite = "IgnoreListStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(defaults)
    }

    private func stored(in defaults: UserDefaults) throws -> IgnoreData {
        try JSONDecoder().decode(IgnoreData.self, from: XCTUnwrap(defaults.data(forKey: "ignoreList")))
    }

    @MainActor
    func testFreshStartUsesDefaultRulesWithoutWriting() throws {
        try withDefaults { defaults in
            let store = IgnoreListStore(defaults: defaults)
            store.reload()
            XCTAssertEqual(store.globalTitles, IgnoreData.initial.globalTitles)
            XCTAssertEqual(store.ignoredMenuTitles, ["Apple"])
            XCTAssertFalse(store.isEnabled)
            for key in keys { XCTAssertNil(defaults.object(forKey: key), key) }
        }
    }

    @MainActor
    func testEditsAreStoredTogetherWithTheDefaultRules() throws {
        try withDefaults { defaults in
            let store = IgnoreListStore(defaults: defaults)
            store.isEnabled = true
            store.addGlobal("Zoom")
            store.removeIgnoredMenu(at: [0])

            XCTAssertTrue(defaults.bool(forKey: "ignoreListEnabled"))
            XCTAssertNil(defaults.object(forKey: "ignoreListShowWhenFiltering"))
            let relaunched = IgnoreListStore(defaults: defaults)
            XCTAssertTrue(relaunched.isEnabled)
            XCTAssertEqual(relaunched.globalTitles, IgnoreData.initial.globalTitles + ["Zoom"])
            XCTAssertEqual(relaunched.ignoredMenuTitles, [])
        }
    }

    @MainActor
    func testStoredListIsKeptOnFirstUse() throws {
        try withDefaults { defaults in
            let imported = IgnoreData(globalTitles: ["Zoom"], perApp: ["a.b": ["Copy"]],
                                      appDisplayNames: ["a.b": "B"], ignoredMenuTitles: ["Help"])
            let data = try JSONEncoder().encode(imported)
            defaults.set(data, forKey: "ignoreList")

            let store = IgnoreListStore(defaults: defaults)
            XCTAssertEqual(store.globalTitles, ["Zoom"])
            XCTAssertEqual(store.perApp, ["a.b": ["Copy"]])
            XCTAssertEqual(store.ignoredMenuTitles, ["Help"])
            XCTAssertEqual(defaults.data(forKey: "ignoreList"), data)
        }
    }

    @MainActor
    func testListFromBeforeIgnoredMenusGetsAppleUntilItIsRemoved() throws {
        try withDefaults { defaults in
            defaults.set(Data(#"{"globalTitles":["Zoom"],"perApp":{},"appDisplayNames":{}}"#.utf8), forKey: "ignoreList")
            let store = IgnoreListStore(defaults: defaults)
            XCTAssertEqual(store.globalTitles, ["Zoom"])
            XCTAssertEqual(store.ignoredMenuTitles, ["Apple"])

            store.removeIgnoredMenu(at: [0])
            store.reload()
            XCTAssertEqual(store.ignoredMenuTitles, [])
        }
    }

    @MainActor
    func testReloadWithoutReadableListDropsTheOldOne() throws {
        try withDefaults { defaults in
            let store = IgnoreListStore(defaults: defaults)
            store.addGlobal("Old")
            store.addIgnoredApp(bundleID: "a.b", displayName: "B")

            defaults.removeObject(forKey: "ignoreList")
            store.reload()
            XCTAssertEqual(store.globalTitles, IgnoreData.initial.globalTitles)
            XCTAssertEqual(store.ignoredApps, [:])

            store.addIgnoredApp(bundleID: "c.d", displayName: "D")
            XCTAssertEqual(try stored(in: defaults).ignoredApps, ["c.d": "D"])

            defaults.set(Data("broken".utf8), forKey: "ignoreList")
            store.reload()
            XCTAssertEqual(store.ignoredApps, [:])
        }
    }

    // MARK: Hide and undo

    @MainActor
    func testHideDropsUntouchedDefaultsAndUndoBringsThemBack() throws {
        for bundleID in [nil, "a.b"] {
            try withDefaults { defaults in
                let store = IgnoreListStore(defaults: defaults)
                let hidden = store.hide("Print…", bundleID: bundleID, displayName: "B")
                XCTAssertTrue(store.isEnabled)
                XCTAssertEqual(store.ignoredTitles(for: "a.b"), ["Print…"])
                XCTAssertEqual(store.ignoredTitles(for: "other"), bundleID == nil ? ["Print…"] : [])
                XCTAssertFalse(hidden.activatedOtherRules)

                store.undo(hidden)
                let relaunched = IgnoreListStore(defaults: defaults)
                XCTAssertFalse(relaunched.isEnabled)
                XCTAssertEqual(relaunched.globalTitles, IgnoreData.initial.globalTitles)
                XCTAssertEqual(relaunched.perApp, [:])
                XCTAssertEqual(relaunched.appDisplayNames, [:])
            }
        }
    }

    @MainActor
    func testHideKeepsAnEditedListAndSaysSo() throws {
        try withDefaults { defaults in
            let store = IgnoreListStore(defaults: defaults)
            store.addGlobal("Zoom")
            let edited = store.globalTitles

            let hidden = store.hide("Print…", bundleID: nil, displayName: "B")
            XCTAssertEqual(store.globalTitles, edited + ["Print…"])
            XCTAssertTrue(hidden.activatedOtherRules)

            store.undo(hidden)
            XCTAssertFalse(store.isEnabled)
            XCTAssertEqual(store.globalTitles, edited)
        }
    }

    @MainActor
    func testHideWhileOnKeepsDefaultsAndUndoStaysOn() throws {
        try withDefaults { defaults in
            let store = IgnoreListStore(defaults: defaults)
            store.isEnabled = true
            store.addRule(bundleID: "a.b", displayName: "Old name", title: "Copy")

            let hidden = store.hide("Print…", bundleID: "a.b", displayName: "New name")
            XCTAssertEqual(store.globalTitles, IgnoreData.initial.globalTitles)
            XCTAssertFalse(hidden.activatedOtherRules)

            store.undo(hidden)
            XCTAssertTrue(store.isEnabled)
            XCTAssertEqual(store.perApp, ["a.b": ["Copy"]])
            XCTAssertEqual(store.appDisplayNames, ["a.b": "Old name"])
        }
    }

    @MainActor
    func testUndoKeepsARuleThatWasAlreadyThere() throws {
        try withDefaults { defaults in
            let store = IgnoreListStore(defaults: defaults)
            store.addRule(bundleID: "a.b", displayName: "B", title: "Print…")

            let hidden = store.hide("Print…", bundleID: "a.b", displayName: "B")
            store.undo(hidden)
            XCTAssertEqual(store.perApp, ["a.b": ["Print…"]])
            XCTAssertFalse(store.isEnabled)
        }
    }

    @MainActor
    func testUndoKeepsRulesAddedSince() throws {
        try withDefaults { defaults in
            let store = IgnoreListStore(defaults: defaults)
            let hidden = store.hide("Minimize", bundleID: nil, displayName: "B")
            store.addGlobal("Zoom")
            store.undo(hidden)
            XCTAssertEqual(store.globalTitles, IgnoreData.initial.globalTitles + ["Zoom"])
        }
    }
}
