#if os(iOS)
import SwiftUI
import WhoopStore
import StrandAnalytics
import StrandFitness
import Combine
import Observation

// NoopGoalsStore — goals and the streak, read from the same cached session list the other Fitness pieces
// share (`NoopWorkoutList`; a lift has its paired workout row, so it is in there too) and the nightly
// recovery in `repo.days`. What the wearer chose — goals, free rest days, pauses — is a preference, kept in
// UserDefaults like the Fitness layout.

@MainActor
@Observable
final class NoopGoalsStore {
    static let shared = NoopGoalsStore()

    struct Pause: Codable, Equatable, Identifiable {
        var start: Date
        var end: Date
        var id: Date { start }
    }

    /// One goal with this period's progress.
    struct GoalReading: Identifiable, Equatable {
        let goal: PeriodGoal
        let progress: PeriodGoal.Progress
        var id: String { goal.id }
    }

    /// Last week's goals, read on Monday and Tuesday.
    struct WeekRecap: Equatable {
        let interval: DateInterval
        let goals: [GoalReading]
    }

    private(set) var goals: [PeriodGoal] { didSet { save() } }
    var restPerWeek: Int { didSet { save(); rebuild() } }
    private(set) var pauses: [Pause] { didSet { save() } }
    /// Every chest earned, opened or not, oldest first.
    private(set) var chests: [RewardChest] { didSet { save() } }
    /// Collectibles won (flame colours), by id.
    private(set) var owned: [String] { didSet { save() } }
    /// One entry per freeze earned, by the day it was earned; the wear streak spends them as needed (`WearRun`).
    private(set) var freezeBank: [Date] { didSet { save() } }
    /// Freezes the wear streak has spent, as the progression last read it (`NoopProgressStore`). Kept, so a chest opened
    /// before this launch's first read knows the room in the bank.
    private(set) var freezesSpent: Int { didSet { save() } }
    /// Freezes won and not yet spent, never more than the bank of two. An older build could save more; those stay in
    /// `freezeBank`, whose dates the wear streak reads again.
    var freezesHeld: Int { min(ChestRoll.freezeCap, max(0, freezeBank.count - freezesSpent)) }
    /// This week's quests as planned (targets fixed when made), and how past quests went.
    private(set) var questWeek: WeeklyQuests.Week? { didSet { save() } }
    @ObservationIgnored private var questOutcomes: [WeeklyQuests.Outcome] { didSet { save() } }
    /// Goals are opt-in: this is a health app, and a target or a streak is something to choose. Off, none
    /// of it is read or shown anywhere. Streaks sit on top of goals and bring the flame, chests and rewards.
    private(set) var goalsOn: Bool { didSet { save() } }
    private(set) var streaksOn: Bool { didSet { save() } }
    /// Settings › Fitness › Wear streak. Off, the wear streak and the chests it paid are hidden everywhere; both go on
    /// being counted and kept, so turning it on again shows them as they stand. nil until the wearer chooses: on.
    private var wearStreakChoice: Bool? { didSet { save() } }
    var wearStreakOn: Bool { wearStreakChoice ?? true }
    /// The day Streaks was turned on. Older sessions earn nothing: no streak, no chest. They still set
    /// sensible quest targets. Whatever history a wearer has, they start at day one.
    @ObservationIgnored private var startDay: Date? { didSet { save() } }
    /// When quests began for this wearer: they read only what is done after it. Quests are for everyone (U-D2).
    @ObservationIgnored private var questsFrom: Date? { didSet { save() } }
    /// When Streaks went on: chests pay only for what is done after it.
    @ObservationIgnored private var chestsFrom: Date? { didSet { save() } }

    /// The water streak's leg, like the training one but going straight on to the next rung; and whether
    /// the last one broke, so the next is the short comeback.
    private(set) var waterLeg: StreakChallenge? { didSet { save() } }
    @ObservationIgnored private var waterLegBroke: Bool { didSet { save() } }

    /// `streakChanges` is for Biscuit (`NoopBiscuit`): it sends in the setter, before the
    /// value lands, on every write (equal values included), and replays the current value on subscribe.
    private(set) var streak: ActivityStreak.Reading? {
        get { access(keyPath: \.streak); return streakStore }
        set {
            streakChanges.send(newValue)
            withMutation(keyPath: \.streak) { streakStore = newValue }
        }
    }
    @ObservationIgnored private var streakStore: ActivityStreak.Reading?
    let streakChanges = CurrentValueSubject<ActivityStreak.Reading?, Never>(nil)
    /// Days in a row the water goal was hit (80%), from when Streaks went on. No rest days; the month's
    /// freeze holds one miss.
    private(set) var waterStreak: ActivityStreak.Reading?
    /// The last nine weeks of water, oldest first, for the water streak, quest and week row.
    private(set) var water: [HydrationHistoryDay] = []
    /// Reps logged in Tally per day of the last nine weeks, for its quests; a day of holds alone is 0.
    private var tally: [Date: Int] = [:]
    private(set) var readings: [GoalReading] = []
    private(set) var recap: WeekRecap?
    /// This week's quests with what is done of each, bronze first.
    private(set) var quests: [QuestReading] = []
    private(set) var focusOptions: [WeeklyQuests.Quest] = []
    private(set) var focusReading: QuestReading?
    private(set) var focusWinCount = 0
    @ObservationIgnored private var focusWeeks: [AuraFocusWeek] = [] { didSet { save() } }
    @ObservationIgnored private var reconciledWins: Int?
    @ObservationIgnored private var focusExcluded = Set<Int>()
    private(set) var sessions: [PeriodGoal.Session] = []
    /// The sports the wearer has done in the last six months, most sessions first.
    private(set) var sports: [String] = []
    private(set) var loaded = false

    static let freezesPerMonth = 1
    /// Weeks start on Monday, as the Fitness week strip does.
    static var cal: Calendar { var c = Calendar.current; c.firstWeekday = 2; return c }

    private let defaults: UserDefaults
    private let replaced: () -> Bool
    nonisolated private static let key = "noop.goals.v1"
    @ObservationIgnored private var lowRecovery: Set<Date> = []
    @ObservationIgnored private var builtSeq: Int?
    /// The five-minute slot of the last read (`refresh`).
    @ObservationIgnored private var refreshedSlot: Int?
    @ObservationIgnored private var climbCache: [Int: Double] = [:]
    @ObservationIgnored private var nights: [WeeklyQuests.Night] = []
    @ObservationIgnored private var questDays: [WeeklyQuests.Day] = []
    /// The newest night read, so nights are re-read only when a new one lands.
    @ObservationIgnored private var nightsKey: String?
    /// The recent nights, so a day closes when you sleep, not at midnight (`NoopCycleDay`).
    @ObservationIgnored private var cycleNights = NoopCycleDay.Nights([])

    private struct Stored: Codable {
        var goals: [PeriodGoal]
        var restPerWeek: Int
        var pauses: [Pause]
        var chests: [RewardChest]?
        var owned: [String]?
        var freezeBank: [Date]?
        var freezesSpent: Int?
        var questWeek: WeeklyQuests.Week?
        var focusWeeks: [AuraFocusWeek]?
        var questOutcomes: [WeeklyQuests.Outcome]?
        var startDay: Date?
        var questsFrom: Date?
        var chestsFrom: Date?
        var goalsOn: Bool?
        var streaksOn: Bool?
        var wearStreakOn: Bool?
        var waterLeg: StreakChallenge?
        var waterLegBroke: Bool?
    }

    struct QuestReading: Identifiable, Equatable {
        let quest: WeeklyQuests.Quest
        let done: Double
        var complete: Bool { WeeklyQuests.isComplete(quest, done: done) }
        var fraction: Double { quest.target > 0 ? min(1, done / quest.target) : 0 }
        var id: Int { quest.id }
    }

    /// `replaced` says the record on disk is newer than this store; a test passes its own.
    init(defaults: UserDefaults = .standard, replaced: (() -> Bool)? = nil) {
        self.defaults = defaults
        self.replaced = replaced ?? { defaults === UserDefaults.standard && LiveStoreReplacement.landed }
        let stored = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
        goals = stored?.goals ?? []
        restPerWeek = stored?.restPerWeek ?? 2
        pauses = stored?.pauses ?? []
        chests = stored?.chests ?? []
        owned = stored?.owned ?? []
        freezeBank = stored?.freezeBank ?? []
        freezesSpent = stored?.freezesSpent ?? 0
        questOutcomes = stored?.questOutcomes ?? []
        startDay = stored?.startDay
        questsFrom = stored?.questsFrom
        chestsFrom = stored?.chestsFrom
        goalsOn = stored?.goalsOn ?? false
        streaksOn = stored?.streaksOn ?? false
        waterLegBroke = stored?.waterLegBroke ?? false
        // The observed optionals start as nil, so they are set once everything else is: before that, setting
        // one would use `self` before every stored property is initialized.
        questWeek = stored?.questWeek
        focusWeeks = stored?.focusWeeks ?? []
        focusWinCount = focusWeeks.filter(\.won).count
        waterLeg = stored?.waterLeg
        wearStreakChoice = stored?.wearStreakOn
        if stored != nil, stored?.goalsOn == nil {
            // From before the opt-in: earned on old history, so it goes. Goals the wearer wrote stay.
            chests = []; owned = []; freezeBank = []; freezesSpent = 0; questWeek = nil; questOutcomes = []
            for key in [Self.seenStreakKey, Self.landedDayKey, Self.celebratedKey, Self.presentedKey] {
                defaults.removeObject(forKey: key)
            }
            write()
        }
        if goalsOn, questsFrom == nil {
            // Turned on before quests had a start: what they already counted, and paid, goes.
            questsFrom = Date()
            if streaksOn { chestsFrom = Date() }
            chests.removeAll { $0.openedAt == nil && ($0.id.hasPrefix("q-") || $0.id.hasPrefix("qa-")) }
            write()
        }
        if questsFrom == nil, !self.replaced() {
            // Quests are for everyone now (U-D2): a wearer who never turned Goals on starts them today.
            questsFrom = Date()
            write()
        }
        #if DEBUG
        // `--noop-goals-on` and `--noop-streaks-on` opt in; `--noop-goals-history` also counts every
        // session, for trying long streaks on demo data.
        let history = CommandLine.arguments.contains("--noop-goals-history")
        if history || CommandLine.arguments.contains("--noop-goals-on") { goalsOn = true }
        if history || CommandLine.arguments.contains("--noop-streaks-on") {
            goalsOn = true; streaksOn = true; startDay = history ? .distantPast : Self.cal.startOfDay(for: Date())
            chestsFrom = history ? .distantPast : chestsFrom ?? Date()
        }
        if goalsOn { questsFrom = history ? .distantPast : questsFrom ?? Date() }
        if CommandLine.arguments.contains("--noop-quests-reset") { questWeek = nil; questOutcomes = [] }
        if CommandLine.arguments.contains("--noop-rewards-reset") {
            chests = []; owned = []; freezeBank = []; freezesSpent = 0
            defaults.removeObject(forKey: Self.presentedKey)
        }
        // `--noop-chest <tier>` adds one chest to open, common, rare, epic or legendary.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--noop-chest") {
            let name = args.dropFirst(i + 1).first ?? "rare"
            let tier = RewardChest.Tier.allCases.first { "\($0)" == name } ?? .rare
            chests.append(RewardChest(id: "debug-\(UUID().uuidString)", tier: tier, reason: "A test chest", earnedAt: Date()))
        }
        if CommandLine.arguments.contains("--noop-goals-sample"), goals.isEmpty {
            goals = [PeriodGoal(period: .week, metric: .distance, sport: "Running", target: 25_000),
                     PeriodGoal(period: .month, metric: .sessions, sport: nil, target: 16),
                     PeriodGoal(period: .year, metric: .time, sport: nil, target: 200 * 3600)]
        }
        #endif
        loading = false
    }

    /// After a restore or merge this process still holds the old record; writing it, or the marks read from
    /// it, would undo what came back before the relaunch.
    private var frozen: Bool { replaced() }

    /// True while `init` reads the record: a value set there after the others reaches its `didSet`, and must not
    /// write a half-read record back (or keep a DEBUG launch flag).
    @ObservationIgnored private var loading = true

    private func save() {
        guard !loading else { return }
        write()
    }

    private func write() {
        guard !frozen else { return }
        let s = Stored(goals: goals, restPerWeek: restPerWeek, pauses: pauses, chests: chests, owned: owned,
                       freezeBank: freezeBank, freezesSpent: freezesSpent, questWeek: questWeek, focusWeeks: focusWeeks.isEmpty ? nil : focusWeeks,
                       questOutcomes: questOutcomes, startDay: startDay,
                       questsFrom: questsFrom, chestsFrom: chestsFrom,
                       goalsOn: goalsOn, streaksOn: streaksOn, wearStreakOn: wearStreakChoice, waterLeg: waterLeg, waterLegBroke: waterLegBroke)
        if let data = try? JSONEncoder().encode(s) { defaults.set(data, forKey: Self.key) }
    }

    // MARK: Merging a backup

    nonisolated static let storageKey = key
    nonisolated static let celebratedStorageKey = celebratedKey
    nonisolated static let seenStreakStorageKey = seenStreakKey
    nonisolated static let seenDayStorageKey = seenDayKey
    nonisolated static let presentedStorageKey = presentedKey
    nonisolated static let goalMarksStorageKey = goalMarksKey

    /// A backup's goals record joined with this phone's, for adding a backup to a record that holds data.
    /// The streak is the one that started earlier; goals, pauses, freezes, chests and unlocks come from both.
    nonisolated static func merged(phone: Data?, backup: Data) -> Data? {
        let decoder = JSONDecoder()
        guard let theirs = try? decoder.decode(Stored.self, from: backup) else { return phone }
        guard let phone, let ours = try? decoder.decode(Stored.self, from: phone) else { return backup }
        func start(_ s: Stored) -> Date { s.streaksOn == true ? s.startDay ?? .distantFuture : .distantFuture }
        let theyLead = start(theirs) < start(ours) || (start(theirs) == start(ours) && ours.goalsOn != true)
        var m = theyLead ? theirs : ours

        let mine = Set(ours.goals.map { "\($0.period) \($0.metric) \($0.sport ?? "")" })
        m.goals = ours.goals + theirs.goals.filter { g in
            !ours.goals.contains { $0.id == g.id } && !mine.contains("\(g.period) \(g.metric) \(g.sport ?? "")")
        }
        m.pauses = Dictionary((ours.pauses + theirs.pauses).map { ($0.start, $0) },
                              uniquingKeysWith: { $0.end >= $1.end ? $0 : $1 }).values.sorted { $0.start < $1.start }
        // By day, the larger count: one chest can bank two freezes on the same day.
        m.freezeBank = Dictionary(grouping: ours.freezeBank ?? [], by: { $0 })
            .merging(Dictionary(grouping: theirs.freezeBank ?? [], by: { $0 })) { $0.count >= $1.count ? $0 : $1 }
            .values.joined().sorted()
        // Until the wear streak is read again over the joined bank.
        m.freezesSpent = [ours.freezesSpent, theirs.freezesSpent].compactMap { $0 }.max()
        // The same chest on both sides: the opened one, so it never opens twice.
        m.chests = Dictionary(((ours.chests ?? []) + (theirs.chests ?? [])).map { ($0.id, $0) },
                              uniquingKeysWith: { $0.openedAt != nil ? $0 : $1 })
            .values.sorted { ($0.earnedAt, $0.id) < ($1.earnedAt, $1.id) }
        let theirOwned = theirs.owned ?? []
        m.owned = theirOwned + (ours.owned ?? []).filter { !theirOwned.contains($0) }
        m.questWeek = ours.questWeek ?? theirs.questWeek
        if ours.focusWeeks != nil || theirs.focusWeeks != nil {
            m.focusWeeks = AuraFocusWeek.joined(ours.focusWeeks ?? [], theirs.focusWeeks ?? [])
        }
        var outcomes = ours.questOutcomes ?? []
        for o in theirs.questOutcomes ?? [] {
            if let i = outcomes.firstIndex(where: { $0.weekStart == o.weekStart && $0.tier == o.tier }) {
                outcomes[i].done = outcomes[i].done || o.done
            } else {
                outcomes.append(o)
            }
        }
        m.questOutcomes = outcomes.sorted { $0.weekStart < $1.weekStart }
        m.questsFrom = [ours.questsFrom, theirs.questsFrom].compactMap { $0 }.min()
        m.goalsOn = ours.goalsOn == true || theirs.goalsOn == true
        m.streaksOn = ours.streaksOn == true || theirs.streaksOn == true
        m.wearStreakOn = ours.wearStreakOn ?? theirs.wearStreakOn
        return try? JSONEncoder().encode(m)
    }

    // MARK: Opting in

    /// Off also ends Streaks. What was written stays for coming back; `refresh` fills it in again. Quests run
    /// either way.
    func setGoals(_ on: Bool) {
        guard on != goalsOn else { return }
        if !on { setStreaks(false) }
        goalsOn = on
        builtSeq = nil
        rebuild()
    }

    /// On starts at day one, today, whatever came before. Off ends the run; chests stay, out of sight.
    func setStreaks(_ on: Bool) {
        guard !frozen, on != streaksOn, goalsOn || !on else { return }
        waterLeg = nil; waterLegBroke = false
        for key in [Self.seenStreakKey, Self.seenDayKey, Self.landedDayKey, Self.celebratedKey] {
            defaults.removeObject(forKey: key)
        }
        startDay = on ? Self.cal.startOfDay(for: Date()) : nil
        chestsFrom = on ? Date() : nil
        streaksOn = on
        rebuild()
    }

    /// Through `NoopProgressStore.setWearStreak`, which also tells what draws the streak.
    func setWearStreak(_ on: Bool) {
        guard !frozen, on != wearStreakOn else { return }
        wearStreakChoice = on
    }

    // MARK: Editing

    func upsert(_ goal: PeriodGoal) {
        if let i = goals.firstIndex(where: { $0.id == goal.id }) { goals[i] = goal } else { goals.append(goal) }
        rebuild()
    }

    func remove(_ id: String) {
        goals.removeAll { $0.id == id }
        rebuild()
    }

    /// Puts a removed goal back where it was (Undo after Delete).
    func restore(_ goal: PeriodGoal, at index: Int) {
        guard !goals.contains(where: { $0.id == goal.id }) else { return }
        goals.insert(goal, at: min(index, goals.count))
        rebuild()
    }

    /// The pause that covers today, if any.
    var activePause: Pause? {
        let today = Self.cal.startOfDay(for: Date())
        return pauses.first { $0.start <= today && today <= $0.end }
    }

    /// How many days back a pause may start, for a wearer who was away before they thought to pause.
    static let pauseBackDays = 2

    /// Pause from `start` (today, or up to `pauseBackDays` back) through `end` (at most 90 days).
    func pause(from start: Date = Date(), through end: Date) {
        let cal = Self.cal
        let today = cal.startOfDay(for: Date())
        let earliest = cal.date(byAdding: .day, value: -Self.pauseBackDays, to: today) ?? today
        let first = min(today, max(earliest, cal.startOfDay(for: start)))
        let last = min(cal.startOfDay(for: end), cal.date(byAdding: .day, value: 89, to: first) ?? end)
        pauses.removeAll { $0.end >= today }
        pauses.append(Pause(start: first, end: max(today, last)))
        rebuild()
    }

    /// Resume now: the pause keeps the days already held and ends yesterday.
    func resume() {
        let cal = Self.cal
        let today = cal.startOfDay(for: Date())
        guard let yesterday = cal.date(byAdding: .day, value: -1, to: today) else { return }
        pauses = pauses.compactMap { p in
            guard p.end >= today else { return p }
            return p.start <= yesterday ? Pause(start: p.start, end: yesterday) : nil
        }
        rebuild()
    }

    // MARK: Water

    /// The water streak: a day counts when its goal was hit; pauses hold it as they do the training one.
    static func waterReading(_ water: [HydrationHistoryDay], from start: Date?, paused: Set<Date>, today: Date) -> ActivityStreak.Reading {
        let hit = Set(water.filter { $0.hit && $0.date >= (start ?? .distantFuture) }.map(\.date))
        return ActivityStreak.reading(ActivityStreak.Input(trained: hit, paused: paused, restPerWeek: 0,
                                                           freezesPerMonth: freezesPerMonth), today: today, calendar: cal)
    }

    /// Pays the water leg's chest when reached and sets the next rung going; after a break, the short one.
    private func settleWaterLeg(_ r: ActivityStreak.Reading) {
        if let c = waterLeg {
            // Set before history had come in: the run now reaches back past it. Set again.
            let stale = r.current > 0 && (r.since ?? .distantFuture) < (c.runStart ?? Self.cal.startOfDay(for: c.acceptedAt))
            switch stale ? .broken : c.state(r, calendar: Self.cal) {
            case .complete:
                // The streak's chest table (U-R): 7, 30, 100 and each year pay, once in a lifetime; the rest pay nothing.
                if let tier = ProgressRules.chest(forRung: c.target) {
                    award(id: "wl-\(c.target)", tier: tier, reason: String(localized: "Water day \(c.target)"))
                }
                waterLeg = StreakChallenge(base: c.target, target: StreakChallenge.options(after: c.target)[0], reading: r, now: Date())
                return
            case .broken:
                waterLeg = nil
                if !stale { waterLegBroke = true }
            case let .active(done):
                if done > (c.peak ?? 0) { waterLeg?.peak = done }
                if done > 0, waterLegBroke { waterLegBroke = false }
                return
            }
        }
        let leg = StreakChallenge.leg(for: r.current, afterBreak: waterLegBroke)
        waterLeg = StreakChallenge(base: leg.base, target: leg.target, reading: r, now: Date())
    }

    /// The quest days with each day's water share added; days with water but no strap day join too.
    static func withWater(_ days: [WeeklyQuests.Day], _ water: [HydrationHistoryDay]) -> [WeeklyQuests.Day] {
        var byDate = Dictionary(water.filter(\.logged).map { (cal.startOfDay(for: $0.date), $0.share) }, uniquingKeysWith: { a, _ in a })
        var out = days.map { d -> WeeklyQuests.Day in
            var d = d
            if let w = byDate.removeValue(forKey: d.date) { d.water = w }
            return d
        }
        out += byDate.map { WeeklyQuests.Day(date: $0.key, strain: nil, steps: nil, water: $0.value) }
        return out.sorted { $0.date < $1.date }
    }

    /// The quest days with each day's Tally reps added.
    static func withTally(_ days: [WeeklyQuests.Day], _ tally: [Date: Int]) -> [WeeklyQuests.Day] {
        var left = tally
        var out = days.map { d -> WeeklyQuests.Day in
            var d = d
            d.tallyReps = left.removeValue(forKey: d.date)
            return d
        }
        out += left.map { WeeklyQuests.Day(date: $0.key, strain: nil, steps: nil, tallyReps: $0.value) }
        return out.sorted { $0.date < $1.date }
    }

    // MARK: Chests

    /// Flame colours won, Ember aside.
    /// Items given outside a chest (a supporter's Crema orb and icon).
    func grant(_ ids: [String]) {
        for id in ids where !owned.contains(id) { owned.append(id) }
    }

    /// Unopened chests, oldest first; the wear streak's own only while it is shown.
    var unopened: [RewardChest] { chests.filter { $0.openedAt == nil && (wearStreakOn || !$0.id.hasPrefix("sr-")) } }

    nonisolated private static let presentedKey = "noop.chests.presented"

    /// A chest not yet shown on its own screen; each is shown once, then waits on You. Chests are for
    /// every wearer (U-D2), so this asks nothing of Streaks.
    func chestToPresent() -> RewardChest? {
        let seen = Set(defaults.stringArray(forKey: Self.presentedKey) ?? [])
        return unopened.first { !seen.contains($0.id) }
    }

    func markPresented(_ id: String) {
        guard !frozen else { return }
        var seen = defaults.stringArray(forKey: Self.presentedKey) ?? []
        if !seen.contains(id) { seen.append(id); defaults.set(seen, forKey: Self.presentedKey) }
    }

    /// What a chest is drawn from.
    static var chestCatalog: [RewardItem] { NoopFlameSkin.catalog.map(\.item) + NoopCollectible.inChests.map(\.item) }

    /// Opens a chest: its reward is decided, banked or added to the collection, and returned. Through `AuraRewards`.
    @discardableResult
    func open(_ id: String) -> Reward? {
        guard let i = chests.firstIndex(where: { $0.id == id }) else { return nil }
        if let done = chests[i].reward { return done }
        // With the wear streak hidden a chest gives no freeze, as if the bank were full.
        let held = wearStreakOn ? freezesHeld : ChestRoll.freezeCap
        var reward = ChestRoll.roll(chests[i], catalog: Self.chestCatalog, owned: Set(owned),
                                    freezesHeld: held, dry: ChestRoll.dryRun(chests))
        // Everything owned: the roll falls back to freezes whatever the bank holds, so only what fits is given.
        if case let .freeze(n) = reward { reward = .freeze(min(n, ChestRoll.freezeCap - held)) }
        #if DEBUG
        // `--noop-chest-reward <id>` decides what the next chest holds.
        let args = CommandLine.arguments
        if let f = args.firstIndex(of: "--noop-chest-reward"), f + 1 < args.count { reward = .item(args[f + 1]) }
        #endif
        switch reward {
        case let .freeze(n): freezeBank += Array(repeating: Self.cal.startOfDay(for: Date()), count: n)
        case let .item(item): if !owned.contains(item) { owned.append(item) }
        }
        chests[i].openedAt = Date()
        chests[i].reward = reward
        markPresented(id)
        rebuild()
        // A widget just won should unlock now, not at the next publish.
        NoopCompanionPublish.publish(trainedToday: false)
        return reward
    }

    func noteFreezesSpent(_ n: Int) {
        if freezesSpent != n { freezesSpent = n }
    }

    /// Adds a chest once per id; the progression pays its chests here too (`NoopProgressStore`).
    func award(id: String, tier: RewardChest.Tier, reason: String) {
        guard !chests.contains(where: { $0.id == id }) else { return }
        chests.append(RewardChest(id: id, tier: tier, reason: reason, earnedAt: Date()))
    }

    // MARK: Moments

    nonisolated private static let celebratedKey = "noop.goals.celebrated"

    /// A goal's moment, felt once on the next look: reached, or pulling ahead of its pace. The streak's moments are
    /// the progression's now (`ProgressMoments`).
    enum Moment: Equatable {
        case goalReached
        case ahead
    }

    nonisolated private static let seenStreakKey = "noop.goals.seenStreak"
    nonisolated private static let seenDayKey = "noop.goals.seenStreakDay"
    private static let landedDayKey = "noop.goals.landedDay"
    nonisolated private static let goalMarksKey = "noop.goals.moments"

    /// A write posts a defaults change even when the value is the same, and every view holding @AppStorage
    /// redraws on it; the moment check runs on each arrival and rewrote six unchanged keys (7 Dec 2026).
    private func setIfChanged(_ value: Any, forKey key: String) {
        if let old = defaults.object(forKey: key) as? NSObject, old.isEqual(value) { return }
        defaults.set(value, forKey: key)
    }

    /// The next goal moment not yet felt, marked felt as it is handed out. A goal seen for the first time only
    /// records where it stands, so a goal set already ahead is not celebrated.
    func nextGoalMoment() -> Moment? {
        guard !frozen, loaded else { return nil }
        var moment: Moment?
        // Per goal: the period it was last read in, whether it was done and whether it was ahead.
        // A goal's moment that loses to a bigger one keeps its old mark, so it is felt on the next look.
        let marks = defaults.dictionary(forKey: Self.goalMarksKey) as? [String: String] ?? [:]
        var fresh: [String: String] = [:]
        for reading in readings {
            let p = reading.progress
            let period = Int(p.interval.start.timeIntervalSince1970)
            let now = "\(period)|\(p.complete ? 1 : 0)|\(p.ahead > 0 ? 1 : 0)"
            fresh[reading.goal.id] = now
            guard let old = marks[reading.goal.id] else { continue }
            let before = old.split(separator: "|")
            guard before.count == 3, Int(before[0]) == period else { continue }
            let pending: Moment? = p.complete && before[1] == "0" ? .goalReached
                : !p.complete && p.ahead > 0 && before[2] == "0" ? .ahead : nil
            // Within a period the marks only rise: a goal that slips behind its pace and pulls ahead again,
            // or loses a log and is done again, was already felt.
            fresh[reading.goal.id] = "\(period)|\(p.complete || before[1] == "1" ? 1 : 0)|\(p.ahead > 0 || before[2] == "1" ? 1 : 0)"
            guard let pending else { continue }
            if moment == nil { moment = pending } else { fresh[reading.goal.id] = old }
        }
        setIfChanged(fresh, forKey: Self.goalMarksKey)
        return moment
    }

    // MARK: Reading

    /// Re-read sessions and nights when the repository has moved on.
    func refresh(repo: Repository, now: Date = Date()) async {
        let seq = NoopWorkoutList.seq(repo)
        // Four Fitness views refresh as they appear, so every visit read 63 days of water and rebuilt every
        // streak and quest four times on the main thread (20 Nov 2026). With no new data in the same five
        // minutes there is nothing to read; a drink comes in through `refreshWater`.
        let slot = Int(now.timeIntervalSince1970 / 300)
        if loaded, builtSeq == seq, refreshedSlot == slot { return }
        refreshedSlot = slot
        cycleNights = NoopCycleDay.Nights(repo.sleeps)
        await refreshNights(repo: repo)
        await readWater(repo: repo)
        await readTally(repo: repo)
        if builtSeq == seq, loaded { rebuild(now: now); return }
        let rows = await NoopWorkoutList.rows(repo)
        builtSeq = seq
        let needsClimb = goals.contains { $0.metric == .climb }
        // The route map is decoded once for the pass, the first time a session's climb is not cached.
        var routes: [String: WorkoutRoute]?
        let routeMap: () -> [String: WorkoutRoute] = {
            let map = routes ?? RouteStore.loadMap()
            routes = map
            return map
        }
        let climbOf: ((WorkoutRow) -> Double)? = needsClimb ? { [unowned self] row in self.climb(row, routes: routeMap) } : nil
        sessions = Self.sessions(rows, climb: climbOf)
        // The public focus ignores unconfirmed and private sessions. Keep existing Tally and quest inputs intact.
        focusExcluded = Set(rows.lazy.filter { row in
            row.endTs <= row.startTs || row.endTs > Int(now.timeIntervalSince1970)
                || WorkoutSource.classify(row.source) == .detected
                || AuraSportMedals.lookup(row.sport, source: row.source).isPrivate
        }.map(\.startTs))
        // DEBUG `--noop-fitness-days N` cuts history as it does for Fitness, for the empty and early states.
        if let n = NoopFitnessModel.debugHistoryDays {
            let cutoff = now.addingTimeInterval(-Double(n) * 86_400)
            sessions = sessions.filter { $0.start >= cutoff }
        }
        lowRecovery = Self.lowRecoveryDays(repo.days)
        #if DEBUG
        // `--noop-hard-week` makes last week's first three mornings low, for the surprise chest.
        if CommandLine.arguments.contains("--noop-hard-week"), let week = Self.cal.dateInterval(of: .weekOfYear, for: Date()) {
            for back in [7, 6, 5] {
                if let d = Self.cal.date(byAdding: .day, value: -back, to: week.start) { lowRecovery.insert(d) }
            }
        }
        #endif
        let since = Date().addingTimeInterval(-183 * 86_400)
        var counts: [String: Int] = [:]
        for s in sessions where s.start >= since { counts[s.sport, default: 0] += 1 }
        sports = counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map(\.key)
        loaded = true
        rebuild(now: now)
    }

    /// A drink logged, changed or removed: the water streak, quest and week row read it again.
    func refreshWater(repo: Repository) async {
        await readWater(repo: repo)
        rebuild()
    }

    /// Water tracking off: no water days, so no water quest is offered and the water leg is left as it was
    /// (`rebuild` settles it only with water to read).
    private func readWater(repo: Repository) async {
        water = NoopHydration.on ? await repo.hydrationHistory(days: 63, sex: AppModel.shared?.profile.sex ?? "") : []
    }

    /// A Tally set logged, changed or removed: its quests read it again.
    func refreshTally(repo: Repository) async {
        guard loaded else { return }
        await readTally(repo: repo)
        rebuild()
    }

    private func readTally(repo: Repository) async {
        let now = Date()
        let from = Self.cal.date(byAdding: .day, value: -63, to: now) ?? now
        tally = Self.tallyDays(await repo.logEntries(from: Repository.localDayKey(from), to: Repository.localDayKey(now)))
    }

    /// Sets done between everything only: a workout's reps count for the lifting quest.
    static func tallyDays(_ rows: [LogEntryRow]) -> [Date: Int] {
        rows.reduce(into: [:]) { out, row in
            guard let e = Tally.exercise(itemID: row.item), let amount = row.amount, amount > 0,
                  let day = NoopCycleDay.date(row.day) else { return }
            out[cal.startOfDay(for: day), default: 0] += e.seconds ? 0 : Int(amount.rounded())
        }
    }

    /// A goal measuring climb was just added: climbs are read only when one needs them.
    func refreshForClimb(repo: Repository) async {
        builtSeq = nil
        await refresh(repo: repo)
    }

    private func rebuild(now: Date = Date()) {
        guard goalsOn else {
            // Goals and Streaks are off; this week's quests still run.
            streak = nil; readings = []; recap = nil; waterStreak = nil
            if loaded || !sessions.isEmpty { rebuildQuests(now: now) }
            return
        }
        let cal = Self.cal
        var paused = Set<Date>()
        // The day you are in: after midnight it is still yesterday's until you sleep.
        let today = cycleNights.dayStart(for: now)
        for p in pauses {
            var d = cal.startOfDay(for: p.start)
            while d <= min(p.end, today) {
                paused.insert(d)
                guard let n = cal.date(byAdding: .day, value: 1, to: d) else { break }
                d = n
            }
        }
        let trained = Set(sessions.filter { $0.start >= startDay ?? .distantFuture }.map { cycleNights.dayStart(for: $0.start) })
        let input = ActivityStreak.Input(trained: trained, lowRecovery: lowRecovery, paused: paused,
                                         restPerWeek: restPerWeek, freezesPerMonth: Self.freezesPerMonth)
        let reading = streaksOn ? ActivityStreak.reading(input, today: today, calendar: cal) : nil
        streak = reading
        waterStreak = streaksOn ? Self.waterReading(water, from: startDay, paused: paused, today: NoopCycleDay.dayStart(for: now)) : nil
        if let waterStreak, !water.isEmpty { settleWaterLeg(waterStreak) }
        readings = goals.map { GoalReading(goal: $0, progress: $0.progress(sessions, now: now, calendar: cal)) }

        // Monday and Tuesday look back at the week just gone.
        let weekday = cal.component(.weekday, from: now)
        let dayInWeek = (weekday - cal.firstWeekday + 7) % 7
        if dayInWeek <= 1, let thisWeek = cal.dateInterval(of: .weekOfYear, for: now),
           let lastDay = cal.date(byAdding: .day, value: -1, to: thisWeek.start),
           let last = cal.dateInterval(of: .weekOfYear, for: lastDay),
           goals.contains(where: { $0.period == .week }) {
            let weekGoals = goals.filter { $0.period == .week }
                .map { GoalReading(goal: $0, progress: $0.progress(sessions, in: last, now: now, calendar: cal)) }
            recap = WeekRecap(interval: last, goals: weekGoals)
        } else {
            recap = nil
        }
        if loaded || !sessions.isEmpty { rebuildQuests(now: now) }
    }

    // MARK: Weekly focus

    /// Pick once. The legacy all-three chest is available only in a week with no accepted focus.
    func chooseFocus(_ selected: WeeklyQuests.Quest, now: Date = Date()) {
        let cal = Self.cal
        guard loaded, !frozen, let week = cal.dateInterval(of: .weekOfYear, for: now),
              week.start == questWeek?.start, !alreadyPaid(week.start),
              !focusWeeks.contains(where: { $0.sameWeek(week.start) || $0.end > now }),
              AuraFocusWeek.options(quests.map(\.quest), inputs: questInputs, now: now,
                                    week: week, calendar: cal).contains(selected) else { return }
        focusWeeks.append(AuraFocusWeek(quest: selected, accepted: now, start: week.start,
                                        end: week.end, zone: cal.timeZone))
        rebuildQuests(now: now)
    }

    private func alreadyPaid(_ start: Date) -> Bool {
        AuraFocusWeek.paid(start, chestIDs: chests.map(\.id))
    }

    /// Check the original time bounds again on late evidence. Never recreate opt-ins from workout history.
    private func settleFocus(now: Date, inputs: WeeklyQuests.Inputs, current: DateInterval) {
        guard !frozen else { return }
        var scoped = inputs
        if !focusWeeks.isEmpty {
            scoped.sessions.removeAll { focusExcluded.contains(Int($0.start.timeIntervalSince1970)) }
        }
        var active: QuestReading?
        for i in focusWeeks.indices.reversed() {
            let plan = focusWeeks[i]
            let displaying = plan.sameWeek(current.start) || (plan.accepted <= now && now < plan.end)
            if plan.won && !displaying { continue }
            if !displaying && now.timeIntervalSince(plan.end) > 80 * 86_400 { break }
            let done = plan.won ? plan.quest.target : plan.progress(scoped, through: now)
            let reading = QuestReading(quest: plan.quest, done: done)
            if reading.complete && !plan.won && !alreadyPaid(plan.start) { focusWeeks[i].won = true }
            if displaying { active = reading }
        }
        if focusReading != active { focusReading = active }
        let wins = focusWeeks.filter { $0.won && !alreadyPaid($0.start) }
        let winCount = wins.count
        if winCount != focusWinCount { focusWinCount = winCount }
        // Recreate missing grants after a crash between saves or a backup merge. IDs never reroll.
        if reconciledWins != winCount {
            let room = defaults === UserDefaults.standard ? AuraRoomStore.shared : AuraRoomStore(defaults: defaults)
            for id in AuraFocusWeek.chestIDs(for: winCount) { room.grantWeeklyChest(id: id) }
            for id in Set(wins.map(\.seasonID)) { room.grantSeasonalGift(id: id) }
            grant(room.claimedLooks)
            reconciledWins = winCount
        }
        let options = active == nil && !alreadyPaid(current.start)
            ? AuraFocusWeek.options(quests.map(\.quest), inputs: inputs, now: now, week: current, calendar: Self.cal) : []
        if focusOptions != options { focusOptions = options }
    }

    // MARK: Quests

    private var questInputs: WeeklyQuests.Inputs {
        WeeklyQuests.Inputs(sessions: sessions, liftSport: NoopSportIcon.strength, nights: nights,
                            days: Self.withTally(Self.withWater(questDays, water), tally),
                            lowRecovery: lowRecovery, offersTally: goalsOn && !tally.isEmpty)
    }

    /// What a quest may count: only what happened after `from`. A day's total can't be split, so the
    /// day it was turned on is left out.
    private func questInputs(since from: Date) -> WeeklyQuests.Inputs {
        var i = questInputs
        i.sessions = i.sessions.filter { $0.start >= from }
        i.nights = i.nights.filter { $0.onset >= from }
        i.days = i.days.filter { $0.date >= from }
        return i
    }

    /// Settle the prior plan, then derive this week’s quests and credit any accepted focus.
    private func rebuildQuests(now: Date) {
        let cal = Self.cal
        let inputs = questInputs
        let counted = questInputs(since: questsFrom ?? .distantFuture)
        guard let thisWeek = cal.dateInterval(of: .weekOfYear, for: now) else { return }
        var week = questWeek
        if week?.start != thisWeek.start {
            if let old = week { questOutcomes = Array((questOutcomes + WeeklyQuests.outcomes(of: old, inputs: counted, calendar: cal)).suffix(60)) }
            week = WeeklyQuests.plan(inputs, now: now, previous: week, outcomes: questOutcomes,
                                     firstEver: questWeek == nil && questOutcomes.isEmpty, calendar: cal)
        }
        guard var week else { return }
        // Plans read only the weeks before this one, so a starter week that could now be personal was
        // planned before history had loaded. It becomes personal; chests already paid stay paid.
        if week.starter, !week.swapUsed {
            let personal = WeeklyQuests.plan(inputs, now: now, previous: nil, outcomes: questOutcomes,
                                             firstEver: questOutcomes.isEmpty, calendar: cal)
            if !personal.starter { week = personal }
        }
        week = WeeklyQuests.eased(week, inputs: inputs, now: now, calendar: cal)
        if week != questWeek { questWeek = week }
        quests = week.quests.map { QuestReading(quest: $0, done: WeeklyQuests.done($0, weekStart: week.start, inputs: counted, calendar: cal)) }
        guard loaded else { return }
        settleFocus(now: now, inputs: inputs, current: thisWeek)
        if focusReading == nil, !alreadyPaid(week.start), quests.count == 3, quests.allSatisfy(\.complete) {
            award(id: "qa-\(Int(week.start.timeIntervalSince1970))", tier: WeeklyQuests.allThreeChest(weekStart: week.start),
                  reason: "All three quests this week")
        }
        // The surprise chest stays with Streaks, for what was done since it went on.
        guard streaksOn, let startDay, let chestsFrom else { return }
        let earning = questInputs(since: chestsFrom)
        if let lastDay = cal.date(byAdding: .day, value: -1, to: thisWeek.start),
           let last = cal.dateInterval(of: .weekOfYear, for: lastDay),
           SurpriseChest.isHardWeek(last, lowRecovery: lowRecovery.filter { $0 >= startDay }, sessions: earning.sessions) {
            let id = "hw-\(Int(last.start.timeIntervalSince1970))"
            award(id: id, tier: ProgressRules.drawnChest(id),
                  reason: "A hard week, and you still showed up")
        }
    }

    /// Swap one quest for another of its tier, once a week.
    func swapQuest(_ tier: WeeklyQuests.Tier) {
        guard let week = questWeek, canSwapQuest else { return }
        questWeek = WeeklyQuests.swap(week, tier: tier, inputs: questInputs, outcomes: questOutcomes, now: Date(), calendar: Self.cal)
        rebuildQuests(now: Date())
    }

    var canSwapQuest: Bool { focusReading == nil && questWeek?.swapUsed == false }

    /// Nights and day totals for the sleep and recovery quests, re-read when a new night lands.
    private func refreshNights(repo: Repository) async {
        let key = repo.days.last.map { "\($0.day)|\($0.totalSleepMin ?? -1)|\($0.steps ?? -1)|\(repo.days.count)" }
        guard key != nightsKey else { return }
        nightsKey = key
        questDays = repo.days.suffix(80).compactMap { d in
            guard let date = NoopMetricSheet.dayDate(d.day) else { return nil }
            return WeeklyQuests.Day(date: Self.cal.startOfDay(for: date), strain: d.strain, steps: d.steps)
        }
        nights = Self.nights(await repo.allSleepSessions(days: 80), days: repo.days.suffix(80))
    }

    /// Sleep blocks as the nights a quest or a premium look counts.
    static func nights(_ blocks: [CachedSleepSession], days: some Sequence<DailyMetric>) -> [WeeklyQuests.Night] {
        var asleepByDay: [String: Double] = [:]
        for d in days { if let m = d.totalSleepMin { asleepByDay[d.day] = m } }
        return blocks.compactMap { b in
            let start = b.effectiveStartTs
            guard b.endTs > start else { return nil }
            let end = Date(timeIntervalSince1970: TimeInterval(b.endTs))
            let span = Double(b.endTs - start) / 60
            // The night's own total when the day has one and this is its main block; else the span.
            let total = asleepByDay[NoopMetricSheet.dayFormatter.string(from: end)].map { min($0, span) } ?? span * 0.92
            return WeeklyQuests.Night(onset: Date(timeIntervalSince1970: TimeInterval(start)), asleepMin: span >= 180 ? total : span)
        }
    }

    // MARK: Sources

    /// Sessions a goal counts: everything stored except short detected bouts (a streak is for training
    /// the wearer chose to do), the same rule the Fitness streak and Year in Sport use.
    static func sessions(_ rows: [WorkoutRow], climb: ((WorkoutRow) -> Double)?) -> [PeriodGoal.Session] {
        let now = Int(Date().timeIntervalSince1970)
        return rows.compactMap { r in
            let duration = r.durationS ?? Double(r.endTs - r.startTs)
            guard r.startTs <= now, duration > 0,
                  WorkoutSource.classify(r.source) != .detected || duration >= 20 * 60 else { return nil }
            return PeriodGoal.Session(start: Date(timeIntervalSince1970: TimeInterval(r.startTs)), durationS: duration,
                                      distanceM: r.distanceM ?? 0, climbM: climb?(r) ?? 0, sport: sportName(r.sport))
        }
    }

    static func sportName(_ sport: String) -> String {
        CardioModality.of(sport: sport) == .strength ? NoopSportIcon.strength : WorkoutSource.displaySport(sport)
    }

    /// Metres climbed on a session with a route: Strava's own figure, else the barometric profile.
    private func climb(_ r: WorkoutRow, routes: () -> [String: WorkoutRoute]) -> Double {
        if let cached = climbCache[r.startTs] { return cached }
        var m = 0.0
        if r.source == WorkoutSource.stravaSource, let note = r.notes,
           let range = note.range(of: #"\d+ m climbed"#, options: .regularExpression) {
            m = Double(note[range].split(separator: " ").first ?? "") ?? 0
        } else if r.distanceM ?? 0 > 0, let points = RouteStore.loadWithPoints(startTs: r.startTs, sport: r.sport, in: routes())?.points {
            let baro = points.compactMap(\.baroM)
            if baro.count >= 2 { m = ElevationProfile.climb(barometric: baro).gainM }
        }
        climbCache[r.startTs] = m
        return m
    }

    /// Mornings the body asked for rest: recovery in the red, or the 7-night HRV trend below your normal.
    static func lowRecoveryDays(_ days: [DailyMetric]) -> Set<Date> {
        var out = Set<Date>()
        for d in days {
            if let r = d.recovery, r < 34, let date = NoopMetricSheet.dayDate(d.day) {
                out.insert(Self.cal.startOfDay(for: date))
            }
        }
        if let hrv = NoopHRVReadiness.build(days: days) {
            for n in hrv.nights where NoopHRVReadinessCard.tier(n) == .suppressed {
                out.insert(Self.cal.startOfDay(for: n.date))
            }
        }
        return out
    }
}

// MARK: - Words

/// How goals and the streak are written, here and in notifications.
enum NoopGoalsText {
    static func amount(_ v: Double, _ metric: PeriodGoal.Metric, unit: Bool = true) -> String {
        switch metric {
        case .distance:
            let km = NoopDistance.value(v)
            // Whole kilometres or miles read whole; past a hundred, the decimal is noise.
            let s = km >= 100 || abs(km - km.rounded()) < 0.05 ? String(format: "%.0f", locale: AppLanguage.activeLocale, km) : String(format: "%.1f", locale: AppLanguage.activeLocale, km)
            guard unit else { return s }
            return NoopDistance.miles ? String(localized: "\(s) mi") : String(localized: "\(s) km")
        case .time:
            let m = Int((v / 60).rounded())
            if m < 60 { return unit ? String(localized: "\(m) min") : "\(m)" }
            let h = m / 60, r = m % 60
            // Past ten hours the minutes are noise.
            if h >= 10 { let whole = Int((v / 3600).rounded()); return unit ? String(localized: "\(whole) h") : "\(whole)" }
            return r == 0 ? String(localized: "\(h) h") : String(localized: "\(h) h \(r) min")
        case .climb:
            let s = Int(v.rounded()).formatted()
            return unit ? "\(s) m" : s
        case .sessions:
            let n = Int(v.rounded())
            return unit ? (n == 1 ? String(localized: "1 session") : String(localized: "\(n) sessions")) : "\(n)"
        }
    }

    /// The unit after a bare figure: "km" or "mi", "h", "m", "sessions".
    static func unit(_ v: Double, _ metric: PeriodGoal.Metric) -> String {
        switch metric {
        case .distance: NoopDistance.unit
        case .time: ""
        case .climb: "m"
        case .sessions: Int(v.rounded()) == 1 ? String(localized: "session") : String(localized: "sessions")
        }
    }

    static func metric(_ m: PeriodGoal.Metric) -> String {
        switch m {
        case .distance: "Distance"
        case .time: "Time"
        case .climb: "Climb"
        case .sessions: "Sessions"
        }
    }

    static func period(_ p: PeriodGoal.Period) -> String {
        switch p {
        case .week: "This week"
        case .month: "This month"
        case .year: "This year"
        }
    }

    /// "Run 25 km a week", "Train 16 times a month". The verb and the amount with its period are separate
    /// phrases joined by one format, so each language can order them (German puts the verb last).
    static func title(_ g: PeriodGoal) -> String {
        let verb: String
        switch g.sport {
        case nil: verb = g.metric == .sessions ? String(localized: "goal.verb.train", defaultValue: "Train")
            : g.metric == .climb ? String(localized: "goal.verb.climb", defaultValue: "Climb")
            : String(localized: "goal.verb.move", defaultValue: "Move")
        case "Running": verb = String(localized: "goal.verb.run", defaultValue: "Run")
        case "Cycling": verb = String(localized: "goal.verb.ride", defaultValue: "Ride")
        case "Walking": verb = String(localized: "goal.verb.walk", defaultValue: "Walk")
        case "Swimming": verb = String(localized: "goal.verb.swim", defaultValue: "Swim")
        case "Hiking": verb = String(localized: "goal.verb.hike", defaultValue: "Hike")
        case "Rowing": verb = String(localized: "goal.verb.row", defaultValue: "Row")
        case NoopSportIcon.strength?: verb = String(localized: "goal.verb.lift", defaultValue: "Lift")
        case let s?: verb = s
        }
        let what = g.metric == .sessions
            ? (Int(g.target) == 1 ? String(localized: "once") : String(localized: "\(Int(g.target)) times"))
            : g.metric == .climb && g.sport != nil ? String(localized: "goal.climb", defaultValue: "\(amount(g.target, .climb)) up", comment: "Height climbed, e.g. 500 m up") : amount(g.target, g.metric)
        let per = switch g.period {
        case .week: String(localized: "goal.per.week", defaultValue: "\(what) a week")
        case .month: String(localized: "goal.per.month", defaultValue: "\(what) a month")
        case .year: String(localized: "goal.per.year", defaultValue: "\(what) a year")
        }
        return String(localized: "goal.title", defaultValue: "\(verb) \(per)", comment: "A goal: the verb, then the amount and its period")
    }

    /// The conclusion first: done, ahead, on pace, or what each day needs.
    static func verdict(_ r: NoopGoalsStore.GoalReading) -> (text: String, tone: Tone) {
        let p = r.progress, m = r.goal.metric
        if p.complete {
            let over = p.done - p.target
            return (over >= (m == .sessions ? 1 : p.target * 0.05) ? String(localized: "Done, \(amount(over, m)) over") : String(localized: "Done"), .good)
        }
        let slack = m == .sessions ? 0.5 : p.target * 0.03
        if p.ahead > slack { return (String(localized: "\(amount(p.ahead, m)) ahead of pace"), .good) }
        if p.ahead >= -slack { return (String(localized: "On pace"), .neutral) }
        if p.daysLeft <= 1 { return (String(localized: "\(amount(p.remaining, m)) to go today"), .behind) }
        if m == .sessions {
            let need = Int(p.remaining.rounded(.up))
            return (String(localized: "\(need) more in \(p.daysLeft) days"), .behind)
        }
        return (String(localized: "\(amount(-p.ahead, m)) behind · \(amount(p.perDay, m)) a day"), .behind)
    }

    enum Tone { case good, neutral, behind }

    static func tone(_ t: Tone) -> Color {
        switch t {
        case .good: NoopHTMLColor.green
        case .neutral: NoopHTMLColor.inkSoft
        case .behind: NoopHTMLColor.warm
        }
    }
}
#endif
