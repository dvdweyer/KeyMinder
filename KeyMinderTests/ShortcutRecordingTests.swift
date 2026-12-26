// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import KeyMinder

final class ShortcutRecordingTests: XCTestCase {
    private func recording(_ note: ShortcutRecording.Note, isCustomized: Bool = false) -> ShortcutRecording {
        ShortcutRecording(shortcutID: UUID(), isCustomized: isCustomized, note: note)
    }

    func testPromptNamesTheWayOut() {
        XCTAssertEqual(recording(.prompt).noteText, "Type the new shortcut · Esc cancels")
        XCTAssertEqual(recording(.prompt).spokenNote, "Type the new shortcut. Esc cancels")
        XCTAssertEqual(recording(.prompt, isCustomized: true).noteText,
                       "Type the new shortcut · ⌫ restores the default")
        XCTAssertEqual(recording(.prompt, isCustomized: true).spokenNote,
                       "Type the new shortcut. Delete restores the default")
    }

    func testModifierNoteIsSpokenWithKeyNames() {
        XCTAssertEqual(recording(.needsModifier).noteText, "Use ⌘, ⌃ or ⌥ with the key")
        XCTAssertEqual(recording(.needsModifier).spokenNote, "Use Command, Control or Option with the key")
    }

    func testConflictIsSpokenWithSeparateKeyNames() {
        let conflict = recording(.conflict(keys: "⇧⌘P", title: "Page Setup…"))
        XCTAssertEqual(conflict.noteText, "⇧⌘P is used by “Page Setup…” · press again to use it")
        XCTAssertEqual(conflict.spokenNote, "Shift Command P is used by “Page Setup…”. press again to use it")
    }
}
