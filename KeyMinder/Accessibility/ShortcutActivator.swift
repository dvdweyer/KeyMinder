// SPDX-License-Identifier: GPL-3.0-or-later
import ApplicationServices
import os

/// Activates a scraped menu-item shortcut by performing the AX press action
/// on its stored element reference.
enum ShortcutActivator {

    static func canActivate(_ shortcut: Shortcut, expectedPID: pid_t) -> Bool {
        guard let element = verifiedElement(for: shortcut, expectedPID: expectedPID) else { return false }
        var enabled: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXEnabledAttribute as CFString, &enabled) == .success,
           let enabled = enabled as? Bool {
            return enabled
        }
        return true
    }

    /// Tells the target app to execute `shortcut`'s menu item.
    ///
    /// Returns `true` on success. The common failure case is a stale element
    /// (the target app rebuilt its menu after the scrape), which is rare in
    /// practice because most apps keep their `NSMenu` objects alive indefinitely.
    ///
    /// The caller checks the live enabled state before dismissing the popup.
    /// Re-read the title for diagnostics and verify the element's process before pressing.
    @discardableResult
    static func activate(_ shortcut: Shortcut, expectedPID: pid_t) -> Bool {
        guard let element = verifiedElement(for: shortcut, expectedPID: expectedPID) else { return false }

        // Re-read the live title and log if it no longer matches what the popup showed.
        // shortcut.title was sanitized at the scrape boundary (MenuScraper.titleString),
        // so the raw live AX string must be sanitized the same way before comparing —
        // otherwise any title altered by sanitization (over 256 graphemes, bidi marks,
        // control chars, non-NFC) would log a spurious mismatch on every activation.
        var titleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &titleRef) == .success,
           let liveTitle = titleRef as? String,
           ScrapedStringPolicy.sanitize(liveTitle) != shortcut.title {
            Logger.accessibility.error(
                "Title mismatch at press: displayed '\(shortcut.title, privacy: .private)' but live element is '\(liveTitle, privacy: .private)'"
            )
        }

        let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
        if result == .cannotComplete {
            Logger.accessibility.info("AX press did not complete before the messaging timeout")
        } else if result != .success {
            Logger.accessibility.error("AX press failed for '\(shortcut.title, privacy: .private)'")
        }
        return result == .success
    }

    private static func verifiedElement(for shortcut: Shortcut, expectedPID: pid_t) -> AXUIElement? {
        guard let element = shortcut.axElement else { return nil }
        guard element.belongs(to: expectedPID) else {
            Logger.accessibility.error("Refusing to press a menu item outside the target process")
            return nil
        }
        return element
    }
}

extension AXUIElement {
    func belongs(to expectedPID: pid_t) -> Bool {
        var pid: pid_t = 0
        return AXUIElementGetPid(self, &pid) == .success && pid == expectedPID
    }
}
