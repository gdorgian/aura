import Foundation

/// When the wearer usually does something, learned from when they did it, for Today's time-of-day cards.
///
/// Each past day gives at most one sample, a minute measured from the right anchor: minutes after that day's wake for
/// supplements and the weigh-in, so a late wake or a new time zone moves the card with the wearer; the clock for
/// bedtime. Samples weigh less with age (half-life 7 days); a day where the card was acted on counts more, and a day
/// where it was put away and the thing done later counts most. Weekday/weekend and workout/rest days are learned apart
/// only when both sides have data and their times differ by 45 min or more. The weighted median is the usual time and
/// the weighted mean distance from it the spread: the looser the habit, the wider its window.
///
/// A habit only moves and widens a card's time. With none, the card follows the wearer's sleep (`DayCardTiming`).
public enum HabitClock {
    public static let daysNeeded = 4
    public static let lookbackDays = 14
    static let halfLifeDays = 7.0
    static let splitMinutes = 45
    /// A looser habit still has a window, but no card says "you usually do this about now".
    static let looseMinutes = 60
    /// A habit not seen for longer than this is over.
    static let staleDays = 7

    /// One past day's time, in minutes from its anchor. `boost` comes from what the card's outcome was that day.
    public struct Sample: Equatable {
        public var day: Date
        public var minute: Int
        public var boost: Double

        public init(day: Date, minute: Int, boost: Double = 1) {
            self.day = day
            self.minute = minute
            self.boost = boost
        }
    }

    /// A day of the look-back, with what tells days apart.
    public struct Day: Equatable {
        public var day: Date
        public var weekend: Bool
        public var workout: Bool

        public init(day: Date, weekend: Bool, workout: Bool = false) {
            self.day = day
            self.weekend = weekend
            self.workout = workout
        }
    }

    /// The usual time and when its card shows, in the anchor's minutes.
    public struct Window: Equatable {
        public var usual: Int
        public var from: Int
        public var to: Int
        public var loose: Bool
    }

    /// The habit for `today` from `samples` over `days` (the look-back with its context, today excluded). Nil with too
    /// little to go on: fewer than `needed` days, or none lately.
    public static func learn(_ samples: [Sample], days: [Day], today: Day, needed: Int = daysNeeded) -> Window? {
        let known = Dictionary(days.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
        var first: [Date: Sample] = [:]
        for s in samples where known[s.day] != nil {
            if let had = first[s.day], had.minute <= s.minute { continue }
            first[s.day] = s
        }
        func age(_ day: Date) -> Double { max(0, today.day.timeIntervalSince(day) / 86_400) }
        guard first.count >= needed, let newest = first.keys.max(), age(newest) < Double(staleDays) + 0.5 else { return nil }

        func weight(_ s: Sample) -> Double { pow(0.5, age(s.day) / halfLifeDays) * s.boost }
        func median(_ group: [Sample]) -> Double { weightedMedian(group.map { (Double($0.minute), weight($0)) }) }
        var group = Array(first.values)
        // Context splits, only where both sides have data and the times really differ.
        for side in [\Day.weekend, \Day.workout] {
            let mine = group.filter { known[$0.day]?[keyPath: side] == today[keyPath: side] }
            let other = group.filter { known[$0.day]?[keyPath: side] != today[keyPath: side] }
            guard mine.count >= 2, other.count >= 2 else { continue }
            if abs(median(mine) - median(other)) >= Double(splitMinutes) { group = mine }
        }

        let usual = median(group)
        let weights = group.map(weight)
        let spread = zip(group, weights).map { abs(Double($0.minute) - usual) * $1 }.reduce(0, +) / max(weights.reduce(0, +), 0.001)
        let u = Int(usual.rounded()), s = Int(spread.rounded())
        return Window(usual: u, from: u - min(90, 15 + s), to: u + min(180, 30 + 2 * s), loose: s > looseMinutes)
    }

    /// The median of weighted values.
    static func weightedMedian(_ values: [(Double, Double)]) -> Double {
        let sorted = values.sorted { $0.0 < $1.0 }
        let total = sorted.map(\.1).reduce(0, +)
        var run = 0.0
        for (v, w) in sorted {
            run += w
            if run >= total / 2 { return v }
        }
        return sorted.last?.0 ?? 0
    }

    // MARK: Days and anchors

    /// The day an event belongs to and its minute from that day's start. An event before `dayStart` belongs to the
    /// day before and counts past 1440 (a bedtime at 00:30 is 1470), so times across midnight stay together.
    public static func place(_ date: Date, dayStart: Int, calendar: Calendar = .current) -> (day: Date, minute: Int) {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let minute = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        let day = calendar.startOfDay(for: date)
        guard minute < dayStart, let before = calendar.date(byAdding: .day, value: -1, to: day) else { return (day, minute) }
        return (before, minute + 1440)
    }

    /// The clock time `minute` minutes into `day`, past 1440 on the day after. By the clock, so a night the clocks
    /// change moves nothing.
    public static func date(_ minute: Int, on day: Date, calendar: Calendar = .current) -> Date {
        let days = Int((Double(minute) / 1440).rounded(.down)), rest = minute - days * 1440
        let base = calendar.date(byAdding: .day, value: days, to: day) ?? day
        return calendar.date(bySettingHour: rest / 60, minute: rest % 60, second: 0, of: base)
            ?? base.addingTimeInterval(TimeInterval(rest * 60))
    }

    /// The days before `today` with their context. `byMorning`: an evening counts as weekend when the next day is off
    /// (Friday and Saturday nights), as the bedtime notice plans them.
    public static func days(before today: Date, byMorning: Bool = false, workouts: Set<Date> = [],
                            calendar: Calendar = .current) -> [Day] {
        (1...lookbackDays).compactMap { back in
            calendar.date(byAdding: .day, value: -back, to: today).map {
                Day(day: $0, weekend: isWeekend($0, byMorning: byMorning, calendar: calendar), workout: workouts.contains($0))
            }
        }
    }

    public static func isWeekend(_ day: Date, byMorning: Bool, calendar: Calendar) -> Bool {
        guard byMorning, let next = calendar.date(byAdding: .day, value: 1, to: day) else { return calendar.isDateInWeekend(day) }
        return calendar.isDateInWeekend(next)
    }

    /// Each event as minutes after its day's wake, for the days whose wake is known. A trip moves the wake and the
    /// event alike, so the minutes after it hold.
    public static func afterWake(_ events: [Date], wakes: [Date], dayStart: Int, calendar: Calendar = .current) -> [Sample] {
        let byDay = Dictionary(wakes.map { (place($0, dayStart: dayStart, calendar: calendar).day, $0) }, uniquingKeysWith: min)
        return events.compactMap { e in
            let day = place(e, dayStart: dayStart, calendar: calendar).day
            guard let wake = byDay[day], e >= wake else { return nil }
            return Sample(day: day, minute: Int(e.timeIntervalSince(wake) / 60))
        }
    }

    /// Each event as minutes from its day's start, for habits on the clock (bedtime).
    public static func onClock(_ events: [Date], dayStart: Int, calendar: Calendar = .current) -> [Sample] {
        events.map { e in
            let p = place(e, dayStart: dayStart, calendar: calendar)
            return Sample(day: p.day, minute: p.minute)
        }
    }

    // MARK: Put away

    /// How a card put away `count` days in a row comes back: `later` minutes later, once every `everyDays` days. Put
    /// away once, it is only gone for that day. Doing the thing starts the count again.
    public static func rhythm(putAway count: Int) -> (later: Int, everyDays: Int) {
        switch count {
        case ..<2: (0, 1)
        case 2: (30, 1)
        case 3, 4: (30, 2)
        default: (30, 7)
        }
    }

    /// The minutes the card comes later today, or nil on a day it skips. `last`: the day it was last put away.
    public static func shift(putAway count: Int, last: Date?, today: Date, calendar: Calendar = .current) -> Int? {
        let r = rhythm(putAway: count)
        if let last, let gone = calendar.dateComponents([.day], from: last, to: today).day, gone > 0, gone < r.everyDays { return nil }
        return r.later
    }
}
