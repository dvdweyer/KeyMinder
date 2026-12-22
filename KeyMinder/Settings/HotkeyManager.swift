// SPDX-License-Identifier: GPL-3.0-or-later
import Carbon.HIToolbox
import Foundation
import os

/// Registers and fires a single application-wide hotkey via Carbon's
/// `RegisterEventHotKey`.  Lifetime: a singleton held for the entire app run.
///
/// Usage:
/// ```swift
/// HotkeyManager.shared.onActivate = { togglePopup() }
/// HotkeyManager.shared.register(savedHotkey)
/// ```
@MainActor
final class HotkeyManager {

    static let shared = HotkeyManager()

    /// Called on the main thread whenever the registered hotkey is pressed.
    var onActivate: (() -> Void)?

    private(set) var registrationFailed = false {
        didSet {
            if oldValue != registrationFailed {
                NotificationCenter.default.post(name: .appVisibilityChanged, object: nil)
            }
        }
    }

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    // "KMdr" — unique four-char code to distinguish our event from others.
    private static let signature: OSType = 0x4B4D_6472
    private static let eventID:   UInt32 = 1

    private init() {
        installCarbonHandler()
    }

    // MARK: - Public API

    @discardableResult
    func register(_ hotkey: GlobalHotkey) -> Bool {
        removeRegistration()
        // EventHotKeyID is passed by value to RegisterEventHotKey.
        let hkID = EventHotKeyID(signature: HotkeyManager.signature,
                                  id: HotkeyManager.eventID)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            hotkey.keyCode,
            hotkey.carbonModifiers,
            hkID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr, let ref {
            hotKeyRef = ref
            registrationFailed = false
            Logger.hotkey.info("registered hotkey: \(hotkey.displayString, privacy: .public)")
            return true
        } else {
            registrationFailed = true
            Logger.hotkey.error("RegisterEventHotKey failed, status=\(status)")
            return false
        }
    }

    func unregister() {
        removeRegistration()
        registrationFailed = false
    }

    private func removeRegistration() {
        guard let ref = hotKeyRef else { return }
        UnregisterEventHotKey(ref)
        hotKeyRef = nil
        Logger.hotkey.info("unregistered hotkey")
    }

    // MARK: - Carbon event handler

    private func installCarbonHandler() {
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind:  UInt32(kEventHotKeyPressed)
        )
        // Pass a raw (unretained) pointer to self as the userData context.
        // Safe because the singleton lives for the app lifetime.
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        // InstallApplicationEventHandler is a C macro; call its expansion directly.
        InstallEventHandler(
            GetApplicationEventTarget(),
            // Non-capturing C closure — all context flows through userData.
            { (_, event, userData) -> OSStatus in
                guard let event, let userData else {
                    return OSStatus(eventNotHandledErr)
                }
                let mgr = Unmanaged<HotkeyManager>
                    .fromOpaque(userData)
                    .takeUnretainedValue()
                var hkID = EventHotKeyID()
                GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hkID
                )
                if hkID.signature == HotkeyManager.signature && hkID.id == HotkeyManager.eventID {
                    DispatchQueue.main.async { mgr.onActivate?() }
                }
                return noErr
            },
            1, &spec, selfPtr, &handlerRef
        )
    }
}
