// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit

/// Has VoiceOver speak `message`. Does nothing audible without a screen reader.
@MainActor
func announce(_ message: String, in window: NSWindow? = nil, priority: NSAccessibilityPriorityLevel = .high) {
    let element: Any = window ?? NSApp.keyWindow ?? NSApp as Any
    NSAccessibility.post(element: element, notification: .announcementRequested, userInfo: [
        .announcement: message,
        .priority: priority.rawValue,
    ])
}
