#if os(iOS)
import Foundation
import WhoopProtocol
import WhoopStore
import StrandAnalytics
import StrandFitness

/// The wearer's lifetime data for the progression engine (`TrophySources`), read from what Aura already keeps:
/// the daily rows and nights in memory, the shared session list, the lift log, logs, weigh-ins and Health's
/// VO₂ max. Aggregates are counts and sums, never heart-rate reads: a session's zone minutes are worked out once,
/// off the sync path (`TrophySessionSummaries`). `trophyFingerprint` says when any of it may have changed, so a
/// sync that brought nothing new costs one small query, and one that brought only strap data re-reads none of what
/// the wearer logs by hand.
extension Repository {

    /// `all` moves when a refresh, a lift or manual session, a log today, a ranked effort, gear, a goal, the wear
    /// reading, a freeze or pause (they change the wear run) or the day moves; equal values mean the sources are
    /// unchanged. `log` moves only with what the
    /// wearer records (lifts, logs) or the day, so a strap sync re-reads none of those.
    func trophyFingerprint(now: Date = Date()) async -> (all: String, log: String) {
        let today = Self.localDayKey(now)
        let logsToday = await logEntries(day: today).count
        let log = "\(NoopWorkoutList.liftGeneration)|\(today)|\(logsToday)"
        let wear = WearDays.shared.shown == nil ? "-" : String(WearDays.shared.revision)
        let goals = NoopGoalsStore.shared
        let held = "\(goals.freezeBank.count)/" + goals.pauses.map { "\(Int($0.start.timeIntervalSince1970))-\(Int($0.end.timeIntervalSince1970))" }
            .joined(separator: ",")
        let all = [log, String(NoopWorkoutList.seq(self)), String(NoopBestEffortsStore.shared.ranked.count),
                   String(NoopGearStore.shared.gear.count), String(goals.goals.count), wear, held,
                   String(TrophySessionSummaries.generation),
                   TrophyWater.token(self), String(TrophyHistoryLog.generation)].joined(separator: "|")
        return (all, log)
    }

    /// What the wearer records by hand: logs, journal days, Tally reps and the lift log. Read again only when
    /// `trophyFingerprint().log` moves.
    struct TrophyLogSources: Sendable {
        var logDays: [Date] = []
        var tallyReps: [TrophyEvent] = []
        var liftVolumes: [TrophyEvent] = []
        var strengthSets: [FitnessStrengthSet] = []
        var routineSessions: [TrophyEvent] = []
        var liftRecords: [TrophyEvent] = []
        /// Each whole day of every Sober clean stretch (Clear Run).
        var soberDays: [TrophyEvent] = []
    }

    func trophyLogSources(now: Date = Date()) async -> TrophyLogSources {
        var s = TrophyLogSources()
        let logRows = await logEntries(from: "2000-01-01", to: Self.localDayKey(now))
        s.logDays = (logRows.map(\.day) + (await journalEntries()).map(\.day)).compactMap(Self.dayKeyDate)
        s.tallyReps = await NoopTallyData.reps(repo: self).compactMap { r in
            Tally.exercise(itemID: Tally.prefix + r.key)?.seconds == false
                ? TrophyEvent(date: r.ts.map { Date(timeIntervalSince1970: TimeInterval($0)) } ?? r.day, amount: Double(r.amount))
                : nil
        }
        let sober = await soberLog()
        s.soberDays = SoberMath.dailyMarks(DetoxLog.stretches(entries: sober.entries, foods: sober.foods, now: Int(now.timeIntervalSince1970)))
            .map { TrophyEvent(date: $0.date, amount: Double($0.days)) }
        guard let store = await storeHandle() else { return s }
        let sessions = ((try? await store.liftSessions(deviceId: deviceId, fromTs: 0, toTs: Int(now.timeIntervalSince1970))) ?? [])
            .filter { $0.endTs != nil }
        let sets = (try? await store.liftSets(sessionIds: sessions.map(\.id))) ?? [:]
        let lifted = await Task.detached(priority: .utility) { Self.liftSources(sessions, sets: sets) }.value
        s.liftVolumes = lifted.volumes
        s.strengthSets = lifted.sets
        s.routineSessions = lifted.routines
        s.liftRecords = lifted.records
        return s
    }

    /// Every source, adapted. `wearBest` and `wearComeback` come from the wear run, which the caller reads with its
    /// freezes; `log` from `trophyLogSources`.
    func trophySources(wearBest: [TrophyEvent], wearComeback: [TrophyEvent], log: TrophyLogSources, calendar cal: Calendar,
                       now: Date = Date()) async -> TrophySources {
        var s = TrophySources()
        s.days = days.compactMap { d in
            Self.dayKeyDate(d.day).map { TrophySources.Day(date: $0, recovery: d.recovery, strain: d.strain, sleepMin: d.totalSleepMin) }
        }
        // One main sleep per wake day: the longest.
        var mainSleep: [Date: CachedSleepSession] = [:]
        for n in sleeps where (n.endTs - n.startTs) > (mainSleep[Self.wakeDay(n)].map { $0.endTs - $0.startTs } ?? 0) {
            mainSleep[Self.wakeDay(n)] = n
        }
        s.sleepOnsets = mainSleep.values.map { Date(timeIntervalSince1970: TimeInterval($0.effectiveStartTs)) }

        let rows = await NoopWorkoutList.rows(self)
        s.sessions = rows.map { r in
            TrophySources.Session(start: Date(timeIntervalSince1970: TimeInterval(r.startTs)),
                                  durationS: r.durationS ?? Double(r.endTs - r.startTs), sport: r.sport,
                                  kind: Self.trophyKind(r.sport), distanceM: r.distanceM)
        }
        s.zoneMinutes = rows.compactMap { r in
            TrophySessionSummaries.zones[RouteStore.key(startTs: r.startTs, sport: r.sport)].flatMap {
                TrophySources.ZoneMinutes(date: Date(timeIntervalSince1970: TimeInterval(r.startTs)), zones: $0)
            }
        }
        let summaries = RouteTrophyStore.load()
        s.routes = rows.compactMap { r in
            summaries[RouteStore.key(startTs: r.startTs, sport: r.sport)].map {
                TrophySources.RouteSummary(date: Date(timeIntervalSince1970: TimeInterval(r.startTs)),
                                           climbM: Self.stravaClimb(r) ?? $0.climbM, squares: $0.squares)
            }
        }
        TrophySessionSummaries.fill(rows, routed: summaries, repo: self)
        s.waterDays = await TrophyWater.hitDays(self, now: now)
        // Today's 5K prediction is made from the best efforts as they are read; one a day is kept for Faster.
        if NoopBestEffortsStore.shared.loaded, let fiveK = NoopRacePredictionsData.rows(NoopBestEffortsStore.shared).first?.prediction.seconds {
            TrophyHistoryLog.record { TrophyHistory.daily(&$0.race5k, fiveK.rounded(), at: now, calendar: cal) }
        }
        s.history = TrophyHistoryLog.load()
        s.wearBest = wearBest
        s.wearComeback = wearComeback

        s.logDays = log.logDays
        s.tallyReps = log.tallyReps
        s.liftVolumes = log.liftVolumes
        s.strengthSets = log.strengthSets
        s.routineSessions = log.routineSessions
        s.soberDays = log.soberDays

        let store = await storeHandle()
        var weights: [BodyMeasurementRow] = []
        if let store { weights = ((try? await store.bodyMeasurements(deviceId: deviceId)) ?? []).filter { $0.kind == .weight } }
        let apple = await appleDailyRows()
        let healthWeights = apple.compactMap { a in a.weightKg.flatMap { w in Self.dayKeyDate(a.day).map { ($0, w) } } }
        let allWeights = weights.map { (Date(timeIntervalSince1970: TimeInterval($0.ts)), $0.value) } + healthWeights
        s.weighIns = allWeights.map(\.0)
        s.bodyMassKg = allWeights.max { $0.0 < $1.0 }?.1
        s.vo2Max = apple.compactMap { a in a.vo2max.flatMap { v in Self.dayKeyDate(a.day).map { TrophyEvent(date: $0, amount: v) } } }

        s.records = log.liftRecords + Self.effortRecords(NoopBestEffortsStore.shared.ranked)
        s.goalsMet = Self.goalsMet(NoopGoalsStore.shared, now: now, calendar: cal)
        s.gearPassed = Self.gearPassed(rows, gear: NoopGearStore.shared)
        return s
    }

    /// One session's zones, zone 1 first: a WHOOP export's shares, else its own heart rate; nil when it has neither.
    func trophyZoneMinutes(_ r: WorkoutRow, zoneSet: HRZoneSet) async -> [Double]? {
        let seconds = r.durationS ?? Double(r.endTs - r.startTs)
        let date = Date(timeIntervalSince1970: TimeInterval(r.startTs))
        if let z = TrophySources.ZoneMinutes(date: date, zonesJSON: r.zonesJSON, durationS: seconds) {
            return [0, z.easy, 0, z.hard, 0]
        }
        guard r.endTs > r.startTs else { return nil }
        let ids = Self.workoutHrReadIds(source: r.source, activeStrapId: deviceId, importedIds: importedReadIds)
        let samples = (await hrSamples(deviceIds: ids, from: r.startTs, to: r.endTs)).map { ($0.ts, $0.bpm) }
        guard !samples.isEmpty else { return nil }
        // The zones are counted off the main thread.
        let minutes = await Task.detached(priority: .background) {
            HRZones.timeInZone(samples.map { HRSample(ts: $0.0, bpm: $0.1) }, zoneSet: zoneSet).seconds.map { $0 / 60 }
        }.value
        return minutes.contains { $0 > 0 } ? minutes : nil
    }

    /// Strava's own climb figure, carried in a Strava session's note.
    nonisolated static func stravaClimb(_ r: WorkoutRow) -> Double? {
        guard r.source == WorkoutSource.stravaSource, let note = r.notes,
              let range = note.range(of: #"\d+ m climbed"#, options: .regularExpression) else { return nil }
        return Double(note[range].split(separator: " ").first ?? "")
    }

    nonisolated static func trophyKind(_ sport: String) -> TrophySources.Session.Kind {
        if CardioModality.of(sport: sport) == .strength { return .strength }
        switch NoopFitnessModel.kind(sport) {
        case .running: return .run
        case .walking, .hiking: return .walk
        case .cycling: return .ride
        case .swimming: return .swim
        default: return .other
        }
    }

    /// Volume per session, working sets with their muscles (the standards, Whole Body), routine runs and per-set
    /// records, from the lift log.
    nonisolated static func liftSources(_ sessions: [LiftSessionRow], sets: [String: [LiftSetRow]])
        -> (volumes: [TrophyEvent], sets: [FitnessStrengthSet], routines: [TrophyEvent], records: [TrophyEvent]) {
        var volumes: [TrophyEvent] = [], strength: [FitnessStrengthSet] = [], routines: [TrophyEvent] = []
        var history: [String: [LiftHistorySet]] = [:]
        for session in sessions.sorted(by: { $0.startTs < $1.startTs }) {
            let start = Date(timeIntervalSince1970: TimeInterval(session.startTs))
            let list = (sets[session.id] ?? []).sorted { $0.ord < $1.ord }
            let kg = list.compactMap(\.volumeKg).reduce(0, +)
            if kg > 0 { volumes.append(TrophyEvent(date: start, amount: kg)) }
            if let program = session.programId { routines.append(TrophyEvent(date: start, group: program)) }
            for set in list where !set.isWarmup && LiftMetrics.isPerformed(reps: set.reps) {
                strength.append(FitnessStrengthSet(date: start, exerciseId: set.exercise, primaryMuscleId: set.primaryMuscle?.rawValue,
                                                   secondaryMuscleIds: set.secondaryMuscles.map(\.rawValue),
                                                   weightKg: set.weightKg, reps: set.reps))
                history[set.exercise, default: []].append(LiftHistorySet(set: set, sessionStartTs: session.startTs))
            }
        }
        let records = history.values.flatMap { LiftRecords.events(in: $0, fromTs: 0, toTs: Int.max) }.map {
            TrophyEvent(date: Date(timeIntervalSince1970: TimeInterval($0.sessionStartTs)), group: $0.set.sessionId)
        }
        return (volumes, strength, routines, records)
    }

    /// Each run or ride effort that beat every earlier one at its distance; the first effort beats nothing.
    static func effortRecords(_ ranked: [String: [NoopBestEffortsStore.Entry]]) -> [TrophyEvent] {
        ranked.values.flatMap { entries -> [TrophyEvent] in
            var best: Double?
            return entries.sorted { $0.sessionStart < $1.sessionStart }.compactMap { e in
                defer { best = min(best ?? .infinity, e.seconds) }
                guard let held = best, e.seconds < held else { return nil }
                return TrophyEvent(date: e.date, group: "effort-\(e.sessionStart)")
            }
        }
    }

    /// The end of every finished goal period, since the goal was set, that met its target.
    static func goalsMet(_ goals: NoopGoalsStore, now: Date, calendar cal: Calendar) -> [Date] {
        guard goals.goalsOn else { return [] }
        let unit: [PeriodGoal.Period: Calendar.Component] = [.week: .weekOfYear, .month: .month, .year: .year]
        return goals.goals.flatMap { goal -> [Date] in
            guard let component = unit[goal.period], var span = cal.dateInterval(of: component, for: goal.createdAt) else { return [] }
            var met: [Date] = []
            while span.end <= now {
                let p = goal.progress(goals.sessions, in: span, now: now, calendar: cal)
                if p.target > 0, p.done >= p.target { met.append(span.end.addingTimeInterval(-1)) }
                guard let next = cal.dateInterval(of: component, for: span.end) else { break }
                span = next
            }
            return met
        }
    }

    /// The day each pair of shoes or bike passed 500 km, counting what it started with.
    static func gearPassed(_ rows: [WorkoutRow], gear store: NoopGearStore) -> [Date] {
        var km: [UUID: Double] = Dictionary(uniqueKeysWithValues: store.gear.map { ($0.id, $0.startM) })
        var out: [Date] = []
        for r in rows.sorted(by: { $0.startTs < $1.startTs }) {
            guard let g = store.gear(for: r), let before = km[g.id] else { continue }
            km[g.id] = before + (r.distanceM ?? 0)
            if before < 500_000, before + (r.distanceM ?? 0) >= 500_000 {
                out.append(Date(timeIntervalSince1970: TimeInterval(r.startTs)))
            }
        }
        return out
    }
}

/// What Aura records for the trophies from 12.3.0 on (`TrophyHistory`), in one backed-up key. Each value is recorded
/// where it is made: a lift session saved (rotation, load steps), the interval timer ending, the weekly body age, and
/// the day's 5K prediction. A write happens only when the record changed.
@MainActor
enum TrophyHistoryLog {
    nonisolated static let key = "noop.trophies.history.v1"
    /// Moves with every change, for `trophyFingerprint`.
    private(set) static var generation = 0

    static func load(from defaults: UserDefaults = .standard) -> TrophyHistory {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(TrophyHistory.self, from: $0) } ?? TrophyHistory()
    }

    static func record(_ change: (inout TrophyHistory) -> Void) {
        let old = load()
        var next = old
        change(&next)
        guard next != old, let data = try? JSONEncoder().encode(next) else { return }
        UserDefaults.standard.set(data, forKey: key)
        generation += 1
    }

    /// Both phones' records, each entry once.
    nonisolated static func merged(phone: Data?, backup: Data) -> Data? {
        let decoder = JSONDecoder()
        guard let theirs = try? decoder.decode(TrophyHistory.self, from: backup) else { return phone }
        guard let phone, let ours = try? decoder.decode(TrophyHistory.self, from: phone) else { return backup }
        return try? JSONEncoder().encode(TrophyHistory.merged(ours, theirs))
    }
}

/// The days the water goal was met, for Well Watered, read from the water store itself rather than the Goals copy of
/// the last 63 days. The whole history is read once and each day's result kept (bookkeeping: a write redraws
/// nothing); after that only the last week is read again, and only when a drink was logged or the day moved
/// (`token`), since an older day's total and goal no longer change.
@MainActor
enum TrophyWater {
    static let hitsKey = "noop.trophies.waterHits.v1"
    private static let store = UserDefaults.bookkeeping(moving: [hitsKey])
    /// Day key to whether its goal was met.
    private static var hits: [String: Bool] = store.dictionary(forKey: hitsKey) as? [String: Bool] ?? [:]
    private static var readFor: String?

    static func token(_ repo: Repository) -> String {
        NoopHydration.on ? "\(NoopCycleDay.day())/\(repo.hydrationEntries().count)" : "off"
    }

    static func hitDays(_ repo: Repository, now: Date) async -> [Date] {
        guard NoopHydration.on else { return [] }
        let key = token(repo)
        if key != readFor {
            var span = 8
            if hits.isEmpty, let db = await repo.storeHandle() {
                // The first time, from the first day with any water on record.
                var first = Repository.localDayKey(now)
                for k in [HydrationStore.key, HydrationStore.importedKey] {
                    let days = (try? await db.metricSeries(deviceId: HydrationStore.sourceId, key: k,
                                                              from: "2000-01-01", to: first)) ?? []
                    first = min(first, days.map(\.day).min() ?? first)
                }
                let from = Repository.dayKeyDate(first) ?? now
                span = max(span, (Calendar.current.dateComponents([.day], from: from, to: now).day ?? 0) + 1)
            }
            for d in await repo.hydrationHistory(days: span, sex: AppModel.shared?.profile.sex ?? "", now: now) {
                hits[Repository.localDayKey(d.date)] = d.hit
            }
            store.set(hits, forKey: hitsKey)
            readFor = key
        }
        return hits.filter(\.value).compactMap { Repository.dayKeyDate($0.key) }
    }
}

/// What each session gives the trophies that its row alone does not, worked out once per session and kept, so a sync
/// reads none of it again and a new session costs only its own work. Zone minutes come from the session's heart rate
/// and stay in the bookkeeping store (a write redraws nothing, and the heart rate can give them again). A route's
/// summary is made when the route is saved (`RouteTrophyStore`); routes saved before it existed are summarised here
/// once. Both run in one background pass, newest sessions first.
@MainActor
enum TrophySessionSummaries {
    static let zonesKey = "noop.trophies.zones.v1"
    private static let store = UserDefaults.bookkeeping(moving: [zonesKey])
    /// Session key (`RouteStore.key`) to minutes in zones 1–5; empty for a session with no zone data.
    private(set) static var zones: [String: [Double]] = store.dictionary(forKey: zonesKey) as? [String: [Double]] ?? [:]
    /// Moves when a pass saved something, for `trophyFingerprint`.
    private(set) static var generation = 0
    private static var filling = false

    /// Works out what the sessions lack, off the sync path, and runs the progression again when it found something.
    /// - Parameter routed: the route summaries already saved.
    static func fill(_ rows: [WorkoutRow], routed: [String: RouteTrophyStore.Summary], repo: Repository) {
        let newest = rows.sorted { $0.startTs > $1.startTs }
        let unzoned = newest.filter { zones[RouteStore.key(startTs: $0.startTs, sport: $0.sport)] == nil }
        let unrouted = newest.filter { RouteStore.hasRoute(startTs: $0.startTs, sport: $0.sport) }
            .map { RouteStore.key(startTs: $0.startTs, sport: $0.sport) }.filter { routed[$0] == nil }
        guard !filling, !unzoned.isEmpty || !unrouted.isEmpty, let zoneSet = AppModel.shared?.profile.hrZoneSet else { return }
        filling = true
        Task(priority: .background) {
            defer { filling = false }
            var found = false
            let settled = Int(Date().timeIntervalSince1970) - 2 * 86_400
            for (i, r) in unzoned.enumerated() {
                let z = await repo.trophyZoneMinutes(r, zoneSet: zoneSet) ?? []
                // A recent session's heart rate may still be on its way (a later sync, Health): asked again next time.
                if z.isEmpty, r.endTs > settled { continue }
                zones[RouteStore.key(startTs: r.startTs, sport: r.sport)] = z
                found = found || !z.isEmpty
                // Saved as it goes, so a first pass cut short by the system keeps what it read.
                if i % 50 == 49 { store.set(zones, forKey: zonesKey) }
            }
            if !unzoned.isEmpty { store.set(zones, forKey: zonesKey) }
            if !unrouted.isEmpty {
                // Points are decoded off the main thread, one route at a time, and saved in one write.
                let made = await Task.detached(priority: .background) { () -> [String: RouteTrophyStore.Summary] in
                    let map = RouteStore.loadMap()
                    var out: [String: RouteTrophyStore.Summary] = [:]
                    for key in unrouted {
                        guard var route = map[key] else { continue }
                        route.points = RoutePointStore.load(for: key)
                        out[key] = RouteTrophyStore.summary(route)
                    }
                    RouteTrophyStore.add(out)
                    return out
                }.value
                found = found || !made.isEmpty
            }
            guard found else { return }
            generation += 1
            await NoopProgressStore.shared.refresh(repo: repo)
        }
    }
}
#endif
