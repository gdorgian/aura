import Foundation

/// When each of Today's time-of-day cards shows, from the wearer's own sleep and habits. Useful
/// from the first night on: with no habit yet a card starts from today's wake or the usual bedtime, and the habit then
/// moves it. Pure: the app reads the logs and the switches.
public enum DayCardTiming {
    /// Whose day it is, and where in it `now` is.
    public struct Person {
        public let now: Date
        public let calendar: Calendar
        /// Main sleeps that ended by now: when each began and when the wearer woke.
        public let nights: [(start: Date, wake: Date)]
        /// The usual bedtime and wake, as minutes of the day; 23:00 and 7:00 before the first night.
        public let bedtime: Int
        public let wake: Int
        /// The minute the wearer's day starts: the middle of their usual sleep, so an evening that runs past midnight,
        /// or a night worker's morning before bed, stays on the day it began.
        public let dayStart: Int
        /// The wake this day began with; nil until its night is in, as before the strap syncs.
        public let woke: Date?
        public let day: Date
        /// Tonight's bedtime when an alarm sets it; nil keeps the usual one.
        let tonight: Date?

        public init(now: Date, nights: [(start: Date, wake: Date)], bedtime: Int, wake: Int, tonight: Date? = nil,
                    calendar: Calendar = .current) {
            self.tonight = tonight
            self.now = now
            self.calendar = calendar
            self.nights = nights.filter { $0.wake <= now }
            self.bedtime = bedtime
            self.wake = wake
            dayStart = Self.dayStart(bedtime: bedtime, wake: wake)
            woke = self.nights.map(\.wake).max().flatMap { now.timeIntervalSince($0) < Self.longestDay ? $0 : nil }
            day = Self.day(now, woke: woke, dayStart: dayStart, calendar: calendar)
        }

        public static func dayStart(bedtime: Int, wake: Int) -> Int {
            let asleep = ((wake - bedtime) % 1440 + 1440) % 1440
            return (bedtime + asleep / 2) % 1440
        }

        static let longestDay: TimeInterval = 18 * 3600
        /// The day `now` is in: the one its wake began, however late the wearer stays up (a wake up to three hours before
        /// the usual day starts is an early one, not the day before); by the clock while that wake is not known.
        public static func day(_ now: Date, woke: Date?, dayStart: Int, calendar: Calendar = .current) -> Date {
            let awake = woke.map { now >= $0 && now.timeIntervalSince($0) < longestDay } == true
            return HabitClock.place(awake ? woke!.addingTimeInterval(3 * 3600) : now, dayStart: dayStart, calendar: calendar).day
        }

        /// The wake, or the usual one while it is not known.
        public var wokeOrUsual: Date { woke ?? date(wake) }
        /// Tonight's bedtime.
        public var bed: Date { tonight ?? date(bedtime) }

        /// A minute of the day as a time in the wearer's day: 1:30 at night comes after its evening.
        public func date(_ minuteOfDay: Int) -> Date {
            HabitClock.date(minuteOfDay < dayStart ? minuteOfDay + 1440 : minuteOfDay, on: day, calendar: calendar)
        }

        public func day(of date: Date) -> Date {
            if let woke, date >= woke, date <= now { return day }
            return HabitClock.place(date, dayStart: dayStart, calendar: calendar).day
        }
        /// The day of `date` as the app files it for this wearer.
        public func isToday(_ date: Date) -> Bool { day(of: date) == day || calendar.isDate(date, inSameDayAs: now) }
        /// A bedtime on the evening it ends: within twelve hours of the usual one, so an early or a late one stays there.
        func evening(_ start: Date) -> HabitClock.Sample {
            let usual = bedtime < dayStart ? bedtime + 1440 : bedtime
            let clock = calendar.dateComponents([.hour, .minute], from: start)
            var minute = (clock.hour ?? 0) * 60 + (clock.minute ?? 0), back = 0
            while minute < usual - 720 { minute += 1440; back += 1 }
            let date = calendar.startOfDay(for: start)
            return .init(day: calendar.date(byAdding: .day, value: -back, to: date) ?? date, minute: minute)
        }
        /// Today with what tells days apart. `evening`: Friday and Saturday count as the weekend, as its next morning is off.
        func today(evening: Bool = false, workouts: Set<Date> = []) -> HabitClock.Day {
            .init(day: day, weekend: HabitClock.isWeekend(day, byMorning: evening, calendar: calendar), workout: workouts.contains(day))
        }
    }

    /// A card's time today.
    public struct Window: Equatable, Sendable {
        /// Its time, and when it comes and goes.
        public let at: Date
        public let from: Date
        public let to: Date
        /// The time is the wearer's own, regular enough to say "you usually do this about now".
        public let usual: Bool

        public init(at: Date, from: Date, to: Date, usual: Bool = false) {
            self.at = at
            self.from = from
            self.to = to
            self.usual = usual
        }

        public func isOpen(_ now: Date) -> Bool { now >= from && now < to }
        /// When it next opens or closes; nil once it is over.
        public func edge(after now: Date) -> Date? { now < from ? from : now < to ? to : nil }
        /// The wearer's own time is about now; the card stays longer than that for a day it is missed.
        public func isUsual(_ now: Date) -> Bool { usual && now < at.addingTimeInterval(90 * 60) }
        /// Open at least until `end`: a habit moves a card's time, and never makes it leave sooner.
        func lasting(until end: Date) -> Window { Window(at: at, from: from, to: max(to, end), usual: usual) }
        /// Moved later by put-aways: its end moves too, but never past `limit`.
        func later(_ minutes: Int, until limit: Date? = nil) -> Window {
            let by = TimeInterval(minutes * 60)
            let end = to.addingTimeInterval(by)
            return Window(at: at.addingTimeInterval(by), from: from.addingTimeInterval(by), to: limit.map { min($0, end) } ?? end, usual: usual)
        }
    }

    private static func around(_ at: Date, before: Int, after: Int, usual: Bool = false) -> Window {
        Window(at: at, from: at.addingTimeInterval(TimeInterval(-before * 60)), to: at.addingTimeInterval(TimeInterval(after * 60)), usual: usual)
    }

    /// The habit after each day's wake, as today's window. Nil while today's wake is not known.
    private static func afterWake(_ events: [HabitClock.Sample], _ p: Person, workouts: Set<Date>) -> Window? {
        guard let woke = p.woke,
              let w = HabitClock.learn(events, days: HabitClock.days(before: p.day, workouts: workouts, calendar: p.calendar),
                                       today: p.today(workouts: workouts)) else { return nil }
        func at(_ minute: Int) -> Date { woke.addingTimeInterval(TimeInterval(minute * 60)) }
        return Window(at: at(w.usual), from: max(woke, at(w.from)), to: at(w.to), usual: !w.loose)
    }

    // MARK: The cards

    public enum Slot: CaseIterable, Sendable { case morning, midday, evening }

    /// A supplement slot. `taken`: when it was ticked before, with each day's outcome (`boost`). `set`: the wearer's own
    /// time from Settings, used while it is later than today's wake.
    public static func supplements(_ slot: Slot, taken: [Date], boost: ([HabitClock.Sample]) -> [HabitClock.Sample] = { $0 },
                                   set: Int?, person p: Person, workouts: Set<Date> = [], shift: Int = 0) -> Window {
        let learned: Window?
        if slot != .evening, !p.nights.isEmpty {
            learned = afterWake(boost(HabitClock.afterWake(taken, wakes: p.nights.map(\.wake), dayStart: p.dayStart, calendar: p.calendar)),
                                p, workouts: workouts)
        } else {
            learned = HabitClock.learn(boost(HabitClock.onClock(taken, dayStart: p.dayStart, calendar: p.calendar)),
                                       days: HabitClock.days(before: p.day, byMorning: slot == .evening, workouts: workouts, calendar: p.calendar),
                                       today: p.today(evening: slot == .evening, workouts: workouts))
                .map { w in
                    func at(_ minute: Int) -> Date { HabitClock.date(minute, on: p.day, calendar: p.calendar) }
                    return Window(at: at(w.usual), from: at(w.from), to: at(w.to), usual: !w.loose)
                }
        }
        let woke = p.wokeOrUsual
        let end = switch slot {
        case .morning: woke.addingTimeInterval(4 * 3600)
        case .midday: woke.addingTimeInterval(9 * 3600)
        case .evening: p.bed
        }
        if let learned { return learned.lasting(until: end).later(shift) }
        // A morning or midday time the wearer slept through is over; only an evening runs past midnight.
        if let own = set.map({ slot == .evening ? p.date($0) : HabitClock.date($0, on: p.day, calendar: p.calendar) }), own > woke.addingTimeInterval(15 * 60) { return around(own, before: 30, after: 120).later(shift) }
        switch slot {
        // From the wake on, while the morning lasts.
        case .morning: return Window(at: woke.addingTimeInterval(15 * 60), from: woke, to: end).later(shift)
        case .midday: return around(woke.addingTimeInterval(6 * 3600), before: 60, after: 180).later(shift)
        case .evening: return Window(at: p.bed.addingTimeInterval(-2 * 3600), from: p.bed.addingTimeInterval(-150 * 60), to: end)
                .later(shift, until: p.bed)
        }
    }

    /// The weigh-in: the wearer's own time after waking, or the three hours after today's wake while the week is short
    /// of `aWeek`. Nil for someone who never weighs in and has no scale, and once today's weight is in.
    public static func weighIn(timed: [Date], boost: ([HabitClock.Sample]) -> [HabitClock.Sample] = { $0 }, all: [Date],
                               hasScale: Bool, aWeek: Int = 3, person p: Person, workouts: Set<Date> = [], shift: Int = 0) -> Window? {
        guard hasScale || !all.isEmpty, !all.contains(where: p.isToday) else { return nil }
        let samples = HabitClock.afterWake(timed, wakes: p.nights.map(\.wake), dayStart: p.dayStart, calendar: p.calendar)
        let end = p.wokeOrUsual.addingTimeInterval(3 * 3600)
        if let learned = afterWake(boost(samples), p, workouts: workouts) { return learned.lasting(until: end).later(shift) }
        let weekAgo = p.now.addingTimeInterval(-7 * 86_400)
        guard Set(all.filter { $0 >= weekAgo }.map(p.day(of:))).count < aWeek else { return nil }
        let woke = p.wokeOrUsual
        return Window(at: woke.addingTimeInterval(10 * 60), from: woke, to: end).later(shift)
    }

    /// An hour before bed. `nights`: the bedtimes to learn from; `bed` is the time to be in bed, the window's end.
    public static func alarm(nights: [Date], boost: ([HabitClock.Sample]) -> [HabitClock.Sample] = { $0 }, person p: Person,
                             shift: Int = 0) -> (window: Window, bed: Date) {
        let learned = HabitClock.learn(boost(nights.map(p.evening)),
                                       days: HabitClock.days(before: p.day, byMorning: true, calendar: p.calendar),
                                       today: p.today(evening: true))
        let bed = learned.map { HabitClock.date($0.usual, on: p.day, calendar: p.calendar) } ?? p.bed
        let early = learned.map { $0.usual - $0.from } ?? 30
        // A loose bedtime is often passed while still up.
        let end = bed.addingTimeInterval(TimeInterval((learned.map { min(60, ($0.to - $0.usual - 30) / 2) } ?? 0) * 60))
        let at = bed.addingTimeInterval(-3600)
        return (Window(at: at, from: at.addingTimeInterval(TimeInterval(-early * 60)), to: end, usual: learned?.loose == false)
            .later(shift, until: end), bed)
    }

    /// The evening log: the wearer's own time, or the hour and a half before bed. Nil until one evening was answered,
    /// and once this one is. `answered`: when answers were given by hand.
    public static func evening(answered: [Date], boost: ([HabitClock.Sample]) -> [HabitClock.Sample] = { $0 }, person p: Person,
                               shift: Int = 0) -> Window? {
        let evenings = Self.evenings(answered, person: p)
        guard evenings.contains(where: { p.day(of: $0) != p.day }), !evenings.contains(where: { p.day(of: $0) == p.day }) else { return nil }
        let learned = HabitClock.learn(boost(HabitClock.onClock(evenings, dayStart: p.dayStart, calendar: p.calendar)),
                                       days: HabitClock.days(before: p.day, byMorning: true, calendar: p.calendar),
                                       today: p.today(evening: true))
        guard let w = learned else {
            let at = p.bed.addingTimeInterval(-90 * 60)
            return Window(at: at, from: at, to: p.bed).later(shift, until: p.bed)
        }
        func at(_ minute: Int) -> Date { HabitClock.date(minute, on: p.day, calendar: p.calendar) }
        return Window(at: at(w.usual), from: at(w.from), to: max(p.bed, at(w.usual + 60)), usual: !w.loose)
            .later(shift, until: max(p.bed, at(w.usual + 60)))
    }

    /// The answers given in an evening: from 17:00, or six hours before an earlier bedtime.
    private static func evenings(_ answered: [Date], person p: Person) -> [Date] {
        let from = min(17 * 60, (p.bedtime < p.dayStart ? p.bedtime + 1440 : p.bedtime) - 360)
        return answered.filter { HabitClock.place($0, dayStart: p.dayStart, calendar: p.calendar).minute >= from }
    }

    /// Whether this evening's log is done.
    public static func isLogged(_ answered: [Date], person p: Person) -> Bool {
        evenings(answered, person: p).contains { p.day(of: $0) == p.day }
    }

    /// The hour before the last good time for caffeine, `lead` minutes before bed. Nil when no caffeine was logged lately.
    public static func caffeine(logged: Bool, lead: Int, person p: Person, shift: Int = 0) -> Window? {
        guard logged else { return nil }
        let last = p.bed.addingTimeInterval(TimeInterval(-lead * 60))
        guard last > p.wokeOrUsual else { return nil }
        return Window(at: last, from: last.addingTimeInterval(-3600), to: last).later(shift, until: last)
    }

    /// The usual training time on a usual training day: this weekday in both of the last two weeks, or any day for
    /// someone who trains at least every other day. Nil when the times are too scattered to name one.
    public static func training(_ starts: [Date], person p: Person) -> Date? {
        let samples = HabitClock.onClock(starts, dayStart: p.dayStart, calendar: p.calendar)
        let days = Set(samples.map(\.day))
        let sameWeekday = [7, 14].allSatisfy { back in
            p.calendar.date(byAdding: .day, value: -back, to: p.day).map(days.contains) ?? false
        }
        let past = HabitClock.days(before: p.day, calendar: p.calendar)
        guard !days.contains(p.day), sameWeekday || past.filter({ days.contains($0.day) }).count >= HabitClock.lookbackDays / 2,
              let w = HabitClock.learn(samples, days: past, today: p.today(), needed: 2), !w.loose else { return nil }
        return HabitClock.date(w.usual, on: p.day, calendar: p.calendar)
    }

    // MARK: The three that show

    public static let cap = 3

    /// The cards of `due` in the stack: the `cap` that close soonest, then the ones nearest their time. One put away
    /// today takes no place, so the next one can come; it stays listed with the day's others.
    public static func shown(_ due: [(id: String, window: Window)], putAway: Set<String>, now: Date) -> Set<String> {
        let waiting = due.filter { !putAway.contains($0.id) }.sorted { a, b in
            a.window.to != b.window.to ? a.window.to < b.window.to
                : abs(a.window.at.timeIntervalSince(now)) < abs(b.window.at.timeIntervalSince(now))
        }
        return Set(due.map(\.id)).intersection(putAway).union(waiting.prefix(cap).map(\.id))
    }
}
