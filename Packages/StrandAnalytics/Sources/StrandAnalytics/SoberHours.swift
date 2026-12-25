import Foundation

/// The hours a wearer's urges really come in (23 Dec 2026). `HabitClock` learns one usual time from the first entry of each
/// day; urges come several a day and in groups, so this counts them all in windows of three hours.
///
/// The rule: at least 20 urges and slips in the last 60 days, on at least 7 different days, at least half of them inside
/// one window, and at least half of the newest 20 in that same window. In a simulation 20 urges spread evenly over 16
/// waking hours gave a false window 2.8 % of the time (12 urges: 19 %); real urges are not independent, so it is a floor.
/// The rule is asked once a week, at the week's first moment: an urge never moves it at once.
public enum SoberHours {
    public static let length = 3
    public static let needed = 20
    public static let daysNeeded = 7
    public static let lookbackDays = 60
    /// Urges after midnight belong to the evening before, minutes into the day.
    static let dayStart = 4 * 60

    /// Three hours from `start` o'clock, with how many of the newest urges came in them.
    public struct Window: Equatable, Sendable {
        public let start: Int
        public let inside: Int
        public let of: Int
        public var end: Int { (start + SoberHours.length) % 24 }

        public init(start: Int, inside: Int, of: Int) {
            self.start = start
            self.inside = inside
            self.of = of
        }

        func holds(_ hour: Int) -> Bool { (hour - start + 24) % 24 < SoberHours.length }
    }

    /// What this week goes by. Weekdays and weekends stand apart only when each side meets the rule alone.
    public struct Learned: Equatable, Sendable {
        public var all: Window?
        public var weekday: Window?
        public var weekend: Window?
        /// Last week had a window and this week has none: the hours went back to the chosen ones.
        public var wentBack = false

        public init(all: Window? = nil, weekday: Window? = nil, weekend: Window? = nil, wentBack: Bool = false) {
            self.all = all
            self.weekday = weekday
            self.weekend = weekend
            self.wentBack = wentBack
        }

        public func window(weekend side: Bool) -> Window? {
            guard let weekday, let weekend else { return all }
            return side ? weekend : weekday
        }
    }

    /// The hours for the week `now` is in.
    public static func learned(_ times: [Date], now: Date, calendar: Calendar = .current) -> Learned {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: now)?.start,
              let before = calendar.date(byAdding: .day, value: -7, to: week) else { return .init() }
        var out = asOf(week, times, calendar: calendar)
        if out.all == nil, out.weekday == nil { out.wentBack = asOf(before, times, calendar: calendar).all != nil }
        return out
    }

    /// The rule at one moment, over the days before it.
    static func asOf(_ moment: Date, _ times: [Date], calendar: Calendar) -> Learned {
        guard let from = calendar.date(byAdding: .day, value: -lookbackDays, to: moment) else { return .init() }
        let placed = times.filter { $0 >= from && $0 < moment }.sorted().map { time in
            let p = HabitClock.place(time, dayStart: dayStart, calendar: calendar)
            return Placed(day: p.day, hour: p.minute / 60 % 24, weekend: HabitClock.isWeekend(p.day, byMorning: false, calendar: calendar))
        }
        let weekday = window(placed.filter { !$0.weekend }), weekend = window(placed.filter(\.weekend))
        let apart = weekday != nil && weekend != nil
        return .init(all: window(placed), weekday: apart ? weekday : nil, weekend: apart ? weekend : nil)
    }

    private struct Placed {
        let day: Date
        let hour: Int
        let weekend: Bool
    }

    /// `urges` oldest first.
    private static func window(_ urges: [Placed]) -> Window? {
        guard urges.count >= needed, Set(urges.map(\.day)).count >= daysNeeded else { return nil }
        func inside(_ start: Int, _ urges: some Sequence<Placed>) -> Int {
            let w = Window(start: start, inside: 0, of: 0)
            return urges.reduce(0) { $0 + (w.holds($1.hour) ? 1 : 0) }
        }
        let counts = (0..<24).map { inside($0, urges) }
        guard let most = counts.max(), most * 2 >= urges.count else { return nil }
        // Several starts can hold the same urges: the last of them begins when the urges do.
        let start = (0..<24).first { counts[$0] == most && counts[($0 + 1) % 24] < most } ?? 0
        let newest = urges.suffix(needed)
        let recent = inside(start, newest)
        return recent * 2 >= newest.count ? Window(start: start, inside: recent, of: newest.count) : nil
    }
}
