// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Persists the user's pinned shortcuts across sessions.
///
/// A shortcut is identified by `appID|title|keys` — stable across re-scrapes
/// because title and key string are derived from the menu item itself, not
/// from the ephemeral AX element or the Shortcut's per-scrape UUID.
/// `appID` is the app's bundle identifier, falling back to its display name
/// for the rare app that ships without one.
@Observable @MainActor
final class FavouritesStore {
    static let shared = FavouritesStore()
    private static let defaultsKey = "pinnedShortcuts"
    private let defaults: UserDefaults
    private var pinned: Set<String>

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.stringArray(forKey: Self.defaultsKey) ?? []
        pinned = Set(stored)
    }

    func isFavourite(_ shortcut: Shortcut, appID: String) -> Bool {
        pinned.contains(key(for: shortcut, appID: appID))
            || pinned.contains(legacyKey(for: shortcut, appID: appID))
    }

    func toggle(_ shortcut: Shortcut, appID: String) {
        let wasPinned = isFavourite(shortcut, appID: appID)
        let key = key(for: shortcut, appID: appID)
        pinned.remove(legacyKey(for: shortcut, appID: appID))
        if wasPinned { pinned.remove(key) } else { pinned.insert(key) }
        defaults.set(Array(pinned), forKey: Self.defaultsKey)
    }

    func hasFavourites(for appID: String) -> Bool {
        let prefix = Self.esc(appID) + "|"
        let legacyPrefix = appID + "|"
        return pinned.contains { $0.hasPrefix(prefix) || $0.hasPrefix(legacyPrefix) }
    }

    func reload() {
        let stored = defaults.stringArray(forKey: Self.defaultsKey) ?? []
        pinned = Set(stored)
    }

    private static func esc(_ s: String) -> String { s.replacingOccurrences(of: "|", with: "||") }

    private func key(for shortcut: Shortcut, appID: String) -> String {
        "\(Self.esc(appID))|\(Self.esc(shortcut.title))|\(Self.esc(shortcut.keys))"
    }

    private func legacyKey(for shortcut: Shortcut, appID: String) -> String {
        "\(appID)|\(shortcut.title)|\(shortcut.keys)"
    }
}
