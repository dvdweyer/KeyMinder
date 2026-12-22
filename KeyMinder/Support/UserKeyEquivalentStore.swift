// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import Security
import os

/// Reads and writes another app's `NSUserKeyEquivalents`, the same per-user setting
/// System Settings › Keyboard › App Shortcuts uses.
///
/// Apps that aren't sandboxed keep their preferences in `~/Library/Preferences/<id>.plist`,
/// which needs no permission. For a sandboxed app, cfprefsd serves the copy in its
/// container instead, which is TCC-protected: writing it needs Full Disk Access.
enum UserKeyEquivalentStore {
    static let preferenceKey = "NSUserKeyEquivalents"
    /// Behind an experimental Settings toggle, off by default.
    static var isEnabled: Bool { UserDefaults.standard.editShortcutsNatively }

    /// The app's current dictionary, empty when it has none.
    static func equivalents(for bundleID: String) -> [String: String] {
        (appDomainValue(for: bundleID) as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
    }

    private static func appDomainValue(for bundleID: String) -> Any? {
        CFPreferencesCopyValue(preferenceKey as CFString, bundleID as CFString,
                               kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    static func updating(_ dictionary: [String: Any], key: String, value: String?) -> [String: Any]? {
        var result = dictionary
        result[key] = value
        return result.isEmpty ? nil : result
    }

    /// The value KeyMinder (or System Settings) set for this menu item, if any.
    static func value(for menuPathKey: String, bundleID: String) -> String? {
        equivalents(for: bundleID)[menuPathKey]
    }

    /// Sets (`value != nil`) or removes the entry. Returns false when the
    /// preferences couldn't be written.
    @discardableResult
    static func set(_ value: String?, for menuPathKey: String, bundleID: String) -> Bool {
        let domain = bundleID as CFString
        let existing = appDomainValue(for: bundleID)
        guard let dictionary = (existing ?? [String: Any]()) as? [String: Any] else {
            Logger.integration.error("Unexpected preference type for \(preferenceKey, privacy: .public)")
            return false
        }
        let updated = updating(dictionary, key: menuPathKey, value: value)
        CFPreferencesSetValue(preferenceKey as CFString, updated.map { $0 as CFDictionary },
                              domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
            Logger.integration.error("Could not write \(preferenceKey, privacy: .public) for \(bundleID, privacy: .public)")
            return false
        }
        if value != nil { registerWithSystemSettings(bundleID) }
        notifyRunningApps()
        return true
    }

    /// System Settings' App Shortcuts posts this after each change. Running apps still
    /// apply a change only on relaunch (Script Editor, macOS 27.2), hence `AppRelauncher`.
    private static func notifyRunningApps() {
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.apple.userkeyequivalentsdidchange"),
            object: nil, userInfo: nil, deliverImmediately: true)
    }

    /// Adds the app to the list System Settings shows under App Shortcuts. Best effort:
    /// `com.apple.universalaccess` may be protected, and the shortcut works without it.
    private static func registerWithSystemSettings(_ bundleID: String) {
        let domain = "com.apple.universalaccess" as CFString
        let key = "com.apple.custommenu.apps" as CFString
        var apps = CFPreferencesCopyValue(key, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String] ?? []
        guard !apps.contains(bundleID) else { return }
        apps.append(bundleID)
        CFPreferencesSetValue(key, apps as CFArray, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        if !CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) {
            Logger.integration.info("Could not add \(bundleID, privacy: .public) to System Settings' App Shortcuts list")
        }
    }

    // MARK: - Sandbox check

    enum EditAccess {
        /// Not sandboxed, or sandboxed with Full Disk Access granted.
        case writable
        /// Sandboxed; editing needs Full Disk Access first.
        case needsFullDiskAccess
        case unavailable
    }

    @MainActor private static var sandboxCache: [String: Bool] = [:]

    /// Whether KeyMinder can edit this app's shortcuts itself. The sandbox flag comes
    /// from the code signature, which needs no permission; Full Disk Access is probed live.
    @MainActor
    static func access(bundleID: String) -> EditAccess {
        let sandboxed: Bool
        if let cached = sandboxCache[bundleID] {
            sandboxed = cached
        } else {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
                  let flag = isSandboxed(appAt: url) else { return .unavailable }
            sandboxCache[bundleID] = flag
            sandboxed = flag
        }
        if !sandboxed { return .writable }
        return FullDiskAccess.isGranted ? .writable : .needsFullDiskAccess
    }

    /// `nil` when the signature can't be read.
    static func isSandboxed(appAt url: URL) -> Bool? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return nil }
        let entitlements = dict[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        return entitlements?["com.apple.security.app-sandbox"] as? Bool ?? false
    }
}

extension UserDefaults {
    private static let editShortcutsNativelyKey = "editShortcutsNatively"

    /// Mac-local, not synced: it lets KeyMinder write into other apps' preferences.
    var editShortcutsNatively: Bool {
        get { bool(forKey: Self.editShortcutsNativelyKey) }
        set { set(newValue, forKey: Self.editShortcutsNativelyKey) }
    }
}
