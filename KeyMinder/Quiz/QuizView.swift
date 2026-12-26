// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import AppKit

// MARK: - Model

enum QuizPhase: Equatable {
    case asking
    case correct
    case wrong(pressedKeys: String)
    case done
}

struct QuizQuestion {
    let title: String
    let keys: String
    let menuTitle: String
}

@Observable @MainActor
final class QuizModel {
    static let shortRoundLimit = 15
    private let allQuestions: [QuizQuestion]
    private let bundleID: String?
    private(set) var activeQuestions: [QuizQuestion]
    private(set) var currentIndex = 0
    private(set) var score = 0
    private(set) var phase: QuizPhase = .asking
    private(set) var roundID = UUID()
    let appName: String
    let appIcon: NSImage?
    let hasFavourites: Bool

    var favouritesOnly: Bool = false {
        didSet { applyFilter() }
    }

    var includesAllQuestions = false {
        didSet { applyFilter() }
    }

    var canChooseRoundLength: Bool { allQuestions.count > Self.shortRoundLimit }

    var current: QuizQuestion? {
        guard currentIndex < activeQuestions.count else { return nil }
        return activeQuestions[currentIndex]
    }
    var total: Int { activeQuestions.count }
    var wrongCount: Int {
        let answered = switch phase {
        case .correct, .wrong: currentIndex + 1
        case .asking, .done: currentIndex
        }
        return answered - score
    }

    /// What VoiceOver should say about the current phase: the question, the result or the score.
    var announcement: String {
        switch phase {
        case .asking:
            guard let current else { return "" }
            return current.title + ", " + String(localized: "in \(current.menuTitle)")
        case .correct:
            return correctAnswer
        case .wrong(let pressed):
            return String(localized: "You pressed \(spokenKeys(pressed))") + ". " + correctAnswer
        case .done:
            return spokenText(String(localized: "\(score) correct · \(wrongCount) wrong"))
        }
    }

    private var correctAnswer: String {
        String(localized: "Correct: \(spokenKeys(current?.keys ?? ""))")
    }

    init(sections: [MenuSection], appName: String, appIcon: NSImage?, bundleID: String?) {
        self.appName = appName
        self.appIcon = appIcon
        self.bundleID = bundleID
        var qs: [QuizQuestion] = []
        for section in sections {
            for group in section.groups {
                for shortcut in group.shortcuts
                    where !shortcut.keys.isEmpty && !shortcut.isSeparator && !shortcut.isDisabled
                    && !shortcut.keys.contains(ShortcutFormatter.globe)
                    && !shortcut.keys.contains(ShortcutFormatter.microphone) {
                    qs.append(QuizQuestion(title: shortcut.title,
                                          keys: shortcut.keys,
                                          menuTitle: section.title))
                }
            }
        }
        self.allQuestions = qs
        self.activeQuestions = Array(qs.shuffled().prefix(Self.shortRoundLimit))
        if qs.isEmpty { phase = .done }
        if let bundleID {
            hasFavourites = qs.contains { q in
                FavouritesStore.shared.isFavourite(Shortcut(title: q.title, keys: q.keys), appID: bundleID)
            }
        } else {
            hasFavourites = false
        }
    }

    func checkAnswer(_ keys: String) {
        guard case .asking = phase, let current else { return }
        if keys == current.keys {
            score += 1
            phase = .correct
        } else {
            phase = .wrong(pressedKeys: keys)
        }
    }

    func advance() {
        guard phase != .done else { return }
        currentIndex += 1
        phase = currentIndex >= activeQuestions.count ? .done : .asking
    }

    func restart() { applyFilter() }

    private func applyFilter() {
        let pool: [QuizQuestion]
        if favouritesOnly, let bundleID {
            pool = allQuestions.filter { q in
                FavouritesStore.shared.isFavourite(Shortcut(title: q.title, keys: q.keys), appID: bundleID)
            }
        } else {
            pool = allQuestions
        }
        activeQuestions = Array(pool.shuffled().prefix(includesAllQuestions ? pool.count : Self.shortRoundLimit))
        roundID = UUID()
        currentIndex = 0
        score = 0
        phase = activeQuestions.isEmpty ? .done : .asking
    }
}

// MARK: - Root view

struct QuizView: View {
    var model: QuizModel
    var onDone: () -> Void
    var onAnnounce: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            QuizHeaderView(model: model)
            Divider()
            if case .done = model.phase {
                QuizDoneView(model: model, onDone: onDone)
            } else {
                QuizQuestionView(model: model)
            }
        }
        .frame(width: 480, height: 360)
        .onChange(of: model.announcement) { onAnnounce() }
    }
}

// MARK: - Header

private struct QuizHeaderView: View {
    @Bindable var model: QuizModel

    var body: some View {
        HStack(spacing: 8) {
            if let icon = model.appIcon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 18, height: 18)
            }
            Text(model.appName)
                .fontWeight(.medium)
            Spacer()
            if model.canChooseRoundLength {
                Picker("Round length", selection: $model.includesAllQuestions) {
                    Text("\(QuizModel.shortRoundLimit) questions").tag(false)
                    Text("All").tag(true)
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
            }
            if model.hasFavourites {
                Button {
                    model.favouritesOnly.toggle()
                } label: {
                    Image(systemName: model.favouritesOnly ? "star.fill" : "star")
                        .foregroundStyle(model.favouritesOnly ? Color.yellow : Color.secondary)
                }
                .buttonStyle(.plain)
                .help(model.favouritesOnly ? "Showing favourites only" : "Quiz favourites only")
                .accessibilityLabel("Quiz favourites only")
                .accessibilityAddTraits(model.favouritesOnly ? .isSelected : [])
            }
            if case .done = model.phase {
                Text("Complete")
                    .foregroundStyle(.secondary)
            } else {
                Text("\(model.currentIndex + 1) / \(model.total)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

// MARK: - Question

private struct QuizQuestionView: View {
    var model: QuizModel

    var body: some View {
        VStack(spacing: 0) {
            ProgressView(value: Double(model.currentIndex), total: Double(max(1, model.total)))
                .padding(.horizontal, 16)
                .padding(.top, 12)

            Spacer()

            if let q = model.current {
                VStack(spacing: 8) {
                    Text("in \(q.menuTitle)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(q.title)
                        .font(.title2.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }
            }

            Spacer()

            answerArea
                .frame(height: 56)

            Spacer()

            HStack {
                Text("\(model.score) correct · \(model.wrongCount) wrong")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.bottom, 16)
        }
    }

    @ViewBuilder
    private var answerArea: some View {
        switch model.phase {
        case .asking:
            Text("Press the shortcut…")
                .foregroundStyle(.tertiary)
        case .correct:
            if let q = model.current {
                Label { keysText(q.keys) } icon: { Image(systemName: "checkmark.circle.fill") }
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.green)
            }
        case .wrong(let pressed):
            if let q = model.current {
                VStack(spacing: 4) {
                    HStack(spacing: 5) {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                        Text("You pressed \(pressed)").foregroundStyle(.red)
                    }
                    Text("Correct: \(keysText(q.keys))").foregroundStyle(.secondary)
                }
                .font(.body.weight(.medium))
            }
        case .done:
            EmptyView()
        }
    }
}

// MARK: - Done screen

private struct QuizDoneView: View {
    var model: QuizModel
    var onDone: () -> Void

    private var percentage: Int {
        guard model.total > 0 else { return 0 }
        return Int(Double(model.score) / Double(model.total) * 100)
    }

    private var percentageFormatted: String {
        guard model.total > 0 else { return 0.0.formatted(.percent) }
        return (Double(model.score) / Double(model.total)).formatted(.percent)
    }

    private var symbol: String {
        percentage >= 80 ? "star.fill" : percentage >= 50 ? "hand.thumbsup.fill" : "brain.fill"
    }

    private var symbolColor: Color {
        percentage >= 80 ? .yellow : .secondary
    }

    var body: some View {
        VStack(spacing: 20) {
            Spacer()

            Image(systemName: symbol)
                .font(.system(size: 48))
                .foregroundStyle(symbolColor)

            VStack(spacing: 4) {
                Text("\(model.score) / \(model.total)")
                    .font(.title.weight(.bold))
                Text("\(percentageFormatted) correct")
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 12) {
                Button("Quiz Again") { model.restart() }
                    .keyboardShortcut(.defaultAction)
                Button("Done", action: onDone)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.bottom, 24)
        }
    }
}
