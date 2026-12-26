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

    @MainActor
    func testChangedKeys_favouriteKeepsBothAndUnstarsBoth() throws {
        let suite = "FavouritesStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = "example.app"
        let original = Shortcut(title: "Export", keys: "⌘E")
        let changed = Shortcut(title: "Export", keys: "⇧⌘E")
        let changedAgain = Shortcut(title: "Export", keys: "⌥⌘E")

        let store = FavouritesStore(defaults: defaults)
        store.toggle(original, appID: app)
        store.keysChanged(for: original, to: changed.keys, appID: app)
        store.keysChanged(for: changed, to: changedAgain.keys, appID: app)
        XCTAssertEqual(Set(defaults.stringArray(forKey: "pinnedShortcuts") ?? []),
                       ["example.app|Export|⌘E", "example.app|Export|⇧⌘E", "example.app|Export|⌥⌘E"])

        // The links outlive the process.
        let relaunched = FavouritesStore(defaults: defaults)
        XCTAssertTrue(relaunched.isFavourite(original, appID: app))
        relaunched.toggle(changedAgain, appID: app)
        for shortcut in [original, changed, changedAgain] {
            XCTAssertFalse(relaunched.isFavourite(shortcut, appID: app))
        }
        XCTAssertFalse(relaunched.hasFavourites(for: app))
    }

    @MainActor
    func testChangedKeys_nonFavouriteGainsNothingUntilStarred() throws {
        let suite = "FavouritesStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let app = "example.app"
        let original = Shortcut(title: "Export", keys: "⌘E")
        let changed = Shortcut(title: "Export", keys: "⇧⌘E")

        let store = FavouritesStore(defaults: defaults)
        store.keysChanged(for: original, to: changed.keys, appID: app)
        XCTAssertNil(defaults.object(forKey: "pinnedShortcuts"))

        // Starred under the new keys, it is still starred after Restore Default.
        store.toggle(changed, appID: app)
        XCTAssertTrue(store.isFavourite(original, appID: app))
        XCTAssertFalse(store.isFavourite(Shortcut(title: "Import", keys: "⌘E"), appID: app))
        XCTAssertFalse(store.isFavourite(original, appID: "other.app"))
    }
}
