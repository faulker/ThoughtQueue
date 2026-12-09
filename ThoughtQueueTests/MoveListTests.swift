import XCTest
import AppKit
@testable import ThoughtQueue

/// Covers `TaskList.taskBlock` and moving a list out of a markdown note into its own list note.
final class MoveListTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("tq-movelist-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        NoteStore.shared.rootURL = tempRoot
    }

    override func tearDownWithError() throws {
        NoteWindowController.closeAllForTesting()
        try? FileManager.default.removeItem(at: tempRoot)
        NoteStore.shared.rootURL = nil
    }

    func testTaskBlockSpansContiguousTasksIncludingChildren() {
        let rows = TaskList.rows(from: "intro\n- [ ] a\n  - [x] child\n- [ ] b\n\n- [ ] other\n")
        XCTAssertEqual(TaskList.taskBlock(in: rows, around: 2), 1..<4)
        XCTAssertEqual(TaskList.taskBlock(in: rows, around: 1), 1..<4)
        XCTAssertEqual(TaskList.taskBlock(in: rows, around: 5), 5..<6)
    }

    func testTaskBlockIsNilForNonTaskOrOutOfBounds() {
        let rows = TaskList.rows(from: "intro\n- [ ] a\n")
        XCTAssertNil(TaskList.taskBlock(in: rows, around: 0))
        XCTAssertNil(TaskList.taskBlock(in: rows, around: -1))
        XCTAssertNil(TaskList.taskBlock(in: rows, around: 99))
    }

    func testMovesListIntoChecklistNoteInSameCategory() throws {
        let note = try XCTUnwrap(NoteStore.shared.createNote(
            title: "Trip", body: "# Packing\n\n- [ ] socks\n- [x] hat\n\nafter\n", category: "Travel"))
        let vc = NoteEditorViewController(note: note, startInEditMode: false)
        _ = vc.view

        let created = try XCTUnwrap(vc.moveListToNewNote(onSourceLine: 2))

        XCTAssertEqual(NoteStore.shared.docType(of: created), .checklist)
        XCTAssertEqual(created.category, "Travel")
        XCTAssertEqual(created.title.lowercased(), "packing")
        XCTAssertEqual(NoteStore.shared.body(of: created), "- [ ] socks\n- [x] hat\n")
        XCTAssertEqual(NoteStore.shared.body(of: note), "# Packing\n\nafter\n")
    }

    func testNonTaskLineMovesNothing() throws {
        let note = try XCTUnwrap(NoteStore.shared.createNote(title: "N", body: "hi\n- [ ] a\n", category: nil))
        let vc = NoteEditorViewController(note: note, startInEditMode: false)
        _ = vc.view
        XCTAssertNil(vc.moveListToNewNote(onSourceLine: 0))
        XCTAssertEqual(NoteStore.shared.body(of: note), "hi\n- [ ] a\n")
    }
}
