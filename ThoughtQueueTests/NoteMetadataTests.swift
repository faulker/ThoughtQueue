import XCTest
import AppKit
@testable import ThoughtQueue

/// Covers the explicit document-type metadata: that it is recorded, that it beats content
/// inference, that it follows a note through renames, moves and category edits, and that a
/// store with no metadata file still behaves exactly as it did before.
final class NoteMetadataTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("tq-meta-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        NoteStore.shared.rootURL = tempRoot
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
        NoteStore.shared.rootURL = nil
    }

    // MARK: - Pure helpers

    func testKeyIsStoreRelative() {
        let root = URL(fileURLWithPath: "/tmp/store")
        XCTAssertEqual(NoteMetadataStore.key(for: root.appendingPathComponent("a.md"), root: root), "a.md")
        XCTAssertEqual(NoteMetadataStore.key(for: root.appendingPathComponent("Work/a.md"), root: root),
                       "Work/a.md")
    }

    func testKeyRejectsPathsOutsideTheRoot() {
        let root = URL(fileURLWithPath: "/tmp/store")
        XCTAssertNil(NoteMetadataStore.key(for: URL(fileURLWithPath: "/tmp/other/a.md"), root: root))
        XCTAssertNil(NoteMetadataStore.key(for: root, root: root))
    }

    func testResolveReturnsTheRecordedType() {
        XCTAssertEqual(NoteMetadataStore.resolve(explicit: .markdown), .markdown)
        XCTAssertEqual(NoteMetadataStore.resolve(explicit: .checklist), .checklist)
    }

    /// Content is never consulted: a note is a list because it was declared one.
    func testResolveDefaultsToMarkdownWhenNothingIsRecorded() {
        XCTAssertEqual(NoteMetadataStore.resolve(explicit: nil), .markdown)
    }

    // MARK: - Recording

    func testCreateNoteRecordsTheRequestedType() throws {
        let note = try XCTUnwrap(NoteStore.shared.createNote(title: "A", body: "", category: nil,
                                                             docType: .markdown))
        XCTAssertEqual(NoteMetadataStore.shared.docType(for: note.url), .markdown)
        XCTAssertEqual(NoteStore.shared.docType(of: note), .markdown)
    }

    /// The reported bug: a scratch note that happens to be nothing but task lines is not a
    /// checklist, and no reading of its bytes can say otherwise.
    func testANoteWithNoRecordedTypeIsAMarkdownDocument() throws {
        let note = try XCTUnwrap(NoteStore.shared.createNote(title: "A", body: "- [ ] a\n", category: nil))
        XCTAssertNil(NoteMetadataStore.shared.docType(for: note.url))
        XCTAssertEqual(NoteStore.shared.docType(of: note), .markdown)
    }

    /// The bug this metadata exists for: typing a checkbox as the first line of a prose note
    /// used to turn it into a checklist on the next open.
    func testACheckboxTypedIntoAMarkdownNoteDoesNotConvertIt() throws {
        let note = try XCTUnwrap(NoteStore.shared.createNote(title: "Notes", body: "", category: nil,
                                                             docType: .markdown))
        XCTAssertTrue(NoteStore.shared.updateBody(of: note, body: "- [ ] milk\n"))
        XCTAssertEqual(NoteStore.shared.docType(of: note), .markdown)
    }

    func testSettingTheTypeToNilFallsBackToMarkdown() throws {
        let note = try XCTUnwrap(NoteStore.shared.createNote(title: "A", body: "- [ ] a\n",
                                                             category: nil, docType: .checklist))
        NoteStore.shared.setDocType(nil, of: note)
        XCTAssertNil(NoteMetadataStore.shared.docType(for: note.url))
        XCTAssertEqual(NoteStore.shared.docType(of: note), .markdown)
    }

    // MARK: - Persistence

    func testTheTypeIsWrittenToAHiddenSidecarNotTheNote() throws {
        let note = try XCTUnwrap(NoteStore.shared.createNote(title: "A", body: "body", category: nil,
                                                             docType: .checklist))
        let sidecar = tempRoot
            .appendingPathComponent(NoteMetadataStore.folderName, isDirectory: true)
            .appendingPathComponent(NoteMetadataStore.fileName)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sidecar.path))
        XCTAssertEqual(try String(contentsOf: note.url, encoding: .utf8), "body",
                       "the note's own bytes must be untouched")
    }

    func testTheSidecarSurvivesAReload() throws {
        let note = try XCTUnwrap(NoteStore.shared.createNote(title: "A", body: "x", category: nil,
                                                             docType: .checklist))
        NoteMetadataStore.shared.invalidateCache()
        XCTAssertEqual(NoteMetadataStore.shared.docType(for: note.url), .checklist)
    }

    /// The sidecar lives in a hidden folder, so it can never be mistaken for a category.
    func testTheSidecarFolderIsNotACategory() throws {
        _ = NoteStore.shared.createNote(title: "A", body: "x", category: nil, docType: .checklist)
        XCTAssertFalse(NoteStore.shared.categories().contains(NoteMetadataStore.folderName))
    }

    // MARK: - Following the file

    func testRenameCarriesTheType() throws {
        let note = try XCTUnwrap(NoteStore.shared.createNote(title: "Before", body: "x", category: nil,
                                                             docType: .checklist))
        let renamed = try XCTUnwrap(NoteStore.shared.rename(note, to: "After"))
        XCTAssertEqual(NoteMetadataStore.shared.docType(for: renamed.url), .checklist)
        XCTAssertNil(NoteMetadataStore.shared.docType(for: note.url))
    }

    func testMoveCarriesTheType() throws {
        let note = try XCTUnwrap(NoteStore.shared.createNote(title: "A", body: "x", category: nil,
                                                             docType: .markdown))
        let moved = try XCTUnwrap(NoteStore.shared.move(note, to: "Work"))
        XCTAssertEqual(NoteMetadataStore.shared.docType(for: moved.url), .markdown)
    }

    func testDeleteForgetsTheType() throws {
        let note = try XCTUnwrap(NoteStore.shared.createNote(title: "A", body: "x", category: nil,
                                                             docType: .checklist))
        XCTAssertTrue(NoteStore.shared.delete(note))
        XCTAssertNil(NoteMetadataStore.shared.docType(for: note.url))
    }

    func testCloneCarriesTheType() throws {
        let note = try XCTUnwrap(NoteStore.shared.createNote(title: "A", body: "- [ ] a\n",
                                                             category: nil, docType: .markdown))
        let copy = try XCTUnwrap(NoteStore.shared.clone(note))
        XCTAssertEqual(NoteMetadataStore.shared.docType(for: copy.url), .markdown)
    }

    func testRenamingACategoryReKeysItsNotes() throws {
        let note = try XCTUnwrap(NoteStore.shared.createNote(title: "A", body: "x", category: "Old",
                                                             docType: .checklist))
        XCTAssertTrue(NoteStore.shared.renameCategory("Old", to: "New"))
        let moved = tempRoot.appendingPathComponent("New/\(note.url.lastPathComponent)")
        XCTAssertEqual(NoteMetadataStore.shared.docType(for: moved), .checklist)
    }

    func testDeletingACategoryKeepsTheTypeWithTheRelocatedNote() throws {
        let note = try XCTUnwrap(NoteStore.shared.createNote(title: "A", body: "x", category: "Temp",
                                                             docType: .checklist))
        XCTAssertTrue(NoteStore.shared.deleteCategory("Temp"))
        let relocated = tempRoot.appendingPathComponent(note.url.lastPathComponent)
        XCTAssertEqual(NoteMetadataStore.shared.docType(for: relocated), .checklist)
    }

    // MARK: - Archived folders

    /// A folder named Archive is still a normal category until the user flags it.
    func testAFolderNamedArchiveIsVisibleUntilFlagged() throws {
        _ = try XCTUnwrap(NoteStore.shared.createNote(title: "A", body: "x", category: "Archive"))
        XCTAssertFalse(NoteStore.shared.isArchived(category: "Archive"))
        XCTAssertEqual(NoteStore.shared.visibleNotes().count, 1)
    }

    func testArchivedFolderNotesStayOnDiskButLeaveVisibleNotes() throws {
        let keep = try XCTUnwrap(NoteStore.shared.createNote(title: "Keep", body: "x", category: "Work"))
        let hidden = try XCTUnwrap(NoteStore.shared.createNote(title: "Old", body: "x", category: "Done"))
        XCTAssertTrue(NoteStore.shared.setArchived(true, category: "Done"))
        XCTAssertTrue(NoteStore.shared.isArchived(category: "Done"))
        XCTAssertFalse(NoteStore.shared.isArchived(category: "Work"))

        let visibleTitles = Set(NoteStore.shared.visibleNotes().map(\.title))
        XCTAssertEqual(visibleTitles, [keep.title])
        XCTAssertEqual(NoteStore.shared.allNotes().count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: hidden.url.path))
    }

    func testClearingTheArchiveFlagBringsNotesBack() throws {
        _ = try XCTUnwrap(NoteStore.shared.createNote(title: "A", body: "x", category: "Done"))
        XCTAssertTrue(NoteStore.shared.setArchived(true, category: "Done"))
        XCTAssertTrue(NoteStore.shared.visibleNotes().isEmpty)
        XCTAssertTrue(NoteStore.shared.setArchived(false, category: "Done"))
        XCTAssertEqual(NoteStore.shared.visibleNotes().count, 1)
    }

    func testUncategorizedCannotBeArchived() {
        XCTAssertFalse(NoteStore.shared.setArchived(true, category: Note.uncategorized))
        XCTAssertFalse(NoteStore.shared.isArchived(category: nil))
    }

    func testRenamingAnArchivedCategoryKeepsTheFlag() throws {
        _ = try XCTUnwrap(NoteStore.shared.createNote(title: "A", body: "x", category: "Old"))
        XCTAssertTrue(NoteStore.shared.setArchived(true, category: "Old"))
        XCTAssertTrue(NoteStore.shared.renameCategory("Old", to: "New"))
        XCTAssertTrue(NoteStore.shared.isArchived(category: "New"))
        XCTAssertFalse(NoteStore.shared.isArchived(category: "Old"))
        XCTAssertTrue(NoteStore.shared.visibleNotes().isEmpty)
    }

    func testDeletingAnArchivedCategoryDropsTheFlagAndShowsRelocatedNotes() throws {
        _ = try XCTUnwrap(NoteStore.shared.createNote(title: "A", body: "x", category: "Temp"))
        XCTAssertTrue(NoteStore.shared.setArchived(true, category: "Temp"))
        XCTAssertTrue(NoteStore.shared.deleteCategory("Temp"))
        XCTAssertFalse(NoteStore.shared.isArchived(category: "Temp"))
        XCTAssertEqual(NoteStore.shared.visibleNotes().count, 1)
    }

    /// An empty archived folder must not leave a ghost flag that re-applies if the name is reused.
    func testDeletingAnEmptyArchivedFolderForgetsTheFlag() {
        XCTAssertTrue(NoteStore.shared.createCategory("Done"))
        XCTAssertTrue(NoteStore.shared.setArchived(true, category: "Done"))
        XCTAssertTrue(NoteStore.shared.deleteCategory("Done"))
        XCTAssertTrue(NoteStore.shared.createCategory("Done"))
        XCTAssertFalse(NoteStore.shared.isArchived(category: "Done"))
    }

    /// Files written before folder flags existed must still load note types.
    func testOldSidecarWithoutFoldersStillLoadsNoteTypes() throws {
        let note = try XCTUnwrap(NoteStore.shared.createNote(title: "A", body: "x", category: nil,
                                                             docType: .checklist))
        let sidecar = tempRoot
            .appendingPathComponent(NoteMetadataStore.folderName, isDirectory: true)
            .appendingPathComponent(NoteMetadataStore.fileName)
        let legacy = """
        {
          "notes" : {
            "a.md" : {
              "type" : "checklist"
            }
          },
          "version" : 1
        }
        """
        try legacy.write(to: sidecar, atomically: true, encoding: .utf8)
        NoteMetadataStore.shared.invalidateCache()
        XCTAssertEqual(NoteMetadataStore.shared.docType(for: note.url), .checklist)
        XCTAssertFalse(NoteStore.shared.isArchived(category: "Done"))
    }
    // MARK: - Category colors

    private var sidecarURL: URL {
        tempRoot.appendingPathComponent(NoteMetadataStore.folderName, isDirectory: true)
            .appendingPathComponent(NoteMetadataStore.fileName)
    }

    func testSetAndClearCategoryColor() throws {
        XCTAssertTrue(NoteStore.shared.createCategory("Work"))
        XCTAssertNil(NoteStore.shared.categoryColor(category: "Work"))
        XCTAssertTrue(NoteStore.shared.setCategoryColor(.teal, category: "Work"))
        XCTAssertEqual(NoteStore.shared.categoryColor(category: "Work"), .teal)
        XCTAssertTrue(NoteStore.shared.setCategoryColor(nil, category: "Work"))
        XCTAssertNil(NoteStore.shared.categoryColor(category: "Work"))
        // The emptied entry is dropped rather than left as `{}`.
        let text = try String(contentsOf: sidecarURL, encoding: .utf8)
        XCTAssertFalse(text.contains("folders"))
    }

    func testUncategorizedHasNoColor() {
        XCTAssertFalse(NoteStore.shared.setCategoryColor(.red, category: Note.uncategorized))
        XCTAssertNil(NoteStore.shared.categoryColor(category: nil))
    }

    func testColorSurvivesRenameAndSitsBesideTheArchiveFlag() throws {
        XCTAssertTrue(NoteStore.shared.createCategory("Old"))
        XCTAssertTrue(NoteStore.shared.setCategoryColor(.purple, category: "Old"))
        XCTAssertTrue(NoteStore.shared.setArchived(true, category: "Old"))
        XCTAssertTrue(NoteStore.shared.renameCategory("Old", to: "New"))
        XCTAssertEqual(NoteStore.shared.categoryColor(category: "New"), .purple)
        XCTAssertTrue(NoteStore.shared.isArchived(category: "New"))
        XCTAssertNil(NoteStore.shared.categoryColor(category: "Old"))
        // Clearing the archive flag keeps the color.
        XCTAssertTrue(NoteStore.shared.setArchived(false, category: "New"))
        XCTAssertEqual(NoteStore.shared.categoryColor(category: "New"), .purple)
    }

    func testDeletingACategoryDropsItsColor() {
        XCTAssertTrue(NoteStore.shared.createCategory("Temp"))
        XCTAssertTrue(NoteStore.shared.setCategoryColor(.red, category: "Temp"))
        XCTAssertTrue(NoteStore.shared.deleteCategory("Temp"))
        XCTAssertTrue(NoteStore.shared.createCategory("Temp"))
        XCTAssertNil(NoteStore.shared.categoryColor(category: "Temp"))
    }

    /// A color name this build does not know reads as automatic, does not break the rest of the
    /// file, and survives an unrelated rewrite.
    func testUnknownColorNameDecodesAsNilAndIsKept() throws {
        XCTAssertTrue(NoteStore.shared.createCategory("Work"))
        try FileManager.default.createDirectory(at: sidecarURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let file = """
        {"version":1,"notes":{},"folders":{"Work":{"archived":true,"color":"chartreuse"}}}
        """
        try file.write(to: sidecarURL, atomically: true, encoding: .utf8)
        NoteMetadataStore.shared.invalidateCache()
        XCTAssertNil(NoteStore.shared.categoryColor(category: "Work"))
        XCTAssertTrue(NoteStore.shared.isArchived(category: "Work"))
        let note = try XCTUnwrap(NoteStore.shared.createNote(title: "A", body: "", category: nil, docType: .checklist))
        XCTAssertEqual(NoteStore.shared.docType(of: note), .checklist)
        XCTAssertTrue(try String(contentsOf: sidecarURL, encoding: .utf8).contains("chartreuse"))
    }

    /// The exact bytes the Android encoder must reproduce (see `NoteMetadataTest` on Android).
    func testFolderEntryEncodesArchivedBeforeColor() throws {
        XCTAssertTrue(NoteStore.shared.createCategory("Old Stuff"))
        XCTAssertTrue(NoteStore.shared.setArchived(true, category: "Old Stuff"))
        XCTAssertTrue(NoteStore.shared.setCategoryColor(.teal, category: "Old Stuff"))
        let expected = """
        {
          "folders" : {
            "Old Stuff" : {
              "archived" : true,
              "color" : "teal"
            }
          },
          "notes" : {

          },
          "version" : 1
        }
        """
        XCTAssertEqual(try String(contentsOf: sidecarURL, encoding: .utf8), expected)
    }

    /// The category manager's color menu lists Automatic plus every preset, checks the current
    /// choice, and picking an item records it.
    func testCategoryManagerColorMenuPicksAndChecks() throws {
        XCTAssertTrue(NoteStore.shared.createCategory("Work"))
        let manager = CategoryManagerWindowController.shared
        var menu = manager.colorMenu(for: "Work")
        let titles = menu.items.filter { !$0.isSeparatorItem }.map(\.title)
        XCTAssertEqual(titles, ["Automatic"] + CategoryColor.allCases.map(\.displayName))
        XCTAssertEqual(menu.items.first?.state, .on)

        let green = try XCTUnwrap(menu.items.first { $0.title == "Green" })
        manager.pickColor(green)
        XCTAssertEqual(NoteStore.shared.categoryColor(category: "Work"), .green)
        menu = manager.colorMenu(for: "Work")
        XCTAssertEqual(menu.items.first { $0.title == "Green" }?.state, .on)
        XCTAssertEqual(menu.items.first?.state, .off)

        manager.pickColor(try XCTUnwrap(menu.items.first))
        XCTAssertNil(NoteStore.shared.categoryColor(category: "Work"))
    }

    func testThemeCategoryColorUsesTheStoredPreset() throws {
        XCTAssertTrue(NoteStore.shared.createCategory("Work"))
        XCTAssertTrue(NoteStore.shared.setCategoryColor(.blue, category: "Work"))
        let light = NSAppearance(named: .aqua)!
        var got: NSColor!, want: NSColor!
        light.performAsCurrentDrawingAppearance {
            got = Theme.categoryColor(for: "Work").usingColorSpace(.sRGB)
            want = CategoryColor.blue.textColor.usingColorSpace(.sRGB)
        }
        XCTAssertEqual(got, want)
        XCTAssertTrue(NoteStore.shared.setCategoryColor(nil, category: "Work"))
        light.performAsCurrentDrawingAppearance {
            got = Theme.categoryColor(for: "Work").usingColorSpace(.sRGB)
            want = Theme.categoryTint(for: "Work").foreground.usingColorSpace(.sRGB)
        }
        XCTAssertEqual(got, want)
    }
}
