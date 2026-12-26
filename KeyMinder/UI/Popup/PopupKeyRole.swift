// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

/// What a key press means in the popup, before the filter field sees it.
enum PopupKeyRole: Equatable {
    case escape
    /// Moves the selection, or the focused button of the disambiguation overlay.
    case move(backwards: Bool)
    /// Runs the selection or the first match.
    case run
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
        case 36 where modifiers.isEmpty, 76 where modifiers.isEmpty: self = .run
        default: self = .other
        }
    }
}
