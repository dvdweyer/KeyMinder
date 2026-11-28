// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import os

/// Offers to relaunch an app after KeyMinder changed its shortcuts: running apps
/// read `NSUserKeyEquivalents` only at launch.
@MainActor
enum AppRelauncher {

    static func offerRelaunch(bundleID: String, appName: String) {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
              let url = app.bundleURL else { return }
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = String(localized: "Relaunch \(appName)?")
        alert.informativeText = String(localized: "The new shortcut takes effect when \(appName) starts again. \(appName) may ask you to save open documents first.")
        alert.addButton(withTitle: String(localized: "Relaunch Now"))
        alert.addButton(withTitle: String(localized: "Later"))
        guard alert.runModal() == .alertFirstButtonReturn else {
            app.activate()
            return
        }
        relaunch(app, url: url)
    }

    /// Asks the app to quit like ⌘Q, so it can prompt for unsaved work. Reopens it
    /// only if it really quit within 60 s; a cancelled quit leaves it alone.
    private static func relaunch(_ app: NSRunningApplication, url: URL) {
        guard app.terminate() else {
            Logger.integration.info("Relaunch: terminate request was refused")
            return
        }
        Task { @MainActor in
            for _ in 0..<600 where !app.isTerminated {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard app.isTerminated else {
                Logger.integration.info("Relaunch: app did not quit, not reopening")
                return
            }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
                if let error {
                    Logger.integration.error("Relaunch failed: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }
}
