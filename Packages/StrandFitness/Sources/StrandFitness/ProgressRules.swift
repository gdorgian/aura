import Foundation

/// How Aura's progression units feed each other: which event pays which chest, how the wear streak's rungs
/// are the tiers of Always On, and how everything one event caused becomes one moment.
///
/// Chests are costly: the 7-day rung is the one early chest. Tier I, Firsts (but Back at It),
/// records and time keys pay none; the medal or the item is the reward.
public enum ProgressRules {

    // MARK: Streak rungs

    /// The wear streak's rungs: 3, then the challenge ladder, then every year past it.
    public static let rungs = [StreakChallenge.comeback] + StreakChallenge.ladder

    /// Every rung at or below `n`, in order.
    public static func rungs(through n: Int) -> [Int] {
        var out = rungs.filter { $0 <= n }
        var year = ((rungs.last ?? 0) / 365 + 1) * 365
        while year <= n { out.append(year); year += 365 }
        return out
    }

    public static func nextRung(after n: Int) -> Int {
        rungs.first { $0 > n } ?? ((max(n, rungs.last ?? 0) / 365) + 1) * 365
    }

    /// The chest a rung pays, once in a lifetime: 7 common (always a freeze), 30 rare, 100 epic, 365 and every
    /// year after it legendary. The other rungs are a moment only.
    public static func chest(forRung r: Int) -> RewardChest.Tier? {
        switch r {
        case 7: .common
        case 30: .rare
        case 100: .epic
        case _ where r >= 365 && r % 365 == 0: .legendary
        default: nil
        }
    }

    /// The Always On tier (1-based) a rung is, if it is one.
    public static func alwaysOnTier(forRung r: Int) -> Int? {
        TrophyCatalog.alwaysOn.thresholds.firstIndex(of: Double(r)).map { $0 + 1 }
    }

    // MARK: Chests

    /// The chest a trophy tier pays: Tier II rare, Tier III epic, Tiers IV and V legendary; a rare trophy epic; Back at
    /// It common, so coming back pays at once (U13a). Always On never pays its own: its rung's chest is the one.
    public static func chest(forTier tier: Int, of trophy: Trophy) -> RewardChest.Tier? {
        guard trophy.id != TrophyCatalog.alwaysOn.id else { return nil }
        if trophy.id == TrophyCatalog.backAtIt.id { return .common }
        if trophy.family == .rare { return .epic }
        guard trophy.isTiered else { return nil }
        switch tier {
        case 2: return .rare
        case 3: return .epic
        case 4, 5: return .legendary
        default: return nil
        }
    }

    /// A chest whose size is drawn (all three quests, the surprise chest of a hard week): 60 % common, 30 % rare,
    /// 9 % epic, 1 % legendary (U-R), fixed by its id so it reads the same on every launch.
    public static func drawnChest(_ id: String) -> RewardChest.Tier {
        switch ChestRoll.stableHash(id) % 100 {
        case ..<60: .common
        case ..<90: .rare
        case ..<99: .epic
        default: .legendary
        }
    }

    /// One epic chest on the first launch with the system, instead of one per old tier. A fixed id, so a merge
    /// of two records keeps one.
    public static let welcomeChestId = "pr-welcome"
    public static let welcomeTier = RewardChest.Tier.epic
    /// The first chest of the streak: always a freeze, which teaches what a freeze does.
    public static let firstStreakChestId = "sr-7"

    public static func chestId(rung: Int) -> String { "sr-\(rung)" }
    public static func chestId(award: String) -> String { "tr-\(award)" }

    /// The trophy and 1-based tier an award id names ("iron-diary.3"); nil for other awards.
    public static func trophyTier(_ award: String) -> (trophy: Trophy, tier: Int)? {
        guard let dot = award.lastIndex(of: "."), let tier = Int(award[award.index(after: dot)...]),
              let t = TrophyCatalog.named(String(award[..<dot])) else { return nil }
        return (t, tier)
    }

    // MARK: Moments

    public struct Chest: Equatable, Sendable {
        public let id: String
        public let tier: RewardChest.Tier
    }

    /// Everything one event caused, shown as one screen with one haptic and paying at most one chest.
    public struct Moment: Equatable, Sendable, Identifiable {
        public let id: String
        public let date: Date
        /// The streak rung reached, when the event is one.
        public let rung: Int?
        /// Award ids, highest tier first.
        public let awards: [String]
        public let chest: Chest?
    }

    public struct RungReached: Equatable, Sendable {
        public let rung: Int
        public let date: Date
        public init(rung: Int, date: Date) { self.rung = rung; self.date = date }
    }

    /// Merges new awards and rungs into moments, oldest first. A rung takes its Always On tier into its own
    /// moment; other awards earned at the same instant (one session, one night) share one. A moment pays the
    /// biggest chest any of its parts would.
    public static func moments(awards: [ProgressAward], rungs reached: [RungReached]) -> [Moment] {
        var rest = awards
        var out: [Moment] = []
        for r in reached {
            var parts: [String] = []
            if let tier = alwaysOnTier(forRung: r.rung) {
                let id = TrophyCatalog.alwaysOn.awardId(tier: tier)
                if let i = rest.firstIndex(where: { $0.id == id }) { parts.append(id); rest.remove(at: i) }
            }
            out.append(Moment(id: chestId(rung: r.rung), date: r.date, rung: r.rung, awards: parts,
                              chest: chest(forRung: r.rung).map { Chest(id: chestId(rung: r.rung), tier: $0) }))
        }
        for (date, group) in Dictionary(grouping: rest, by: \.date) {
            let ranked = group.map(\.id).sorted { rank($0) != rank($1) ? rank($0) > rank($1) : $0 < $1 }
            let paying = ranked.compactMap { id -> Chest? in
                guard let (t, tier) = trophyTier(id), let c = chest(forTier: tier, of: t) else { return nil }
                return Chest(id: chestId(award: id), tier: c)
            }
            out.append(Moment(id: "ev-\(ranked[0])", date: date, rung: nil, awards: ranked,
                              chest: paying.max { $0.tier < $1.tier }))
        }
        return out.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
    }

    /// Tiers IV and V take the whole screen, a trophy's and a sport medal's; Tiers I to III are a small banner.
    public static func takesScreen(tier: Int) -> Bool { tier >= 4 }

    /// What the sport medals still waiting do on this look. The small ones share one banner, however many there are.
    /// One big one takes the screen (the highest tier, then the newest), once no trophy moment waits for it and the
    /// day's screen is free. A medal not returned here keeps waiting.
    public static func sportCues<Medal>(_ waiting: [Medal], tier: (Medal) -> Int, date: (Medal) -> Date,
                                        momentWaits: Bool, screenFree: Bool) -> (banner: [Medal], full: Medal?) {
        let ranked = waiting.sorted { (tier($0), date($0)) > (tier($1), date($1)) }
        return (ranked.filter { !takesScreen(tier: tier($0)) },
                momentWaits || !screenFree ? nil : ranked.first { takesScreen(tier: tier($0)) })
    }

    // MARK: Steps

    /// A step between tiers, shown as a small banner: no chest, never a full-screen moment.
    public struct StepBanner: Equatable, Sendable, Identifiable {
        public let step: ProgressStep
        public var id: String { step.id }
    }

    /// The step banners to show: news only (late history is saved quietly, as awards are) and not shown before
    /// (`seen`, step ids), at most one per trophy a day (its highest step), and none for a trophy whose tier was
    /// crossed by the same event, since the tier's moment wins.
    /// - Parameter lastEvaluated: the day of the run before this one.
    public static func stepBanners(_ steps: [ProgressStep], awards: [ProgressAward], seen: Set<String>,
                                   lastEvaluated: Date?, calendar cal: Calendar) -> [StepBanner] {
        let tierEvents = Set(awards.compactMap { a in trophyTier(a.id).map { "\($0.trophy.id)@\(a.date.timeIntervalSince1970)" } })
        var best: [String: ProgressStep] = [:]
        for s in steps where !seen.contains(s.id) && isNews(s.date, lastEvaluated: lastEvaluated, calendar: cal)
            && !tierEvents.contains("\(s.trophy)@\(s.date.timeIntervalSince1970)") {
            let key = "\(s.trophy)@\(cal.startOfDay(for: s.date).timeIntervalSince1970)"
            if let held = best[key], (held.tier, held.step) >= (s.tier, s.step) { continue }
            best[key] = s
        }
        return best.values.sorted { ($0.date, $0.id) < ($1.date, $1.id) }.map(StepBanner.init)
    }

    /// Higher tiers first, rare trophies with Tier IV; equal ranks by id, so a moment always reads the same.
    private static func rank(_ award: String) -> Int {
        guard let (t, tier) = trophyTier(award) else { return 0 }
        return t.family == .rare ? 4 : tier
    }

    // MARK: First launch

    /// Every award and rung the wearer's history already holds, to save quietly with its real date: nothing
    /// plays for them and no chest is paid but the one Welcome chest.
    public struct Backfill: Equatable, Sendable {
        public let awards: [ProgressAward]
        public let rungsSeen: [Int]
    }

    public static func backfill(awards: [ProgressAward], wear: WearRun.Reading?) -> Backfill {
        Backfill(awards: awards, rungsSeen: (wear?.rungsReached ?? []).map(\.rung))
    }

    /// Whether an award or rung found now is news, or history that arrived late (a slow source, an import, a
    /// page opened for the first time). News is dated no earlier than the day before the last evaluation; history
    /// is saved quietly, with no moment and no chest.
    public static func isNews(_ date: Date, lastEvaluated: Date?, calendar cal: Calendar) -> Bool {
        guard let last = lastEvaluated, let cutoff = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: last)) else {
            return true
        }
        return date >= cutoff
    }
}

/// The wear streak with freezes and the repair window. A missed day first spends a freeze from the bank, if one
/// was earned on or before it. With none, the run waits: wearing the band 3 of the next 5 days repairs it as if
/// nothing happened; otherwise it starts again from the days worn since. A paused day holds without adding.
/// Best, rungs and Always On read the run this gives.
///
/// Back at It (plan E2, U13a): when a repair window passes and the run starts again, the first 3 days worn in a row
/// after it earn Back at It, once in a lifetime, so nobody gains by lapsing on purpose.
///
/// The strap's days are read back a fixed span (`WearDays.historyDays`), shorter than the longest tiers. A
/// `Seed` carries the run past it: the state at the end of one day well inside the span, saved and read back,
/// so the days before it need not be read again and a run never drops as the span slides.
public enum WearRun {
    public static let repairNeed = 3
    public static let repairWindow = 5
    /// Days worn in a row after a break for Back at It.
    public static let comebackNeed = 3

    /// The run at the end of `day`, with no repair open: where a later reading starts.
    public struct Seed: Codable, Equatable, Sendable {
        public let day: Date
        public let run: Int
        public let best: Int
        public let bestDay: Date
        /// Freezes spent through `day`. The bank spends the earliest first, so these are its first entries.
        public let spent: Int
        /// Back at It's best count so far (`Reading.comebackSteps`); nil before any break. Optional, so a seed saved
        /// before 12.3.0's Back at It still reads.
        public let comeback: TrophyEvent?
        /// A break is waiting for its 3 days back.
        public let broken: Bool?
        public init(day: Date, run: Int, best: Int, bestDay: Date, spent: Int, comeback: TrophyEvent? = nil, broken: Bool? = nil) {
            self.day = day; self.run = run; self.best = best; self.bestDay = bestDay; self.spent = spent
            self.comeback = comeback; self.broken = broken
        }
    }

    public struct Repair: Equatable, Sendable {
        /// The run waiting to be repaired.
        public let held: Int
        public let since: Date
        public let worn: Int
        public let daysLeft: Int
    }

    public struct Reading: Equatable, Sendable {
        /// The run; while a repair is open, the run it would restore.
        public let current: Int
        public let best: Int
        public let repair: Repair?
        /// Days a freeze held.
        public let frozen: [Date]
        /// Earned freezes not yet spent.
        public let freezesLeft: Int
        /// The first day each rung was reached, lifetime.
        public let rungsReached: [ProgressRules.RungReached]
        /// One event per new best run, for Always On.
        public let bestSteps: [TrophyEvent]
        /// Back at It's events: the days worn in a row after a break, each time the count grows, up to 3.
        public let comebackSteps: [TrophyEvent]
        /// Days back after a break while Back at It is still to earn (0 before the first day back); nil otherwise.
        public let comeback: Int?
        /// The state at the end of the last day before `seedBefore` with no repair open, to save and pass back.
        public let seed: Seed?
    }

    /// - Parameters:
    ///   - days: the strap's days, oldest first (`WearDayStreak.Reading.history`).
    ///   - seed: a saved state; days through its day are skipped and the run goes on from it. A gap between it
    ///     and the first day read (days nobody read) breaks the run; the best stays.
    ///   - seedBefore: where the returned `seed` is taken, well inside the span so the next reading still holds it.
    public static func reading(_ days: [WearDayStreak.WeekDay], freezes: [Date], paused: Set<Date> = [],
                               seed: Seed? = nil, seedBefore: Date? = nil, calendar cal: Calendar) -> Reading {
        var bank = Array(freezes.map { cal.startOfDay(for: $0) }.sorted().dropFirst(seed?.spent ?? 0))
        let held = Set(paused.map { cal.startOfDay(for: $0) })
        var run = 0, best = 0, spent = seed?.spent ?? 0
        var bestDay = Date.distantPast
        var frozen: [Date] = []
        var reached: [ProgressRules.RungReached] = []
        var steps: [TrophyEvent] = []
        var comebacks: [TrophyEvent] = seed?.comeback.map { [$0] } ?? []
        var broken = seed?.broken ?? false
        var repair: (held: Int, since: Date, worn: Int, seen: Int, fresh: Int)?
        var out: Seed?
        let from = seed.map { cal.startOfDay(for: $0.day) }
        // Rungs through the saved best were reached before the seed, on days no longer read.
        var known = Set(ProgressRules.rungs(through: seed?.best ?? 0))
        if let seed {
            best = seed.best
            bestDay = seed.bestDay
            if seed.best > 0 { steps.append(TrophyEvent(date: seed.bestDay, amount: Double(seed.best))) }
            let next = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: seed.day))
            let first = days.first { cal.startOfDay(for: $0.date) > cal.startOfDay(for: seed.day) }.map { cal.startOfDay(for: $0.date) }
            run = first == nil || first == next ? seed.run : 0
        }

        func landed(_ d: Date) {
            for r in ProgressRules.rungs(through: run) where !known.contains(r) {
                known.insert(r)
                reached.append(.init(rung: r, date: d))
            }
            if run > best { best = run; bestDay = d; steps.append(TrophyEvent(date: d, amount: Double(run))) }
            if broken, run > Int(comebacks.last?.amount ?? 0) {
                comebacks.append(TrophyEvent(date: d, amount: Double(min(run, comebackNeed))))
                if run >= comebackNeed { broken = false }
            }
        }

        for day in days {
            let d = cal.startOfDay(for: day.date)
            if let from, d <= from { continue }
            defer {
                if repair == nil, let seedBefore, d < cal.startOfDay(for: seedBefore) {
                    out = Seed(day: d, run: run, best: best, bestDay: bestDay, spent: spent, comeback: comebacks.last, broken: broken)
                }
            }
            switch day.day {
            case .beforeStart, .upcoming, .pending:
                continue
            case .worn:
                if var r = repair {
                    r.worn += 1; r.seen += 1; r.fresh += 1
                    if r.worn >= repairNeed { run = r.held + r.worn; repair = nil; landed(d) } else { repair = r }
                } else {
                    run += 1
                    landed(d)
                }
            case .missed:
                if held.contains(d) { continue }
                if var r = repair {
                    r.seen += 1; r.fresh = 0
                    repair = r
                } else if let i = bank.firstIndex(where: { $0 <= d }) {
                    bank.remove(at: i)
                    spent += 1
                    frozen.append(d)
                    continue
                } else if run > 0 {
                    repair = (run, d, 0, 0, 0)
                    continue
                } else {
                    continue
                }
            }
            // A window that can no longer reach 3 worn days ends: the run starts again from the days since.
            if let r = repair, r.seen - r.worn > repairWindow - repairNeed {
                run = r.fresh
                repair = nil
                // Back at It is open until it is earned once.
                if Int(comebacks.last?.amount ?? 0) < comebackNeed { broken = true }
                landed(d)
            }
        }
        let open = repair.map { Repair(held: $0.held, since: $0.since, worn: $0.worn, daysLeft: repairWindow - $0.seen) }
        return Reading(current: open?.held ?? run, best: best, repair: open, frozen: frozen, freezesLeft: bank.count,
                       rungsReached: reached, bestSteps: steps, comebackSteps: comebacks,
                       comeback: broken && open == nil ? run : nil, seed: out ?? seed)
    }
}
