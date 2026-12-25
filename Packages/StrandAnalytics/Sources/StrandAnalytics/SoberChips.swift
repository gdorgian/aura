import Foundation

/// The chip a Sober counter earns at a milestone (design: `Features/sober-mini-app-2026-12-22.md`, section 6): what is
/// struck into it, the days it was earned on, and when its moment may play. Pure, so every rule is tested without the app.
public struct SoberChip: Hashable, Sendable, Identifiable {
    /// The milestone, in days: one of `SoberMath.reached`.
    public let days: Int
    public init(days: Int) { self.days = days }
    public var id: Int { days }
    /// Whole years, 0 before the first.
    public var years: Int { days / 365 }
    /// One line for each day free, 365 at most.
    public var lines: Int { min(days, 365) }
    /// The number on the front: days before a year, then years.
    public var number: Int { years > 0 ? years : days }

    /// The chip that stands for a run of so many days, when only the days are known (a trophy's tier).
    public static func standing(for days: Int) -> SoberChip? {
        days >= 365 ? SoberChip(days: days / 365 * 365) : SoberMath.schedule.last { $0 <= days }.map(SoberChip.init(days:))
    }
}

public enum SoberChips {
    public static let day = SoberMath.day

    /// One time a chip was earned.
    public struct Time: Equatable, Sendable {
        /// Free since, unix seconds: what the back says.
        public let since: Int
        /// When the milestone was reached.
        public let at: Int
    }

    /// A chip in the case: earned once or, after a start again, more than once. Never a second copy.
    public struct Earned: Equatable, Sendable, Identifiable {
        public let chip: SoberChip
        /// Oldest first, never empty.
        public let times: [Time]
        public var id: Int { chip.days }
    }

    /// A chip whose moment was played, and the count it was given for. It is never given again for that count, nor taken
    /// back: its anniversary can still be ahead when it was given while a year was 365 days, or in another time zone.
    public struct Given: Equatable, Sendable {
        public let since: Int
        public let days: Int
        public init(since: Int, days: Int) { self.since = since; self.days = days }

        /// Read from a mark of the time when a year was 365 days, which holds only when the moment played: the chip is
        /// the last one `stretch` had reached by then. Nil when its anniversary had come too, so nothing hangs on it.
        public init?(playedAt mark: Int, in stretch: SoberMath.Stretch, calendar: Calendar = .current) {
            let days = (mark - stretch.from) / (365 * day) * 365
            guard days >= 365, mark <= stretch.to,
                  SoberMath.date(of: days, since: stretch.from, calendar: calendar) > mark else { return nil }
            self.init(since: stretch.from, days: days)
        }
    }

    /// Every chip the stretches earned, smallest first, each with all its dates. One already `given` is among them.
    public static func earned(_ stretches: [SoberMath.Stretch], given: [Given] = [], calendar: Calendar = .current) -> [Earned] {
        var times: [Int: [Time]] = [:]
        for s in stretches.sorted(by: { $0.from < $1.from }) {
            let reached = SoberMath.reached(since: s.from, now: s.to, calendar: calendar)
            for m in reached { times[m, default: []].append(Time(since: s.from, at: SoberMath.date(of: m, since: s.from, calendar: calendar))) }
            for m in Set(given.filter { $0.since == s.from && $0.days > reached.last ?? 0 }.map(\.days)) {
                times[m, default: []].append(Time(since: s.from, at: min(s.to, s.from + m * day)))
            }
        }
        return times.keys.sorted().map { Earned(chip: SoberChip(days: $0), times: times[$0]!) }
    }

    // MARK: The moment

    /// A counter as the moment sees it.
    public struct Running: Equatable, Sendable {
        public let id: String
        /// Free since.
        public let since: Int
        /// The newest slip, started again or only noted.
        public let lastSlip: Int?
        /// Chips reached up to here are known: when the counter was made, its date last changed, or its last moment.
        public let knownUntil: Int
        /// The chips its moments gave.
        public let given: [Given]
        public init(id: String, since: Int, lastSlip: Int?, knownUntil: Int, given: [Given] = []) {
            self.id = id; self.since = since; self.lastSlip = lastSlip; self.knownUntil = knownUntil; self.given = given
        }
    }

    /// A chip to give now.
    public struct Due: Equatable, Sendable {
        public let id: String
        /// Free since, and when the chip was reached.
        public let since: Int
        public let chip: SoberChip
        public let at: Int
        public init(id: String, since: Int, chip: SoberChip, at: Int) { self.id = id; self.since = since; self.chip = chip; self.at = at }
    }

    /// The chips one moment gives now, the greatest first: two when two counters reached theirs on the same day. Empty at
    /// night (22:00 to 06:00), during an open urge, within a day of any slip, and when today already had its moment.
    /// Of several milestones passed by one counter only the last plays; the others lie in the case.
    public static func due(_ counters: [Running], now: Int, openUrge: Bool, lastMoment: Int?, calendar: Calendar = .current) -> [Due] {
        func date(_ t: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(t)) }
        let hour = calendar.component(.hour, from: date(now))
        guard !openUrge, hour >= 6, hour < 22,
              !counters.contains(where: { $0.lastSlip.map { now - $0 < day } ?? false }),
              !(lastMoment.map { calendar.isDate(date($0), inSameDayAs: date(now)) } ?? false) else { return [] }
        let new = counters.compactMap { c -> Due? in
            guard let top = SoberMath.reached(since: c.since, now: now, calendar: calendar).last,
                  !c.given.contains(where: { $0.since == c.since && $0.days >= top }) else { return nil }
            let at = SoberMath.date(of: top, since: c.since, calendar: calendar)
            return at > c.knownUntil && at <= now ? Due(id: c.id, since: c.since, chip: SoberChip(days: top), at: at) : nil
        }.sorted { ($0.chip.days, $1.id) > ($1.chip.days, $0.id) }
        guard let first = new.first else { return [] }
        let twin = new.dropFirst().first { calendar.isDate(date($0.at), inSameDayAs: date(first.at)) }
        return [first] + (twin.map { [$0] } ?? [])
    }
}
