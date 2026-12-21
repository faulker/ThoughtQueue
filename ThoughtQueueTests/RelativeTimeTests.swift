import XCTest
@testable import ThoughtQueue

final class RelativeTimeTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    func testJustNowUnderAMinute() {
        let now = date(2026, 12, 20, 15)
        XCTAssertEqual(RelativeTime.string(from: now.addingTimeInterval(-30), now: now, calendar: calendar),
                       "just now")
    }

    func testMinutesAndHours() {
        let now = date(2026, 12, 20, 15)
        XCTAssertEqual(RelativeTime.string(from: now.addingTimeInterval(-5 * 60), now: now, calendar: calendar),
                       "5m ago")
        XCTAssertEqual(RelativeTime.string(from: now.addingTimeInterval(-2 * 3600), now: now, calendar: calendar),
                       "2h ago")
    }

    func testYesterdayAndDaysAgo() {
        let now = date(2026, 12, 20, 15)
        XCTAssertEqual(RelativeTime.string(from: date(2026, 12, 19, 10), now: now, calendar: calendar),
                       "yesterday")
        XCTAssertEqual(RelativeTime.string(from: date(2026, 12, 17, 15), now: now, calendar: calendar),
                       "3d ago")
    }

    func testOlderNotesUseAShortDate() {
        let now = date(2026, 12, 20, 15)
        let text = RelativeTime.string(from: date(2026, 12, 1, 15), now: now, calendar: calendar)
        XCTAssertFalse(text.hasSuffix("ago"))
        XCTAssertNotEqual(text, "yesterday")
        XCTAssertNotEqual(text, "just now")
    }
}
