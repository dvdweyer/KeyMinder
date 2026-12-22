// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import KeyMinder

final class FavouritesStoreTests: XCTestCase {
    @MainActor
    func testLookingUpAndTogglingLegacyPin() throws {
        let suite = "FavouritesStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let shortcut = Shortcut(title: "A|B", keys: "⌘K")
        let legacy = "example.app|A|B|⌘K"
        defaults.set([legacy], forKey: "pinnedShortcuts")
        let store = FavouritesStore(defaults: defaults)

        XCTAssertTrue(store.isFavourite(shortcut, appID: "example.app"))
        XCTAssertEqual(defaults.stringArray(forKey: "pinnedShortcuts"), [legacy])

        store.toggle(shortcut, appID: "example.app")
        XCTAssertFalse(store.isFavourite(shortcut, appID: "example.app"))
        XCTAssertEqual(defaults.stringArray(forKey: "pinnedShortcuts"), [])

        store.toggle(shortcut, appID: "example.app")
        XCTAssertEqual(defaults.stringArray(forKey: "pinnedShortcuts"), ["example.app|A||B|⌘K"])
    }
}
