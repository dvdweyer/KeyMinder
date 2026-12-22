// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// "Hide from Dock and menu bar": the stored preference only takes effect while the
/// popup can still be opened without the menu-bar icon, i.e. a global hotkey is set
/// or the double-tap trigger is on. Removing the last trigger brings the icon back.
extension UserDefaults {
    private static let hideFromDockAndMenuBarKey = "hideFromDockAndMenuBar"

    var hideFromDockAndMenuBar: Bool {
        get { bool(forKey: Self.hideFromDockAndMenuBarKey) }
        set { set(newValue, forKey: Self.hideFromDockAndMenuBarKey) }
    }

    @MainActor var hasPopupTrigger: Bool {
        doubleTapEnabled || (globalHotkey != nil && !HotkeyManager.shared.registrationFailed)
    }

    @MainActor var isHiddenFromDockAndMenuBar: Bool { hideFromDockAndMenuBar && hasPopupTrigger }
}

extension Notification.Name {
    /// Posted when the hide preference or a trigger changes; observers re-read
    /// `UserDefaults.standard.isHiddenFromDockAndMenuBar`.
    static let appVisibilityChanged = Notification.Name("org.afaik.KeyMinder.appVisibilityChanged")
}
