import XCTest
@testable import ThoughtQueue

/// Covers `NoteSorting.grouped`, the popover's "sort by category" order.
final class NoteSortingTests: XCTestCase {
    /// A note in `category` last edited `age` seconds before a fixed reference date.
    private func note(_ title: String, _ category: String?, age: TimeInterval) -> Note {
        let date = Date(timeIntervalSinceReferenceDate: 1_000_000 - age)
        return Note(url: URL(fileURLWithPath: "/tmp/\(category ?? "")/\(title).md"),
                    title: title, category: category, createdAt: date, modifiedAt: date)
    }

    func testGroupsAlphabeticallyIgnoringCaseWithUncategorizedLast() {
        let notes = [
            note("a", nil, age: 0),
            note("b", "zeta", age: 1),
            note("c", "Alpha", age: 2),
            note("d", "beta", age: 3),
        ]
        XCTAssertEqual(NoteSorting.grouped(notes).map(\.category), ["Alpha", "beta", "zeta", Note.uncategorized])
    }

    func testNewestFirstWithinEachGroup() {
        let notes = [
            note("old", "Work", age: 100),
            note("new", "Work", age: 1),
            note("mid", "Work", age: 50),
        ]
        XCTAssertEqual(NoteSorting.grouped(notes).first?.notes.map(\.title), ["new", "mid", "old"])
    }

    func testKeepsEveryNoteExactlyOnce() {
        let notes = (0..<20).map { note("n\($0)", $0 % 3 == 0 ? nil : "c\($0 % 4)", age: Double($0)) }
        let flattened = NoteSorting.grouped(notes).flatMap(\.notes)
        XCTAssertEqual(Set(flattened.map(\.url)), Set(notes.map(\.url)))
        XCTAssertEqual(flattened.count, notes.count)
    }

    func testEmptyInputHasNoGroups() {
        XCTAssertTrue(NoteSorting.grouped([]).isEmpty)
    }
}
