// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

/// Encodes recorded key presses into `NSUserKeyEquivalents` values, the format
/// System Settings › Keyboard › App Shortcuts writes (`"@$k"` = ⇧⌘K).
///
/// Pure, so it can be unit-tested. The inverse lives in
/// `SystemShortcutsProvider.formatUserKeyEquivalent(_:)`.
enum UserKeyEquivalent {
    static let modifierMarkers: Set<Character> = ["^", "~", "$", "@", "#"]

    /// What a key press means while a row is recording.
    enum RecorderAction: Equatable {
        /// Esc without modifiers: stop recording, change nothing.
        case cancel
        /// ⌫ or ⌦ without modifiers: remove KeyMinder's custom shortcut.
        case clear
        /// A usable shortcut, as an `NSUserKeyEquivalents` value.
        case record(String)
        /// Not usable as a menu shortcut (no modifier, unknown key).
        case invalid
        /// AppKit interprets the key as part of the modifier prefix.
        case unsupportedKey
    }

    /// The `NSUserKeyEquivalents` key for a menu item: `"\u{1b}Format\u{1b}Font\u{1b}Bigger"`.
    /// A full path, so it only matches that one item even when titles repeat.
    static func menuPathKey(parents: [String], title: String) -> String {
        (parents + [title]).map { "\u{1b}" + $0 }.joined()
    }

    static func menuPathKey(for shortcut: Shortcut) -> String? {
        let parts = shortcut.rawMenuPath ?? shortcut.parents + [shortcut.title]
        guard parts.count > 1, parts.allSatisfy({ !$0.isEmpty && !$0.contains("\u{1b}") }),
              let title = parts.last else { return nil }
        return menuPathKey(parents: Array(parts.dropLast()), title: title)
    }

    static func action(for event: NSEvent) -> RecorderAction {
        action(keyCode: event.keyCode, modifierFlags: event.modifierFlags,
               character: ShortcutFormatter.baseCharacter(of: event))
    }

    /// Testable overload. `character` is the key's character with no modifier applied
    /// (`ShortcutFormatter.baseCharacter(of:)`, which takes the ⌘ layer on non-Latin layouts).
    static func action(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags,
                       character: String?) -> RecorderAction {
        let flags = modifierFlags.intersection([.command, .option, .control, .shift])
        if flags.isEmpty {
            if keyCode == 0x35 { return .cancel }
            if keyCode == 0x33 || keyCode == 0x75 { return .clear }
        }
        guard let value = encode(keyCode: keyCode, modifierFlags: modifierFlags, character: character) else {
            if !flags.subtracting(.shift).isEmpty, let key = character?.first, modifierMarkers.contains(key) {
                return .unsupportedKey
            }
            return .invalid
        }
        return .record(value)
    }

    /// Returns the `NSUserKeyEquivalents` value, or `nil` when the combination can't
    /// serve as a menu shortcut. ⌘, ⌃ or ⌥ is required, except for F-keys.
    static func encode(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags,
                       character: String?) -> String? {
        let isFunctionKey = functionKeyCodes[keyCode] != nil
        let hasModifier = !modifierFlags.intersection([.command, .option, .control]).isEmpty
        guard hasModifier || isFunctionKey else { return nil }

        let key: String
        var keypad = false
        if let special = specialKeys[keyCode] {
            key = special
        } else if let fKey = functionKeyCodes[keyCode] {
            key = String(UnicodeScalar(0xF704 + fKey - 1)!)
        } else if let pad = keypadKeys[keyCode] {
            key = pad
            keypad = true
        } else {
            guard let character, let scalar = character.unicodeScalars.first,
                  character.unicodeScalars.count == 1,
                  let keyCharacter = character.first, !modifierMarkers.contains(keyCharacter),
                  isUsable(scalar) else { return nil }
            key = character.lowercased()
        }

        var result = ""
        if modifierFlags.contains(.control) { result += "^" }
        if modifierFlags.contains(.option)  { result += "~" }
        if modifierFlags.contains(.shift)   { result += "$" }
        if modifierFlags.contains(.command) { result += "@" }
        if keypad { result += "#" }
        return result + key
    }

    /// Printable, and neither a control character nor in the private-use area
    /// that NSEvent uses for function keys.
    private static func isUsable(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        if v <= 0x20 || v == 0x7F || (0x80...0x9F).contains(v) { return false }
        if (0xE000...0xF8FF).contains(v) { return false }
        return true
    }

    /// Keys without a printable character, by hardware key code.
    private static let specialKeys: [UInt16: String] = [
        0x24: "\r", 0x30: "\t", 0x31: " ", 0x33: "\u{08}", 0x35: "\u{1b}",
        0x75: "\u{f728}", 0x73: "\u{f729}", 0x77: "\u{f72b}",
        0x74: "\u{f72c}", 0x79: "\u{f72d}",
        0x7E: "\u{f700}", 0x7D: "\u{f701}", 0x7B: "\u{f702}", 0x7C: "\u{f703}",
    ]

    /// F1–F20 key codes → F-number.
    private static let functionKeyCodes: [UInt16: UInt32] = [
        0x7A: 1, 0x78: 2, 0x63: 3, 0x76: 4, 0x60: 5, 0x61: 6, 0x62: 7, 0x64: 8,
        0x65: 9, 0x6D: 10, 0x67: 11, 0x6F: 12, 0x69: 13, 0x6B: 14, 0x71: 15,
        0x6A: 16, 0x40: 17, 0x4F: 18, 0x50: 19, 0x5A: 20,
    ]

    /// Numeric keypad keys; their value gets the `#` flag.
    private static let keypadKeys: [UInt16: String] = [
        0x52: "0", 0x53: "1", 0x54: "2", 0x55: "3", 0x56: "4",
        0x57: "5", 0x58: "6", 0x59: "7", 0x5B: "8", 0x5C: "9",
        0x41: ".", 0x43: "*", 0x45: "+", 0x4B: "/", 0x4E: "-", 0x51: "=",
        0x4C: "\u{03}",
    ]
}
