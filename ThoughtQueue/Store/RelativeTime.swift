import Foundation

/// Compact relative phrases for a note's last-updated time. Pure so it is unit-testable
/// with a fixed `now`.
enum RelativeTime {
    /// `just now`, `5m ago`, `2h ago`, `yesterday`, `3d ago`, then a short date for older notes.
    static func string(from date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(Int(seconds / 60))m ago" }
        if seconds < 86_400 { return "\(Int(seconds / 3600))h ago" }

        // Day counts use the provided `now`, not the wall clock (`isDateInYesterday` ignores `now`).
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: date),
            to: calendar.startOfDay(for: now)
        ).day ?? 0
        if days == 1 { return "yesterday" }
        if days > 1 && days < 7 { return "\(days)d ago" }

        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }
}
