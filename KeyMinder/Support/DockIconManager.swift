// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

/// Tracks how many "dock-visible" windows (Settings, About) are open and
/// switches the activation policy accordingly: .regular while any are open
/// (so a Dock icon and app menu appear), .accessory when all are closed.
/// With "Hide from Dock and menu bar" in effect it stays .accessory.
@MainActor
final class DockIconManager {
    static let shared = DockIconManager()
    private var openCount = 0

    func windowOpened() {
        openCount += 1
        if openCount == 1 { refresh() }
    }

    func windowClosed() {
        openCount = max(0, openCount - 1)
        if openCount == 0 { refresh() }
    }

    /// Hiding never drops to .accessory while a window is open: that deactivates the
    /// app and sends the window behind others. The Dock icon goes when the last one closes.
    func refresh() {
        if openCount == 0 {
            if NSApp.activationPolicy() != .accessory { NSApp.setActivationPolicy(.accessory) }
        } else if !UserDefaults.standard.isHiddenFromDockAndMenuBar,
                  NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
            UserDefaults.standard.appIconVariant.apply()
        }
    }
}
