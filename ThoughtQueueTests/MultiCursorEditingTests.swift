import XCTest
import AppKit
@testable import ThoughtQueue

final class MultiCursorEditingTests: XCTestCase {

    typealias M = MultiCursorEditing

    /// Apply edits to `text` and return the new text plus caret locations.
    private func run(_ text: String, _ edits: [M.Edit]) -> (String, [Int]) {
        let plan = M.plan(edits)
        return (M.apply(plan, to: text), plan.carets.map(\.head))
    }

    // MARK: - Pure math

    func testInsertAtEveryCaret() {
        let (text, carets) = run("ab\ncd\nef", M.insertion("X", at: [.caret(1), .caret(4), .caret(7)]))
        XCTAssertEqual(text, "aXb\ncXd\neXf")
        XCTAssertEqual(carets, [2, 6, 10])
    }

    func testInsertReplacesSelections() {
        let cursors = [M.Cursor(range: NSRange(location: 0, length: 2)), M.Cursor(range: NSRange(location: 3, length: 2))]
        let (text, carets) = run("ab\ncd", M.insertion("Z", at: cursors))
        XCTAssertEqual(text, "Z\nZ")
        XCTAssertEqual(carets, [1, 3])
    }

    func testBackspaceAtEveryCaret() {
        let text = "ab\ncd\nef" as NSString
        let (result, carets) = run(text as String, M.deleteBackward(in: text, cursors: [.caret(2), .caret(5), .caret(8)]))
        XCTAssertEqual(result, "a\nc\ne")
        XCTAssertEqual(carets, [1, 3, 5])
    }

    /// At a line start backspace joins the lines; at the very start it does nothing but the
    /// caret survives.
    func testBackspaceAtLineStartAndTextStart() {
        let text = "ab\ncd" as NSString
        let (result, carets) = run(text as String, M.deleteBackward(in: text, cursors: [.caret(0), .caret(3)]))
        XCTAssertEqual(result, "abcd")
        XCTAssertEqual(carets, [0, 2])
    }

    func testBackspaceDeletesAComposedCharacterWhole() {
        let text = "a\u{1F600}" as NSString
        let (result, _) = run(text as String, M.deleteBackward(in: text, cursors: [.caret(text.length)]))
        XCTAssertEqual(result, "a")
    }

    func testCollidingBackspacesMergeIntoOneCaret() {
        let text = "abc" as NSString
        let plan = M.plan(M.deleteBackward(in: text, cursors: [.caret(0), .caret(1)]))
        XCTAssertEqual(M.apply(plan, to: text as String), "bc")
        XCTAssertEqual(plan.carets, [.caret(0)])
    }

    func testOverlappingWordDeletesAreUnioned() {
        let text = "one two" as NSString
        let (result, carets) = run(text as String, M.deleteWordBackward(in: text, cursors: [.caret(5), .caret(7)]))
        XCTAssertEqual(result, "one ")
        XCTAssertEqual(carets, [4])
    }

    func testWordLeftSelectsWordBeforeEachCaret() {
        let text = "foo bar\nbaz qux" as NSString
        let moved = M.move([.caret(7), .caret(15)], in: text, by: .wordLeft, extending: true)
        XCTAssertEqual(moved.map(\.range), [NSRange(location: 4, length: 3), NSRange(location: 12, length: 3)])
        // Extending again keeps growing leftward from the same anchor.
        let again = M.move(moved, in: text, by: .wordLeft, extending: true)
        XCTAssertEqual(again.map(\.range), [NSRange(location: 0, length: 7), NSRange(location: 8, length: 7)])
    }

    func testPlainLeftCollapsesASelection() {
        let text = "abcdef" as NSString
        let moved = M.move([M.Cursor(anchor: 3, head: 1)], in: text, by: .left, extending: false)
        XCTAssertEqual(moved, [.caret(1)])
    }

    func testLineStartEndAndVertical() {
        let text = "abc\nde\nfghi" as NSString
        XCTAssertEqual(M.move([.caret(2), .caret(9)], in: text, by: .lineStart, extending: false).map(\.head), [0, 7])
        XCTAssertEqual(M.move([.caret(1), .caret(5)], in: text, by: .lineEnd, extending: false).map(\.head), [3, 6])
        // Down from column 3 clamps to the shorter line, up from the first line goes to 0.
        XCTAssertEqual(M.move([.caret(3)], in: text, by: .down, extending: false).map(\.head), [6])
        XCTAssertEqual(M.move([.caret(2)], in: text, by: .up, extending: false).map(\.head), [0])
        XCTAssertEqual(M.move([.caret(9)], in: text, by: .down, extending: false).map(\.head), [11])
    }

    func testMergeOverlappingAndDuplicateCursors() {
        let merged = M.merge([.caret(5), .caret(1), .caret(5),
                              M.Cursor(range: NSRange(location: 2, length: 2)), .caret(4)])
        XCTAssertEqual(merged.map(\.range), [NSRange(location: 1, length: 0),
                                             NSRange(location: 2, length: 2),
                                             NSRange(location: 5, length: 0)])
        let adjacent = M.merge([M.Cursor(range: NSRange(location: 0, length: 2)),
                                M.Cursor(range: NSRange(location: 2, length: 2))])
        XCTAssertEqual(adjacent.map(\.range), [NSRange(location: 0, length: 4)])
    }

    // MARK: - View

    /// A raw-mode editor in a window, so it has an undo manager and can be first responder.
    private func makeEditor(_ text: String) -> (ModeSwitchingTextView, NSWindow) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = ModeSwitchingTextView(usingTextLayoutManager: false)
        view.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        view.isRichText = false
        view.allowsUndo = true
        view.isEditable = true
        view.string = text
        window.contentView = view
        return (view, window)
    }

    func testTypingAtThreeCaretsUndoesInOneStep() throws {
        let (view, window) = makeEditor("ab\ncd\nef")
        defer { window.close() }
        view.setCursors([.caret(1), .caret(4), .caret(7)])
        XCTAssertEqual(view.multiCursors?.count, 3)

        let undo = try XCTUnwrap(view.undoManager)
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        view.insertText("X", replacementRange: NSRange(location: NSNotFound, length: 0))
        undo.endUndoGrouping()

        XCTAssertEqual(view.string, "aXb\ncXd\neXf")
        XCTAssertEqual(view.multiCursors?.map(\.head), [2, 6, 10])

        undo.undo()
        XCTAssertEqual(view.string, "ab\ncd\nef")
    }

    func testDeleteBackwardAndWordSelectInView() {
        let (view, window) = makeEditor("foo bar\nbaz qux")
        defer { window.close() }
        view.setCursors([.caret(7), .caret(15)])
        view.moveWordLeftAndModifySelection(nil)
        XCTAssertEqual(view.multiCursors?.map(\.range),
                       [NSRange(location: 4, length: 3), NSRange(location: 12, length: 3)])
        // Both selections are non-empty, so super shows them natively too.
        XCTAssertEqual(view.selectedRanges.count, 2)
        view.deleteBackward(nil)
        XCTAssertEqual(view.string, "foo \nbaz ")
    }

    func testPlainSelectionChangeEndsMultiCursor() {
        let (view, window) = makeEditor("ab\ncd")
        defer { window.close() }
        view.setCursors([.caret(1), .caret(4)])
        XCTAssertNotNil(view.multiCursors)
        view.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertNil(view.multiCursors)
    }

    func testEscapeCollapsesToFirstCursor() {
        let (view, window) = makeEditor("ab\ncd")
        defer { window.close() }
        view.setCursors([.caret(1), .caret(4)])
        view.cancelOperation(nil)
        XCTAssertNil(view.multiCursors)
        XCTAssertEqual(view.selectedRange(), NSRange(location: 1, length: 0))
    }

    /// A straight-down Option-drag: AppKit selects one character per line, which the view
    /// snaps to a caret per line at the drag's starting column.
    func testVerticalOptionDragPlacesACaretPerLine() throws {
        let (view, window) = makeEditor("abcdef\nghijkl\nmnopqr\nstuvwx")
        // Monospaced so column 2 sits at the same x on every line.
        view.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        defer { window.close() }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        let layoutManager = try XCTUnwrap(view.layoutManager)
        layoutManager.ensureLayout(for: try XCTUnwrap(view.textContainer))

        let start = view.convert(try XCTUnwrap(view.caretRect(at: 2)).center, to: nil)
        let end = view.convert(try XCTUnwrap(view.caretRect(at: 23)).center, to: nil)
        func event(_ type: NSEvent.EventType, _ point: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [.option],
                               timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil,
                               eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        NSApp.postEvent(event(.leftMouseDragged, end), atStart: false)
        NSApp.postEvent(event(.leftMouseUp, end), atStart: false)
        view.mouseDown(with: event(.leftMouseDown, start))

        XCTAssertEqual(view.multiCursors?.map(\.range),
                       [2, 9, 16, 23].map { NSRange(location: $0, length: 0) })
        view.insertText("|", replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(view.string, "ab|cdef\ngh|ijkl\nmn|opqr\nst|uvwx")
    }

    /// An Option-drag hands several zero-width ranges to `setSelectedRanges`; super keeps only
    /// one, so the view must remember them all.
    func testZeroWidthRangesFromAppKitAreKept() {
        let (view, window) = makeEditor("ab\ncd\nef")
        defer { window.close() }
        view.setSelectedRanges([1, 4, 7].map { NSValue(range: NSRange(location: $0, length: 0)) },
                               affinity: .downstream, stillSelecting: false)
        XCTAssertEqual(view.multiCursors?.map(\.head), [1, 4, 7])
        XCTAssertNotNil(view.caretRect(at: 4))
    }
}

private extension NSRect {
    var center: NSPoint { NSPoint(x: midX, y: midY) }
}
