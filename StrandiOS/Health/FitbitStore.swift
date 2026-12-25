#if os(iOS)
import Foundation
import WhoopStore
import StrandAnalytics
import StrandImport

/// Writes a Fitbit's days and nights under `Repository.fitbitHealthSource`. One writer for both ways the Fitbit is
/// read: the Google Health API (`GoogleHealthLink`, with sleep and activity signed in) or, without it, Apple Health
/// (`HealthKitBridge`). Both leave the same rows.
enum FitbitStore {
    /// A day's figures besides its night.
    struct Day: Equatable {
        var restingHr: Double?
        var spo2: Double?
        var respRate: Double?
        var steps: Double?
        var activeKcal: Double?
        var hrv: Double?
        var skinTempDevC: Double?
        var skinTempC: Double?
    }

    /// Writes `days` and `nights` (every night and nap the read holds, `mainNights` each day's main one) and
    /// removes a stored night starting in `start...end` that the read no longer holds, so a night the Fitbit app
    /// re-cut never shows twice. A value the read lacks keeps the stored one. True when anything stored changed.
    @discardableResult
    static func store(days: [String: Day], mainNights: [String: WearableSleepSession], nights: [WearableSleepSession],
                      start: Date, end: Date, store: WhoopStore) async throws -> Bool {
        let source = Repository.fitbitHealthSource
        // A night's efficiency arrives in percent; the column holds a 0-1 fraction (`v56-import-efficiency-heal`).
        let rows = Set(days.keys).union(mainNights.keys).sorted().map { day -> DailyMetric in
            let a = days[day] ?? Day()
            let night = mainNights[day]
            return DailyMetric(day: day, totalSleepMin: night?.totalSleepMin, efficiency: night?.efficiencyPct.map { $0 / 100 },
                               deepMin: night?.deepMin, remMin: night?.remMin, lightMin: night?.lightMin,
                               disturbances: nil, restingHr: a.restingHr.map { Int($0.rounded()) }, avgHrv: a.hrv,
                               recovery: nil, strain: nil, exerciseCount: nil, spo2Pct: a.spo2,
                               skinTempDevC: a.skinTempDevC, respRateBpm: a.respRate,
                               steps: a.steps.map { Int($0.rounded()) }, activeKcalEst: a.activeKcal,
                               skinTempC: a.skinTempC)
        }
        let sessions = nights.map { night -> CachedSleepSession in
            let day = Repository.localDayKey(night.end)
            // The day's resting HR belongs to its main night only, not to a nap that ended the same day.
            let isMain = mainNights[day]?.start == night.start
            return CachedSleepSession(
                startTs: Int(night.start.timeIntervalSince1970), endTs: Int(night.end.timeIntervalSince1970),
                efficiency: night.efficiencyPct.map { $0 / 100 },
                restingHr: isMain ? days[day]?.restingHr.map { Int($0.rounded()) } : nil,
                avgHrv: nil, stagesJSON: HealthSleepNights.stagesJSON(night.stages))
        }
        let kept = Set(sessions.map(\.startTs))
        let stored = try await store.sleepSessions(deviceId: source, from: Int(start.timeIntervalSince1970),
                                                   to: Int(end.timeIntervalSince1970), limit: 20_000)
        let before = Dictionary(stored.map { ($0.startTs, $0) }, uniquingKeysWith: { _, last in last })
        var changed = stored.contains { !kept.contains($0.startTs) } || sessions.contains { new in
            guard let old = before[new.startTs] else { return true }
            return old.endTs != new.endTs || old.efficiency != new.efficiency || old.restingHr != new.restingHr
                || old.stagesJSON != new.stagesJSON
        }
        for night in stored where !kept.contains(night.startTs) {
            _ = try await store.deleteSleepSession(deviceId: source, startTs: night.startTs)
        }
        if let first = rows.first?.day, let last = rows.last?.day {
            let existing = Dictionary(
                (try await store.dailyMetrics(deviceId: source, from: first, to: last)).map { ($0.day, $0) },
                uniquingKeysWith: { _, last in last })
            let merged = rows.map { row in existing[row.day].map { row.fillingNilFields(from: $0) } ?? row }
            changed = changed || merged.contains { existing[$0.day] != $0 }
            _ = try await store.upsertDailyMetrics(merged, deviceId: source)
        }
        if !sessions.isEmpty { _ = try await store.upsertSleepSessions(sessions, deviceId: source) }
        return changed
    }

    /// Writes every workout Google holds from `start` on, and removes a stored one in `start...end` Google no longer
    /// returns. Google's calories hold the resting energy too; what is stored is the active part, as an Apple Health
    /// workout has it. True when anything stored changed.
    @discardableResult
    static func storeWorkouts(_ sessions: [GoogleHealthSync.Session], start: Date, end: Date, profile: UserProfile,
                              store: WhoopStore) async throws -> Bool {
        let source = Repository.fitbitHealthSource
        func key(_ row: WorkoutRow) -> String { "\(row.startTs):\(row.sport)" }
        let rows = sessions.map { session -> WorkoutRow in
            let w = session.workout
            let length = w.end.timeIntervalSince(w.start)
            return WorkoutRow(startTs: Int(w.start.timeIntervalSince1970), endTs: Int(w.end.timeIntervalSince1970),
                              sport: w.sport, source: source, durationS: session.activeSeconds ?? length,
                              energyKcal: w.energyKcal.map { Calories.netWorkoutKcal(grossKcal: $0, seconds: length, profile: profile) },
                              avgHr: w.avgHr, maxHr: nil, strain: nil, distanceM: w.distanceM, zonesJSON: nil, notes: nil,
                              steps: w.steps, kcalTyped: nil, avgHrTyped: nil)
        }
        let from = Int(start.timeIntervalSince1970), to = Int(end.timeIntervalSince1970)
        let stored = try await store.workouts(deviceId: source, from: from, to: to, limit: 100_000)
        let before = Dictionary(stored.map { (key($0), $0) }, uniquingKeysWith: { _, last in last })
        let kept = Set(rows.map(key))
        // Google filters by the calendar of the place a workout was recorded in, so the read starts a day early;
        // what began before `start` is outside this window and stays as it is.
        let news = rows.filter { $0.startTs >= from && before[key($0)] != $0 }
        let gone = stored.filter { !kept.contains(key($0)) }
        for row in gone { _ = try await store.deleteWorkouts(deviceId: source, sport: row.sport, from: row.startTs, to: row.startTs) }
        if !news.isEmpty { _ = try await store.upsertWorkouts(news, deviceId: source) }
        return !news.isEmpty || !gone.isEmpty
    }
}
#endif
