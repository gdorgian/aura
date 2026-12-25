import Foundation

/// One logged thing over the last weeks: how often, for how long and at what time of day. Every figure waits for
/// `needed` logs behind it, and length is read only from the logs that have an end.
public enum HabitStats {
    /// Logs a figure needs before it says something about a habit.
    public static let needed = 3
    public static let weeksShown = 12

    public struct Entry: Equatable, Sendable {
        /// The day it is filed under.
        public let day: Date
        /// Minutes past midnight; nil with no time.
        public let minute: Int?
        /// Nil with no end.
        public let seconds: Int?
        /// How many times it stands for ("×3").
        public let count: Int

        public init(day: Date, minute: Int?, seconds: Int?, count: Int = 1) {
            self.day = day; self.minute = minute; self.seconds = seconds; self.count = max(1, count)
        }
    }

    public struct Week: Equatable, Sendable {
        public let start: Date
        public let count: Int
    }

    public struct Summary: Equatable, Sendable {
        /// Times in the weeks shown.
        public let total: Int
        /// Times a week, since the first log or over all the weeks shown.
        public let perWeek: Double?
        public let averageSeconds: Int?
        /// Logs in the weeks shown that have an end.
        public let withEnd: Int
        /// Nil too when the times are spread around the clock.
        public let usualMinute: Int?
        /// Logs in the weeks shown that have a time.
        public let withTime: Int
        /// Oldest first, this week last, empty weeks included.
        public let weeks: [Week]
    }

    /// `entries` may reach further back than the weeks shown: an older log tells the habit did not start in them.
    public static func summary(_ entries: [Entry], today: Date, calendar: Calendar = .current) -> Summary {
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let starts = (0..<weeksShown).reversed().compactMap { calendar.date(byAdding: .weekOfYear, value: -$0, to: thisWeek) }
        let from = starts.first ?? thisWeek
        let shown = entries.filter { $0.day >= from && $0.day <= today }
        let total = shown.reduce(0) { $0 + $1.count }

        var counts: [Date: Int] = [:]
        for entry in shown {
            counts[calendar.dateInterval(of: .weekOfYear, for: entry.day)?.start ?? from, default: 0] += entry.count
        }

        var perWeek: Double?
        if total >= needed, let first = entries.map(\.day).min() {
            let days = (calendar.dateComponents([.day], from: max(first, from), to: today).day ?? 0) + 1
            perWeek = Double(total) / max(1, Double(days) / 7)
        }

        let lengths = shown.compactMap(\.seconds).filter { $0 > 0 }
        let minutes = shown.compactMap(\.minute)
        return Summary(total: total, perWeek: perWeek,
                       averageSeconds: lengths.count >= needed ? lengths.reduce(0, +) / lengths.count : nil,
                       withEnd: lengths.count,
                       usualMinute: minutes.count >= needed ? usualMinute(minutes) : nil,
                       withTime: minutes.count,
                       weeks: starts.map { Week(start: $0, count: counts[$0] ?? 0) })
    }

    /// The middle of the times on the clock, so 23:30 and 0:30 meet at midnight. Nil when they do not gather:
    /// half morning and half evening has no usual time.
    static func usualMinute(_ minutes: [Int]) -> Int? {
        let angles = minutes.map { Double($0) / 1440 * 2 * .pi }
        let x = angles.reduce(0) { $0 + cos($1) } / Double(minutes.count)
        let y = angles.reduce(0) { $0 + sin($1) } / Double(minutes.count)
        guard (x * x + y * y).squareRoot() >= 0.5 else { return nil }
        let minute = Int((atan2(y, x) / (2 * .pi) * 1440).rounded())
        return ((minute % 1440) + 1440) % 1440
    }
}
