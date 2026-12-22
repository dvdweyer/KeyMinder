// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

/// Full Disk Access, which native shortcut editing needs for sandboxed apps: their
/// preferences live in their TCC-protected container. Opt-in; apps can't request it,
/// so the user adds KeyMinder in System Settings › Privacy & Security.
enum FullDiskAccess {
    enum Status { case granted, denied, unknown }

    /// Folders macOS guards without prompting: listing one fails with EPERM unless
    /// Full Disk Access is granted. Not `TCC.db`, which macOS 27 moved out of FDA's reach.
    private static let probes = ["Library/Safari", "Library/Mail", "Library/Messages"]

    static var status: Status {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var sawDenial = false
        for path in probes {
            let url = home.appendingPathComponent(path, isDirectory: true)
            do {
                _ = try FileManager.default.contentsOfDirectory(atPath: url.path)
                return .granted
            } catch let error as CocoaError where error.code == .fileReadNoPermission {
                sawDenial = true
            } catch {
                // Missing folder: says nothing either way.
            }
        }
        return sawDenial ? .denied : .unknown
    }

    static var isGranted: Bool { status == .granted }

    /// macOS 27.3 first offers access to single folders, which isn't enough here.
    static var folderChoiceHint: String? {
        guard ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)) else { return nil }
        return String(localized: "When macOS suggests choosing folders, click “Bypass System Protections” instead.")
    }

    /// On macOS 27.3 this opens Privacy & Security; no link leads to the list itself.
    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Explains why and opens the Full Disk Access pane on request.
    @MainActor
    static func explain(appName: String) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = String(localized: "Allow Full Disk Access?")
        alert.informativeText = String(localized: "\(appName) is sandboxed, so its shortcuts are stored in a protected folder. To change them, add KeyMinder under Full Disk Access in System Settings › Privacy & Security, then quit and reopen KeyMinder when asked. KeyMinder only uses this access to write the shortcuts you set.")
            + (folderChoiceHint.map { "\n\n" + $0 } ?? "")
        alert.addButton(withTitle: String(localized: "Open System Settings"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        if alert.runModal() == .alertFirstButtonReturn { openSettings() }
    }
}
