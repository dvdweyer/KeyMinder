// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import SwiftUI

@Observable @MainActor
final class IgnoreListStore {
    static let shared = IgnoreListStore()

    private static let defaultsKey          = "ignoreList"
    private static let enabledKey           = "ignoreListEnabled"
    private static let showWhenFilteringKey = "ignoreListShowWhenFiltering"

    private let defaults: UserDefaults
    /// Loading must not write: a setting that was never set would become an explicit
    /// `false`, which `SettingsSync` uploads as a new edit.
    @ObservationIgnored private var isLoading = false

    var isEnabled: Bool = false {
        didSet { if !isLoading { defaults.set(isEnabled, forKey: Self.enabledKey) } }
    }
    var showWhenFiltering: Bool = false {
        didSet { if !isLoading { defaults.set(showWhenFiltering, forKey: Self.showWhenFilteringKey) } }
    }
    var globalTitles: [String] = []
    var perApp: [String: [String]] = [:]
    var appDisplayNames: [String: String] = [:]
    var ignoredApps: [String: String] = [:]   // bundleID → displayName
    var ignoredMenuTitles: [String] = []      // top-level menu names to skip entirely

    var sortedAppIDs: [String] {
        perApp.keys.sorted { (appDisplayNames[$0] ?? $0) < (appDisplayNames[$1] ?? $1) }
    }

    var sortedIgnoredAppIDs: [String] {
        ignoredApps.keys.sorted { (ignoredApps[$0] ?? $0) < (ignoredApps[$1] ?? $1) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        reload()
    }

    /// Returns the patterns (exact titles or `*`/`?` wildcard globs) to suppress
    /// for a given app. Includes global patterns plus any app-specific ones.
    func ignoredTitles(for bundleID: String?) -> [String] {
        var result = globalTitles
        if let id = bundleID {
            result.append(contentsOf: perApp[id] ?? [])
        }
        return result
    }

    /// Returns true when `title` matches any pattern in `patterns`.
    /// Patterns without `*` or `?` are matched case- and diacritic-insensitively via a
    /// cheap string comparison. Patterns containing `*` or `?` use glob semantics via
    /// NSPredicate LIKE[cd] — this is the only path that pays predicate-parsing cost.
    nonisolated static func isIgnored(title: String, patterns: [String]) -> Bool {
        for pattern in patterns {
            if pattern.contains("*") || pattern.contains("?") {
                if NSPredicate(format: "SELF LIKE[cd] %@", pattern).evaluate(with: title) {
                    return true
                }
            } else if title.compare(pattern, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame {
                return true
            }
        }
        return false
    }

    func addGlobal(_ title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !globalTitles.contains(trimmed) else { return }
        globalTitles.append(trimmed)
        save()
    }

    func removeGlobal(at offsets: IndexSet) {
        globalTitles.remove(atOffsets: offsets)
        save()
    }

    func addRule(bundleID: String, displayName: String, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        appDisplayNames[bundleID] = displayName
        var titles = perApp[bundleID] ?? []
        guard !titles.contains(trimmed) else { return }
        titles.append(trimmed)
        perApp[bundleID] = titles
        save()
    }

    func removeRule(bundleID: String, at offsets: IndexSet) {
        var titles = perApp[bundleID] ?? []
        titles.remove(atOffsets: offsets)
        if titles.isEmpty {
            perApp.removeValue(forKey: bundleID)
            appDisplayNames.removeValue(forKey: bundleID)
        } else {
            perApp[bundleID] = titles
        }
        save()
    }

    func removeApp(_ bundleID: String) {
        perApp.removeValue(forKey: bundleID)
        appDisplayNames.removeValue(forKey: bundleID)
        save()
    }

    /// Adds a rule for exactly `title`, for one app or with a `nil` `bundleID` for all,
    /// and switches the list on. Default rules the user never touched are dropped when
    /// the list was off, because nobody asked for those commands to disappear.
    func hide(_ title: String, bundleID: String?, displayName: String) -> HiddenCommand {
        let title = title.trimmingCharacters(in: .whitespaces)
        let switchedOn = !isEnabled
        let droppedDefaults = switchedOn && globalTitles == IgnoreData.initial.globalTitles
        if droppedDefaults { globalTitles = [] }
        let hasOtherRules = !globalTitles.isEmpty || !perApp.isEmpty

        let addedRule: Bool
        let previousDisplayName = bundleID.flatMap { appDisplayNames[$0] }
        if let bundleID {
            addedRule = !(perApp[bundleID] ?? []).contains(title)
            addRule(bundleID: bundleID, displayName: displayName, title: title)
        } else {
            addedRule = !globalTitles.contains(title)
            addGlobal(title)
        }
        if switchedOn { isEnabled = true }
        return HiddenCommand(title: title, bundleID: bundleID, addedRule: addedRule,
                             previousDisplayName: previousDisplayName, switchedOn: switchedOn,
                             droppedDefaults: droppedDefaults,
                             activatedOtherRules: switchedOn && hasOtherRules)
    }

    /// Takes back one `hide`, leaving rules added in the meantime alone.
    func undo(_ hidden: HiddenCommand) {
        if hidden.addedRule {
            if let bundleID = hidden.bundleID {
                let titles = (perApp[bundleID] ?? []).filter { $0 != hidden.title }
                perApp[bundleID] = titles.isEmpty ? nil : titles
                appDisplayNames[bundleID] = titles.isEmpty ? nil : hidden.previousDisplayName ?? appDisplayNames[bundleID]
            } else {
                globalTitles.removeAll { $0 == hidden.title }
            }
        }
        if hidden.droppedDefaults {
            let defaultTitles = IgnoreData.initial.globalTitles
            globalTitles = defaultTitles + globalTitles.filter { !defaultTitles.contains($0) }
        }
        save()
        if hidden.switchedOn { isEnabled = false }
    }

    func isAppIgnored(_ bundleID: String?) -> Bool {
        guard let id = bundleID else { return false }
        return ignoredApps[id] != nil
    }

    func addIgnoredApp(bundleID: String, displayName: String) {
        ignoredApps[bundleID] = displayName
        save()
    }

    func removeIgnoredApp(bundleID: String) {
        ignoredApps.removeValue(forKey: bundleID)
        save()
    }

    func addIgnoredMenu(_ title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !ignoredMenuTitles.contains(trimmed) else { return }
        ignoredMenuTitles.append(trimmed)
        save()
    }

    func removeIgnoredMenu(at offsets: IndexSet) {
        ignoredMenuTitles.remove(atOffsets: offsets)
        save()
    }

    /// Reads the stored settings without writing any. Without a readable list, the
    /// default rules apply; they are stored with the user's first edit.
    func reload() {
        isLoading = true
        defer { isLoading = false }
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        showWhenFiltering = defaults.bool(forKey: Self.showWhenFilteringKey)

        let stored = defaults.data(forKey: Self.defaultsKey)
            .flatMap { try? JSONDecoder().decode(IgnoreData.self, from: $0) } ?? .initial
        globalTitles      = stored.globalTitles
        perApp            = stored.perApp
        appDisplayNames   = stored.appDisplayNames
        ignoredApps       = stored.ignoredApps
        ignoredMenuTitles = stored.ignoredMenuTitles
    }

    private func save() {
        let data = IgnoreData(
            globalTitles: globalTitles,
            perApp: perApp,
            appDisplayNames: appDisplayNames,
            ignoredApps: ignoredApps,
            ignoredMenuTitles: ignoredMenuTitles
        )
        if let encoded = try? JSONEncoder().encode(data) {
            defaults.set(encoded, forKey: Self.defaultsKey)
        } else {
            defaults.removeObject(forKey: Self.defaultsKey)
        }
    }
}

/// What one `IgnoreListStore.hide` changed, so that it can be undone.
struct HiddenCommand: Equatable {
    let title: String
    let bundleID: String?
    let addedRule: Bool
    let previousDisplayName: String?
    let switchedOn: Bool
    let droppedDefaults: Bool
    /// Switching the list on also hides commands from the user's earlier rules.
    let activatedOtherRules: Bool
}

struct IgnoreData: Codable {
    static let defaultMenuTitles = ["Apple"]

    /// The rules before the user has made any.
    ///
    /// macOS window-management titles are localized per system language, and
    /// en-US ("Minimize"/"Center") and en-GB ("Minimise"/"Centre") spell these
    /// differently — LIKE[cd] matching doesn't equate the two, so both spellings
    /// are included to avoid one dead rule on every English variant. This is
    /// English-only by design; other locales simply get no default
    /// window-management rules (users can add their own).
    static let initial = IgnoreData(
        globalTitles: ["Minimize", "Minimise", "Fill", "Center", "Centre", "Move & Resize"],
        perApp: [:], appDisplayNames: [:], ignoredMenuTitles: defaultMenuTitles
    )

    var globalTitles: [String]
    var perApp: [String: [String]]
    var appDisplayNames: [String: String]
    var ignoredApps: [String: String]
    var ignoredMenuTitles: [String]

    init(globalTitles: [String], perApp: [String: [String]],
         appDisplayNames: [String: String], ignoredApps: [String: String] = [:],
         ignoredMenuTitles: [String] = []) {
        self.globalTitles     = globalTitles
        self.perApp           = perApp
        self.appDisplayNames  = appDisplayNames
        self.ignoredApps      = ignoredApps
        self.ignoredMenuTitles = ignoredMenuTitles
    }

    // Custom decoder so that JSON written before `ignoredMenuTitles`/`ignoredApps`
    // were added decodes gracefully instead of throwing. A list from before ignored
    // menus existed gets the default ones; an emptied one is stored as `[]`.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        globalTitles      = try c.decode([String].self,            forKey: .globalTitles)
        perApp            = try c.decode([String: [String]].self,  forKey: .perApp)
        appDisplayNames   = try c.decode([String: String].self,    forKey: .appDisplayNames)
        ignoredApps       = try c.decodeIfPresent([String: String].self, forKey: .ignoredApps) ?? [:]
        ignoredMenuTitles = try c.decodeIfPresent([String].self,   forKey: .ignoredMenuTitles) ?? Self.defaultMenuTitles
    }
}
