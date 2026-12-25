import WhoopStore

/// The order of the journal's items until the wearer moves one: what they say yes to most stands first.
public enum JournalOrder {
    /// Days each item was answered by hand with anything but "no". Fills are left out: they need no reach.
    public static func uses(_ rows: [LogEntryRow]) -> [String: Int] {
        var days: [String: Set<String>] = [:]
        for row in rows where row.answer != false && !JournalFill.isFill(row.source) {
            days[row.item, default: []].insert(row.day)
        }
        return days.mapValues(\.count)
    }

    /// Most used first; items used as often as each other keep the order they had.
    public static func byUse(_ ids: [String], uses: [String: Int]) -> [String] {
        ids.enumerated().sorted { a, b in
            let (x, y) = (uses[a.element] ?? 0, uses[b.element] ?? 0)
            return x == y ? a.offset < b.offset : x > y
        }.map(\.element)
    }
}
