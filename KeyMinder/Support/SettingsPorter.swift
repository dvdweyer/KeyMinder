import AppKit
import CoreFoundation

enum SettingsPorter {
    private static let formatVersion = 1

    enum ImportError: LocalizedError, Equatable {
        case invalidSettings
        case unsupportedVersion

        var errorDescription: String? {
            switch self {
            case .invalidSettings:
                return String(localized: "This file doesn’t contain valid KeyMinder settings.")
            case .unsupportedVersion:
                return String(localized: "This KeyMinder settings file uses an unsupported format version.")
            }
        }
    }

    private enum ValueKind: Sendable {
        case boolean, hotkey, color, modifier, ignoreList, stringArray
        case integer(@Sendable (Int) -> Bool)

        func accepts(_ value: Any) -> Bool {
            switch self {
            case .boolean:
                guard let number = value as? NSNumber else { return false }
                return CFGetTypeID(number) == CFBooleanGetTypeID()
            case .hotkey:
                guard let data = value as? Data else { return false }
                return (try? JSONDecoder().decode(GlobalHotkey.self, from: data)) != nil
            case .color:
                guard let data = value as? Data else { return false }
                return (try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSColor.self, from: data)) != nil
            case .modifier:
                guard let raw = value as? String else { return false }
                return DoubleTapModifier(rawValue: raw) != nil
            case .ignoreList:
                guard let data = value as? Data else { return false }
                return (try? JSONDecoder().decode(IgnoreData.self, from: data)) != nil
            case .stringArray:
                return value is [String]
            case .integer(let isKnown):
                guard let raw = SettingsPorter.plistInteger(value) else { return false }
                return isKnown(raw)
            }
        }
    }

    private static let settings: [(key: String, kind: ValueKind)] = [
        // Hotkey
        ("globalHotkey", .hotkey), ("didSetDefaultHotkey", .boolean),
        // Appearance
        ("keyAccentColor", .color),
        // Double-tap trigger
        ("doubleTapEnabled", .boolean), ("doubleTapModifier", .modifier),
        ("menuBarIconStyle", .integer { MenuBarIconStyle(rawValue: $0) != nil }),
        ("appIconVariant", .integer { AppIconVariant(rawValue: $0) != nil }),
        ("matchAppIconToTrigger", .boolean), ("hideFromDockAndMenuBar", .boolean),
        // Popup content
        ("showAllMenuItems", .boolean), ("requireFilterForAllMenuItems", .boolean),
        ("hideLargeSubmenus", .boolean), ("showSystemShortcuts", .boolean),
        ("showDeactivatedSystemShortcuts", .boolean), ("showThirdPartyShortcuts", .boolean),
        ("wrapLongSections", .boolean), ("alwaysShowFavourites", .boolean),
        ("showConflictIndicator", .boolean),
        ("popupDisplayMode", .integer { PopupDisplayMode(rawValue: $0) != nil }),
        ("popupTextSize", .integer { PopupTextSize(rawValue: $0) != nil }),
        // Updates
        ("receiveBetaUpdates", .boolean),
        ("receiveAlphaUpdates", .boolean),
        // Ignore list
        ("ignoreList", .ignoreList), ("ignoreListEnabled", .boolean),
        ("ignoreListShowWhenFiltering", .boolean),
        // Favorites
        ("pinnedShortcuts", .stringArray),
        // Developer
        ("debugLoggingEnabled", .boolean),
    ]

    static let keys = settings.map { $0.key }

    private static func plistInteger(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              !["f", "d"].contains(String(cString: number.objCType)) else { return nil }
        return number as? Int
    }

    static func export(defaults: UserDefaults = .standard) throws -> Data {
        var dict: [String: Any] = [
            "__version": formatVersion,
            "__exportedAt": ISO8601DateFormatter().string(from: Date()),
            "__keyminderVersion": Bundle.main
                .infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
        ]
        for key in keys {
            if let val = defaults.object(forKey: key) {
                dict[key] = val
            }
        }
        return try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
    }

    static func apply(_ data: Data, defaults: UserDefaults = .standard) throws {
        guard let dict = try PropertyListSerialization
            .propertyList(from: data, format: nil) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        guard let version = plistInteger(dict["__version"]) else {
            throw ImportError.invalidSettings
        }
        guard version == formatVersion else { throw ImportError.unsupportedVersion }
        guard dict["__exportedAt"] is String, dict["__keyminderVersion"] is String else {
            throw ImportError.invalidSettings
        }
        // A valid backup can omit a setting to restore its default. Finish
        // validation before any of those removals or other writes take effect.
        for (key, kind) in settings {
            if let value = dict[key], !kind.accepts(value) {
                throw ImportError.invalidSettings
            }
        }
        for key in keys {
            if let val = dict[key] { defaults.set(val, forKey: key) }
            else { defaults.removeObject(forKey: key) }
        }
    }
}
