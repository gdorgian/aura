import Foundation

/// Days in a row the strap was worn, read from how much of each local day it gave heart data.
///
/// A day in a run counts when the strap gave `wornSeconds` of heart data or more. The day a run starts
/// counts with any heart data at all, so the first day (paired in the evening) and the day the strap goes
/// back on after a break start the count. A day that is not over, or not synced yet, is `pending`: it
/// neither adds nor breaks. Only a whole synced day under `wornSeconds` breaks the run.
public enum WearDayStreak {

    /// Four hours of heart data make a worn day. Low enough that a charge, a shower, a sport played without
    /// the strap or wearing it only at night all keep the day; high enough that a strap left in a drawer and
    /// put on for a moment does not.
    public static let wornSeconds: Double = 4 * 3_600

    public enum Day: String, Equatable, Sendable {
        /// Before the first day with heart data.
        case beforeStart
        case worn
        case missed
        /// Today, or a day not yet synced, without enough heart data yet.
        case pending
        /// Later this week.
        case upcoming
    }

    public struct WeekDay: Equatable, Sendable {
        public let date: Date
        public let day: Day
        public init(date: Date, day: Day) { self.date = date; self.day = day }
    }

    public struct Reading: Equatable, Sendable {
        public let current: Int
        public let best: Int
        /// The calendar week holding today, in the calendar's own order (pass one with `firstWeekday = 2`
        /// for Monday to Sunday).
        public let week: [WeekDay]
        /// Every day from the first with heart data through today, oldest first (`WearRun` reads it).
        public var history: [WeekDay] = []
    }

    /// - Parameters:
    ///   - coverage: seconds of heart data per local day, keyed by any time in that day.
    ///   - syncedThrough: the time the stored data reaches (the last sync). A day ending after it is pending.
    ///   - now: today is the day holding it.
    public static func reading(coverage: [Date: Double], syncedThrough: Date, today now: Date,
                               calendar cal: Calendar = .current) -> Reading {
        let today = cal.startOfDay(for: now)
        var byDay: [Date: Double] = [:]
        for (date, seconds) in coverage { byDay[cal.startOfDay(for: date), default: 0] += seconds }
        let first = byDay.filter { $0.value > 0 && $0.key <= today }.keys.min()

        var days: [Date: Day] = [:]
        var run = 0, best = 0
        if let first {
            var d = first
            while d <= today {
                let seconds = byDay[d] ?? 0
                guard let next = cal.date(byAdding: .day, value: 1, to: d) else { break }
                let day: Day
                if seconds >= wornSeconds || (run == 0 && seconds > 0) {
                    day = .worn
                } else if d == today || next > syncedThrough {
                    day = .pending
                } else {
                    day = .missed
                }
                switch day {
                case .worn: run += 1; best = max(best, run)
                case .missed: run = 0
                case .beforeStart, .pending, .upcoming: break
                }
                days[d] = day
                d = next
            }
        }

        var week: [WeekDay] = []
        if let start = cal.dateInterval(of: .weekOfYear, for: today)?.start {
            for i in 0..<7 {
                guard let d = cal.date(byAdding: .day, value: i, to: start) else { break }
                let day: Day = d > today ? .upcoming : days[d] ?? (d == today ? .pending : .beforeStart)
                week.append(WeekDay(date: d, day: day))
            }
        }

        var r = Reading(current: run, best: best, week: week)
        r.history = days.map { WeekDay(date: $0.key, day: $0.value) }.sorted { $0.date < $1.date }
        return r
    }
}
