// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import AppKit

// MARK: - Model

enum QuizPhase: Equatable {
    case asking
    case correct
    case wrong(pressedKeys: String)
    /// The user asked for the answer; counts as wrong.
    case revealed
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
    private(set) var missed: [QuizQuestion] = []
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
        case .correct, .wrong, .revealed: currentIndex + 1
        case .asking, .done: currentIndex
        }
        return answered - score
    }

    /// The result in whole percent; 100 only when every answer was right.
    var percentage: Int {
        guard total > 0 else { return 0 }
        let rounded = Int((Double(score) / Double(total) * 100).rounded())
        return score == total ? 100 : min(rounded, 99)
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
            return String(localized: "You pressed \(spokenKeys(pressed))") + ". " + correctAnswer + ". " + Self.continueHint
        case .revealed:
            return correctAnswer + ". " + Self.continueHint
        case .done:
            return spokenText(String(localized: "\(score) correct · \(wrongCount) wrong"))
        }
    }

    static var continueHint: String { String(localized: "Press any key to continue") }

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
            missed.append(current)
            phase = .wrong(pressedKeys: keys)
        }
    }

    func revealAnswer() {
        guard phase == .asking, let current else { return }
        missed.append(current)
        phase = .revealed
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
        missed = []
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
                .frame(height: 64)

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
            VStack(spacing: 8) {
                Text("Press the shortcut…")
                    .foregroundStyle(.secondary)
                Button("Show Answer") { model.revealAnswer() }
                    .controlSize(.small)
            }
        case .correct:
            if let q = model.current {
                Label { keysText(q.keys) } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
                .font(.title3.weight(.semibold))
            }
        case .wrong(let pressed):
            if let q = model.current {
                VStack(spacing: 4) {
                    HStack(spacing: 5) {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                        Text("You pressed \(pressed)")
                    }
                    Text("Correct: \(keysText(q.keys))").foregroundStyle(.secondary)
                    continueHint
                }
                .font(.body.weight(.medium))
            }
        case .revealed:
            if let q = model.current {
                VStack(spacing: 4) {
                    Text("Correct: \(keysText(q.keys))")
                        .font(.title3.weight(.semibold))
                    continueHint
                }
            }
        case .done:
            EmptyView()
        }
    }

    private var continueHint: some View {
        Text(verbatim: QuizModel.continueHint)
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

// MARK: - Done screen

private struct QuizDoneView: View {
    var model: QuizModel
    var onDone: () -> Void

    private var percentage: Int { model.percentage }

    private var percentageFormatted: String {
        (Double(percentage) / 100).formatted(.percent.precision(.fractionLength(0)))
    }

    private var symbol: String {
        percentage >= 80 ? "star.fill" : percentage >= 50 ? "hand.thumbsup.fill" : "brain.fill"
    }

    private var symbolColor: Color {
        percentage >= 80 ? .yellow : .secondary
    }

    var body: some View {
        VStack(spacing: model.missed.isEmpty ? 20 : 10) {
            Spacer(minLength: 0)

            Image(systemName: symbol)
                .font(.system(size: model.missed.isEmpty ? 48 : 24))
                .foregroundStyle(symbolColor)
                .accessibilityHidden(true)

            VStack(spacing: 4) {
                Text("\(model.score) / \(model.total)")
                    .font(.title.weight(.bold))
                Text("\(percentageFormatted) correct")
                    .foregroundStyle(.secondary)
            }

            if model.missed.isEmpty { Spacer(minLength: 0) } else { missedList }

            HStack(spacing: 12) {
                Button("Quiz Again") { model.restart() }
                    .keyboardShortcut(.defaultAction)
                Button("Done", action: onDone)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.bottom, model.missed.isEmpty ? 24 : 14)
        }
    }

    private var missedList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Missed Shortcuts")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.vertical) {
                VStack(spacing: 4) {
                    ForEach(Array(model.missed.enumerated()), id: \.offset) { _, question in
                        HStack(spacing: 12) {
                            Text(question.title).lineLimit(1)
                            Spacer(minLength: 0)
                            keysText(question.keys)
                                .fontWeight(.medium)
                                .fixedSize()
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(question.title + ", " + spokenKeys(question.keys))
                    }
                }
                .padding(10)
            }
            .background(Theme.sectionHeaderFill, in: RoundedRectangle(cornerRadius: 8))
        }
        .padding(.horizontal, 24)
    }
}
