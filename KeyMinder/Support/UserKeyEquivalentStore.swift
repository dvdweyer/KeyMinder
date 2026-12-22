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
    // The Mac App Store leaf marker is required on the generic branch because Developer ID also satisfies anchor apple generic.
    static let appleAppRequirement = "anchor apple or (anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.9] exists)"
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
    @MainActor
    static func set(_ value: String?, for menuPathKey: String, bundleID: String, pid: pid_t) -> Bool {
        guard access(bundleID: bundleID, pid: pid) == .writable else { return false }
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

    /// Whether KeyMinder can edit this app's shortcuts itself. The sandbox flag comes
    /// from the code signature, which needs no permission; Full Disk Access is probed live.
    @MainActor
    static func access(bundleID: String, pid: pid_t) -> EditAccess {
        guard pid > 0, isAppPreferenceDomain(bundleID) else { return .unavailable }
        let attributes = [kSecGuestAttributePid as String: pid] as CFDictionary
        var guest: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &guest) == errSecSuccess,
              let guest,
              SecCodeCheckValidity(guest, [], nil) == errSecSuccess else { return .unavailable }

        var code: SecStaticCode?
        guard SecCodeCopyStaticCode(guest, [], &code) == errSecSuccess, let code else { return .unavailable }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any],
              dict[kSecCodeInfoIdentifier as String] as? String == bundleID,
              matchesInstalledApp(guest, bundleID: bundleID) else { return .unavailable }
        let entitlements = dict[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        if entitlements?["com.apple.security.app-sandbox"] as? Bool != true { return .writable }
        return FullDiskAccess.isGranted ? .writable : .needsFullDiskAccess
    }

    static func isAppPreferenceDomain(_ bundleID: String) -> Bool {
        let components = bundleID.split(separator: ".", omittingEmptySubsequences: false)
        return bundleID.lowercased() != "com.apple.universalaccess" && components.count > 1
            && components.allSatisfy { component in
                !component.isEmpty && component.utf8.allSatisfy {
                    (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45
                }
            }
    }

    @MainActor
    private static func matchesInstalledApp(_ guest: SecCode, bundleID: String) -> Bool {
        if bundleID.lowercased().hasPrefix("com.apple.") {
            var requirement: SecRequirement?
            return SecRequirementCreateWithString(appleAppRequirement as CFString, [], &requirement) == errSecSuccess
                && requirement.map { SecCodeCheckValidity(guest, [], $0) == errSecSuccess } == true
        }

        // A self-signed copy can reuse the identifier. Refuse if registered copies
        // disagree on the signing identity that owns the shared preferences domain.
        let candidates = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: bundleID)
        return !candidates.isEmpty && candidates.allSatisfy { url in
            var installed: SecStaticCode?
            var requirement: SecRequirement?
            guard SecStaticCodeCreateWithPath(url as CFURL, [], &installed) == errSecSuccess,
                  let installed,
                  SecCodeCopyDesignatedRequirement(installed, [], &requirement) == errSecSuccess,
                  let requirement else { return false }
            return SecCodeCheckValidity(guest, [], requirement) == errSecSuccess
        }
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
