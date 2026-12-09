import AppKit

/// Pure range math for multi-cursor editing in the raw markdown editor.
///
/// NSTextView keeps several *non-empty* selected ranges but collapses several carets into one,
/// so `ModeSwitchingTextView` holds its own cursor list and asks this type what every keyboard
/// action does to it. Nothing here touches a view: edits are expressed as plain
/// (range, replacement) pairs computed against the text before the change, and movement as new
/// cursors, which keeps every rule unit-testable.
///
/// Lines are logical (newline-delimited) lines, not wrapped visual lines.
enum MultiCursorEditing {

    /// One cursor. `anchor` stays put while `head` moves when a selection is extended, so
    /// repeated Shift+Option+Left keeps growing the same selection leftward.
    struct Cursor: Equatable {
        var anchor: Int
        var head: Int

        /// A collapsed cursor (a caret) at `location`.
        static func caret(_ location: Int) -> Cursor { Cursor(anchor: location, head: location) }

        /// A forward cursor covering `range`.
        init(range: NSRange) {
            anchor = range.location
            head = NSMaxRange(range)
        }

        /// A cursor from explicit anchor and head offsets.
        init(anchor: Int, head: Int) {
            self.anchor = anchor
            self.head = head
        }

        /// The selected range, whichever way the cursor points.
        var range: NSRange { NSRange(location: min(anchor, head), length: abs(head - anchor)) }
    }

    /// Replace `range` (in the text before any edit) with `replacement`.
    struct Edit: Equatable {
        var range: NSRange
        var replacement: String
    }

    /// The edits to apply (sorted, non-overlapping, no-ops removed) and the carets that result.
    struct Plan: Equatable {
        let edits: [Edit]
        let carets: [Cursor]
    }

    enum Movement {
        case left, right, up, down, wordLeft, wordRight, lineStart, lineEnd
    }

    // MARK: - Cursor sets

    /// Sort cursors and merge any that overlap or touch, so two carets that collide (for
    /// example after both backspace into the same spot) become one.
    static func merge(_ cursors: [Cursor]) -> [Cursor] {
        let sorted = cursors.sorted {
            ($0.range.location, $0.range.length) < ($1.range.location, $1.range.length)
        }
        var merged: [Cursor] = []
        for cursor in sorted {
            guard let last = merged.last, cursor.range.location <= NSMaxRange(last.range) else {
                merged.append(cursor)
                continue
            }
            let union = NSUnionRange(last.range, cursor.range)
            // Keep the earlier cursor's direction for the combined selection.
            merged[merged.count - 1] = last.head >= last.anchor
                ? Cursor(anchor: union.location, head: NSMaxRange(union))
                : Cursor(anchor: NSMaxRange(union), head: union.location)
        }
        return merged
    }

    /// Clamp cursors into a text of `length` UTF-16 units and merge them.
    static func clamped(_ cursors: [Cursor], length: Int) -> [Cursor] {
        merge(cursors.map {
            Cursor(anchor: min(max($0.anchor, 0), length), head: min(max($0.head, 0), length))
        })
    }

    // MARK: - Edits

    /// Turn per-cursor edits into an applicable plan. Overlapping edits (two word-deletes
    /// reaching into the same word) are unioned; each surviving edit leaves a caret after its
    /// replacement, expressed in post-edit coordinates.
    static func plan(_ edits: [Edit]) -> Plan {
        let sorted = edits.sorted {
            ($0.range.location, $0.range.length) < ($1.range.location, $1.range.length)
        }
        var merged: [Edit] = []
        for edit in sorted {
            if let last = merged.last, edit.range.location < NSMaxRange(last.range) {
                merged[merged.count - 1] = Edit(range: NSUnionRange(last.range, edit.range),
                                                replacement: last.replacement + edit.replacement)
            } else {
                merged.append(edit)
            }
        }

        var carets: [Cursor] = []
        var delta = 0
        for edit in merged {
            let insertedLength = (edit.replacement as NSString).length
            carets.append(.caret(edit.range.location + delta + insertedLength))
            delta += insertedLength - edit.range.length
        }
        let real = merged.filter { $0.range.length > 0 || !$0.replacement.isEmpty }
        return Plan(edits: real, carets: merge(carets))
    }

    /// Apply a plan to `text`, last edit first so earlier ranges stay valid.
    static func apply(_ plan: Plan, to text: String) -> String {
        let result = NSMutableString(string: text)
        for edit in plan.edits.reversed() {
            result.replaceCharacters(in: edit.range, with: edit.replacement)
        }
        return result as String
    }

    /// Typing or pasting: `string` replaces every cursor's selection (or lands at its caret).
    static func insertion(_ string: String, at cursors: [Cursor]) -> [Edit] {
        cursors.map { Edit(range: $0.range, replacement: string) }
    }

    /// Delete each cursor's selection; a caret instead deletes from itself to `target(caret)`.
    private static func deletion(_ cursors: [Cursor], target: (Int) -> Int) -> [Edit] {
        cursors.map { cursor in
            let range = cursor.range
            if range.length > 0 { return Edit(range: range, replacement: "") }
            let other = target(range.location)
            let lower = min(other, range.location)
            return Edit(range: NSRange(location: lower, length: abs(range.location - other)),
                        replacement: "")
        }
    }

    /// Backspace at every cursor: one composed character (so an emoji goes whole), or nothing
    /// at the very start of the text.
    static func deleteBackward(in text: NSString, cursors: [Cursor]) -> [Edit] {
        deletion(cursors) { previousCharacterBoundary(in: text, from: $0) }
    }

    /// Forward delete at every cursor.
    static func deleteForward(in text: NSString, cursors: [Cursor]) -> [Edit] {
        deletion(cursors) { nextCharacterBoundary(in: text, from: $0) }
    }

    /// Option+Delete at every cursor: back to the start of the previous word.
    static func deleteWordBackward(in text: NSString, cursors: [Cursor]) -> [Edit] {
        let words = NSTextStorage(string: text as String)
        return deletion(cursors) { words.nextWord(from: $0, forward: false) }
    }

    /// Option+Fn+Delete at every cursor: forward to the end of the next word.
    static func deleteWordForward(in text: NSString, cursors: [Cursor]) -> [Edit] {
        let words = NSTextStorage(string: text as String)
        return deletion(cursors) { words.nextWord(from: $0, forward: true) }
    }

    /// Cmd+Delete at every cursor: back to the start of its line (or the previous line break
    /// when already at a line start, matching a plain backspace there).
    static func deleteToBeginningOfLine(in text: NSString, cursors: [Cursor]) -> [Edit] {
        deletion(cursors) { location in
            let start = lineBounds(in: text, at: location).start
            return start == location ? previousCharacterBoundary(in: text, from: location) : start
        }
    }

    // MARK: - Movement

    /// Move (or, when `extending`, extend) every cursor. Without extending, a cursor holding a
    /// selection collapses to the selection's edge the way NSTextView's own commands do.
    static func move(_ cursors: [Cursor], in text: NSString, by movement: Movement,
                     extending: Bool) -> [Cursor] {
        let words: NSTextStorage? = (movement == .wordLeft || movement == .wordRight)
            ? NSTextStorage(string: text as String) : nil

        let moved = cursors.map { cursor -> Cursor in
            let range = cursor.range
            let collapsing = !extending && range.length > 0
            let backward: Bool
            switch movement {
            case .left, .up, .wordLeft, .lineStart: backward = true
            case .right, .down, .wordRight, .lineEnd: backward = false
            }

            // Plain Left/Right on a selection just collapses to that edge.
            if collapsing && (movement == .left || movement == .right) {
                return .caret(backward ? range.location : NSMaxRange(range))
            }
            let from = extending ? cursor.head : (backward ? range.location : NSMaxRange(range))

            let target: Int
            switch movement {
            case .left: target = previousCharacterBoundary(in: text, from: from)
            case .right: target = nextCharacterBoundary(in: text, from: from)
            case .wordLeft: target = words?.nextWord(from: from, forward: false) ?? from
            case .wordRight: target = words?.nextWord(from: from, forward: true) ?? from
            case .lineStart: target = lineBounds(in: text, at: from).start
            case .lineEnd: target = lineBounds(in: text, at: from).contentsEnd
            case .up: target = verticalTarget(in: text, from: from, up: true)
            case .down: target = verticalTarget(in: text, from: from, up: false)
            }
            return extending ? Cursor(anchor: cursor.anchor, head: target) : .caret(target)
        }
        return merge(moved)
    }

    // MARK: - Boundaries

    /// Start of the composed character before `location`, or 0.
    static func previousCharacterBoundary(in text: NSString, from location: Int) -> Int {
        guard location > 0 else { return 0 }
        return text.rangeOfComposedCharacterSequence(at: location - 1).location
    }

    /// End of the composed character at `location`, or the text's length.
    static func nextCharacterBoundary(in text: NSString, from location: Int) -> Int {
        guard location < text.length else { return text.length }
        return NSMaxRange(text.rangeOfComposedCharacterSequence(at: location))
    }

    /// The logical line containing `location`: its start, the end of its content (before the
    /// line break), and the end including the break.
    static func lineBounds(in text: NSString, at location: Int) -> (start: Int, contentsEnd: Int, end: Int) {
        var start = 0, end = 0, contentsEnd = 0
        text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd,
                          for: NSRange(location: min(location, text.length), length: 0))
        return (start, contentsEnd, end)
    }

    /// The same column on the previous or next logical line, clamped to that line's length.
    /// Off the top goes to 0 and off the bottom to the end, as a text view does.
    private static func verticalTarget(in text: NSString, from location: Int, up: Bool) -> Int {
        let line = lineBounds(in: text, at: location)
        let column = location - line.start
        if up {
            guard line.start > 0 else { return 0 }
            let previous = lineBounds(in: text, at: line.start - 1)
            return min(previous.start + column, previous.contentsEnd)
        }
        // No line break after this line means it is the last one.
        guard line.end > line.contentsEnd else { return text.length }
        let next = lineBounds(in: text, at: line.end)
        return min(next.start + column, next.contentsEnd)
    }
}
