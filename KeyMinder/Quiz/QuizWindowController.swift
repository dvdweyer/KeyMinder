// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI

// Intercepts key events via sendEvent so no @Sendable closure is needed.
// A nonactivating panel, like the popup: macOS can refuse to activate KeyMinder from its
// menu-bar menu, and the answers would then go to the quizzed app.
@MainActor
private final class QuizWindow: NSPanel {
    var onKeyDown: ((NSEvent) -> Bool)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let handler = onKeyDown, handler(event) {
            return
        }
        super.sendEvent(event)
    }
}

@MainActor
private final class QuizHostingView: NSHostingView<QuizView> {
    var onAnswerKeyEquivalent: ((NSEvent) -> Bool)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if onAnswerKeyEquivalent?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
final class QuizWindowController: NSWindowController, NSWindowDelegate {

    private static var current: QuizWindowController?
    private var advanceTask: Task<Void, Never>?

    static func show(appName: String, appIcon: NSImage?, bundleID: String?, sections: [MenuSection]) {
        let model = QuizModel(sections: sections, appName: appName, appIcon: appIcon, bundleID: bundleID)
        guard model.total > 0 else {
            let alert = NSAlert()
            alert.messageText = String(localized: "Nothing to quiz")
            alert.informativeText = String(localized: "\(appName) has no keyboard shortcuts to quiz.")
            alert.addButton(withTitle: String(localized: "OK"))
            alert.runModal()
            return
        }
        current?.close()
        current = QuizWindowController(model: model)
        DockIconManager.shared.windowOpened()
        NSApp.activate()
        current?.window?.makeKeyAndOrderFront(nil)
        current?.window?.orderFrontRegardless()
        current?.announcePhase(of: model)
    }

    private init(model: QuizModel) {
        let window = QuizWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 360),
            styleMask: [.titled, .closable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.title = String(localized: "Quiz Mode — \(model.appName)")
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.center()
        super.init(window: window)
        window.delegate = self
        let hostingView = QuizHostingView(rootView:
            QuizView(model: model, onDone: { [weak self] in self?.close() },
                     onAnnounce: { [weak self, weak model] in
                         if let model { self?.announcePhase(of: model) }
                     })
        )
        hostingView.onAnswerKeyEquivalent = { [weak self, weak model] event in
            // Any answer, not just the right one: a wrong ⌘Q must not quit KeyMinder.
            guard let self, let model else { return false }
            return self.handle(event: event, model: model) == nil
        }
        window.contentView = hostingView
        window.onKeyDown = { [weak self] event in
            self?.handle(event: event, model: model) == nil
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The next question has a lower priority, so that it doesn't cut off the result.
    private func announcePhase(of model: QuizModel) {
        announce(model.announcement, in: window, priority: model.phase == .asking ? .medium : .high)
    }

    private func handle(event: NSEvent, model: QuizModel) -> NSEvent? {
        if event.keyCode == 53 { close(); return nil }  // Escape
        // A key held a little too long must not skip the result and answer the next question.
        if event.isARepeat, model.phase != .done { return nil }

        switch model.phase {
        case .asking:
            guard let formatted = ShortcutFormatter.keys(from: event) else { return event }
            model.checkAnswer(formatted)
            // A wrong answer stays until a key is pressed, so that the right one can be read.
            guard model.phase == .correct else { return nil }
            let roundID = model.roundID
            advanceTask = Task { @MainActor [weak self, weak model] in
                try? await Task.sleep(for: .seconds(0.8))
                // Cancelling during Task.sleep only throws CancellationError, which try?
                // swallows — without this guard a cancelled task still advances, double-
                // advancing whenever the user skips feedback with a keypress.
                guard !Task.isCancelled, model?.roundID == roundID else { return }
                model?.advance()
                self?.advanceTask = nil
            }
            return nil

        case .correct, .wrong, .revealed:
            // Any key press skips the result and advances immediately.
            // Cancel the pending auto-advance so it doesn't fire a second time.
            advanceTask?.cancel()
            advanceTask = nil
            model.advance()
            return nil

        case .done:
            return event
        }
    }

    func windowWillClose(_ notification: Notification) {
        advanceTask?.cancel()
        advanceTask = nil
        QuizWindowController.current = nil
        DockIconManager.shared.windowClosed()
    }
}
