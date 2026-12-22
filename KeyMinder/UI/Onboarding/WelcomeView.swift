// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI

// MARK: - WelcomeStep

enum WelcomeStep: Int, CaseIterable {
    case intro, permission, trigger, loginItem
}

// MARK: - WelcomeView

struct WelcomeView: View {
    var onTryItNow: () -> Void
    var onComplete: () -> Void
    var onQuit:     () -> Void

    @State private var step: WelcomeStep
    @State private var goingForward: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var model: SettingsModel
    @State private var permissionGranted: Bool
    /// Applied only on Done, so the icons stay put while the wizard runs.
    @State private var hideIcons: Bool

    init(onTryItNow: @escaping () -> Void,
         onComplete: @escaping () -> Void,
         onQuit:     @escaping () -> Void) {
        self.onTryItNow = onTryItNow
        self.onComplete = onComplete
        self.onQuit     = onQuit
        let trusted = AccessibilityPermission.isTrusted
        let saved   = UserDefaults.standard.onboardingResumeStep
            .flatMap { WelcomeStep(rawValue: $0) } ?? .intro
        _permissionGranted = State(initialValue: trusted)
        // If the saved step was the permission step but permission is now
        // already granted, open at the trigger step instead.
        _step          = State(initialValue: saved == .permission && trusted ? .trigger : saved)
        _goingForward  = State(initialValue: true)
        let model      = SettingsModel()
        _model         = State(initialValue: model)
        _hideIcons     = State(initialValue: model.hideFromDockAndMenuBar && model.hasPopupTrigger)
    }

    var body: some View {
        VStack(spacing: 0) {
            StepDotsView(current: currentStepIndex, total: steps.count)
                .padding(.top, 28)

            ZStack {
                stepContent
                    .transition(slideTransition)
                    .id(step)
            }
            .clipped()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.horizontal, 32)
            .padding(.top, 20)

            Divider()

            navBar
                .padding(.horizontal, 32)
                .padding(.vertical, 16)
        }
        .frame(width: 420, height: 600)
        .onChange(of: step) { _, newStep in
            UserDefaults.standard.onboardingResumeStep = newStep.rawValue
        }
        .onChange(of: permissionGranted) { _, granted in
            guard granted, step == .permission else { return }
            // Auto-advance after a short pause so the user sees the green
            // checkmark before the step transitions away.
            Task {
                try? await Task.sleep(for: .milliseconds(800))
                guard step == .permission else { return }
                advance()
            }
        }
    }

    // MARK: Step content

    @ViewBuilder
    private var stepContent: some View {
        switch step {
        case .intro:
            WelcomeIntroStep()
        case .permission:
            WelcomePermissionStep(granted: $permissionGranted)
        case .trigger:
            WelcomeTriggerStep(model: model, onTryItNow: onTryItNow)
        case .loginItem:
            WelcomeLoginStep(model: model, hideIcons: $hideIcons)
        }
    }

    // MARK: Navigation

    private var navBar: some View {
        HStack(spacing: 12) {
            if step != .intro {
                Button(action: retreat) {
                    Label("Back", systemImage: "chevron.left")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }

            Spacer()

            if step == .intro {
                Button("Quit KeyMinder", action: onQuit)
                    .buttonStyle(.plain)
                    .foregroundStyle(.tertiary)
                    .font(.subheadline)
            }

            primaryButton
        }
    }

    @ViewBuilder
    private var primaryButton: some View {
        switch step {
        case .intro:
            Button("Get started", action: advance)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        case .permission:
            // Next stays disabled until macOS reports access (AXIsProcessTrusted). On 27.3+
            // that is true once KeyMinder has full access or at least one chosen app.
            HStack(spacing: 10) {
                if AccessibilityPermission.usesAppProtectionOverride {
                    Button {
                        PermissionGuideWindowController.show()
                    } label: {
                        Text("Show me how", tableName: "PermissionGuide")
                    }
                }
                Button("Next", action: advance)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!permissionGranted)
            }
        case .trigger:
            Button("Next", action: advance)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        case .loginItem:
            Button("Done", action: finish)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
    }

    // MARK: Step list (dynamic — permission skipped when already granted)

    private var steps: [WelcomeStep] {
        permissionGranted
            ? WelcomeStep.allCases.filter { $0 != .permission }
            : WelcomeStep.allCases
    }

    private var currentStepIndex: Int {
        steps.firstIndex(of: step) ?? 0
    }

    // MARK: Transitions

    private var slideTransition: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .move(edge: goingForward ? .trailing : .leading).combined(with: .opacity),
            removal:   .move(edge: goingForward ? .leading  : .trailing).combined(with: .opacity)
        )
    }

    private func advance() {
        let idx = currentStepIndex
        guard idx + 1 < steps.count else {
            finish()
            return
        }
        goingForward = true
        withAnimation(.easeInOut(duration: 0.22)) { step = steps[idx + 1] }
    }

    private func finish() {
        let hide = hideIcons && model.hasPopupTrigger
        if model.hideFromDockAndMenuBar != hide { model.hideFromDockAndMenuBar = hide }
        onComplete()
    }

    private func retreat() {
        let idx = currentStepIndex
        guard idx > 0 else { return }
        goingForward = false
        withAnimation(.easeInOut(duration: 0.22)) { step = steps[idx - 1] }
    }
}

// MARK: - Step A: Intro

private struct WelcomeIntroStep: View {
    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "keyboard.fill")
                .font(.system(size: 52))
                .foregroundStyle(ThemeSettings.shared.keyAccent)
                .padding(.top, 4)

            VStack(spacing: 8) {
                Text("Welcome to KeyMinder")
                    .font(.title2).fontWeight(.semibold)

                Text("See every keyboard shortcut for any app — without opening its menus.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 10) {
                WelcomeBullet(icon: "keyboard",         text: "Instant lookup — just switch to any app")
                WelcomeBullet(icon: "magnifyingglass",  text: "Filter by modifier key or search by name")
                WelcomeBullet(icon: "star",             text: "Pin favourites for one-tap access")
            }
            .padding(.top, 4)
        }
    }
}

// MARK: - Step B: Permission

private struct WelcomePermissionStep: View {
    @Binding var granted: Bool

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: granted ? "lock.open.fill" : "lock.fill")
                .font(.system(size: 48))
                .foregroundStyle(granted ? Color.green : ThemeSettings.shared.keyAccent)
                .animation(.easeInOut(duration: 0.3), value: granted)
                .padding(.top, 4)

            VStack(spacing: 8) {
                Text("Allow access to your apps")
                    .font(.title2).fontWeight(.semibold)

                Text(AccessibilityPermission.usesAppProtectionOverride
                     ? "KeyMinder reads the menus of other apps. In System & App Protection Override, click +, add KeyMinder and choose Override System Protections."
                     : "KeyMinder reads menus via the macOS Accessibility API — the same permission used by screen readers and assistive tools.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Optional iCloud sync copies favourites, ignore rules, and selected preferences to your other Macs.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Live status row
            HStack(spacing: 8) {
                if granted {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("Access granted")
                        .foregroundStyle(.green)
                        .fontWeight(.medium)
                } else {
                    ProgressView().scaleEffect(0.75).frame(width: 16, height: 16)
                    Text("Waiting for permission…")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.subheadline)
            .animation(.easeInOut(duration: 0.2), value: granted)

            if !granted {
                Button(AccessibilityPermission.usesAppProtectionOverride
                       ? "Open System Settings…" : "Grant Access…") {
                    AccessibilityPermission.requestAccess()
                }
                .buttonStyle(.bordered)

                if AccessibilityPermission.usesAppProtectionOverride {
                    Text("If you choose specific apps instead, KeyMinder only works in those apps.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .task {
            while !Task.isCancelled {
                if AccessibilityPermission.isTrusted {
                    granted = true
                    break
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }
}

// MARK: - Step C: Trigger

private struct WelcomeTriggerStep: View {
    @Bindable var model: SettingsModel
    let onTryItNow: () -> Void

    @State private var tried = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Set your trigger")
                    .font(.title2).fontWeight(.semibold)
                Text("Choose how you'll open KeyMinder from any app.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Global shortcut
            VStack(alignment: .leading, spacing: 8) {
                Text("Global Shortcut")
                    .font(.headline)
                HStack(spacing: 8) {
                    HotkeyBadge(model: model)
                    recordingButtons
                }
                if model.registrationFailed {
                    Text("Shortcut already in use")
                        .font(.caption)
                        .foregroundStyle(.red)
                } else if model.recordingNeedsModifier {
                    Text("Use ⌘, ⌃ or ⌥ with the key")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            // Double-tap trigger
            VStack(alignment: .leading, spacing: 8) {
                Text("Double-tap Modifier")
                    .font(.headline)
                Text("Press a modifier key twice quickly.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Toggle("Enable", isOn: $model.doubleTapEnabled)
                        .toggleStyle(.switch)
                    if model.doubleTapEnabled {
                        Picker("Modifier", selection: $model.doubleTapModifier) {
                            ForEach(DoubleTapModifier.allCases, id: \.self) { mod in
                                (Text(mod.symbol + " ") + Text(mod.label)).tag(mod)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(maxWidth: 130)
                    }
                }
            }

            Divider()

            tryItNowBox
        }
        .onReceive(NotificationCenter.default.publisher(for: .popupTriggerDidFire)) { _ in
            tried = true
        }
        // Cancel the auto-reset timer if the user leaves this step early.
        .task(id: tried) {
            guard tried else { return }
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            tried = false
        }
        // Recording unregisters the hotkey and swallows every keyDown; it must not
        // outlive this step (the wizard's view tree survives the window closing).
        .onDisappear { if model.isRecording { model.stopRecording() } }
    }

    private var tryItNowBox: some View {
        HStack(spacing: 12) {
            Image(systemName: tried ? "checkmark.circle.fill" : "play.circle")
                .font(.title3)
                .foregroundStyle(tried ? Color.green : ThemeSettings.shared.keyAccent)
                .animation(.easeInOut(duration: 0.2), value: tried)

            VStack(alignment: .leading, spacing: 2) {
                Text(tried ? "Shortcut works!" : "Try it now")
                    .fontWeight(.medium)
                    .animation(nil, value: tried)
                Text(tried
                     ? "You're all set — click Next to continue."
                     : "Use your trigger while this window is open.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .animation(nil, value: tried)
            }

            Spacer(minLength: 0)

            if !tried {
                Button("Try") {
                    if model.isRecording { model.stopRecording() }
                    onTryItNow()
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.primary.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(.primary.opacity(0.1), lineWidth: 1)
                )
        )
    }

    @ViewBuilder
    private var recordingButtons: some View {
        if model.isRecording {
            Button("Cancel") { model.stopRecording() }
        } else {
            Button(model.hotkey == nil ? "Record Shortcut…" : "Change…") {
                model.startRecording()
            }
            if model.hotkey != nil {
                Button("Clear") { model.clear() }
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Step D: Login item + updates

private struct WelcomeLoginStep: View {
    @Bindable var model: SettingsModel
    @Binding var hideIcons: Bool

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 44))
                .foregroundStyle(.green)
                .padding(.top, 4)

            VStack(spacing: 8) {
                Text("Almost there")
                    .font(.title2).fontWeight(.semibold)

                Text("Set up your last preferences before you start.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            preferenceCard {
                Toggle(isOn: $model.launchAtLogin) {
                    WelcomePrefLabel(
                        title: "Launch at Login",
                        caption: "KeyMinder will be ready in your menu bar whenever you need it."
                    )
                }
            }
            if model.loginItemNeedsApproval { LoginItemApprovalNote() }

            preferenceCard {
                Toggle(isOn: $model.automaticUpdatesEnabled) {
                    WelcomePrefLabel(
                        title: "Check for updates automatically",
                        caption: "KeyMinder will notify you when a new version is available."
                    )
                }
            }

            preferenceCard {
                Toggle(isOn: Binding(
                    get: { hideIcons && model.hasPopupTrigger },
                    set: { hideIcons = $0 }
                )) {
                    WelcomePrefLabel(
                        title: "Hide from Dock and menu bar",
                        caption: model.hasPopupTrigger
                            ? "Open KeyMinder with your trigger only. The icons go away when you click Done."
                            : "Needs a global shortcut or the double-tap trigger, so KeyMinder can still be opened."
                    )
                }
                .disabled(!model.hasPopupTrigger)
            }

            VStack(spacing: 4) {
                Text("You can change these any time in Settings → General.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                HStack(spacing: 0) {
                    Text("Found a bug or have a suggestion? ")
                        .foregroundStyle(.secondary)
                    Link("info@keyminder.app ↗",
                         destination: URL(string: "mailto:info@keyminder.app")!)
                }
                .font(.caption)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshLoginItem()
        }
    }

    private func preferenceCard<Content: View>(
        @ViewBuilder _ content: () -> Content
    ) -> some View {
        content()
            .toggleStyle(.switch)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.primary.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(.primary.opacity(0.1), lineWidth: 1)
                    )
            )
    }
}

private struct WelcomePrefLabel: View {
    let title: LocalizedStringKey
    let caption: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).fontWeight(.medium)
            Text(caption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Step progress dots

private struct StepDotsView: View {
    let current: Int
    let total: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<total, id: \.self) { i in
                Capsule()
                    .fill(i == current
                          ? AnyShapeStyle(ThemeSettings.shared.keyAccent)
                          : AnyShapeStyle(Color.primary.opacity(0.15)))
                    .frame(width: i == current ? 18 : 6, height: 6)
                    .animation(.easeInOut(duration: 0.22), value: current)
            }
        }
    }
}

// MARK: - Feature bullet (Step A)

private struct WelcomeBullet: View {
    let icon: String
    let text: LocalizedStringKey

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .frame(width: 20)
                .foregroundStyle(ThemeSettings.shared.keyAccent)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - UserDefaults: onboarding resume step

extension UserDefaults {
    private static let onboardingResumeStepKey = "onboardingResumeStep"

    var onboardingResumeStep: Int? {
        get { object(forKey: Self.onboardingResumeStepKey) as? Int }
        set {
            if let v = newValue { set(v, forKey: Self.onboardingResumeStepKey) }
            else { removeObject(forKey: Self.onboardingResumeStepKey) }
        }
    }
}

extension Notification.Name {
    static let popupTriggerDidFire = Notification.Name("org.afaik.KeyMinder.popupTriggerDidFire")
}
