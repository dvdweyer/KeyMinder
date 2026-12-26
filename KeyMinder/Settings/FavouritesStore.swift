// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Persists the user's pinned shortcuts across sessions.
///
/// A shortcut is identified by `appID|title|keys` — stable across re-scrapes
/// because title and key string are derived from the menu item itself, not
/// from the ephemeral AX element or the Shortcut's per-scrape UUID.
/// `appID` is the app's bundle identifier, falling back to its display name
/// for the rare app that ships without one.
///
/// Changing a command's keys in KeyMinder links its old and new entry, so the
/// favourite survives the change, the target app's delayed relaunch and Restore
/// Default. The links stay on this Mac: the pinned list keeps the format that
/// older versions sync.
@Observable @MainActor
final class FavouritesStore {
    static let shared = FavouritesStore()
    private static let defaultsKey = "pinnedShortcuts"
    private static let linksKey = "favouriteKeyChanges"
    private let defaults: UserDefaults
    private var pinned: Set<String>
    /// Each set holds the entries one command has had under different keys.
    private var links: [Set<String>]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.stringArray(forKey: Self.defaultsKey) ?? []
        pinned = Set(stored)
        links = (defaults.array(forKey: Self.linksKey) as? [[String]] ?? []).map(Set.init)
    }

    func isFavourite(_ shortcut: Shortcut, appID: String) -> Bool {
        pinned.contains(key(for: shortcut, appID: appID))
            || pinned.contains(legacyKey(for: shortcut, appID: appID))
    }

    func toggle(_ shortcut: Shortcut, appID: String) {
        let wasPinned = isFavourite(shortcut, appID: appID)
        let entries = linkedEntries(to: key(for: shortcut, appID: appID))
        pinned.remove(legacyKey(for: shortcut, appID: appID))
        if wasPinned { pinned.subtract(entries) } else { pinned.formUnion(entries) }
        defaults.set(Array(pinned), forKey: Self.defaultsKey)
    }

    /// Call after `shortcut` was given `newKeys`. A favourite is pinned under both
    /// keys, because the target app shows the old ones until it relaunches.
    func keysChanged(for shortcut: Shortcut, to newKeys: String, appID: String) {
        guard newKeys != shortcut.keys else { return }
        let wasPinned = isFavourite(shortcut, appID: appID)
        let oldEntry = key(for: shortcut, appID: appID)
        let newEntry = key(title: shortcut.title, keys: newKeys, appID: appID)

        let entries = linkedEntries(to: oldEntry).union(linkedEntries(to: newEntry))
        links.removeAll { !$0.isDisjoint(with: entries) }
        links.append(entries)
        defaults.set(links.map(Array.init), forKey: Self.linksKey)

        guard wasPinned else { return }
        pinned.formUnion(entries)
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

    private func linkedEntries(to entry: String) -> Set<String> {
        links.first { $0.contains(entry) } ?? [entry]
    }

    private func key(for shortcut: Shortcut, appID: String) -> String {
        key(title: shortcut.title, keys: shortcut.keys, appID: appID)
    }

    private func key(title: String, keys: String, appID: String) -> String {
        "\(Self.esc(appID))|\(Self.esc(title))|\(Self.esc(keys))"
    }

    private func legacyKey(for shortcut: Shortcut, appID: String) -> String {
        "\(appID)|\(shortcut.title)|\(shortcut.keys)"
    }
}
