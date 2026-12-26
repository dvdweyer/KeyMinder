// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

/// What a key press means in the popup, before the filter field sees it.
enum PopupKeyRole: Equatable {
    case escape
    /// Moves the selection, or the focused button of the disambiguation overlay.
    case move(backwards: Bool)
    /// Moves the selection to the column on that side, or the cursor in the filter text.
    case moveColumn(right: Bool)
    /// Runs the selection or the first match.
    case run
    /// Opens the action list of the selected row; without one, Space is text for the filter.
    case actions
    /// Anything else: one of the app's own shortcuts, or text for the filter.
    case other

    /// Return and Tab with other modifiers can be shortcuts of the app, such as ⌘↩ or ⌃⇥.
    init(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags) {
        let modifiers = modifierFlags.intersection([.command, .control, .option, .shift])
        switch keyCode {
        case 53: self = .escape
        case 48 where modifiers.isEmpty || modifiers == .shift: self = .move(backwards: modifiers == .shift)
        case 125 where modifiers.isEmpty: self = .move(backwards: false)
        case 126 where modifiers.isEmpty: self = .move(backwards: true)
        case 123 where modifiers.isEmpty: self = .moveColumn(right: false)
        case 124 where modifiers.isEmpty: self = .moveColumn(right: true)
        case 36 where modifiers.isEmpty, 76 where modifiers.isEmpty: self = .run
        case 49 where modifiers.isEmpty: self = .actions
        default: self = .other
        }
    }
}
