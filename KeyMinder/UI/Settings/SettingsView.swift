// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import os

private let settingsWidth: CGFloat = 490

enum SettingsTab: String, CaseIterable {
    case general, popup, shortcuts, ignored, advanced

    var identifier: NSToolbarItem.Identifier { .init(rawValue) }

    var label: String {
        switch self {
        case .general: String(localized: "General")
        case .popup: String(localized: "Popup")
        case .shortcuts: String(localized: "Shortcuts")
        case .ignored: String(localized: "Ignored")
        case .advanced: String(localized: "Advanced")
        }
    }

    var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .popup: "list.bullet.rectangle.portrait"
        case .shortcuts: "keyboard"
        case .ignored: "eye.slash"
        case .advanced: "slider.horizontal.3"
        }
    }

    @MainActor @ViewBuilder
    fileprivate func body(model: SettingsModel) -> some View {
        switch self {
        case .general: GeneralSettingsBody(model: model)
        case .popup: PopupSettingsBody(model: model)
        case .shortcuts: ShortcutsSettingsBody(model: model)
        case .ignored:
            IgnoredSettingsBody(
                showAddIgnoredAppSheet: .constant(false),
                showAddMenuSheet: .constant(false),
                showAddGlobalSheet: .constant(false),
                showAddAppSheet: .constant(false)
            )
        case .advanced: AdvancedSettingsBody(model: model)
        }
    }
}

/// Opens or focuses a single settings window. The window is released on close.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    private static var instance: SettingsWindowController?
    private let model = SettingsModel()
    private var selectedTab: SettingsTab = .general

    /// Set by AppDelegate, which owns the Sparkle updater.
    static var onCheckForUpdates: () -> Void = {}

    /// With `tab`, switches to it; otherwise an open window stays on its tab.
    static func show(tab: SettingsTab? = nil) {
        let isNew = instance == nil
        if isNew { instance = SettingsWindowController() }
        if let tab, let instance, instance.selectedTab != tab {
            instance.showTab(tab, animated: !isNew)
        }
        NSApp.activate()
        instance?.window?.makeKeyAndOrderFront(nil)
        instance?.window?.orderFrontRegardless()
        if isNew { DockIconManager.shared.windowOpened() }
    }

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: settingsWidth, height: 480),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.title = String(localized: "KeyMinder Settings")
        super.init(window: window)
        window.delegate = self
        window.toolbarStyle = .preference
        let toolbar = NSToolbar(identifier: "KeyMinderSettings")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        window.toolbar = toolbar
        showTab(.general, animated: false)
        window.center()
    }

    required init?(coder: NSCoder) { nil }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsTab.allCases.map(\.identifier)
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let tab = SettingsTab(rawValue: identifier.rawValue) else { return nil }
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = tab.label
        item.image = NSImage(systemSymbolName: tab.systemImage, accessibilityDescription: tab.label)
        item.target = self
        item.action = #selector(selectTab(_:))
        return item
    }

    @objc private func selectTab(_ sender: NSToolbarItem) {
        guard let tab = SettingsTab(rawValue: sender.itemIdentifier.rawValue), tab != selectedTab else { return }
        showTab(tab, animated: true)
    }

    private func showTab(_ tab: SettingsTab, animated: Bool) {
        guard let window else { return }
        if model.isRecording { model.stopRecording() }
        selectedTab = tab
        window.toolbar?.selectedItemIdentifier = tab.identifier

        let content = tab.body(model: model)
        let measure = NSHostingController(rootView: content)
        let naturalHeight = measure.sizeThatFits(in: CGSize(width: settingsWidth, height: .greatestFiniteMagnitude)).height
        let maxHeight = (window.screen?.visibleFrame.height ?? NSScreen.main?.visibleFrame.height ?? 900) * 0.85
        let contentRect = NSRect(x: 0, y: 0, width: settingsWidth, height: naturalHeight.rounded() + 24)
        let height = min(window.frameRect(forContentRect: contentRect).height, maxHeight)
        var frame = window.frame
        frame.origin.y += frame.height - height
        frame.size.height = height

        if tab == .ignored {
            window.contentView = NSHostingView(rootView: IgnoredSettingsView())
        } else {
            window.contentView = NSHostingView(rootView: ScrollView { content })
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated ? 0.18 : 0
            window.animator().setFrame(frame, display: true)
        }
    }

    func windowWillClose(_ notification: Notification) {
        if model.isRecording { model.stopRecording() }
        Self.instance = nil
        DockIconManager.shared.windowClosed()
    }
}

// MARK: - SettingsModel

/// Observable model backing the settings UI. Manages hotkey recording state,
/// UserDefaults persistence, HotkeyManager registration, and the login-item toggle.
@MainActor
@Observable
final class SettingsModel {

    private(set) var hotkey:             GlobalHotkey? = UserDefaults.standard.globalHotkey
    private(set) var isRecording:        Bool = false
    private(set) var registrationFailed = HotkeyManager.shared.registrationFailed
    private(set) var recordingNeedsModifier = false

    var launchAtLogin: Bool = LoginItemManager.shared.isEnabled {
        didSet {
            guard !isRefreshing, launchAtLogin != LoginItemManager.shared.isEnabled else { return }
            do {
                try LoginItemManager.shared.setEnabled(launchAtLogin)
            } catch {
                Logger.settings.error("Login item toggle failed: \(error.localizedDescription, privacy: .private)")
            }
            refreshLoginItem()
        }
    }

    private(set) var loginItemNeedsApproval = LoginItemManager.shared.requiresApproval

    func refreshLoginItem() {
        launchAtLogin = LoginItemManager.shared.isEnabled
        loginItemNeedsApproval = LoginItemManager.shared.requiresApproval
    }

    // MARK: Double-tap trigger

    var showAllMenuItems: Bool = UserDefaults.standard.showAllMenuItems {
        didSet {
            guard !isRefreshing else { return }
            UserDefaults.standard.showAllMenuItems = showAllMenuItems
        }
    }

    var requireFilterForAllMenuItems: Bool = UserDefaults.standard.requireFilterForAllMenuItems {
        didSet {
            guard !isRefreshing else { return }
            UserDefaults.standard.requireFilterForAllMenuItems = requireFilterForAllMenuItems
        }
    }

    var hideLargeSubmenus: Bool = UserDefaults.standard.hideLargeSubmenus {
        didSet {
            guard !isRefreshing else { return }
            UserDefaults.standard.hideLargeSubmenus = hideLargeSubmenus
        }
    }

    var showSystemShortcuts: Bool = UserDefaults.standard.showSystemShortcuts {
        didSet {
            guard !isRefreshing else { return }
            UserDefaults.standard.showSystemShortcuts = showSystemShortcuts
        }
    }

    var showDeactivatedSystemShortcuts: Bool = UserDefaults.standard.showDeactivatedSystemShortcuts {
        didSet {
            guard !isRefreshing else { return }
            UserDefaults.standard.showDeactivatedSystemShortcuts = showDeactivatedSystemShortcuts
        }
    }

    var showThirdPartyShortcuts: Bool = UserDefaults.standard.showThirdPartyShortcuts {
        didSet {
            guard !isRefreshing else { return }
            UserDefaults.standard.showThirdPartyShortcuts = showThirdPartyShortcuts
        }
    }

    var automaticUpdatesEnabled: Bool = UserDefaults.standard.automaticUpdatesEnabled {
        didSet {
            guard !isRefreshing else { return }
            UserDefaults.standard.automaticUpdatesEnabled = automaticUpdatesEnabled
        }
    }

    var debugLoggingEnabled: Bool = UserDefaults.standard.debugLoggingEnabled {
        didSet {
            guard !isRefreshing else { return }
            UserDefaults.standard.debugLoggingEnabled = debugLoggingEnabled
        }
    }

    var receiveBetaUpdates: Bool = UserDefaults.standard.receiveBetaUpdates {
        didSet {
            guard !isRefreshing else { return }
            UserDefaults.standard.receiveBetaUpdates = receiveBetaUpdates
            NotificationCenter.default.post(name: .receiveBetaUpdatesChanged, object: nil)
        }
    }

    var receiveAlphaUpdates: Bool = UserDefaults.standard.receiveAlphaUpdates {
        didSet {
            guard !isRefreshing else { return }
            UserDefaults.standard.receiveAlphaUpdates = receiveAlphaUpdates
            NotificationCenter.default.post(name: .receiveAlphaUpdatesChanged, object: nil)
        }
    }

    var popupDisplayMode: PopupDisplayMode = UserDefaults.standard.popupDisplayMode {
        didSet {
            guard !isRefreshing else { return }
            UserDefaults.standard.popupDisplayMode = popupDisplayMode
        }
    }

    var popupTextSize = UserDefaults.standard.popupTextSize {
        didSet {
            guard !isRefreshing else { return }
            UserDefaults.standard.popupTextSize = popupTextSize
        }
    }

    private(set) var menuBarIconStyle: MenuBarIconStyle = UserDefaults.standard.menuBarIconStyle {
        didSet {
            guard !isRefreshing else { return }
            UserDefaults.standard.menuBarIconStyle = menuBarIconStyle
            NotificationCenter.default.post(name: .menuBarIconStyleChanged, object: nil)
        }
    }

    private(set) var appIconVariant: AppIconVariant = UserDefaults.standard.appIconVariant {
        didSet {
            guard !isRefreshing else { return }
            UserDefaults.standard.appIconVariant = appIconVariant
            appIconVariant.apply()
        }
    }

    var matchAppIconToTrigger: Bool = UserDefaults.standard.matchAppIconToTrigger {
        didSet {
            guard !isRefreshing else { return }
            UserDefaults.standard.matchAppIconToTrigger = matchAppIconToTrigger
            syncAppIcon()
        }
    }

    var hideFromDockAndMenuBar: Bool = UserDefaults.standard.hideFromDockAndMenuBar {
        didSet {
            guard !isRefreshing else { return }
            UserDefaults.standard.hideFromDockAndMenuBar = hideFromDockAndMenuBar
            NotificationCenter.default.post(name: .appVisibilityChanged, object: nil)
        }
    }

    var hasPopupTrigger: Bool {
        doubleTapEnabled || (hotkey != nil && !HotkeyManager.shared.registrationFailed)
    }

    var showConflictIndicator: Bool = UserDefaults.standard.showConflictIndicator {
        didSet {
            guard !isRefreshing else { return }
            UserDefaults.standard.showConflictIndicator = showConflictIndicator
        }
    }

    var editShortcutsNatively: Bool = UserDefaults.standard.editShortcutsNatively {
        didSet {
            guard !isRefreshing else { return }
            UserDefaults.standard.editShortcutsNatively = editShortcutsNatively
        }
    }

    var wrapLongSections: Bool = UserDefaults.standard.wrapLongSections {
        didSet {
            guard !isRefreshing else { return }
            UserDefaults.standard.wrapLongSections = wrapLongSections
        }
    }

    var alwaysShowFavourites: Bool = UserDefaults.standard.alwaysShowFavourites {
        didSet {
            guard !isRefreshing else { return }
            UserDefaults.standard.alwaysShowFavourites = alwaysShowFavourites
        }
    }

    var iCloudSyncEnabled: Bool = UserDefaults.standard.iCloudSyncEnabled {
        didSet {
            guard !isRefreshing else { return }
            guard oldValue != iCloudSyncEnabled else { return }
            if iCloudSyncEnabled {
                if SettingsSync.shared.wouldApplyRemote() {
                    showingICloudConflictAlert = true
                } else {
                    confirmICloudWithRemote()
                }
            } else {
                UserDefaults.standard.iCloudSyncEnabled = false
                SettingsSync.shared.stop()
            }
        }
    }

    var showingICloudConflictAlert = false

    func confirmICloudWithRemote() {
        UserDefaults.standard.iCloudSyncEnabled = true
        SettingsSync.shared.start()
    }

    func confirmICloudWithLocal() {
        UserDefaults.standard.iCloudSyncEnabled = true
        SettingsSync.shared.startWithLocalPriority()
    }

    func cancelICloudEnable() {
        iCloudSyncEnabled = false
    }

    func cancelUnconfirmedICloudEnable() {
        guard iCloudSyncEnabled, !UserDefaults.standard.iCloudSyncEnabled else { return }
        showingICloudConflictAlert = false
        cancelICloudEnable()
    }

    var showingClearICloudAlert = false

    func clearICloudData() {
        SettingsSync.shared.clearICloudData()
        iCloudSyncEnabled = false
    }

    var doubleTapEnabled: Bool = UserDefaults.standard.doubleTapEnabled {
        didSet {
            guard !isRefreshing else { return }
            UserDefaults.standard.doubleTapEnabled = doubleTapEnabled
            applyDoubleTap()
            syncIcons()
            NotificationCenter.default.post(name: .appVisibilityChanged, object: nil)
        }
    }

    var doubleTapModifier: DoubleTapModifier = UserDefaults.standard.doubleTapModifier {
        didSet {
            guard !isRefreshing else { return }
            UserDefaults.standard.doubleTapModifier = doubleTapModifier
            applyDoubleTap()
            syncIcons()
        }
    }

    private func applyDoubleTap() {
        if doubleTapEnabled {
            DoubleTapTrigger.shared.start(modifier: doubleTapModifier)
        } else {
            DoubleTapTrigger.shared.stop()
        }
    }

    private func syncIcons() {
        menuBarIconStyle = doubleTapEnabled ? doubleTapModifier.menuBarIconStyle : .keyboard
        syncAppIcon()
    }

    private func syncAppIcon() {
        appIconVariant = .matching(trigger: doubleTapModifier, isEnabled: doubleTapEnabled,
                                   matchesTrigger: matchAppIconToTrigger)
    }

    private var eventMonitor: Any?
    @ObservationIgnored nonisolated(unsafe) private var syncedValuesObserver: NSObjectProtocol?

    init() {
        syncedValuesObserver = NotificationCenter.default.addObserver(
            forName: .settingsSyncedValuesChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshSyncedValues()
            }
        }
    }

    deinit {
        if let syncedValuesObserver {
            NotificationCenter.default.removeObserver(syncedValuesObserver)
        }
    }

    @ObservationIgnored private var isRefreshing = false

    func refreshAfterImport() {
        let defaults = UserDefaults.standard
        isRecording = false
        recordingNeedsModifier = false
        removeMonitor()
        isRefreshing = true
        loadSyncedValues()
        automaticUpdatesEnabled = defaults.automaticUpdatesEnabled
        hotkey = defaults.globalHotkey
        refreshLoginItem()
        debugLoggingEnabled = defaults.debugLoggingEnabled
        receiveBetaUpdates = defaults.receiveBetaUpdates
        receiveAlphaUpdates = defaults.receiveAlphaUpdates
        popupDisplayMode = defaults.popupDisplayMode
        popupTextSize = defaults.popupTextSize
        menuBarIconStyle = defaults.menuBarIconStyle
        appIconVariant = defaults.appIconVariant
        matchAppIconToTrigger = defaults.matchAppIconToTrigger
        hideFromDockAndMenuBar = defaults.hideFromDockAndMenuBar
        editShortcutsNatively = defaults.editShortcutsNatively
        iCloudSyncEnabled = defaults.iCloudSyncEnabled
        doubleTapEnabled = defaults.doubleTapEnabled
        doubleTapModifier = defaults.doubleTapModifier
        isRefreshing = false

        if let hotkey {
            registrationFailed = !HotkeyManager.shared.register(hotkey)
        } else {
            HotkeyManager.shared.unregister()
            registrationFailed = false
        }
        applyDoubleTap()
    }

    /// Refreshes the open window without persisting values just received from iCloud.
    func refreshSyncedValues() {
        isRefreshing = true
        loadSyncedValues()
        isRefreshing = false
    }

    private func loadSyncedValues() {
        showAllMenuItems = UserDefaults.standard.showAllMenuItems
        requireFilterForAllMenuItems = UserDefaults.standard.requireFilterForAllMenuItems
        hideLargeSubmenus = UserDefaults.standard.hideLargeSubmenus
        showSystemShortcuts = UserDefaults.standard.showSystemShortcuts
        showDeactivatedSystemShortcuts = UserDefaults.standard.showDeactivatedSystemShortcuts
        showThirdPartyShortcuts = UserDefaults.standard.showThirdPartyShortcuts
        wrapLongSections = UserDefaults.standard.wrapLongSections
        alwaysShowFavourites = UserDefaults.standard.alwaysShowFavourites
        showConflictIndicator = UserDefaults.standard.showConflictIndicator
    }

    // MARK: Actions

    func startRecording() {
        guard !isRecording else { return }
        isRecording = true
        registrationFailed = false
        recordingNeedsModifier = false
        HotkeyManager.shared.unregister()
        DoubleTapTrigger.shared.stop()
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            MainActor.assumeIsolated { self.handleKey(event) }
            return nil
        }
    }

    func stopRecording() {
        isRecording = false
        recordingNeedsModifier = false
        removeMonitor()
        if let hk = hotkey, !HotkeyManager.shared.register(hk) { registrationFailed = true }
        applyDoubleTap()
    }

    func clear() {
        HotkeyManager.shared.unregister()
        UserDefaults.standard.globalHotkey = nil
        hotkey = nil
        registrationFailed = false
        NotificationCenter.default.post(name: .appVisibilityChanged, object: nil)
    }

    // MARK: Private

    private func handleKey(_ event: NSEvent) {
        if event.keyCode == 53 {
            stopRecording()
            return
        }
        if let newHotkey = GlobalHotkey.from(event: event) {
            if HotkeyManager.shared.register(newHotkey) {
                hotkey = newHotkey
                UserDefaults.standard.globalHotkey = newHotkey
                NotificationCenter.default.post(name: .appVisibilityChanged, object: nil)
            } else {
                registrationFailed = true
            }
            stopRecording()
        } else {
            recordingNeedsModifier = event.modifierFlags.intersection([.command, .option, .control]).isEmpty
        }
    }

    private func removeMonitor() {
        if let m = eventMonitor {
            NSEvent.removeMonitor(m)
            eventMonitor = nil
        }
    }
}

// MARK: - General settings

private struct GeneralSettingsBody: View {
    @Bindable var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {

            Text("Global Shortcut")
                .font(.headline)

            Text("Open KeyMinder from any app to see the active keyboard shortcuts.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                HotkeyBadge(model: model)
                recordingButtons
            }

            if model.registrationFailed {
                Text("Shortcut already in use")
                    .font(.caption)
                    .foregroundStyle(.red)
            } else if model.recordingNeedsModifier {
                Text("Use ⌘, ⌃ or ⌥ with the key")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            Text("Double-tap Trigger")
                .font(.headline)

            Text("Show KeyMinder by quickly pressing and releasing one modifier key twice.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Toggle("Enable", isOn: $model.doubleTapEnabled)
                    .toggleStyle(.switch)
                if model.doubleTapEnabled {
                    Picker("Modifier", selection: $model.doubleTapModifier) {
                        ForEach(DoubleTapModifier.allCases, id: \.self) { mod in
                            (Text(mod.symbol + " ") + Text(mod.label)).tag(mod)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(maxWidth: 130)
                }
            }

            if model.doubleTapEnabled {
                Toggle("Match app icon to trigger key", isOn: $model.matchAppIconToTrigger)
            }

            Divider()

            Toggle("Launch at Login", isOn: $model.launchAtLogin)
            if model.loginItemNeedsApproval { LoginItemApprovalNote() }

            Divider()

            Text("Updates")
                .font(.headline)

            HStack {
                Toggle("Check for updates automatically", isOn: $model.automaticUpdatesEnabled)
                Spacer()
                Button("Check for Updates…") { SettingsWindowController.onCheckForUpdates() }
            }

            // Alpha implies beta (see UpdaterDelegate.allowedChannels), so show beta as on
            // without overwriting the stored beta choice.
            Toggle("Receive beta releases", isOn: Binding(
                get: { model.receiveBetaUpdates || model.receiveAlphaUpdates },
                set: { model.receiveBetaUpdates = $0 }
            ))
            .disabled(model.receiveAlphaUpdates)

            Text("Get early access to new features before the public release. Beta builds may be less stable.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Toggle("Receive alpha releases", isOn: $model.receiveAlphaUpdates)
                ExperimentalBadge()
            }

            Text("Experimental builds for active testers. Includes beta releases. Expect rough edges and occasional instability.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            Toggle("Hide from Dock and menu bar", isOn: Binding(
                get: { model.hideFromDockAndMenuBar && model.hasPopupTrigger },
                set: { model.hideFromDockAndMenuBar = $0 }
            ))
            .disabled(!model.hasPopupTrigger)

            Group {
                if model.hasPopupTrigger {
                    Text("To open Settings, show the popup with your global shortcut or double-tap trigger, then click the gear button. You can also open KeyMinder again from the Applications folder or Spotlight.")
                } else {
                    Text("Needs a global shortcut or the double-tap trigger, so KeyMinder can still be opened.")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            Divider()

            Text("Backup & Restore")
                .font(.headline)

            Text("Save your settings to a file, or restore them from a previous export.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                Button("Export Settings…") { exportSettings() }
                Button("Import Settings…") { importSettings() }
            }
        }
        .padding(20)
        .frame(width: settingsWidth, alignment: .topLeading)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshLoginItem()
        }
    }

    private func exportSettings() {
        guard let data = try? SettingsPorter.export() else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = String(localized: "KeyMinder Settings") + ".keymindersettings"
        panel.allowedContentTypes = [UTType(filenameExtension: "keymindersettings") ?? .data]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url)
        } catch {
            let errAlert = NSAlert()
            errAlert.messageText = String(localized: "Export Failed")
            errAlert.informativeText = error.localizedDescription
            errAlert.alertStyle = .warning
            errAlert.runModal()
        }
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "keymindersettings") ?? .data]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let priorChannels = (model.receiveBetaUpdates, model.receiveAlphaUpdates)
        do {
            try SettingsPorter.apply(Data(contentsOf: url))
        } catch {
            let errAlert = NSAlert()
            errAlert.messageText = String(localized: "Import Failed")
            errAlert.informativeText = error.localizedDescription
            errAlert.alertStyle = .warning
            errAlert.runModal()
            return
        }
        model.refreshAfterImport()
        FavouritesStore.shared.reload()
        IgnoreListStore.shared.reload()
        ThemeSettings.shared.reload()
        UserDefaults.standard.appIconVariant.apply()
        NotificationCenter.default.post(name: .menuBarIconStyleChanged, object: nil)
        NotificationCenter.default.post(name: .appVisibilityChanged, object: nil)
        NotificationCenter.default.post(name: .receiveBetaUpdatesChanged, object: nil)
        NotificationCenter.default.post(name: .receiveAlphaUpdatesChanged, object: nil)
        let alert = NSAlert()
        alert.messageText = String(localized: "Settings Imported")
        let relaunch = String(localized: "Relaunch KeyMinder to apply all changes.")
        if priorChannels != (model.receiveBetaUpdates, model.receiveAlphaUpdates) {
            alert.informativeText = String(localized: "Your beta or alpha update preferences changed.") + "\n\n" + relaunch
        } else {
            alert.informativeText = relaunch
        }
        alert.addButton(withTitle: String(localized: "Relaunch Now"))
        alert.addButton(withTitle: String(localized: "Later"))
        if alert.runModal() == .alertFirstButtonReturn {
            do {
                try AppRelauncher.relaunchKeyMinder()
            } catch {
                let errorAlert = NSAlert(error: error)
                errorAlert.messageText = String(localized: "Couldn’t relaunch KeyMinder")
                errorAlert.runModal()
            }
        }
    }

    @ViewBuilder
    private var recordingButtons: some View {
        if model.isRecording {
            Button("Cancel") { model.stopRecording() }
        } else {
            Button(model.hotkey == nil ? "Record Shortcut…" : "Change…") {
                model.startRecording()
            }
            .keyboardShortcut("r", modifiers: .command)

            if model.hotkey != nil {
                Button("Clear") { model.clear() }
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct LoginItemApprovalNote: View {
    var body: some View {
        Text("Allow KeyMinder in System Settings → General → Login Items to launch it at login.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Popup settings

private struct PopupSettingsBody: View {
    @Bindable var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {

            Text("Popup Content")
                .font(.headline)

            Toggle("Show all menu entries", isOn: $model.showAllMenuItems)

            if model.showAllMenuItems {
                Toggle("Only show when searching", isOn: $model.requireFilterForAllMenuItems)
                    .padding(.leading, 20)
                    .foregroundStyle(.secondary)

                Toggle("Hide large submenus without shortcuts", isOn: $model.hideLargeSubmenus)
                    .padding(.leading, 20)
                    .foregroundStyle(.secondary)

                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.caption)
                        .accessibilityHidden(true)
                    Text("In apps with many menu entries, such as browser history, the popup may take **several seconds** to appear.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.orange.opacity(0.25), lineWidth: 1))
                .padding(.leading, 20)
            }

            Toggle("Show system shortcuts", isOn: $model.showSystemShortcuts)

            if model.showSystemShortcuts {
                Toggle("Show deactivated system shortcuts", isOn: $model.showDeactivatedSystemShortcuts)
                    .padding(.leading, 20)
                    .foregroundStyle(.secondary)
            }

            Toggle("Show registered app shortcuts", isOn: $model.showThirdPartyShortcuts)
                .help("Apps can register their global shortcuts at ~/Library/Application Support/KeyMinder/Integrations/<BundleID>.json")

            Toggle("Always show favourites", isOn: $model.alwaysShowFavourites)
                .help("Pinned shortcuts always appear, even when the search or modifier filter doesn't match them.")

            Divider()

            Toggle("Wrap long menus across columns", isOn: $model.wrapLongSections)

            Text("A long menu that doesn't fit in one column continues in the next, with the menu name repeated.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            Text("Appearance")
                .font(.headline)

            Text("Colour used for keyboard shortcut glyphs in the popup.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            let ts = ThemeSettings.shared
            HStack(spacing: 10) {
                ColorPicker("Key colour", selection: Binding(
                    get: { ts.keyAccent },
                    set: { ts.setCustomColor($0) }
                ), supportsOpacity: false)
                .labelsHidden()
                .disabled(ts.followsSystemAccent)

                Text("Key colour")

                Spacer()

                if !ts.followsSystemAccent {
                    Button("Reset") { ts.resetToSystem() }
                        .foregroundStyle(.secondary)
                }
            }

            Toggle("Follow system accent colour", isOn: Binding(
                get: { ts.followsSystemAccent },
                set: { if $0 { ts.resetToSystem() } else { ts.enableCustom() } }
            ))

            Picker("Popup text size", selection: $model.popupTextSize) {
                ForEach(PopupTextSize.allCases, id: \.self) { size in
                    Text(size.label).tag(size)
                }
            }

            Divider()

            Text("Popup Display")
                .font(.headline)

            Text("Which screen the popup appears on.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Picker("Popup Display", selection: $model.popupDisplayMode) {
                ForEach(PopupDisplayMode.allCases, id: \.self) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
        }
        .padding(20)
        .frame(width: settingsWidth, alignment: .topLeading)
    }
}

// MARK: - FullDiskAccessRow

private struct FullDiskAccessRow: View {
    let editingEnabled: Bool
    @State private var status = FullDiskAccess.status
    @State private var showRevocationPrompt = false

    private var granted: Bool { status == .granted }

    private var label: LocalizedStringKey {
        switch status {
        case .granted: "Full Disk Access granted"
        case .denied: "No Full Disk Access (sandboxed apps can’t be edited)"
        case .unknown: "Full Disk Access could not be verified"
        }
    }

    var body: some View {
        Group {
            if editingEnabled || granted {
                HStack(spacing: 8) {
                    Image(systemName: granted ? "checkmark.circle.fill" : "lock.circle")
                        .foregroundStyle(granted ? Color.green : Color.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(label)
                        if !granted, let hint = FullDiskAccess.folderChoiceHint { Text(hint) }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Open System Settings…") { FullDiskAccess.openSettings() }
                        .controlSize(.small)
                }
            }
        }
        .onAppear { status = FullDiskAccess.status }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            status = FullDiskAccess.status
        }
        .onChange(of: editingEnabled) { _, enabled in
            status = FullDiskAccess.status
            if !enabled && granted { showRevocationPrompt = true }
        }
        .alert("Remove Full Disk Access?", isPresented: $showRevocationPrompt) {
            Button("Later", role: .cancel) {}
            Button("Open System Settings") { FullDiskAccess.openSettings() }
        } message: {
            Text("You can remove KeyMinder from Full Disk Access in System Settings → Privacy & Security.")
        }
    }
}

// MARK: - ExperimentalBadge

private struct ExperimentalBadge: View {
    var body: some View {
        Text("experimental")
            .font(.caption)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.orange.opacity(0.45), lineWidth: 1))
    }
}

// MARK: - IgnoredSettingsView

private struct IgnoredSettingsView: View {
    @State private var showAddIgnoredAppSheet = false
    @State private var showAddMenuSheet = false
    @State private var showAddGlobalSheet = false
    @State private var showAddAppSheet = false

    var body: some View {
        ScrollView {
            IgnoredSettingsBody(
                showAddIgnoredAppSheet: $showAddIgnoredAppSheet,
                showAddMenuSheet: $showAddMenuSheet,
                showAddGlobalSheet: $showAddGlobalSheet,
                showAddAppSheet: $showAddAppSheet
            )
        }
        .sheet(isPresented: $showAddIgnoredAppSheet) { AddIgnoredAppSheet() }
        .sheet(isPresented: $showAddMenuSheet) { AddIgnoredMenuSheet() }
        .sheet(isPresented: $showAddGlobalSheet) { AddGlobalRuleSheet() }
        .sheet(isPresented: $showAddAppSheet) { AddAppRuleSheet() }
    }
}

/// Inner content of the Ignored tab — extracted without ScrollView so
/// SettingsWindowController can measure its natural height reliably.
private struct IgnoredSettingsBody: View {
    @Binding var showAddIgnoredAppSheet: Bool
    @Binding var showAddMenuSheet: Bool
    @Binding var showAddGlobalSheet: Bool
    @Binding var showAddAppSheet: Bool

    @Bindable private var store = IgnoreListStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {

            Text("Ignored Apps")
                .font(.headline)

            Text("Apps listed here are skipped entirely — the popup won't open while they're frontmost.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if store.sortedIgnoredAppIDs.isEmpty {
                Text("No ignored apps")
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 8)
            } else {
                IgnoredAppsBox(appIDs: store.sortedIgnoredAppIDs, displayNames: store.ignoredApps) { bundleID in
                    store.removeIgnoredApp(bundleID: bundleID)
                }
            }

            Button("Add App…") { showAddIgnoredAppSheet = true }
                .frame(maxWidth: .infinity, alignment: .trailing)

            Divider()

            Text("Ignored Menus")
                .font(.headline)

            Text("Menus listed here are hidden from the popup. The Apple menu () is ignored by default.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if store.ignoredMenuTitles.isEmpty {
                Text("No ignored menus")
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 8)
            } else {
                IgnoreRulesBox(titles: store.ignoredMenuTitles) { title in
                    if let idx = store.ignoredMenuTitles.firstIndex(of: title) {
                        store.removeIgnoredMenu(at: IndexSet(integer: idx))
                    }
                }
            }

            Button("Add Menu…") { showAddMenuSheet = true }
                .frame(maxWidth: .infinity, alignment: .trailing)

            Divider()

            Text("Ignored Commands")
                .font(.headline)

            Text("Commands listed here are hidden from the popup. If a command opens a submenu, the entire submenu is hidden too.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Toggle("Hide ignored commands", isOn: $store.isEnabled)

            if store.isEnabled {
                Toggle("Show when filtering", isOn: $store.showWhenFiltering)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 16)
            }

            Divider()

            Text("All Apps")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if store.globalTitles.isEmpty {
                Text("No ignored commands")
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 8)
            } else {
                IgnoreRulesBox(titles: store.globalTitles) { title in
                    if let idx = store.globalTitles.firstIndex(of: title) {
                        store.removeGlobal(at: IndexSet(integer: idx))
                    }
                }
            }

            Button("Add Global Rule…") { showAddGlobalSheet = true }
                .frame(maxWidth: .infinity, alignment: .trailing)

            if !store.sortedAppIDs.isEmpty {
                Divider()
                Text("App-Specific")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                ForEach(store.sortedAppIDs, id: \.self) { bundleID in
                    let titles = store.perApp[bundleID] ?? []
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(store.appDisplayNames[bundleID] ?? bundleID)
                                .font(.subheadline)
                                .fontWeight(.medium)
                            Spacer()
                            Button {
                                store.removeApp(bundleID)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Remove all rules for this app")
                            .accessibilityLabel("Remove all rules for \(store.appDisplayNames[bundleID] ?? bundleID)")
                        }
                        IgnoreRulesBox(titles: titles) { title in
                            if let idx = titles.firstIndex(of: title) {
                                store.removeRule(bundleID: bundleID, at: IndexSet(integer: idx))
                            }
                        }
                    }
                }
            }

            Button("Add App Rule…") { showAddAppSheet = true }
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(20)
        .frame(width: settingsWidth, alignment: .topLeading)
    }
}

// MARK: - Shortcuts and Advanced settings

private struct ShortcutsSettingsBody: View {
    @Bindable var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Toggle("Show conflict indicator", isOn: $model.showConflictIndicator)
                ExperimentalBadge()
            }

            Text("An orange triangle marks keys that another command also uses, or that a system-wide shortcut takes first. Point at it to see which one.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Toggle("Edit shortcuts in the popup", isOn: $model.editShortcutsNatively)
                ExperimentalBadge()
            }

            Text("Right-click a command to change its shortcut. KeyMinder saves it in the app’s settings, like the App Shortcuts in System Settings. Sandboxed apps such as Safari, Mail or Notes also need Full Disk Access.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            FullDiskAccessRow(editingEnabled: model.editShortcutsNatively)
                .padding(.leading, 20)
        }
        .padding(20)
        .frame(width: settingsWidth, alignment: .topLeading)
    }
}

private struct AdvancedSettingsBody: View {
    @Bindable var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("iCloud")
                .font(.headline)

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Toggle("Sync settings with iCloud", isOn: $model.iCloudSyncEnabled)
                    .help("Syncs favourites, ignore rules, and appearance across your Macs. The global shortcut and trigger key are kept per-Mac.")
                    .confirmationDialog(
                        "iCloud Has Existing Settings",
                        isPresented: $model.showingICloudConflictAlert,
                        titleVisibility: .visible
                    ) {
                        Button("Use iCloud", role: .destructive) { model.confirmICloudWithRemote() }
                        Button("Keep Local Settings") { model.confirmICloudWithLocal() }
                        Button("Cancel", role: .cancel) { model.cancelICloudEnable() }
                    } message: {
                        Text("iCloud has settings from another Mac. Which settings should take effect on this Mac?")
                    }
                    .onChange(of: model.showingICloudConflictAlert) { _, isPresented in
                        if !isPresented { model.cancelUnconfirmedICloudEnable() }
                    }
                ExperimentalBadge()
            }

            Button("Clear iCloud Settings…", role: .destructive) {
                model.showingClearICloudAlert = true
            }
            .confirmationDialog(
                "Clear iCloud Settings?",
                isPresented: $model.showingClearICloudAlert,
                titleVisibility: .visible
            ) {
                Button("Clear iCloud Settings", role: .destructive) { model.clearICloudData() }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("Removes all KeyMinder settings from iCloud. This affects every Mac in your Apple account — if another Mac is currently running KeyMinder, it may re-upload its settings immediately. iCloud sync will be turned off; re-enable it manually in Advanced settings.")
            }

            Divider()

            Toggle("Enable debug logging", isOn: $model.debugLoggingEnabled)
        }
        .padding(20)
        .frame(width: settingsWidth, alignment: .topLeading)
        .onDisappear { model.cancelUnconfirmedICloudEnable() }
    }
}

// MARK: - IgnoredAppsBox

private struct IgnoredAppsBox: View {
    let appIDs: [String]
    let displayNames: [String: String]
    let onDelete: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(appIDs, id: \.self) { bundleID in
                HStack {
                    Text(displayNames[bundleID] ?? bundleID)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        onDelete(bundleID)
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(displayNames[bundleID] ?? bundleID)")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                if bundleID != appIDs.last {
                    Divider().padding(.horizontal, 10)
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.primary.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(.primary.opacity(0.1), lineWidth: 1)
                )
        )
    }
}

// MARK: - AddIgnoredAppSheet

private struct AddIgnoredAppSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selectedBundleID: String = ""

    private var runningApps: [(bundleID: String, name: String)] {
        NSWorkspace.shared.runningApplications
            .compactMap { app -> (bundleID: String, name: String)? in
                guard app.activationPolicy == .regular,
                      let id = app.bundleIdentifier, let name = app.localizedName,
                      IgnoreListStore.shared.ignoredApps[id] == nil else { return nil }
                return (bundleID: id, name: name)
            }
            .sorted { $0.name < $1.name }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Ignore App")
                .font(.headline)

            Text("The popup won't open while this app is frontmost.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if runningApps.isEmpty {
                Text("No apps to add (all running apps are already ignored).")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("App")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Picker("App", selection: $selectedBundleID) {
                        Text("Select an app…").tag("")
                        ForEach(runningApps, id: \.bundleID) { app in
                            Text(app.name).tag(app.bundleID)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                }
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add") { addAndDismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selectedBundleID.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 340)
        .onAppear {
            if let first = runningApps.first {
                selectedBundleID = first.bundleID
            }
        }
    }

    private func addAndDismiss() {
        guard !selectedBundleID.isEmpty else { return }
        let displayName = runningApps.first { $0.bundleID == selectedBundleID }?.name ?? selectedBundleID
        IgnoreListStore.shared.addIgnoredApp(bundleID: selectedBundleID, displayName: displayName)
        dismiss()
    }
}

// MARK: - AddIgnoredMenuSheet

private struct AddIgnoredMenuSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Ignore Menu")
                .font(.headline)

            Text("Enter the menu name exactly as it appears in the menu bar (e.g. \"File\", \"View\", \"Help\"). The Apple menu is identified by \"Apple\".")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField("Menu name", text: $title)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit { addAndDismiss() }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add") { addAndDismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 340)
        .onAppear { focused = true }
    }

    private func addAndDismiss() {
        IgnoreListStore.shared.addIgnoredMenu(title)
        dismiss()
    }
}

// MARK: - IgnoreRulesBox

private struct IgnoreRulesBox: View {
    let titles: [String]
    let onDelete: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(titles, id: \.self) { title in
                HStack {
                    let isWildcard = title.contains("*") || title.contains("?")
                    Text(title)
                        .font(isWildcard ? .body.monospaced() : .body)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if isWildcard {
                        Text("wildcard")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(
                                Capsule().fill(.primary.opacity(0.07))
                            )
                    }
                    Button {
                        onDelete(title)
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(title)")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                if title != titles.last {
                    Divider().padding(.horizontal, 10)
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.primary.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(.primary.opacity(0.1), lineWidth: 1)
                )
        )
    }
}

// MARK: - AddGlobalRuleSheet

private struct AddGlobalRuleSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add Ignored Command")
                .font(.headline)

            Text("Enter a command title to hide from the popup in all apps. Use * as a wildcard — e.g. *Window* hides any command containing 'Window'.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField("Command title", text: $title)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit { addAndDismiss() }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add") { addAndDismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 340)
        .onAppear { focused = true }
    }

    private func addAndDismiss() {
        IgnoreListStore.shared.addGlobal(title)
        dismiss()
    }
}

// MARK: - AddAppRuleSheet

private struct AddAppRuleSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var commandTitle = ""
    @State private var selectedBundleID: String = ""
    @FocusState private var titleFocused: Bool

    private var runningApps: [(bundleID: String, name: String)] {
        NSWorkspace.shared.runningApplications
            .compactMap { app -> (bundleID: String, name: String)? in
                guard app.activationPolicy == .regular,
                      let id = app.bundleIdentifier, let name = app.localizedName else { return nil }
                return (bundleID: id, name: name)
            }
            .sorted { $0.name < $1.name }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add App-Specific Rule")
                .font(.headline)

            Text("Hide a command in one app only. Use * as a wildcard — e.g. *Window* hides any command containing 'Window'.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if runningApps.isEmpty {
                Text("No apps are currently running.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("App")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Picker("App", selection: $selectedBundleID) {
                        Text("Select an app…").tag("")
                        ForEach(runningApps, id: \.bundleID) { app in
                            Text(app.name).tag(app.bundleID)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Command title")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    TextField("Command title", text: $commandTitle)
                        .textFieldStyle(.roundedBorder)
                        .focused($titleFocused)
                        .onSubmit { addAndDismiss() }
                }
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add") { addAndDismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canAdd)
            }
        }
        .padding(20)
        .frame(width: 340)
        .onAppear {
            if let first = runningApps.first {
                selectedBundleID = first.bundleID
            }
            titleFocused = true
        }
    }

    private var canAdd: Bool {
        !selectedBundleID.isEmpty && !commandTitle.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func addAndDismiss() {
        guard canAdd else { return }
        let displayName = runningApps.first { $0.bundleID == selectedBundleID }?.name ?? selectedBundleID
        IgnoreListStore.shared.addRule(bundleID: selectedBundleID, displayName: displayName, title: commandTitle)
        dismiss()
    }
}

// MARK: - UserDefaults: automatic updates + release channels

extension UserDefaults {
    private static let automaticUpdatesKey = "SUEnableAutomaticChecks"

    var automaticUpdatesEnabled: Bool {
        get { object(forKey: Self.automaticUpdatesKey) as? Bool ?? true }
        set { set(newValue, forKey: Self.automaticUpdatesKey) }
    }

    private static let receiveBetaUpdatesKey = "receiveBetaUpdates"

    var receiveBetaUpdates: Bool {
        get { bool(forKey: Self.receiveBetaUpdatesKey) }
        set { set(newValue, forKey: Self.receiveBetaUpdatesKey) }
    }

    private static let receiveAlphaUpdatesKey = "receiveAlphaUpdates"

    var receiveAlphaUpdates: Bool {
        get { bool(forKey: Self.receiveAlphaUpdatesKey) }
        set { set(newValue, forKey: Self.receiveAlphaUpdatesKey) }
    }

}

extension Notification.Name {
    static let receiveBetaUpdatesChanged  = Notification.Name("org.afaik.KeyMinder.receiveBetaUpdatesChanged")
    static let receiveAlphaUpdatesChanged = Notification.Name("org.afaik.KeyMinder.receiveAlphaUpdatesChanged")
    static let menuBarIconStyleChanged    = Notification.Name("org.afaik.KeyMinder.menuBarIconStyleChanged")
}

// MARK: - HotkeyBadge

/// Pill-shaped badge that shows the current hotkey or a recording prompt.
struct HotkeyBadge: View {
    var model: SettingsModel

    private var badgeForeground: Color {
        model.isRecording || model.hotkey != nil ? .primary : .secondary
    }

    private var badgeFill: Color {
        model.isRecording ? .orange.opacity(0.10) : .primary.opacity(0.07)
    }

    private var badgeBorder: Color {
        model.isRecording ? .orange.opacity(0.45) : .primary.opacity(0.14)
    }

    var body: some View {
        labelText
            .font(.system(.body, design: .monospaced).weight(.semibold))
            .foregroundStyle(badgeForeground)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(minWidth: 140, alignment: .center)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(badgeFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(badgeBorder, lineWidth: 1)
                    )
            )
            .animation(.easeInOut(duration: 0.15), value: model.isRecording)
    }

    @ViewBuilder
    private var labelText: some View {
        if model.isRecording {
            Text("Type your shortcut…")
        } else if let hk = model.hotkey {
            Text(verbatim: hk.displayString)
        } else {
            Text("Not set")
        }
    }
}
