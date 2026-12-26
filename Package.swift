// swift-tools-version: 5.9
// SPDX-License-Identifier: GPL-3.0-or-later
import PackageDescription

let package = Package(
    name: "KeyMinder",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "KeyMinder", path: "KeyMinder", exclude: [
            "Accessibility", "AppDelegate.swift", "Assets.xcassets", "Info.plist",
            "KeyMinder.entitlements", "KeyMinderApp.swift", "Localizable.xcstrings", "Monitoring",
            "PermissionGuide.xcstrings", "Quiz", "Scraping/MenuScraper.swift",
            "Scraping/ThirdPartyShortcutRegistry.swift", "Settings/AppVisibility.swift",
            "Settings/HotkeyManager.swift", "Settings/LoginItemManager.swift",
            "Support/Announcement.swift", "Support/AppRelauncher.swift", "Support/DockIconManager.swift",
            "Support/KeyMinderActions.swift", "UI/Onboarding", "UI/Settings", "UI/Popup/PopupController.swift",
            "UI/Popup/PopupOnboardingView.swift", "UI/Popup/PopupPanel.swift", "UI/Popup/PopupRootView.swift",
            "UI/Popup/Theme.swift",
        ], sources: [
            "Model/ShortcutModel.swift",
            "Scraping/ScrapedStringPolicy.swift", "Scraping/ShortcutFormatter.swift", "Scraping/SystemShortcutsProvider.swift",
            "Settings/AppIconVariant.swift", "Settings/DoubleTapTrigger.swift", "Settings/FavouritesStore.swift",
            "Settings/GlobalHotkey.swift", "Settings/IgnoreListStore.swift", "Settings/MenuBarIconStyle.swift",
            "Settings/PopupDisplayMode.swift", "Settings/PopupTextSize.swift", "Settings/ThemeSettings.swift",
            "Support/ColorContrast.swift", "Support/CustomShortcutsBridge.swift", "Support/FullDiskAccess.swift", "Support/Logging.swift",
            "Support/SettingsPorter.swift", "Support/SettingsSync.swift", "Support/ShortcutExporter.swift",
            "Support/SpokenKeys.swift",
            "Support/UserKeyEquivalent.swift", "Support/UserKeyEquivalentStore.swift", "UI/Popup/MenuLayout.swift",
            "UI/Popup/PopupKeyRole.swift", "UI/Popup/RowAction.swift", "UI/Popup/ShortcutRecording.swift",
        ]),
        .testTarget(name: "KeyMinderTests", dependencies: ["KeyMinder"], path: "KeyMinderTests", exclude: [
            "ConflictDetectorTests.swift", "DoubleTapTriggerTests.swift", "PopupFilterModelTests.swift",
            "QuizModelTests.swift",
        ], sources: [
            "ColorContrastTests.swift", "CustomShortcutsBridgeTests.swift", "FavouritesStoreTests.swift", "IgnoreListStoreTests.swift",
            "MenuLayoutTests.swift", "PopupKeyRoleTests.swift", "RowActionTests.swift", "ScrapedStringPolicyTests.swift", "SettingsPorterTests.swift",
            "SettingsSyncLifecycleTests.swift", "SettingsSyncResolverTests.swift", "ShortcutExporterTests.swift",
            "ShortcutFormatterTests.swift", "ShortcutMatchingTests.swift", "ShortcutRecordingTests.swift", "SpokenKeysTests.swift",
            "SystemShortcutsProviderTests.swift", "UserKeyEquivalentTests.swift",
        ]),
    ],
    swiftLanguageVersions: [.v5]
)
