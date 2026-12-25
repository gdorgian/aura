import Foundation

/// Three small quests a week, handed out on Monday and read from the wearer's own last weeks, never
/// typed in. Each comes from a different part of the week (moving, lifting, sleeping, recovering) and
/// pays a chest by its tier:
/// - bronze, about a usual week (the median), a likely win;
/// - silver, a good week (the 70th percentile), a nudge;
/// - gold, a strong week (the 85th), or a habit that has slipped lately, brought back.
///
/// Why these numbers: adaptive goals set from a percentile of the wearer's own recent history beat
/// fixed ones in trials (the 60th percentile of the last ten days for steps), and goals that are too
/// easy or too hard both lose people; moderately hard ones keep them. Apple's monthly challenges work
/// the same way, from the month before. No target asks for more than a little past the best recent
/// week, so nothing pushes into overtraining, and when the body asks for rest mid-week the training
/// quests ease off rather than count against it.
///
/// The plan for a week is fixed when it is made (Monday, or the first look that week) so the bar
/// never moves under a wearer's feet; only easing lowers it. One quest a week may be swapped.
public enum WeeklyQuests {
    public enum Area: String, Codable, CaseIterable, Sendable {
        case move, strength, sleep, recover, hydrate
    }

    public enum Tier: Int, Codable, CaseIterable, Comparable, Sendable {
        case bronze, silver, gold
        public static func < (a: Tier, b: Tier) -> Bool { a.rawValue < b.rawValue }

        /// The share of these quests a wearer should finish; targets drift toward it.
        public var aim: Double { [0.9, 0.7, 0.4][rawValue] }
        /// Where in the wearer's weeks the target sits, before drift.
        var percentile: Double { [0.5, 0.7, 0.85][rawValue] }
    }

    public enum Kind: Codable, Hashable, Sendable {
        /// Sessions of any sport.
        case sessions
        /// Time trained, in seconds.
        case minutes
        /// Distance in one sport, in metres.
        case distance(sport: String)
        /// Strength sessions.
        case lifts
        /// Nights asleep by a clock time, given as minutes after 18:00 so midnight does not wrap.
        case earlyNights(byMinute: Int)
        /// Nights with at least this many minutes asleep.
        case longNights(minutes: Int)
        /// Days with at least this many steps.
        case stepDays(steps: Int)
        /// Hard days followed by an easy one.
        case easyAfterHard
        /// Days the water goal was hit (`Day.water` at 80% or more).
        case waterDays
        /// Reps logged in Tally (`Day.tallyReps`); a workout's own reps belong to `.lifts`.
        case tallyReps
        /// Days with a Tally set, holds included.
        case tallyDays

        public var area: Area {
            switch self {
            case .sessions, .minutes, .distance: .move
            case .lifts, .tallyReps, .tallyDays: .strength
            case .earlyNights, .longNights: .sleep
            case .stepDays, .easyAfterHard: .recover
            case .waterDays: .hydrate
            }
        }

        /// A count of days or nights, at most one a day.
        var isDayCount: Bool {
            switch self {
            case .earlyNights, .longNights, .stepDays, .easyAfterHard, .waterDays, .tallyDays: true
            default: false
            }
        }

        /// Training load, the kind that eases when recovery is low.
        var isLoad: Bool { area == .move || area == .strength }
    }

    public struct Quest: Codable, Equatable, Identifiable, Sendable {
        public var kind: Kind
        public var tier: Tier
        public var target: Double
        /// A slipped habit brought back, not a stretch: worded "back to".
        public var comeback: Bool
        /// Lowered mid-week because the body asked for rest.
        public var eased: Bool
        public var id: Int { tier.rawValue }
        public var area: Area { kind.area }

        public init(kind: Kind, tier: Tier, target: Double, comeback: Bool = false, eased: Bool = false) {
            self.kind = kind; self.tier = tier; self.target = target; self.comeback = comeback; self.eased = eased
        }
    }

    public struct Week: Codable, Equatable, Sendable {
        public var start: Date
        public var quests: [Quest]
        public var swapUsed: Bool
        /// A fixed first set, for a wearer without enough weeks to read from.
        public var starter: Bool

        public init(start: Date, quests: [Quest], swapUsed: Bool = false, starter: Bool = false) {
            self.start = start; self.quests = quests; self.swapUsed = swapUsed; self.starter = starter
        }
    }

    /// How a past quest went, for the drift toward each tier's aim.
    public struct Outcome: Codable, Equatable, Sendable {
        public var weekStart: Date
        public var tier: Tier
        public var done: Bool
        public init(weekStart: Date, tier: Tier, done: Bool) { self.weekStart = weekStart; self.tier = tier; self.done = done }
    }

    public struct Night: Equatable, Sendable {
        /// When sleep began.
        public let onset: Date
        public let asleepMin: Double
        public init(onset: Date, asleepMin: Double) { self.onset = onset; self.asleepMin = asleepMin }
    }

    public struct Day: Equatable, Sendable {
        public let date: Date
        public let strain: Double?
        public let steps: Int?
        /// The day's water against its need (1 = met); nil when nothing was logged that day.
        public var water: Double?
        /// The day's reps in Tally, 0 when only holds were logged; nil with no Tally set that day.
        public var tallyReps: Int?
        public init(date: Date, strain: Double?, steps: Int?, water: Double? = nil, tallyReps: Int? = nil) {
            self.date = date; self.strain = strain; self.steps = steps; self.water = water; self.tallyReps = tallyReps
        }
    }

    /// The share of the need that makes a water day, as on the water screen.
    public static let waterDayShare = 0.8

    public struct Inputs: Sendable {
        public var sessions: [PeriodGoal.Session]
        /// The sport name strength sessions carry.
        public var liftSport: String
        public var nights: [Night]
        public var days: [Day]
        /// Mornings the body asked for rest.
        public var lowRecovery: Set<Date>
        /// Whether a new plan may hold Tally quests. One already in the week counts on either way.
        public var offersTally: Bool

        public init(sessions: [PeriodGoal.Session], liftSport: String, nights: [Night], days: [Day], lowRecovery: Set<Date>,
                    offersTally: Bool = false) {
            self.sessions = sessions; self.liftSport = liftSport; self.nights = nights; self.days = days
            self.lowRecovery = lowRecovery; self.offersTally = offersTally
        }
    }

    /// Weeks read back for a target.
    static let historyWeeks = 8
    /// Weeks with data a kind needs before it is offered.
    static let minWeeks = 3

    // MARK: Planning

    /// The plan for the week holding `now`. `previous` is last week's plan (its kinds are not repeated
    /// at the same tier), `outcomes` the quests already settled. A wearer with no plan before this one
    /// who starts mid-week gets targets cut to the days left.
    public static func plan(_ inputs: Inputs, now: Date, previous: Week?, outcomes: [Outcome],
                            firstEver: Bool, calendar cal: Calendar) -> Week {
        guard let week = cal.dateInterval(of: .weekOfYear, for: now) else { return Week(start: now, quests: []) }
        let candidates = candidates(inputs, before: week.start, calendar: cal)
        let bias = drift(outcomes)
        var quests: [Quest] = []
        var used: [Kind] = []
        var areas: [Area] = []
        let last = Dictionary((previous?.quests ?? []).map { ($0.tier, $0.kind) }, uniquingKeysWith: { a, _ in a })
        let seed = stableHash("\(Int(week.start.timeIntervalSince1970))")

        // Gold first (it may go to a slipping habit), then silver, then bronze on the steadiest.
        for tier in [Tier.gold, .silver, .bronze] {
            guard let pick = choose(candidates, tier: tier, bias: bias[tier] ?? 0, usedKinds: used, usedAreas: areas,
                                    lastKind: last[tier], seed: seed) else { continue }
            quests.append(pick)
            used.append(pick.kind)
            areas.append(pick.area)
        }
        guard quests.count == 3 else { return starterWeek(week, now: now, calendar: cal) }
        quests.sort { $0.tier < $1.tier }
        if firstEver { quests = quests.map { prorated($0, week: week, now: now, calendar: cal) } }
        return Week(start: week.start, quests: quests)
    }

    /// Replace one quest with the next best of its tier, once a week.
    public static func swap(_ week: Week, tier: Tier, inputs: Inputs, outcomes: [Outcome], now: Date,
                            calendar cal: Calendar) -> Week {
        guard !week.swapUsed, let i = week.quests.firstIndex(where: { $0.tier == tier }) else { return week }
        let candidates = candidates(inputs, before: week.start, calendar: cal)
        let others = week.quests.enumerated().filter { $0.offset != i }.map(\.element)
        let seed = stableHash("swap-\(Int(week.start.timeIntervalSince1970))")
        let pick: Quest?
        if week.starter {
            pick = starterAlternates(tier).first { alt in !week.quests.contains { $0.kind == alt.kind && $0.target == alt.target } }
        } else {
            pick = choose(candidates, tier: tier, bias: drift(outcomes)[tier] ?? 0,
                          usedKinds: week.quests.map(\.kind), usedAreas: others.map(\.area), lastKind: nil, seed: seed)
        }
        var out = week
        out.swapUsed = true
        if let pick { out.quests[i] = pick }
        return out
    }

    /// The chest for finishing all three, the only one quests pay (U-R): 60 % common, 30 % rare, 9 % epic,
    /// 1 % legendary, fixed by the week so it reads the same on every launch.
    public static func allThreeChest(weekStart: Date) -> RewardChest.Tier {
        ProgressRules.drawnChest("qa-\(Int(weekStart.timeIntervalSince1970))")
    }

    // MARK: Progress

    /// How much of a quest is done in the week starting `weekStart`.
    public static func done(_ q: Quest, weekStart: Date, inputs: Inputs, calendar cal: Calendar) -> Double {
        guard let week = cal.dateInterval(of: .weekOfYear, for: weekStart) else { return 0 }
        return value(q.kind, in: week, inputs, calendar: cal) ?? 0
    }

    public static func isComplete(_ q: Quest, done: Double) -> Bool { done >= q.target - 1e-9 }

    /// Ease the training quests once the body has asked for rest on two mornings this week: an
    /// unfinished silver or gold load quest drops to what is done plus a little, or 60% of its target,
    /// whichever is more. Rest is never what keeps a quest out of reach.
    public static func eased(_ week: Week, inputs: Inputs, now: Date, calendar cal: Calendar) -> Week {
        guard let interval = cal.dateInterval(of: .weekOfYear, for: week.start) else { return week }
        let today = cal.startOfDay(for: now)
        let lowMornings = inputs.lowRecovery.filter { interval.contains($0) && $0 <= today }.count
        guard lowMornings >= 2 else { return week }
        var out = week
        for i in out.quests.indices {
            let q = out.quests[i]
            guard q.kind.isLoad, q.tier > .bronze, !q.eased else { continue }
            let d = value(q.kind, in: interval, inputs, calendar: cal) ?? 0
            guard !isComplete(q, done: d) else { continue }
            let lowered = rounded(max(q.target * 0.6, d), q.kind)
            guard lowered < q.target else { continue }
            out.quests[i].target = max(lowered, minimum(q.kind))
            out.quests[i].eased = true
        }
        return out
    }

    /// The outcomes of a finished week, for the drift.
    public static func outcomes(of week: Week, inputs: Inputs, calendar cal: Calendar) -> [Outcome] {
        week.quests.map { q in
            Outcome(weekStart: week.start, tier: q.tier,
                    done: isComplete(q, done: done(q, weekStart: week.start, inputs: inputs, calendar: cal)))
        }
    }

    // MARK: Candidates

    struct Candidate {
        let kind: Kind
        /// One value per week with data, oldest first.
        let weeks: [Double]
        /// How far the last two weeks sit under the wearer's usual, as a share of it (0 when not).
        let slip: Double
        /// Week-to-week spread over the mean: low is steady.
        let spread: Double
    }

    static func candidates(_ inputs: Inputs, before start: Date, calendar cal: Calendar) -> [Candidate] {
        let weeks: [DateInterval] = (1...historyWeeks).reversed().compactMap { n in
            cal.date(byAdding: .weekOfYear, value: -n, to: start).flatMap { cal.dateInterval(of: .weekOfYear, for: $0) }
        }
        // Weeks before the first session are not part of the wearer's training history.
        let firstSession = inputs.sessions.map(\.start).min()
        var kinds: [Kind] = [.sessions, .minutes, .lifts, .easyAfterHard]
        // The sport with the most distance lately, if any.
        var distanceBySport: [String: Double] = [:]
        if let from = weeks.first?.start {
            for s in inputs.sessions where s.start >= from && s.start < start && s.distanceM > 0 {
                distanceBySport[s.sport, default: 0] += s.distanceM
            }
        }
        if let sport = distanceBySport.max(by: { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value })?.key {
            kinds.append(.distance(sport: sport))
        }
        let nightsBefore = inputs.nights.filter { $0.onset < start && $0.onset >= (weeks.first?.start ?? start) }
        if let early = earlyThreshold(nightsBefore, calendar: cal) { kinds.append(.earlyNights(byMinute: early)) }
        if let long = longThreshold(nightsBefore) { kinds.append(.longNights(minutes: long)) }
        let stepsBefore = inputs.days.filter { $0.date < start && $0.date >= (weeks.first?.start ?? start) }.compactMap(\.steps)
        if let steps = stepThreshold(stepsBefore) { kinds.append(.stepDays(steps: steps)) }
        if inputs.days.contains(where: { $0.water != nil }) { kinds.append(.waterDays) }
        if inputs.offersTally { kinds += [.tallyReps, .tallyDays] }

        return kinds.compactMap { kind in
            let isSession: Bool = { switch kind { case .sessions, .minutes, .distance, .lifts: true; default: false } }()
            let values: [Double] = weeks.compactMap { w in
                if isSession { guard let firstSession, w.end > firstSession else { return nil } }
                return value(kind, in: w, inputs, calendar: cal)
            }
            guard values.count >= minWeeks, values.contains(where: { $0 > 0 }) else { return nil }
            // A kind the wearer barely does (lifting once in two months) is not a habit to build on yet.
            if [.lifts, .tallyReps, .tallyDays].contains(kind), values.filter({ $0 > 0 }).count < 2 { return nil }
            let usual = quantile(values, 0.5)
            let recent = values.suffix(2).reduce(0, +) / Double(min(2, values.count))
            let slip = usual > 0 ? max(0, (usual - recent) / usual) : 0
            let mean = values.reduce(0, +) / Double(values.count)
            let sd = sqrt(values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count))
            return Candidate(kind: kind, weeks: values, slip: slip, spread: mean > 0 ? sd / mean : 9)
        }
    }

    /// A quest for `tier` from the candidates: a new area if there is one, a kind not already in the
    /// week and not the one this tier had last week if anything else fits. Gold goes to the habit that
    /// slipped most, when one has slipped by a sixth or more; bronze to the steadiest.
    static func choose(_ candidates: [Candidate], tier: Tier, bias: Double, usedKinds: [Kind], usedAreas: [Area],
                       lastKind: Kind?, seed: UInt64) -> Quest? {
        var options = candidates.compactMap { c -> (Candidate, Quest)? in
            guard !usedKinds.contains(c.kind) else { return nil }
            let comeback = tier == .gold && c.slip >= 1.0 / 6
            guard let target = target(c, tier: tier, bias: bias, comeback: comeback) else { return nil }
            return (c, Quest(kind: c.kind, tier: tier, target: target, comeback: comeback))
        }
        guard !options.isEmpty else { return nil }
        let fresh = options.filter { !usedAreas.contains($0.1.area) }
        if !fresh.isEmpty { options = fresh }
        let notRepeat = options.filter { $0.1.kind != lastKind }
        if !notRepeat.isEmpty { options = notRepeat }

        // One draw per option, fixed by the week, so ties break the same way on every read.
        var rng = SplitMix64(seed: seed &+ UInt64(tier.rawValue + 1) &* 0x9E37)
        let scored = options.map { (candidate: $0.0, quest: $0.1, draw: rng.unit()) }
        switch tier {
        case .gold:
            // A slipped habit first, the worst slip first; otherwise any, by the week's draw.
            return scored.max { a, b in
                (a.quest.comeback ? 1 + a.candidate.slip : a.draw) < (b.quest.comeback ? 1 + b.candidate.slip : b.draw)
            }?.quest
        case .silver:
            return scored.max { $0.draw < $1.draw }?.quest
        case .bronze:
            return scored.min { $0.candidate.spread + $0.draw * 0.05 < $1.candidate.spread + $1.draw * 0.05 }?.quest
        }
    }

    /// The target for a tier: the tier's percentile of the wearer's weeks, nudged by the drift, held
    /// under a little past the best week, and strictly a step above the tier below. A comeback asks
    /// for the wearer's usual week, the level it slipped from.
    static func target(_ c: Candidate, tier: Tier, bias: Double, comeback: Bool) -> Double? {
        let p = min(0.95, max(0.3, (comeback ? 0.5 : tier.percentile) + bias))
        var t = rounded(quantile(c.weeks, p), c.kind)
        let best = c.weeks.max() ?? 0
        let cap = c.kind.isDayCount || isCount(c.kind) ? best + 1 : best * 1.1
        t = min(t, rounded(cap, c.kind))
        if c.kind.isDayCount { t = min(t, 7) }
        // Each tier above bronze asks for a step more than the one below would, so gold is never easy.
        if tier > .bronze, !comeback {
            let below = rounded(quantile(c.weeks, min(0.95, max(0.3, Tier(rawValue: tier.rawValue - 1)!.percentile + bias))), c.kind)
            t = max(t, below + step(c.kind))
            if c.kind.isDayCount { t = min(t, 7) }
            guard t > below else { return nil }
        }
        t = max(t, minimum(c.kind))
        return t > 0 ? t : nil
    }

    /// Per tier, how far the percentile moves from the wearer's last six weeks: up when they finish
    /// that tier far more often than its aim, down when far less. Needs three weeks of a tier.
    static func drift(_ outcomes: [Outcome]) -> [Tier: Double] {
        var out: [Tier: Double] = [:]
        let recent = outcomes.sorted { $0.weekStart < $1.weekStart }.suffix(18)
        for tier in Tier.allCases {
            let mine = recent.filter { $0.tier == tier }.suffix(6)
            guard mine.count >= 3 else { continue }
            let rate = Double(mine.filter(\.done).count) / Double(mine.count)
            // Bronze aims at 0.9, so "far more" is capped: every bronze done is enough to raise it.
            out[tier] = rate > min(tier.aim + 0.15, 0.95) ? 0.1 : rate < tier.aim - 0.2 ? -0.1 : 0
        }
        return out
    }

    // MARK: Measuring

    /// A kind's value over one week, or nil when the week has too little of that data to read (sleep,
    /// steps and strain need four days of it; sessions are always readable).
    static func value(_ kind: Kind, in week: DateInterval, _ inputs: Inputs, calendar cal: Calendar) -> Double? {
        let sessions = inputs.sessions.filter { week.contains($0.start) }
        switch kind {
        case .sessions: return Double(sessions.count)
        case .minutes: return sessions.reduce(0) { $0 + $1.durationS }
        case let .distance(sport): return sessions.filter { $0.sport == sport }.reduce(0) { $0 + $1.distanceM }
        case .lifts: return Double(sessions.filter { $0.sport == inputs.liftSport }.count)
        case let .earlyNights(by):
            let nights = nightsIn(week, inputs.nights, calendar: cal)
            guard nights.count >= 4 else { return nil }
            return Double(nights.filter { minuteAfterSix($0.onset, calendar: cal) <= by }.count)
        case let .longNights(minutes):
            let nights = nightsIn(week, inputs.nights, calendar: cal)
            guard nights.count >= 4 else { return nil }
            return Double(nights.filter { $0.asleepMin >= Double(minutes) }.count)
        case let .stepDays(steps):
            let days = inputs.days.filter { week.contains($0.date) && $0.steps != nil }
            guard days.count >= 4 else { return nil }
            return Double(days.filter { ($0.steps ?? 0) >= steps }.count)
        case .waterDays:
            // Three logged days make a week readable; an unlogged day reads as not hit. End-exclusive:
            // `DateInterval.contains` would also take the next Monday.
            let days = inputs.days.filter { $0.date >= week.start && $0.date < week.end && $0.water != nil }
            guard days.count >= 3 else { return nil }
            return Double(days.filter { ($0.water ?? 0) >= waterDayShare }.count)
        case .tallyReps, .tallyDays:
            // Weeks before the first set are not part of the habit; after it a week with none is a zero.
            guard let first = inputs.days.filter({ $0.tallyReps != nil }).map(\.date).min(), week.end > first else { return nil }
            let reps = inputs.days.filter { $0.date >= week.start && $0.date < week.end }.compactMap(\.tallyReps)
            return kind == .tallyDays ? Double(reps.count) : Double(reps.reduce(0, +))
        case .easyAfterHard:
            let all = inputs.days.filter { $0.strain != nil }.sorted { $0.date < $1.date }
            let strains = all.compactMap(\.strain)
            guard strains.count >= 14 else { return nil }
            let inWeek = all.filter { week.contains($0.date) }
            guard inWeek.count >= 4 else { return nil }
            let hard = quantile(strains, 0.75), easy = quantile(strains, 0.4)
            let byDay = Dictionary(all.map { (cal.startOfDay(for: $0.date), $0.strain ?? 0) }, uniquingKeysWith: { a, _ in a })
            return Double(inWeek.filter { d in
                guard let prev = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: d.date)),
                      let before = byDay[prev], before >= hard else { return false }
                return (d.strain ?? 0) <= easy
            }.count)
        }
    }

    /// The longest block each night, keyed by the night's evening, so a nap does not count as a night.
    static func nightsIn(_ week: DateInterval, _ nights: [Night], calendar cal: Calendar) -> [Night] {
        var best: [Date: Night] = [:]
        for n in nights {
            // Asleep before 18:00 belongs to the evening before.
            let evening = cal.startOfDay(for: n.onset.addingTimeInterval(-18 * 3600))
            guard week.contains(evening) else { continue }
            if (best[evening]?.asleepMin ?? -1) < n.asleepMin { best[evening] = n }
        }
        return Array(best.values)
    }

    static func minuteAfterSix(_ d: Date, calendar cal: Calendar) -> Int {
        let c = cal.dateComponents([.hour, .minute], from: d)
        return ((c.hour ?? 0) * 60 + (c.minute ?? 0) - 18 * 60 + 1440) % 1440
    }

    /// "Asleep by" a little before the wearer's usual: the median onset, on the quarter hour below.
    static func earlyThreshold(_ nights: [Night], calendar cal: Calendar) -> Int? {
        guard nights.count >= 14 else { return nil }
        let median = quantile(nights.map { Double(minuteAfterSix($0.onset, calendar: cal)) }, 0.5)
        return Int(median / 15) * 15
    }

    /// Seven hours, or for a short sleeper their own good night (the 60th percentile, to the quarter hour).
    static func longThreshold(_ nights: [Night]) -> Int? {
        guard nights.count >= 14 else { return nil }
        let mins = nights.map(\.asleepMin)
        if quantile(mins, 0.75) >= 420 { return 420 }
        let own = Int((quantile(mins, 0.6) / 15).rounded()) * 15
        return own >= 300 ? own : nil
    }

    /// The wearer's usual day, to the thousand, at least 4,000.
    static func stepThreshold(_ steps: [Int]) -> Int? {
        guard steps.count >= 14 else { return nil }
        let t = Int((quantile(steps.map(Double.init), 0.5) / 1000).rounded()) * 1000
        return t >= 4000 ? t : nil
    }

    // MARK: Starters

    /// Fewer than three weeks to read from: a fixed first set, gentle and the same for everyone.
    static func starterWeek(_ week: DateInterval, now: Date, calendar cal: Calendar) -> Week {
        let quests = [Quest(kind: .sessions, tier: .bronze, target: 1),
                      Quest(kind: .minutes, tier: .silver, target: 60 * 60),
                      Quest(kind: .sessions, tier: .gold, target: 3)]
        var cut = quests.map { prorated($0, week: week, now: now, calendar: cal) }
        // Cut short, gold could land on bronze's number; it stays one session above.
        cut[2].target = max(cut[2].target, cut[0].target + 1)
        return Week(start: week.start, quests: cut, starter: true)
    }

    static func starterAlternates(_ tier: Tier) -> [Quest] {
        switch tier {
        case .bronze: [Quest(kind: .minutes, tier: .bronze, target: 20 * 60)]
        case .silver: [Quest(kind: .sessions, tier: .silver, target: 2)]
        case .gold: [Quest(kind: .minutes, tier: .gold, target: 150 * 60)]
        }
    }

    /// A week joined part way through: the target scaled to the days left, today included.
    static func prorated(_ q: Quest, week: DateInterval, now: Date, calendar cal: Calendar) -> Quest {
        let elapsed = cal.dateComponents([.day], from: week.start, to: cal.startOfDay(for: now)).day ?? 0
        let left = max(1, 7 - elapsed)
        guard left < 7 else { return q }
        var out = q
        out.target = max(minimum(q.kind), rounded(q.target * Double(left) / 7, q.kind))
        if q.kind.isDayCount { out.target = min(out.target, Double(left)) }
        return out
    }

    // MARK: Numbers

    static func isCount(_ k: Kind) -> Bool { k == .sessions || k == .lifts }

    static func rounded(_ v: Double, _ k: Kind) -> Double {
        switch k {
        case .minutes: return (v / 300).rounded() * 300
        case .distance: return v < 5000 ? (v / 500).rounded() * 500 : (v / 1000).rounded() * 1000
        case .tallyReps: return v < 1000 ? (v / 10).rounded() * 10 : (v / 50).rounded() * 50
        default: return v.rounded()
        }
    }

    static func step(_ k: Kind) -> Double {
        switch k {
        case .minutes: 600
        case .distance: 1000
        case .tallyReps: 10
        default: 1
        }
    }

    static func minimum(_ k: Kind) -> Double {
        switch k {
        case .minutes: 1200
        case .distance: 1000
        case .tallyReps: 10
        default: 1
        }
    }

    /// Linear-interpolated quantile, `p` in 0...1.
    static func quantile(_ values: [Double], _ p: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let s = values.sorted()
        let x = p * Double(s.count - 1)
        let lo = Int(x.rounded(.down)), hi = min(s.count - 1, lo + 1)
        return s[lo] + (s[hi] - s[lo]) * (x - Double(lo))
    }

    static func stableHash(_ s: String) -> UInt64 { ChestRoll.stableHash(s) }
}
