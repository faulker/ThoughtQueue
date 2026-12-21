import Cocoa

extension NSAttributedString.Key {
    /// Zero-based index of the *source* markdown line a rendered task came from, carried on the
    /// whole rendered task line. Rendered position is not the source line: a table collapses
    /// several source lines into one block, so this attribute is the mapping click handling uses.
    static let tqTaskSourceLine = NSAttributedString.Key("tqTaskSourceLine")
    /// Marks the gutter plus box-glyph run, which is the primary click target.
    static let tqTaskCheckbox = NSAttributedString.Key("tqTaskCheckbox")
    /// Integer id shared by every paragraph of one fenced code block.
    static let tqFencedBlockID = NSAttributedString.Key("tqFencedBlockID")
    /// Inner source of a fenced block (fences omitted), carried on each of its paragraphs.
    static let tqFencedCode = NSAttributedString.Key("tqFencedCode")
    /// Source text of an inline code span, backticks omitted.
    static let tqInlineCode = NSAttributedString.Key("tqInlineCode")
}

/// Draws the same box `ThemedCheckbox` draws, inline in rendered markdown.
///
/// An attachment *cell* rather than a baked NSImage: it draws inside the text view's own
/// drawing context, so `Theme`'s light/dark color pairs resolve against the current appearance
/// on every redraw instead of being frozen at render time.
final class CheckboxAttachmentCell: NSTextAttachmentCell {
    let checked: Bool
    private let side: CGFloat
    /// How far below the baseline the box hangs, so it centres on the text's cap height.
    private let descent: CGFloat

    init(checked: Bool, font: NSFont) {
        self.checked = checked
        let side = CheckboxGlyph.side(forPointSize: font.pointSize)
        self.side = side
        self.descent = max((side - font.capHeight) / 2, 0)
        super.init()
    }

    required init(coder: NSCoder) { fatalError() }

    override func cellSize() -> NSSize { NSSize(width: side + 2, height: side) }

    override func cellBaselineOffset() -> NSPoint { NSPoint(x: 0, y: -descent) }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?) {
        CheckboxGlyph.draw(in: cellFrame, side: side, checked: checked,
                           hovering: false, flipped: controlView?.isFlipped ?? false)
    }
}

/// Renders block-level markdown to an NSAttributedString for read-only display.
/// Apple's `NSAttributedString(markdown:)` flattens block structure (headings/lists become
/// plain text). This renderer handles the blocks ThoughtQueue actually uses: headings,
/// bullet/numbered lists, and `- [ ]` / `- [x]` task checkboxes (the meeting-todos case).
/// Inline emphasis within a line is delegated to the system markdown parser.
enum MarkdownRenderer {

    /// Render `markdown` into an attributed string with block-level structure, using `baseFont`
    /// as the body font. Headings are scaled relative to the base size and bolded.
    static func render(_ markdown: String, baseFont: NSFont = .systemFont(ofSize: 13)) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let lines = markdown.components(separatedBy: "\n")

        // The open fenced code block, if any: its opening marker (``` or ~~~), the one text
        // block every paragraph of it shares, a stable id, and the inner source to copy.
        var fence: (marker: String, block: NSTextTableBlock, id: Int, inner: String)?
        var nextFenceID = 0

        var index = 0
        while index < lines.count {
            // Fenced code: every line, fences included, is one paragraph so source line N is
            // still rendered paragraph N (task click mapping relies on that). Content is literal.
            if let open = fence {
                let closes = isClosingFence(lines[index], marker: open.marker)
                let text = closes ? "" : lines[index]
                let isLast = index == lines.count - 1
                result.append(renderCodeLine(text, isFence: closes, block: open.block,
                                             baseFont: baseFont, newline: !isLast,
                                             blockID: open.id, copyPayload: open.inner))
                if closes { fence = nil }
                index += 1
                continue
            }
            if let marker = openingFenceMarker(lines[index]) {
                let block = codeBlock()
                let inner = fencedCopyPayload(lines, openingAt: index, marker: marker)
                let id = nextFenceID
                nextFenceID += 1
                fence = (marker, block, id, inner)
                let isLast = index == lines.count - 1
                result.append(renderCodeLine("", isFence: true, block: block,
                                             baseFont: baseFont, newline: !isLast,
                                             blockID: id, copyPayload: inner))
                index += 1
                continue
            }

            // GFM tables span multiple lines (header, delimiter, data rows). Detect and render
            // the whole block as a real NSTextTable before falling back to line-at-a-time.
            if let table = parseTableBlock(lines, at: index) {
                // Cells terminate their own paragraphs, so the table already ends with a newline;
                // no extra separator is needed before the next block.
                result.append(renderTable(table, baseFont: baseFont))
                index += table.consumed
                continue
            }

            let attributed = renderLine(lines[index], baseFont: baseFont, sourceLine: index)
            result.append(attributed)
            if index < lines.count - 1 {
                // Attribute the separator: an unattributed run leaks into raw edit mode,
                // where replacing the text inherits the first character's attributes.
                result.append(NSAttributedString(string: "\n", attributes: [
                    .font: baseFont,
                    .foregroundColor: NSColor.labelColor,
                ]))
            }
            index += 1
        }
        return result
    }

    /// The character a checkbox occupies in the rendered string: an attachment, not a box
    /// glyph, so the drawn box matches the checklist editor's exactly. Two UTF-16 units wide
    /// with its trailing space, the same as the `\u{2610} ` it replaced, so gutter offsets
    /// stamped by callers are unchanged.
    static let checkboxPlaceholder = "\u{FFFC} "

    /// A themed checkbox plus its trailing space, as an attributed run.
    static func checkbox(checked: Bool, baseFont: NSFont) -> NSAttributedString {
        let attachment = NSTextAttachment()
        attachment.attachmentCell = CheckboxAttachmentCell(checked: checked, font: baseFont)
        let run = NSMutableAttributedString(attachment: attachment)
        run.append(NSAttributedString(string: " "))
        run.addAttributes([.font: baseFont, .foregroundColor: NSColor.labelColor],
                          range: NSRange(location: 0, length: run.length))
        return run
    }

    /// Render a single line as a block element.
    private static func renderLine(_ line: String, baseFont: NSFont, sourceLine: Int) -> NSAttributedString {
        let trimmed = line.trimmingCharacters(in: .whitespaces)

        // Task checkboxes: - [ ] / - [x]  (rendered with a visible box glyph).
        if let task = parseTask(trimmed) {
            let box = checkbox(checked: task.checked, baseFont: baseFont)
            let body = inline(task.text, baseFont: baseFont)
            let combined = NSMutableAttributedString(attributedString: box)
            if task.checked {
                body.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue,
                                  range: NSRange(location: 0, length: body.length))
                body.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor,
                                  range: NSRange(location: 0, length: body.length))
            }
            combined.append(body)

            // Stamp the source line over the whole item (so a checklist can make the entire row
            // a target) and mark the gutter plus box separately (the always-clickable part).
            let wrapped = NSMutableAttributedString(attributedString: prefixed("  ", combined, baseFont: baseFont))
            let gutterLength = ("  " as NSString).length + box.length
            wrapped.addAttribute(.tqTaskSourceLine, value: sourceLine,
                                 range: NSRange(location: 0, length: wrapped.length))
            wrapped.addAttribute(.tqTaskCheckbox, value: true,
                                 range: NSRange(location: 0, length: min(gutterLength, wrapped.length)))
            return wrapped
        }

        // Headings: #, ##, ### ...
        if let heading = parseHeading(trimmed) {
            let multiplier: CGFloat
            switch heading.level {
            case 1: multiplier = 1.7
            case 2: multiplier = 1.4
            case 3: multiplier = 1.22
            default: multiplier = 1.08
            }
            let headingFont = bold(sized(baseFont, baseFont.pointSize * multiplier))
            let body = inline(heading.text, baseFont: baseFont)
            body.addAttributes([.font: headingFont],
                               range: NSRange(location: 0, length: body.length))
            return body
        }

        // Bullet list: -, *, +
        if let bullet = parseBullet(trimmed) {
            let body = inline(bullet, baseFont: baseFont)
            return prefixed("  \u{2022} ", body, baseFont: baseFont)
        }

        // Numbered list: 1. 2) etc.
        if let numbered = parseNumbered(trimmed) {
            let body = inline(numbered.text, baseFont: baseFont)
            return prefixed("  \(numbered.number). ", body, baseFont: baseFont)
        }

        // Plain paragraph (inline emphasis preserved).
        return inline(line, baseFont: baseFont)
    }

    // MARK: - Fenced code (internal for testing)

    /// The fence marker (```` ``` ```` or `~~~`) if `line` opens a fenced code block, else nil.
    /// An info string after the marker (```` ```swift ````) is allowed and ignored.
    static func openingFenceMarker(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("```") { return "```" }
        if trimmed.hasPrefix("~~~") { return "~~~" }
        return nil
    }

    /// Whether `line` closes a block opened with `marker`: only the same fence character
    /// (three or more of it) and whitespace, so ```` ```python ```` inside a block stays content.
    static func isClosingFence(_ line: String, marker: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let fenceChar = marker.first, trimmed.hasPrefix(marker) else { return false }
        return trimmed.allSatisfy { $0 == fenceChar }
    }

    /// One full-width, single-cell text block shared by every paragraph of a code block, so
    /// TextKit 1 draws them as one shaded, padded box.
    private static func codeBlock() -> NSTextTableBlock {
        let table = NSTextTable()
        table.numberOfColumns = 1
        table.setContentWidth(100, type: .percentageValueType)
        let block = NSTextTableBlock(table: table, startingRow: 0, rowSpan: 1,
                                     startingColumn: 0, columnSpan: 1)
        block.backgroundColor = Theme.codeBackground
        block.setWidth(8, type: .absoluteValueType, for: .padding, edge: .minX)
        // Extra trailing room so the copy button in the top-right does not cover the code.
        block.setWidth(24, type: .absoluteValueType, for: .padding, edge: .maxX)
        block.setWidth(2, type: .absoluteValueType, for: .padding, edge: .minY)
        block.setWidth(2, type: .absoluteValueType, for: .padding, edge: .maxY)
        block.setWidth(4, type: .absoluteValueType, for: .margin, edge: .minY)
        block.setWidth(4, type: .absoluteValueType, for: .margin, edge: .maxY)
        return block
    }

    /// Render one source line of a fenced block as literal monospaced text in `block`. Fence
    /// lines render empty in a tiny font: they hide the backticks but still occupy a paragraph.
    /// The trailing newline belongs to the paragraph, so it carries the same block style.
    private static func renderCodeLine(_ text: String, isFence: Bool, block: NSTextTableBlock,
                                       baseFont: NSFont, newline: Bool,
                                       blockID: Int, copyPayload: String) -> NSAttributedString {
        let font = isFence
            ? NSFont.monospacedSystemFont(ofSize: max(baseFont.pointSize * 0.35, 3), weight: .regular)
            : NSFont.monospacedSystemFont(ofSize: baseFont.pointSize, weight: .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.textBlocks = [block]
        let run = NSMutableAttributedString(string: newline ? text + "\n" : text, attributes: [
            .font: font,
            .foregroundColor: Theme.codeText,
            .paragraphStyle: paragraph,
            .tqFencedBlockID: blockID,
            .tqFencedCode: copyPayload,
        ])
        return run
    }

    /// Inner source of the fenced block that opens at `start`, fences omitted. An unclosed
    /// fence runs to the end of the document, matching how the renderer treats it.
    static func fencedCopyPayload(_ lines: [String], openingAt start: Int, marker: String) -> String {
        var inner: [String] = []
        var i = start + 1
        while i < lines.count {
            if isClosingFence(lines[i], marker: marker) { break }
            inner.append(lines[i])
            i += 1
        }
        return inner.joined(separator: "\n")
    }

    /// One copyable code region in a rendered note: a whole fenced block, or one inline span.
    struct CodeCopyTarget: Equatable {
        enum Kind: Equatable { case fenced, inline }
        let kind: Kind
        let range: NSRange
        let payload: String
    }

    /// Copy targets stamped on `rendered`, fenced blocks first (in document order), then
    /// inline spans. Pure so tests can check payloads without a text view.
    static func copyTargets(in rendered: NSAttributedString) -> [CodeCopyTarget] {
        let full = NSRange(location: 0, length: rendered.length)
        var fenced: [Int: (range: NSRange, payload: String)] = [:]
        rendered.enumerateAttribute(.tqFencedBlockID, in: full) { value, range, _ in
            guard let id = value as? Int else { return }
            let payload = rendered.attribute(.tqFencedCode, at: range.location, effectiveRange: nil) as? String ?? ""
            if let existing = fenced[id] {
                let start = min(existing.range.location, range.location)
                let end = max(NSMaxRange(existing.range), NSMaxRange(range))
                fenced[id] = (NSRange(location: start, length: end - start), existing.payload)
            } else {
                fenced[id] = (range, payload)
            }
        }
        var targets = fenced.keys.sorted().compactMap { id -> CodeCopyTarget? in
            guard let item = fenced[id] else { return nil }
            return CodeCopyTarget(kind: .fenced, range: item.range, payload: item.payload)
        }
        rendered.enumerateAttribute(.tqInlineCode, in: full) { value, range, _ in
            guard let payload = value as? String else { return }
            targets.append(CodeCopyTarget(kind: .inline, range: range, payload: payload))
        }
        return targets
    }

    // MARK: - Font helpers

    private static func sized(_ font: NSFont, _ size: CGFloat) -> NSFont {
        NSFont(descriptor: font.fontDescriptor, size: size) ?? font
    }

    private static func bold(_ font: NSFont) -> NSFont {
        NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
    }

    // MARK: - Inline

    /// Parse inline markdown (bold/italic/code) within a single line using the system parser,
    /// falling back to plain text. Reapplies `baseFont` to each run while keeping the parser's
    /// bold/italic traits, so the configured editor font carries through.
    private static func inline(_ text: String, baseFont: NSFont) -> NSMutableAttributedString {
        let base: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: NSColor.labelColor,
        ]
        guard !text.isEmpty else {
            return NSMutableAttributedString(string: "", attributes: base)
        }
        if let parsed = try? NSAttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            let m = NSMutableAttributedString(attributedString: parsed)
            let full = NSRange(location: 0, length: m.length)
            // Map each run onto baseFont, preserving bold/italic traits from the parser.
            m.enumerateAttribute(.font, in: full) { value, range, _ in
                var font = baseFont
                if let existing = value as? NSFont {
                    let traits = existing.fontDescriptor.symbolicTraits
                    if traits.contains(.bold) { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
                    if traits.contains(.italic) { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
                }
                m.addAttribute(.font, value: font, range: range)
            }
            m.addAttribute(.foregroundColor, value: NSColor.labelColor, range: full)
            // Inline `code` spans: monospaced on a shaded background, applied last so neither
            // the trait remap nor the label color above wins.
            let codeFont = NSFont.monospacedSystemFont(ofSize: baseFont.pointSize, weight: .regular)
            m.enumerateAttribute(.inlinePresentationIntent, in: full) { value, range, _ in
                guard let raw = (value as? NSNumber)?.uintValue,
                      InlinePresentationIntent(rawValue: raw).contains(.code) else { return }
                let payload = (m.string as NSString).substring(with: range)
                m.addAttributes([
                    .font: codeFont,
                    .foregroundColor: Theme.codeText,
                    .backgroundColor: Theme.codeBackground,
                    .tqInlineCode: payload,
                ], range: range)
            }
            return m
        }
        return NSMutableAttributedString(string: text, attributes: base)
    }

    private static func prefixed(_ prefix: String, _ body: NSAttributedString, baseFont: NSFont) -> NSAttributedString {
        let m = NSMutableAttributedString(string: prefix, attributes: [
            .font: baseFont,
            .foregroundColor: NSColor.labelColor,
        ])
        m.append(body)
        return m
    }

    // MARK: - Tables (internal for testing)

    enum CellAlignment { case leading, center, trailing }

    struct TableBlock {
        let header: [String]
        let alignments: [CellAlignment]
        let rows: [[String]]
        /// Number of source lines this table consumed (header + delimiter + data rows).
        let consumed: Int
        /// Widest row, so short rows get padded with empty trailing cells.
        var columnCount: Int { max(header.count, rows.map(\.count).max() ?? 0) }
    }

    /// Detect a GitHub-flavored markdown table starting at `index`: a header row, a delimiter
    /// row (`| --- | :--: |`), then zero or more data rows. Returns nil if `index` isn't a table.
    static func parseTableBlock(_ lines: [String], at index: Int) -> TableBlock? {
        guard index + 1 < lines.count else { return nil }
        guard isTableRow(lines[index]) else { return nil }
        guard let alignments = parseDelimiterRow(lines[index + 1]) else { return nil }

        let header = splitRow(lines[index])
        guard !header.isEmpty else { return nil }

        var rows: [[String]] = []
        var i = index + 2
        while i < lines.count, isTableRow(lines[i]) {
            rows.append(splitRow(lines[i]))
            i += 1
        }
        return TableBlock(header: header, alignments: alignments, rows: rows, consumed: i - index)
    }

    /// A candidate table row: non-empty once trimmed and containing at least one pipe.
    private static func isTableRow(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return !trimmed.isEmpty && trimmed.contains("|")
    }

    /// Split a `| a | b |` row into trimmed cells, dropping the optional outer border pipes.
    static func splitRow(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Parse a delimiter row into per-column alignments, or nil if any cell isn't `:?-+:?`.
    static func parseDelimiterRow(_ line: String) -> [CellAlignment]? {
        guard isTableRow(line) else { return nil }
        let cells = splitRow(line)
        guard !cells.isEmpty else { return nil }

        var alignments: [CellAlignment] = []
        for cell in cells {
            guard firstMatch(cell, #"^:?-+:?$"#) != nil else { return nil }
            let left = cell.hasPrefix(":")
            let right = cell.hasSuffix(":")
            if left && right { alignments.append(.center) }
            else if right { alignments.append(.trailing) }
            else { alignments.append(.leading) }
        }
        return alignments
    }

    /// Build a real `NSTextTable` (bordered cells, bold header row) from a parsed table block.
    private static func renderTable(_ block: TableBlock, baseFont: NSFont) -> NSAttributedString {
        let columns = block.columnCount
        let table = NSTextTable()
        table.numberOfColumns = columns
        table.layoutAlgorithm = .automaticLayoutAlgorithm
        table.setContentWidth(100, type: .percentageValueType)

        let headerFont = bold(baseFont)
        var sourceRows: [(cells: [String], isHeader: Bool)] = [(block.header, true)]
        sourceRows.append(contentsOf: block.rows.map { ($0, false) })

        let result = NSMutableAttributedString()
        for (rowIndex, row) in sourceRows.enumerated() {
            for column in 0..<columns {
                let text = column < row.cells.count ? row.cells[column] : ""

                let cellBlock = NSTextTableBlock(table: table, startingRow: rowIndex, rowSpan: 1,
                                                 startingColumn: column, columnSpan: 1)
                cellBlock.setBorderColor(.separatorColor)
                cellBlock.setWidth(1, type: .absoluteValueType, for: .border)
                cellBlock.setWidth(6, type: .absoluteValueType, for: .padding)
                if row.isHeader {
                    cellBlock.backgroundColor = .underPageBackgroundColor
                }

                let paragraph = NSMutableParagraphStyle()
                paragraph.textBlocks = [cellBlock]
                let alignment = column < block.alignments.count ? block.alignments[column] : .leading
                switch alignment {
                case .leading: paragraph.alignment = .left
                case .center: paragraph.alignment = .center
                case .trailing: paragraph.alignment = .right
                }

                let cellFont = row.isHeader ? headerFont : baseFont
                let cell = inline(text, baseFont: cellFont)
                cell.append(NSAttributedString(string: "\n", attributes: [
                    .font: cellFont,
                    .foregroundColor: NSColor.labelColor,
                ]))
                cell.addAttribute(.paragraphStyle, value: paragraph,
                                  range: NSRange(location: 0, length: cell.length))
                result.append(cell)
            }
        }
        return result
    }

    // MARK: - Block parsers (internal for testing)

    struct Task { let checked: Bool; let text: String }
    struct Heading { let level: Int; let text: String }
    struct Numbered { let number: Int; let text: String }

    static func parseTask(_ line: String) -> Task? {
        // - [ ] text   |   - [x] text   (also * and +)
        // The trailing text is optional so a bare `- [ ]` (no trailing space) still reads as a
        // checkbox. That is the state an emptied item is left in, and without this it would fall
        // through to `parseBullet` and render as a bullet reading "[ ]".
        let pattern = #"^[-*+]\s+\[([ xX])\](?:\s+(.*))?$"#
        guard let m = firstMatch(line, pattern) else { return nil }
        let mark = m[1].lowercased()
        return Task(checked: mark == "x", text: m.count > 2 ? m[2] : "")
    }

    static func parseHeading(_ line: String) -> Heading? {
        let pattern = #"^(#{1,6})\s+(.*)$"#
        guard let m = firstMatch(line, pattern) else { return nil }
        return Heading(level: m[1].count, text: m[2])
    }

    static func parseBullet(_ line: String) -> String? {
        // Must not be a task (caller checks tasks first, but be safe).
        if parseTask(line) != nil { return nil }
        let pattern = #"^[-*+]\s+(.*)$"#
        guard let m = firstMatch(line, pattern) else { return nil }
        return m[1]
    }

    static func parseNumbered(_ line: String) -> Numbered? {
        let pattern = #"^(\d+)[.)]\s+(.*)$"#
        guard let m = firstMatch(line, pattern), let n = Int(m[1]) else { return nil }
        return Numbered(number: n, text: m[2])
    }

    /// Return the full match plus capture groups as strings, or nil if no match.
    private static func firstMatch(_ string: String, _ pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(string.startIndex..<string.endIndex, in: string)
        guard let match = regex.firstMatch(in: string, range: range) else { return nil }
        var groups: [String] = []
        for i in 0..<match.numberOfRanges {
            if let r = Range(match.range(at: i), in: string) {
                groups.append(String(string[r]))
            } else {
                groups.append("")
            }
        }
        return groups
    }
}
