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
    /// Modifier glyphs held right now, shown in the key column.
    var preview: String = ""
    var note: Note = .prompt
    /// The value a conflict warning is waiting to have confirmed.
    var pendingValue: String? = nil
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
        customizedKeys.contains(UserKeyEquivalent.menuPathKey(parents: shortcut.parents, title: shortcut.title))
    }
}
