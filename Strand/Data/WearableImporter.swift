import Foundation
import StrandAnalytics
import WhoopStore
import StrandImport
import WhoopProtocol

/// Maps a parsed Oura / Fitbit / Garmin own-data export into the on-device WhoopStore tables the UI
/// reads — `dailyMetric`, `sleepSession`, and the generic `metricSeries` — under a per-brand Data
/// Source id ("oura-import" / "fitbit-import" / "garmin-import"), so importing lights up the history
/// immediately as its own source distinct from WHOOP.
///
/// HONEST DATA: only fields the export carried are written. The brand's OWN scores (Oura readiness,
/// any sleep score) are stored under REFERENCE metric keys only — never as NOOP's Charge/Effort/Rest.
/// NOOP recomputes its own scores downstream from the imported raw RHR / HRV / sleep, exactly as it
/// does for every other imported source. Fully offline — the parse never touches the network.
enum WearableImporter {

    /// The Oura/Fitbit/Garmin export mapping revision, stamped into the Import test-mode parser line.
    static let importerVersion = 1

    @discardableResult
    static func importExport(url: URL, into store: WhoopStore, maxHR: Double? = nil, sex: String = "male",
                             trace: (@Sendable ([String]) -> Void)? = nil) async throws -> WearableImportResult {
        let result = try ImportCoordinator().importWearableExport(from: url)
        try await write(result, into: store, maxHR: maxHR, sex: sex, trace: trace)
        return result
    }

    /// Writes a brand's rows under its own source id, from an export file or a live connection alike, and
    /// scores them on Aura's scale.
    static func write(_ result: WearableImportResult, into store: WhoopStore, maxHR: Double? = nil, sex: String = "male",
                      trace: (@Sendable ([String]) -> Void)? = nil) async throws {
        let deviceId = result.brand.sourceId

        // Day rollups → DailyMetric. HRV/recovery/respiration that the export lacks stay nil; NOOP
        // derives what it can locally. A brand's reference scores never populate `recovery`/`strain`.
        // Exports give efficiency in percent; the column holds a 0-1 fraction (`v56-import-efficiency-heal`).
        var metrics: [DailyMetric] = []
        for d in result.days {
            metrics.append(DailyMetric(
                day: d.day,
                totalSleepMin: d.totalSleepMin,
                efficiency: d.efficiencyPct.map { $0 / 100 } ?? sleepEfficiency(total: d.totalSleepMin, awake: d.awakeMin),
                deepMin: d.deepMin,
                remMin: d.remMin,
                lightMin: d.lightMin,
                disturbances: nil,
                restingHr: d.restingHr,
                avgHrv: d.avgHrvMs,
                recovery: nil,                 // NEVER the brand's readiness score; Aura's own follows below
                strain: nil,
                exerciseCount: nil,
                spo2Pct: d.spo2Pct,
                skinTempDevC: d.skinTempDevC,
                respRateBpm: d.respRateBpm,    // imported night resp now reaches the day rollup (#17)
                steps: d.steps,
                activeKcalEst: d.activeKcal))
        }
        // Capture the rows the store actually wrote (summed SQLite changes) for the Import test mode.
        try ImportControl.beginSaving()
        let metricsWritten = try await store.upsertDailyMetrics(metrics, deviceId: deviceId)

        // Sleep sessions → CachedSleepSession. Oura/Garmin give duration breakdowns without a per-segment
        // hypnogram, so those sessions carry no stage JSON (we never synthesize a fake one); Fitbit's
        // optional `levels.data` hypnogram is mapped when present.
        var sessions: [CachedSleepSession] = []
        for s in result.sleeps {
            let startTs = Int(s.start.timeIntervalSince1970)
            let endTs = Int(s.end.timeIntervalSince1970)
            let segs: [[String: Any]] = s.stages.map {
                ["start": Int($0.start.timeIntervalSince1970),
                 "end": Int($0.end.timeIntervalSince1970),
                 "stage": $0.stage]
            }
            let json = segs.isEmpty ? nil : (try? JSONSerialization.data(withJSONObject: segs))
                .flatMap { String(data: $0, encoding: .utf8) }
            sessions.append(CachedSleepSession(
                startTs: startTs,
                endTs: endTs,
                efficiency: s.efficiencyPct.map { $0 / 100 } ?? efficiency(segs: segs, start: startTs, end: endTs),
                restingHr: s.lowestHr ?? s.avgHr,   // sleeping-min HR ≈ resting; falls back to avg
                avgHrv: s.avgHrvMs,
                stagesJSON: json))
        }
        let sessionsWritten = try await store.upsertSleepSessions(sessions, deviceId: deviceId)

        // Generic metric series — every scalar keyed for the Metric Explorer + correlations. The brand's
        // own scores go under clearly-labelled reference keys (e.g. "ref_readiness_score"), so they're
        // browseable but never mistaken for a NOOP score.
        var points: [MetricPoint] = []
        func add(_ day: String, _ key: String, _ v: Double?) {
            if let v { points.append(MetricPoint(day: day, key: key, value: v)) }
        }
        for d in result.days {
            add(d.day, "steps", d.steps.map(Double.init))
            add(d.day, "distance_m", d.distanceM)
            add(d.day, "energy_kcal", d.activeKcal)
            add(d.day, "total_kcal", d.totalKcal)
            add(d.day, "rhr", d.restingHr.map(Double.init))
            add(d.day, "hrv", d.avgHrvMs)
            add(d.day, "skin_temp_dev_c", d.skinTempDevC)
            add(d.day, "spo2", d.spo2Pct)
            add(d.day, "vo2max", d.vo2max)
            add(d.day, "stress", d.avgStress.map(Double.init))
            add(d.day, "resp_rate", d.respRateBpm)
            add(d.day, "avg_hr", d.avgHr.map(Double.init))
            add(d.day, "max_hr", d.maxHr.map(Double.init))
            add(d.day, "weight", d.weightKg)
            add(d.day, "sleep_total_min", d.totalSleepMin)
            add(d.day, "sleep_deep_min", d.deepMin)
            add(d.day, "sleep_light_min", d.lightMin)
            add(d.day, "sleep_rem_min", d.remMin)
            // Reference-only: the brand's own scores, never a NOOP Charge/Effort/Rest input.
            add(d.day, "ref_readiness_score", d.readinessScore.map(Double.init))
            add(d.day, "ref_sleep_score", d.sleepScore.map(Double.init))
        }
        try await store.upsertMetricSeries(points, deviceId: deviceId)

        // Workouts read as an imported file everywhere: listed, never rewritten by this app.
        if !result.workouts.isEmpty {
            let rows = result.workouts.map { w in
                WorkoutRow(startTs: Int(w.start.timeIntervalSince1970), endTs: Int(w.end.timeIntervalSince1970),
                           sport: w.sport, source: Repository.activityFileSource,
                           durationS: w.end.timeIntervalSince(w.start), energyKcal: w.energyKcal,
                           avgHr: w.avgHr, maxHr: w.maxHr, strain: nil, distanceM: w.distanceM,
                           zonesJSON: nil, notes: nil, steps: w.steps, kcalTyped: nil, avgHrTyped: nil)
            }
            _ = try await store.upsertWorkouts(rows, deviceId: deviceId)
        }

        // Heart rate kept under the brand's own id, so it can never be mistaken for a strap's.
        for start in stride(from: 0, to: result.heartRate.count, by: 50_000) {
            let chunk = result.heartRate[start..<min(start + 50_000, result.heartRate.count)]
            var streams = Streams()
            streams.hr = chunk.map { HRSample(ts: $0.ts, bpm: $0.bpm) }
            _ = try await store.insert(streams, deviceId: deviceId)
        }

        try await scoreStoredHistory(store: store, deviceId: deviceId, heartRate: result.heartRate, maxHR: maxHR, sex: sex)

        // Import & Data Ingest test mode: emit the per-stage / reject / day-delta trace iff the mode is on.
        // The numbers are the import's own parsed + persisted counts, so emission changes nothing saved.
        if let trace {
            let daysMapped = Set(result.days.map { $0.day }).count
            let lines: [String] = [
                ImportTrace.parserVersionLine(sourceKind: result.brand.dataSourceKind, importerVersion: importerVersion),
                ImportTrace.stageLine(category: "days", rowsIn: result.days.count, rowsOut: metricsWritten),
                ImportTrace.stageLine(category: "sleeps", rowsIn: sessions.count, rowsOut: sessionsWritten),
                // The Oura/Fitbit/Garmin parser drops unusable rows upstream in StrandImport; the app map
                // keeps every day/sleep, so the reject signal at this seam is the day-delta below.
                ImportTrace.rejectLine(droppedRows: 0, skippedSpans: result.summary.skippedSpans),
                ImportTrace.dayDeltaLine(category: "days", daysMapped: daysMapped, daysPersisted: metricsWritten),
            ]
            trace(lines)
        }
    }

    /// Aura's own scores for an imported source: Charge from each day's night against that device's EARLIER
    /// days, with the strap's whole formula, Effort from its heart rate. One device at a time, because devices
    /// read HRV differently and a pooled baseline would turn a device switch into a false change in the body;
    /// a device's sources are one baseline (`Repository.wearableDevices`: a Fitbit export and the Fitbit read
    /// since). Stored on the source's own rows, so every reader merges them like any other field. A day without
    /// enough behind it stays empty rather than guessed. Reads the whole device, so a later export of the same
    /// device extends the same baseline.
    static func scoreStoredHistory(store: WhoopStore, deviceId: String, heartRate: [WearableHeartPoint] = [],
                                   maxHR: Double? = nil, sex: String = "male") async throws {
        let rows = try await store.dailyMetrics(deviceId: deviceId, from: "0000-01-01", to: "9999-12-31")
        guard !rows.isEmpty else { return }
        let device = Repository.wearableDevices.first { $0.contains(deviceId) } ?? [deviceId]
        var bySource: [String: [String: DailyMetric]] = [deviceId: Dictionary(rows.map { ($0.day, $0) },
                                                                              uniquingKeysWith: { a, _ in a })]
        for source in device where source != deviceId {
            let other = try await store.dailyMetrics(deviceId: source, from: "0000-01-01", to: "9999-12-31")
            if !other.isEmpty { bySource[source] = Dictionary(other.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a }) }
        }
        let deviceDays = Repository.deviceDays(device, bySource)
        let method = PuffinExperiment.effortMethod
        let scored = await Task.detached(priority: .userInitiated) { () -> (rows: [DailyMetric], points: [MetricPoint]) in
            let recoveries = IntelligenceEngine.watchRecoveries(appleRows: deviceDays, allTerms: true)
            let recoveryByDay = Dictionary(recoveries.compactMap { w in w.recovery.map { (w.day, $0) } }, uniquingKeysWith: { _, last in last })
            let heartByDay = Dictionary(grouping: heartRate) { Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval($0.ts))) }
            var out: [DailyMetric] = []
            var points: [MetricPoint] = []
            for row in rows {
                var strain: Double?
                if let beats = heartByDay[row.day]?.sorted(by: { $0.ts < $1.ts }) {
                    let samples = beats.map { HRSample(ts: $0.ts, bpm: $0.bpm) }
                    // The day's worn time, which the merge compares with the strap's (`Repository.dayOwners`).
                    points.append(MetricPoint(day: row.day, key: DayEnergy.dayWornSecondsKey,
                                              value: Calories.wornSeconds(samples)))
                    if row.strain == nil {
                        let rest = row.restingHr.map(Double.init) ?? StrainScorer.defaultRestingHR
                        strain = DayStrainScorer.score(samples, maxHR: maxHR, restingHR: rest, method: method, sex: sex, day: row.day)
                        // A zero here is a part-day of readings, not a day without effort.
                        if let measured = strain, measured <= 0 { strain = nil }
                    }
                }
                let recovery = recoveryByDay[row.day]
                guard recovery != nil || strain != nil else { continue }
                if let recovery { points.append(MetricPoint(day: row.day, key: "recovery", value: recovery)) }
                if let strain { points.append(MetricPoint(day: row.day, key: "strain", value: strain)) }
                out.append(DailyMetric(day: row.day, totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil,
                                       disturbances: nil, restingHr: nil, avgHrv: nil, recovery: recovery, strain: strain,
                                       exerciseCount: nil).fillingNilFields(from: row))
            }
            return (out, points)
        }.value
        if !scored.rows.isEmpty { _ = try await store.upsertDailyMetrics(scored.rows, deviceId: deviceId) }
        if !scored.points.isEmpty { try await store.upsertMetricSeries(scored.points, deviceId: deviceId) }
    }

    /// Asleep fraction of in-bed time, from the daily stage minutes (when the export gave no efficiency).
    /// The Mi Fitness import uses it too.
    static func sleepEfficiency(total: Double?, awake: Double?) -> Double? {
        guard let total, total > 0 else { return nil }
        let awake = awake ?? 0
        let inBed = total + awake
        return inBed > 0 ? min(1, total / inBed) : nil
    }

    /// Asleep fraction from the hypnogram segments (non-wake ÷ in-bed span). The Mi Fitness import uses it too.
    static func efficiency(segs: [[String: Any]], start: Int, end: Int) -> Double? {
        guard end > start, !segs.isEmpty else { return nil }
        var asleep = 0
        for seg in segs {
            guard let s = seg["start"] as? Int, let e = seg["end"] as? Int,
                  let stage = seg["stage"] as? String, !SleepStageVocabulary.isWake(stage) else { continue }
            asleep += max(0, e - s)
        }
        return min(1, Double(asleep) / Double(end - start))
    }
}
