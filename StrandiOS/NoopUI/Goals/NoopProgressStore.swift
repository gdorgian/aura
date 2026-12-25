#if os(iOS)
import SwiftUI
import Combine
import Observation
import StrandFitness

/// Settings › Fitness › Medals and trophies. On by default; off hides the medals, trophies and their celebrations
/// on the workout screens and lists, Today, Sleep and the score pages. What was earned is kept and still counts.
enum ProgressMedals {
    static let key = "fitness.showMedals"

    static func shown(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }

    /// What rises next. Medals off: the progression's queue is not read, so no medal, moment or morning shows and
    /// none is marked seen; a chest Goals or Streaks paid still opens.
    static func next(medals: Bool, queue: () -> ProgressShow?, chest: () -> RewardChest?) -> ProgressShow? {
        medals ? queue() : chest().map { .chest($0) }
    }
}

/// The progression state: trophies with their tiers, the wear run, time keys, and the moments not yet shown.
/// It evaluates the engine over the wearer's lifetime data (`Repository.trophySources`) only when the inputs moved
/// (`trophyFingerprint`), saves each new award once with its real date, and pays chests through the goals store
/// (`NoopGoalsStore.award`), so chests, their opening and their backup stay in one place.
///
/// First run with the system: the history is saved quietly, every award and rung already passed is marked seen,
/// and one Welcome chest is given. Nothing a wearer had before is changed or replayed.
@MainActor
@Observable
final class NoopProgressStore {
    static let shared = NoopProgressStore()

    /// Every trophy with inputs, catalogue order.
    private(set) var trophies: [TrophyProgress] = []
    private(set) var sportMedals: [AuraSportMedals.Progress] = []
    private var sportLedger: AuraSportMedals.Ledger?
    @ObservationIgnored private var sportFingerprint: String?
    @ObservationIgnored private var sportChanges = ""
    @ObservationIgnored private var checkedSportGift = false

    /// Sport medals earned and not shown yet.
    var pendingSportMedals: [AuraSportMedals.Progress] { sportLedger?.pending(sportMedals) ?? [] }

    /// What the waiting sport medals do now (`ProgressRules.sportCues`).
    func sportCues(momentWaits: Bool = false, screenFree: Bool = true) -> (banner: [AuraSportMedals.Progress], full: AuraSportMedals.Progress?) {
        ProgressRules.sportCues(pendingSportMedals, tier: { $0.tier }, date: { $0.crossed.last ?? .distantPast },
                                momentWaits: momentWaits, screenFree: screenFree)
    }

    /// The medals have been shown: none of them plays again.
    func acknowledgeSportMedals(_ keys: [String]) {
        guard !replaced(), !keys.isEmpty else { return }
        sportLedger?.acknowledge(keys)
        save()
    }

    /// The trophies were read before but not yet since this launch: a moment may still come, so a sport medal waits.
    var awaitsTrophies: Bool { backfilled && !loaded }

    /// The one daily streak (U-D1): days in a row the band was worn, with freezes and the repair window. Widgets,
    /// the Live Activity, Biscuit and the You page read it. `wearChanges` sends each new value, for Biscuit
    /// (`NoopBiscuit`). nil also while the wearer hides the streak (Settings › Fitness).
    var wear: WearRun.Reading? { goals.wearStreakOn ? wearRun : nil }
    /// The run as counted, hidden or not: what it earned (a coat, a medal, a chest) stays earned.
    private(set) var wearRun: WearRun.Reading? { didSet { wearChanges.send(wear) } }
    let wearChanges = CurrentValueSubject<WearRun.Reading?, Never>(nil)
    private(set) var timeKeys: [ProgressAward] = []
    /// Steps between tiers reached and not yet shown, oldest first: small banners, never a chest
    /// (`ProgressRules.stepBanners`). Shown ones join `seen` in `noop.trophies.v1`.
    private(set) var stepBanners: [ProgressRules.StepBanner] = []
    /// Moments earned and not yet shown, oldest first; one per event (`ProgressRules.moments`).
    private(set) var moments: [ProgressRules.Moment] = []
    /// Award ids held, with the date each was earned.
    private(set) var awarded: [String: Date]
    /// The training streak's best and last count, kept once as a record when the wear streak became the one streak.
    private(set) var trainingBest: Int?
    private(set) var trainingLast: Int?
    /// The trophy the wearer chose to chase; Next up follows it (`TrophyChase`).
    private(set) var pinned: String?
    private(set) var loaded = false
    /// Every day worn, for life (`WearLevel.key`). Only ever added to: it outlives the days the You page reads back.
    private(set) var wornDays: Set<Int>
    var level: WearLevel { WearLevel(days: wornDays.count) }

    private var seen: Set<String>
    private var backfilled: Bool
    /// Rungs reached, by the day; their chest was paid when recorded.
    private var rungs: [Int: Date]
    private var rungsSeen: Set<Int>
    private var welcomeGiven: Bool
    /// The day the engine last ran; what turns up dated well before it is late history, saved quietly.
    private var evaluatedDay: Date?
    /// The wear run at a day well inside the strap's read span, so a run longer than the span keeps counting.
    @ObservationIgnored private(set) var wearSeed: WearRun.Seed?
    /// The days, sessions and bedtimes of the last evaluation, for the hidden stats page (`NoopTrophyStats`); never saved.
    @ObservationIgnored private(set) var sources: TrophySources?

    nonisolated static let trophiesKey = "noop.trophies.v1"
    nonisolated static let progressKey = "noop.progress.v1"

    private let defaults: UserDefaults
    private let goals: NoopGoalsStore
    private let replaced: () -> Bool
    @ObservationIgnored private var fingerprint: String?
    @ObservationIgnored private var refreshing = false
    /// The days older than the You page reads back have been counted once (`fillWornDays`).
    @ObservationIgnored private var wornFilled: Bool
    @ObservationIgnored private var fillingWorn = false
    /// A refresh asked for while one ran: run once that one ends, so nothing that moved meanwhile is missed.
    @ObservationIgnored private var askedAgain = false
    /// What the wearer logs by hand, kept until `trophyFingerprint().log` moves.
    @ObservationIgnored private var logCache: (key: String, value: Repository.TrophyLogSources)?

    struct StoredTrophies: Codable, Equatable {
        var v = 1
        /// Award id to the time it was earned.
        var awarded: [String: Date] = [:]
        var seen: [String] = []
        var backfilled = false
        var sports: AuraSportMedals.Ledger?
    }

    struct StoredProgress: Codable, Equatable {
        var v = 1
        /// Rung to the day it was reached.
        var rungs: [Int: Date] = [:]
        var rungsSeen: [Int] = []
        var welcomeGiven = false
        var evaluatedDay: Date?
        var trainingBest: Int?
        var trainingLast: Int?
        var pinned: String?
        var wearSeed: WearRun.Seed?
        /// Sorted, as 20261225.
        var wornDays: [Int]?
        var wornFilled: Bool?
    }

    /// `replaced` says the record on disk is newer than this store; a test passes its own.
    init(defaults: UserDefaults = .standard, goals: NoopGoalsStore? = nil, replaced: (() -> Bool)? = nil) {
        self.defaults = defaults
        self.goals = goals ?? .shared
        self.replaced = replaced ?? { defaults === UserDefaults.standard && LiveStoreReplacement.landed }
        let t = defaults.data(forKey: Self.trophiesKey).flatMap { try? JSONDecoder().decode(StoredTrophies.self, from: $0) }
            ?? StoredTrophies()
        let p = defaults.data(forKey: Self.progressKey).flatMap { try? JSONDecoder().decode(StoredProgress.self, from: $0) }
            ?? StoredProgress()
        sportLedger = t.sports
        sportMedals = t.sports?.owned([]) ?? []
        awarded = t.awarded; seen = Set(t.seen); backfilled = t.backfilled
        rungs = p.rungs; rungsSeen = Set(p.rungsSeen); welcomeGiven = p.welcomeGiven; evaluatedDay = p.evaluatedDay
        trainingBest = p.trainingBest; trainingLast = p.trainingLast; pinned = p.pinned; wearSeed = p.wearSeed
        wornDays = Set(p.wornDays ?? []); wornFilled = p.wornFilled ?? false
        moments = unseenMoments()
    }

    // MARK: The streak

    var streakDays: Int { wear?.current ?? 0 }

    /// Today already has its worn day.
    var wornToday: Bool { WearDays.shared.shown?.week.contains { $0.isToday && $0.state == .worn } ?? false }

    /// The run ends tonight unless the band goes on: a run to lose, today not worn, no repair open, not paused.
    var streakAtRisk: Bool {
        guard let wear, wear.current > 0, wear.repair == nil else { return false }
        return !wornToday && goals.activePause == nil
    }

    /// The at-risk state (U13a) from 18:00: the share of today's ring still to wear, 1 at 18:00 down to 0 at midnight,
    /// stepping on the hour. Nil when the run is safe, or when the last sync is over 2 h old (the band may be on).
    func atRiskShare(now: Date = Date()) -> Double? {
        let hour = Calendar.current.component(.hour, from: now)
        guard streakAtRisk, hour >= Self.atRiskHour, let synced = WearDays.shared.syncedThrough,
              now.timeIntervalSince(synced) < 2 * 3_600 else { return nil }
        return Double(24 - hour) / Double(24 - Self.atRiskHour)
    }

    static let atRiskHour = 18

    /// Wear still needed today for a worn day.
    var wearLeftToday: TimeInterval { max(0, WearDayStreak.wornSeconds - Double(WearDays.shared.todaySeconds)) }

    /// The next rung that pays a chest not yet paid, and the days to it.
    var nextChest: (rung: Int, days: Int)? {
        guard let wear else { return nil }
        var r = ProgressRules.nextRung(after: wear.current)
        for _ in 0..<40 {
            if ProgressRules.chest(forRung: r) != nil, rungs[r] == nil { return (r, r - wear.current) }
            r = ProgressRules.nextRung(after: r)
        }
        return nil
    }

    /// The rung reached today, if one was.
    func rungReached(on day: Date) -> Int? {
        guard goals.wearStreakOn else { return nil }
        let cal = NoopGoalsStore.cal
        return rungs.filter { cal.isDate($0.value, inSameDayAs: day) }.keys.max()
    }

    /// The Always On trophy as it stands.
    var alwaysOn: TrophyProgress? { trophies.first { $0.trophy.id == TrophyCatalog.alwaysOn.id } }

    /// Shows or hides the wear streak. Nothing is deleted either way.
    func setWearStreak(_ on: Bool) {
        goals.setWearStreak(on)
        let unseen = unseenMoments()
        if moments != unseen { moments = unseen }
        wearChanges.send(wear)
    }

    // MARK: Reading

    /// Sport credit also works on iPhone alone. Lifetime awards still wait for a wear reading, and are read first: a
    /// workout that lands both a trophy tier and a sport medal has its trophy moment in place when the medal turns up.
    func refresh(repo: Repository, now: Date = Date(), changes: String? = nil) async {
        guard repo.loaded else { return }
        if let changes { sportChanges = changes }
        guard !refreshing else { askedAgain = true; return }
        refreshing = true
        if WearDays.shared.shown != nil { await evaluate(repo: repo, now: now) }
        await refreshSports(repo: repo, now: now)
        if defaults === UserDefaults.standard, !replaced() { await AuraPremium.shared.refresh(repo: repo, now: now) }
        refreshing = false
        if !wornFilled, !fillingWorn, WearDays.shared.shown != nil { Task(priority: .utility) { await fillWornDays(repo: repo, now: now) } }
        if askedAgain {
            askedAgain = false
            await refresh(repo: repo)
        }
    }

    private func refreshSports(repo: Repository, now: Date) async {
        let today = Repository.localDayKey(now)
        let token = "\(NoopWorkoutList.seq(repo))|\(today)|\(sportChanges)"
        guard token != sportFingerprint, !replaced(), let store = await repo.storeHandle(),
              let logs = try? await store.logEntries(deviceId: LogBook.deviceId, items: Set(AuraSportMedals.logItems.keys),
                                                     from: "2000-01-01", to: today),
              let zones = try? await store.timeZoneHistory() else { return }
        let cutoff = Int(now.timeIntervalSince1970)
        let rows = await NoopWorkoutList.rows(repo)
        let workouts = rows.compactMap { AuraSportMedals.Workout($0, through: cutoff) }
        let cal = Calendar(identifier: .gregorian)
        let fallback = sportLedger?.fallbackZone.flatMap(TimeZone.init(identifier:)) ?? cal.timeZone
        let live = await Task.detached(priority: .utility) {
            AuraSportMedals.evidence(workouts, logs: logs, zones: zones, fallback: fallback, calendar: cal, now: now)
        }.value
        guard !replaced(), token == "\(NoopWorkoutList.seq(repo))|\(today)|\(sportChanges)" else { return }
        var ledger = sportLedger ?? AuraSportMedals.Ledger()
        ledger.fallbackZone = fallback.identifier
        ledger.record(live, now: now, calendar: cal)
        let owned = ledger.owned(live)
        if sportMedals != owned { sportMedals = owned }
        if ledger != sportLedger {
            sportLedger = ledger
            save()
        }
        // Repeat this check on launch, so an interruption between writing the medal and the gift is harmless.
        if !checkedSportGift, defaults === UserDefaults.standard,
           let first = owned.filter({ $0.tier >= 2 }).min(by: { $0.crossed[1] < $1.crossed[1] }) {
            AuraRoomStore.shared.grantFirstBackground(privateSource: first.sport.isPrivate)
            checkedSportGift = true
        }
        sportFingerprint = token
    }

    private func evaluate(repo: Repository, now: Date) async {
        let print = await repo.trophyFingerprint(now: now)
        guard print.all != fingerprint else { return }
        await goals.refresh(repo: repo, now: now)
        let cal = NoopGoalsStore.cal
        let wear = WearRun.reading(WearDays.shared.history, freezes: goals.freezeBank, paused: pausedDays(cal), seed: wearSeed,
                                   seedBefore: Self.seedBefore(now, cal), calendar: cal)
        let log: Repository.TrophyLogSources
        if let cached = logCache, cached.key == print.log {
            log = cached.value
        } else {
            log = await repo.trophyLogSources(now: now)
            logCache = (print.log, log)
        }
        let sources = await repo.trophySources(wearBest: wear.bestSteps, wearComeback: wear.comebackSteps, log: log, calendar: cal,
                                               now: now)
        var habits = TrophySources()
        habits.days = sources.days
        habits.sessions = sources.sessions
        habits.sleepOnsets = sources.sleepOnsets
        self.sources = habits
        let dataDays = sources.days.filter { $0.recovery != nil || $0.strain != nil || $0.sleepMin != nil }.map(\.date)
        let (progress, keys) = await Task.detached(priority: .utility) {
            (TrophyEngine.evaluate(sources.events(calendar: cal), calendar: cal), TimeKeys.reached(dataDays, calendar: cal))
        }.value
        let before = wearRun
        let edge = cal.date(byAdding: .day, value: 1 - WearDays.historyDays, to: cal.startOfDay(for: now))
        noteWorn(WearLevel.worn(in: WearDays.shared.history, edge: edge))
        settle(trophies: progress, wear: wear, timeKeys: keys, training: goals.streaksOn ? goals.streak : nil, now: now)
        fingerprint = print.all
        // The streak widgets read the run: a new one reaches them now, not at the next publish.
        if before != wear { NoopCompanionPublish.publish(trainedToday: false) }
    }

    /// Days worn, added for life; the caller saves.
    func noteWorn(_ days: Set<Int>) {
        if !days.isSubset(of: wornDays) { wornDays.formUnion(days) }
    }

    /// Once per wearer, and again after a merge brought another phone's data: counts the worn days older than
    /// `WearDays` reads back, ten years of them, a few weeks at a time. One that is cut short starts again next time.
    private func fillWornDays(repo: Repository, now: Date) async {
        fillingWorn = true
        defer { fillingWorn = false }
        let cal = NoopGoalsStore.cal, today = cal.startOfDay(for: now)
        // The oldest day `WearDays` reads is read here too: only here is the day before it known.
        let days = ((WearDays.historyDays - 1)..<3_650).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
        var coverage: [Date: Double] = [:]
        for start in stride(from: 0, to: days.count, by: 60) {
            let part = Array(days[start..<min(start + 60, days.count)])
            let windows = part.map { day in
                let end = cal.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
                return Int(day.timeIntervalSince1970)...(Int(end.timeIntervalSince1970) - 1)
            }
            guard let read = await repo.heartSeconds(in: windows), !replaced() else { return }
            for (day, seconds) in zip(part, read.seconds) where seconds > 0 { coverage[day] = Double(seconds) }
        }
        if let last = days.last {
            let history = WearDayStreak.reading(coverage: coverage, syncedThrough: now, today: last, calendar: cal).history
            noteWorn(WearLevel.worn(in: history, edge: nil))
        }
        wornFilled = true
        save()
    }

    /// Where the next seed is taken: a month back, well inside the strap's read span (`WearDays.historyDays`).
    nonisolated static func seedBefore(_ now: Date, _ cal: Calendar) -> Date {
        cal.date(byAdding: .day, value: -30, to: cal.startOfDay(for: now)) ?? now
    }

    private func pausedDays(_ cal: Calendar) -> Set<Date> {
        var out = Set<Date>()
        for p in goals.pauses {
            var d = cal.startOfDay(for: p.start)
            while d <= p.end {
                out.insert(d)
                guard let next = cal.date(byAdding: .day, value: 1, to: d) else { break }
                d = next
            }
        }
        return out
    }

    /// Saves what the engine found. The first time, everything is saved as seen with one Welcome chest; after
    /// that, each new award and rung is saved once and its moment pays its chest. One that turns up dated well
    /// before the last run (`ProgressRules.isNews`) is late history: saved as seen, with no moment and no chest.
    func settle(trophies: [TrophyProgress], wear: WearRun.Reading?, timeKeys: [ProgressAward],
                training: ActivityStreak.Reading?, now: Date = Date()) {
        if self.trophies != trophies { self.trophies = trophies }
        if wearRun != wear { wearRun = wear }
        if self.timeKeys != timeKeys { self.timeKeys = timeKeys }
        if !loaded { loaded = true }
        guard !replaced() else { return }
        if let seed = wear?.seed { wearSeed = seed }
        if let wear { goals.noteFreezesSpent(goals.freezeBank.count - wear.freezesLeft) }
        let cal = NoopGoalsStore.cal
        // The day of the run before this one, read before it is moved on below.
        let lastEvaluated = evaluatedDay
        let found = trophies.flatMap(\.awards) + timeKeys
        let fresh = found.filter { awarded[$0.id] == nil }
        let reached = (wear?.rungsReached ?? []).filter { rungs[$0.rung] == nil }
        // The training streak is closed (12.3.0): a record of its best, kept up while an older opt-in still counts it.
        if let training {
            trainingBest = max(trainingBest ?? 0, training.longest)
            trainingLast = training.current
        }

        if !backfilled {
            let b = ProgressRules.backfill(awards: fresh, wear: wear)
            for a in b.awards { awarded[a.id] = a.date; seen.insert(a.id) }
            for r in reached { rungs[r.rung] = r.date }
            rungsSeen.formUnion(b.rungsSeen)
            backfilled = true
            if !welcomeGiven {
                goals.award(id: ProgressRules.welcomeChestId, tier: ProgressRules.welcomeTier, reason: "Welcome to Aura's trophies")
                welcomeGiven = true
            }
        } else {
            let news = fresh.filter { ProgressRules.isNews($0.date, lastEvaluated: evaluatedDay, calendar: cal) }
            let newRungs = reached.filter { ProgressRules.isNews($0.date, lastEvaluated: evaluatedDay, calendar: cal) }
            for a in fresh {
                awarded[a.id] = a.date
                if !news.contains(a) { seen.insert(a.id) }
            }
            for r in reached {
                rungs[r.rung] = r.date
                if !newRungs.contains(r) { rungsSeen.insert(r.rung) }
            }
            for m in ProgressRules.moments(awards: news, rungs: newRungs) {
                guard let chest = m.chest else { continue }
                goals.award(id: chest.id, tier: chest.tier, reason: Self.reason(m))
            }
            // Reached while the streak is hidden: kept, and never played later.
            if !goals.wearStreakOn {
                for r in newRungs {
                    rungsSeen.insert(r.rung)
                    if let tier = ProgressRules.alwaysOnTier(forRung: r.rung) { seen.insert(TrophyCatalog.alwaysOn.awardId(tier: tier)) }
                }
            }
            // History's steps came in with the backfill above, so only a run after it shows any.
            let steps = ProgressRules.stepBanners(trophies.flatMap(\.steps), awards: found, seen: seen,
                                                  lastEvaluated: lastEvaluated, calendar: cal)
            let pending = stepBanners + steps.filter { s in !stepBanners.contains { $0.id == s.id } }
            if stepBanners != pending { stepBanners = pending }
        }
        evaluatedDay = cal.startOfDay(for: now)
        let unseen = unseenMoments()
        if moments != unseen { moments = unseen }
        save()
    }

    /// The moment has been shown: none of it plays again.
    func markSeen(_ moment: ProgressRules.Moment) {
        guard !replaced() else { return }
        seen.formUnion(moment.awards)
        if let r = moment.rung { rungsSeen.insert(r) }
        let unseen = unseenMoments()
        if moments != unseen { moments = unseen }
        save()
    }

    /// Step banners shown (or folded into the morning): they never show again.
    func markStepsSeen(_ ids: [String]) {
        guard !replaced(), !ids.isEmpty else { return }
        seen.formUnion(ids)
        let left = stepBanners.filter { !ids.contains($0.id) }
        if stepBanners != left { stepBanners = left }
        save()
    }

    /// Chases this trophy, or none (nil); the pick never changes what is earned.
    func pin(_ id: String?) {
        guard pinned != id, !replaced() else { return }
        pinned = id
        save()
    }

    private func unseenMoments() -> [ProgressRules.Moment] {
        let awards = awarded.filter { !seen.contains($0.key) }.map { ProgressAward(id: $0.key, date: $0.value) }
        let reached = rungs.filter { !rungsSeen.contains($0.key) }.map { ProgressRules.RungReached(rung: $0.key, date: $0.value) }
            .sorted { $0.rung < $1.rung }
        return ProgressRules.moments(awards: awards, rungs: reached).filter { goals.wearStreakOn || $0.rung == nil }
    }

    /// What a chest was for, in the app's language. A streak or trophy chest is read from its id, since its saved
    /// reason is English; other chests show their saved reason through the catalog.
    static func reasonText(_ c: RewardChest) -> String {
        if c.id.hasPrefix("sr-"), let r = Int(c.id.dropFirst(3)) { return String(localized: "A \(r)-day streak") }
        if c.id.hasPrefix("tr-"), let (t, tier) = ProgressRules.trophyTier(String(c.id.dropFirst(3))) {
            return NoopTrophyLook.name(t, tier: tier)
        }
        return c.reason.noopLocalized
    }

    /// What a chest was for, in English, saved with the chest.
    static func reason(_ m: ProgressRules.Moment) -> String {
        if let r = m.rung { return "A \(r)-day streak" }
        guard let id = m.chest.map({ String($0.id.dropFirst("tr-".count)) }), let (t, tier) = ProgressRules.trophyTier(id) else {
            return "A new trophy"
        }
        if let season = SeasonMedal.parse(t.id) { return "\(t.name) \(String(season.year))" }
        return t.isTiered ? "\(t.name) \(Trophy.tierNames[tier - 1])" : t.name
    }

    private func save() {
        let t = StoredTrophies(awarded: awarded, seen: seen.sorted(), backfilled: backfilled, sports: sportLedger)
        let p = StoredProgress(rungs: rungs, rungsSeen: rungsSeen.sorted(), welcomeGiven: welcomeGiven,
                               evaluatedDay: evaluatedDay, trainingBest: trainingBest, trainingLast: trainingLast, pinned: pinned,
                               wearSeed: wearSeed, wornDays: wornDays.sorted(), wornFilled: wornFilled)
        // Sorted keys, so the same record always writes the same bytes and an unchanged one is not written again.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        if let data = try? encoder.encode(t) { defaults.setIfChanged(data, forKey: Self.trophiesKey) }
        if let data = try? encoder.encode(p) { defaults.setIfChanged(data, forKey: Self.progressKey) }
    }

    // MARK: Days opened

    /// The days Aura was opened, for the hidden stats page (§9.6): bookkeeping that no view observes and no backup
    /// carries. The last 400 days are kept.
    nonisolated static let openedKey = "noop.progress.opened"
    /// The day already noted this launch, so later calls that day read nothing.
    private static var notedDay: Double?

    static func noteOpened(now: Date = Date()) {
        let today = NoopGoalsStore.cal.startOfDay(for: now).timeIntervalSince1970
        guard notedDay != today else { return }
        notedDay = today
        let store = UserDefaults.bookkeeping(moving: [openedKey])
        var days = store.array(forKey: openedKey) as? [Double] ?? []
        guard days.last != today else { return }
        days.append(today)
        store.set(Array(days.suffix(400)), forKey: openedKey)
    }

    static var openedDays: [Date] {
        (UserDefaults.bookkeeping(moving: [openedKey]).array(forKey: openedKey) as? [Double] ?? []).map(Date.init(timeIntervalSince1970:))
    }

    // MARK: Merging a backup

    /// Both sides' awards (the earlier date wins), seen marks and the first-run flag: a tier earned on either
    /// phone stays, and nothing seen on either plays again.
    nonisolated static func mergedTrophies(phone: Data?, backup: Data) -> Data? {
        let decoder = JSONDecoder()
        guard let theirs = try? decoder.decode(StoredTrophies.self, from: backup) else { return phone }
        guard let phone, let ours = try? decoder.decode(StoredTrophies.self, from: phone) else { return backup }
        let m = StoredTrophies(awarded: ours.awarded.merging(theirs.awarded) { min($0, $1) },
                               seen: Array(Set(ours.seen + theirs.seen)).sorted(),
                               backfilled: ours.backfilled || theirs.backfilled,
                               sports: AuraSportMedals.Ledger.merge(ours.sports, theirs.sports))
        return try? JSONEncoder().encode(m)
    }

    /// Both sides' rungs (the earlier day wins) and seen marks; the Welcome chest counts as given if either gave
    /// it; the training record keeps the higher best; this phone's pinned trophy wins over the backup's; the wear seed is
    /// the newer one. Worn days are joined, and the older ones counted again over the data the merge brought.
    nonisolated static func mergedProgress(phone: Data?, backup: Data) -> Data? {
        let decoder = JSONDecoder()
        guard let theirs = try? decoder.decode(StoredProgress.self, from: backup) else { return phone }
        guard let phone, let ours = try? decoder.decode(StoredProgress.self, from: phone) else { return backup }
        let keepTheirs = (theirs.trainingBest ?? -1) > (ours.trainingBest ?? -1)
        let m = StoredProgress(rungs: ours.rungs.merging(theirs.rungs) { min($0, $1) },
                               rungsSeen: Array(Set(ours.rungsSeen + theirs.rungsSeen)).sorted(),
                               welcomeGiven: ours.welcomeGiven || theirs.welcomeGiven,
                               evaluatedDay: [ours.evaluatedDay, theirs.evaluatedDay].compactMap { $0 }.max(),
                               trainingBest: keepTheirs ? theirs.trainingBest : ours.trainingBest,
                               trainingLast: keepTheirs ? theirs.trainingLast : ours.trainingLast,
                               pinned: ours.pinned ?? theirs.pinned,
                               wearSeed: [ours.wearSeed, theirs.wearSeed].compactMap { $0 }.max { $0.day < $1.day },
                               wornDays: Set(ours.wornDays ?? []).union(theirs.wornDays ?? []).sorted())
        return try? JSONEncoder().encode(m)
    }
}

/// Keeps the progression read: once the day has loaded, after every refresh of the data and every new wear
/// reading, while Aura is in front. A burst of changes waits out a short beat and runs once (the task restarts
/// on each change). A sync that brought nothing new moves neither key, so it costs nothing here.
private struct NoopProgressUpkeep: ViewModifier {
    let repo: Repository
    let navigation: NoopNavigation?
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        let changes = "\(navigation?.workoutRevision ?? 0)-\(navigation?.logRevision ?? 0)-\(navigation?.journalRevision ?? 0)"
        content.task(id: "\(repo.loaded)-\(repo.refreshSeq)-\(WearDays.shared.revision)-\(scenePhase == .active)-\(changes)") {
            guard repo.loaded, scenePhase == .active else { return }
            NoopProgressStore.noteOpened()
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await NoopProgressStore.shared.refresh(repo: repo, changes: changes)
        }
    }
}

extension View {
    func noopProgressUpkeep(repo: Repository, navigation: NoopNavigation? = nil) -> some View {
        modifier(NoopProgressUpkeep(repo: repo, navigation: navigation))
    }
}
#endif
