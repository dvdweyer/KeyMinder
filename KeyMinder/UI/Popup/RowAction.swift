// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// How a row's shortcut can be changed: in KeyMinder, or handed to CustomShortcuts where
/// native editing is off, impossible, or still needs Full Disk Access.
struct RowEditing {
    let native: NativeShortcutEditor?
    let canCustomize: Bool

    init(_ shortcut: Shortcut, editor: NativeShortcutEditor?, hasCustomShortcuts: Bool) {
        let editable = CustomShortcutsBridge.canEdit(shortcut)
        native = editable && UserKeyEquivalent.menuPathKey(for: shortcut) != nil ? editor : nil
        canCustomize = hasCustomShortcuts && editable && native?.needsFullDiskAccess != false
    }
}

/// One entry of the action list that Space opens for the selected row.
enum RowAction: Hashable {
    case run
    case toggleFavourite(isFavourite: Bool)
    case copy
    case hide(inApp: String)
    case hideInAllApps
    case setShortcut(hasShortcut: Bool)
    case restoreDefault
    case customize
    case export
    case settings
    case cancel

    /// The actions that apply to `shortcut`. `appName` is `nil` for an app without a bundle
    /// ID, which can't have rules of its own.
    static func list(for shortcut: Shortcut, appName: String?, isFavourite: Bool, canHide: Bool,
                     editing: RowEditing) -> [RowAction] {
        var actions: [RowAction] = []
        if shortcut.axElement != nil { actions.append(.run) }
        actions.append(.toggleFavourite(isFavourite: isFavourite))
        if !shortcut.keys.isEmpty { actions.append(.copy) }
        if canHide {
            if let appName { actions.append(.hide(inApp: appName)) }
            actions.append(.hideInAllApps)
        }
        if let editor = editing.native {
            actions.append(.setShortcut(hasShortcut: !shortcut.keys.isEmpty))
            if editor.isCustomized(shortcut) { actions.append(.restoreDefault) }
        }
        if editing.canCustomize { actions.append(.customize) }
        return actions + [.export, .settings, .cancel]
    }

    var title: String {
        switch self {
        case .run: String(localized: "Run")
        case .toggleFavourite(true): String(localized: "Remove from favourites")
        case .toggleFavourite(false): String(localized: "Add to favourites")
        case .copy: String(localized: "Copy Shortcut")
        case .hide(let app): String(localized: "Hide Command in \(app)")
        case .hideInAllApps: String(localized: "Hide Command in All Apps")
        case .setShortcut(true): String(localized: "Change Shortcut…")
        case .setShortcut(false): String(localized: "Set Shortcut…")
        case .restoreDefault: String(localized: "Restore Default Shortcut")
        case .customize: String(localized: "Change Shortcut in CustomShortcuts…")
        case .export: String(localized: "Export shortcuts")
        case .settings: String(localized: "Settings…")
        case .cancel: String(localized: "Cancel")
        }
    }

    var systemImage: String {
        switch self {
        case .run: "arrow.right.circle"
        case .toggleFavourite(let isFavourite): isFavourite ? "star.slash" : "star"
        case .copy: "doc.on.doc"
        case .hide, .hideInAllApps: "eye.slash"
        case .setShortcut, .customize: "keyboard"
        case .restoreDefault: "arrow.uturn.backward"
        case .export: "square.and.arrow.up"
        case .settings: "gearshape"
        case .cancel: "xmark"
        }
    }
}

/// The open action list.
struct RowActionList {
    let shortcut: Shortcut
    let actions: [RowAction]
    private(set) var focusedIndex = 0

    var focused: RowAction { actions[focusedIndex] }

    init(shortcut: Shortcut, actions: [RowAction]) {
        self.shortcut = shortcut
        self.actions = actions
    }

    mutating func moveFocus(backwards: Bool) {
        focusedIndex = (focusedIndex + (backwards ? actions.count - 1 : 1)) % actions.count
    }
}
