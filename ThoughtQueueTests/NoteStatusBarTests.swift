import XCTest
import AppKit
@testable import ThoughtQueue

/// The note window's bottom status bar: last-updated sits on the right, with live counts.
final class NoteStatusBarTests: XCTestCase {
    private var tempRoot: URL!
    private var savedEditMode: NoteEditMode!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("tq-status-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        NoteStore.shared.rootURL = tempRoot
        savedEditMode = PreferencesManager.shared.noteEditMode
        PreferencesManager.shared.noteEditMode = .doubleClick
    }

    override func tearDownWithError() throws {
        PreferencesManager.shared.noteEditMode = savedEditMode
        try? FileManager.default.removeItem(at: tempRoot)
        NoteStore.shared.rootURL = nil
    }

    private func makeEditor(body: String, startInEditMode: Bool = false,
                            docType: NoteDocType? = .markdown) throws -> (NoteEditorViewController, Note) {
        let note = try XCTUnwrap(NoteStore.shared.createNote(title: "Status", body: body,
                                                             category: nil, docType: docType))
        let vc = NoteEditorViewController(note: note, startInEditMode: startInEditMode)
        _ = vc.view
        return (vc, note)
    }

    func testMarkdownNoteShowsCountsAndUpdatedTimeOnTheRight() throws {
        let (vc, note) = try makeEditor(body: "hello world\n")

        XCTAssertEqual(vc.statusLeftText, "Markdown · 2 lines")
        XCTAssertEqual(vc.statusRightText,
                       "2 words · 12 characters · Updated \(RelativeTime.string(from: note.modifiedAt))")
    }

    func testTypingUpdatesCountsAndMarksUnsaved() throws {
        let (vc, _) = try makeEditor(body: "hello", startInEditMode: true)

        vc.textView.string = "hello world"
        vc.textDidChange(Notification(name: NSText.didChangeNotification, object: vc.textView))

        XCTAssertEqual(vc.statusLeftText, "Markdown · 1 line · Unsaved")
        XCTAssertTrue(vc.statusRightText.hasPrefix("2 words · 11 characters · Updated "))
    }

    func testSavingClearsUnsaved() throws {
        let (vc, _) = try makeEditor(body: "hello", startInEditMode: true)
        vc.textView.string = "hello world"
        vc.textDidChange(Notification(name: NSText.didChangeNotification, object: vc.textView))

        XCTAssertTrue(vc.saveIfDirty())
        XCTAssertEqual(vc.statusLeftText, "Markdown · 1 line")
        XCTAssertTrue(vc.statusRightText.contains("Updated "))
    }

    func testChecklistShowsProgressAndVisibleCounts() throws {
        let (vc, note) = try makeEditor(body: "- [ ] milk\n- [x] eggs\n", docType: .checklist)

        XCTAssertEqual(vc.contentMode, .checklist)
        XCTAssertEqual(vc.statusLeftText, "List · 1 of 2 done")
        XCTAssertEqual(vc.statusRightText,
                       "2 words · 8 characters · Updated \(RelativeTime.string(from: note.modifiedAt))")
    }

    func testTickingAChecklistItemUpdatesProgress() throws {
        let (vc, _) = try makeEditor(body: "- [ ] milk\n- [x] eggs\n", docType: .checklist)

        XCTAssertTrue(vc.checklist.toggleRow(at: 0))

        XCTAssertEqual(vc.statusLeftText, "List · 2 of 2 done")
    }

    func testStatusBarSitsAtTheBottomWithUpdatedTimeOnTheRight() throws {
        let (vc, _) = try makeEditor(body: "hello world\n")
        let window = NSWindow(contentViewController: vc)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.setContentSize(NSSize(width: 480, height: 360))
        window.layoutIfNeeded()
        vc.view.layoutSubtreeIfNeeded()

        let bar = try XCTUnwrap(vc.view.subviews.first { $0.identifier?.rawValue == "statusBar" })
        XCTAssertEqual(bar.frame.minY, 0, accuracy: 0.5)
        let scrollMinY = try XCTUnwrap(vc.textView.enclosingScrollView).frame.minY
        XCTAssertEqual(bar.frame.maxY, scrollMinY, accuracy: 0.5)

        let right = try XCTUnwrap(bar.subviews.compactMap { $0 as? NSTextField }.first {
            $0.alignment == .right
        })
        XCTAssertGreaterThan(right.frame.midX, bar.bounds.midX)
        XCTAssertTrue(right.stringValue.contains("Updated "))
        XCTAssertFalse(vc.view.subviews.contains { ($0 as? NSTextField)?.stringValue.hasPrefix("Updated ") == true },
                       "the old header updated label should be gone")
    }
}
