import Foundation
import WhoopStore

// JetLagReading.swift — what the app feeds the schedule (the nights read against it) and what it reads back
// from it (the item to act on now, the meter). Pure, DB-free.
extension JetLagCoach {

    // MARK: Nights in

    /// A day's planned sleep as one span: the engine may cut it at take-off, landing, sunrise or sunset.
    public static func sleepSpan(_ day: PlanDay) -> (start: Date, end: Date)? {
        let sleeps = day.items.filter { $0.kind == .sleep }
        guard let start = sleeps.map(\.start).min(), let end = sleeps.map(\.end).max() else { return nil }
        return (start, end)
    }

    /// A night counts for a planned sleep when their middles are this close.
    public static let matchHours = 9.0
    /// A planned night is read only this long after its planned wake, so a late wake is not cut off.
    public static let readGraceHours = 6.0

    /// The nights read so far, `reports[i]` for day i: day i's planned sleep comes from the schedule built from the
    /// reports before it, and is matched to the recorded main sleep whose middle is nearest, within `matchHours`.
    /// A recorded night is used once. Reading stops at the first planned night not yet over (with
    /// `readGraceHours`). `context` says, for a planned sleep and its night, whether something other than the
    /// clock explains it (illness, a drink) and whether recovery was low the next morning.
    public static func readNights(trip: Trip, baseline: Baseline, nights: [Night], now: Date,
                                  context: (_ planned: (start: Date, end: Date), _ night: Night?) -> (confounded: Bool, recoveryLow: Bool))
        -> [NightReport] {
        func middle(_ a: Date, _ b: Date) -> Date { a.addingTimeInterval(b.timeIntervalSince(a) / 2) }
        var reports: [NightReport] = []
        var used = Set<Int>()
        for i in 0..<maxDays {
            let s = schedule(trip: trip, baseline: baseline, reports: reports)
            guard i < s.days.count, let sleep = sleepSpan(s.days[i]),
                  sleep.end.addingTimeInterval(readGraceHours * 3600) < now else { break }
            let mid = middle(sleep.start, sleep.end)
            let match = nights.indices.filter { !used.contains($0) }
                .map { ($0, abs(middle(nights[$0].start, nights[$0].end).timeIntervalSince(mid))) }
                .filter { $0.1 < matchHours * 3600 }
                .min { $0.1 < $1.1 }?.0
            if let match { used.insert(match) }
            let night = match.map { nights[$0] }
            let c = context(sleep, night)
            reports.append(NightReport(night: night, confounded: c.confounded, recoveryLow: c.recoveryLow))
        }
        return reports
    }

    // MARK: What to do now

    /// The order in which items running at once lead: what the wearer must do beats what they may do. Training
    /// comes after sleep, staying awake and the seek and avoid light blocks, and before "light does not matter",
    /// which fills every other waking minute.
    public static let nowOrder: [ItemKind] = [.sleep, .stayAwake, .seekLight, .melatonin, .avoidLight, .training, .shortNap,
                                              .longNap, .caffeine, .anyLight]
    /// Coffee leads only this close to its cut-off; before that the light level says more.
    public static let caffeineLeadHours = 3.0

    /// The day the item belongs to, the item, and whether it is under way (else it is the next one to come).
    public struct Current: Equatable, Sendable {
        public var day: PlanDay
        public var item: Item
        public var running: Bool
    }

    /// The item to act on at `t`: of those under way, the first in `nowOrder` (coffee only within
    /// `caffeineLeadHours` of its cut-off); else the next sleep, light, nap or melatonin item to start. Nil once the
    /// schedule is over.
    public static func current(_ s: Schedule, at t: Date) -> Current? {
        let all = s.days.flatMap { d in d.items.map { (day: d, item: $0) } }
        let running = all.filter { $0.item.start <= t && t < $0.item.end }
            .filter { $0.item.kind != .caffeine || $0.item.end.timeIntervalSince(t) < caffeineLeadHours * 3600 }
        for kind in nowOrder {
            if let pick = running.first(where: { $0.item.kind == kind }) { return Current(day: pick.day, item: pick.item, running: true) }
        }
        let actionable: Set<ItemKind> = [.sleep, .stayAwake, .seekLight, .avoidLight, .melatonin, .shortNap, .longNap]
        return all.filter { actionable.contains($0.item.kind) && $0.item.start > t }
            .min { $0.item.start < $1.item.start }
            .map { Current(day: $0.day, item: $0.item, running: false) }
    }

    /// The plan day the wearer is in at `t`: a day runs from the end of the sleep before it to the end of its own
    /// sleep, so after midnight and before that sleep ends it is still the evening's day, and the item `current`
    /// names belongs to it. The first day before the plan starts; nil once the last sleep is over.
    public static func livingDay(_ s: Schedule, at t: Date) -> Int? {
        s.days.firstIndex { (sleepSpan($0)?.end ?? $0.start.addingTimeInterval(86_400)) > t }
    }

    /// The time line of a day lived, in the day's zone: from its first item (its wake) to the end of its sleep, the
    /// start rounded down and the end up to whole hours, the end one hour later still when that makes the hours
    /// odd, so the middle tick falls on a whole hour too. The strip draws this span and labels the three.
    public static func stripSpan(_ day: PlanDay) -> (start: Date, middle: Date, end: Date) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: day.zone) ?? .gmt
        let first = day.items.map(\.start).min() ?? day.start
        let last = sleepSpan(day)?.end ?? day.items.map(\.end).max() ?? day.start.addingTimeInterval(86_400)
        let start = cal.dateInterval(of: .hour, for: first)?.start ?? first
        let floorEnd = cal.dateInterval(of: .hour, for: last)?.start ?? last
        var end = floorEnd < last ? floorEnd.addingTimeInterval(3600) : floorEnd
        var hours = Int((end.timeIntervalSince(start) / 3600).rounded())
        if hours % 2 == 1 { end = end.addingTimeInterval(3600); hours += 1 }
        return (start, start.addingTimeInterval(Double(hours / 2) * 3600), end)
    }

    // MARK: The meter

    public struct Meter: Equatable, Sendable {
        /// Hours the clock still has to go now, along the leg's way (a 10 h east trip the long way: 14).
        public var toGo: Double
        /// The leg's whole size, along the same way.
        public var legHours: Double
        public var direction: Direction
        /// The morning the plan expects the clock on local time, in the zone of that day; nil when it does not.
        public var onLocalBy: Date?
        public var onLocalZone: String?
        /// Two measured nights in a row on local time: the plan's goal was reached.
        public var reached: Bool
        /// How many days the expected morning may move either way: the clock's uncertainty over a day's move.
        public var spreadDays: Int
    }

    /// The meter at `t`: what is left after the last night slept (a day's own `toGo` is after the night that ends
    /// it, a forecast), the leg's size, and when local time is expected. Read on the day lived (`livingDay`), so
    /// after midnight before a late bed tonight's night is not counted yet.
    public static func meter(_ s: Schedule, at t: Date) -> Meter? {
        guard s.mode == .shift, !s.days.isEmpty else { return nil }
        let lived = livingDay(s, at: t)
        let over = lived == nil
        let i = lived ?? s.days.count - 1
        let day = s.days[i]
        guard let leg = s.legs.last(where: { $0.firstDay <= i }) ?? s.legs.first else { return nil }
        // A day lived after the first follows a night slept: the night that ended the day before.
        let sameLegBefore = i > 0 && s.days[i - 1].leg == day.leg
        let toGo = over ? day.toGo : sameLegBefore ? s.days[i - 1].toGo : leg.hours
        let onLocal = s.expectedOnLocalDay.map { e -> (Date, String) in
            e + 1 < s.days.count ? (s.days[e + 1].start, s.days[e + 1].zone) : (s.days[e].start.addingTimeInterval(86_400), s.days[e].zone)
        }
        let rate = day.direction == .delay || (day.direction == .none && leg.direction == .delay) ? delayLimit : advanceLimit
        return Meter(toGo: toGo, legHours: leg.hours, direction: leg.direction, onLocalBy: onLocal?.0, onLocalZone: onLocal?.1,
                     reached: s.onLocalTimeDay != nil, spreadDays: max(1, Int((day.uncertainty / rate).rounded())))
    }
}

extension JetLagCoach {
    /// The trip out a homecoming implies when no trip was built ("Back in Athens", not "You are
    /// in Athens, 7 h behind"): from `home` to the zone just left, landing when the phone moved there, the flight
    /// guessed as the hours between the two plus two, aiming at the usual sleep in the same clock hours. Its schedule
    /// and `returnLeg(…schedule:at:)` give the plan back.
    public static func impliedTrip(home: String, homecoming change: TravelZones.Change, baseline b: Baseline) -> Trip {
        let landed = Date(timeIntervalSince1970: TimeInterval(change.from.since))
        let homeZone = TimeZone(identifier: home) ?? .gmt
        let hours = abs(Double(TravelZones.offset(change.from, at: landed) - homeZone.secondsFromGMT(for: landed)) / 3600)
        let wake = wrap24(b.tminUTC + b.tminToWake + Double(homeZone.secondsFromGMT(for: landed)) / 3600)
        let bed = wrap24(wake - b.usualMinutes / 60)
        func minute(_ h: Double) -> Int { (Int((h * 60 / 5).rounded()) * 5) % 1440 }
        return Trip(homeZone: home, destZone: change.from.identifier, destName: TravelZones.city(change.from.identifier),
                    departure: landed.addingTimeInterval(-(hours + 2) * 3600), arrival: landed,
                    destBedMinute: minute(bed), destWakeMinute: minute(wake), pace: .balanced, preDays: 0)
    }
}

extension JetLagCoach {
    /// Days of shifting before the flight, at most.
    public static let maxPreDays = 7

    /// Days at the daily limit (`advanceLimit` earlier, `delayLimit` later) to move `hours` along `direction`.
    public static func daysToShift(hours: Double, direction: Direction) -> Int {
        switch direction {
        case .none: 0
        case .advance: Int(ceil(hours / advanceLimit - 1e-9))
        case .delay: Int(ceil(hours / delayLimit - 1e-9))
        }
    }

    /// "Arrive adjusted": the days before the flight that let the wearer land on local time (`full`), or, when
    /// those do not fit before the departure or exceed `maxPreDays`, the most that fit and the hours they cover.
    public struct ArriveAdjusted: Equatable, Sendable {
        public var days: Int
        public var full: Bool
        /// Hours the clock has moved by the landing.
        public var hoursCloser: Double
    }

    /// The offer for `trip` (its own `preDays` ignored) when `daysBefore` whole days are left before the flight.
    /// Read from the schedule itself, so "land on local time" holds for this wearer's pace: the first count of
    /// days, from `daysToShift` less one (an overnight flight's night counts), at which the clock has nothing left
    /// at the landing. Nil with no shift, in home-time mode, or when not a day fits.
    public static func arriveAdjusted(trip: Trip, baseline: Baseline, daysBefore: Int) -> ArriveAdjusted? {
        var t = trip; t.preDays = 0
        let first = schedule(trip: t, baseline: baseline)
        guard first.mode == .shift, let leg = first.legs.first, leg.direction != .none else { return nil }
        let most = min(maxPreDays, daysBefore)
        guard most > 0 else { return nil }
        // What is left on the landing's calendar day: the nights before it moved the clock, an overnight flight's
        // own night included (the meter, read on the day lived, would not count that night until it ends).
        func left(_ n: Int) -> Double {
            t.preDays = n
            let s = schedule(trip: t, baseline: baseline)
            guard let i = s.days.lastIndex(where: { $0.start <= t.arrival }), i > 0, s.days[i - 1].leg == s.days[i].leg
            else { return leg.hours }
            return s.days[i - 1].toGo
        }
        let start = max(1, daysToShift(hours: leg.hours, direction: leg.direction) - 1)
        if start <= most, let n = (start...most).first(where: { left($0) <= 0.25 }) {
            return ArriveAdjusted(days: n, full: true, hoursCloser: leg.hours)
        }
        let closer = leg.hours - left(most)
        return closer >= 0.5 ? ArriveAdjusted(days: most, full: false, hoursCloser: closer) : nil
    }
}
