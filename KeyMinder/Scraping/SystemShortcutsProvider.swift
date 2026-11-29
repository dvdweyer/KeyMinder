// SPDX-License-Identifier: GPL-3.0-or-later
import Darwin
import Foundation

// MARK: - Private CGS bindings (loaded dynamically; fall back gracefully if removed)

// Written once at load, only read afterwards.
nonisolated(unsafe) private let _cgsHandle: UnsafeMutableRawPointer? =
    dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics",
           RTLD_LAZY | RTLD_NOLOAD)

private typealias _CGSMainConnFn   = @convention(c) () -> Int32
private typealias _CGSGetHKValFn   = @convention(c) (Int32, Int32, UnsafeMutablePointer<UInt16>, UnsafeMutablePointer<UInt32>) -> OSStatus
private typealias _CGSIsHKEnabFn   = @convention(c) (Int32, Int32) -> Bool

private let _cgsMainConnFn: _CGSMainConnFn? = _cgsHandle
    .flatMap { dlsym($0, "CGSMainConnectionID") }
    .map { unsafeBitCast($0, to: _CGSMainConnFn.self) }

private let _cgsGetHKValFn: _CGSGetHKValFn? = _cgsHandle
    .flatMap { dlsym($0, "CGSGetSymbolicHotKeyValue") }
    .map { unsafeBitCast($0, to: _CGSGetHKValFn.self) }

private let _cgsIsHKEnabFn: _CGSIsHKEnabFn? = _cgsHandle
    .flatMap { dlsym($0, "CGSIsSymbolicHotKeyEnabled") }
    .map { unsafeBitCast($0, to: _CGSIsHKEnabFn.self) }

// MARK: -

/// Reads macOS system-wide shortcuts and returns them as a `MenuSection` ready to append to
/// the popup. macOS 15 and earlier: from the Window Server (private CGS calls). macOS 26 and
/// later: the bundled tables with `com.apple.symbolichotkeys.plist`'s overrides, until a public
/// source exists (PC-005, decided 2026-11-29); the CGS path stays capped at 15.
enum SystemShortcutsProvider {

    // MARK: - Public API

    /// Loads system shortcuts and user-defined application shortcuts.
    /// Queries the Window Server on macOS 15 and earlier; otherwise, or when the private CGS
    /// symbols are missing, the bundled tables with the plist's overrides.
    /// Returns `nil` when no displayable shortcuts can be resolved.
    static func load() -> MenuSection? {
        if let resolved = loadViaCGS() {
            return buildSection(resolved: resolved)
        }

        let plistURL = FileManager.default
            .homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/com.apple.symbolichotkeys.plist")

        guard let data = try? Data(contentsOf: plistURL),
              let top = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                  as? [String: Any],
              let hotkeys = top["AppleSymbolicHotKeys"] as? [String: Any]
        else {
            // Plist unreadable: fall back to all bundled defaults.
            return buildSection(resolved: allEnabledDefaults())
        }

        var resolved: [Int: (keys: String, isDisabled: Bool)] = [:]

        // 1. Seed from bundled defaults — enabled items at their macOS-default state.
        for (id, params) in Self.enabledByDefault {
            if let keys = formatParameters(params) { resolved[id] = (keys, false) }
        }
        // Seed disabled-by-default items.
        for (id, params) in Self.disabledByDefault {
            if let keys = formatParameters(params) { resolved[id] = (keys, true) }
        }

        // 2. Apply plist overrides.
        for (key, rawEntry) in hotkeys {
            guard let id = Int(key),
                  let entry = rawEntry as? [String: Any],
                  let enabled = entry["enabled"] as? Bool
            else { continue }

            let plParams: [Int]? = {
                guard let value = entry["value"] as? [String: Any],
                      let p = value["parameters"] as? [Any],
                      p.count >= 3,
                      let k0 = p[0] as? Int, let k1 = p[1] as? Int, let k2 = p[2] as? Int
                else { return nil }
                // Treat obviously-invalid sentinel values (65535 for ALL three) as absent.
                return (k0 == 65535 && k1 == 65535) ? nil : [k0, k1, k2]
            }()

            if enabled {
                // Plist enabled: override with plist params when present.
                if let p = plParams, let keys = formatParameters(p) {
                    resolved[id] = (keys, false)
                }
                // If no valid plist params, keep existing bundled default (already seeded).
            } else {
                // Plist disabled: prefer plist params; fall back to bundled default params.
                let params = plParams
                    ?? Self.enabledByDefault[id]
                    ?? Self.disabledByDefault[id]
                if let params, let keys = formatParameters(params) {
                    resolved[id] = (keys, true)
                }
            }
        }

        return buildSection(resolved: resolved)
    }

    // MARK: - Section builder

    private static func buildSection(resolved: [Int: (keys: String, isDisabled: Bool)]) -> MenuSection? {
        var groups: [ShortcutGroup] = [ShortcutGroup(title: nil, shortcuts: [])]

        for (groupName, ids) in Self.groupOrder {
            let shortcuts = ids.compactMap { id -> Shortcut? in
                guard let (keys, isDisabled) = resolved[id],
                      let name = Self.actionNames[id] else { return nil }
                return Shortcut(title: name, keys: keys, isDisabled: isDisabled)
            }
            guard !shortcuts.isEmpty else { continue }
            groups.append(ShortcutGroup(title: groupName, shortcuts: shortcuts))
        }

        if let appGroup = loadAppShortcuts() {
            groups.append(appGroup)
        }

        guard groups.count > 1 else { return nil }
        return MenuSection(title: String(localized: "System"), groups: groups)
    }

    /// Fallback: all bundled defaults in their default enabled/disabled state, no plist overrides.
    private static func allEnabledDefaults() -> [Int: (keys: String, isDisabled: Bool)] {
        var result: [Int: (keys: String, isDisabled: Bool)] = [:]
        for (id, params) in enabledByDefault {
            if let keys = formatParameters(params) { result[id] = (keys, false) }
        }
        for (id, params) in disabledByDefault {
            if let keys = formatParameters(params) { result[id] = (keys, true) }
        }
        return result
    }

    // MARK: - Application shortcuts (NSUserKeyEquivalents)

    /// Reads `NSUserKeyEquivalents` from `~/.GlobalPreferences.plist` and returns
    /// a `ShortcutGroup` for "All Applications" shortcuts, or `nil` if none exist.
    static let appShortcutsGroupTitle = "All Applications"

    private static func loadAppShortcuts() -> ShortcutGroup? {
        let url = FileManager.default
            .homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/.GlobalPreferences.plist")

        guard let data = try? Data(contentsOf: url),
              let top = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                  as? [String: Any],
              let equivs = top["NSUserKeyEquivalents"] as? [String: String],
              !equivs.isEmpty
        else { return nil }

        let shortcuts = equivs.compactMap { rawTitle, value -> Shortcut? in
            guard let keys = formatUserKeyEquivalent(value) else { return nil }
            let title = displayTitle(forUserKeyEquivalentKey: rawTitle)
            guard !title.isEmpty else { return nil }
            return Shortcut(title: title, keys: keys)
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }

        return shortcuts.isEmpty ? nil : ShortcutGroup(title: appShortcutsGroupTitle, shortcuts: shortcuts)
    }

    /// Converts an `NSUserKeyEquivalents` key into a display title. Menu-path keys
    /// are stored as `"\u{1b}File\u{1b}Save"`; splitting must happen before
    /// sanitizing, which strips the ESC separators. Returns `"File › Save"`.
    static func displayTitle(forUserKeyEquivalentKey raw: String) -> String {
        guard raw.hasPrefix("\u{1b}") else { return ScrapedStringPolicy.sanitize(raw) }
        return raw.split(separator: "\u{1b}")
            .map { ScrapedStringPolicy.sanitize(String($0)) }
            .filter { !$0.isEmpty }
            .joined(separator: " › ")
    }

    /// Converts an `NSUserKeyEquivalents` value string (e.g. `"@$/"`) into a
    /// display string (e.g. `"⇧⌘/"`). Returns `nil` for empty or unparseable strings.
    static func formatUserKeyEquivalent(_ value: String) -> String? {
        guard !value.isEmpty else { return nil }
        var ctrl = false, opt = false, shift = false, cmd = false
        var remaining = value[...]

        // Consume modifier prefix characters; stop at the first non-modifier.
        // "#" flags "numeric keypad" — it doesn't map to a displayed modifier glyph,
        // it only affects which key constant macOS reports for the same physical key.
        while let ch = remaining.first, "^~$@#".contains(ch) {
            switch ch {
            case "^": ctrl  = true
            case "~": opt   = true
            case "$": shift = true
            case "#": break
            default:  cmd   = true  // "@"
            }
            remaining = remaining.dropFirst()
        }

        guard let keyCh = remaining.first else { return nil }
        let keyDisplay: String
        switch keyCh {
        case "\t":       keyDisplay = "⇥"
        case "\r", "\n": keyDisplay = "↩"
        case "\u{1b}":   keyDisplay = "⎋"
        case "\u{08}", "\u{7f}": keyDisplay = "⌫"
        case " ":        keyDisplay = "Space"
        case "\u{f700}": keyDisplay = "↑"
        case "\u{f701}": keyDisplay = "↓"
        case "\u{f702}": keyDisplay = "←"
        case "\u{f703}": keyDisplay = "→"
        case "\u{f728}": keyDisplay = "⌦"
        case "\u{f704}": keyDisplay = "F1"
        case "\u{f705}": keyDisplay = "F2"
        case "\u{f706}": keyDisplay = "F3"
        case "\u{f707}": keyDisplay = "F4"
        case "\u{f708}": keyDisplay = "F5"
        case "\u{f709}": keyDisplay = "F6"
        case "\u{f70a}": keyDisplay = "F7"
        case "\u{f70b}": keyDisplay = "F8"
        case "\u{f70c}": keyDisplay = "F9"
        case "\u{f70d}": keyDisplay = "F10"
        case "\u{f70e}": keyDisplay = "F11"
        case "\u{f70f}": keyDisplay = "F12"
        default:         keyDisplay = String(keyCh).uppercased()
        }

        var result = ""
        if ctrl  { result += "⌃" }
        if opt   { result += "⌥" }
        if shift { result += "⇧" }
        if cmd   { result += "⌘" }
        result += keyDisplay
        return result
    }

    // MARK: - CGS live loader

    /// Queries the Window Server for each known symbolic hotkey ID and builds
    /// the `resolved` dictionary. Returns `nil` when any CGS symbol is absent.
    private static func loadViaCGS() -> [Int: (keys: String, isDisabled: Bool)]? {
        // Cap to macOS versions whose CGS function signatures have been verified.
        // On untested future OS versions fall back to the plist parser rather than
        // risking undefined behaviour from a silent signature change.
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion <= 15 else {
            return nil
        }
        guard let mainConnFn = _cgsMainConnFn,
              let getValFn   = _cgsGetHKValFn,
              let isEnabFn   = _cgsIsHKEnabFn
        else { return nil }

        let cid = mainConnFn()
        var resolved: [Int: (keys: String, isDisabled: Bool)] = [:]
        let allIDs = Set(enabledByDefault.keys).union(disabledByDefault.keys)

        for id in allIDs {
            var keyCode: UInt16 = 0
            var carbonMods: UInt32 = 0
            let status = getValFn(cid, Int32(id), &keyCode, &carbonMods)
            guard status == noErr, keyCode != 0xFFFF else { continue }

            let axMods = axModifiers(fromCarbonFlags: carbonMods)
            guard let keys = ShortcutFormatter.format(
                cmdChar: nil,
                virtualKey: Int(keyCode),
                glyph: nil,
                modifiers: axMods
            ) else { continue }

            resolved[id] = (keys, !isEnabFn(cid, Int32(id)))
        }

        return resolved.isEmpty ? nil : resolved
    }

    // MARK: - Parameter formatter

    /// Converts a `[keyChar, virtualKey, nsFlags]` triple into a display string.
    private static func formatParameters(_ params: [Int]) -> String? {
        guard params.count >= 3 else { return nil }
        let (keyChar, virtualKey, nsFlags) = (params[0], params[1], params[2])
        let cmdChar: String? = (keyChar >= 0x20 && keyChar <= 0x7E)
            ? UnicodeScalar(keyChar).map { String($0) } : nil
        return ShortcutFormatter.format(
            cmdChar: cmdChar,
            virtualKey: virtualKey,
            glyph: nil,
            modifiers: axModifiers(from: nsFlags)
        )
    }

    /// Converts NSEvent modifier flags to the AX modifier bit format used by
    /// `ShortcutFormatter` (shift=1, option=2, control=4, no-cmd=8).
    private static func axModifiers(from nsFlags: Int) -> Int {
        var ax = 0
        if nsFlags & 0x20000  != 0 { ax |= 1 }   // shift
        if nsFlags & 0x80000  != 0 { ax |= 2 }   // option
        if nsFlags & 0x40000  != 0 { ax |= 4 }   // control
        if nsFlags & 0x100000 == 0 { ax |= 8 }   // no-command
        return ax
    }

    /// Converts Carbon modifier flags (cmdKey=0x0100, shiftKey=0x0200, optionKey=0x0800,
    /// controlKey=0x1000) to the AX modifier bit format used by `ShortcutFormatter`.
    private static func axModifiers(fromCarbonFlags c: UInt32) -> Int {
        var ax = 0
        if c & 0x0200 != 0 { ax |= 1 }   // shiftKey
        if c & 0x0800 != 0 { ax |= 2 }   // optionKey
        if c & 0x1000 != 0 { ax |= 4 }   // controlKey
        if c & 0x0100 == 0 { ax |= 8 }   // no cmdKey
        return ax
    }

    // MARK: - Bundled defaults

    /// Shortcut parameters `[keyChar, virtualKey, nsFlags]` for IDs that are
    /// **enabled** in a default macOS installation. Not present in the plist
    /// unless the user overrides or disables them.
    private static let enabledByDefault: [Int: [Int]] = [
        // Spotlight
        64: [32, 49, 1048576],      // ⌘Space
        65: [32, 49, 1572864],      // ⌥⌘Space
        // Screenshots — on by default; plist entry means user disabled them
        28: [51, 20, 1179648],      // ⇧⌘3
        29: [51, 20, 1441792],      // ⌃⇧⌘3
        30: [52, 21, 1179648],      // ⇧⌘4
        31: [52, 21, 1441792],      // ⌃⇧⌘4
        184: [53, 23, 1179648],     // ⇧⌘5
        // Mission Control
        32: [65535, 126, 262144],   // ⌃↑
        33: [65535, 125, 262144],   // ⌃↓
        36: [65535, 103, 0],        // F11 (Show Desktop)
        // Keyboard navigation (⌃F2–F8, ⌘`)
        7:  [65535, 120, 262144],   // ⌃F2
        8:  [65535, 99,  262144],   // ⌃F3
        9:  [65535, 118, 262144],   // ⌃F4
        10: [65535, 96,  262144],   // ⌃F5
        11: [65535, 97,  262144],   // ⌃F6
        27: [96,    50,  1048576],  // ⌘`
        57: [65535, 100, 262144],   // ⌃F8
        // Accessibility
        59: [65535, 96,  1048576],  // ⌘F5 (VoiceOver)
    ]

    /// Parameters for IDs that are **disabled** by default; plist entry with
    /// valid params means the user customised (and/or re-enabled) them.
    private static let disabledByDefault: [Int: [Int]] = [
        // Input Sources
        60: [32, 49, 262144],       // ⌃Space
        61: [32, 49, 786432],       // ⌃⌥Space
        // Spaces (Switch to Space 1–10; IDs 118–127 from DefaultSpacesShortcuts.xml)
        118: [49, 18, 262144],      // ⌃1
        119: [50, 19, 262144],      // ⌃2
        120: [51, 20, 262144],      // ⌃3
        121: [52, 21, 262144],      // ⌃4
        122: [53, 23, 262144],      // ⌃5
        123: [54, 22, 262144],      // ⌃6
        124: [55, 26, 262144],      // ⌃7
        125: [56, 28, 262144],      // ⌃8
        126: [57, 25, 262144],      // ⌃9
        127: [48, 29, 262144],      // ⌃0
    ]

    // MARK: - Display tables

    private static let actionNames: [Int: String] = [
        // Spotlight
        64:  String(localized: "Show Spotlight Search"),
        65:  String(localized: "Show Finder Search Window"),
        // Screenshots
        28:  String(localized: "Save Picture of Entire Screen"),
        29:  String(localized: "Copy Picture of Entire Screen"),
        30:  String(localized: "Save Picture of Selected Area"),
        31:  String(localized: "Copy Picture of Selected Area"),
        184: String(localized: "Screenshot and Recording Options"),
        // Mission Control
        32:  String(localized: "Mission Control"),
        33:  String(localized: "Application Windows"),
        36:  String(localized: "Show Desktop"),
        // Keyboard Navigation
        7:   String(localized: "Move Focus to Menu Bar"),
        8:   String(localized: "Move Focus to Dock"),
        9:   String(localized: "Move Focus to Active Window"),
        10:  String(localized: "Move Focus to Window Toolbar"),
        11:  String(localized: "Move Focus to Floating Window"),
        27:  String(localized: "Move Focus to Next Window"),
        57:  String(localized: "Move Focus to Status Menus"),
        // Input Sources
        60:  String(localized: "Select Previous Input Source"),
        61:  String(localized: "Select Next Input Source"),
        // Accessibility
        59:  String(localized: "Turn VoiceOver On/Off"),
        // Spaces
        118: String(localized: "Switch to Space 1"),
        119: String(localized: "Switch to Space 2"),
        120: String(localized: "Switch to Space 3"),
        121: String(localized: "Switch to Space 4"),
        122: String(localized: "Switch to Space 5"),
        123: String(localized: "Switch to Space 6"),
        124: String(localized: "Switch to Space 7"),
        125: String(localized: "Switch to Space 8"),
        126: String(localized: "Switch to Space 9"),
        127: String(localized: "Switch to Space 10"),
    ]

    private static let groupOrder: [(String, [Int])] = [
        (String(localized: "Spotlight"),           [64, 65]),
        (String(localized: "Screenshots"),          [28, 29, 30, 31, 184]),
        (String(localized: "Mission Control"),      [32, 33, 36]),
        (String(localized: "Keyboard Navigation"),  [7, 8, 9, 10, 11, 27, 57]),
        (String(localized: "Input Sources"),        [60, 61]),
        (String(localized: "Accessibility"),        [59]),
        (String(localized: "Spaces"),               [118, 119, 120, 121, 122, 123, 124, 125, 126, 127]),
    ]
}
