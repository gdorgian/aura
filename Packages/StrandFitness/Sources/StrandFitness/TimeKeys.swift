import Foundation

/// Time with Aura, counted in days with data, not calendar days, so a break never costs anything. Each key is a
/// medal now; the named items it unlocks arrive with their art.
public enum TimeKeys {
    /// 30, 100, 365, 730 and 1,000 days, then every further year (1,095, 1,460 …).
    public static let days = [30, 100, 365, 730, 1_000]

    public static func awardId(_ days: Int) -> String { "tk-\(days)" }

    /// The keys reached, each dated by the day that reached it.
    public static func reached(_ dataDays: [Date], calendar cal: Calendar) -> [ProgressAward] {
        let sorted = Set(dataDays.map { cal.startOfDay(for: $0) }).sorted()
        var marks = days
        var year = 3 * 365
        while year <= sorted.count { marks.append(year); year += 365 }
        return marks.filter { $0 <= sorted.count }.map { ProgressAward(id: awardId($0), date: sorted[$0 - 1]) }
    }

    /// The next key and how many days with data it needs.
    public static func next(after count: Int) -> Int {
        days.first { $0 > count } ?? ((count / 365) + 1) * 365
    }
}
