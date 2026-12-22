import Foundation
import os

extension Notification.Name {
    static let settingsSyncedValuesChanged = Notification.Name("org.afaik.KeyMinder.settingsSyncedValuesChanged")
}

// MARK: - UserDefaults key

extension UserDefaults {
    private static let iCloudSyncEnabledKey = "iCloudSyncEnabled"

    var iCloudSyncEnabled: Bool {
        get { bool(forKey: Self.iCloudSyncEnabledKey) }
        set { set(newValue, forKey: Self.iCloudSyncEnabledKey) }
    }
}

// MARK: - KeyValueStoring

/// The slice of `NSUbiquitousKeyValueStore`'s API `SettingsSync` needs, so tests can
/// inject a fake in place of the real iCloud-backed store.
protocol KeyValueStoring: AnyObject {
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
    func set(_ value: Double, forKey key: String)
    func double(forKey key: String) -> Double
    func removeObject(forKey key: String)
    @discardableResult func synchronize() -> Bool
}

extension NSUbiquitousKeyValueStore: KeyValueStoring {}

// MARK: - SettingsSync

/// Syncs a curated subset of UserDefaults to iCloud Key-Value Store so settings
/// are shared across the user's Macs. Mac-specific settings (global hotkey,
/// double-tap trigger, icon style, update channels, debug logging) are
/// intentionally excluded.
///
/// Conflict model: **per-key last-writer-wins by timestamp.** Each synced key `K`
/// carries a sibling `"__ts_<K>"` timestamp in KVS and a mirror in the local
/// `"__localSyncTimestamps"` dictionary. A remote value is only applied when its
/// timestamp is strictly newer than the local one, so editing different settings on
/// different Macs never clobbers, and an upgrade never overwrites local settings with
/// unprovenanced (timestamp-0) remote data. Wall-clock `Date()` is used for stamps —
/// KVS offers no server-assigned version, so gross clock skew between Macs is the one
/// residual way a same-key conflict can resolve "wrong"; the per-key conditional write
/// keeps that to genuine same-key, same-window edits only.
///
/// Usage:
///   - Call `start()` on app launch when `iCloudSyncEnabled` is true.
///   - Call `stop()` when the user disables sync.
@MainActor
final class SettingsSync {

    static let shared = SettingsSync()

    /// Keys written to and read from NSUbiquitousKeyValueStore.
    /// Excludes Mac-local keys: globalHotkey, didSetDefaultHotkey, doubleTapEnabled,
    /// doubleTapModifier, menuBarIconStyle, appIconVariant, matchAppIconToTrigger,
    /// SUEnableAutomaticChecks, receiveBetaUpdates, receiveAlphaUpdates (opting one Mac into prereleases must
    /// not opt the others in), debugLoggingEnabled, and launchAtLogin (SMAppService —
    /// not a UserDefaults key at all).
    nonisolated static let syncedKeys: [String] = [
        "pinnedShortcuts",
        "ignoreList", "ignoreListEnabled", "ignoreListShowWhenFiltering",
        "keyAccentColor",
        "showAllMenuItems", "requireFilterForAllMenuItems", "hideLargeSubmenus",
        "showSystemShortcuts", "showDeactivatedSystemShortcuts",
        "showThirdPartyShortcuts", "wrapLongSections",
        "alwaysShowFavourites", "showConflictIndicator",
    ]

    private static let localTimestampsKey = "__localSyncTimestamps"
    private static let didInitKey         = "didInitSyncV2"
    private static let lastSyncedKey      = "__lastSyncedValues"
    nonisolated private static func tsKey(_ key: String) -> String { "__ts_\(key)" }

    private let kvs: KeyValueStoring
    private let defaults: UserDefaults
    private var kvsObserver: NSObjectProtocol?
    private var defaultsObserver: NSObjectProtocol?
    private var debounceTask: Task<Void, Never>?

    /// Last-known synced values, used to detect which keys a local change touched.
    /// Updated on every push and every applied remote change, so writes SettingsSync
    /// makes itself never register as user edits (no echo push). Persisted, so edits
    /// made while sync was off (or lost to a crash) still differ from it at `start()`.
    private var snapshot: [String: NSObject] = [:] {
        didSet { defaults.set(snapshot, forKey: Self.lastSyncedKey) }
    }

    /// `kvs`/`defaults` are injectable so tests can exercise the full lifecycle
    /// (push/pull/observe) against a fake store and a private UserDefaults suite
    /// instead of the real iCloud KVS and `.standard` — the latter is the user's
    /// actual preferences domain when hosted inside `KeyMinder.app` by `xcodebuild test`.
    init(kvs: KeyValueStoring = NSUbiquitousKeyValueStore.default, defaults: UserDefaults = .standard) {
        self.kvs = kvs
        self.defaults = defaults
    }

    // MARK: Lifecycle

    func start() {
        Logger.settings.log("SettingsSync.start() snapshot keys=\(self.snapshot.count, privacy: .public) didInit=\(self.defaults.bool(forKey: Self.didInitKey), privacy: .public)")
        // Without a persisted snapshot (first start since this was added, or after
        // clearICloudData) there is no record of what was last synced, so treat the
        // current values as synced rather than pushing them all as fresh edits.
        snapshot = (defaults.dictionary(forKey: Self.lastSyncedKey) as? [String: NSObject])
            .map { $0.filter { Self.syncedKeys.contains($0.key) } }
            ?? currentSyncedValues()
        // One-time non-destructive publish: seed KVS keys that don't exist yet from
        // local values. Never overwrites an existing KVS value, so a sparse Mac can't
        // wipe a richer one. Replaces the old (dangerous) full migration push.
        if !defaults.bool(forKey: Self.didInitKey) {
            additivePublish()
            defaults.set(true, forKey: Self.didInitKey)
        }
        applyRemoteIfNewer()   // launch pull
        push()                 // local edits made while sync was stopped
        startObserving()
    }

    /// Starts sync with local settings winning: stamps all local values with the
    /// current time and pushes them to KVS before pulling, so remote values with
    /// older timestamps are not applied. Used when the user explicitly chooses to
    /// keep local settings during first-enable conflict resolution.
    func startWithLocalPriority() {
        snapshot = currentSyncedValues()
        let now = Date().timeIntervalSince1970
        var lts = localTimestamps()
        for key in Self.syncedKeys {
            // Stamp every synced key with `now`, including keys with no local value —
            // "locally absent" is a meaningful state here (e.g. accent colour following
            // system default), and leaving its timestamp at 0 would let the
            // applyRemoteIfNewer() call below adopt a remote value, partially ignoring
            // the user's "keep local" choice. Deletions are still never propagated: a
            // locally-absent key's remote value in KVS is left untouched, not removed.
            lts[key] = now
            guard let val = defaults.object(forKey: key) as? NSObject else { continue }
            kvs.set(val, forKey: key)
            kvs.set(now, forKey: Self.tsKey(key))
            snapshot[key] = val
        }
        setLocalTimestamps(lts)
        kvs.synchronize()
        defaults.set(true, forKey: Self.didInitKey)
        applyRemoteIfNewer()
        startObserving()
    }

    /// Returns true if enabling sync right now would pull any remote values that are
    /// newer than local ones — i.e., remote settings would overwrite local. Pure check,
    /// no side effects. Call before `start()` to decide whether to prompt the user.
    func wouldApplyRemote() -> Bool {
        let lts = localTimestamps()
        for key in Self.syncedKeys {
            guard let local = defaults.object(forKey: key) as? NSObject,
                  let remote = kvs.object(forKey: key) as? NSObject,
                  !Self.valuesEqual(local, remote) else { continue }
            let kvsTs = kvs.double(forKey: Self.tsKey(key))
            if Self.shouldApplyRemote(kvsTs: kvsTs, localTs: lts[key], hasLocalValue: true) { return true }
        }
        return false
    }

    /// Pushes a change still waiting out the debounce. Call before the app quits,
    /// otherwise an edit made in the last second is never pushed.
    func flush() {
        guard kvsObserver != nil else { return }
        debounceTask?.cancel()
        debounceTask = nil
        push()
    }

    func stop() {
        debounceTask?.cancel()
        debounceTask = nil
        if let o = kvsObserver { NotificationCenter.default.removeObserver(o) }
        if let o = defaultsObserver { NotificationCenter.default.removeObserver(o) }
        kvsObserver = nil
        defaultsObserver = nil
    }

    /// Wipes all KeyMinder entries from iCloud Key-Value Store and resets local
    /// sync metadata. Does NOT touch local UserDefaults settings — only clears
    /// the iCloud copy. Resets didInitSyncV2 so the next start() treats this
    /// Mac as a fresh install and re-seeds KVS from local values via additivePublish.
    func clearICloudData() {
        Logger.settings.log("SettingsSync.clearICloudData() wiping \(Self.syncedKeys.count, privacy: .public) KVS keys")
        stop()
        for key in Self.syncedKeys + ["SUEnableAutomaticChecks"] {
            kvs.removeObject(forKey: key)
            kvs.removeObject(forKey: Self.tsKey(key))
        }
        kvs.synchronize()
        defaults.removeObject(forKey: Self.localTimestampsKey)
        defaults.removeObject(forKey: Self.didInitKey)
        snapshot = [:]
        defaults.removeObject(forKey: Self.lastSyncedKey)
    }

    // MARK: Push (local → KVS)

    /// Pushes only the synced keys whose value actually changed since the last sync.
    /// Unrelated UserDefaults churn (non-synced keys) resolves to an empty changed set
    /// and writes nothing. Per key, we only overwrite KVS when our timestamp is at least
    /// as new as the remote's — otherwise we adopt the newer remote value instead of
    /// clobbering it.
    private func push() {
        let current = currentSyncedValues()
        let changed = Self.changedKeys(current: current, snapshot: snapshot)
        guard !changed.isEmpty else { return }

        var lts = localTimestamps()
        let now = Date().timeIntervalSince1970
        var adoptedRemote = false

        for key in changed {
            guard let curVal = current[key] else {
                // Key removed locally (e.g. accent reset to system). Only clear it from
                // KVS when our deletion is at least as new as the remote value — otherwise
                // a genuinely newer remote edit would be destroyed without ever being
                // consulted. Never propagate our deletion as a tombstone to other Macs.
                // Compare against a fresh `now` (the deletion is happening now), not
                // `lts[key]` (the last time this key was *synced*, which can be stale if
                // a remote edit landed after our last sync but before this deletion) —
                // mirrors the non-deletion branch's `now >= kvsTs` check below.
                let kvsTs = kvs.double(forKey: Self.tsKey(key))
                if now >= kvsTs {
                    kvs.removeObject(forKey: key)
                    kvs.removeObject(forKey: Self.tsKey(key))
                    // Remember the deletion locally so a stale upload cannot seed it again.
                    lts[key] = now
                    snapshot.removeValue(forKey: key)
                } else if let remoteVal = kvs.object(forKey: key) as? NSObject {
                    Logger.settings.log("SettingsSync.push: remote '\(key, privacy: .public)' is newer than local deletion (remote ts=\(kvsTs, privacy: .public) > local ts=\(now, privacy: .public)); adopting remote value instead")
                    applyToLocal(remoteVal, forKey: key)
                    lts[key] = kvsTs
                    snapshot[key] = remoteVal
                    adoptedRemote = true
                }
                continue
            }
            let kvsTs = kvs.double(forKey: Self.tsKey(key))
            let remoteVal = kvs.object(forKey: key) as? NSObject
            if now >= kvsTs || remoteVal == nil {
                Logger.settings.log("SettingsSync.push: pushing '\(key, privacy: .public)' to KVS (local ts=\(now, privacy: .public) >= remote ts=\(kvsTs, privacy: .public) or no remote value)")
                kvs.set(curVal, forKey: key)
                kvs.set(now, forKey: Self.tsKey(key))
                lts[key] = now
                snapshot[key] = curVal
            } else {
                // Remote is strictly newer — adopt it rather than overwrite with our older edit.
                Logger.settings.log("SettingsSync.push: adopting remote value for '\(key, privacy: .public)' (remote ts=\(kvsTs, privacy: .public) > local ts=\(now, privacy: .public))")
                applyToLocal(remoteVal!, forKey: key)
                lts[key] = kvsTs
                snapshot[key] = remoteVal
                adoptedRemote = true
            }
        }

        setLocalTimestamps(lts)
        // Same as applyRemoteIfNewer(): the stores cache UserDefaults in memory, and a
        // stale cache would write the adopted value away on the next local edit.
        if adoptedRemote { postChangeNotifications() }
        kvs.synchronize()
    }

    /// Seeds KVS with local values for synced keys that have no KVS value yet.
    private func additivePublish() {
        let lts = localTimestamps()
        for key in Self.syncedKeys {
            guard kvs.object(forKey: key) == nil,
                  let val = defaults.object(forKey: key) as? NSObject else { continue }
            kvs.set(val, forKey: key)
            kvs.set(lts[key] ?? 0, forKey: Self.tsKey(key))
        }
        kvs.synchronize()
    }

    // MARK: Pull (KVS → local)

    /// Applies newer KVS values and fills keys this Mac has never set.
    /// Shared by the launch pull and the live external-change handler so both behave
    /// identically. Keys absent from KVS are left untouched locally (no deletion
    /// propagation). Reads the KVS `changed` list is unnecessary — we re-evaluate all.
    private func applyRemoteIfNewer() {
        var lts = localTimestamps()
        var changedAny = false

        for key in Self.syncedKeys {
            guard let remoteVal = kvs.object(forKey: key) as? NSObject else { continue }
            let kvsTs = kvs.double(forKey: Self.tsKey(key))
            let localTs = lts[key]
            // A value missing from defaults but present in the snapshot is pending deletion.
            let hasLocalValue = defaults.object(forKey: key) != nil || snapshot[key] != nil
            guard Self.shouldApplyRemote(kvsTs: kvsTs, localTs: localTs, hasLocalValue: hasLocalValue) else { continue }
            Logger.settings.log("SettingsSync.applyRemoteIfNewer: applying remote '\(key, privacy: .public)' (remote ts=\(kvsTs, privacy: .public))")
            applyToLocal(remoteVal, forKey: key)
            lts[key] = kvsTs
            snapshot[key] = remoteVal
            changedAny = true
        }

        if changedAny {
            setLocalTimestamps(lts)
            postChangeNotifications()
        }
    }

    // MARK: Observing

    private func startObserving() {
        kvsObserver = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: kvs,
            queue: .main
        ) { [weak self] note in
            // Notification isn't Sendable: read the reason here and hand only the Int over.
            let reason = (note.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? NSNumber)?.intValue
            MainActor.assumeIsolated { self?.handleExternalChange(reason: reason) }
        }

        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleDebounce() }
        }
    }

    /// Dispatches on the change reason NSUbiquitousKeyValueStore attaches to its one
    /// notification (not separate notification names): a quota violation drops the
    /// offending write silently with no other signal, and an account change (sign-out
    /// or switch) means the KVS contents the app is seeing just changed out from under
    /// it, so a fresh start() is needed rather than a plain pull against stale local
    /// timestamps.
    private func handleExternalChange(reason: Int?) {
        switch reason {
        case NSUbiquitousKeyValueStoreQuotaViolationChange:
            Logger.settings.error("SettingsSync: iCloud KVS quota violation — a write was dropped by the system")
        case NSUbiquitousKeyValueStoreAccountChange:
            Logger.settings.log("SettingsSync: iCloud account changed; restarting sync against the new account")
            stop()
            start()
        default:
            applyRemoteIfNewer()
        }
    }

    private func scheduleDebounce() {
        debounceTask?.cancel()
        debounceTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            push()
        }
    }

    // MARK: Pure resolution helpers (testable)

    /// Synced keys whose value differs between `current` and `snapshot`. A key present in
    /// one but absent in the other counts as changed (covers additions and removals).
    nonisolated static func changedKeys(current: [String: NSObject],
                                        snapshot: [String: NSObject]) -> [String] {
        var keys = Set(current.keys)
        keys.formUnion(snapshot.keys)
        return keys.filter { !valuesEqual(current[$0], snapshot[$0]) }
    }

    nonisolated static func valuesEqual(_ a: NSObject?, _ b: NSObject?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (x?, y?): return x.isEqual(y)
        default: return false
        }
    }

    /// A key with neither a local value nor a timestamp can accept an initial seed.
    /// Existing values and previous deletions require a strictly newer remote timestamp.
    nonisolated static func shouldApplyRemote(kvsTs: Double, localTs: Double?, hasLocalValue: Bool = true) -> Bool {
        (!hasLocalValue && localTs == nil) || kvsTs > (localTs ?? 0)
    }

    // MARK: Helpers

    private func currentSyncedValues() -> [String: NSObject] {
        var result: [String: NSObject] = [:]
        for key in Self.syncedKeys {
            if let val = defaults.object(forKey: key) as? NSObject {
                result[key] = val
            }
        }
        return result
    }

    private func applyToLocal(_ value: NSObject, forKey key: String) {
        defaults.set(value, forKey: key)
    }

    private func localTimestamps() -> [String: Double] {
        (defaults.dictionary(forKey: Self.localTimestampsKey) as? [String: Double]) ?? [:]
    }

    private func setLocalTimestamps(_ ts: [String: Double]) {
        defaults.set(ts, forKey: Self.localTimestampsKey)
    }

    private func postChangeNotifications() {
        FavouritesStore.shared.reload()
        IgnoreListStore.shared.reload()
        ThemeSettings.shared.reload()
        NotificationCenter.default.post(name: .settingsSyncedValuesChanged, object: nil)
    }
}
