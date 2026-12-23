import XCTest
@testable import ThoughtQueue

final class NoteStatsTests: XCTestCase {

    func testEmptyBodyHasZeroCounts() {
        XCTAssertEqual(NoteStats.counts(in: ""), NoteStats.Counts(characters: 0, words: 0, lines: 0))
    }

    func testWordsCharactersAndLines() {
        let counts = NoteStats.counts(in: "hello world\nsecond line\n")
        XCTAssertEqual(counts.words, 4)
        XCTAssertEqual(counts.characters, "hello world\nsecond line\n".count)
        XCTAssertEqual(counts.lines, 3)
    }

    func testChecklistCountsVisibleTextNotMarkers() {
        let rows = TaskList.rows(from: "# Groceries\n- [ ] milk\n- [x] eggs\n")
        let counts = NoteStats.counts(ofChecklistRows: rows)
        XCTAssertEqual(counts.words, 3)
        XCTAssertEqual(counts.characters, "Groceries".count + "milk".count + "eggs".count)
        XCTAssertEqual(NoteStats.checklistProgress(in: rows).done, 1)
        XCTAssertEqual(NoteStats.checklistProgress(in: rows).total, 2)
    }

    func testLeftCaptionForMarkdownAndUnsaved() {
        let counts = NoteStats.Counts(characters: 11, words: 2, lines: 1)
        XCTAssertEqual(
            NoteStats.leftCaption(isChecklist: false, counts: counts, progress: nil, unsaved: false),
            "Markdown · 1 line"
        )
        XCTAssertEqual(
            NoteStats.leftCaption(isChecklist: false, counts: counts, progress: nil, unsaved: true),
            "Markdown · 1 line · Unsaved"
        )
    }

    func testLeftCaptionForChecklistProgress() {
        let counts = NoteStats.Counts(characters: 8, words: 2, lines: 2)
        XCTAssertEqual(
            NoteStats.leftCaption(isChecklist: true, counts: counts, progress: (1, 2), unsaved: false),
            "List · 1 of 2 done"
        )
    }

    func testRightCaptionPutsUpdatedLast() {
        let counts = NoteStats.Counts(characters: 11, words: 2, lines: 1)
        XCTAssertEqual(
            NoteStats.rightCaption(counts: counts, updated: "5m ago"),
            "2 words · 11 characters · Updated 5m ago"
        )
    }
}
