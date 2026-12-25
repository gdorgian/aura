import Foundation

/// Which Sober notices go, when, and with which words (design: `Features/sober-mini-app-2026-12-22.md`, section 7). Pure:
/// the app gives it the counters, the wearer's hours and what was sent before, and only schedules what it answers. The
/// same input always gives the same plan, so planning again changes nothing by itself.
///
/// It works by the wearer's days, not the calendar's: a day runs from waking to thirty minutes before bed, also when the
/// waking is after noon and the bed is in the morning. Nothing is ever placed outside a day.
public enum SoberNoticePlan {

    /// In the order they go first.
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case after, hard, chip, planned, morning, evening, weekly
        /// "Check on me": the wearer asks for it and `check` words it. The plan never makes one, and it counts for nothing.
        case check
    }

    /// The lists of lines. `first` is the first week's, sent in the morning's or the evening's place.
    public enum Pool: String, CaseIterable, Sendable {
        case after, hard, chip, planned, morning, evening, weekly, check, first
    }

    public static let aDay = 2
    public static let apartHours = 3
    /// Minutes kept clear of Aura's own bedtime and streak notices.
    public static let clearMinutes = 60
    /// Days without an opening after which nothing more goes.
    public static let silentAfter = 3
    /// A chip of so many days still goes in the silence, once.
    public static let silentChip = 30
    /// Days before a line may come again.
    public static let freshDays = 14
    /// Hard-hour notices in a row with no opening before they pause.
    public static let pauseAfter = 3
    public static let checkMinutes = 20
    static let warnMinutes = 20
    static let firstDays = 7
    /// The day of someone whose nights Aura does not know yet.
    static let usualFrom = 7 * 60, usualTo = 22 * 60
    /// The last minutes before the quiet hours are left free.
    static let margin = 10

    public struct Counter: Sendable {
        public var id: String
        /// Free since, unix seconds; ahead of now for one still to begin.
        public var since: Int
        /// Whether its morning and evening questions are on.
        public var asks: Bool
        /// The hour the hard three begin, on weekdays and weekends: learned or chosen, never a guess.
        public var weekday: Int?
        public var weekend: Int?
        /// Its urges and slips.
        public var moments: [Date]
        /// The days with a slip, by key.
        public var slipDays: Set<String>
        /// The counter as its chips' moment sees it.
        public var chip: SoberChips.Running
        /// The lines that name the habit; empty unless the wearer shows details.
        public var named: [Pool: [String]]

        public init(id: String, since: Int, asks: Bool = true, weekday: Int? = nil, weekend: Int? = nil, moments: [Date] = [],
                    slipDays: Set<String> = [], chip: SoberChips.Running, named: [Pool: [String]] = [:]) {
            self.id = id; self.since = since; self.asks = asks; self.weekday = weekday; self.weekend = weekend
            self.moments = moments; self.slipDays = slipDays; self.chip = chip; self.named = named
        }
    }

    public struct Goal: Sendable {
        public var id: String
        /// The hour the wearer set, for each day with a plan that is still open.
        public var hours: [String: Int]
        public init(id: String, hours: [String: Int]) { self.id = id; self.hours = hours }
    }

    /// One notice that was planned: sent once its time is past.
    public struct Sent: Codable, Equatable, Sendable {
        public var kind: Kind
        public var id: String?
        /// What it was about, so nothing is said twice.
        public var ref: String
        public var line: String
        public var at: Date
        /// The end of the hard hours it was about. Aura opened before then answers it.
        public var until: Date?
        public var opened: Bool

        public init(kind: Kind, id: String? = nil, ref: String, line: String, at: Date, until: Date? = nil, opened: Bool = false) {
            self.kind = kind; self.id = id; self.ref = ref; self.line = line; self.at = at; self.until = until; self.opened = opened
        }
    }

    public struct Input: Sendable {
        public var counters: [Counter] = []
        public var goals: [Goal] = []
        public var on: Set<Kind> = []
        /// Every line there is, by list, in the order they are used.
        public var lines: [Pool: [String]] = [:]
        /// Lines Svea or the morning said today in the same words.
        public var said: Set<String> = []
        /// The usual wake, minutes after midnight, by weekday (`NoticeRules.usualWake`), and the coming night's need. Empty until known.
        public var wakes: [Int: Int] = [:]
        public var need = 480
        /// Minutes of the day the wearer set; nil follows waking and bed.
        public var morningAt: Int?
        public var eveningAt: Int?
        /// The days with a morning's promise and with an evening's answer, by key.
        public var promised: Set<String> = []
        public var answered: Set<String> = []
        public var sick: Set<String> = []
        /// The last time the wearer opened Aura.
        public var opened: Date?
        /// Aura's own bedtime and streak notices.
        public var others: [Date] = []
        /// Whether there is a week to look at.
        public var weekly = false
        /// When a chip's moment last played (`SoberChips.due`).
        public var lastMoment: Int?
        public var sent: [Sent] = []
        public init() {}
    }

    // MARK: The plan

    /// What to have pending at `now`: the wearer's present day and the next, two notices each at most, and the next chip
    /// that is further away. At most five.
    public static func plan(_ input: Input, now: Date, calendar: Calendar = .current) -> [Sent] {
        guard let opened = input.opened, let silence = calendar.date(byAdding: .day, value: silentAfter, to: opened) else { return [] }
        var planner = Planner(input: input, now: now, calendar: calendar, silence: silence)
        let first = planner.present
        for start in [first, planner.shift(first, 1)] { planner.fill(planner.day(start)) }
        planner.farChip(after: planner.day(planner.shift(first, 1)).last)
        return planner.out.sorted { $0.at < $1.at }
    }

    /// The words of a "Check on me". It always goes, so with no line fresh the one unused the longest comes back.
    public static func check(_ lines: [String], sent: [Sent], at: Date, calendar: Calendar = .current) -> String? {
        lines.first { isFresh($0, sent: sent, at: at, calendar: calendar) }
            ?? lines.min { last($0, sent) ?? .distantPast < last($1, sent) ?? .distantPast }
    }

    /// The hours nothing comes in on the day that begins at `start`, as the minutes the day runs from and to.
    public static func hours(on start: Date, wakes: [Int: Int], need: Int, calendar: Calendar = .current) -> (from: Int, to: Int) {
        let next = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        guard let wake = wakes[calendar.component(.weekday, from: start)], let after = wakes[calendar.component(.weekday, from: next)] else {
            return (usualFrom, usualTo)
        }
        let to = NoticeRules.bedtime(wakeMinute: after, need: need).nudge
        return to - wake >= 6 * 60 ? (wake, to) : (usualFrom, usualTo)
    }

    /// "2026-12-23", the key the log files a day under.
    public static func key(_ day: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    // MARK: What was sent

    /// The hard-hour notices sent last that Aura was not opened for.
    static func unopened(_ sent: [Sent], now: Date) -> Int {
        sent.filter { $0.kind == .hard && $0.at <= now }.sorted { $0.at > $1.at }.prefix { !$0.opened }.count
    }

    /// The warning before the hard hours rests until the wearer turns it on again.
    public static func isPaused(_ sent: [Sent], now: Date) -> Bool { unopened(sent, now: now) >= pauseAfter }

    /// Aura was opened at `now`: the hard hours still running were answered.
    public static func opening(_ sent: [Sent], now: Date) -> [Sent] {
        sent.map { s in
            var s = s
            if s.at <= now, let until = s.until, now < until { s.opened = true }
            return s
        }
    }

    /// What the next plan still needs of what was sent.
    public static func kept(_ sent: [Sent], now: Date, calendar: Calendar = .current) -> [Sent] {
        let from = calendar.date(byAdding: .day, value: -(freshDays + 1), to: now) ?? now
        // A check-in still to come was asked for: no new plan takes it back.
        let past = sent.filter { $0.at <= now || $0.kind == .check }.sorted { $0.at < $1.at }
        let hard = Set(past.filter { $0.kind == .hard }.suffix(pauseAfter).map(\.ref))
        // The chip said in a silence is remembered as long as the silence lasts.
        let chip = past.last { $0.kind == .chip }?.ref
        return past.filter { $0.at >= from || hard.contains($0.ref) || $0.ref == chip }
    }

    private static func last(_ line: String, _ sent: [Sent]) -> Date? { sent.filter { $0.line == line }.map(\.at).max() }

    static func isFresh(_ line: String, sent: [Sent], at: Date, calendar: Calendar) -> Bool {
        guard let used = last(line, sent) else { return true }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: used), to: calendar.startOfDay(for: at)).day ?? 0
        return days >= freshDays
    }
}

private extension SoberNoticePlan {
    /// One day of the wearer: from waking until the quiet hours.
    struct Day {
        var start: Date
        var key: String
        var from: Date
        var to: Date
        /// The last minute something may come.
        var last: Date { to.addingTimeInterval(-Double(margin) * 60) }
    }

    struct Candidate {
        var kind: Kind
        var id: String?
        var ref: String
        /// The time it wants, and how far it may move.
        var at: Date
        var range: ClosedRange<Date>
        var until: Date?
        var lines: [String]
        /// Goes in the silence too.
        var silent = false
        var fits: (Date) -> Bool = { _ in true }
    }

    struct Planner {
        let input: Input
        let now: Date
        let calendar: Calendar
        let silence: Date
        var out: [Sent] = []

        init(input: Input, now: Date, calendar: Calendar, silence: Date) {
            self.input = input; self.now = now; self.calendar = calendar; self.silence = silence
        }

        private var delivered: [Sent] { input.sent.filter { $0.at <= now && $0.kind != .check } }

        func shift(_ day: Date, _ days: Int) -> Date { calendar.date(byAdding: .day, value: days, to: day) ?? day }
        /// By the clock, so a night the clocks change moves nothing.
        private func time(_ minute: Int, on day: Date) -> Date { HabitClock.date(minute, on: day, calendar: calendar) }

        func day(_ start: Date) -> Day {
            let h = SoberNoticePlan.hours(on: start, wakes: input.wakes, need: input.need, calendar: calendar)
            return Day(start: start, key: SoberNoticePlan.key(start, calendar: calendar), from: time(h.from, on: start), to: time(h.to, on: start))
        }

        /// The midnight the wearer's present day began after: yesterday's while they are still up past twelve.
        var present: Date {
            let today = calendar.startOfDay(for: now), yesterday = shift(today, -1)
            return now < day(yesterday).to ? yesterday : today
        }

        // MARK: A day

        mutating func fill(_ day: Day) {
            let next = self.day(shift(day.start, 1)).from
            var count = delivered.filter { $0.at >= day.from && $0.at < next }.count
            for c in candidates(day) {
                guard count < aDay else { return }
                if c.kind == .hard, SoberNoticePlan.unopened(input.sent, now: now) + out.filter({ $0.kind == .hard }).count >= pauseAfter { continue }
                if add(c, day) { count += 1 }
            }
        }

        /// Everything the day could hold, the most important first.
        private func candidates(_ day: Day) -> [Candidate] {
            let after = self.after(day)
            guard !input.sick.contains(day.key) else { return after }
            let all: [[Candidate]] = [after, hard(day), Array(chips(day).prefix(1)), planned(day), morning(day), evening(day), weekly(day)]
            return all.flatMap { $0 }
        }

        /// Puts `c` at the nearest time that breaks no rule. False when there is none.
        private mutating func add(_ c: Candidate, _ day: Day) -> Bool {
            guard input.on.contains(c.kind), !(delivered + out).contains(where: { $0.ref == c.ref }),
                  // A time already past is not made up for, unless this one was on its way.
                  c.at > now || input.sent.contains(where: { $0.ref == c.ref && $0.at > now }) else { return false }
            let lower = max(c.range.lowerBound, day.from, now.addingTimeInterval(60))
            let upper = min(c.range.upperBound, day.last, c.silent ? .distantFuture : silence)
            let earlier = delivered + out
            // What it keeps away from, and how far.
            var near: [(at: Date, by: Double)] = []
            for other in input.others { near.append((at: other, by: Double(clearMinutes) * 60)) }
            for one in earlier { near.append((at: one.at, by: Double(apartHours) * 3_600)) }
            var tries: [Date] = [c.at, lower, upper]
            for n in near { tries += [n.at.addingTimeInterval(-n.by), n.at.addingTimeInterval(n.by)] }
            let free = tries.map(wholeMinute).filter { t in
                t >= lower && t <= upper && c.fits(t) && near.allSatisfy { abs($0.at.timeIntervalSince(t)) >= $0.by }
            }
            let at = free.min { a, b in
                let x = abs(a.timeIntervalSince(c.at)), y = abs(b.timeIntervalSince(c.at))
                return x == y ? a < b : x < y
            }
            guard let at, let line = c.lines.first(where: { !input.said.contains($0) && SoberNoticePlan.isFresh($0, sent: earlier, at: at, calendar: calendar) })
            else { return false }
            out.append(Sent(kind: c.kind, id: c.id, ref: c.ref, line: line, at: at, until: c.until))
            return true
        }

        /// Notices are set by the minute: rounded up, so a chip is never announced before it is reached.
        private func wholeMinute(_ t: Date) -> Date {
            Date(timeIntervalSinceReferenceDate: (t.timeIntervalSinceReferenceDate / 60).rounded(.up) * 60)
        }

        private func lines(_ pool: Pool, named: Counter? = nil) -> [String] { (named?.named[pool] ?? []) + (input.lines[pool] ?? []) }

        private func running(at t: Date) -> [Counter] { input.counters.filter { Double($0.since) <= t.timeIntervalSince1970 } }

        // MARK: The notices

        private func after(_ day: Day) -> [Candidate] {
            let before = SoberNoticePlan.key(shift(day.start, -1), calendar: calendar)
            // The morning's card says it too: once that is answered, it was seen.
            guard !input.promised.contains(day.key), let c = input.counters.first(where: { $0.slipDays.contains(before) }) else { return [] }
            let at = max(time(10 * 60, on: day.start), day.from)
            return [Candidate(kind: .after, id: c.id, ref: "after-" + day.key, at: at, range: at...at.addingTimeInterval(8 * 3_600), lines: lines(.after, named: c))]
        }

        private func hard(_ day: Day) -> [Candidate] {
            let before = self.day(shift(day.start, -1))
            return input.counters.flatMap { c in
                (0...1).compactMap { shifted -> Candidate? in
                    let on = shift(day.start, shifted), next = self.day(shift(day.start, 1)).from
                    // Hours after midnight belong to the evening before, as they were learned.
                    func hour(_ back: Int) -> Int? {
                        HabitClock.isWeekend(shift(on, -back), byMorning: false, calendar: calendar) ? c.weekend : c.weekday
                    }
                    let early = hour(1).flatMap { $0 < SoberHours.dayStart / 60 ? $0 : nil }, late = hour(0).flatMap { $0 >= SoberHours.dayStart / 60 ? $0 : nil }
                    for start in [early, late].compactMap({ $0 }) {
                        let begins = time(start * 60, on: on), ends = begins.addingTimeInterval(Double(SoberHours.length) * 3_600)
                        guard Double(c.since) <= begins.timeIntervalSince1970,
                              !c.moments.contains(where: { $0 >= begins.addingTimeInterval(-3_600) && $0 < ends }) else { continue }
                        let warn = begins.addingTimeInterval(-Double(warnMinutes) * 60)
                        let at: Date, range: ClosedRange<Date>
                        if warn >= day.from, warn < day.to {
                            at = min(warn, day.last)
                            range = at.addingTimeInterval(-7_200)...at
                        } else if warn < day.from, warn >= before.to, day.from < begins.addingTimeInterval(7_200) {
                            // The wearer wakes into them.
                            at = day.from
                            range = at...begins.addingTimeInterval(7_200)
                        } else if warn >= day.to, warn < next, next >= begins.addingTimeInterval(7_200) {
                            // They come at night: the warning goes before the quiet hours.
                            at = day.last
                            range = at.addingTimeInterval(-7_200)...at
                        } else { continue }
                        return Candidate(kind: .hard, id: c.id, ref: "hard-\(c.id)-\(SoberNoticePlan.key(on, calendar: calendar))-\(start)", at: at, range: range,
                                         until: ends, lines: lines(.hard, named: c))
                    }
                    return nil
                }
            }
        }

        /// The chip each counter reaches on this day, or reached at night just before it, the greatest first.
        private func chips(_ day: Day) -> [Candidate] {
            input.counters.compactMap { c -> (Int, Candidate)? in
                guard let days = SoberMath.reached(since: c.since, now: Int(day.last.timeIntervalSince1970), calendar: calendar).last else { return nil }
                let reached = Date(timeIntervalSince1970: TimeInterval(SoberMath.date(of: days, since: c.since, calendar: calendar)))
                guard reached >= shift(day.start, -1) else { return nil }
                let hour = calendar.component(.hour, from: reached)
                let at = reached >= day.from && (6..<22).contains(hour) ? reached : max(time(9 * 60, on: day.start), day.from)
                guard at >= reached, at <= day.last else { return nil }
                let silent = days >= silentChip && !(delivered + out).contains { $0.kind == .chip && $0.at >= silence }
                return (days, Candidate(kind: .chip, id: c.id, ref: "chip-\(c.id)-\(c.since)-\(days)", at: at, range: at...day.last,
                                        lines: lines(.chip), silent: silent, fits: { t in
                    // Only what the page will really give then.
                    SoberChips.due(input.counters.map(\.chip), now: Int(t.timeIntervalSince1970), openUrge: false, lastMoment: input.lastMoment, calendar: calendar)
                        .contains { $0.id == c.id }
                }))
            }.sorted { ($0.0, $1.1.ref) > ($1.0, $0.1.ref) }.map(\.1)
        }

        /// The next chip beyond the two days: the one thing that may come after a long silence.
        mutating func farChip(after from: Date) {
            guard input.on.contains(.chip) else { return }
            let ahead = input.counters.compactMap { c -> (Date, Counter)? in
                var at = max(from, Date(timeIntervalSince1970: TimeInterval(c.since)))
                for _ in 0..<SoberMath.schedule.count {
                    let days = SoberMath.next(since: c.since, now: Int(at.timeIntervalSince1970), calendar: calendar)
                    at = Date(timeIntervalSince1970: TimeInterval(SoberMath.date(of: days, since: c.since, calendar: calendar)))
                    if days >= silentChip || at < silence { return (at, c) }
                }
                return nil
            }.sorted { $0.0 < $1.0 }
            for (at, c) in ahead {
                for shifted in 0...1 {
                    let day = self.day(shift(calendar.startOfDay(for: at), shifted))
                    if let chip = chips(day).first(where: { $0.id == c.id }), add(chip, day) { return }
                }
            }
        }

        private func planned(_ day: Day) -> [Candidate] {
            input.goals.compactMap { g in
                guard let hour = g.hours[day.key] else { return nil }
                var begins = time(hour * 60, on: day.start)
                if begins < day.from { begins = time(hour * 60 + 1_440, on: day.start) }
                let at = begins.addingTimeInterval(-3_600)
                return Candidate(kind: .planned, id: g.id, ref: "planned-\(g.id)-\(day.key)-\(hour)", at: at,
                                 range: at.addingTimeInterval(-7_200)...begins.addingTimeInterval(-900), lines: lines(.planned))
            }
        }

        private func morning(_ day: Day) -> [Candidate] {
            let learned = day.from.addingTimeInterval(input.wakes.isEmpty ? 3_600 : 1_800)
            let at = input.morningAt.map { set($0, in: day, early: true) } ?? learned
            guard !input.promised.contains(day.key) else { return [] }
            return asked(.morning, at: at, range: at...at.addingTimeInterval(4 * 3_600), day, first: true)
        }

        private func evening(_ day: Day) -> [Candidate] {
            // An hour before bed is half an hour before the quiet hours.
            let learned = input.wakes.isEmpty ? time(21 * 60, on: day.start) : day.to.addingTimeInterval(-1_800)
            let at = input.eveningAt.map { set($0, in: day, early: false) } ?? learned
            guard !input.answered.contains(day.key), at <= day.last else { return [] }
            return asked(.evening, at: at, range: at.addingTimeInterval(-3 * 3_600)...day.last, day, first: !input.on.contains(.morning))
        }

        /// One question for all counters. In a counter's first week its note comes in the question's place.
        private func asked(_ kind: Kind, at: Date, range: ClosedRange<Date>, _ day: Day, first: Bool) -> [Candidate] {
            let running = self.running(at: at), asking = running.filter(\.asks), pool = Pool(rawValue: kind.rawValue) ?? .morning
            guard let front = asking.first else { return [] }
            var words: [String] = []
            for c in asking where first {
                let into = Int(at.timeIntervalSince1970) - c.since
                guard into < firstDays * SoberMath.day else { continue }
                let notes = c.named[.first] ?? [], n = into / SoberMath.day
                words = (n < notes.count ? [notes[n]] : []) + lines(.first)
                break
            }
            // A pack's line speaks for one habit, and in the evening of a day without it.
            let one = running.count == 1 && !(kind == .evening && front.slipDays.contains(day.key))
            words += lines(pool, named: one ? front : nil)
            return [Candidate(kind: kind, id: front.id, ref: kind.rawValue + "-" + day.key, at: at, range: range, lines: words)]
        }

        /// A time the wearer set, on this day: after midnight it is the day after, and inside the quiet hours it waits at their edge.
        private func set(_ minute: Int, in day: Day, early: Bool) -> Date {
            [minute, minute + 1_440].map { time($0, on: day.start) }.first { $0 >= day.from && $0 <= day.last } ?? (early ? day.from : day.last)
        }

        private func weekly(_ day: Day) -> [Candidate] {
            guard input.weekly, calendar.component(.weekday, from: day.start) == 1 else { return [] }
            let at = min(max(time(18 * 60, on: day.start), day.from), day.last)
            return [Candidate(kind: .weekly, ref: "weekly-" + day.key, at: at, range: at.addingTimeInterval(-7_200)...at.addingTimeInterval(3 * 3_600), lines: lines(.weekly))]
        }
    }
}
