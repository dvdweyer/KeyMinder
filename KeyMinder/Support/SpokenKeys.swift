// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

private let spokenKeyNames: [Character: String] = [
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

/// What VoiceOver says for a popup row, so that it speaks "New, Shift Command N"
/// instead of the raw glyphs.
func shortcutAccessibilityLabel(_ shortcut: Shortcut, conflictHelp: String?) -> String {
    let state = shortcut.isDisabled ? String(localized: "deactivated") : ""
    let parts = [shortcut.title, spokenKeys(shortcut.keys), state, conflictHelp ?? ""]
    return parts.filter { !$0.isEmpty }.joined(separator: ", ")
}

/// Makes a visible sentence speakable: key glyphs become names, " · " a sentence break.
func spokenText(
    _ text: String,
    localize: (String) -> String = { String(localized: String.LocalizationValue($0)) }
) -> String {
    text.replacingOccurrences(of: " · ", with: ". ")
        .reduce(into: "") { $0 += spokenKeyNames[$1].map(localize) ?? String($1) }
}

/// Turns shortcut glyphs into localized key names for VoiceOver.
func spokenKeys(
    _ keys: String,
    localize: (String) -> String = { String(localized: String.LocalizationValue($0)) }
) -> String {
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

        if let spoken = spokenKeyNames[ch] {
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
