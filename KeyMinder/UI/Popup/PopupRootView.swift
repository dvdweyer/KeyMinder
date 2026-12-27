// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import UniformTypeIdentifiers

extension EnvironmentValues {
    @Entry var popupTextScale: CGFloat = 1
}

/// Holds the live filter state for one presentation of the shortcuts popup.
/// Owned by `PopupController` so the controller can read/clear the query (for
/// Esc handling) while the SwiftUI view observes it for live updates.
///
/// Column distribution is computed once and fixed for the lifetime of the popup.
/// Filtering hides non-matching rows and collapses empty sections/groups in place,
/// so the horizontal layout never changes.
@MainActor
@Observable
final class PopupFilterModel {
    /// The full, unfiltered set of shortcuts.
    let app: AppShortcuts
    /// Fixed column distribution — never recomputed while the popup is open.
    let columns: [[MenuSection]]
    let textScale: CGFloat

    var query: String = "" {
        didSet {
            guard oldValue != query else { return }
            selectedIndex = nil
            updateVisibleShortcuts()
        }
    }

    var showOnlyFavourites: Bool = false {
        didSet {
            guard oldValue != showOnlyFavourites else { return }
            selectedIndex = nil
            updateVisibleShortcuts()
        }
    }

    /// Modifier glyphs toggled on via the UI buttons — persist until untoggled.
    private var toggledModifiers: Set<Character> = [] {
        didSet {
            guard oldValue != toggledModifiers else { return }
            selectedIndex = nil
            updateVisibleShortcuts()
        }
    }

    /// Modifier glyphs currently held as physical keys — set by `PopupController`
    /// from `flagsChanged` events and cleared when keys are released.
    var heldModifiers: Set<Character> = [] {
        didSet {
            guard oldValue != heldModifiers else { return }
            selectedIndex = nil
            updateVisibleShortcuts()
        }
    }

    /// The held keys that act as a filter. ⇧ alone doesn't: it belongs to Shift-Tab and
    /// capital letters, and a filter change would clear the selection Shift-Tab steps from.
    static func heldFilter(for held: Set<Character>) -> Set<Character> {
        held == ["⇧"] ? [] : held
    }

    /// Union of toggled and held modifiers — the effective filter applied to shortcuts.
    var modifierFilter: Set<Character> { toggledModifiers.union(heldModifiers) }

    var selectedIndex: Int? = nil
    var exportRequest = 0

    /// The row recording a new shortcut, if any. Set by `PopupController`.
    var recording: ShortcutRecording? = nil
    var unavailableShortcutID: UUID?

    /// Cached flat list of visible shortcuts in column-layout order (left to right,
    /// top to bottom within each column). Defines the Tab navigation sequence.
    /// Recomputed once per query change; callers may read it multiple times for free.
    private(set) var visibleShortcuts: [Shortcut] = []

    var selectedShortcut: Shortcut? {
        guard let idx = selectedIndex else { return nil }
        return idx < visibleShortcuts.count ? visibleShortcuts[idx] : nil
    }

    // MARK: Action list

    /// Set by `PopupController`: what the action list can offer for this app.
    @ObservationIgnored var editor: NativeShortcutEditor?
    @ObservationIgnored var onCustomize: ((Shortcut) -> Void)?

    /// The open action list of the selected row, if any.
    var actionList: RowActionList?

    /// Only with an empty filter: otherwise Space belongs to the text.
    var canOpenActionList: Bool {
        query.isEmpty && selectedShortcut != nil && disambiguation == nil && recording == nil && actionList == nil
    }

    func openActionList() {
        guard canOpenActionList, let shortcut = selectedShortcut else { return }
        let actions = RowAction.list(
            for: shortcut, appName: app.bundleIdentifier == nil ? nil : app.appName,
            isFavourite: isFavourite(shortcut), canHide: canHide(shortcut),
            editing: RowEditing(shortcut, editor: editor, hasCustomShortcuts: onCustomize != nil))
        actionList = RowActionList(shortcut: shortcut, actions: actions)
    }

    /// The row Return runs: the selection, else the first runnable match. Favourites that are
    /// only visible because they are always shown don't count as matches.
    var returnShortcut: Shortcut? {
        if let selectedShortcut { return selectedShortcut }
        guard hasQuery else { return nil }
        return visibleShortcuts.first { $0.axElement != nil && matchesFilter($0) }
    }

    /// The row to mark as Return's target while nothing is selected.
    var returnTarget: Shortcut? {
        guard selectedShortcut == nil, disambiguation == nil, recording == nil else { return nil }
        return returnShortcut
    }

    func selectNext() {
        let count = visibleShortcuts.count
        guard count > 0 else { return }
        selectedIndex = ((selectedIndex ?? -1) + 1) % count
    }

    func selectPrevious() {
        let count = visibleShortcuts.count
        guard count > 0 else { return }
        selectedIndex = ((selectedIndex ?? count) - 1 + count) % count
    }

    /// ← and → change the column, unless they are needed to edit the filter text: once a row
    /// is selected, typing starts over at the end of the text anyway.
    var movesBetweenColumns: Bool { selectedShortcut != nil || query.isEmpty }

    /// Selects the row at about the same height in the next column that has visible rows,
    /// starting over at the other side after the last one.
    func selectColumn(after: Bool) {
        guard !visibleShortcuts.isEmpty else { return }
        guard let selected = selectedShortcut else {
            selectedIndex = 0
            return
        }
        let rows = columns.map(rowOffsets)
        guard let column = rows.firstIndex(where: { $0.contains { $0.id == selected.id } }),
              let offset = rows[column].first(where: { $0.id == selected.id })?.y else { return }
        for step in 1..<max(rows.count, 1) {
            let candidates = rows[(column + (after ? step : rows.count - step)) % rows.count]
            if let nearest = candidates.min(by: { abs($0.y - offset) < abs($1.y - offset) }) {
                selectedIndex = visibleShortcuts.firstIndex { $0.id == nearest.id }
                return
            }
        }
    }

    /// The selectable rows of a column with their estimated top edges, as `MenuSectionView`
    /// lays them out under the current filter.
    private func rowOffsets(in column: [MenuSection]) -> [(id: UUID, y: CGFloat)] {
        var result: [(id: UUID, y: CGFloat)] = []
        var y: CGFloat = 0
        for section in column {
            let groups = section.groups.filter(groupPassesFilter)
                .map { (title: $0.title, items: MenuLayout.cleanSeparators($0.shortcuts.filter(isShown))) }
                .filter { !$0.items.isEmpty }
            guard !groups.isEmpty else { continue }
            y += MenuLayout.headerHeight
            for group in groups {
                if group.title != nil { y += MenuLayout.rowSpacing + MenuLayout.subGroupHeaderHeight }
                for item in group.items {
                    y += MenuLayout.rowSpacing
                    if !item.isSeparator && !item.isDisabled { result.append((item.id, y)) }
                    y += item.isSeparator ? MenuLayout.separatorHeight : MenuLayout.rowHeight
                }
            }
            y += MenuLayout.sectionSpacing
        }
        return result
    }

    /// Whether the initial, unfiltered grid fits without scrolling.
    var fitsWithoutScrolling: Bool

    private let cachedConflicts: [String: [ShortcutConflictEntry]]
    /// Ignore-list patterns for this app, computed once at init. Empty when the
    /// ignore list is disabled or "show when filtering" is off.
    let hiddenPatterns: [String]
    private var newlyHiddenTitles: [String] = []
    /// The last command hidden in this popup, until it is undone or dismissed.
    private(set) var lastHidden: HiddenCommand?
    @ObservationIgnored var onMenuDataChanged: () -> Void = {}

    init(app: AppShortcuts, columns: [[MenuSection]], fitsWithoutScrolling: Bool = false, textScale: CGFloat = 1) {
        self.app = app
        self.columns = columns
        self.fitsWithoutScrolling = fitsWithoutScrolling
        self.textScale = textScale
        let store = IgnoreListStore.shared
        hiddenPatterns = (store.isEnabled && store.showWhenFiltering)
            ? store.ignoredTitles(for: app.bundleIdentifier)
            : []
        cachedConflicts = UserDefaults.standard.showConflictIndicator
            ? app.conflicts(hiddenPatterns: hiddenPatterns) : [:]
        updateVisibleShortcuts()
    }

    private func updateVisibleShortcuts() {
        visibleShortcuts = columns.flatMap { column in
            column.flatMap { section in
                section.groups.filter(groupPassesFilter).flatMap { group in
                    group.shortcuts.filter { !$0.isSeparator && !$0.isDisabled && isShown($0) }
                }
            }
        }
    }

    func toggleFavourite(_ shortcut: Shortcut) {
        let appID = app.bundleIdentifier ?? app.appName
        FavouritesStore.shared.toggle(shortcut, appID: appID)
        if showOnlyFavourites { selectedIndex = nil }
        updateVisibleShortcuts()
    }

    func canHide(_ shortcut: Shortcut) -> Bool {
        shortcut.axElement != nil && !shortcut.title.isEmpty
            && !shortcut.title.contains("*") && !shortcut.title.contains("?")
    }

    func hideCommand(_ shortcut: Shortcut, inAllApps: Bool) {
        guard canHide(shortcut), inAllApps || app.bundleIdentifier != nil else { return }
        let hidden = IgnoreListStore.shared.hide(shortcut.title,
                                                 bundleID: inAllApps ? nil : app.bundleIdentifier,
                                                 displayName: app.appName)
        newlyHiddenTitles.append(hidden.title)
        lastHidden = hidden
        hiddenTitlesChanged()
    }

    func undoHide() {
        guard let hidden = lastHidden else { return }
        IgnoreListStore.shared.undo(hidden)
        if let index = newlyHiddenTitles.lastIndex(of: hidden.title) { newlyHiddenTitles.remove(at: index) }
        lastHidden = nil
        hiddenTitlesChanged()
    }

    func dismissHiddenNotice() { lastHidden = nil }

    private func hiddenTitlesChanged() {
        selectedIndex = nil
        updateVisibleShortcuts()
        onMenuDataChanged()
    }

    func toggleModifier(_ mod: Character) {
        if toggledModifiers.contains(mod) {
            toggledModifiers.remove(mod)
        } else {
            toggledModifiers.insert(mod)
        }
    }

    /// Clears only the toggled (persistent) modifier filter. Used by Esc so that
    /// physically-held keys remain active until the user releases them.
    func clearToggledModifiers() { toggledModifiers = [] }

    /// The trimmed query, or empty when no filter is active.
    var activeQuery: String { query.trimmingCharacters(in: .whitespaces) }

    /// Whether a non-empty text filter is active.
    var hasQuery: Bool { !activeQuery.isEmpty }

    /// Whether any modifier filter is active (toggled or held).
    var hasModifierFilter: Bool { !modifierFilter.isEmpty }

    /// Whether the persistent (toggled) modifier filter is non-empty. Used by the
    /// Esc handler so that Esc clears toggled state rather than dismissing when
    /// only physical keys are held (those clear themselves on release).
    var hasToggledModifiers: Bool { !toggledModifiers.isEmpty }

    var alwaysShowFavourites: Bool { UserDefaults.standard.alwaysShowFavourites }

    /// True when non-shortcut items should be visible: all-entries mode is on,
    /// and either the filter requirement is off or 2+ characters have been typed.
    var showsAllItems: Bool {
        app.includesItemsWithoutShortcuts &&
            (!UserDefaults.standard.requireFilterForAllMenuItems || activeQuery.count >= 2)
    }

    var dimMode: Bool { fitsWithoutScrolling && !hasQuery && !hasModifierFilter }

    private func isFavourite(_ shortcut: Shortcut) -> Bool {
        FavouritesStore.shared.isFavourite(shortcut, appID: app.bundleIdentifier ?? app.appName)
    }

    private func matchesFilter(_ shortcut: Shortcut) -> Bool {
        shortcut.matches(activeQuery) && shortcut.matchesModifierFilter(modifierFilter)
    }

    func groupPassesFilter(_ group: ShortcutGroup) -> Bool {
        guard let title = group.title else { return true }
        if IgnoreListStore.isIgnored(title: title, patterns: newlyHiddenTitles) { return false }
        guard IgnoreListStore.isIgnored(title: title, patterns: hiddenPatterns) else { return true }
        return (alwaysShowFavourites && group.shortcuts.contains(where: isFavourite))
            || (hasQuery && group.shortcuts.contains { !$0.isSeparator && $0.matches(activeQuery) })
    }

    private func isDisplayable(_ shortcut: Shortcut) -> Bool {
        guard !shortcut.isSeparator, !shortcut.keys.isEmpty || showsAllItems else { return false }
        if shortcut.axElement != nil, IgnoreListStore.isIgnored(title: shortcut.title, patterns: newlyHiddenTitles) {
            return false
        }
        if shortcut.isDisabled { return UserDefaults.standard.showDeactivatedSystemShortcuts }
        if alwaysShowFavourites && isFavourite(shortcut) { return true }
        if showOnlyFavourites && !isFavourite(shortcut) { return false }
        if IgnoreListStore.isIgnored(title: shortcut.title, patterns: hiddenPatterns) {
            return hasQuery && matchesFilter(shortcut)
        }
        return true
    }

    func isShown(_ shortcut: Shortcut) -> Bool {
        if shortcut.isSeparator { return dimMode || (!hasQuery && !hasModifierFilter && !showOnlyFavourites) }
        guard isDisplayable(shortcut) else { return false }
        if shortcut.isDisabled { return shortcut.matches(activeQuery) }
        return dimMode || (alwaysShowFavourites && isFavourite(shortcut)) || matchesFilter(shortcut)
    }

    func isDimmed(_ shortcut: Shortcut) -> Bool {
        if shortcut.isDisabled { return true }
        if alwaysShowFavourites && isFavourite(shortcut) { return false }
        return dimMode && !matchesFilter(shortcut)
    }

    private func countRows(where include: (Shortcut) -> Bool) -> Int {
        app.sections.reduce(0) { count, section in
            count + section.groups.filter(groupPassesFilter).reduce(0) { count, group in
                count + group.shortcuts.count { !$0.isSeparator && include($0) }
            }
        }
    }

    var displayableCount: Int { countRows(where: isDisplayable) }
    var matchCount: Int {
        countRows { isDisplayable($0) && ($0.isDisabled ? $0.matches(activeQuery) : matchesFilter($0)) }
    }

    /// True when a filter matches nothing. Always-shown favourites can still be visible then.
    var hasNoMatches: Bool {
        (hasQuery || hasToggledModifiers || showOnlyFavourites) && matchCount == 0
    }

    /// Shortcuts sharing a key string, by key string — forwarded to `MenuSectionView`
    /// to flag conflicted rows. Empty when the setting is off.
    var conflicts: [String: [ShortcutConflictEntry]] { cachedConflicts }

    // MARK: Onboarding tips

    /// Index of the next tip to show. Backed by @Observable so the view
    /// re-renders automatically when `advanceTip()` is called.
    private(set) var tipIndex: Int = UserDefaults.standard.popupTipIndex

    /// The tip to display, or nil when all tips have been seen.
    var currentTip: PopupTip? { PopupTip(rawValue: tipIndex) }

    /// Dismisses the current tip and persists the new index.
    func advanceTip() {
        tipIndex += 1
        UserDefaults.standard.popupTipIndex = tipIndex
    }

    // MARK: Disambiguation

    /// When set, the popup shows an overlay asking the user what to do with a
    /// shortcut from an ignored menu. Cleared by the overlay's action buttons or Esc.
    var disambiguation: DisambiguationState? = nil

    /// Index of the currently focused button in the disambiguation overlay.
    /// 0 = first app-shortcut button; buttons follow the same order as rendered.
    /// Reset to 0 whenever a new disambiguation state is shown.
    var disambiguationFocusedIndex: Int = 0

    // MARK: Growth nudges

    /// The nudge to display, or nil when not yet triggered or already dismissed.
    /// Only shown after all onboarding tips have been seen.
    var currentNudge: PopupNudge? {
        guard currentTip == nil,
              UserDefaults.standard.popupOpenCount >= 10,
              !UserDefaults.standard.didPromptGitHubStar else { return nil }
        return .githubStar
    }

    /// Marks the current nudge as dismissed.
    func dismissNudge() {
        UserDefaults.standard.didPromptGitHubStar = true
    }
}

// MARK: - Disambiguation

/// State for the in-popup disambiguation overlay, shown when the user presses a
/// chord that several rows share or that matches a shortcut from an ignored menu.
struct DisambiguationState {
    /// The matching shortcuts: rows that share the chord, or shortcuts from ignored menus.
    let shortcuts: [Shortcut]
    /// Display name of the frontmost app, used in button labels.
    let appName: String
    /// A KeyMinder-native action for the same key combo, if one exists.
    let keyMinderAction: KeyMinderAction?

    /// Total number of buttons rendered: app shortcuts + optional KM action + Cancel.
    var buttonCount: Int { shortcuts.count + (keyMinderAction != nil ? 1 : 0) + 1 }
}

// MARK: - PopupTip

enum PopupTip: Int, CaseIterable {
    case modifierFilter = 0
    case search         = 1
    case favourites     = 2
    case returnKey      = 3
    case actions        = 4

    var text: LocalizedStringKey {
        switch self {
        case .modifierFilter: "Filter by modifier — click ⌃ ⌥ ⇧ ⌘ to narrow the list"
        case .search:         "Start typing to search across all shortcuts"
        case .favourites:     "Star any shortcut ★ to pin it — tap ★ in the header to see only favourites"
        case .returnKey:      "Type, then press ↩ to run the outlined command — ↑ and ↓ choose another"
        case .actions:        "Press Space on a selected command, or right-click it, for more actions"
        }
    }
}

// MARK: - PopupNudge

enum PopupNudge {
    case githubStar

    var text: LocalizedStringKey { "Enjoying KeyMinder? Star it on GitHub ↗" }
    var icon: String { "star" }
    var url: URL { URL(string: "https://github.com/dvdweyer/KeyMinder")! }
}

/// Root SwiftUI view hosted inside the floating panel. Renders the scraped
/// shortcuts as a multi-column, menu-grouped grid, or an onboarding/empty state.
struct PopupRootView: View {
    let content: PopupContent
    /// Filter/layout model — present only for the non-empty `.shortcuts` state.
    var model: PopupFilterModel? = nil
    /// Fixed panel width (content columns + horizontal padding).
    let width: CGFloat
    /// Fixed panel height. `nil` lets the content size itself — used when the
    /// controller measures the natural height before presenting.
    var height: CGFloat? = nil
    /// Whether to wrap the shortcut grid in a `ScrollView`. Disabled during
    /// measurement so the grid reports its true intrinsic height (a ScrollView
    /// has none, so it would collapse).
    var scrolls: Bool = true
    var onGrant: () -> Void = {}
    var onOpenSettings: () -> Void = {}
    var onManageHidden: () -> Void = {}
    var onShowGuide: () -> Void = {}
    var onActivate: (Shortcut) -> Void = { _ in }
    /// Runs a choice from the action list.
    var onRowAction: (RowAction) -> Void = { _ in }
    /// Opens the shortcut in CustomShortcuts. `nil` when CustomShortcuts isn't installed.
    var onCustomize: ((Shortcut) -> Void)? = nil
    /// Native editing for this app; `nil` when off or not possible.
    var editor: NativeShortcutEditor? = nil

    private var scale: CGFloat { model?.textScale ?? UserDefaults.standard.popupTextSize.scale }

    var body: some View {
        Group {
            switch content {
            case .loading(let appName):
                ProgressView("Reading \(appName)’s menus…")
                    .controlSize(.small)
                    .font(scale == 1 ? nil : .system(size: 13 * scale))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .shortcuts(let app):
                shortcutsView(app)
            case .needsPermission:
                PopupOnboardingView(onGrant: onGrant, onOpenSettings: onOpenSettings,
                                    onShowGuide: onShowGuide)
            case .noAccess(let appName, _):
                PopupOnboardingView(blockedAppName: appName, onGrant: onGrant,
                                    onOpenSettings: onOpenSettings, onShowGuide: onShowGuide)
            case .ignoredApp(let appName):
                VStack(spacing: 12) {
                    PopupMessageView(text: "KeyMinder ignores \(appName)", systemImage: "eye.slash")
                    Button("Manage…", action: onManageHidden)
                        .controlSize(scale > 1 ? .large : .regular)
                }
            case .noQuiz(let appName, let notResponding):
                if notResponding {
                    PopupMessageView(text: "\(appName) may not be responding. Try again in a moment.",
                                     systemImage: "hourglass")
                } else {
                    PopupMessageView(text: "\(appName) has no keyboard shortcuts to quiz.", systemImage: "keyboard")
                }
            case .noApp:
                PopupMessageView(text: "No active application", systemImage: "app.dashed")
            }
        }
        .environment(\.popupTextScale, scale)
        .padding(Theme.contentPadding)
        .frame(width: width, height: height, alignment: .top)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cornerRadius)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: - Shortcuts

    @ViewBuilder
    private func shortcutsView(_ app: AppShortcuts) -> some View {
        if let model, !app.isEmpty {
            FilterableShortcutsView(model: model, scrolls: scrolls, onActivate: onActivate,
                                    onCustomize: onCustomize, editor: editor,
                                    onOpenSettings: onOpenSettings, onManageHidden: onManageHidden,
                                    onRowAction: onRowAction)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    if let icon = app.icon {
                        Image(nsImage: icon).resizable().frame(width: 20, height: 20)
                    }
                    Text(app.appName).font(.system(size: 13 * scale, weight: .bold))
                    Spacer()
                }
                PopupMessageView(text: "No keyboard shortcuts found for \(app.appName)",
                                 systemImage: "keyboard")
            }
        }
    }
}

/// The shortcuts grid with a live, auto-focused type-to-filter field in its
/// header. Columns are fixed for the lifetime of the popup; filtering hides
/// non-matching rows and collapses empty sections so only relevant content
/// remains visible.
private struct FilterableShortcutsView: View {
    // @Bindable lets us write $model.query (Binding<String>) while also
    // participating in @Observable's fine-grained dependency tracking.
    @Bindable var model: PopupFilterModel
    private var scale: CGFloat { model.textScale }
    let scrolls: Bool
    let onActivate: (Shortcut) -> Void
    var onCustomize: ((Shortcut) -> Void)? = nil
    var editor: NativeShortcutEditor? = nil
    var onOpenSettings: () -> Void = {}
    var onManageHidden: () -> Void = {}
    var onRowAction: (RowAction) -> Void = { _ in }
    @FocusState private var searchFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if let tip = model.currentTip {
                TipBannerView(tip: tip) {
                    withAnimation { model.advanceTip() }
                }
            } else if let nudge = model.currentNudge {
                NudgeBannerView(nudge: nudge) {
                    withAnimation { model.dismissNudge() }
                }
            }
            contentView
            // Below the grid, so the rows above keep their place.
            if let recording = model.recording {
                RecordingNoteView(recording: recording)
            } else if let hidden = model.lastHidden {
                HiddenNoticeView(hidden: hidden,
                                 onUndo: { withAnimation { model.undoHide() } },
                                 onManage: onManageHidden,
                                 onDismiss: { withAnimation { model.dismissHiddenNotice() } })
            }
        }
        .onChange(of: model.lastHidden) { _, hidden in
            guard let hidden else { return }
            announce(HiddenNoticeView.message(for: hidden))
        }
        // Auto-focus the field so the user can type immediately. Deferred to the
        // next runloop iteration so the panel is key before focus is requested.
        // Task inherits @MainActor from the .onAppear closure, giving identical
        // deferral semantics to DispatchQueue.main.async without Dispatch.
        .onAppear { Task { searchFocused = true } }
        .onChange(of: model.exportRequest) { _, _ in
            // AppKit refuses runModal during the view update's transaction. A run loop block,
            // not a Task: the main queue has to keep running under the dialog.
            RunLoop.main.perform { MainActor.assumeIsolated { exportShortcuts() } }
        }
        .overlay {
            if let d = model.disambiguation {
                DisambiguationOverlay(
                    state: d,
                    focusedIndex: model.disambiguationFocusedIndex,
                    onActivateAppShortcut: { shortcut in
                        model.disambiguation = nil
                        onActivate(shortcut)
                    },
                    onChooseKMAction: { action in
                        model.disambiguation = nil
                        action()
                    }
                )
                .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .overlay {
            if let list = model.actionList {
                RowActionOverlay(list: list, onChoose: onRowAction)
                    .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(.easeOut(duration: 0.12), value: model.disambiguation != nil)
        .animation(.easeOut(duration: 0.12), value: model.actionList != nil)
    }

    @ViewBuilder
    private var contentView: some View {
        let hasNoMatches = model.hasNoMatches
        if hasNoMatches {
            HStack {
                PopupMessageView(text: "No matching shortcuts", systemImage: "magnifyingglass", compact: true)
                Button("Clear Filter") {
                    model.query = ""
                    model.clearToggledModifiers()
                    model.showOnlyFavourites = false
                    searchFocused = true
                }
            }
        }
        if hasNoMatches && model.visibleShortcuts.isEmpty {
            EmptyView()
        } else if scrolls {
            ScrollViewReader { proxy in
                ScrollView(.vertical) { grid }
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: model.selectedIndex) { _, _ in
                        if let shortcut = model.selectedShortcut {
                            withAnimation(.linear(duration: 0.1)) {
                                proxy.scrollTo(shortcut.id, anchor: .center)
                            }
                        }
                    }
                    .onChange(of: model.returnTarget?.id) { _, id in
                        // Without an anchor this scrolls only when the row is out of sight.
                        if let id { proxy.scrollTo(id) }
                    }
                    .onChange(of: model.recording?.noteText) { _, note in
                        guard note != nil else { return }
                        // After the note has taken its space from the grid, which can cover the row.
                        Task { if let id = model.recording?.shortcutID { proxy.scrollTo(id) } }
                    }
            }
        } else {
            grid
        }
    }

    private var grid: some View {
        let returnTargetID = model.returnTarget?.id
        return HStack(alignment: .top, spacing: MenuLayout.columnSpacing * scale) {
            ForEach(Array(model.columns.enumerated()), id: \.offset) { _, column in
                VStack(alignment: .leading, spacing: MenuLayout.sectionSpacing * scale) {
                    ForEach(column) { section in
                        MenuSectionView(section: section, model: model,
                                        appID: model.app.bundleIdentifier ?? model.app.appName,
                                        conflicts: model.conflicts,
                                        selectedShortcutID: model.selectedShortcut?.id,
                                        returnTargetID: returnTargetID,
                                        onActivate: onActivate,
                                        onCustomize: onCustomize,
                                        editor: editor,
                                        recording: model.recording,
                                        onToggleFavourite: { model.toggleFavourite($0) })
                    }
                }
                .frame(width: model.columns.count == 1 ? nil : MenuLayout.columnWidth * scale, alignment: .top)
                .frame(maxWidth: model.columns.count == 1 ? .infinity : nil, alignment: .top)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        HStack(spacing: 8) {
            if let icon = model.app.icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 20, height: 20)
            }
            Text(model.app.appName)
                .font(scale == 1 ? .headline : .system(size: 13 * scale, weight: .semibold))
                .lineLimit(1)
            countText
                .font(scale == 1 ? .subheadline : .system(size: 11 * scale))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 12)
            settingsButton
            exportButton
            modifierButtons
            searchField
        }
    }

    private var exportButton: some View {
        Button(action: exportShortcuts) {
            Image(systemName: copied ? "checkmark" : "square.and.arrow.up")
                .font(.system(size: 11 * scale, weight: .medium))
                .foregroundStyle(copied ? ThemeSettings.shared.keyAccent : .secondary)
                .frame(width: 22 * scale, height: 22 * scale)
                .animation(.easeInOut(duration: 0.15), value: copied)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(copied ? "Exported" : "Export shortcuts")
        .help("Export shortcuts")
    }

    private func exportShortcuts() {
        let md = ShortcutExporter.markdown(for: model.app)
        NSApp.activate()

        let alert = NSAlert()
        alert.window.level = .modalPanel
        alert.messageText = String(localized: "Export \(model.app.appName) Shortcuts")
        alert.informativeText = String(localized: "Save as a Markdown file, or copy to the clipboard.")
        alert.addButton(withTitle: String(localized: "Save as File…"))
        alert.addButton(withTitle: String(localized: "Copy to Clipboard"))
        alert.addButton(withTitle: String(localized: "Cancel"))

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            let panel = NSSavePanel()
            panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
            panel.nameFieldStringValue = String(localized: "\(model.app.appName) Shortcuts") + ".md"
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do {
                try md.write(to: url, atomically: true, encoding: .utf8)
                flashCopied()
            } catch {
                let errAlert = NSAlert()
                errAlert.messageText = String(localized: "Save Failed")
                errAlert.informativeText = error.localizedDescription
                errAlert.alertStyle = .warning
                errAlert.runModal()
            }
        case .alertSecondButtonReturn:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(md, forType: .string)
            flashCopied()
        default:
            break
        }
    }

    private func flashCopied() {
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }

    private var settingsButton: some View {
        Button(action: onOpenSettings) {
            Image(systemName: "gearshape")
                .font(.system(size: 11 * scale, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 22 * scale, height: 22 * scale)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Settings")
        .help("Settings")
    }

    private var modifierButtons: some View {
        let modifiers: [Character] = ["⌃", "⌥", "⇧", "⌘"]
        let appID = model.app.bundleIdentifier ?? model.app.appName
        return HStack(spacing: 3) {
            ForEach(modifiers, id: \.self) { glyph in
                let name = Text(verbatim: spokenKeys(String(glyph)))
                ModifierToggle(glyph: glyph, isActive: model.modifierFilter.contains(glyph)) {
                    model.toggleModifier(glyph)
                }
                .accessibilityLabel(name)
                .help(name)
            }
            if FavouritesStore.shared.hasFavourites(for: appID) {
                FavouritesToggle(isActive: model.showOnlyFavourites) {
                    model.showOnlyFavourites.toggle()
                }
            }
        }
    }

    private var countText: Text {
        let n = model.displayableCount
        if model.hasQuery || model.hasModifierFilter { return Text("\(model.matchCount) of \(n)") }
        if model.showsAllItems { return Text("\(n) menu items") }
        return Text("\(n) shortcuts")
    }

    private var searchField: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11 * scale))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Filter", text: $model.query)
                .textFieldStyle(.plain)
                .font(.system(size: 12 * scale))
                .focused($searchFocused)
                .frame(width: 150 * scale)
            if model.hasQuery {
                Button {
                    model.query = ""
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11 * scale))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear filter")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Theme.sectionHeaderFill, in: RoundedRectangle(cornerRadius: 6))
    }
}

/// Centered icon-over-text placeholder used for empty / no-match / no-app states.
struct PopupMessageView: View {
    @Environment(\.popupTextScale) private var scale
    let text: LocalizedStringKey
    let systemImage: String
    var compact = false

    var body: some View {
        if compact {
            Label(text, systemImage: systemImage)
                .font(.system(size: 13 * scale))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 28 * scale))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(text)
                    .font(.system(size: 13 * scale))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// One menu's section card: a header bar, then shortcut rows optionally broken
/// up by sub-group labels for items that came from a submenu.
/// A card is absent when its groups contain no visible rows.
struct MenuSectionView: View {
    @Environment(\.popupTextScale) private var scale
    let section: MenuSection
    let model: PopupFilterModel
    var appID: String = ""
    var conflicts: [String: [ShortcutConflictEntry]] = [:]
    var selectedShortcutID: UUID? = nil
    var returnTargetID: UUID? = nil
    var onActivate: (Shortcut) -> Void = { _ in }
    var onCustomize: ((Shortcut) -> Void)? = nil
    var editor: NativeShortcutEditor? = nil
    var recording: ShortcutRecording? = nil
    var onToggleFavourite: (Shortcut) -> Void = { _ in }

    private func groupHasContent(_ group: ShortcutGroup) -> Bool {
        model.groupPassesFilter(group) && group.shortcuts.contains { !$0.isSeparator && model.isShown($0) }
    }

    private var hasVisibleContent: Bool {
        section.groups.contains { groupHasContent($0) }
    }

    var body: some View {
        if hasVisibleContent {
            VStack(alignment: .leading, spacing: MenuLayout.rowSpacing * scale) {
                Text(section.title)
                    .font(.system(size: 12 * scale, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4 * scale)
                    .background(Theme.sectionHeaderFill, in: RoundedRectangle(cornerRadius: 6))
                    .padding(.bottom, 2)
                    .accessibilityAddTraits(.isHeader)

                ForEach(section.groups) { group in
                    if groupHasContent(group) {
                        if let groupTitle = group.title {
                            SubGroupHeader(title: groupTitle)
                        }
                        let items = MenuLayout.cleanSeparators(group.shortcuts.filter { model.isShown($0) })
                        ForEach(items) { shortcut in
                            if shortcut.isSeparator {
                                Divider().padding(.horizontal, 8 * scale)
                            } else {
                                ShortcutRow(shortcut: shortcut,
                                            appID: appID,
                                            selected: selectedShortcutID == shortcut.id,
                                            isReturnTarget: returnTargetID == shortcut.id,
                                            dimmed: model.isDimmed(shortcut),
                                            conflictHelp: conflicts[shortcut.keys].flatMap {
                                                Shortcut.conflictHelp(for: shortcut.id, among: $0)
                                            },
                                            onActivate: onActivate,
                                            onCustomize: onCustomize,
                                            editor: editor,
                                            recording: recording?.shortcutID == shortcut.id ? recording : nil,
                                            isUnavailable: model.unavailableShortcutID == shortcut.id,
                                            hideScopeAppName: model.app.bundleIdentifier == nil ? nil : model.app.appName,
                                            onHideCommand: model.canHide(shortcut) ? { allApps in
                                                model.hideCommand(shortcut, inAllApps: allApps)
                                            } : nil,
                                            onToggleFavourite: { onToggleFavourite(shortcut) })
                            }
                        }
                    }
                }
            }
        }
    }
}

/// A compact label shown above a submenu's shortcuts inside a section card.
/// Visually subordinate to the section header: smaller, tertiary colour, no fill.
private struct SubGroupHeader: View {
    @Environment(\.popupTextScale) private var scale
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 11 * scale, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 8)
            .padding(.top, 6 * scale)
            .padding(.bottom, scale)
    }
}

/// A single row: right-aligned key glyphs followed by the command name.
///
/// Deactivated system shortcuts are shown dimmed when enabled in Settings.
///
/// Rows with an AX element are clickable: tapping them fires `onActivate` so
/// `PopupController` can dismiss the popup and execute the shortcut.
struct ShortcutRow: View {
    @Environment(\.popupTextScale) private var scale
    let shortcut: Shortcut
    /// App identifier used to check and toggle favourite status.
    var appID: String = ""
    var selected: Bool = false
    /// Return would run this row although it isn't selected: outlined, not filled.
    var isReturnTarget = false
    /// Fades the row and disables pointer activation.
    var dimmed: Bool = false
    /// Set when this key binding is shared with other commands: says which ones.
    var conflictHelp: String? = nil
    var onActivate: (Shortcut) -> Void = { _ in }
    var onCustomize: ((Shortcut) -> Void)? = nil
    var editor: NativeShortcutEditor? = nil
    /// Set while this row records a new shortcut.
    var recording: ShortcutRecording? = nil
    var isUnavailable = false
    var hideScopeAppName: String?
    var onHideCommand: ((Bool) -> Void)?
    var onToggleFavourite: () -> Void = {}

    @State private var hovered = false

    private var editing: RowEditing {
        RowEditing(shortcut, editor: editor, hasCustomShortcuts: onCustomize != nil)
    }
    private var nativeEditor: NativeShortcutEditor? { dimmed ? nil : editing.native }
    private var customizable: Bool { !dimmed && editing.canCustomize }

    private var clickable: Bool { shortcut.axElement != nil && !dimmed }
    private var isFavourite: Bool {
        !appID.isEmpty && FavouritesStore.shared.isFavourite(shortcut, appID: appID)
    }
    private var showStar: Bool { !dimmed && !appID.isEmpty && (hovered || isFavourite) }
    private var favouriteHelp: LocalizedStringKey {
        isFavourite ? "Remove from favourites" : "Add to favourites"
    }
    /// Orange marks a note that needs attention; its text stays in the normal colour.
    private var recordingBorder: Color {
        recording?.needsAttention == true ? .orange : ThemeSettings.shared.keyAccent
    }
    private var canFavourite: Bool { !dimmed && !appID.isEmpty }

    private func copyShortcut() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(shortcut.keys, forType: .string)
    }

    @ViewBuilder
    var body: some View {
        if clickable && recording == nil {
            row.accessibilityAction { onActivate(shortcut) }
        } else {
            row
        }
    }

    private var row: some View {
        HStack(spacing: 8) {
            HStack(spacing: 3) {
                if let conflictHelp, !dimmed {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 8 * scale, weight: .bold))
                        .foregroundStyle(Theme.conflictAccent)
                        .help(conflictHelp)
                }
                keysText(recording.map { $0.preview.isEmpty ? "…" : $0.preview } ?? shortcut.keys)
                    .font(.system(size: 12 * scale, weight: .medium, design: .rounded))
                    .foregroundStyle(dimmed ? Theme.fadedText : ThemeSettings.shared.keyAccentText)
            }
            .frame(width: Theme.keyColumnWidth * scale, alignment: .trailing)
            if isUnavailable && recording == nil {
                Text("Not available right now")
                    .font(.system(size: 11 * scale))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(shortcut.title)
            } else {
                Text(shortcut.title)
                    .font(.system(size: 12 * scale))
                    .foregroundStyle(dimmed ? Theme.fadedText : Color.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(shortcut.title)
            }
            Spacer(minLength: 0)
            Button(action: onToggleFavourite) {
                Image(systemName: isFavourite ? "star.fill" : "star")
                    .font(.system(size: 10 * scale))
                    .foregroundStyle(isFavourite ? ThemeSettings.shared.keyAccentText : Color.secondary.opacity(0.5))
            }
            .buttonStyle(.plain)
            .opacity(showStar ? 1 : 0)
            .allowsHitTesting(showStar)
            .accessibilityHidden(true)
            .help(Text(favouriteHelp))
        }
        .frame(height: MenuLayout.rowHeight * scale)
        .background(
            RoundedRectangle(cornerRadius: 4)
                .fill(
                    selected ? Color.accentColor.opacity(0.2) :
                    Color.primary.opacity(clickable && hovered ? 0.07 : 0)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(recordingBorder, lineWidth: recording == nil ? 0 : 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(Color.accentColor.opacity(0.6), lineWidth: isReturnTarget ? 1 : 0)
        )
        .onHover { hovered = $0 }
        .onTapGesture { if clickable && recording == nil { onActivate(shortcut) } }
        .contextMenu {
            if clickable { Button("Run") { onActivate(shortcut) } }
            if !shortcut.keys.isEmpty { Button("Copy Shortcut", action: copyShortcut) }
            if canFavourite {
                Button(isFavourite ? "Remove from favourites" : "Add to favourites", action: onToggleFavourite)
            }
            if let onHideCommand {
                Menu("Hide Command") {
                    if let hideScopeAppName { Button("In \(hideScopeAppName)") { onHideCommand(false) } }
                    Button("In All Apps") { onHideCommand(true) }
                }
            }
            if let nativeEditor {
                Button(shortcut.keys.isEmpty ? "Set Shortcut…" : "Change Shortcut…") { nativeEditor.record(shortcut) }
                if nativeEditor.isCustomized(shortcut) {
                    Button("Restore Default Shortcut") { nativeEditor.restoreDefault(shortcut) }
                }
            }
            if customizable, let onCustomize {
                Button("Change Shortcut in CustomShortcuts…") { onCustomize(shortcut) }
            }
        }
        // Collapse the two Text children into one VoiceOver element so the
        // screen reader speaks "New Conversation, Shift Command N" rather than
        // announcing the raw glyph string "⇧⌘N" and the title separately.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shortcutAccessibilityLabel(shortcut, conflictHelp: conflictHelp))
        .accessibilityValue(recording?.spokenNote ?? "")
        .accessibilityAddTraits(clickable ? .isButton : [])
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(isUnavailable ? Text("Not available right now") : Text(""))
        .accessibilityActions {
            if !shortcut.keys.isEmpty { Button("Copy Shortcut", action: copyShortcut) }
            if canFavourite {
                Button(isFavourite ? "Remove from favourites" : "Add to favourites", action: onToggleFavourite)
            }
            if let onHideCommand {
                if let hideScopeAppName { Button("Hide Command in \(hideScopeAppName)") { onHideCommand(false) } }
                Button("Hide Command in All Apps") { onHideCommand(true) }
            }
            if customizable, let onCustomize {
                Button("Change Shortcut in CustomShortcuts…") { onCustomize(shortcut) }
            }
            if let nativeEditor {
                Button(shortcut.keys.isEmpty ? "Set Shortcut…" : "Change Shortcut…") { nativeEditor.record(shortcut) }
                if nativeEditor.isCustomized(shortcut) {
                    Button("Restore Default Shortcut") { nativeEditor.restoreDefault(shortcut) }
                }
            }
        }
    }
}

// MARK: - Modifier filter toggle

private struct ModifierToggle: View {
    @Environment(\.popupTextScale) private var scale
    let glyph: Character
    let isActive: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(String(glyph))
                .font(.system(size: 12 * scale, weight: .medium, design: .rounded))
                .foregroundStyle(isActive ? Theme.activeToggleForeground : ThemeSettings.shared.keyAccentText)
                .frame(width: 22 * scale, height: 22 * scale)
                .background(isActive ? ThemeSettings.shared.keyAccent : Color.clear,
                            in: RoundedRectangle(cornerRadius: 4))
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(ThemeSettings.shared.keyAccent.opacity(isActive ? 1.0 : 0.4), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityValue(isActive ? "on" : "off")
    }
}

// MARK: - Favourites filter toggle

private struct FavouritesToggle: View {
    @Environment(\.popupTextScale) private var scale
    let isActive: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isActive ? "star.fill" : "star")
                .font(.system(size: 11 * scale, weight: .medium))
                .foregroundStyle(isActive ? Theme.activeToggleForeground : ThemeSettings.shared.keyAccentText)
                .frame(width: 22 * scale, height: 22 * scale)
                .background(isActive ? ThemeSettings.shared.keyAccent : Color.clear,
                            in: RoundedRectangle(cornerRadius: 4))
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(ThemeSettings.shared.keyAccent.opacity(isActive ? 1.0 : 0.4), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Favourites")
        .help("Favourites")
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityValue(isActive ? "on" : "off")
    }
}

// MARK: - Key-string rendering

/// Renders a key string with the Globe and microphone markers drawn as SF Symbols.
func keysText(_ keys: String) -> Text {
    guard !keys.isEmpty else { return Text(verbatim: "") }
    let symbols = [ShortcutFormatter.globe: "globe", ShortcutFormatter.microphone: "mic"]
    // Keep the modifier sequence together in right-to-left labels and popups.
    let text = keys.reduce(Text(verbatim: "\u{2066}")) { text, ch in
        if let name = symbols[String(ch)] {
            return text + Text(Image(systemName: name))
        }
        return text + Text(verbatim: String(ch))
    }
    return text + Text(verbatim: "\u{2069}")
}

// MARK: - TipBannerView

private struct TipBannerView: View {
    @Environment(\.popupTextScale) private var scale
    let tip: PopupTip
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "lightbulb")
                .font(.system(size: 10 * scale))
                .foregroundStyle(ThemeSettings.shared.keyAccent)

            Text(tip.text)
                .font(.system(size: 10 * scale))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10 * scale, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
            .help("Dismiss tip")
            .accessibilityLabel("Dismiss tip")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(ThemeSettings.shared.keyAccent.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(ThemeSettings.shared.keyAccent.opacity(0.2), lineWidth: 1)
                )
        )
        .transition(.opacity.animation(.easeOut(duration: 0.15)))
    }
}

// MARK: - RecordingNoteView

/// What to press, or what was wrong with the last key press, while a row records a shortcut.
/// Has the full popup width, because the notes don't fit into a row.
private struct RecordingNoteView: View {
    @Environment(\.popupTextScale) private var scale
    let recording: ShortcutRecording

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: recording.needsAttention ? "exclamationmark.triangle.fill" : "keyboard")
                .foregroundStyle(recording.needsAttention ? Color.orange : Color.secondary)
                .accessibilityHidden(true)
            Text(recording.noteText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(recording.spokenNote)
            Spacer(minLength: 0)
        }
        .font(.system(size: 11 * scale))
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Theme.sectionHeaderFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.orange.opacity(recording.needsAttention ? 0.45 : 0), lineWidth: 1)
        )
    }
}

// MARK: - HiddenNoticeView

/// Confirms a hidden command and offers the way back.
private struct HiddenNoticeView: View {
    @Environment(\.popupTextScale) private var scale
    let hidden: HiddenCommand
    let onUndo: () -> Void
    let onManage: () -> Void
    let onDismiss: () -> Void

    static func message(for hidden: HiddenCommand) -> String {
        let message = String(localized: "“\(hidden.title)” is hidden.")
        guard hidden.activatedOtherRules else { return message }
        return message + " " + String(localized: "Hiding was off. From now on, your other ignored commands are hidden too.")
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "eye.slash")
                .font(.system(size: 10 * scale))
                .foregroundStyle(ThemeSettings.shared.keyAccent)
                .accessibilityHidden(true)

            Text(Self.message(for: hidden))
                .font(.system(size: 10 * scale))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)

            Group {
                Button("Undo", action: onUndo)
                Button("Manage…", action: onManage)
            }
            .controlSize(.small)
            .fixedSize()

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10 * scale, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
            .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Theme.sectionHeaderFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .transition(.opacity.animation(.easeOut(duration: 0.15)))
    }
}

// MARK: - NudgeBannerView

private struct NudgeBannerView: View {
    @Environment(\.popupTextScale) private var scale
    let nudge: PopupNudge
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: nudge.icon)
                .font(.system(size: 10 * scale))
                .foregroundStyle(ThemeSettings.shared.keyAccent)

            Button {
                NSWorkspace.shared.open(nudge.url)
                onDismiss()
            } label: {
                Text(nudge.text)
                    .font(.system(size: 10 * scale))
                    .foregroundStyle(.link)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10 * scale, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
            .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(ThemeSettings.shared.keyAccent.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(ThemeSettings.shared.keyAccent.opacity(0.2), lineWidth: 1)
                )
        )
        .transition(.opacity.animation(.easeOut(duration: 0.15)))
    }
}

// MARK: - DisambiguationOverlay

/// Covers the shortcut grid when the user presses a key combo that several rows share,
/// or one that belongs to a hidden (ignored) menu or to KeyMinder too. Lets the user
/// choose which action to run, or cancel. Scrolls in a popup too low for all buttons.
private struct DisambiguationOverlay: View {
    @Environment(\.popupTextScale) private var scale
    let state: DisambiguationState
    /// Index of the keyboard-focused button (driven by Tab in PopupController).
    let focusedIndex: Int
    /// Called for app shortcuts — hides the popup and AX-activates the shortcut.
    let onActivateAppShortcut: (Shortcut) -> Void
    /// Called for KeyMinder actions and cancel — clears the overlay then runs the closure.
    let onChooseKMAction: (@escaping () -> Void) -> Void

    var body: some View {
        ZStack {
            // Dim the grid behind the card.
            Color.black.opacity(0.18)
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 12) {
                Text("What should happen?")
                    .font(.system(size: 13 * scale, weight: .bold))

                ViewThatFits(in: .vertical) {
                    buttons
                    ScrollViewReader { proxy in
                        ScrollView(.vertical) { buttons }
                            .onChange(of: focusedIndex) { _, index in proxy.scrollTo(index) }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 300 * scale)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.cornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cornerRadius)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
        }
    }

    private var buttons: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(state.shortcuts.enumerated()), id: \.offset) { i, shortcut in
                Button {
                    onActivateAppShortcut(shortcut)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(shortcut.title) in \(state.appName)")
                            // Rows that share their keys can share the title too.
                            if state.shortcuts.count > 1, !shortcut.parents.isEmpty {
                                Text(verbatim: shortcut.parents.joined(separator: " › "))
                                    .font(.system(size: 10 * scale))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } icon: {
                        Image(systemName: "arrow.right.circle")
                    }
                }
                .buttonStyle(DisambiguationButtonStyle(isPrimary: true, isFocused: focusedIndex == i))
                .id(i)
            }

            if let km = state.keyMinderAction {
                let kmIndex = state.shortcuts.count
                let handler = km.handler
                Button {
                    onChooseKMAction { handler() }
                } label: {
                    Label {
                        Text(verbatim: km.title)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } icon: {
                        Image(systemName: "k.circle")
                    }
                }
                .buttonStyle(DisambiguationButtonStyle(isPrimary: false, isFocused: focusedIndex == kmIndex))
                .id(kmIndex)
                if let note = km.note {
                    Text(verbatim: note)
                        .font(.system(size: 10 * scale))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
            }

            let cancelIndex = state.buttonCount - 1
            Button {
                onChooseKMAction {}
            } label: {
                Text("Cancel")
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .buttonStyle(DisambiguationButtonStyle(isPrimary: false, isFocused: focusedIndex == cancelIndex))
            .id(cancelIndex)
        }
    }
}

// MARK: - RowActionOverlay

/// The action list of the selected row, opened with Space. Navigated like the
/// disambiguation overlay; scrolls in a popup too low for all actions.
private struct RowActionOverlay: View {
    @Environment(\.popupTextScale) private var scale
    let list: RowActionList
    let onChoose: (RowAction) -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.18)
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 8) {
                Text(list.shortcut.title)
                    .font(.system(size: 13 * scale, weight: .bold))
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)

                ViewThatFits(in: .vertical) {
                    buttons
                    ScrollViewReader { proxy in
                        ScrollView(.vertical) { buttons }
                            .onChange(of: list.focused) { _, action in proxy.scrollTo(action) }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: 320 * scale)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Theme.cornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cornerRadius)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
        }
    }

    private var buttons: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(list.actions, id: \.self) { action in
                Button { onChoose(action) } label: {
                    Label {
                        Text(verbatim: action.title)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } icon: {
                        Image(systemName: action.systemImage).frame(width: 18 * scale)
                    }
                }
                .buttonStyle(DisambiguationButtonStyle(isPrimary: action == .run,
                                                       isFocused: action == list.focused))
                .accessibilityAddTraits(action == list.focused ? .isSelected : [])
            }
        }
    }
}

private struct DisambiguationButtonStyle: ButtonStyle {
    @Environment(\.popupTextScale) private var scale
    let isPrimary: Bool
    var isFocused: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12 * scale))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(configuration.isPressed
                          ? Color.primary.opacity(0.10)
                          : (isPrimary ? ThemeSettings.shared.keyAccent.opacity(0.12) : Color.primary.opacity(0.05)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(ThemeSettings.shared.keyAccent, lineWidth: 1.5)
                    .opacity(isFocused ? 1 : 0)
            )
            .foregroundStyle(isPrimary ? ThemeSettings.shared.keyAccentText : Color.primary)
    }
}

// MARK: - UserDefaults: popup tip index

extension UserDefaults {
    private static let popupTipIndexKey = "popupTipIndex"

    var popupTipIndex: Int {
        get { integer(forKey: Self.popupTipIndexKey) }
        set { set(newValue, forKey: Self.popupTipIndexKey) }
    }
}

// MARK: - UserDefaults: growth nudges

extension UserDefaults {
    var popupOpenCount: Int {
        get { integer(forKey: "popupOpenCount") }
        set { set(newValue, forKey: "popupOpenCount") }
    }

    var didPromptGitHubStar: Bool {
        get { bool(forKey: "didPromptGitHubStar") }
        set { set(newValue, forKey: "didPromptGitHubStar") }
    }
}
