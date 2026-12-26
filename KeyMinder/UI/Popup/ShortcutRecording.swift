// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// State of the one popup row that is recording a new shortcut (native editing).
struct ShortcutRecording: Equatable {
    enum Note: Equatable {
        case prompt
        case needsModifier
        case unsupportedKey
        /// `keys` is already used by the command `title`; pressing it again confirms.
        case conflict(keys: String, title: String)
        case failed
    }

    let shortcutID: UUID
    /// The app already has its own entry for this command, so ⌫ restores the default.
    var isCustomized = false
    /// Modifier glyphs held right now, shown in the key column.
    var preview: String = ""
    var note: Note = .prompt
    /// The value a conflict warning is waiting to have confirmed.
    var pendingValue: String? = nil

    /// The last key press didn't record anything yet; the note says why.
    var needsAttention: Bool { note != .prompt }

    var noteText: String { text(keys: { $0 }) }

    /// `noteText` for VoiceOver, with key names in place of glyphs.
    var spokenNote: String { spokenText(text(keys: { spokenKeys($0) })) }

    private func text(keys format: (String) -> String) -> String {
        switch note {
        case .prompt:
            isCustomized ? String(localized: "Type the new shortcut · ⌫ restores the default")
                : String(localized: "Type the new shortcut · Esc cancels")
        case .needsModifier:
            String(localized: "Use ⌘, ⌃ or ⌥ with the key")
        case .unsupportedKey:
            String(localized: "This key can’t be used in an app shortcut")
        case .conflict(let keys, let title):
            String(localized: "\(format(keys)) is used by “\(title)” · press again to use it")
        case .failed:
            String(localized: "The shortcut couldn’t be saved")
        }
    }
}

/// Native shortcut editing for the app shown in the popup. `nil` on the views when
/// the feature is off or the app can't be edited (no bundle ID, unreadable signature).
struct NativeShortcutEditor {
    /// Sandboxed app without Full Disk Access: "Set Shortcut…" explains instead of recording.
    let needsFullDiskAccess: Bool
    /// `NSUserKeyEquivalents` keys the app already has.
    let customizedKeys: Set<String>
    let record: (Shortcut) -> Void
    let restoreDefault: (Shortcut) -> Void

    func isCustomized(_ shortcut: Shortcut) -> Bool {
        UserKeyEquivalent.menuPathKey(for: shortcut).map(customizedKeys.contains) ?? false
    }
}
