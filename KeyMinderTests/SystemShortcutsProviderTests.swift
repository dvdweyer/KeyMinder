// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import KeyMinder

final class SystemShortcutsProviderTests: XCTestCase {

    private func title(_ raw: String) -> String {
        SystemShortcutsProvider.displayTitle(forUserKeyEquivalentKey: raw)
    }

    func testPlainTitle_unchanged() {
        XCTAssertEqual(title("Save As…"), "Save As…")
    }

    func testMenuPath_twoLevels() {
        XCTAssertEqual(title("\u{1b}File\u{1b}Save"), "File › Save")
    }

    func testMenuPath_threeLevels() {
        XCTAssertEqual(title("\u{1b}Format\u{1b}Font\u{1b}Bold"), "Format › Font › Bold")
    }

    func testMenuPath_emptyComponentsDropped() {
        XCTAssertEqual(title("\u{1b}File\u{1b}\u{1b}Save\u{1b}"), "File › Save")
    }

    func testMenuPath_onlySeparators_isEmpty() {
        XCTAssertEqual(title("\u{1b}\u{1b}"), "")
    }

    func testMenuPath_componentsSanitized() {
        XCTAssertEqual(title("\u{1b}Fi\u{202E}le\u{1b}Sa\u{07}ve"), "File › Save")
    }

    // MARK: - Bundled defaults

    func testDefaultKeysAndState() {
        // As the Window Server reports them on macOS 27.3.1.
        let on = [79: "⌃←", 81: "⌃→", 13: "⌃F7", 52: "⌥⌘D", 98: "⇧⌘/", 162: "⌥⌘F5"]
        let off = [15: "⌥⌘8", 17: "⌥⌘=", 19: "⌥⌘-", 60: "⌃Space", 61: "⌃⌥Space"]
        let defaults = SystemShortcutsProvider.allEnabledDefaults()
        for (id, keys) in on {
            XCTAssertEqual(defaults[id]?.keys, keys)
            XCTAssertEqual(defaults[id]?.isDisabled, false, keys)
        }
        for (id, keys) in off {
            XCTAssertEqual(defaults[id]?.keys, keys)
            XCTAssertEqual(defaults[id]?.isDisabled, true, keys)
        }
    }

    func testEveryDefaultIsListedOnce() throws {
        let defaults = SystemShortcutsProvider.allEnabledDefaults()
        let section = try XCTUnwrap(SystemShortcutsProvider.buildSection(resolved: defaults))
        let listed = section.groups
            .filter { $0.title != SystemShortcutsProvider.appShortcutsGroupTitle }
            .flatMap(\.shortcuts)
        XCTAssertEqual(listed.map(\.keys).sorted(), defaults.values.map(\.keys).sorted())
        XCTAssertEqual(Set(listed.map(\.title)).count, listed.count)
    }
}
