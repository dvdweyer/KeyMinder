// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import AppKit
import ApplicationServices

/// A single keyboard shortcut: the menu item that triggers it and the
/// formatted key combination (e.g. "⇧⌘N").
///
/// `@unchecked Sendable`: `AXUIElement` is an immutable CF reference whose AX IPC is
/// thread-safe, and every other stored property is a value type.
struct Shortcut: Identifiable, Hashable, @unchecked Sendable {
    let id = UUID()
    /// The menu item's title, e.g. "New Conversation".
    let title: String
    /// The display string for the key combination, e.g. "⇧⌘N".
    let keys: String
    /// The AX element for this menu item. Used to activate the shortcut
    /// via `AXUIElementPerformAction`. `nil` only for synthetic/test instances.
    let axElement: AXUIElement?
    /// True for system shortcuts the user has explicitly disabled. Such rows
    /// are always rendered dimmed and excluded from Tab navigation.
    let isDisabled: Bool
    /// True when this item represents an NSMenu separator rule (no title, no key).
    var isSeparator: Bool = false
    /// Menu path from the top-level menu down to this item's parent, e.g.
    /// `["Format", "Font"]` for Format › Font › Bigger. Empty for synthetic shortcuts
    /// (system, third-party registry, user key equivalents) that aren't menu items.
    var parents: [String] = []
    /// True when the app had greyed out the menu item at scrape time (`kAXEnabledAttribute`).
    /// Shown as usual, since that state changes with context (Copy without a selection), but not
    /// counted by the conflict indicator.
    var isGreyedOut: Bool = false
    /// Original AX titles, used only to address the corresponding App Shortcuts entry.
    var rawMenuPath: [String]? = nil

    // AXUIElement is a CFTypeRef (opaque class) and can't participate in
    // automatic Hashable synthesis. Identity is fully determined by the UUID.
    static func == (lhs: Shortcut, rhs: Shortcut) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension Shortcut {
    /// Convenience init for tests and other call sites that don't have an AX element.
    init(title: String, keys: String) {
        self.title = title
        self.keys = keys
        self.axElement = nil
        self.isDisabled = false
        self.isSeparator = false
    }

    init(title: String, keys: String, isDisabled: Bool) {
        self.title = title
        self.keys = keys
        self.axElement = nil
        self.isDisabled = isDisabled
        self.isSeparator = false
    }

    static func separator() -> Shortcut {
        Shortcut(title: "", keys: "", axElement: nil, isDisabled: false, isSeparator: true)
    }
}

/// A flat list of shortcuts within a `MenuSection`, optionally named after the
/// submenu they came from.
///
/// - `title == nil`: top-level items scraped directly from the menu (no submenu header shown).
/// - `title != nil`: items scraped from a submenu; the title is rendered as a sub-header.
struct ShortcutGroup: Identifiable, Hashable, Sendable {
    let id = UUID()
    /// Submenu name, e.g. "Move & Resize". `nil` for top-level (non-submenu) items.
    let title: String?
    let shortcuts: [Shortcut]
}

/// A group of shortcuts that share a top-level menu, e.g. "File" or "Edit".
/// Internally organised into `ShortcutGroup`s — one unnamed group for top-level
/// items plus one named group per submenu.
struct MenuSection: Identifiable, Hashable, Sendable {
    let id = UUID()
    /// The top-level menu title, e.g. "File".
    let title: String
    let groups: [ShortcutGroup]

    /// All shortcuts across every group, in order. Convenience for callers that
    /// don't need to distinguish groups (e.g. counts, isEmpty checks).
    var shortcuts: [Shortcut] { groups.flatMap(\.shortcuts) }
}

/// The full set of shortcuts scraped for one application.
struct AppShortcuts {
    let appName: String
    let bundleIdentifier: String?
    let icon: NSImage?
    let sections: [MenuSection]
    /// True when the scrape included items without key equivalents (all-entries mode).
    let includesItemsWithoutShortcuts: Bool
    /// Shortcuts from menus that are hidden from the popup (e.g. the Apple menu).
    /// Not displayed, but used to offer chord disambiguation when the user presses
    /// one of these key combos while the popup is open.
    var ignoredMenuShortcuts: [Shortcut] = []
    /// Process id of the scraped app, used to locate its window's screen for the
    /// "Active App's Screen" popup display mode. `nil` for synthetic apps (e.g.
    /// the "System" fallback shown when there is no frontmost app).
    var pid: pid_t? = nil

    var isEmpty: Bool { sections.allSatisfy { $0.shortcuts.allSatisfy(\.isSeparator) } }

    var totalCount: Int { sections.reduce(0) { $0 + $1.shortcuts.filter { !$0.isSeparator }.count } }
}

/// What the popup should display.
enum PopupContent {
    case shortcuts(AppShortcuts)
    case loading(appName: String)
    case needsPermission
    /// KeyMinder is trusted but macOS refused to let it read this app (27.3+ per-app access).
    case noAccess(appName: String, pid: pid_t)
    /// The frontmost app is on the ignore list, and the user clicked the menu-bar icon.
    case ignoredApp(appName: String)
    /// Quiz Mode found nothing to ask. Shown here because an alert from the menu-bar menu
    /// doesn't get the keyboard: macOS can refuse to activate KeyMinder.
    case noQuiz(appName: String)
    /// The app didn't answer, so its menus couldn't be read.
    case notResponding(appName: String)
    case noApp
}

// MARK: - Matching

/// A shortcut matches a query if the query appears in either the command title
/// or the formatted key string (e.g. "⌘N"). Matching is case- and
/// diacritic-insensitive and locale-aware (`localizedStandardContains`).
/// The popup uses these predicates to decide which rows to show.
extension Shortcut {
    func matches(_ query: String) -> Bool {
        if isSeparator { return false }
        // Empty query matches everything — `localizedStandardContains("")` returns
        // false (Foundation does not treat an empty needle as "found anywhere"),
        // so we guard explicitly. The view layers already short-circuit on
        // `!query.isEmpty` before calling this, so the guard is defence-in-depth.
        return query.isEmpty
            || title.localizedStandardContains(query)
            || keys.localizedStandardContains(query)
    }

    /// The set of modifier glyphs present in this shortcut's key string.
    var modifiers: Set<Character> {
        isSeparator ? [] : Set(keys.filter { Self.modifierGlyphs.contains($0) })
    }

    /// True when `mods` is empty (no filter) or exactly equals this shortcut's modifier set.
    func matchesModifierFilter(_ mods: Set<Character>) -> Bool {
        !isSeparator && (mods.isEmpty || modifiers == mods)
    }

    static let modifierGlyphs: Set<Character> = ["⌃", "⌥", "⇧", "⌘"]
}

extension ShortcutGroup {
    func hasMatch(_ query: String) -> Bool { shortcuts.contains { $0.matches(query) } }
}

extension MenuSection {
    func hasMatch(_ query: String) -> Bool { groups.contains { $0.hasMatch(query) } }
}

extension AppShortcuts {
    /// Number of shortcuts matching `query`.
    ///
    /// Uses a nested `reduce` rather than `filter { }.count` to avoid
    /// allocating a temporary `[Shortcut]` array per section just to
    /// discard it after counting its elements.
    func matchCount(_ query: String) -> Int {
        sections.reduce(0) { total, section in
            total + section.shortcuts.reduce(0) { $0 + ($1.matches(query) ? 1 : 0) }
        }
    }

    /// Key strings that are assigned to two or more shortcuts in this app.
    var conflictingKeys: Set<String> { Set(conflicts().keys) }

    /// The live shortcuts behind each key string that two or more of them share.
    ///
    /// Not counted: items without a binding (all-entries mode), disabled shortcuts
    /// (deactivated system shortcuts can't fire), menu items the app greyed out, items the ignore list hides
    /// (`hiddenPatterns`, "show when filtering" mode), and the "All Applications"
    /// App Shortcuts, which rename keys of the app's own menu items and would
    /// otherwise collide with the very item they changed.
    func conflicts(hiddenPatterns: [String] = []) -> [String: [ShortcutConflictEntry]] {
        var byKeys: [String: [ShortcutConflictEntry]] = [:]
        for section in sections {
            for group in section.groups where group.title != SystemShortcutsProvider.appShortcutsGroupTitle {
                if let title = group.title, !hiddenPatterns.isEmpty,
                   IgnoreListStore.isIgnored(title: title, patterns: hiddenPatterns) { continue }
                for shortcut in group.shortcuts
                where !shortcut.keys.isEmpty && !shortcut.isDisabled && !shortcut.isGreyedOut && !shortcut.isSeparator {
                    if !hiddenPatterns.isEmpty,
                       IgnoreListStore.isIgnored(title: shortcut.title, patterns: hiddenPatterns) { continue }
                    byKeys[shortcut.keys, default: []].append(
                        ShortcutConflictEntry(shortcut: shortcut, sectionTitle: section.title, groupTitle: group.title))
                }
            }
        }
        return byKeys.filter { $0.value.count > 1 }
    }
}

/// One of the shortcuts that share a key string, with where it lives.
struct ShortcutConflictEntry: Hashable {
    let id: UUID
    let title: String
    /// "File › Export" for a menu item, "System › Mission Control" or the registry
    /// app's name for a system-wide one.
    let location: String
    /// System and third-party global shortcuts: they fire before any app sees the key.
    let isSystemWide: Bool

    init(shortcut: Shortcut, sectionTitle: String, groupTitle: String?) {
        id = shortcut.id
        title = shortcut.title
        isSystemWide = shortcut.axElement == nil && shortcut.parents.isEmpty
        let path = shortcut.parents.isEmpty ? [sectionTitle] + [groupTitle].compactMap { $0 } : shortcut.parents
        location = path.joined(separator: " › ")
    }

    /// "Title (File › Export)", as listed in a conflict tooltip.
    var label: String { "\(title) (\(location))" }
}

extension Shortcut {
    /// The tooltip for a row whose keys are shared; `nil` when they aren't.
    /// A system-wide shortcut wins over any app's menu item with the same keys.
    static func conflictHelp(for shortcutID: UUID, among entries: [ShortcutConflictEntry]) -> String? {
        guard let me = entries.first(where: { $0.id == shortcutID }) else { return nil }
        let others = entries.filter { $0.id != shortcutID }
        guard !others.isEmpty else { return nil }
        let list = others.map(\.label).formatted(.list(type: .and))
        if !me.isSystemWide, let winner = others.first(where: \.isSystemWide) {
            return String(localized: "The system-wide shortcut \(winner.label) takes precedence")
        }
        if me.isSystemWide, others.contains(where: { !$0.isSystemWide }) {
            return String(localized: "System-wide, so it takes precedence over \(list)")
        }
        return String(localized: "Also assigned to \(list)")
    }
}
