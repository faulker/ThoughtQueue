import XCTest
import AppKit
@testable import ThoughtQueue

final class MarkdownRendererTests: XCTestCase {

    // MARK: - Table detection

    func testParseTableBlockDetectsHeaderDelimiterAndRows() {
        let lines = [
            "| Name | Age |",
            "| --- | --- |",
            "| Ada | 36 |",
            "| Alan | 41 |",
        ]
        let table = MarkdownRenderer.parseTableBlock(lines, at: 0)
        XCTAssertNotNil(table)
        XCTAssertEqual(table?.header, ["Name", "Age"])
        XCTAssertEqual(table?.rows, [["Ada", "36"], ["Alan", "41"]])
        XCTAssertEqual(table?.consumed, 4)
        XCTAssertEqual(table?.columnCount, 2)
    }

    func testParseTableBlockWithoutOuterPipes() {
        let lines = [
            "Name | Age",
            "--- | ---",
            "Ada | 36",
        ]
        let table = MarkdownRenderer.parseTableBlock(lines, at: 0)
        XCTAssertEqual(table?.header, ["Name", "Age"])
        XCTAssertEqual(table?.rows, [["Ada", "36"]])
    }

    func testParseTableBlockRequiresDelimiterRow() {
        // Two pipe rows but no `---` delimiter: not a table.
        let lines = [
            "| Name | Age |",
            "| Ada | 36 |",
        ]
        XCTAssertNil(MarkdownRenderer.parseTableBlock(lines, at: 0))
    }

    func testParseTableBlockRejectsPlainParagraphWithPipe() {
        let lines = [
            "use a | b to pipe output",
            "more prose here",
        ]
        XCTAssertNil(MarkdownRenderer.parseTableBlock(lines, at: 0))
    }

    func testParseTableBlockStopsAtFirstNonRow() {
        let lines = [
            "| A | B |",
            "| --- | --- |",
            "| 1 | 2 |",
            "",
            "| 3 | 4 |",
        ]
        let table = MarkdownRenderer.parseTableBlock(lines, at: 0)
        XCTAssertEqual(table?.consumed, 3)        // blank line ends the table
        XCTAssertEqual(table?.rows, [["1", "2"]])
    }

    // MARK: - Alignment

    func testParseDelimiterRowAlignments() {
        let aligns = MarkdownRenderer.parseDelimiterRow("| :--- | :---: | ---: |")
        XCTAssertEqual(aligns, [.leading, .center, .trailing])
    }

    func testParseDelimiterRowRejectsNonDashCells() {
        XCTAssertNil(MarkdownRenderer.parseDelimiterRow("| --- | abc |"))
    }

    // MARK: - Row splitting

    func testSplitRowTrimsAndDropsBorderPipes() {
        XCTAssertEqual(MarkdownRenderer.splitRow("|  a  |  b  |"), ["a", "b"])
        XCTAssertEqual(MarkdownRenderer.splitRow("a | b | c"), ["a", "b", "c"])
    }

    // MARK: - Rendering integration

    func testRenderTableProducesTextTableParagraphs() {
        let markdown = """
        | A | B |
        | --- | --- |
        | 1 | 2 |
        """
        let attributed = MarkdownRenderer.render(markdown)
        // The raw delimiter row must not survive into the rendered output.
        XCTAssertFalse(attributed.string.contains("---"))
        // Cells should carry a paragraph style backed by an NSTextTableBlock.
        var sawTableBlock = false
        attributed.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: attributed.length)) { value, _, _ in
            if let style = value as? NSParagraphStyle, !style.textBlocks.isEmpty {
                sawTableBlock = true
            }
        }
        XCTAssertTrue(sawTableBlock)
        XCTAssertTrue(attributed.string.contains("A"))
        XCTAssertTrue(attributed.string.contains("2"))
    }

    func testRenderLeavesNonTableContentIntact() {
        let attributed = MarkdownRenderer.render("# Heading\n\nplain line")
        XCTAssertTrue(attributed.string.contains("Heading"))
        XCTAssertTrue(attributed.string.contains("plain line"))
    }

    /// Every character must carry a foreground color. An unattributed run (the newline
    /// separators used to leak one) draws black no matter the appearance, and it also
    /// infects raw edit mode, which inherits the first character's attributes.
    func testEveryCharacterCarriesAForegroundColor() {
        let markdown = """

        # Heading
        body **bold** text
        - bullet
        - [x] done
        | A | B |
        | --- | --- |
        | 1 | 2 |
        """
        let attributed = MarkdownRenderer.render(markdown)
        XCTAssertGreaterThan(attributed.length, 0)

        var uncolored: [NSRange] = []
        attributed.enumerateAttribute(.foregroundColor,
                                      in: NSRange(location: 0, length: attributed.length)) { value, range, _ in
            if value as? NSColor == nil { uncolored.append(range) }
        }
        XCTAssertTrue(uncolored.isEmpty, "runs without a foreground color: \(uncolored)")
    }

    /// A note that starts with a blank line renders a separator as its first character;
    /// that character has to be colored, since edit mode copies its attributes.
    func testLeadingBlankLineIsColored() {
        let attributed = MarkdownRenderer.render("\nfirst real line")
        let first = attributed.attributes(at: 0, effectiveRange: nil)
        XCTAssertEqual(first[.foregroundColor] as? NSColor, NSColor.labelColor)
        XCTAssertNotNil(first[.font] as? NSFont)
    }

    // MARK: - Task source-line mapping

    /// Collect (sourceLine, characterOffset) for every distinct task run in a rendered string.
    private func taskSourceLines(_ rendered: NSAttributedString) -> [(line: Int, offset: Int)] {
        var found: [(line: Int, offset: Int)] = []
        rendered.enumerateAttribute(.tqTaskSourceLine,
                                    in: NSRange(location: 0, length: rendered.length)) { value, range, _ in
            guard let line = value as? Int else { return }
            if found.last?.line != line { found.append((line, range.location)) }
        }
        return found
    }

    func testTaskLinesCarryTheirSourceLineIndex() {
        let rendered = MarkdownRenderer.render("- [ ] a\n- [x] b")
        XCTAssertEqual(taskSourceLines(rendered).map(\.line), [0, 1])
    }

    /// The reason the mapping is an attribute rather than arithmetic: a table collapses several
    /// source lines into one rendered block, so rendered position and source line diverge.
    func testTaskSourceLineSurvivesATableAbove() {
        let markdown = [
            "| Name | Age |",
            "| --- | --- |",
            "| Ada | 36 |",
            "| Alan | 41 |",
            "",
            "- [ ] first",
            "- [x] second",
        ].joined(separator: "\n")

        let rendered = MarkdownRenderer.render(markdown)
        let tasks = taskSourceLines(rendered)

        XCTAssertEqual(tasks.map(\.line), [5, 6])
        // Guard against a coincidental pass: the source lines must not equal the rendered
        // character offsets, which is exactly what naive index arithmetic would produce.
        for task in tasks {
            XCTAssertNotEqual(task.line, task.offset)
        }
    }

    func testTaskCheckboxAttributeCoversOnlyTheGutterAndBox() {
        let expected = "  " + MarkdownRenderer.checkboxPlaceholder
        for markdown in ["- [ ] a", "- [x] a"] {
            let rendered = MarkdownRenderer.render(markdown)
            var range = NSRange(location: 0, length: 0)
            // Longest, not effective: the checkbox attachment carries its own attribute, which
            // splits the run without ending the checkbox region.
            let value = rendered.attribute(.tqTaskCheckbox, at: 0,
                                           longestEffectiveRange: &range,
                                           in: NSRange(location: 0, length: rendered.length))
            XCTAssertNotNil(value)
            XCTAssertEqual(range.length, 4)
            XCTAssertEqual((rendered.string as NSString).substring(with: range), expected)
        }
    }

    func testNonTaskLinesCarryNoTaskAttributes() {
        let rendered = MarkdownRenderer.render("# Heading\n- bullet\n1. numbered\nprose")
        let full = NSRange(location: 0, length: rendered.length)

        var sawTaskAttribute = false
        rendered.enumerateAttribute(.tqTaskSourceLine, in: full) { value, _, _ in
            if value != nil { sawTaskAttribute = true }
        }
        rendered.enumerateAttribute(.tqTaskCheckbox, in: full) { value, _, _ in
            if value != nil { sawTaskAttribute = true }
        }
        XCTAssertFalse(sawTaskAttribute)
    }

    func testEmptyTaskLineStillRendersACheckbox() {
        // The state an emptied item is left in; without the relaxed parse it would render as a
        // bullet reading "[ ]".
        let expected = "  " + MarkdownRenderer.checkboxPlaceholder
        XCTAssertEqual(MarkdownRenderer.render("- [ ]").string, expected)
        XCTAssertEqual(MarkdownRenderer.render("- [ ] ").string, expected)
    }

    /// The box is the same drawn control the checklist editor uses, not a text glyph: rendered
    /// markdown used to emit a small system box that visibly did not match.
    func testCheckboxIsADrawnAttachmentMatchingTheChecklistControl() throws {
        for (markdown, checked) in [("- [ ] a", false), ("- [x] a", true)] {
            let rendered = MarkdownRenderer.render(markdown)
            let attachment = try XCTUnwrap(
                rendered.attribute(.attachment, at: 2, effectiveRange: nil) as? NSTextAttachment)
            let cell = try XCTUnwrap(attachment.attachmentCell as? CheckboxAttachmentCell)
            XCTAssertEqual(cell.checked, checked)
        }
    }

    // MARK: - Code

    /// Whether every character in `range` uses a monospaced font.
    private func isMonospaced(_ attributed: NSAttributedString, _ range: NSRange) -> Bool {
        var mono = true
        attributed.enumerateAttribute(.font, in: range) { value, _, _ in
            guard let font = value as? NSFont,
                  font.fontDescriptor.symbolicTraits.contains(.monoSpace) else { mono = false; return }
        }
        return mono
    }

    func testFencedBlockIsLiteralMonospacedAndHidesFences() throws {
        let rendered = MarkdownRenderer.render("before\n```swift\n# x\n- [ ] y\n```\nafter")
        let string = rendered.string as NSString
        XCTAssertFalse(string.contains("`"), "fence markers should not be shown")

        let heading = string.range(of: "# x")
        XCTAssertNotEqual(heading.location, NSNotFound, "markdown inside a fence must stay literal")
        XCTAssertTrue(isMonospaced(rendered, heading))
        XCTAssertNotEqual(string.range(of: "- [ ] y").location, NSNotFound)
        XCTAssertTrue(taskSourceLines(rendered).isEmpty, "a task inside a fence is not a task")

        let style = try XCTUnwrap(rendered.attribute(.paragraphStyle, at: heading.location,
                                                     effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(style.textBlocks.count, 1)
        let after = string.range(of: "after")
        XCTAssertFalse(isMonospaced(rendered, after))
        // One rendered paragraph per source line keeps line mapping intact.
        XCTAssertEqual(rendered.string.components(separatedBy: "\n").count, 6)
    }

    func testFencedBlockSharesOneTextBlock() throws {
        let rendered = MarkdownRenderer.render("```\na\nb\n```")
        let string = rendered.string as NSString
        let a = try XCTUnwrap(rendered.attribute(.paragraphStyle, at: string.range(of: "a").location,
                                                 effectiveRange: nil) as? NSParagraphStyle)
        let b = try XCTUnwrap(rendered.attribute(.paragraphStyle, at: string.range(of: "b").location,
                                                 effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertTrue(a.textBlocks.first === b.textBlocks.first)
    }

    func testTaskAfterFencedBlockKeepsItsSourceLine() {
        let rendered = MarkdownRenderer.render("```\ncode\n```\n- [ ] task")
        XCTAssertEqual(taskSourceLines(rendered).map(\.line), [3])
    }

    func testUnclosedFenceRunsToEndOfDocument() {
        let rendered = MarkdownRenderer.render("```\n# a\n\n- b")
        let string = rendered.string as NSString
        XCTAssertTrue(isMonospaced(rendered, string.range(of: "# a")))
        XCTAssertTrue(isMonospaced(rendered, string.range(of: "- b")))
    }

    func testTildeFenceIsNotClosedByBackticks() {
        let rendered = MarkdownRenderer.render("~~~\n```\n# a\n~~~\n# b")
        let string = rendered.string as NSString
        XCTAssertTrue(isMonospaced(rendered, string.range(of: "# a")))
        XCTAssertNotEqual(string.range(of: "```").location, NSNotFound)
        XCTAssertEqual(string.range(of: "# b").location, NSNotFound, "heading after the fence renders")
    }

    func testInlineCodeIsMonospacedWithBackground() {
        let rendered = MarkdownRenderer.render("run `make test` now")
        let string = rendered.string as NSString
        let code = string.range(of: "make test")
        XCTAssertNotEqual(code.location, NSNotFound)
        XCTAssertTrue(isMonospaced(rendered, code))
        XCTAssertEqual(rendered.attribute(.backgroundColor, at: code.location, effectiveRange: nil) as? NSColor,
                       Theme.codeBackground)
        XCTAssertEqual(rendered.attribute(.foregroundColor, at: code.location, effectiveRange: nil) as? NSColor,
                       Theme.codeText)
        XCTAssertFalse(isMonospaced(rendered, string.range(of: "now")))
        XCTAssertNil(rendered.attribute(.backgroundColor, at: string.range(of: "now").location,
                                        effectiveRange: nil))
    }

    func testCodeCharactersCarryFontAndColor() {
        let rendered = MarkdownRenderer.render("```\nx\n\n```\na `b` c\n```")
        let full = NSRange(location: 0, length: rendered.length)
        var missing: [NSRange] = []
        rendered.enumerateAttributes(in: full) { attrs, range, _ in
            if attrs[.font] == nil || attrs[.foregroundColor] == nil { missing.append(range) }
        }
        XCTAssertTrue(missing.isEmpty, "runs missing font or color: \(missing)")
    }

    // MARK: - Copy payloads

    func testFencedCopyPayloadOmitsFences() {
        let lines = ["```swift", "let x = 1", "print(x)", "```"]
        XCTAssertEqual(MarkdownRenderer.fencedCopyPayload(lines, openingAt: 0, marker: "```"),
                       "let x = 1\nprint(x)")
    }

    func testUnclosedFenceCopyPayloadRunsToTheEnd() {
        let lines = ["```", "keep", "going"]
        XCTAssertEqual(MarkdownRenderer.fencedCopyPayload(lines, openingAt: 0, marker: "```"),
                       "keep\ngoing")
    }

    func testCopyTargetsCarryFencedAndInlineSource() {
        let rendered = MarkdownRenderer.render("```\nlet x = 1\n```\nrun `make test` now")
        let targets = MarkdownRenderer.copyTargets(in: rendered)
        XCTAssertEqual(targets.filter { $0.kind == .fenced }.map(\.payload), ["let x = 1"])
        XCTAssertEqual(targets.filter { $0.kind == .inline }.map(\.payload), ["make test"])
    }

    func testRenderedViewOverlaysCopyButtonsForCode() {
        let textView = ModeSwitchingTextView(usingTextLayoutManager: false)
        textView.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        textView.isEditable = false
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude)
        let rendered = MarkdownRenderer.render("```\nhello\n```\nrun `make test`")
        textView.textStorage?.setAttributedString(rendered)
        textView.refreshCodeCopyButtons()

        XCTAssertEqual(Set(textView.codeCopyPayloads), ["hello", "make test"])
    }

    /// Swapping the buttons on every layout pass dirties the window's constraints each time, which
    /// loops until AppKit throws. An unchanged note must keep the very same button views.
    func testLayoutReusesCopyButtonsWhenNothingChanged() {
        let textView = ModeSwitchingTextView(usingTextLayoutManager: false)
        textView.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        textView.isEditable = false
        textView.textStorage?.setAttributedString(MarkdownRenderer.render("```\nhello\n```\nrun `make test`"))
        textView.refreshCodeCopyButtons()
        let before = textView.subviews.filter { $0 is CodeCopyButton }.map(ObjectIdentifier.init)
        XCTAssertEqual(before.count, 2)

        textView.layout()
        textView.setFrameSize(NSSize(width: 200, height: 300))

        let after = textView.subviews.filter { $0 is CodeCopyButton }.map(ObjectIdentifier.init)
        XCTAssertEqual(before, after)
    }

    /// New text must still replace the buttons, payloads included.
    func testCopyButtonsFollowChangedCode() {
        let textView = ModeSwitchingTextView(usingTextLayoutManager: false)
        textView.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        textView.isEditable = false
        textView.textStorage?.setAttributedString(MarkdownRenderer.render("`one` and `two`"))
        textView.refreshCodeCopyButtons()
        textView.textStorage?.setAttributedString(MarkdownRenderer.render("`three`"))
        textView.refreshCodeCopyButtons()

        XCTAssertEqual(textView.codeCopyPayloads, ["three"])
        XCTAssertEqual(textView.subviews.filter { $0 is CodeCopyButton }.count, 1)
    }

    func testEditModeHidesCopyButtons() {
        let textView = ModeSwitchingTextView(usingTextLayoutManager: false)
        textView.frame = NSRect(x: 0, y: 0, width: 400, height: 300)
        textView.isEditable = false
        textView.textStorage?.setAttributedString(MarkdownRenderer.render("`code`"))
        textView.refreshCodeCopyButtons()
        XCTAssertFalse(textView.codeCopyPayloads.isEmpty)

        textView.isEditable = true
        textView.string = "`code`"
        textView.refreshCodeCopyButtons()
        XCTAssertTrue(textView.codeCopyPayloads.isEmpty)
    }
}
