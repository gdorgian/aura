import Foundation

/// How a premium look is won: the wearer picks one, and from that moment their days count toward it.
///
/// Three paths lead to the same look: active days in any mix of sports, good nights, or days that followed the
/// body (a recovered morning, or rest on a low one). All three ask for days, never distance, weight, pace or heart
/// rate, so every sport is worth the same. The ask is a little over the wearer's own usual weeks. A missed day or
/// week costs nothing; it only takes longer.
///
/// Against overtraining: one counted day per calendar day and a ceiling per week, both across all looks, so
/// switching looks never gets round them.
///
/// Only the picks and the wins are saved. Progress is read again from the evidence each time, so late sync, a
/// corrected or deleted workout and copies of one workout need no rule of their own.
public enum LookChallenge {
    public enum Path: String, Codable, CaseIterable, Sendable { case active, sleep, recovery }

    /// What a path asks for, fixed at the first pick so it never moves under the wearer.
    public struct Plan: Codable, Equatable, Sendable {
        /// Counted days to win the look.
        public var days: Int
        /// Most days that count in one week, Monday to Sunday.
        public var perWeek: Int
        /// What makes a day count: minutes trained, minutes asleep or a recovery score, by path.
        public var bar: Double
    }

    public struct Pick: Codable, Equatable, Sendable {
        public var at: Date
        public var look: String
        public var path: Path
        public var plan: Plan
        /// Where the wearer was; places evidence that carries no zone of its own.
        public var zone: TimeZone
    }

    public struct Win: Codable, Equatable, Sendable {
        public var at: Date
        /// The days that paid for it (`civilDay`), oldest first. They are spent: no other look counts them, also after
        /// a merge.
        public var days: [Int]
    }

    /// All that is saved. The look picked last is the active one, so two are never active at once.
    public struct State: Codable, Equatable, Sendable {
        /// Oldest first.
        public internal(set) var picks: [Pick] = []
        /// Looks won, by id. A win is never taken back.
        public internal(set) var wins: [String: Win] = [:]

        public init() {}

        /// How far back `reading` needs evidence: the day before the first pick of a look not yet won. Nil when
        /// nothing is open. With less, progress reads too low.
        public var evidenceFrom: Date? {
            picks.first { wins[$0.look] == nil }?.at.addingTimeInterval(-86_400)
        }
    }

    // MARK: Evidence

    public struct Session: Equatable, Sendable {
        public let start: Date
        public let durationS: Double
        /// False for a detected workout the wearer has not confirmed; it never counts.
        public let confirmed: Bool
        /// Walking, stretching, yoga and the like: an active day, and still rest on a low morning.
        public let gentle: Bool
        /// Where it was done, when known.
        public let zone: TimeZone?

        public init(_ session: PeriodGoal.Session, confirmed: Bool, gentle: Bool = false, zone: TimeZone? = nil) {
            start = session.start; durationS = session.durationS
            self.confirmed = confirmed; self.gentle = gentle; self.zone = zone
        }

        var end: Date { start.addingTimeInterval(durationS) }
    }

    public struct Night: Equatable, Sendable {
        public let sleep: WeeklyQuests.Night
        public let zone: TimeZone?
        public init(_ sleep: WeeklyQuests.Night, zone: TimeZone? = nil) { self.sleep = sleep; self.zone = zone }

        var end: Date { sleep.onset.addingTimeInterval(sleep.asleepMin * 60) }
    }

    /// A morning's recovery.
    public struct Morning: Equatable, Sendable {
        /// When the wearer woke.
        public let at: Date
        /// 0...100.
        public let recovery: Double
        /// The body asked for rest, by the app's own rule.
        public let isLow: Bool
        public let zone: TimeZone?
        public init(at: Date, recovery: Double, isLow: Bool, zone: TimeZone? = nil) {
            self.at = at; self.recovery = recovery; self.isLow = isLow; self.zone = zone
        }
    }

    public struct Evidence: Sendable {
        public var sessions: [Session]
        public var nights: [Night]
        public var mornings: [Morning]
        public init(sessions: [Session] = [], nights: [Night] = [], mornings: [Morning] = []) {
            self.sessions = sessions; self.nights = nights; self.mornings = mornings
        }
    }

    // MARK: Effort

    /// Weeks of the wearer's ask per rarity (common, rare, epic, legendary): a fortnight to see it work, a month, two
    /// months (about what a new habit takes), a season.
    public static let weeks = [2, 4, 8, 12]
    /// The little more: a fifth over the usual week. A fixed extra day would double the load of someone who
    /// trains once a week.
    static let stretch = 1.2
    /// No week asks for or counts more than 5 days, so two are always free.
    static let ceiling = 5
    /// The usual week assumed with under `WeeklyQuests.minWeeks` weeks to read.
    static let starterUsual = 2.0
    /// Minutes in a day, in one session or several, that make it active; also the least the app takes for a
    /// detected workout. Time only: lifting, climbing and a band without heart rate count like a run.
    static let activeMinutes = 20.0

    /// What a look of this rarity would ask from this wearer now.
    public static func plan(_ path: Path, rarity: RewardChest.Tier, evidence: Evidence, now: Date,
                            calendar cal: Calendar) -> Plan {
        let zone = cal.timeZone
        let bar = bar(path, evidence, now: now)
        let usual = max(1, usualWeek(path, bar: bar, evidence, now: now, zone: zone) ?? starterUsual)
        let ask = min(usual * stretch, Double(ceiling))
        return Plan(days: Int((ask * Double(weeks[rarity.rawValue]) - 1e-9).rounded(.up)),
                    perWeek: min(ceiling, max(3, Int(usual.rounded(.up)) + 1)), bar: bar)
    }

    /// Seven hours or a short sleeper's own good night, as the quests have it; a morning at the wearer's own usual
    /// recovery, never above green (67).
    private static func bar(_ path: Path, _ e: Evidence, now: Date) -> Double {
        let from = now.addingTimeInterval(-Double(WeeklyQuests.historyWeeks) * 7 * 86_400)
        switch path {
        case .active:
            return activeMinutes
        case .sleep:
            let nights = e.nights.map(\.sleep).filter { $0.onset >= from && $0.onset < now }
            // `longThreshold` is nil with under 14 nights, and for a wearer whose good night is under 5 hours.
            return Double(WeeklyQuests.longThreshold(nights) ?? (nights.count >= 14 ? 300 : 420))
        case .recovery:
            let scores = e.mornings.filter { $0.at >= from && $0.at < now }.map(\.recovery)
            return scores.count >= 14 ? min(67, max(34, WeeklyQuests.quantile(scores, 0.5))) : 50
        }
    }

    /// The median of counted days over the last eight full weeks; nil with too few to read.
    private static func usualWeek(_ path: Path, bar: Double, _ e: Evidence, now: Date, zone: TimeZone) -> Double? {
        let this = week(civilDay(now, zone))
        var counted: [Int: Int] = [:]
        for m in marks(path, bar: bar, e, now: now, zone: { _ in zone }, where: { _ in true }) { counted[week(m.day), default: 0] += 1 }
        let span = (this - WeeklyQuests.historyWeeks)..<this
        let readable: [Int]
        if path == .active {
            // After the first workout, a week with none is a real zero.
            guard let first = e.sessions.filter(\.confirmed).map({ week(civilDay($0.start, $0.zone ?? zone)) }).min() else { return nil }
            readable = span.filter { $0 >= first }
        } else {
            let days = path == .sleep ? e.nights.map { evening($0, $0.zone ?? zone) }
                : e.mornings.map { civilDay($0.at, $0.zone ?? zone) }
            let perWeek = Dictionary(grouping: Set(days), by: week)
            readable = span.filter { (perWeek[$0]?.count ?? 0) >= 4 }
        }
        guard readable.count >= WeeklyQuests.minWeeks else { return nil }
        return WeeklyQuests.quantile(readable.map { Double(counted[$0] ?? 0) }, 0.5)
    }

    // MARK: Picking

    /// Make a look the active one. The look active before it is paused and keeps its progress; one picked again goes
    /// on with the plan it had. Changing the path of a look keeps the share already done, so an injury or a bad
    /// month never costs it. A look already won stays won and is not picked.
    ///
    /// The plan reads the eight weeks before this one, whatever `evidenceFrom` says; with less, a wearer with a long
    /// history gets the plan of a newcomer.
    public static func pick(_ look: PremiumLook, path: Path, in state: State, evidence: Evidence, now: Date,
                            calendar cal: Calendar) -> State {
        guard state.wins[look.id] == nil else { return state }
        var out = state
        // A pick made while the phone's clock ran ahead would otherwise take over again later.
        out.picks.removeAll { $0.at > now }
        if let active = out.picks.last, active.look == look.id, active.path == path { return out }
        let plan = plans(state.picks)[Key(look: look.id, path: path)]
            ?? plan(path, rarity: look.rarity, evidence: evidence, now: now, calendar: cal)
        out.picks = sorted(out.picks + [Pick(at: now, look: look.id, path: path, plan: plan, zone: cal.timeZone)])
        return out
    }

    // MARK: Reading

    public struct Progress: Equatable, Sendable, Identifiable {
        public let look: String
        /// The path picked last.
        public let path: Path
        /// Days counted so far, on any path.
        public let counted: Int
        /// Days still to go on this path.
        public let remaining: Int
        /// 0..<1.
        public let fraction: Double
        /// Most days this path counts in a week.
        public let perWeek: Int
        public let isActive: Bool
        public var id: String { look }
    }

    public struct Reading: Equatable, Sendable {
        /// The state with any new win in it, to save when it changed.
        public let state: State
        /// Looks begun and not won, the last picked first.
        public let looks: [Progress]
        /// Days counted this week for any look, toward `Progress.perWeek`.
        public let countedThisWeek: Int
    }

    /// Progress and wins from everything known now. A day goes to the look that was active when its session, night
    /// or morning began, so a workout that syncs late can still finish a paused look.
    public static func reading(_ state: State, evidence: Evidence, now: Date) -> Reading {
        let picks = state.picks.filter { $0.at <= now }
        guard let first = picks.first, let last = picks.last else { return Reading(state: state, looks: [], countedThisWeek: 0) }
        func active(_ t: Date) -> Pick? { picks.last { $0.at <= t } }
        func zone(_ t: Date) -> TimeZone { (active(t) ?? first).zone }

        let plans = plans(picks)
        var found: [(mark: Mark, key: Key, plan: Plan)] = []
        for (key, plan) in plans where state.wins[key.look] == nil {
            found += marks(key.path, bar: plan.bar, evidence, now: now, zone: zone, where: { active($0).map(Key.init) == key })
                .map { ($0, key, plan) }
        }
        found.sort { ($0.mark.day, $0.mark.at, $0.key.look, $0.key.path.rawValue) < ($1.mark.day, $1.mark.at, $1.key.look, $1.key.path.rawValue) }

        var out = state
        var counted: [Key: Int] = [:]
        var days: [String: [Int]] = [:]
        var used = Set(state.wins.values.flatMap(\.days))
        var perWeek: [Int: Int] = [:]
        for day in used { perWeek[week(day), default: 0] += 1 }
        func done(_ look: String) -> Double {
            Path.allCases.reduce(0) { sum, path in
                let key = Key(look: look, path: path)
                return sum + Double(counted[key] ?? 0) / Double(plans[key]?.days ?? 1)
            }
        }
        for (mark, key, plan) in found where !used.contains(mark.day) {
            guard perWeek[week(mark.day), default: 0] < plan.perWeek, done(key.look) < 1 - 1e-9 else { continue }
            counted[key, default: 0] += 1
            perWeek[week(mark.day), default: 0] += 1
            used.insert(mark.day)
            days[key.look, default: []].append(mark.day)
            if done(key.look) >= 1 - 1e-9 { out.wins[key.look] = Win(at: mark.at, days: days[key.look] ?? []) }
        }

        var seen = Set<String>()
        let looks = picks.reversed().compactMap { p -> Progress? in
            guard out.wins[p.look] == nil, seen.insert(p.look).inserted, let plan = plans[Key(p)] else { return nil }
            let fraction = done(p.look)
            return Progress(look: p.look, path: p.path,
                            counted: Path.allCases.reduce(0) { $0 + (counted[Key(look: p.look, path: $1)] ?? 0) },
                            remaining: Int(((1 - fraction) * Double(plan.days) - 1e-6).rounded(.up)),
                            fraction: fraction, perWeek: plan.perWeek, isActive: p == last)
        }
        return Reading(state: out, looks: looks, countedThisWeek: perWeek[week(civilDay(now, last.zone))] ?? 0)
    }

    // MARK: Merging

    /// Two phones' or backups' states as one, the same whichever comes first. Every win stays, with its earlier
    /// date, and the days it took on either side stay spent. The picks become one timeline, so each day still goes to one look: where the phones had different looks
    /// active, to the one picked last before it.
    public static func merged(_ a: State, _ b: State) -> State {
        var out = State()
        out.picks = sorted(a.picks + b.picks.filter { !a.picks.contains($0) })
        out.wins = a.wins.merging(b.wins, uniquingKeysWith: {
            Win(at: min($0.at, $1.at), days: Set($0.days + $1.days).sorted())
        })
        return out
    }

    private static func sorted(_ picks: [Pick]) -> [Pick] {
        func order(_ p: Pick) -> (Date, String, String, String) { (p.at, p.look, p.path.rawValue, p.zone.identifier) }
        func plan(_ p: Pick) -> (Int, Int, Double) { (p.plan.days, p.plan.perWeek, p.plan.bar) }
        return picks.sorted { order($0) == order($1) ? plan($0) < plan($1) : order($0) < order($1) }
    }

    private struct Key: Hashable {
        let look: String
        let path: Path
        init(look: String, path: Path) { self.look = look; self.path = path }
        init(_ p: Pick) { self.init(look: p.look, path: p.path) }
    }

    /// The plan of each look and path. Two phones may have made different ones: the easier of each part holds, so a
    /// merge never asks for more.
    private static func plans(_ picks: [Pick]) -> [Key: Plan] {
        Dictionary(picks.map { (Key($0), $0.plan) }, uniquingKeysWith: {
            Plan(days: min($0.days, $1.days), perWeek: max($0.perWeek, $1.perWeek), bar: min($0.bar, $1.bar))
        })
    }

    // MARK: What makes a day count

    struct Mark: Equatable {
        /// `civilDay`.
        let day: Int
        /// When the day had earned it.
        let at: Date
    }

    /// The days that count on a path, at most one per calendar day, from evidence that began when `counts` holds.
    private static func marks(_ path: Path, bar: Double, _ e: Evidence, now: Date, zone: (Date) -> TimeZone,
                              where counts: (Date) -> Bool) -> [Mark] {
        func byDay(_ sessions: [Session]) -> [Int: [Session]] {
            Dictionary(grouping: sessions.filter { $0.confirmed && $0.durationS > 0 && $0.end <= now },
                       by: { civilDay($0.start, $0.zone ?? zone($0.start)) })
        }
        switch path {
        case .active:
            return byDay(e.sessions.filter { counts($0.start) }).compactMap { day, sessions in
                reached(bar, sessions).map { Mark(day: day, at: $0) }
            }
        case .sleep:
            // The longest sleep of each evening, so a nap is not a night.
            var main: [Int: Night] = [:]
            for n in e.nights where counts(n.sleep.onset) && n.end <= now {
                let day = evening(n, n.zone ?? zone(n.sleep.onset))
                if (main[day]?.sleep.asleepMin ?? 0) < n.sleep.asleepMin { main[day] = n }
            }
            return main.compactMap { $1.sleep.asleepMin >= bar ? Mark(day: $0, at: $1.end) : nil }
        case .recovery:
            var last: [Int: Morning] = [:]
            for m in e.mornings where counts(m.at) && m.at <= now {
                let day = civilDay(m.at, m.zone ?? zone(m.at))
                if let held = last[day], (held.at, held.recovery) >= (m.at, m.recovery) { continue }
                last[day] = m
            }
            let trained = byDay(e.sessions.filter { !$0.gentle })
            return last.compactMap { day, m in
                guard m.isLow else { return m.recovery >= bar ? Mark(day: day, at: m.at) : nil }
                // Rest is known once the day is over.
                let over = dayEnd(m.at, m.zone ?? zone(m.at))
                return over <= now && reached(activeMinutes, trained[day] ?? []) == nil ? Mark(day: day, at: over) : nil
            }
        }
    }

    /// When the sessions of one day added up to `minutes`, time covered twice counted once; nil when they did not.
    private static func reached(_ minutes: Double, _ sessions: [Session]) -> Date? {
        var total = 0.0
        var covered = Date.distantPast
        for s in sessions.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) where s.end > covered {
            total += s.end.timeIntervalSince(max(s.start, covered))
            covered = s.end
            if total >= minutes * 60 { return s.end }
        }
        return nil
    }

    // MARK: Days

    /// The calendar day a moment fell on where the wearer was, as a number: 0 is 1 January 1970. A plain number has
    /// no zone, so travel and clock changes never move or split a day.
    static func civilDay(_ t: Date, _ zone: TimeZone, hoursBack: Double = 0) -> Int {
        Int(((t.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: t)) - hoursBack * 3600) / 86_400).rounded(.down))
    }

    /// The Monday week a day is in. 1 January 1970 was a Thursday.
    static func week(_ day: Int) -> Int { Int((Double(day + 3) / 7).rounded(.down)) }

    /// A night belongs to the day it began on; asleep before 18:00, to the evening before, as in the quests.
    private static func evening(_ n: Night, _ zone: TimeZone) -> Int { civilDay(n.sleep.onset, zone, hoursBack: 18) }

    private static func dayEnd(_ t: Date, _ zone: TimeZone) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        return cal.dateInterval(of: .day, for: t)?.end ?? t.addingTimeInterval(86_400)
    }
}
