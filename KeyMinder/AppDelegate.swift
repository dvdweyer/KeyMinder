// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import os
import Sparkle
import SwiftUI

// Suppresses Sparkle's built-in first-run "check automatically?" dialog so the
// onboarding wizard (WelcomeLoginStep) is the single place this preference is set.
private final class UpdaterDelegate: NSObject, SPUUpdaterDelegate {
    func feedURLString(for updater: SPUUpdater) -> String? {
        Bundle.main.infoDictionary?["SUFeedURL"] as? String
    }

    func updaterShouldPromptForPermissionToCheck(forUpdates updater: SPUUpdater) -> Bool {
        return false
    }

    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        var channels: Set<String> = []
        if UserDefaults.standard.receiveBetaUpdates  { channels.insert("beta") }
        if UserDefaults.standard.receiveAlphaUpdates { channels.formUnion(["alpha", "beta"]) }
        return channels
    }

    // Forces a synchronous UserDefaults flush right before Sparkle quits this
    // process to install the update, in case a setting changed moments earlier
    // is still sitting in cfprefsd's write-behind cache.
    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        UserDefaults.standard.synchronize()
    }
}

// Sparkle shows versions as Apple does, "1.1 (640)", for the update and for the installed app alike,
// so an alpha or beta of the same X.Y is told apart by its build.
private final class VersionDisplay: NSObject, SUVersionDisplay {
    func formatUpdateVersion(
        fromUpdate update: SUAppcastItem,
        andBundleDisplayVersion inOutBundleDisplayVersion: AutoreleasingUnsafeMutablePointer<NSString>,
        withBundleVersion bundleVersion: String
    ) -> String {
        inOutBundleDisplayVersion.pointee = "\(inOutBundleDisplayVersion.pointee) (\(bundleVersion))" as NSString
        return "\(update.displayVersionString) (\(update.versionString))"
    }

    @objc(formatBundleDisplayVersion:withBundleVersion:matchingUpdate:)
    func formatBundleDisplayVersion(_ bundleDisplayVersion: String, withBundleVersion bundleVersion: String,
                                    matchingUpdate: SUAppcastItem?) -> String {
        "\(bundleDisplayVersion) (\(bundleVersion))"
    }
}

private final class UserDriverDelegate: NSObject, SPUStandardUserDriverDelegate {
    private let versionDisplay = VersionDisplay()

    func standardUserDriverRequestsVersionDisplayer() -> (any SUVersionDisplay)? {
        versionDisplay
    }
}

private struct PrecacheKey: Equatable {
    let pid: pid_t
    let includeAll: Bool
    let ignoredTitles: [String]
    let ignoredMenuTitles: [String]
    let maxSubmenuSize: Int?
}

/// One finished AX traversal. `startedAt` travels with it because a result can sit
/// unused for any length of time before someone picks it up.
private struct MenuScrape: Sendable {
    let startedAt: Date
    let sections: [MenuSection]
    let ignoredShortcuts: [Shortcut]

    static func run(for key: PrecacheKey) -> MenuScrape {
        let startedAt = Date()
        let sections = MenuScraper.scrape(pid: key.pid, includeItemsWithoutShortcuts: key.includeAll,
                                          ignoredTitles: key.ignoredTitles, ignoredMenuTitles: key.ignoredMenuTitles,
                                          maxShortcutFreeSubmenuSize: key.maxSubmenuSize)
        let ignored = MenuScraper.scrapeIgnoredMenus(pid: key.pid, ignoredMenuTitles: key.ignoredMenuTitles)
        return MenuScrape(startedAt: startedAt, sections: sections, ignoredShortcuts: ignored)
    }
}

private struct MenuCache {
    let key: PrecacheKey
    let scrape: MenuScrape
    static let ttl: TimeInterval = 20
    var isExpired: Bool { Date().timeIntervalSince(scrape.startedAt) > Self.ttl }
    func matches(_ k: PrecacheKey) -> Bool { !isExpired && key == k }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    let frontmostMonitor = FrontmostAppMonitor()
    private let popup = PopupController()
    private let updaterDelegate = UpdaterDelegate()
    private let userDriverDelegate = UserDriverDelegate()
    private lazy var updaterController: SPUStandardUpdaterController = {
        SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: updaterDelegate, userDriverDelegate: userDriverDelegate
        )
    }()
    private var statusItem: NSStatusItem?
    private var hintPopover: NSPopover?
    private var betaChannelObserver: NSObjectProtocol?
    private var alphaChannelObserver: NSObjectProtocol?
    private var iconStyleObserver: NSObjectProtocol?
    private var visibilityObserver: NSObjectProtocol?

    /// `xcodebuild test` hosts KeyMinderTests inside this app, with the user's real
    /// preferences domain and iCloud account. Every launch side effect is skipped then.
    private let isHostingTests =
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    func applicationDidFinishLaunching(_ notification: Notification) {
        if isHostingTests {
            NSApp.setActivationPolicy(.accessory)
            return
        }
        // Per AXUIElement.h, a timeout set on an app element applies to that element
        // only; the system-wide element sets it for every AX call this process makes.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1.0)
        NSApp.setActivationPolicy(.accessory)
        popup.onGrant = { [weak self] in
            self?.popup.hide()
            AccessibilityPermission.requestAccess()
        }
        popup.onOpenSettings = { [weak self] in
            self?.popup.hide()
            SettingsWindowController.show()
        }
        popup.onManageHidden = { [weak self] in
            self?.popup.hide()
            SettingsWindowController.show(tab: .ignored)
        }
        popup.onShowGuide = { [weak self] in
            self?.popup.hide()
            PermissionGuideWindowController.show()
        }
        popup.onMenuDataChanged = { [weak self] in
            self?.menuCache = nil
        }
        SettingsWindowController.onCheckForUpdates = { [weak self] in
            self?.updaterController.checkForUpdates(nil)
        }
        popup.onPermissionGranted = { [weak self] in
            self?.setupDoubleTap()
            self?.presentPopup()
        }
        popup.onLoadingDismissed = { [weak self] in self?.cancelPendingPopup() }
        popup.onHide = { [weak self] in self?.showWelcomeHintIfPending() }
        frontmostMonitor.onAppChanged = { [weak self] app in
            guard let self else { return }
            // Access given in System Settings while no KeyMinder window was waiting for it.
            if doubleTapAwaitsAccess, AccessibilityPermission.isTrusted { setupDoubleTap() }
            // System permission prompts can temporarily activate an accessory process.
            if app.activationPolicy == .regular,
               let pendingPID = pendingPopupPID, pendingPID != app.processIdentifier {
                cancelPendingPopup()
                if popup.isLoading { popup.hide() }
            }
            precacheMenus(for: app)
        }
        setupStatusItem()
        setupHotkey()
        setupDoubleTap()
        setupSleepWakeObserver()
        UserDefaults.standard.appIconVariant.apply()
        if UserDefaults.standard.iCloudSyncEnabled { SettingsSync.shared.start() }
        logSettingsSnapshot()
        // On first launch the wizard starts it, once the user has seen the update toggle.
        if UserDefaults.standard.didShowOnboardingWizard { startUpdater() }
        showWelcomeIfNeeded()
        betaChannelObserver = NotificationCenter.default.addObserver(
            forName: .receiveBetaUpdatesChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updaterController.updater.resetUpdateCycleAfterShortDelay()
            }
        }
        alphaChannelObserver = NotificationCenter.default.addObserver(
            forName: .receiveAlphaUpdatesChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updaterController.updater.resetUpdateCycleAfterShortDelay()
            }
        }
        iconStyleObserver = NotificationCenter.default.addObserver(
            forName: .menuBarIconStyleChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateMenuBarIcon()
            }
        }
        visibilityObserver = NotificationCenter.default.addObserver(
            forName: .appVisibilityChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateStatusItemVisibility()
                DockIconManager.shared.refresh()
            }
        }
    }

    /// Sparkle schedules its automatic checks only once the lazy controller exists.
    private func startUpdater() {
        _ = updaterController
    }

    /// With the menu-bar icon and Dock icon hidden, opening KeyMinder again
    /// (Finder, Spotlight, Launchpad) is the way back to Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !isHostingTests, UserDefaults.standard.isHiddenFromDockAndMenuBar else { return true }
        SettingsWindowController.show()
        return false
    }

    /// Forces a synchronous flush of `UserDefaults` to disk before quitting.
    /// `cfprefsd`'s write-behind cache normally flushes asynchronously; this
    /// guards against a setting changed just before quit (e.g. right as Sparkle
    /// relaunches the app) never making it to disk.
    func applicationWillTerminate(_ notification: Notification) {
        guard !isHostingTests else { return }
        SettingsSync.shared.flush()
        UserDefaults.standard.synchronize()
    }

    /// Logs the current value of every settings key we care about at `.notice`
    /// level (persisted in the log archive, unlike `.info`) so a settings reset
    /// can be diagnosed after the fact by diffing the last snapshot before an
    /// update against the first one after.
    private func logSettingsSnapshot() {
        let keys = SettingsSync.syncedKeys + [
            "popupDisplayMode", "menuBarIconStyle", "hideFromDockAndMenuBar",
            "receiveBetaUpdates", "receiveAlphaUpdates", "debugLoggingEnabled",
        ]
        var values = keys.map { key -> String in
            if key == "pinnedShortcuts" {
                let count = UserDefaults.standard.stringArray(forKey: key)?.count ?? 0
                return "\(key)=\(count) entries"
            }
            if key == "ignoreList" {
                let count = UserDefaults.standard.data(forKey: key)
                    .flatMap { try? JSONDecoder().decode(IgnoreData.self, from: $0) }
                    .map { $0.globalTitles.count + $0.perApp.values.reduce(0) { $0 + $1.count } }
                return "\(key)=\(count ?? 0) entries"
            }
            let value = UserDefaults.standard.object(forKey: key)
            return "\(key)=\(value.map { "\($0)" } ?? "<unset>")"
        }
        values.append("globalHotkey=\(UserDefaults.standard.globalHotkey?.displayString ?? "<unset>")")
        Logger.settings.log("Settings snapshot at launch: \(values.joined(separator: ", "), privacy: .public)")
    }

    // MARK: - Global hotkey

    private func setupHotkey() {
        HotkeyManager.shared.onActivate = { [weak self] in self?.popupTriggerDidFire() }

        // First-launch seeding: apply ⌥⌘K as the default hotkey the very first
        // time the app runs, but only when the user has not already configured
        // (or deliberately cleared) a hotkey.  The flag is set unconditionally so
        // we never re-seed after the user removes their hotkey.
        if !UserDefaults.standard.didSetDefaultHotkey {
            UserDefaults.standard.didSetDefaultHotkey = true
            if UserDefaults.standard.globalHotkey == nil {
                let def = GlobalHotkey.defaultHotkey
                UserDefaults.standard.globalHotkey = def
                HotkeyManager.shared.register(def)
                return
            }
        }

        if let saved = UserDefaults.standard.globalHotkey {
            HotkeyManager.shared.register(saved)
        }
    }

    // MARK: - Double-tap trigger

    /// Key monitors installed before Accessibility was granted never deliver keys.
    private var doubleTapAwaitsAccess = false

    private func setupDoubleTap() {
        doubleTapAwaitsAccess = !AccessibilityPermission.isTrusted
        DoubleTapTrigger.shared.onActivate = { [weak self] in
            // Modifiers pressed while recording belong to the new shortcut.
            guard let self, !(self.popup.isVisible && self.popup.isRecordingShortcut) else { return }
            self.popupTriggerDidFire()
        }
        if UserDefaults.standard.doubleTapEnabled {
            DoubleTapTrigger.shared.start(modifier: UserDefaults.standard.doubleTapModifier)
        }
        // Reconcile the stored icon style with the actual trigger config. The stored value
        // can lag if doubleTapEnabled/doubleTapModifier were written to UserDefaults outside
        // SettingsModel.syncIcons() (e.g. settings import, upgrade from an older build).
        let expected: MenuBarIconStyle = UserDefaults.standard.doubleTapEnabled
            ? UserDefaults.standard.doubleTapModifier.menuBarIconStyle
            : .keyboard
        if UserDefaults.standard.menuBarIconStyle != expected {
            UserDefaults.standard.menuBarIconStyle = expected
            updateMenuBarIcon()
        }
        // Same rationale for the app icon, which older versions also left behind when
        // matching was turned off.
        let expectedVariant = AppIconVariant.matching(
            trigger: UserDefaults.standard.doubleTapModifier,
            isEnabled: UserDefaults.standard.doubleTapEnabled,
            matchesTrigger: UserDefaults.standard.matchAppIconToTrigger
        )
        if UserDefaults.standard.appIconVariant != expectedVariant {
            UserDefaults.standard.appIconVariant = expectedVariant
            expectedVariant.apply()
        }
    }

    private func setupSleepWakeObserver() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // CGEventTaps can be silently invalidated on wake; re-arm the trigger.
            MainActor.assumeIsolated { self?.setupDoubleTap() }
        }
    }

    // MARK: - Status item

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = UserDefaults.standard.menuBarIconStyle.makeImage()
            button.setAccessibilityLabel("KeyMinder")
            button.toolTip = "KeyMinder"
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        statusItem = item
        updateStatusItemVisibility()
    }

    private func updateStatusItemVisibility() {
        let hidden = UserDefaults.standard.isHiddenFromDockAndMenuBar
        statusItem?.isVisible = !hidden
        if hidden { dismissHint() }
    }

    private func updateMenuBarIcon() {
        statusItem?.button?.image = UserDefaults.standard.menuBarIconStyle.makeImage()
    }

    @objc private func statusItemClicked() {
        let event = NSApp.currentEvent
        let isSecondary = event?.type == .rightMouseUp
            || event?.modifierFlags.contains(.control) == true
        if isSecondary {
            showContextMenu()
        } else {
            togglePopup(isClick: true)
        }
    }

    private func popupTriggerDidFire() {
        NotificationCenter.default.post(name: .popupTriggerDidFire, object: nil)
        togglePopup()
    }

    private func togglePopup(isClick: Bool = false) {
        if popup.isVisible {
            popup.hide()
        } else if scrapeTask != nil {
            cancelPendingPopup()
        } else {
            presentPopup(isClick: isClick)
        }
    }

    /// Outer coordinator task. Cancelled when a new presentPopup() fires while
    /// a scrape is already in flight.
    private var scrapeTask: Task<Void, Never>?
    private var pendingPopupPID: pid_t?
    private var loadingTask: Task<Void, Never>?
    private var welcomeHintPending = false

    private func cancelPendingPopup() {
        scrapeTask?.cancel()
        scrapeTask = nil
        pendingPopupPID = nil
        loadingTask?.cancel()
        loadingTask = nil
        if !popup.isVisible { showWelcomeHintIfPending() }
    }

    /// Like `cancelPendingPopup`, for a coordinator that has its result.
    private func finishPending() {
        pendingPopupPID = nil
        scrapeTask = nil
        loadingTask?.cancel()
        loadingTask = nil
    }

    private func scheduleLoading(appName: String) {
        loadingTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.popup.show(.loading(appName: appName))
        }
    }

    /// The background AX scrape itself. Stored so the next `presentPopup()` call
    /// can await it before starting a new traversal — `MenuScraper.scrape` is
    /// synchronous C AX IPC with no Swift cancellation checkpoints, so cancelling
    /// the outer task does not stop an in-flight scrape. Awaiting it first ensures
    /// at most one AX traversal runs at any time. Also used for pre-cache tasks
    /// started on app switch (at .utility priority).
    private var detachedScrapeTask: Task<MenuScrape, Never>?
    /// Params the current `detachedScrapeTask` was started with (nil for user-triggered scrapes).
    private var preCacheKey: PrecacheKey?
    /// Cache key of whatever traversal is in `detachedScrapeTask` — user-triggered or
    /// pre-cache — so a drained result can be cached whichever kind it was.
    private var inFlightKey: PrecacheKey?
    /// Most-recent completed scrape result; checked before starting a fresh scrape.
    private var menuCache: MenuCache?
    /// Apps this session has been allowed to read. On macOS 27.3+ pre-caching is limited
    /// to these: with per-app access, reading any other app on a mere app switch either
    /// fails or makes macOS ask "Allow KeyMinder to temporarily control …?".
    private var readablePIDs: Set<pid_t> = []

    /// Scrapes the frontmost app's menus off the main thread, then presents
    /// the popup with the result. Slow reads show a progress panel. In an ignored app
    /// only a click in the menu bar gets an answer; the hotkey and double-tap stay silent.
    private func presentPopup(showHintAfter: Bool = false, isClick: Bool = false) {
        dismissHint()
        // Cancel any outstanding scrape from a previous invocation before any early
        // return below, so a stale task can never call popup.show(...) after a newer
        // invocation has already decided to show something else (or nothing).
        cancelPendingPopup()
        if popup.isLoading { popup.hide(immediately: true) }
        if showHintAfter { welcomeHintPending = true }
        guard AccessibilityPermission.isTrusted else {
            popup.show(.needsPermission)
            return
        }
        guard let app = frontmostMonitor.frontmostApp else {
            if UserDefaults.standard.showSystemShortcuts,
               let sys = SystemShortcutsProvider.load() {
                let icon = NSImage(systemSymbolName: "apple.logo", accessibilityDescription: nil)
                let shortcuts = AppShortcuts(
                    appName: String(localized: "System"),
                    bundleIdentifier: "__system__",
                    icon: icon,
                    sections: [sys],
                    includesItemsWithoutShortcuts: false
                )
                popup.show(.shortcuts(shortcuts))
            } else {
                popup.show(.noApp)
            }
            return
        }

        // Capture everything the scrape needs from the main actor up front; only
        // value types cross to the background task.
        let pid = app.processIdentifier
        let appName = ScrapedStringPolicy.sanitize(app.localizedName ?? "App")
        let bundleID = app.bundleIdentifier
        let icon = app.icon
        let includeAll = UserDefaults.standard.showAllMenuItems
        let maxSubmenuSize: Int? = (includeAll && UserDefaults.standard.hideLargeSubmenus) ? 5 : nil
        let showSystem = UserDefaults.standard.showSystemShortcuts
        let showThirdParty = UserDefaults.standard.showThirdPartyShortcuts
        let ignoreStore = IgnoreListStore.shared
        guard !ignoreStore.isAppIgnored(bundleID) else {
            if isClick { popup.show(.ignoredApp(appName: appName)) } else { showWelcomeHintIfPending() }
            return
        }
        let ignoredTitles: [String] = (ignoreStore.isEnabled && !ignoreStore.showWhenFiltering)
            ? ignoreStore.ignoredTitles(for: bundleID)
            : []
        let ignoredMenuTitles = ignoreStore.ignoredMenuTitles

        let cacheKey = PrecacheKey(pid: pid, includeAll: includeAll,
                                   ignoredTitles: ignoredTitles, ignoredMenuTitles: ignoredMenuTitles,
                                   maxSubmenuSize: maxSubmenuSize)

        pendingPopupPID = pid
        scrapeTask = Task {
            defer { if !Task.isCancelled { self.finishPending() } }
            let needsAccessProbe = AccessibilityPermission.usesAppProtectionOverride
            if !needsAccessProbe { scheduleLoading(appName: appName) }
            // Drain any in-flight AX traversal before starting a new one.
            // If it was a pre-cache for exactly this invocation, keep the result.
            await self.drainTraversals()

            // If we were cancelled while draining (another presentPopup fired),
            // stop here — the newer task will handle the scrape. (Stays as a second
            // guard for the cache-hit path above, where no drain occurred.)
            guard !Task.isCancelled else { return }

            // Use the cache if it's fresh and matches this invocation's settings.
            let sections: [MenuSection]
            let ignoredShortcuts: [Shortcut]
            if let hit = self.menuCache, hit.matches(cacheKey) {
                if needsAccessProbe { scheduleLoading(appName: appName) }
                sections = hit.scrape.sections
                ignoredShortcuts = hit.scrape.ignoredShortcuts
            } else {
                // 27.3+ per-app access: KeyMinder can be trusted yet barred from this app.
                // The probe also lets macOS show its "Ask First" prompt for the app.
                if needsAccessProbe {
                    let access = await Task.detached(priority: .userInitiated) {
                        AccessibilityPermission.access(to: pid)
                    }.value
                    guard !Task.isCancelled else { return }
                    if access == .denied {
                        self.readablePIDs.remove(pid)
                        Logger.accessibility.notice("No access to pid \(pid, privacy: .public); showing the per-app access screen")
                        popup.show(.noAccess(appName: appName, pid: pid))
                        return
                    }
                    if access == .granted { self.readablePIDs.insert(pid) }
                    scheduleLoading(appName: appName)
                    // An app switch during the probe may have started a pre-cache.
                    await self.drainTraversals()
                    guard !Task.isCancelled else { return }
                }
                let work = Task.detached(priority: .userInitiated) { MenuScrape.run(for: cacheKey) }
                self.detachedScrapeTask = work
                self.inFlightKey = cacheKey
                let scrape = await work.value
                self.finishTraversal(work, scrape)
                sections = scrape.sections
                ignoredShortcuts = scrape.ignoredShortcuts
            }

            guard !Task.isCancelled else { return }

            if sections.isEmpty {
                let notResponding = await isNotResponding(pid)
                guard !Task.isCancelled else { return }
                if notResponding {
                    popup.show(.notResponding(appName: appName))
                    return
                }
            }

            // Loaded off the main actor unconditionally (cache hit or miss) — these read
            // and parse plists/JSON from disk, which is unnecessary main-thread I/O on
            // this hot path even though it's normally only a few ms. Both provider enums
            // are stateless/nonisolated and their UserDefaults reads are thread-safe.
            let extraSections = await Task.detached(priority: .userInitiated) {
                var extra: [MenuSection] = []
                if showSystem, let sys = SystemShortcutsProvider.load() {
                    extra.append(sys)
                }
                if showThirdParty {
                    extra.append(contentsOf: ThirdPartyShortcutRegistry.load())
                }
                return extra
            }.value

            guard !Task.isCancelled else { return }

            var allSections = sections
            allSections.append(contentsOf: extraSections)
            var shortcuts = AppShortcuts(
                appName: appName,
                bundleIdentifier: bundleID,
                icon: icon,
                sections: allSections,
                includesItemsWithoutShortcuts: includeAll,
                pid: pid
            )
            shortcuts.ignoredMenuShortcuts = ignoredShortcuts
            popup.show(.shortcuts(shortcuts))
        }
    }

    /// A hanging app reads like one without menus; asked only after an empty read.
    private func isNotResponding(_ pid: pid_t) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            AccessibilityPermission.access(to: pid) == .notResponding
        }.value
    }

    // MARK: - Pre-cache

    /// Starts a background AX scrape at .utility priority when an app becomes
    /// frontmost, so the result is ready (or nearly ready) when the user invokes
    /// the popup. Stores the result in `menuCache`; `presentPopup()` skips the
    /// scrape entirely on a cache hit.
    private func precacheMenus(for app: NSRunningApplication) {
        guard AccessibilityPermission.isTrusted else { return }
        guard !UserDefaults.standard.showAllMenuItems else { return }
        let ignoreStore = IgnoreListStore.shared
        guard !ignoreStore.isAppIgnored(app.bundleIdentifier) else { return }

        let pid = app.processIdentifier
        let ignoredTitles: [String] = ignoreStore.isEnabled && !ignoreStore.showWhenFiltering
            ? ignoreStore.ignoredTitles(for: app.bundleIdentifier) : []
        let ignoredMenuTitles = ignoreStore.ignoredMenuTitles
        let key = PrecacheKey(pid: pid, includeAll: false,
                              ignoredTitles: ignoredTitles, ignoredMenuTitles: ignoredMenuTitles,
                              maxSubmenuSize: nil)

        // Evict cache and abandon a stale *pre-cache* task from a different app. A
        // user-triggered scrape has preCacheKey == nil, so it must never be abandoned
        // here — `preCacheKey?.pid != pid` would otherwise evaluate `nil != pid` as
        // true and wipe the slot out from under a still-running user scrape, letting
        // this pre-cache start a second concurrent AX traversal.
        if menuCache?.key.pid != pid { menuCache = nil }
        if let pk = preCacheKey, pk.pid != pid {
            // The AX scrape is synchronous C code — it cannot be cancelled — but dropping
            // the reference frees the slot so the new app can start its own pre-cache.
            // presentPopup() drains any in-flight task before starting a new traversal.
            detachedScrapeTask = nil
            preCacheKey = nil
            inFlightKey = nil
        }

        if AccessibilityPermission.usesAppProtectionOverride, !readablePIDs.contains(pid) { return }

        // Nothing to do if a fresh cache already exists or a task is already running
        // for this exact app.
        if menuCache?.matches(key) == true || detachedScrapeTask != nil { return }

        preCacheKey = key
        inFlightKey = key
        let work = Task.detached(priority: .utility) { MenuScrape.run(for: key) }
        detachedScrapeTask = work
        Task { finishTraversal(work, await work.value) }
    }

    /// Waits until no traversal is in flight. Loops, because an app switch can put a new
    /// pre-cache into the slot while this waits for the old one.
    /// A cancelled coordinator leaves shared state alone: its successor, or the
    /// traversal's own starter, does the cleanup.
    private func drainTraversals() async {
        while !Task.isCancelled, let work = detachedScrapeTask {
            let scrape = await work.value
            guard !Task.isCancelled else { return }
            finishTraversal(work, scrape)
        }
    }

    /// Frees the slot and caches the result, but only while the slot still holds `work`.
    /// Several waiters can call this for the same traversal, in no guaranteed order; the
    /// first one wins, and an abandoned traversal's result is dropped.
    private func finishTraversal(_ work: Task<MenuScrape, Never>, _ scrape: MenuScrape) {
        guard detachedScrapeTask == work else { return }
        // Empty usually means the menu bar couldn't be read (timeout, app still
        // launching), so the next popup tries again instead of showing "no shortcuts".
        if let key = inFlightKey, !scrape.sections.isEmpty {
            menuCache = MenuCache(key: key, scrape: scrape)
        }
        detachedScrapeTask = nil
        preCacheKey = nil
        inFlightKey = nil
    }

    // MARK: - Context menu (right-click)

    private func showContextMenu() {
        dismissHint()
        cancelPendingPopup()
        popup.hide()
        let menu = NSMenu()
        if !AccessibilityPermission.isTrusted {
            let grantTitle = AccessibilityPermission.usesAppProtectionOverride
                ? String(localized: "Grant Access…")
                : String(localized: "Grant Accessibility Access…")
            let grant = menu.addItem(withTitle: grantTitle,
                                     action: #selector(grantAccess), keyEquivalent: "")
            grant.target = self
        }
        if AccessibilityPermission.usesAppProtectionOverride {
            let guide = menu.addItem(withTitle: String(localized: "Show Me How to Give Access…", table: "PermissionGuide"),
                                     action: #selector(showPermissionGuide), keyEquivalent: "")
            guide.target = self
        }
        if !AccessibilityPermission.isTrusted || AccessibilityPermission.usesAppProtectionOverride {
            menu.addItem(.separator())
        }
        // Names the trigger, so users learn it without having to open Settings.
        let hotkeyTitle: String
        if let hk = UserDefaults.standard.globalHotkey {
            hotkeyTitle = HotkeyManager.shared.registrationFailed
                ? String(localized: "Show Shortcuts  \(hk.displayString) (unavailable)")
                : String(localized: "Show Shortcuts  \(hk.displayString)")
        } else if UserDefaults.standard.doubleTapEnabled {
            let symbol = UserDefaults.standard.doubleTapModifier.symbol
            hotkeyTitle = String(localized: "Show Shortcuts  \(symbol + symbol)")
        } else {
            hotkeyTitle = String(localized: "Show Shortcuts  (unset)")
        }
        let showPopup = menu.addItem(withTitle: hotkeyTitle, action: #selector(showPopupFromMenu), keyEquivalent: "")
        showPopup.target = self

        let checkUpdates = NSMenuItem(
            title: String(localized: "Check for Updates…"),
            action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)),
            keyEquivalent: ""
        )
        checkUpdates.target = updaterController
        menu.addItem(checkUpdates)

        if AccessibilityPermission.isTrusted, frontmostMonitor.frontmostApp != nil {
            let quiz = menu.addItem(withTitle: String(localized: "Quiz Mode…"),
                                    action: #selector(startQuiz), keyEquivalent: "")
            quiz.target = self
        }

        let settings = menu.addItem(withTitle: String(localized: "Settings…"),
                                    action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        settings.keyEquivalentModifierMask = .command

        let about = menu.addItem(withTitle: String(localized: "About KeyMinder"),
                                 action: #selector(showAbout), keyEquivalent: "")
        about.target = self

        menu.addItem(.separator())

        let quit = menu.addItem(withTitle: String(localized: "Quit KeyMinder"),
                                action: #selector(quit), keyEquivalent: "q")
        quit.target = self

        // Show the menu on demand, then detach it so left-clicks still toggle.
        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil
    }

    /// Reads the menus like `presentPopup`, as its pending task: slow reads show the progress
    /// panel, and Esc, the popup trigger or an app switch cancel.
    @objc private func startQuiz() {
        guard let app = frontmostMonitor.frontmostApp else { return }
        let pid = app.processIdentifier
        let appName = ScrapedStringPolicy.sanitize(app.localizedName ?? "App")
        let appIcon = app.icon
        let bundleID = app.bundleIdentifier
        let key = PrecacheKey(pid: pid, includeAll: false, ignoredTitles: [],
                              ignoredMenuTitles: IgnoreListStore.shared.ignoredMenuTitles, maxSubmenuSize: nil)
        cancelPendingPopup()
        pendingPopupPID = pid
        scrapeTask = Task {
            // The probe can make macOS ask for access; the progress panel would be in the way.
            if AccessibilityPermission.usesAppProtectionOverride {
                let access = await Task.detached(priority: .userInitiated) {
                    AccessibilityPermission.access(to: pid)
                }.value
                guard !Task.isCancelled else { return }
                if access == .denied {
                    finishPending()
                    popup.show(.noAccess(appName: appName, pid: pid))
                    return
                }
                if access == .granted { readablePIDs.insert(pid) }
            }
            scheduleLoading(appName: appName)
            await drainTraversals()
            guard !Task.isCancelled else { return }

            let sections: [MenuSection]
            if let hit = menuCache, hit.matches(key) {
                sections = hit.scrape.sections
            } else {
                let work = Task.detached(priority: .userInitiated) { MenuScrape.run(for: key) }
                detachedScrapeTask = work
                inFlightKey = key
                let scrape = await work.value
                finishTraversal(work, scrape)
                sections = scrape.sections
            }
            guard !Task.isCancelled else { return }

            let notResponding = sections.isEmpty ? await isNotResponding(pid) : false
            guard !Task.isCancelled else { return }

            // Before hiding the panel, which cancels whatever is still pending.
            finishPending()
            if popup.isLoading { popup.hide(immediately: true) }
            if notResponding {
                popup.show(.notResponding(appName: appName))
            } else if !QuizWindowController.show(appName: appName, appIcon: appIcon,
                                                 bundleID: bundleID, sections: sections) {
                popup.show(.noQuiz(appName: appName))
            }
        }
    }

    @objc private func showAbout() {
        let homepageURL = URL(string: "https://keyminder.app/")!

        let credits = NSMutableAttributedString(
            string: "Donald van de Weyer\n",
            attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)]
        )
        let linkText = NSAttributedString(
            string: homepageURL.absoluteString,
            attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .link: homepageURL,
                .foregroundColor: NSColor.linkColor,
            ]
        )
        credits.append(linkText)
        credits.append(NSAttributedString(
            string: "\n" + String(localized: "Feedback:") + " ",
            attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)]
        ))
        let feedbackURL = URL(string: "mailto:info@keyminder.app")!
        credits.append(NSAttributedString(
            string: "info@keyminder.app",
            attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .link: feedbackURL,
                .foregroundColor: NSColor.linkColor,
            ]
        ))

        let windowsBefore = Set(NSApp.windows)
        // The standard version line, "Version 1.1 (640)"; an alpha or beta names its channel after the
        // build, "Version 1.1 (640, alpha)" (KMReleaseChannel, set by dev through KM_RELEASE_CHANNEL).
        var options: [NSApplication.AboutPanelOptionKey: Any] = [.credits: credits]
        let channel = Bundle.main.object(forInfoDictionaryKey: "KMReleaseChannel") as? String ?? ""
        if !channel.isEmpty, let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
            options[.version] = "\(build), \(channel)"
        }
        NSApp.orderFrontStandardAboutPanel(options: options)
        NSApp.activate()

        if let aboutWindow = NSApp.windows.first(where: { !windowsBefore.contains($0) }) {
            DockIconManager.shared.windowOpened()
            final class Holder: @unchecked Sendable { var token: NSObjectProtocol? }
            let holder = Holder()
            holder.token = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: aboutWindow,
                queue: .main
            ) { _ in
                MainActor.assumeIsolated { DockIconManager.shared.windowClosed() }
                if let t = holder.token { NotificationCenter.default.removeObserver(t) }
            }
        }
    }

    @objc private func showPopupFromMenu() { presentPopup(isClick: true) }
    @objc private func grantAccess() { AccessibilityPermission.requestAccess() }
    @objc private func showPermissionGuide() { PermissionGuideWindowController.show() }
    @objc private func openSettings() { SettingsWindowController.show() }
    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: - First-launch setup

    /// On the very first launch, shows the welcome wizard so the user can grant
    /// Accessibility access and configure a trigger before seeing the popup.
    /// Subsequent launches are unaffected.
    private func showWelcomeIfNeeded() {
        guard !UserDefaults.standard.didShowOnboardingWizard else { return }
        WelcomeWindowController.shared.onTryItNow = { [weak self] in
            self?.presentPopup()
        }
        WelcomeWindowController.shared.onComplete = { [weak self] in
            UserDefaults.standard.didShowOnboardingWizard = true
            UserDefaults.standard.onboardingResumeStep = nil
            self?.startUpdater()
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                // Reinstall event monitors now that Accessibility is granted.
                // setupDoubleTap() at launch ran before the grant and got nil
                // monitors; this is the first opportunity to install them properly.
                self?.setupDoubleTap()
                if AccessibilityPermission.isTrusted {
                    self?.presentPopup(showHintAfter: true)
                } else {
                    self?.showMenuBarHint()
                }
            }
        }
        // Defer one run-loop pass so the status-bar item is rendered before
        // the window appears.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            WelcomeWindowController.shared.show()
        }
    }

    private func showWelcomeHintIfPending() {
        guard welcomeHintPending else { return }
        welcomeHintPending = false
        showMenuBarHint()
    }

    private func showMenuBarHint() {
        guard statusItem?.isVisible == true, let button = statusItem?.button else { return }
        let hotkey = UserDefaults.standard.globalHotkey?.displayString
        let popover = NSPopover()
        popover.contentViewController = NSHostingController(
            rootView: MenuBarHintView(hotkey: hotkey)
        )
        popover.behavior = .applicationDefined
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        hintPopover = popover
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            self?.dismissHint()
        }
    }

    private func dismissHint() {
        hintPopover?.close()
        hintPopover = nil
    }
}

// MARK: - UserDefaults: onboarding flag

private extension UserDefaults {
    private static let didShowOnboardingWizardKey = "didShowOnboardingWizard"

    /// `true` once the welcome wizard has been shown. Uses a distinct key from
    /// the legacy `didShowWelcome` (which was set by the old Settings-on-launch
    /// flow) so that all existing users see the new wizard on first upgrade.
    var didShowOnboardingWizard: Bool {
        get { bool(forKey: Self.didShowOnboardingWizardKey) }
        set { set(newValue, forKey: Self.didShowOnboardingWizardKey) }
    }
}

// MARK: - First-launch hint view

private struct MenuBarHintView: View {
    let hotkey: String?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "keyboard")
                .font(.system(size: 22))
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                Text("KeyMinder is ready")
                    .font(.headline)
                if let hk = hotkey {
                    Text("Press \(hk) to show shortcuts for the active app.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Click this icon to show shortcuts for the active app.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .frame(width: 280)
    }
}
