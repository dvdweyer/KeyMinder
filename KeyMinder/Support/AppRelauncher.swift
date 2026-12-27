// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import os

/// Offers to relaunch an app after KeyMinder changed its shortcuts: running apps
/// read `NSUserKeyEquivalents` only at launch.
@MainActor
enum AppRelauncher {

    static func relaunchKeyMinder() throws {
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = [
            "-c", """
            remaining=600
            while kill -0 "$1" 2>/dev/null; do
                [ "$remaining" -gt 0 ] || exit 1
                remaining=$((remaining - 1))
                sleep 0.1
            done
            exec /usr/bin/open "$2"
            """,
            "sh", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath,
        ]
        // /bin/sh would import functions named kill or sleep from an inherited environment.
        helper.environment = ["PATH": "/usr/bin:/bin"]
        try helper.run()
        NSApp.terminate(nil)
    }

    static func offerRelaunch(pid: pid_t, bundleID: String, appName: String) {
        guard let app = NSRunningApplication(processIdentifier: pid), app.bundleIdentifier == bundleID,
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
            // Only needed when another copy still runs. Finder refuses to open this way.
            config.createsNewApplicationInstance = app.bundleIdentifier.map { bundleID in
                NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                    .contains { $0.processIdentifier != app.processIdentifier && !$0.isTerminated }
            } ?? false
            NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
                if let error {
                    Logger.integration.error("Relaunch failed: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }
}
