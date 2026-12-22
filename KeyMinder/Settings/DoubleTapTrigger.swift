// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import os
import SwiftUI

// MARK: - DoubleTapModifier

/// A modifier key that can trigger double-tap activation.
enum DoubleTapModifier: String, CaseIterable, Codable {
    case command
    case option
    case control

    var symbol: String {
        switch self {
        case .command: "⌘"
        case .option:  "⌥"
        case .control: "⌃"
        }
    }

    var label: LocalizedStringKey {
        switch self {
        case .command: "Command"
        case .option:  "Option"
        case .control: "Control"
        }
    }

    var nsFlag: NSEvent.ModifierFlags {
        switch self {
        case .command: .command
        case .option:  .option
        case .control: .control
        }
    }
}

// MARK: - DoubleTapTrigger

/// Fires `onActivate` when the user quickly presses and releases the same modifier key twice,
/// without any other key held at the same time.
///
/// Uses `NSEvent` global monitors for events sent to other apps and local ones for events
/// sent to KeyMinder's own windows. Runs on the main thread. Does not require CGEventTap and is not
/// affected by `tapDisabledByUserInput` events.
///
/// Requires the Accessibility permission that KeyMinder already holds for menu scraping.
@MainActor
final class DoubleTapTrigger {

    static let shared = DoubleTapTrigger()

    /// Called on the main thread when a qualifying double-tap is detected.
    var onActivate: (() -> Void)?

    private var flagsMonitor:   Any?
    private var interruptionMonitor: Any?
    private var localFlagsMonitor:   Any?
    private var localInterruptionMonitor: Any?

    private var prevFlags: NSEvent.ModifierFlags = []
    private var tapState:  TapState = .idle
    private var watched:   DoubleTapModifier = .command

    private enum TapState {
        case idle
        case firstDown(at: TimeInterval)
        case firstUp(at: TimeInterval)
    }

    private var tapStateName: String {
        switch tapState {
        case .idle:      return "idle"
        case .firstDown: return "firstDown"
        case .firstUp:   return "firstUp"
        }
    }

    /// Maximum duration of the first tap and interval from its release to the next press.
    private static let window: TimeInterval = 0.50

    private init() {}

    // MARK: - Public API

    /// Start (or restart) monitoring for double-taps of `modifier`.
    func start(modifier: DoubleTapModifier) {
        stop()
        watched   = modifier
        prevFlags = []
        tapState  = .idle
        installMonitors()
    }

    /// Stop monitoring.
    func stop() {
        if let m = flagsMonitor   { NSEvent.removeMonitor(m); flagsMonitor   = nil }
        if let m = interruptionMonitor { NSEvent.removeMonitor(m); interruptionMonitor = nil }
        if let m = localFlagsMonitor   { NSEvent.removeMonitor(m); localFlagsMonitor   = nil }
        if let m = localInterruptionMonitor { NSEvent.removeMonitor(m); localInterruptionMonitor = nil }
        tapState = .idle
    }

    // MARK: - Monitor installation

    private func installMonitors() {
        // NSEvent monitors run on the main thread and are never disabled by the system.
        // Global ones see events sent to other apps, local ones those sent to KeyMinder
        // (popup, wizard, Settings), so each key press reaches exactly one of them.
        flagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            MainActor.assumeIsolated { self?.handleFlags(event.modifierFlags) }
        }
        let interruptionEvents: NSEvent.EventTypeMask = [
            .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel,
        ]
        interruptionMonitor = NSEvent.addGlobalMonitorForEvents(matching: interruptionEvents) { [weak self] event in
            guard Self.shouldInterruptTap(for: event.type, momentumPhase: event.momentumPhase) else { return }
            MainActor.assumeIsolated { self?.interruptTap() }
        }
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            MainActor.assumeIsolated { self?.handleFlags(event.modifierFlags) }
            return event
        }
        localInterruptionMonitor = NSEvent.addLocalMonitorForEvents(matching: interruptionEvents) { [weak self] event in
            if Self.shouldInterruptTap(for: event.type, momentumPhase: event.momentumPhase) {
                MainActor.assumeIsolated { self?.interruptTap() }
            }
            return event
        }
        if flagsMonitor == nil {
            Logger.hotkey.error("DoubleTapTrigger: flagsMonitor is nil — Accessibility not yet granted")
        }
        Logger.hotkey.info("DoubleTapTrigger: watching \(self.watched.rawValue, privacy: .public)")
    }

    // MARK: - Event handling

    nonisolated static func shouldInterruptTap(
        for type: NSEvent.EventType, momentumPhase: @autoclosure () -> NSEvent.Phase
    ) -> Bool {
        type != .scrollWheel || momentumPhase().isEmpty
    }

    /// Other input means the modifier was used in a chord or mouse gesture.
    /// The popup calls this too: it consumes keys in its own local monitor, and AppKit
    /// doesn't say whether other local monitors still see them. Never log or store the key.
    func interruptTap() {
        if UserDefaults.standard.debugLoggingEnabled {
            Logger.hotkey.debug("DoubleTapTrigger: input reset (was \(self.tapStateName, privacy: .public))")
        }
        tapState = .idle
    }

    func handleFlags(_ flags: NSEvent.ModifierFlags, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        let modMask: NSEvent.ModifierFlags = [.command, .option, .control, .shift]
        let curr = flags.intersection(modMask)
        let prev = prevFlags.intersection(modMask)
        defer { prevFlags = flags }

        let bit     = watched.nsFlag
        let wasDown = prev.contains(bit)
        let isDown  = curr.contains(bit)

        if UserDefaults.standard.debugLoggingEnabled {
            Logger.hotkey.debug("DoubleTapTrigger: flags 0x\(String(flags.rawValue, radix: 16), privacy: .public) isDown=\(isDown, privacy: .public) wasDown=\(wasDown, privacy: .public) state=\(self.tapStateName, privacy: .public)")
        }

        if isDown, !wasDown {
            // ── Leading edge: modifier pressed ──
            // Abort if any other modifier is also held (this is a chord, not a solo tap).
            guard curr == [bit] else {
                if UserDefaults.standard.debugLoggingEnabled {
                    Logger.hotkey.debug("DoubleTapTrigger: chord — reset")
                }
                tapState = .idle; return
            }

            switch tapState {
            case .idle:
                tapState = .firstDown(at: time)

            case .firstDown:
                break   // unexpected double-down without a release; stay put

            case .firstUp(let t):
                if time - t < Self.window {
                    tapState = .idle
                    Logger.hotkey.info("DoubleTapTrigger: FIRED")
                    onActivate?()
                } else {
                    tapState = .firstDown(at: time)
                }
            }
            if UserDefaults.standard.debugLoggingEnabled {
                Logger.hotkey.debug("DoubleTapTrigger: → \(self.tapStateName, privacy: .public)")
            }

        } else if !isDown, wasDown {
            // ── Trailing edge: modifier released ──
            switch tapState {
            case .firstDown(let pressedAt):
                tapState = curr.isEmpty && time - pressedAt < Self.window ? .firstUp(at: time) : .idle
            default:
                tapState = .idle
            }
            if UserDefaults.standard.debugLoggingEnabled {
                Logger.hotkey.debug("DoubleTapTrigger: → \(self.tapStateName, privacy: .public)")
            }
        }
    }
}

// MARK: - UserDefaults

extension UserDefaults {
    private static let dtEnabledKey  = "doubleTapEnabled"
    private static let dtModifierKey = "doubleTapModifier"

    var doubleTapEnabled: Bool {
        get { bool(forKey: Self.dtEnabledKey) }
        set { set(newValue, forKey: Self.dtEnabledKey) }
    }

    var doubleTapModifier: DoubleTapModifier {
        get {
            guard let raw = string(forKey: Self.dtModifierKey),
                  let mod = DoubleTapModifier(rawValue: raw) else { return .option }
            return mod
        }
        set { set(newValue.rawValue, forKey: Self.dtModifierKey) }
    }
}
