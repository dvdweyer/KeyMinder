// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import Security
import os

/// Reads and writes another app's `NSUserKeyEquivalents`, the same per-user setting
/// System Settings › Keyboard › App Shortcuts uses.
///
/// Apps that aren't sandboxed keep their preferences in `~/Library/Preferences/<id>.plist`,
/// which needs no permission. A sandboxed app reads the copy in its container, which is
/// TCC-protected: writing it needs Full Disk Access. cfprefsd doesn't redirect a bundle ID
/// there for other processes (macOS 27.3), so the container's path has to be the domain.
enum UserKeyEquivalentStore {
    // The Mac App Store leaf marker is required on the generic branch because Developer ID also satisfies anchor apple generic.
    static let appleAppRequirement = "anchor apple or (anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.9] exists)"
    static let preferenceKey = "NSUserKeyEquivalents"
    /// Behind an experimental Settings toggle, off by default.
    static var isEnabled: Bool { UserDefaults.standard.editShortcutsNatively }

    /// The preferences an app reads its shortcuts from. Only `access(bundleID:pid:)` makes one.
    struct Domain: Equatable {
        fileprivate let bundleID: String
        fileprivate let current: Location
        /// Where KeyMinder 1.1 wrote a sandboxed app's shortcuts, unseen by the app.
        fileprivate let misplaced: Location?
    }

    /// A preferences domain and the file behind it.
    struct Location: Equatable {
        /// The bundle ID, or the path of the plist without its extension.
        fileprivate let name: String
        fileprivate let file: URL
        /// The app owns every folder in its container and could replace one with a link.
        fileprivate var isInContainer = false

        /// CFPreferences follows links when it reads, and saves the whole list as a new file. With
        /// Full Disk Access, an app could link its preferences to a protected list and get a copy.
        fileprivate var isSafe: Bool {
            let folder = file.deletingLastPathComponent()
            if isInContainer, folder.resolvingSymlinksInPath().path != folder.path { return false }
            var info = stat()
            guard lstat(file.path, &info) == 0 else { return errno == ENOENT }
            return info.st_mode & S_IFMT == S_IFREG && info.st_nlink == 1 && info.st_uid == getuid()
        }
    }

    /// The app's current dictionary, empty when it has none.
    static func equivalents(in domain: Domain) -> [String: String] {
        (read(domain.current) ?? [:]).compactMapValues { $0 as? String }
    }

    /// Empty when nothing is set, `nil` when the entry can't be used.
    private static func read(_ location: Location) -> [String: Any]? {
        guard location.isSafe else {
            Logger.integration.error("Refused a linked or foreign preferences file")
            return nil
        }
        let name = location.name as CFString
        // Picks up what another process, such as System Settings, has just changed.
        CFPreferencesSynchronize(name, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard let value = CFPreferencesCopyValue(preferenceKey as CFString, name,
                                                 kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else { return [:] }
        guard let dictionary = value as? [String: Any] else {
            Logger.integration.error("Unexpected preference type for \(preferenceKey, privacy: .public)")
            return nil
        }
        return dictionary
    }

    /// An empty dictionary removes the preference.
    static func write(_ dictionary: [String: Any], to location: Location) -> Bool {
        guard location.isSafe else { return false }
        let name = location.name as CFString
        CFPreferencesSetValue(preferenceKey as CFString, dictionary.isEmpty ? nil : dictionary as CFDictionary,
                              name, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        return CFPreferencesSynchronize(name, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    /// The entries KeyMinder 1.1 can have written: a full menu path and a valid shortcut.
    /// Any process can add to the old place, so nothing else may reach a container.
    static func movable(_ misplaced: [String: Any]) -> [String: String] {
        misplaced.compactMapValues { $0 as? String }.filter { key, value in
            let path = key.components(separatedBy: "\u{1b}")
            return path.count > 2 && path[0].isEmpty && path.dropFirst().allSatisfy { !$0.isEmpty }
                && SystemShortcutsProvider.formatUserKeyEquivalent(value) != nil
        }
    }

    /// Moves shortcuts KeyMinder 1.1 saved for a sandboxed app to where the app reads them, once
    /// per app: a repeated move would bring back shortcuts the user has removed since. Entries
    /// already in the container win. The moved ones work the next time the app starts.
    static func moveMisplacedEntries(in domain: Domain, defaults: UserDefaults = .standard,
                                     write: ([String: Any], Location) -> Bool = write(_:to:)) {
        let key = "movedShortcutBundleIDs"
        let finished = defaults.stringArray(forKey: key) ?? []
        guard let old = domain.misplaced, !finished.contains(domain.bundleID),
              let misplaced = read(old), let current = read(domain.current) else { return }
        let entries = movable(misplaced)
        if !entries.isEmpty {
            let merged = current.merging(entries) { current, _ in current }
            guard write(merged, domain.current), let saved = read(domain.current),
                  entries.keys.allSatisfy({ saved[$0] != nil }) else {
                Logger.integration.error("Could not move misplaced \(preferenceKey, privacy: .public)")
                return
            }
        }
        defaults.set(finished + [domain.bundleID], forKey: key)
        if !entries.isEmpty, !write(misplaced.filter { entries[$0.key] == nil }, old) {
            Logger.integration.error("Could not remove misplaced \(preferenceKey, privacy: .public)")
        }
    }

    static func updating(_ dictionary: [String: Any], key: String, value: String?) -> [String: Any] {
        var result = dictionary
        result[key] = value
        return result
    }

    /// The value KeyMinder (or System Settings) set for this menu item, if any.
    @MainActor
    static func value(for menuPathKey: String, bundleID: String, pid: pid_t) -> String? {
        guard case .writable(let domain) = access(bundleID: bundleID, pid: pid) else { return nil }
        return equivalents(in: domain)[menuPathKey]
    }

    /// Sets (`value != nil`) or removes the entry. Returns false when the
    /// preferences couldn't be written or don't hold the change afterwards.
    @discardableResult
    @MainActor
    static func set(_ value: String?, for menuPathKey: String, bundleID: String, pid: pid_t) -> Bool {
        guard case .writable(let domain) = access(bundleID: bundleID, pid: pid) else { return false }
        guard save(value, for: menuPathKey, in: domain) else {
            Logger.integration.error("Could not write \(preferenceKey, privacy: .public) for \(bundleID, privacy: .public)")
            return false
        }
        if value != nil { registerWithSystemSettings(bundleID) }
        notifyRunningApps()
        return true
    }

    static func save(_ value: String?, for menuPathKey: String, in domain: Domain) -> Bool {
        guard let dictionary = read(domain.current),
              write(updating(dictionary, key: menuPathKey, value: value), to: domain.current),
              let saved = read(domain.current) else { return false }
        return saved[menuPathKey] as? String == value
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

    enum EditAccess: Equatable {
        /// Not sandboxed, or sandboxed with Full Disk Access granted.
        case writable(Domain)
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
        let home = FileManager.default.homeDirectoryForCurrentUser
        let entitlements = dict[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        if entitlements?["com.apple.security.app-sandbox"] as? Bool != true {
            let domain = plainDomain(for: bundleID, home: home)
            return domain.current.isSafe ? .writable(domain) : .unavailable
        }
        guard FullDiskAccess.isGranted else { return .needsFullDiskAccess }
        return containerDomain(for: bundleID, home: home).map { .writable($0) } ?? .unavailable
    }

    static func plainDomain(for bundleID: String, home: URL) -> Domain {
        let file = home.appendingPathComponent("Library/Preferences/\(bundleID).plist")
        return Domain(bundleID: bundleID, current: Location(name: bundleID, file: file), misplaced: nil)
    }

    /// `nil` when the container has no preferences folder, or the app replaced the folder or
    /// the file in it with a link.
    /// `oldFolder` is for tests: CFPreferences takes any path ending in `Library/Preferences/<id>`
    /// outside a container for the bundle ID's domain in the real home folder.
    static func containerDomain(for bundleID: String, home: URL, oldFolder: URL? = nil) -> Domain? {
        let library = home.resolvingSymlinksInPath().appendingPathComponent("Library")
        let preferences = library.appendingPathComponent("Containers/\(bundleID)/Data/Library/Preferences")
        var isDirectory: ObjCBool = false
        let current = Location(name: preferences.appendingPathComponent(bundleID).path,
                               file: preferences.appendingPathComponent(bundleID + ".plist"), isInContainer: true)
        guard FileManager.default.fileExists(atPath: preferences.path, isDirectory: &isDirectory),
              isDirectory.boolValue, current.isSafe else { return nil }
        let old = oldFolder ?? library.appendingPathComponent("Preferences")
        return Domain(bundleID: bundleID, current: current,
                      misplaced: Location(name: old.appendingPathComponent(bundleID).path,
                                          file: old.appendingPathComponent(bundleID + ".plist")))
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
