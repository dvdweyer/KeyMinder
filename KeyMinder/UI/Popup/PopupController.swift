// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI

/// Owns the floating popup panel: builds its SwiftUI content, sizes and centers
/// it, and tears it down on any of the expected dismissal signals.
@MainActor
final class PopupController {

    /// Called when the onboarding "Grant Access" button is pressed.
    var onGrant: () -> Void = {}
    /// Called when the onboarding "Open Settings" button is pressed.
    var onOpenSettings: () -> Void = {}
    /// Called when "Manage…" is pressed after hiding a command.
    var onManageHidden: () -> Void = {}
    /// Called when the onboarding "Show me how" button (macOS 27.3+) is pressed.
    var onShowGuide: () -> Void = {}
    /// Called when a shortcut edit or ignore rule invalidates cached menus.
    var onMenuDataChanged: () -> Void = {}
    /// Called the moment `AXIsProcessTrusted()` becomes true while the
    /// onboarding screen is visible. AppDelegate should re-run its scrape/show
    /// path here so the popup refreshes with real shortcut content.
    var onPermissionGranted: () -> Void = {}
    var onLoadingDismissed: () -> Void = {}
    var onHide: () -> Void = {}

    private var panel: PopupPanel?
    private var eventMonitors: [Any] = []
    private var workspaceObserver: NSObjectProtocol?
    private let ownPID = NSRunningApplication.current.processIdentifier

    /// Live filter state for the current shortcuts presentation, if any. Read by
    /// the Esc handlers so Esc clears a non-empty filter before dismissing.
    private var filterModel: PopupFilterModel?

    /// Query from the most recently closed/replaced model and its app's bundle ID.
    /// Restored when the same app reopens so the filter persists across toggles.
    private var lastFilterQuery: String = ""
    private var lastFilterBundleID: String? = nil

    /// Shortcuts from ignored menus (e.g. Apple menu) for the current app.
    /// Not shown in the popup; used to trigger chord disambiguation.
    private var ignoredMenuShortcuts: [Shortcut] = []
    /// Display name of the frontmost app, used in the disambiguation overlay.
    private var currentAppName: String = ""

    // MARK: - Permission polling

    /// Fires every 0.5 s while the onboarding screen is visible and checks
    /// `AXIsProcessTrusted()`. Invalidated the moment trust is granted or the
    /// popup is hidden.
    private var permissionPollTimer: Timer?

    var isVisible: Bool { panel?.isVisible ?? false }
    private(set) var isLoading = false
    /// These messages have no buttons, so Return closes them like an alert.
    private var closesOnReturn = false

    /// True while a row waits for the keys of its new shortcut.
    var isRecordingShortcut: Bool { filterModel?.recording != nil }

    // MARK: - Animation state

    /// Monotonically-increasing generation token. Incremented on every show/hide
    /// call so that completion blocks from superseded animations are no-ops.
    private var animationGeneration = 0
    private var checkingActivationForGeneration: Int?
    private var unavailableNotice: Task<Void, Never>?

    // MARK: - Show / hide

    /// Presents the panel with `content`, fading in over ~0.12 s.
    func show(_ content: PopupContent) {
        if case .loading = content { isLoading = true } else { isLoading = false }
        switch content {
        case .noQuiz, .notResponding: closesOnReturn = true
        default: closesOnReturn = false
        }
        // Manage the permission-poll timer: run it only while the onboarding
        // screen is visible, and stop it the moment any other content is shown.
        switch content {
        case .needsPermission: startPermissionPoll(for: nil)
        case .noAccess(_, let pid): startPermissionPoll(for: pid)
        default: stopPermissionPoll()
        }

        if case .shortcuts(let app) = content {
            UserDefaults.standard.popupOpenCount += 1
            ignoredMenuShortcuts = app.ignoredMenuShortcuts
            currentAppName = app.appName
        }

        let panel = panel ?? makePanel()
        self.panel = panel

        apply(content, to: panel)

        // Invalidate any in-flight hide-fade completion so it won't orderOut.
        animationGeneration += 1

        // Start from invisible so the fade-in is perceptible.
        panel.alphaValue = 0
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        // Prime a very subtle scale-up on the content layer (0.98 → 1.0).
        // NSHostingView is always layer-backed; we set the model value
        // immediately (no implicit animation) so it's in place before the
        // window appears, then animate it to identity alongside the fade.
        if !reduceMotion, let layer = panel.contentView?.layer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.transform = CATransform3DMakeScale(0.98, 0.98, 1.0)
            CATransaction.commit()
        }

        if isLoading {
            panel.orderFrontRegardless()
        } else {
            panel.makeKeyAndOrderFront(nil)
        }
        switch content {
        case .noQuiz(let appName):
            announce(String(localized: "\(appName) has no keyboard shortcuts to quiz."), in: panel)
        case .notResponding(let appName):
            announce(String(localized: "\(appName) may not be responding. Try again in a moment."), in: panel)
        default: break
        }
        installDismissalMonitors()

        // Fade in.
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }

        // Scale to identity in parallel with the fade.
        if !reduceMotion, let layer = panel.contentView?.layer {
            let anim = CABasicAnimation(keyPath: "transform.scale")
            anim.fromValue = 0.98
            anim.toValue   = 1.0
            anim.duration  = 0.12
            anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(anim, forKey: "showScale")
            // Commit the model to identity with actions disabled so Core
            // Animation doesn't implicitly tween back to the from-value.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.transform = CATransform3DIdentity
            CATransaction.commit()
        }
    }

    /// Builds, sizes, and centers the hosting view for `content` on `panel`.
    private func apply(_ content: PopupContent, to panel: PopupPanel) {
        if let old = filterModel {
            lastFilterQuery = old.query
            lastFilterBundleID = old.app.bundleIdentifier
        }
        filterModel = nil
        // Looked up once per show: in .activeAppWindow mode this is AX IPC on the main thread.
        let screen = Self.activeVisibleFrame(for: content)
        let (hosting, size) = makeContent(for: content, screen: screen)
        hosting.frame = CGRect(origin: .zero, size: size)
        panel.setContentSize(size)
        panel.contentView = hosting

        let origin = CGPoint(x: screen.midX - size.width / 2,
                             y: screen.midY - size.height / 2)
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
    }

    /// The visible frame of the screen the popup should appear on, per
    /// `UserDefaults.standard.popupDisplayMode`:
    /// - `.activeAppWindow` (default): the screen containing the frontmost app's
    ///   window, falling back to `mouseOrPrimaryFallback()` if that app has no
    ///   locatable window (e.g. a background-only app).
    /// - `.mouseCursor`: whichever screen contains the mouse cursor (the
    ///   previous, only, behaviour), falling back the same way.
    /// - `.mainDisplay`: always the display containing the menu bar.
    private static func activeVisibleFrame(for content: PopupContent) -> CGRect {
        switch UserDefaults.standard.popupDisplayMode {
        case .activeAppWindow:
            if case .shortcuts(let app) = content,
               let pid = app.pid,
               let screen = WindowScreenLocator.screen(forFrontmostPID: pid) {
                return screen.visibleFrame
            }
            return mouseOrPrimaryFallback()
        case .mouseCursor:
            return mouseOrPrimaryFallback()
        case .mainDisplay:
            if let screen = NSScreen.screens.first ?? NSScreen.main {
                return screen.visibleFrame
            }
            return sentinel
        }
    }

    /// Whichever display contains the mouse cursor, then the main screen, then
    /// the first screen in the list.
    ///
    /// Returns a geometry value rather than `NSScreen` so every fallback level
    /// is nil-safe.  `NSScreen.screens` can be momentarily empty during a
    /// display-reconfiguration event (e.g. connecting/disconnecting a monitor);
    /// the previous `NSScreen.screens[0]` subscript would crash in that window.
    /// If all three lookups return nil we fall back to a 1920×1080 sentinel at
    /// the origin, which is always large enough to safely centre the panel.
    private static func mouseOrPrimaryFallback() -> CGRect {
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) })
                     ?? NSScreen.main
                     ?? NSScreen.screens.first {
            return screen.visibleFrame
        }
        // No screen available during a display-reconfiguration race.
        // Use a conservative sentinel so the panel is positioned rather than crashing.
        return sentinel
    }

    private static var sentinel: CGRect { CGRect(x: 0, y: 0, width: 1920, height: 1080) }

    /// Fades the panel out over ~0.10 s and orders it out on completion.
    func hide(immediately: Bool = false) {
        if isLoading {
            isLoading = false
            onLoadingDismissed()
        }
        // Remove monitors at the very start so a click-outside during the
        // fade doesn't re-trigger a second hide().
        removeDismissalMonitors()
        // Stop permission polling whenever the popup goes away.
        stopPermissionPoll()
        ignoredMenuShortcuts = []
        currentAppName = ""
        unavailableNotice?.cancel()

        guard let panel else { return }

        animationGeneration += 1
        let generation = animationGeneration
        if immediately {
            panel.orderOut(nil)
            self.panel = nil
            onHide()
            return
        }

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.10
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            // The completion handler always fires on the main thread, so it's safe
            // to enter the main-actor domain to touch animationGeneration/panel.
            MainActor.assumeIsolated {
                // Guard against a show() that was called while we were fading out.
                // If generation differs, show() has already incremented it and
                // reclaimed self.panel — don't touch either.
                guard let self, generation == self.animationGeneration else { return }
                panel.orderOut(nil)
                panel.alphaValue = 1   // Reset so the next show() fade starts clean.
                // Release the panel so the NSWindow, its hosting view, and all
                // SwiftUI state trees are deallocated while the popup is idle.
                // show() recreates it via makePanel() on the next open.
                self.panel = nil
                self.onHide()
            }
        }
    }

    // MARK: - Panel

    private func makePanel() -> PopupPanel {
        let panel = PopupPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.animationBehavior = .utilityWindow
        return panel
    }

    // MARK: - Layout

    /// Builds the hosting view for `content` and the panel size to present it at.
    /// Non-shortcut states use fixed sizes; the shortcut grid keeps the analytic
    /// column/width math but *measures* its height from the real SwiftUI layout.
    private func makeContent(for content: PopupContent, screen: CGRect) -> (NSView, CGSize) {
        switch content {
        case .loading:
            return fixedContent(content, size: CGSize(width: 350, height: 72))
        case .needsPermission, .noAccess:
            return fixedContent(content, size: CGSize(width: 420, height: 300))
        case .noApp, .ignoredApp, .noQuiz, .notResponding:
            return fixedContent(content, size: CGSize(width: 360, height: 200))
        case .shortcuts(let app):
            guard !app.isEmpty else {
                return fixedContent(content, size: CGSize(width: 380, height: 200))
            }
            return measuredContent(content, app: app, screen: screen)
        }
    }

    /// Hosting view for the fixed-size states (onboarding, no app, empty app). They grow with
    /// the text size, but don't shrink: some translations need all of the room.
    private func fixedContent(_ content: PopupContent, size: CGSize) -> (NSView, CGSize) {
        let scale = max(1, UserDefaults.standard.popupTextSize.scale)
        let size = CGSize(width: size.width * scale, height: size.height * scale)
        let root = rootView(content, model: nil, width: size.width, height: size.height)
        return (NSHostingView(rootView: root), size)
    }

    /// Hosting view for the shortcut grid: column count and width come from the
    /// analytic layout, but the height is measured from the actual rendered
    /// content (no ScrollView), then clamped so the panel never exceeds the
    /// screen — overflow falls to the grid's own ScrollView.
    ///
    /// The panel is sized once here. In normal mode the layout is fixed for the
    /// life of the popup. Filtering hides rows within that layout. In all-entries mode the
    /// panel is still sized for shortcuts only; no-shortcut items join the
    /// ScrollView when the filter query reaches two characters.
    private func measuredContent(_ content: PopupContent, app: AppShortcuts,
                                 screen: CGRect) -> (NSView, CGSize) {
        let maxPanelHeight = screen.height * 0.86
        let scale = UserDefaults.standard.popupTextSize.scale

        // --- Column count + width. ---
        let horizontalBudget = screen.width * 0.96 - 2 * Theme.contentPadding
        let maxColumns = MenuLayout.columnCount(fitting: horizontalBudget, scale: scale)

        // In all-entries mode, distribute columns using shortcuts-only section
        // heights so the panel is sized for the compact initial view. No-shortcut
        // items appear inside the ScrollView once the query reaches 2 characters.
        //
        // `shortcutsOnly` returns (layout, full) pairs so the mapping back to full
        // sections is by UUID rather than title — crash-safe for apps that happen to
        // have two top-level menus with the same title. If every item lacks a shortcut
        // the pairs are empty; fall back to self-paired full sections so the popup
        // still has content to display.
        var sectionPairs: [(layout: MenuSection, full: MenuSection)]
        if app.includesItemsWithoutShortcuts {
            let pairs = Self.shortcutsOnly(app.sections)
            sectionPairs = pairs.isEmpty
                ? app.sections.map { (layout: $0, full: $0) }
                : pairs
        } else {
            sectionPairs = app.sections.map { (layout: $0, full: $0) }
        }

        // When wrapping is on, split sections that exceed 60 % of the max panel
        // height into continuation pieces (same title, repeated header). The layout
        // is split and the full section is cut at the same rows, so each piece keeps
        // exactly the rows between its layout boundaries — none dropped or repeated.
        if UserDefaults.standard.wrapLongSections {
            let maxColumnHeight = maxPanelHeight * 0.60
            sectionPairs = sectionPairs.flatMap { pair in
                MenuLayout.splitPaired(layout: pair.layout, full: pair.full, maxHeight: maxColumnHeight, scale: scale)
            }
        }

        let layoutSections = sectionPairs.map(\.layout)
        let count = min(layoutSections.count, maxColumns)
        let rawLayout = MenuLayout.distribute(layoutSections, columns: count)
        let distributedLayout = MenuLayout.consolidateTrailing(rawLayout)
        let actual = max(1, distributedLayout.count)

        let contentWidth = MenuLayout.width(columns: actual, scale: scale)
        let width = min(screen.width * 0.96, max(560 * scale, contentWidth + 2 * Theme.contentPadding))

        // Map layout sections back to full sections by UUID (stable, unique by
        // construction — each MenuSection.id is a let UUID generated at init).
        let fullByID = Dictionary(uniqueKeysWithValues: sectionPairs.map { ($0.layout.id, $0.full) })
        let displayColumns: [[MenuSection]] = distributedLayout.map { col in
            col.compactMap { fullByID[$0.id] }
        }

        // Height is measured with an empty query. When "Only show when searching" is
        // off, showsAllItems is true here too — the measurement correctly captures the
        // taller all-entries height. When it is on, no-shortcut rows are absent.
        let model = PopupFilterModel(app: app, columns: displayColumns, textScale: scale)
        model.onMenuDataChanged = { [weak self] in self?.onMenuDataChanged() }
        let editor = nativeEditor(for: model)
        model.editor = editor
        model.onCustomize = customizeHandler(for: model)
        let measureView = rootView(content, model: model, editor: editor, width: width,
                                   height: nil, scrolls: false)
        let measurer = NSHostingController(rootView: measureView)
        let naturalHeight = measurer.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let height = min(naturalHeight, maxPanelHeight)

        model.fitsWithoutScrolling = naturalHeight <= maxPanelHeight
        // Don't restore the saved query when "show when filtering" is active:
        // ignored items should only be revealed by typing in the current session,
        // not by a query that happened to match them in a previous one.
        let ignoreStore = IgnoreListStore.shared
        let queryRestoreAllowed = !(ignoreStore.isEnabled && ignoreStore.showWhenFiltering)
        if queryRestoreAllowed, let bid = app.bundleIdentifier, bid == lastFilterBundleID {
            model.query = lastFilterQuery
        }
        model.heldModifiers = Self.heldFilter(from: NSEvent.modifierFlags)
        filterModel = model

        let root = rootView(content, model: model, editor: editor, width: width,
                            height: height, scrolls: true)
        return (NSHostingView(rootView: root), CGSize(width: width, height: height))
    }

    /// Returns (layout, full) pairs for sections that contain at least one keyed
    /// shortcut. The layout copy holds only shortcuts with non-empty keys (for
    /// sizing); the full section is the original (for display). Pairing by value
    /// rather than title makes the caller's UUID-based lookup crash-safe when two
    /// top-level menus share a title.
    private static func shortcutsOnly(
        _ sections: [MenuSection]
    ) -> [(layout: MenuSection, full: MenuSection)] {
        sections.compactMap { section in
            let groups = section.groups.compactMap { group -> ShortcutGroup? in
                let shortcuts = group.shortcuts.filter { !$0.keys.isEmpty }
                return shortcuts.isEmpty ? nil : ShortcutGroup(title: group.title, shortcuts: shortcuts)
            }
            guard !groups.isEmpty else { return nil }
            return (layout: MenuSection(title: section.title, groups: groups), full: section)
        }
    }

    private func rootView(_ content: PopupContent,
                          model: PopupFilterModel?,
                          editor: NativeShortcutEditor? = nil,
                          width: CGFloat,
                          height: CGFloat? = nil,
                          scrolls: Bool = true) -> PopupRootView {
        PopupRootView(
            content: content,
            model: model,
            width: width,
            height: height,
            scrolls: scrolls,
            onGrant: { [weak self] in self?.onGrant() },
            onOpenSettings: { [weak self] in self?.onOpenSettings() },
            onManageHidden: { [weak self] in self?.onManageHidden() },
            onShowGuide: { [weak self] in self?.onShowGuide() },
            onActivate: { [weak self] shortcut in self?.activate(shortcut) },
            onRowAction: { [weak self] action in self?.perform(action) },
            onCustomize: customizeHandler(for: model),
            editor: editor
        )
    }

    // MARK: - Permission polling helpers

    /// Begins the 0.5 s poll for `AXIsProcessTrusted()`, or with `blockedPID` for read
    /// access to that app (27.3+ per-app access). Replaces any running poll.
    private func startPermissionPoll(for blockedPID: pid_t?) {
        stopPermissionPoll()
        pollGeneration += 1
        let generation = pollGeneration
        permissionPollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            // The timer fires on the main run loop; use assumeIsolated so the
            // compiler accepts main-actor property access inside the closure.
            MainActor.assumeIsolated {
                guard let self else { return }
                guard let blockedPID else {
                    if AccessibilityPermission.isTrusted {
                        self.stopPermissionPoll()
                        self.onPermissionGranted()
                    }
                    return
                }
                // The probe is blocking AX IPC, so it runs off the main thread; one at a time.
                guard !self.isProbingAccess else { return }
                self.isProbingAccess = true
                Task {
                    let access = await Task.detached(priority: .userInitiated) {
                        AccessibilityPermission.access(to: blockedPID)
                    }.value
                    self.isProbingAccess = false
                    guard self.pollGeneration == generation, self.permissionPollTimer != nil,
                          access == .granted else { return }
                    self.stopPermissionPoll()
                    self.onPermissionGranted()
                }
            }
        }
    }

    /// True while a per-app access probe from the permission poll is in flight.
    private var isProbingAccess = false
    /// Bumped per poll, so a probe that outlives its poll can't act on a newer one.
    private var pollGeneration = 0

    /// Stops and discards the permission-poll timer.
    private func stopPermissionPoll() {
        permissionPollTimer?.invalidate()
        permissionPollTimer = nil
    }

    // MARK: - Dismissal

    private func installDismissalMonitors() {
        removeDismissalMonitors()

        // Click anywhere outside our app dismisses.
        if let click = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown],
            handler: { [weak self] _ in self?.hide() }
        ) {
            eventMonitors.append(click)
        }

        // Esc while frontmost (works because we have Accessibility permission).
        // Used when the panel isn't key; same clear-then-dismiss semantics.
        // Security: this callback receives ALL system-wide keyDown events while the popup
        // is visible. Only keyCode 53 (Esc) must ever be acted upon here — do not log,
        // store, or forward any other key event data.
        if let globalKey = NSEvent.addGlobalMonitorForEvents(
            matching: [.keyDown],
            handler: { [weak self] event in if event.keyCode == 53 { _ = self?.handleEscape() } }
        ) {
            eventMonitors.append(globalKey)
        }

        // Key handling when the panel itself is key (e.g. the filter field has focus).
        // Esc clears the filter or dismisses; Tab advances/reverses the row selection;
        // Return activates the selected shortcut.
        if let localKey = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown],
            handler: { [weak self] event in
                guard let self else { return event }
                DoubleTapTrigger.shared.interruptTap()
                guard self.isPopupEvent(event) else { return event }
                if self.filterModel?.recording != nil {
                    self.handleRecordingKey(event)
                    return nil
                }
                let keyModifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
                let role = PopupKeyRole(keyCode: event.keyCode, modifierFlags: event.modifierFlags)
                let isReturn = event.keyCode == 36 || event.keyCode == 76
                let editor = self.panel?.firstResponder as? NSTextView
                // While an input method composes text, these keys choose, confirm or cancel it.
                if role != .other || isReturn, editor?.hasMarkedText() == true {
                    return event
                }
                if editor?.isFieldEditor == true, self.filterModel?.hasQuery == true,
                   let key = ShortcutFormatter.baseCharacter(of: event)?.lowercased(),
                   (keyModifiers == .command && ["a", "c", "x", "v", "z"].contains(key))
                    || (keyModifiers == [.command, .shift] && key == "z") {
                    return event
                }
                if self.filterModel?.actionList != nil {
                    self.handleActionListKey(role)
                    return nil
                }
                switch role {
                case .escape:
                    _ = self.handleEscape()
                    return nil
                case .move(let backwards):
                    if let model = self.filterModel, let d = model.disambiguation {
                        let count = d.buttonCount
                        if backwards {
                            model.disambiguationFocusedIndex = (model.disambiguationFocusedIndex - 1 + count) % count
                        } else {
                            model.disambiguationFocusedIndex = (model.disambiguationFocusedIndex + 1) % count
                        }
                    } else if backwards {
                        self.filterModel?.selectPrevious()
                    } else {
                        self.filterModel?.selectNext()
                    }
                    self.announceSelection()
                    return nil
                case .moveColumn(let right):
                    guard let model = self.filterModel else { return event }
                    guard model.disambiguation == nil else { return nil }
                    guard model.movesBetweenColumns else { return event }
                    let isMirrored = NSApp.userInterfaceLayoutDirection == .rightToLeft
                    model.selectColumn(after: right != isMirrored)
                    self.announceSelection()
                    return nil
                case .run:
                    if self.closesOnReturn {
                        self.hide()
                        return nil
                    }
                    if let model = self.filterModel, let d = model.disambiguation {
                        let idx = model.disambiguationFocusedIndex
                        if idx < d.shortcuts.count {
                            let shortcut = d.shortcuts[idx]
                            model.disambiguation = nil
                            self.activate(shortcut)
                        } else if let km = d.keyMinderAction, idx == d.shortcuts.count {
                            let handler = km.handler
                            model.disambiguation = nil
                            handler()
                        } else {
                            withAnimation { model.disambiguation = nil }
                        }
                        return nil
                    }
                    if let shortcut = self.filterModel?.returnShortcut {
                        self.activate(shortcut)
                        return nil
                    }
                    return event
                case .actions:
                    guard let model = self.filterModel, model.canOpenActionList else { return event }
                    model.openActionList()
                    if let list = model.actionList {
                        announce(list.shortcut.title + ", " + list.focused.title, in: self.panel)
                    }
                    return nil
                case .other:
                    // Chord invocation: ⌘ or ⌃ held + a visible shortcut matches the key
                    // combo → invoke it directly, or ask when several do.
                    let flags = event.modifierFlags
                    if flags.contains(.command) || flags.contains(.control) {
                        let matches = self.shortcuts(matching: event)
                        if let shortcut = matches.first,
                           let keysStr = ShortcutFormatter.keys(from: event) {
                            // If the key also maps to a KeyMinder action, show
                            // disambiguation rather than immediately invoking.
                            if matches.count > 1
                                || KeyMinderActions.action(for: keysStr,
                                                           onOpenSettings: { [weak self] in self?.onOpenSettings() },
                                                           onClose: { [weak self] in self?.hide() }) != nil {
                                self.showDisambiguation(shortcuts: matches, keys: keysStr)
                            } else {
                                self.activate(shortcut)
                            }
                            return nil
                        }
                        // No visible match — check shortcuts from ignored menus.
                        // If found, show disambiguation instead of falling through.
                        if let keysStr = ShortcutFormatter.keys(from: event),
                           !keysStr.isEmpty {
                            let candidates = self.ignoredMenuShortcuts.filter {
                                $0.keys == keysStr && $0.axElement != nil
                            }
                            if !candidates.isEmpty {
                                self.showDisambiguation(shortcuts: candidates, keys: keysStr)
                                return nil
                            }
                        }
                    }
                    // The filter field would take ⌥↩ as text and ⌃⇥ as a change of focus.
                    return isReturn || event.keyCode == 48 ? nil : event
                }
            }
        ) {
            eventMonitors.append(localKey)
        }

        // Modifier key presses update the held-modifier filter in real time.
        // Global fires when another app is frontmost (normal case for this popup);
        // local fires when the popup panel itself is key (search field focused).
        if let flagsGlobal = NSEvent.addGlobalMonitorForEvents(
            matching: .flagsChanged,
            handler: { [weak self] event in self?.handleFlagsChanged(event) }
        ) {
            eventMonitors.append(flagsGlobal)
        }
        if let flagsLocal = NSEvent.addLocalMonitorForEvents(
            matching: .flagsChanged,
            handler: { [weak self] event in
                guard let self else { return event }
                if self.isPopupEvent(event) {
                    self.handleFlagsChanged(event)
                } else if let model = self.filterModel {
                    model.heldModifiers.formIntersection(Self.heldFilter(from: event.modifierFlags))
                    if var recording = model.recording {
                        let held = Self.modifierPreview(event.modifierFlags)
                        recording.preview = String(recording.preview.filter { held.contains($0) })
                        model.recording = recording
                    }
                }
                return event
            }
        ) {
            eventMonitors.append(flagsLocal)
        }

        // Switching to another app (e.g. via ⌘-Tab) dismisses.
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard let self, let app, app.processIdentifier != self.ownPID else { return }
            MainActor.assumeIsolated { self.hide() }
        }
    }

    /// The visible shortcuts whose `keys` string matches the key event. Only shortcuts
    /// with an AX element (i.e. actionable) are considered.
    private func shortcuts(matching event: NSEvent) -> [Shortcut] {
        guard let model = filterModel,
              let keysStr = ShortcutFormatter.keys(from: event),
              !keysStr.isEmpty else { return [] }
        return model.visibleShortcuts.filter { $0.keys == keysStr && $0.axElement != nil }
    }

    /// Returns the "Change Shortcut in CustomShortcuts…" handler, or `nil` when
    /// CustomShortcuts isn't installed or the app has no bundle identifier.
    private func customizeHandler(for model: PopupFilterModel?) -> ((Shortcut) -> Void)? {
        guard let app = model?.app, let bundleID = app.bundleIdentifier, !bundleID.isEmpty,
              CustomShortcutsBridge.isInstalled else { return nil }
        let appName = app.appName
        return { [weak self] shortcut in
            self?.hide()
            if CustomShortcutsBridge.send(shortcut, appName: appName, bundleID: bundleID) {
                self?.onMenuDataChanged()
            }
        }
    }

    // MARK: - Native shortcut editing

    /// The editor for the popup's app, or `nil` when native editing is off or the
    /// app can't be edited. A sandboxed app without Full Disk Access gets an editor
    /// whose "Set Shortcut…" explains how to grant it.
    private func nativeEditor(for model: PopupFilterModel) -> NativeShortcutEditor? {
        guard UserKeyEquivalentStore.isEnabled,
              let bundleID = model.app.bundleIdentifier, let pid = model.app.pid else { return nil }
        let appName = model.app.appName
        switch UserKeyEquivalentStore.access(bundleID: bundleID, pid: pid) {
        case .unavailable:
            return nil
        case .needsFullDiskAccess:
            let explain: (Shortcut) -> Void = { [weak self] _ in
                self?.hide()
                Task { FullDiskAccess.explain(appName: appName) }
            }
            return NativeShortcutEditor(needsFullDiskAccess: true, customizedKeys: [],
                                        record: explain, restoreDefault: explain)
        case .writable(let domain):
            UserKeyEquivalentStore.moveMisplacedEntries(in: domain)
            let customizedKeys = Set(UserKeyEquivalentStore.equivalents(in: domain).keys)
            return NativeShortcutEditor(
                needsFullDiskAccess: false,
                customizedKeys: customizedKeys,
                record: { [weak self] shortcut in
                    let key = UserKeyEquivalent.menuPathKey(for: shortcut)
                    self?.startRecording(shortcut, isCustomized: key.map(customizedKeys.contains) ?? false)
                },
                restoreDefault: { [weak self] shortcut in self?.save(nil, for: shortcut) }
            )
        }
    }

    private func startRecording(_ shortcut: Shortcut, isCustomized: Bool) {
        guard let model = filterModel else { return }
        model.disambiguation = nil
        model.recording = ShortcutRecording(shortcutID: shortcut.id, isCustomized: isCustomized)
        // Keys must reach the local monitor, not the frontmost app.
        panel?.makeKey()
        showNote(.prompt)
    }

    /// Shows and speaks `note` on the recording row. Spoken even when it hasn't changed:
    /// the key press was swallowed, and VoiceOver would otherwise stay silent.
    private func showNote(_ note: ShortcutRecording.Note, pendingValue: String? = nil) {
        guard let model = filterModel, var state = model.recording else { return }
        state.note = note
        state.pendingValue = pendingValue
        model.recording = state
        announce(state.spokenNote, in: panel)
    }

    private func recordingShortcut(_ model: PopupFilterModel) -> Shortcut? {
        guard let id = model.recording?.shortcutID else { return nil }
        return model.app.sections.lazy.flatMap(\.shortcuts).first { $0.id == id }
    }

    /// Every key press while a row records lands here and is swallowed.
    private func handleRecordingKey(_ event: NSEvent) {
        guard let model = filterModel, let state = model.recording,
              let shortcut = recordingShortcut(model) else {
            filterModel?.recording = nil
            return
        }
        switch UserKeyEquivalent.action(for: event) {
        case .cancel:
            model.recording = nil
        case .clear:
            if let key = UserKeyEquivalent.menuPathKey(for: shortcut),
               let bundleID = model.app.bundleIdentifier, let pid = model.app.pid,
               UserKeyEquivalentStore.value(for: key, bundleID: bundleID, pid: pid) != nil {
                save(nil, for: shortcut)
            } else {
                model.recording = nil
            }
        case .invalid:
            showNote(.needsModifier)
        case .unsupportedKey:
            showNote(.unsupportedKey)
        case .record(let value):
            guard let display = SystemShortcutsProvider.formatUserKeyEquivalent(value) else {
                showNote(.unsupportedKey)
                return
            }
            if display == shortcut.keys {
                model.recording = nil
                return
            }
            if state.pendingValue != value, let other = conflict(for: display, excluding: shortcut, in: model) {
                showNote(.conflict(keys: display, title: other.title), pendingValue: value)
                return
            }
            save(value, for: shortcut)
        }
    }

    /// Another command in this app (menus the popup hides included) that already uses `keys`.
    private func conflict(for keys: String, excluding shortcut: Shortcut, in model: PopupFilterModel) -> Shortcut? {
        let all = model.app.sections.flatMap(\.shortcuts) + ignoredMenuShortcuts
        return all.first { $0.id != shortcut.id && !$0.isDisabled && !$0.isSeparator && $0.keys == keys }
    }

    /// Writes (or with `nil` removes) the shortcut, then closes the popup so the
    /// next one scrapes the app again.
    private func save(_ value: String?, for shortcut: Shortcut) {
        guard let model = filterModel, let bundleID = model.app.bundleIdentifier,
              let pid = model.app.pid, let key = UserKeyEquivalent.menuPathKey(for: shortcut) else { return }
        guard UserKeyEquivalentStore.set(value, for: key, bundleID: bundleID, pid: pid) else {
            showNote(.failed)
            return
        }
        if let value, let newKeys = SystemShortcutsProvider.formatUserKeyEquivalent(value) {
            FavouritesStore.shared.keysChanged(for: shortcut, to: newKeys, appID: bundleID)
        }
        model.recording = nil
        let appName = model.app.appName
        hide()
        onMenuDataChanged()
        Task { AppRelauncher.offerRelaunch(pid: pid, bundleID: bundleID, appName: appName) }
    }

    private func announceSelection() {
        guard let model = filterModel, let shortcut = model.selectedShortcut,
              model.disambiguation == nil else { return }
        let conflict = model.conflicts[shortcut.keys].flatMap {
            Shortcut.conflictHelp(for: shortcut.id, among: $0)
        }
        announce(shortcutAccessibilityLabel(shortcut, conflictHelp: conflict), in: panel, priority: .medium)
    }

    /// While the action list is open it takes every key, so that nothing reaches the
    /// filter or the app's shortcuts behind it.
    private func handleActionListKey(_ role: PopupKeyRole) {
        guard let model = filterModel, let list = model.actionList else { return }
        switch role {
        case .escape:
            _ = handleEscape()
        case .move(let backwards):
            model.actionList?.moveFocus(backwards: backwards)
            if let title = model.actionList?.focused.title { announce(title, in: panel, priority: .medium) }
        case .run:
            perform(list.focused)
        case .moveColumn, .actions, .other:
            break
        }
    }

    private func perform(_ action: RowAction) {
        guard let model = filterModel, let shortcut = model.actionList?.shortcut else { return }
        model.actionList = nil
        switch action {
        case .run: activate(shortcut)
        case .toggleFavourite: model.toggleFavourite(shortcut)
        case .copy:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(shortcut.keys, forType: .string)
        case .hide: model.hideCommand(shortcut, inAllApps: false)
        case .hideInAllApps: model.hideCommand(shortcut, inAllApps: true)
        case .setShortcut: model.editor?.record(shortcut)
        case .restoreDefault: model.editor?.restoreDefault(shortcut)
        case .customize: model.onCustomize?(shortcut)
        case .export: model.exportRequest += 1
        case .settings: onOpenSettings()
        case .cancel: break
        }
    }

    /// Dismisses the popup and fires the AX press action for `shortcut`.
    private func activate(_ shortcut: Shortcut) {
        guard let model = filterModel, let pid = model.app.pid, shortcut.axElement != nil else { return }
        let generation = animationGeneration
        guard checkingActivationForGeneration != generation else { return }
        checkingActivationForGeneration = generation

        Task { [weak self] in
            let enabled = await Task.detached(priority: .userInitiated) {
                ShortcutActivator.canActivate(shortcut, expectedPID: pid)
            }.value
            guard let self, animationGeneration == generation else { return }
            checkingActivationForGeneration = nil
            guard enabled else {
                model.unavailableShortcutID = shortcut.id
                announce(shortcut.title + ". " + String(localized: "Not available right now"), in: panel)
                unavailableNotice?.cancel()
                unavailableNotice = Task {
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { return }
                    model.unavailableShortcutID = nil
                }
                return
            }

            hide(immediately: true)
            Task.detached(priority: .userInitiated) {
                ShortcutActivator.activate(shortcut, expectedPID: pid)
            }
        }
    }

    /// Shows the disambiguation overlay for `shortcuts`, which share `keys` with each other or
    /// with KeyMinder, or come from an ignored menu.
    private func showDisambiguation(shortcuts: [Shortcut], keys: String) {
        guard let model = filterModel else { return }
        let kmAction = KeyMinderActions.action(for: keys,
                                               onOpenSettings: { [weak self] in self?.onOpenSettings() },
                                               onClose: { [weak self] in self?.hide() })
        model.disambiguationFocusedIndex = 0
        withAnimation {
            model.disambiguation = DisambiguationState(
                shortcuts: shortcuts,
                appName: currentAppName,
                keyMinderAction: kmAction
            )
        }
    }

    /// Esc behaviour: clear disambiguation first, then text filter, then toggled
    /// modifier filter, then favourites filter, then dismiss.
    @discardableResult
    private func handleEscape() -> Bool {
        if let filterModel, filterModel.recording != nil {
            filterModel.recording = nil
            return true
        }
        if let filterModel, filterModel.disambiguation != nil {
            withAnimation { filterModel.disambiguation = nil }
            return true
        }
        if let filterModel, filterModel.actionList != nil {
            filterModel.actionList = nil
            return true
        }
        if let filterModel, filterModel.hasQuery {
            filterModel.query = ""
            return true
        }
        if let filterModel, filterModel.hasToggledModifiers {
            filterModel.clearToggledModifiers()
            return true
        }
        if let filterModel, filterModel.showOnlyFavourites {
            filterModel.showOnlyFavourites = false
            return true
        }
        hide()
        return false
    }

    /// Updates `filterModel.heldModifiers` to reflect which modifier keys are
    /// currently pressed, as reported by a `flagsChanged` event.
    private static func modifierPreview(_ flags: NSEvent.ModifierFlags) -> String {
        var result = ""
        if flags.contains(.control) { result += "⌃" }
        if flags.contains(.option)  { result += "⌥" }
        if flags.contains(.shift)   { result += "⇧" }
        if flags.contains(.command) { result += "⌘" }
        return result
    }

    private func handleFlagsChanged(_ event: NSEvent) {
        guard let filterModel else { return }
        // While recording, held modifiers preview the new shortcut instead of filtering.
        if var state = filterModel.recording {
            state.preview = Self.modifierPreview(event.modifierFlags)
            filterModel.recording = state
            return
        }
        filterModel.heldModifiers = Self.heldFilter(from: event.modifierFlags)
    }

    private func isPopupEvent(_ event: NSEvent) -> Bool {
        guard let panel, NSApp.modalWindow == nil else { return false }
        return event.window === panel || (event.window == nil && event.windowNumber == panel.windowNumber)
    }

    /// Returns the held modifier glyphs that act as a filter, according to `flags`.
    private static func heldFilter(from flags: NSEvent.ModifierFlags) -> Set<Character> {
        var held: Set<Character> = []
        if flags.contains(.command) { held.insert("⌘") }
        if flags.contains(.option)  { held.insert("⌥") }
        if flags.contains(.shift)   { held.insert("⇧") }
        if flags.contains(.control) { held.insert("⌃") }
        return PopupFilterModel.heldFilter(for: held)
    }

    private func removeDismissalMonitors() {
        for monitor in eventMonitors {
            NSEvent.removeMonitor(monitor)
        }
        eventMonitors.removeAll()
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
            self.workspaceObserver = nil
        }
    }
}
