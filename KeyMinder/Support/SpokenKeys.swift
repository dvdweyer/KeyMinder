// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Turns shortcut glyphs into localized key names for VoiceOver.
func spokenKeys(
    _ keys: String,
    localize: (String) -> String = { String(localized: String.LocalizationValue($0)) }
) -> String {
    let map: [Character: String] = [
        // Modifiers
        "⌘": "Command", "⇧": "Shift", "⌥": "Option", "⌃": "Control", "🌐": "Globe",
        "🎤": "Dictation",
        // Special keys
        "↩": "Return",    "⎋": "Escape", "⌫": "Delete",     "⇥": "Tab",
        "↑": "Up Arrow",  "↓": "Down Arrow",
        "←": "Left Arrow", "→": "Right Arrow",
        "⌦": "Forward Delete", "⌅": "Keypad Enter", "⇞": "Page Up", "⇟": "Page Down",
        "↖": "Home", "↘": "End", "⌧": "Clear", "⇪": "Caps Lock", "⇤": "Back Tab",
    ]

    var tokens: [String] = []
    var remaining = keys[...]

    while let ch = remaining.first {
        // "Space" is output as the 5-char word by ShortcutFormatter; match it
        // as a unit before falling through to single-character processing.
        if remaining.hasPrefix("Space") {
            tokens.append(localize("Space"))
            remaining = remaining.dropFirst(5)
            continue
        }
        remaining = remaining.dropFirst()

        if let spoken = map[ch] {
            tokens.append(localize(spoken))
        } else if ch == "F", remaining.first?.isNumber == true {
            // Fn key: "F" + one or two digit characters → keep as unit.
            var fn = String(ch)
            while let d = remaining.first, d.isNumber {
                fn.append(d)
                remaining = remaining.dropFirst()
            }
            tokens.append(fn)
        } else {
            let uppercase = String(ch).uppercased()
            tokens.append(uppercase.count == 1 ? uppercase : String(ch))
        }
    }

    return tokens.joined(separator: " ")
}
