import Foundation

/// Word, character, and line counts for a note body, plus the captions the note window's
/// status bar shows. Pure so it is unit-testable with no filesystem or UI.
enum NoteStats {

    struct Counts: Equatable {
        let characters: Int
        let words: Int
        let lines: Int
    }

    /// Counts over a markdown source string. Empty text is 0 lines; a trailing newline
    /// counts as an extra empty line, matching typical editor behaviour.
    static func counts(in text: String) -> Counts {
        Counts(
            characters: text.count,
            words: wordCount(in: text),
            lines: text.isEmpty ? 0 : text.split(separator: "\n", omittingEmptySubsequences: false).count
        )
    }

    /// Counts over a checklist's visible row text, so `- [ ] milk` contributes "milk"
    /// rather than the task markers. Character count is the item text only (no joining
    /// newlines), which is what a packing list actually holds.
    static func counts(ofChecklistRows rows: [TaskList.Row]) -> Counts {
        let texts = rows.map(\.text)
        return Counts(
            characters: texts.reduce(0) { $0 + $1.count },
            words: texts.reduce(0) { $0 + wordCount(in: $1) },
            lines: rows.filter { !$0.isBlank }.count
        )
    }

    /// How many task rows are checked, and how many task rows there are.
    static func checklistProgress(in rows: [TaskList.Row]) -> (done: Int, total: Int) {
        let tasks = rows.filter(\.isTask)
        return (tasks.filter(\.checked).count, tasks.count)
    }

    /// Left-hand status caption: kind, then line count or checklist progress, then Unsaved.
    static func leftCaption(isChecklist: Bool, counts: Counts, progress: (done: Int, total: Int)?, unsaved: Bool) -> String {
        var parts: [String] = [isChecklist ? "List" : "Markdown"]
        if isChecklist, let progress, progress.total > 0 {
            parts.append("\(progress.done) of \(progress.total) done")
        } else if !isChecklist {
            parts.append(counted(counts.lines, singular: "line", plural: "lines"))
        }
        if unsaved { parts.append("Unsaved") }
        return parts.joined(separator: " · ")
    }

    /// Right-hand status caption: words, characters, and the relative last-updated time.
    static func rightCaption(counts: Counts, updated: String) -> String {
        [
            counted(counts.words, singular: "word", plural: "words"),
            counted(counts.characters, singular: "character", plural: "characters"),
            "Updated \(updated)",
        ].joined(separator: " · ")
    }

    /// `1 word` / `2 words`, used by both captions.
    static func counted(_ n: Int, singular: String, plural: String) -> String {
        n == 1 ? "1 \(singular)" : "\(n) \(plural)"
    }

    /// Whitespace-separated tokens. Newlines count as whitespace, so a wrapped paragraph
    /// is still one word per token.
    private static func wordCount(in text: String) -> Int {
        text.split { $0.isWhitespace || $0.isNewline }.count
    }
}
