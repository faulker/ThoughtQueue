import Foundation

/// Pure ordering helpers for note lists (no filesystem, no UI), used by the menu bar popover.
enum NoteSorting {
    /// Group notes by category: groups alphabetically (case-insensitive), Uncategorized last,
    /// newest `modifiedAt` first inside each group. A nil category groups as `Note.uncategorized`.
    static func grouped(_ notes: [Note]) -> [(category: String, notes: [Note])] {
        let buckets = Dictionary(grouping: notes) { $0.categoryDisplay }
        let names = buckets.keys.sorted { a, b in
            if a == Note.uncategorized { return false }
            if b == Note.uncategorized { return true }
            let order = a.localizedCaseInsensitiveCompare(b)
            return order == .orderedSame ? a < b : order == .orderedAscending
        }
        return names.map { name in
            (category: name, notes: buckets[name, default: []].sorted { $0.modifiedAt > $1.modifiedAt })
        }
    }
}
