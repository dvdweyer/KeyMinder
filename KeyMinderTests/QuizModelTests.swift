// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import KeyMinder

@MainActor
final class QuizModelTests: XCTestCase {

    // MARK: - Fixtures

    private func makeShortcut(title: String, keys: String) -> Shortcut {
        Shortcut(title: title, keys: keys)
    }

    private func makeSection(_ title: String, shortcuts: [Shortcut]) -> MenuSection {
        MenuSection(title: title, groups: [ShortcutGroup(title: nil, shortcuts: shortcuts)])
    }

    private func makeModel(questionCount: Int = 3) -> QuizModel {
        let shortcuts = (0..<questionCount).map {
            makeShortcut(title: "Command \($0)", keys: "⌘\($0)")
        }
        let section = makeSection("File", shortcuts: shortcuts)
        return QuizModel(sections: [section], appName: "TestApp", appIcon: nil, bundleID: nil)
    }

    // MARK: - checkAnswer

    func testUnanswerableShortcutsAreExcluded() {
        let section = makeSection("Edit", shortcuts: [
            makeShortcut(title: "Emoji & Symbols", keys: "🌐E"),
            makeShortcut(title: "Start Dictation", keys: "🎤"),
            makeShortcut(title: "Copy", keys: "⌘C"),
        ])
        let model = QuizModel(sections: [section], appName: "TestApp", appIcon: nil, bundleID: nil)
        XCTAssertEqual(model.activeQuestions.map(\.title), ["Copy"])
    }

    func testCheckAnswer_correctKeys_scoresAndSetsCorrectPhase() {
        let model = makeModel()
        let answer = model.current!.keys
        model.checkAnswer(answer)
        XCTAssertEqual(model.phase, .correct)
        XCTAssertEqual(model.score, 1)
    }

    func testCheckAnswer_wrongKeys_setsWrongPhaseWithoutScoring() {
        let model = makeModel()
        model.checkAnswer("⌘Z-not-a-real-answer")
        XCTAssertEqual(model.phase, .wrong(pressedKeys: "⌘Z-not-a-real-answer"))
        XCTAssertEqual(model.score, 0)
    }

    func testWrongCount_includesOnlyAnsweredQuestions() {
        let model = makeModel(questionCount: 3)
        XCTAssertEqual(model.wrongCount, 0)
        model.checkAnswer("⌘Z")
        XCTAssertEqual(model.wrongCount, 1)
        model.advance()
        XCTAssertEqual(model.wrongCount, 1)
        model.checkAnswer(model.current!.keys)
        XCTAssertEqual(model.wrongCount, 1)
        model.advance()
        XCTAssertEqual(model.wrongCount, 1)
    }

    func testCheckAnswer_ignoredWhenNotAsking() {
        let model = makeModel()
        model.checkAnswer(model.current!.keys)
        XCTAssertEqual(model.phase, .correct)
        // A second checkAnswer call while not in .asking must not re-score.
        model.checkAnswer(model.current!.keys)
        XCTAssertEqual(model.score, 1)
    }

    // MARK: - advance sequencing

    func testAdvance_movesToNextQuestionAndResetsToAsking() {
        let model = makeModel(questionCount: 2)
        XCTAssertEqual(model.currentIndex, 0)
        model.checkAnswer(model.current!.keys)
        model.advance()
        XCTAssertEqual(model.currentIndex, 1)
        XCTAssertEqual(model.phase, .asking)
    }

    func testAdvance_pastLastQuestionSetsDonePhase() {
        let model = makeModel(questionCount: 1)
        model.checkAnswer(model.current!.keys)
        model.advance()
        XCTAssertEqual(model.currentIndex, 1)
        XCTAssertEqual(model.phase, .done)
    }

    func testAdvance_calledTwiceFromAskingDoesNotSkipPastDone() {
        // Regression for the double-advance bug: a second advance() call after
        // reaching .done (e.g. from a cancelled auto-advance task racing a manual
        // skip) must not push currentIndex further out of bounds.
        let model = makeModel(questionCount: 1)
        model.checkAnswer(model.current!.keys)
        model.advance()
        XCTAssertEqual(model.currentIndex, 1)
        XCTAssertEqual(model.phase, .done)
        model.advance()
        XCTAssertEqual(model.currentIndex, 1)
        XCTAssertEqual(model.phase, .done)
    }

    // MARK: - restart

    func testRoundDefaultsToFifteenAndCanIncludeEveryQuestion() {
        let model = makeModel(questionCount: 20)
        XCTAssertEqual(model.total, 15)
        XCTAssertEqual(Set(model.activeQuestions.map(\.title)).count, 15)
        model.checkAnswer(model.current!.keys)
        model.includesAllQuestions = true
        XCTAssertEqual(model.total, 20)
        XCTAssertEqual(model.score, 0)
        XCTAssertEqual(model.currentIndex, 0)
    }

    func testRestart_withoutBundleID_resetsFromDone() {
        let model = makeModel(questionCount: 2)   // makeModel passes bundleID: nil
        model.advance()
        model.advance()
        XCTAssertEqual(model.phase, .done)
        model.restart()
        XCTAssertEqual(model.phase, .asking)
        XCTAssertEqual(model.currentIndex, 0)
        XCTAssertEqual(model.score, 0)
        XCTAssertEqual(model.total, 2)
    }

    // MARK: - Announcements

    func testAnnouncement_followsThePhases() {
        let model = QuizModel(sections: [makeSection("Edit", shortcuts: [makeShortcut(title: "Copy", keys: "⌘C")])],
                              appName: "TestApp", appIcon: nil, bundleID: nil)
        XCTAssertEqual(model.announcement, "Copy, in Edit")
        model.checkAnswer("⇧⌘C")
        XCTAssertEqual(model.announcement, "You pressed Shift Command C. Correct: Command C. Press any key to continue")
        model.advance()
        XCTAssertEqual(model.announcement, "0 correct. 1 wrong")

        model.restart()
        model.checkAnswer("⌘C")
        XCTAssertEqual(model.announcement, "Correct: Command C")
    }

    // MARK: - Missed questions and result

    func testMissedQuestions_wrongAndRevealedAnswersUntilTheNextRound() {
        let model = makeModel(questionCount: 3)
        let questions = model.activeQuestions.map(\.title)
        model.checkAnswer("⌘Z")
        model.advance()
        model.revealAnswer()
        XCTAssertEqual(model.phase, .revealed)
        XCTAssertEqual(model.wrongCount, 2)
        model.revealAnswer()
        model.advance()
        model.checkAnswer(model.current!.keys)
        model.revealAnswer()
        XCTAssertEqual(model.phase, .correct, "an answered question can't be revealed")
        model.advance()
        XCTAssertEqual(model.phase, .done)
        XCTAssertEqual(model.missed.map(\.title), Array(questions.prefix(2)))
        XCTAssertEqual(model.percentage, 33)

        model.restart()
        XCTAssertTrue(model.missed.isEmpty)
    }

    func testPercentage_isRoundedAndFullOnlyWithoutMistakes() {
        func percentage(right: Int, of total: Int) -> Int {
            let model = makeModel(questionCount: total)
            model.includesAllQuestions = true
            for index in 0..<total {
                model.checkAnswer(index < right ? model.current!.keys : "⌘Z")
                model.advance()
            }
            return model.percentage
        }
        XCTAssertEqual(percentage(right: 13, of: 15), 87)
        XCTAssertEqual(percentage(right: 14, of: 15), 93)
        XCTAssertEqual(percentage(right: 15, of: 15), 100)
        XCTAssertEqual(percentage(right: 299, of: 300), 99)
        XCTAssertEqual(percentage(right: 0, of: 0), 0)
    }
}
