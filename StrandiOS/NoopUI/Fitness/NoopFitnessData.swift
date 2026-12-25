#if os(iOS)
import Foundation
import Observation
import SwiftUI
import WhoopProtocol
import WhoopStore
import StrandAnalytics
import StrandFitness

/// Everything the Fitness page shows, computed once per load from the wearer's own records:
/// workouts (strap, Health, manual), the Lift log, heart rate, resting baseline and profile.
/// The maths lives in `StrandFitness` (see its FORMULAS.md); this file only adapts records into it.
struct NoopFitnessSnapshot {
    struct WeekDay: Identifiable {
        let date: Date
        let sessions: [NoopFitnessSession]
        var id: Date { date }
    }

    struct Routine: Identifiable {
        let id: String
        let name: String
        let exercises: Int
        let sets: Int
        var createdAt: Int = 0
        /// The start of its most recent session in the snapshot's window, for a rotation's next step.
        var lastDone: Int? = nil
    }

    /// The days of the current week, Monday first, each with its sessions.
    var week: [WeekDay] = []
    /// Saved Lift programs, most recently edited first.
    var routines: [Routine] = []
    var cardioLoad: AcuteChronicLoad.Reading
    var muscularLoad: AcuteChronicLoad.Reading
    var activeSeconds: PeriodTotals.Series
    var activeKcal: PeriodTotals.Series
    /// Latest VO₂ max and the readings behind its line, oldest first.
    var vo2Max: [(date: Date, value: Double)] = []
    /// One-minute recovery of the most recent session that measured one, with its date.
    var heartRateRecovery: (date: Date, drop: Double)?
    var cardioFocus: CardioFocus.Breakdown
    /// Minutes in each of the five zones over the period, lowest first.
    var zoneMinutes: [Double]
    var zoneNames: [String]
    var totalSets: PeriodTotals.Series
    /// The exercise with the most volume in the period and its running total.
    var topExercise: (name: String, volume: PeriodTotals.Series)?
    var freshness: [MuscleFreshness.Reading]
    var periodDays: Int
    /// The records behind every figure, so a detail page can recompute for another day or period.
    var history: NoopFitnessHistory
}

/// The adapted records and the questions the detail pages ask of them.
struct NoopFitnessHistory {
    struct Workout: Identifiable {
        let id: String
        let title: String
        let start: Date
        let startTs: Int
        let endTs: Int
        let source: String
        let durationS: Double
        let kcal: Double?
        let averageHeartRate: Int?
        let maxHeartRate: Int?
        let distanceM: Double?
        /// The session's Effort on the app's 0–21 scale, when the source scored one.
        let effort: Double?
        let isStrength: Bool
        let trimp: Double
        let zoneMinutes: [Double]
    }

    struct Recovery: Identifiable {
        let date: Date
        let title: String
        let drop: Double
        var id: Date { date }
    }

    var now: Date
    var zoneSet: HRZoneSet
    var zoneNames: [String]
    var bodyMassKg: Double?
    var workouts: [Workout] = []
    var liftSessions: [LiftSessionRow] = []
    var scoredSets: [MuscularLoad.ScoredSet] = []
    /// Pushing against pulling sets, Lift and Tally together (`PushPullBalance`).
    var pushPull: PushPullBalance?
    var muscleEvents: [(date: Date, muscleLoad: [String: Double])] = []
    var cardioDaily: [Date: Double] = [:]
    var cardioDates: [Date] = []
    var muscularDaily: [Date: Double] = [:]
    var muscularDates: [Date] = []
    var recoveries: [Recovery] = []
    var sessions: [NoopFitnessSession] = []
    /// What a session of each sport usually costs the next morning's Charge, by lowercased sport; only the
    /// sports `ActivityCostEngine` has enough of the wearer's own sessions for.
    var activityCosts: [String: ActivityCost] = [:]

    /// A workout on record has time in a heart-rate zone.
    var hasZoneTime: Bool { workouts.contains { $0.zoneMinutes.contains { $0 > 0 } } }

    /// A set, or a strength session without sets, is on record: the strength page lists both.
    var hasStrength: Bool { !scoredSets.isEmpty || !liftSessions.isEmpty || sessions.contains { $0.kind == .strength } }

    enum LoadKind { case cardio, muscular }

    func load(_ kind: LoadKind, asOf day: Date) -> AcuteChronicLoad.Reading {
        kind == .cardio
            ? AcuteChronicLoad.reading(dailyLoad: cardioDaily, sessionDates: cardioDates, asOf: day)
            : AcuteChronicLoad.reading(dailyLoad: muscularDaily, sessionDates: muscularDates, asOf: day)
    }

    /// The sessions that carried the most load in the seven days ending `day`, heaviest first.
    func contributors(_ kind: LoadKind, asOf day: Date) -> [(title: String, date: Date, load: Double)] {
        let start = Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: day)) ?? day
        var out: [(title: String, date: Date, load: Double)] = []
        if kind == .cardio {
            out = workouts.filter { !$0.isStrength && $0.start >= start && $0.start <= now }
                .map { ($0.title, $0.start, $0.trimp) }
        } else {
            for s in liftSessions {
                let d = Date(timeIntervalSince1970: Double(s.startTs))
                guard d >= start else { continue }
                let end = Double(s.endTs ?? s.startTs + 4 * 3600)
                let load = scoredSets.filter { $0.set.date.timeIntervalSince1970 >= Double(s.startTs) - 60
                    && $0.set.date.timeIntervalSince1970 <= end + 60 }.reduce(0) { $0 + $1.load }
                out.append((s.programName ?? "Strength", d, load))
            }
            for w in workouts where !w.isStrength && w.start >= start {
                let legs = MuscularLoad.cardioMuscleLoad(trimp: w.trimp, sport: w.title, kind: NoopFitnessModel.kind(w.title))
                out.append((w.title, w.start, legs.values.reduce(0, +)))
            }
        }
        return out.filter { $0.load > 0 }.sorted { $0.load != $1.load ? $0.load > $1.load : $0.date < $1.date }
    }

    func freshness(asOf day: Date) -> [MuscleFreshness.Reading] {
        MuscleFreshness.applying(NoopSoreness.answers, to: MuscleFreshness.readings(events: muscleEvents, asOf: day), asOf: day)
    }

    /// Working weight moved per group in the seven days ending `day`, credited to the primary muscle.
    func volumeByGroup(asOf day: Date) -> [FitnessMuscleGroup: Double] {
        var out: [FitnessMuscleGroup: Double] = [:]
        for s in scoredSets.map(\.set) where inWeek(s.date, ending: day) {
            if let p = s.primaryMuscleId, let g = FitnessMuscleGroup.forMuscleId(p) {
                out[g, default: 0] += StrengthTotals.volumeKg(s, bodyMassKg: bodyMassKg)
            }
        }
        return out
    }

    /// Muscular load per group in the seven days ending `day`, cardio's share included.
    func loadByGroup(asOf day: Date) -> [FitnessMuscleGroup: Double] {
        var out: [FitnessMuscleGroup: Double] = [:]
        for e in muscleEvents where inWeek(e.date, ending: day) {
            for (id, v) in e.muscleLoad { if let g = FitnessMuscleGroup.forMuscleId(id) { out[g, default: 0] += v } }
        }
        return out
    }

    /// Working sets per group in the seven days ending `day`: a direct set counts 1, a helper muscle ½
    /// (`StrengthTotals.setsPerGroup`). Warm-ups were never loaded here.
    func setsByGroup(asOf day: Date) -> [FitnessMuscleGroup: Double] {
        StrengthTotals.setsPerGroup(scoredSets.map(\.set).filter { inWeek($0.date, ending: day) })
    }

    /// The same count for each of the `weeks` seven-day blocks ending `day`, oldest first.
    func weeklySetsByGroup(weeks: Int, endingAt day: Date) -> [[FitnessMuscleGroup: Double]] {
        (0..<weeks).reversed().map { back in
            setsByGroup(asOf: Calendar.current.date(byAdding: .day, value: -7 * back, to: day) ?? day)
        }
    }

    func setsByGroup(days: Int) -> [FitnessMuscleGroup: Double] {
        StrengthTotals.setsPerGroup(scoredSets.map(\.set).filter { inPeriod($0.date, days: days) })
    }

    func volumeByExercise(days: Int) -> [(name: String, kg: Double, sets: Int)] {
        var kg: [String: Double] = [:], n: [String: Int] = [:]
        for s in scoredSets.map(\.set) where inPeriod(s.date, days: days) {
            kg[s.exerciseId, default: 0] += StrengthTotals.volumeKg(s, bodyMassKg: bodyMassKg)
            n[s.exerciseId, default: 0] += 1
        }
        return kg.map { ($0.key, $0.value, n[$0.key] ?? 0) }.sorted { $0.kg > $1.kg }
    }

    func zoneMinutes(days: Int) -> [Double] {
        var out = [Double](repeating: 0, count: 5)
        for w in workouts where inPeriod(w.start, days: days) {
            for i in 0..<min(5, w.zoneMinutes.count) { out[i] += w.zoneMinutes[i] }
        }
        return out
    }

    func inPeriod(_ d: Date, days: Int) -> Bool {
        let cal = Calendar.current
        guard let start = cal.date(byAdding: .day, value: -(days - 1), to: cal.startOfDay(for: now)) else { return false }
        return d >= start && d <= now
    }

    private func inWeek(_ d: Date, ending day: Date) -> Bool {
        let cal = Calendar.current
        let end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: day)) ?? day
        let start = cal.date(byAdding: .day, value: -7, to: end) ?? day
        return d >= start && d < end
    }
}

/// One workout or lift on the calendar strip and in Today's Activity.
struct NoopFitnessSession: Identifiable {
    enum Kind { case cardio, strength }
    let id: String
    let start: Date
    let durationS: Double
    let title: String
    let kind: Kind
    let kcal: Double?
    let liftSessionID: String?
    /// The stored workout behind a non-lift session, so it can be edited or deleted.
    var row: WorkoutRow? = nil
    /// Found by the detector rather than started or imported.
    var detected = false
    /// The routine a lift was started from, so a plan for it can count as done.
    var routineID: String? = nil
    /// The midnight of the day the session belongs to: the day still open when it started, so a 1 AM
    /// run is on the day its strain counts on (`NoopCycleDay`). Nil until the load files it.
    var cycleDay: Date? = nil
    var day: Date { cycleDay ?? Calendar.current.startOfDay(for: start) }
    /// Manual and detected sessions can be corrected; imported history is read-only.
    var editable: Bool {
        guard let row else { return false }
        let kind = WorkoutSource.classify(row.source)
        return kind == .manual || kind == .detected
    }
}

@MainActor
@Observable
final class NoopFitnessModel {
    private(set) var snapshot: NoopFitnessSnapshot?
    private(set) var isLoading = false
    /// Detected activities waiting for an answer (`NoopToReview`), read with the first snapshot so their card is on
    /// the page from its first frame.
    private(set) var review: [WorkoutRow] = []
    /// Moves on every `changed` notice from the first load on, so a screen already on display reloads
    /// (a deleted session leaves).
    private(set) var changeTick = 0

    static let periodDays = 30
    /// A year and a bit, so the detail pages can show a year and the year before it starts.
    static let historyDays = 400

    /// DEBUG `--noop-fitness-days N`: read only the last N days (0 = a fresh install), so the empty and
    /// early states can be checked on a simulator full of data without wiping it.
    static let debugHistoryDays: Int? = {
        #if DEBUG
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--noop-fitness-days"), args.indices.contains(i + 1) { return Int(args[i + 1]) }
        #endif
        return nil
    }()

    @ObservationIgnored private var loadedSeq: Int?
    @ObservationIgnored private var changeObserver: NSObjectProtocol?

    /// Posted after a lift, a manual session or a routine is saved, edited or deleted. Those writes
    /// sit outside the repository's refresh diff, so its sequence number does not move for them.
    static let changed = Notification.Name("noop.fitness.changed")

    /// Listens from the first load, not from `init`: a view holding this as state builds a new one on
    /// every init of the view and throws it away, so `init` must not register anything.
    private func observeChanges() {
        guard changeObserver == nil else { return }
        changeObserver = NotificationCenter.default.addObserver(forName: Self.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.loadedSeq = nil
                if self?.isLoading == true { self?.reloadPending = true }
                self?.changeTick += 1
            }
        }
    }

    deinit { if let changeObserver { NotificationCenter.default.removeObserver(changeObserver) } }

    static func markChanged() { NotificationCenter.default.post(name: changed, object: nil) }

    /// Reads everything again only when the repository has new data since the last load, so stepping
    /// into a detail page and back does not re-read six weeks of heart rate.
    func load(repo: Repository, profile: ProfileStore, now: Date = Date()) async {
        observeChanges()
        // A change that lands while a read is running is read again right after it, not dropped.
        guard !isLoading else { reloadPending = true; return }
        await loadOnce(repo: repo, profile: profile, now: now)
        while reloadPending {
            reloadPending = false
            loadedSeq = nil
            await loadOnce(repo: repo, profile: profile, now: Date())
        }
    }

    @ObservationIgnored private var reloadPending = false

    /// After an answer: the waiting activities alone, well before the whole page is read again.
    func refreshReview(repo: Repository) async { showReview(await NoopToReview.rows(repo)) }

    private func showReview(_ rows: [WorkoutRow]) {
        guard rows != review else { return }
        if snapshot == nil { review = rows } else { noopWithAnimation(NoopMotion.reveal) { review = rows } }
    }

    private func loadOnce(repo: Repository, profile: ProfileStore, now: Date) async {
        if loadedSeq == repo.refreshSeq, snapshot != nil { return }
        // Re-read when a session or routine changed even if the repository's sequence did not.
        isLoading = true
        let seq = repo.refreshSeq
        defer { loadedSeq = seq }
        defer { isLoading = false }
        let cal = Calendar.current
        let nowTs = Int(now.timeIntervalSince1970)
        let fromTs = nowTs - (Self.debugHistoryDays ?? Self.historyDays) * 86_400

        let restingSamples = repo.days.suffix(14).compactMap(\.restingHr).sorted()
        let resting = restingSamples.isEmpty ? 60 : Double(restingSamples[restingSamples.count / 2])
        let zoneSet = profile.hrZoneSet
        let phys = FitnessPhysiology(
            restingHeartRate: resting, maxHeartRate: zoneSet.maxHR,
            sex: profile.sex == "male" ? .male : profile.sex == "female" ? .female : .unspecified,
            bodyMassKg: profile.weightKg > 0 ? profile.weightKg : nil)

        // Workouts: every source the Effort screens already show, newest history only.
        // Nothing that starts after now: a strap clock glitch or a bad import can date a session ahead.
        let rows = await repo.workoutRows(days: Self.historyDays)
            .filter { $0.startTs >= fromTs && $0.startTs <= Int(now.timeIntervalSince1970) }
        // Heart-rate streams are read only where a figure needs them: the 42-day load window. Older
        // sessions only feed the previous-period totals, which need duration and energy alone.
        let streamFromTs = nowTs - AcuteChronicLoad.chronicDays * 86_400
        let readIds = { (row: WorkoutRow) in
            Repository.workoutHrReadIds(source: row.source, activeStrapId: repo.deviceId, importedIds: repo.importedReadIds)
        }
        // The newest cardio sessions, whose recovery in the minute after is read below.
        let recoveryRows = rows.filter { CardioModality.of(sport: $0.sport) != .strength }
            .sorted { $0.startTs > $1.startTs }.prefix(12).filter { $0.endTs > $0.startTs }
        // Every heart rate the page needs, in one read per device: the streams, then the recoveries.
        let streamRows = rows.indices.filter { rows[$0].startTs >= streamFromTs }
        var windows = streamRows.map { i in
            Repository.HRWindow(deviceIds: readIds(rows[i]), from: rows[i].startTs, to: rows[i].endTs, limit: 6_000)
        }
        windows += recoveryRows.map { Repository.recoveryWindow(from: $0.startTs, to: $0.endTs, deviceIds: readIds($0)) }
        let heart = await repo.hrSamples(windows: windows)
        let streams = Dictionary(uniqueKeysWithValues: zip(streamRows, heart))
        var cardio: [(row: WorkoutRow, session: FitnessCardioSession, zoneMinutes: [Double])] = []
        for (index, row) in rows.enumerated() {
            let hr = streams[index] ?? []
            let session = FitnessCardioSession(
                id: "\(row.source)-\(row.startTs)", start: Date(timeIntervalSince1970: Double(row.startTs)),
                durationS: row.durationS ?? Double(row.endTs - row.startTs), kind: Self.kind(row.sport), activeEnergyKcal: row.energyKcal,
                heartRate: hr.map { FitnessHeartRateSample(ts: Double($0.ts), bpm: Double($0.bpm)) },
                averageHeartRate: row.avgHr.map(Double.init))
            // With no stream, the whole session sits in the zone of its average, as the Effort screens show it.
            var tiz = [Double](repeating: 0, count: 5)
            if !hr.isEmpty {
                tiz = HRZones.timeInZone(hr, zoneSet: zoneSet).seconds.map { $0 / 60 }
            } else if let avg = row.avgHr,
                      let z = zoneSet.zones.lastIndex(where: { Double(avg) >= $0.lower }) {
                tiz[z] = session.durationS / 60
            }
            cardio.append((row, session, tiz))
        }

        // Lift log: every working set, with the muscles the lifter classified it under.
        var sets: [FitnessStrengthSet] = []
        var liftSessions: [LiftSessionRow] = []
        var routines: [NoopFitnessSnapshot.Routine] = []
        if let store = await repo.storeHandle() {
            let programs = ((try? await store.liftPrograms(deviceId: repo.deviceId)) ?? [])
                .sorted { $0.updatedAt > $1.updatedAt }
            let itemsByProgram = (try? await store.liftProgramItems(programIds: programs.map(\.id))) ?? [:]
            for p in programs where Self.debugHistoryDays != 0 {
                let items = itemsByProgram[p.id] ?? []
                routines.append(.init(id: p.id, name: p.name, exercises: Set(items.map(\.exercise)).count,
                                      sets: items.reduce(0) { $0 + ($1.targetSets ?? 1) }, createdAt: p.createdAt))
            }
            liftSessions = (try? await store.liftSessions(deviceId: repo.deviceId, fromTs: fromTs, toTs: nowTs)) ?? []
            let lastDone = liftSessions.reduce(into: [String: Int]()) { out, s in
                if let id = s.programId { out[id] = max(out[id] ?? 0, s.startTs) }
            }
            for i in routines.indices { routines[i].lastDone = lastDone[routines[i].id] }
            let setsBySession = (try? await store.liftSets(sessionIds: liftSessions.map(\.id))) ?? [:]
            for s in liftSessions {
                for set in setsBySession[s.id] ?? [] where !set.isWarmup {
                    sets.append(FitnessStrengthSet(
                        date: Date(timeIntervalSince1970: Double(set.endTs ?? set.startTs ?? s.startTs)),
                        exerciseId: set.exercise, primaryMuscleId: set.primaryMuscle?.rawValue,
                        secondaryMuscleIds: set.secondaryMuscles.map(\.rawValue),
                        weightKg: set.weightKg, reps: set.reps,
                        // Volume is the weight as logged, the same figure the Lift log shows for the set.
                        // Adding the whole body mass made a push-up set read 78 kg here and 2.5 kg there.
                        includesBodyweight: false,
                        reportedRepsInReserve: set.rpe.map { max(0, 10 - $0) }))
                }
            }
        }
        // Tally: the sets done between everything (`Tally`), each judged against your best set of that move
        // like any bodyweight set, so ten easy push-ups count as a light set, not a hard one.
        let fromDay = Repository.localDayKey(Date(timeIntervalSince1970: Double(fromTs)))
        for row in await repo.logEntries(from: fromDay, to: Repository.localDayKey(now)) {
            guard let e = Tally.exercise(itemID: row.item), let amount = row.amount, amount > 0,
                  let start = row.start, start <= nowTs else { continue }
            sets.append(FitnessStrengthSet(
                date: Date(timeIntervalSince1970: Double(start)), exerciseId: e.liftName,
                primaryMuscleId: e.primaryMuscle, secondaryMuscleIds: e.secondaryMuscles,
                weightKg: nil, reps: e.seconds ? nil : Int(amount.rounded()),
                durationS: e.seconds ? amount : nil, includesBodyweight: false, reportedRepsInReserve: nil))
        }

        // Loads.
        let trimps = cardio.map { (date: $0.session.start, load: CardioLoad.trimp($0.session, physiology: phys)) }
        let cardioSessions = cardio.filter { CardioModality.of(sport: $0.row.sport) != .strength }
        let cardioReading = AcuteChronicLoad.reading(
            dailyLoad: AcuteChronicLoad.dailyTotals(
                cardioSessions.map { (date: $0.session.start, load: CardioLoad.trimp($0.session, physiology: phys)) }),
            sessionDates: cardioSessions.map(\.session.start), asOf: now)
        let scored = MuscularLoad.score(sets)
        var muscleEvents: [(date: Date, muscleLoad: [String: Double])] = scored.map { ($0.set.date, $0.muscleLoad) }
        var muscularDaily = scored.map { (date: $0.set.date, load: $0.load) }
        for (c, t) in zip(cardio, trimps) where CardioModality.of(sport: c.row.sport) != .strength {
            let legs = MuscularLoad.cardioMuscleLoad(trimp: t.load, sport: c.row.sport, kind: c.session.kind)
            muscleEvents.append((c.session.start, legs))
            muscularDaily.append((c.session.start, legs.values.reduce(0, +)))
        }
        let muscularDates = cardio.map(\.session.start) + liftSessions.map { Date(timeIntervalSince1970: Double($0.startTs)) }
        let muscularReading = AcuteChronicLoad.reading(
            dailyLoad: AcuteChronicLoad.dailyTotals(muscularDaily), sessionDates: muscularDates, asOf: now)

        // Period cards.
        let period = Self.periodDays
        let periodStart = cal.date(byAdding: .day, value: -(period - 1), to: cal.startOfDay(for: now)) ?? now
        let active = PeriodTotals.cumulative(cardio.map { ($0.session.start, $0.session.durationS) }, days: period, asOf: now)
        let kcal = PeriodTotals.cumulative(cardio.compactMap { c in c.row.energyKcal.map { (c.session.start, $0) } },
                                           days: period, asOf: now)
        var zoneTotals = [Double](repeating: 0, count: 5)
        for c in cardio where c.session.start >= periodStart {
            for i in 0..<min(5, c.zoneMinutes.count) { zoneTotals[i] += c.zoneMinutes[i] }
        }
        let setSeries = PeriodTotals.cumulative(sets.map { ($0.date, 1) }, days: period, asOf: now)
        var volumeByExercise: [String: [(date: Date, value: Double)]] = [:]
        for s in sets { volumeByExercise[s.exerciseId, default: []].append((s.date, StrengthTotals.volumeKg(s, bodyMassKg: phys.bodyMassKg))) }
        let top = volumeByExercise
            .map { (name: $0.key, series: PeriodTotals.cumulative($0.value, days: period, asOf: now)) }
            .filter { $0.series.total > 0 }
            .max { $0.series.total < $1.series.total }

        // VO₂ max from Health, recovery from the newest session that recorded one.
        let vo2 = await repo.appleDailyRows(days: Self.historyDays)
            .compactMap { d -> (date: Date, value: Double)? in
                guard let v = d.vo2max, let date = Self.dayFormatter.date(from: d.day) else { return nil }
                return (date, v)
            }
            .filter { $0.date.timeIntervalSince1970 >= Double(fromTs) }
            .sorted { $0.date < $1.date }
        var recoveries: [NoopFitnessHistory.Recovery] = []
        for (row, samples) in zip(recoveryRows, heart.dropFirst(streamRows.count)) {
            if let r = HeartRateRecovery.calculate(samples: samples, workoutStart: row.startTs, workoutEnd: row.endTs,
                                                   maxHR: zoneSet.maxHR),
               let drop = r.after1Minute {
                recoveries.append(.init(date: Date(timeIntervalSince1970: Double(row.startTs)), title: row.sport,
                                        drop: Double(drop)))
            }
        }
        let hrr = recoveries.first.map { (date: $0.date, drop: $0.drop) }

        // The week strip, around the day still open.
        let nights = NoopCycleDay.Nights(repo.sleeps)
        let today = nights.dayStart(for: now)
        let monday = cal.date(from: cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: today)) ?? today
        // A lift logged in the Lift log is shown once, from the log, not again as its strap workout.
        let fromLog = WorkoutFusion.shownAsLifts(cardio.map(\.row), lifts: liftSessions.map { ($0.startTs, $0.endTs) })
        var all: [NoopFitnessSession] = cardio.indices.filter { !fromLog.contains($0) }.map { cardio[$0] }
            .map { NoopFitnessSession(id: $0.session.id, start: $0.session.start, durationS: $0.session.durationS,
                                      title: WorkoutSource.displaySport($0.row.sport),
                                      kind: CardioModality.of(sport: $0.row.sport) == .strength ? .strength : .cardio,
                                      kcal: $0.row.energyKcal, liftSessionID: nil, row: $0.row,
                                      detected: WorkoutSource.classify($0.row.source) == .detected) }
        all += liftSessions.map {
            NoopFitnessSession(id: $0.id, start: Date(timeIntervalSince1970: Double($0.startTs)),
                               durationS: Double(($0.endTs ?? $0.startTs) - $0.startTs),
                               title: $0.programName ?? "Strength", kind: .strength, kcal: nil, liftSessionID: $0.id,
                               routineID: $0.programId)
        }
        for i in all.indices { all[i].cycleDay = nights.dayStart(for: all[i].start) }
        let week = (0..<7).compactMap { i -> NoopFitnessSnapshot.WeekDay? in
            guard let d = cal.date(byAdding: .day, value: i, to: monday) else { return nil }
            return .init(date: d, sessions: all.filter { $0.day == d }.sorted { $0.start < $1.start })
        }

        var history = NoopFitnessHistory(now: now, zoneSet: zoneSet,
                                         zoneNames: ["Resting", "Easy", "Steady", "Hard", "All out"].map(\.noopLocalized),
                                         bodyMassKg: phys.bodyMassKg)
        history.workouts = zip(cardio, trimps).map { c, t in
            .init(id: c.session.id, title: c.row.sport, start: c.session.start, startTs: c.row.startTs,
                  endTs: c.row.endTs, source: c.row.source, durationS: c.session.durationS, kcal: c.row.energyKcal,
                  averageHeartRate: c.row.avgHr, maxHeartRate: c.row.maxHr, distanceM: c.row.distanceM,
                  effort: c.row.strain, isStrength: CardioModality.of(sport: c.row.sport) == .strength,
                  trimp: t.load, zoneMinutes: c.zoneMinutes)
        }
        history.liftSessions = liftSessions
        history.scoredSets = scored
        history.pushPull = PushPullBalance.read(sets, now: now, calendar: cal)
        history.muscleEvents = muscleEvents
        history.cardioDaily = AcuteChronicLoad.dailyTotals(
            cardioSessions.map { (date: $0.session.start, load: CardioLoad.trimp($0.session, physiology: phys)) })
        history.cardioDates = cardioSessions.map(\.session.start)
        history.muscularDaily = AcuteChronicLoad.dailyTotals(muscularDaily)
        history.muscularDates = muscularDates
        history.recoveries = recoveries
        history.sessions = all.sorted { $0.start > $1.start }
        // The same inputs the coach's plan gives the engine: a year of sessions by sport, Charge by day. A lift known
        // only from the log counts as a strength day too.
        let yearFromTs = nowTs - 365 * 86_400
        let daysBySport = WorkoutFusion.daysBySport(
            rows.filter { $0.startTs >= yearFromTs },
            lifts: liftSessions.filter { $0.startTs >= yearFromTs }.map { ($0.startTs, $0.endTs) },
            day: { Self.dayFormatter.string(from: Date(timeIntervalSince1970: Double($0))) })
        let chargeByDay = Dictionary(repo.days.compactMap { d in d.recovery.map { (d.day, $0) } }, uniquingKeysWith: { _, last in last })
        for cost in ActivityCostEngine.evaluate(activityDaysBySport: daysBySport, recoveryByDay: chargeByDay) {
            let key = cost.sport.lowercased()
            if history.activityCosts[key] == nil { history.activityCosts[key] = cost }
        }

        showReview(NoopToReview.pending(rows, now: now))
        snapshot = NoopFitnessSnapshot(
            week: week, routines: routines, cardioLoad: cardioReading, muscularLoad: muscularReading,
            activeSeconds: active, activeKcal: kcal, vo2Max: vo2, heartRateRecovery: hrr,
            cardioFocus: CardioFocus.breakdown(secondsInZones: zoneTotals.map { $0 * 60 }),
            zoneMinutes: zoneTotals, zoneNames: ["Resting", "Easy", "Steady", "Hard", "All out"].map(\.noopLocalized),
            totalSets: setSeries, topExercise: top.map { ($0.name, $0.series) },
            freshness: MuscleFreshness.applying(NoopSoreness.answers,
                                                to: MuscleFreshness.readings(events: muscleEvents, asOf: now), asOf: now),
            periodDays: period, history: history)
    }

    nonisolated static func kind(_ sport: String) -> FitnessCardioKind {
        let s = sport.lowercased()
        if s.contains("walk") { return .walking }
        if s.contains("hik") { return .hiking }
        if s.contains("stair") { return .stairs }
        if s.contains("ellip") { return .elliptical }
        switch CardioModality.of(sport: sport) {
        case .foot: return .running
        case .cycling: return .cycling
        case .swimming: return .swimming
        case .rowing: return .rowing
        case .other, .unknown, .strength: return .other
        }
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}
#endif
