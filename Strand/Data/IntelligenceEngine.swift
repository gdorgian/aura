import Dispatch
import Foundation
import Observation
import WhoopProtocol
import WhoopStore
import StrandAnalytics

/// On-device "intelligence": computes recovery / day-strain / sleep from the raw strap streams using
/// a weighted model (HRV vs personal baseline ~60%, resting HR ~20%, sleep ~15%,
/// respiration ~5%; strain 0–21 from cardiovascular load). This is what makes NOOP independent of
/// WHOOP's cloud , for any day the strap collected raw data with NOOP connected, NOOP scores it
/// itself rather than relying on the values WHOOP computed in the imported CSV.
/// A flag the main actor sets and the off-actor day loop reads.
private final class RescoreQueuedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set(_ newValue: Bool) { lock.withLock { value = newValue } }
}

@MainActor
@Observable
final class IntelligenceEngine {
    /// Minimum raw HR samples a day needs before it is scored at all. Mirrors the Kotlin
    /// `IntelligenceEngine.MIN_HR_SAMPLES`, which has been a named constant there while this side carried
    /// the literal in more than one place — so a threshold change had to find every copy on this platform
    /// and exactly one on the other.
    /// Spelled `IntelligenceEngine.minHrSamples` at both use sites rather than `Self.` — both are inside
    /// the `Task.detached` @Sendable closure, and the explicit type name cannot raise a dynamic-`Self` or
    /// closure-capture question there. No app-target Swift compiles outside app-build, so the boring form
    /// is worth the few characters.
    static let minHrSamples = 200

    private let dayCycleCache = DayCycleIntelligenceIntegration.Cache(kept: "cycles")
    private let repo: Repository
    private let profile: ProfileStore
    /// The CANONICAL id under whose `-noop` sibling this engine WRITES the computed daily rows, and from
    /// which it reads the imported-only baseline (`hist`). STABLE on "my-whoop", it must NOT follow the
    /// active strap, or a remove+re-add would orphan the computed history banked under the canonical id
    /// (the #814 follow-up union model). The engine still reads + scores a re-added strap's RAW streams:
    /// per-day owner resolution (`resolveDayOwner`) reads the registry's OWN active id directly (`regActiveId`
    /// below) and pulls each day's raw under the resolved owner, then persists the result to this STABLE
    /// canonical `-noop` sibling. The Repository's union read then surfaces both the canonical computed
    /// history and the active strap's live data together. So this never moves after construction.
    private let deviceId: String

    var results: [Computed] = []      // newest first
    var computing = false
    var note: String?

    /// #899-A re-arm: a `force: true` recompute (a post-backfill rescore AppModel kicks off after a sync)
    /// that arrives while an idle-tick pass already holds the `computing` lock would otherwise be SILENTLY
    /// dropped, so a freshly-synced night intermittently never gets re-scored until the next cycle and Today
    /// falls back to the last scored day. Instead the dropped force sets this flag; the in-flight pass's
    /// `defer` re-invokes `analyzeRecent(force: true)` ONCE when it clears. A single re-arm (the flag is
    /// cleared BEFORE the re-invoke) bounds it to one extra pass , no recompute storm.
    @ObservationIgnored private var pendingForcedRescore = false
    /// `pendingForcedRescore` as the off-actor day loop can read it, so a stale pass stops early.
    private let rescoreQueued = RescoreQueuedFlag()
    /// Uptime the pass holding `computing` started at, and how many days it covers; nil when none is running.
    @ObservationIgnored private var runningPassStart: UInt64?
    @ObservationIgnored private var runningPassDays = 0
    /// #899 heal bound: true while the last heal already re-armed a rescore, so a heal firing again on
    /// the very next pass cannot re-arm a second time (the Android twin is hard-bounded to exactly one
    /// re-pass; this mirrors it). Reset by any pass whose heal finds nothing, restoring the budget.
    @ObservationIgnored private var healRearmedThisCycle = false

    /// #1005 BATTERY: in-memory per-day reuse for `analyzeRecent`'s pass-1 loop, keyed by day → (per-day
    /// cache key, the scored `DayScan`). On a heavy user (21 nights, ~178 k HR rows/night, a 1.26 GB store)
    /// every `newData` re-score re-read *every* night's raw streams and re-ran `analyzeDay`, even though a
    /// post-offload only ever adds rows to the 1–2 most-recent days — median ~4.6 min / pass, all CPU, fired
    /// back-to-back through an offload storm. Pass 1 already keeps only each night's small result (NOT the
    /// raw streams) and every field except recovery is baseline-independent, so a night whose scored inputs
    /// are unchanged since it was last scored re-produces a byte-identical `DayScan`: reuse it and skip the 7
    /// stream reads + `analyzeDay`. FAIL-SAFE — a miss, any un-cacheable owner, any active Test-Centre
    /// trace, or a config change all fall through to the identical full path; the cache only ever skips the
    /// analyzeDay STAGE, so pass 2 (baselines, recovery recompute, stale-day eviction, heal) is byte-
    /// unaffected and there is no banking / data-loss surface. Per-device; kept across launches by `KeptScans`,
    /// never crosses `.noopbak`. The engine is a single long-lived instance (AppModel), so this survives the
    /// storm's back-to-back passes the drain is made of. See `AnalyzeRecentDayCache` (StrandAnalytics).
    @ObservationIgnored private var dayScanCache: [String: (key: String, scan: DayScan)] = [:]
    /// Whether this process has read the scans kept from an earlier launch (`KeptScans`), and the day keys
    /// and settings signature now on disk, so a pass that changed nothing writes nothing.
    @ObservationIgnored private var dayScanCacheRead = false
    @ObservationIgnored private var dayScanCacheKept: (config: String, keys: [String: String]) = ("", [:])
    /// UserDefaults key holding the persisted `stepsMotionCache` payload. Versioned in the key as well as
    /// in the payload header so a format change cannot even be read, let alone half-parsed.
    private static let stepsMotionCacheDefaultsKey = "analyzeRecent.stepsMotionCache.v1"
    /// The highest gravity rowid the steps fold has seen, so the next pass probes only days new rows touched.
    private static let stepsGravityMarkKey = "analyzeRecent.stepsGravityMark.v1"
    /// Where the pass keeps its own two marks and the steps-motion cache. Every pass writes them and no view
    /// reads them, and a write to `UserDefaults.standard` redraws every view holding an `@AppStorage`: 127 tile
    /// redraws on Today and both hidden tab pages per pass, changed value or not (phone log, 9 Dec 2026).
    nonisolated static let marks = UserDefaults.bookkeeping(moving: [analyzeWatermarkKey, stepsGravityMarkKey,
                                                                              stepsMotionCacheDefaultsKey])
    /// Whether this process has already seeded `stepsMotionCache` from `stepsMotionCacheDefaultsKey`. The
    /// read happens once per process, not once per pass: after the first pass the in-memory cache is at
    /// least as fresh as the payload, so re-reading it could only ever put back what we just pruned.
    @ObservationIgnored private var stepsMotionCacheLoaded = false
    /// The payload currently in UserDefaults, so an unchanged cache does not rewrite it. A pass that reused
    /// every day renders the string it read, and the passes that do so are the back-to-back ones an offload
    /// storm is made of — writing ~4 KB on each of them to store what is already there is the cost this
    /// avoids. Not an assumption about what the store does with an identical value: it simply is not asked.
    @ObservationIgnored private var stepsMotionCachePersisted = ""
    /// Per-day steps-calibration motion folds, `[day: (key, motion)]`, keyed by `StepsMotionCache.cacheKey`.
    /// In-memory and per-process exactly like `dayScanCache`; see `StepsMotionCache` for why this one needs
    /// no config signature. Pruned to the calibration window each pass so it cannot grow without bound.
    @ObservationIgnored private var stepsMotionCache: [String: (key: String, motion: Double)] = [:]
    /// The scoring-config signature the `dayScanCache` entries were produced under (profile / baselines1 /
    /// tz / stager toggles). Those feed `analyzeDay` but are pass-global, not in the per-day key, so when the
    /// current pass's signature differs every cached scan is potentially stale and the whole cache is dropped.
    /// Empty until the first pass.
    @ObservationIgnored private var dayScanCacheConfigSig = ""

    /// Names of the config-signature fields, in the exact order `dayCacheConfigSig` builds them.
    ///
    /// Kept beside the reader rather than at the construction site so that site stays a plain value list.
    /// The cost is that the two must stay in step, which `changedConfigField` refuses to guess about when
    /// they are not. Kotlin twin: `IntelligenceEngine.DAY_CACHE_CONFIG_FIELDS`.
    ///
    /// `nonisolated` for the same reason the reader below is: the engine is @MainActor, so a plain
    /// `static let` inherits that isolation, and neither a nonisolated function nor a synchronous test
    /// could then touch it. `[String]` is Sendable, so sharing it is safe.
    /// `daily` with the day's sessions added, by the local day each one started on. Only sessions the
    /// wearer started, logged, imported or confirmed count (5 Nov 2026): a detected activity waits for an
    /// answer, and its heart rate is already in the day's own value, so a discarded one still counts as
    /// effort, just not as an activity.
    nonisolated static func heldUpByWorkouts(_ daily: DailyMetric, workouts: [WorkoutRow],
                                             tzOffsetSeconds: Int, method: StrainScorer.Method) -> DailyMetric {
        let own = ownWorkoutStrains(day: daily.day, workouts: workouts, tzOffsetSeconds: tzOffsetSeconds)
        let held = DayStrainScorer.holding(daily.strain, workouts: own, method: method)
        guard let strain = held, strain != daily.strain else { return daily }
        return DailyMetric(day: daily.day, totalSleepMin: daily.totalSleepMin, efficiency: daily.efficiency,
            deepMin: daily.deepMin, remMin: daily.remMin, lightMin: daily.lightMin,
            disturbances: daily.disturbances, restingHr: daily.restingHr, avgHrv: daily.avgHrv,
            recovery: daily.recovery, strain: strain, exerciseCount: daily.exerciseCount,
            spo2Pct: daily.spo2Pct, skinTempDevC: daily.skinTempDevC, respRateBpm: daily.respRateBpm,
            steps: daily.steps, activeKcalEst: daily.activeKcalEst, spo2Red: daily.spo2Red,
            spo2Ir: daily.spo2Ir, avgSdnn: daily.avgSdnn,
            skinTempC: daily.skinTempC, sleepHrOnly: daily.sleepHrOnly)
    }

    /// The strain of each session the wearer owns that started on `day` (`heldUpByWorkouts`).
    nonisolated static func ownWorkoutStrains(day: String, workouts: [WorkoutRow], tzOffsetSeconds: Int) -> [Double?] {
        let format = DateFormatter()
        format.dateFormat = "yyyy-MM-dd"
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: tzOffsetSeconds)
        return workouts.filter { row in
            WorkoutSource.classify(row.source) != .detected
                && format.string(from: Date(timeIntervalSince1970: TimeInterval(row.startTs))) == day
        }.map(\.strain)
    }

    /// The 5.0/MG extra fields recorded inside these sessions, each second once. The nights only: the scoring
    /// window is 54 hours, about seven times the rows.
    nonisolated static func auxAsleep(_ sessions: [SleepSession], owner: String, store: WhoopStore) async -> [V18AuxSample] {
        var out: [V18AuxSample] = []
        var next = Int.min
        for s in sessions.sorted(by: { $0.start < $1.start }) where s.end >= next {
            out += (try? await store.v18AuxSamples(deviceId: owner, from: max(s.start, next), to: s.end)) ?? []
            next = s.end + 1
        }
        return out
    }

    nonisolated static func strapModel(_ id: String, in devices: [PairedDevice]) -> String {
        devices.first { $0.id == id }.map(\.model).flatMap { $0.isEmpty ? nil : $0 } ?? "unknown"
    }

    /// The night by both readings of byte 82, from one read of its rows.
    nonisolated static func heldSpo2Nights(day: String, sessions: [SleepSession], aux: [V18AuxSample],
                                           strap: String) -> [HeldSpo2Night] {
        var out: [HeldSpo2Night] = []
        if let c = AnalyticsEngine.nightlySpo2CandidateMean(sessions, aux: aux) {
            out.append(HeldSpo2Night(day: day, percent: c.exact, readings: c.samples, strap: strap,
                                     method: HeldSpo2Night.byte82Mean))
        }
        if let w = AnalyticsEngine.nightlySpo2WindowMean(sessions, aux: aux) {
            out.append(HeldSpo2Night(day: day, percent: w.mean, readings: w.validWindows, strap: strap,
                                     method: HeldSpo2Night.byte82Window))
        }
        return out
    }

    /// Set once the raw nights from before the scoring window were held. v2: by the window rule as well.
    private static let heldSpo2OldNightsKey = "intelligence.heldSpo2.oldNights.v2.done"

    /// Hold the pass's blood-oxygen nights, and once also the nights older than its window whose raw rows are
    /// still kept: retention counts rows, not days, so a strap worn now and then has some.
    private func holdSpo2(_ scored: [HeldSpo2Night], store: WhoopStore, devices: [PairedDevice], scoredFrom: Int) async {
        let older = Self.marks.bool(forKey: Self.heldSpo2OldNightsKey) ? [] : await Self.olderHeldSpo2(
            store: store, computedId: deviceId + "-noop", devices: devices, before: scoredFrom)
        do {
            try await store.holdSpo2Nights(older + scored)
            Self.marks.setIfChanged(true, forKey: Self.heldSpo2OldNightsKey)
        } catch {
            diagnosticSink?("re-score: blood-oxygen nights not held (\(error))", nil)
        }
    }

    private nonisolated static func olderHeldSpo2(store: WhoopStore, computedId: String, devices: [PairedDevice],
                                                  before: Int) async -> [HeldSpo2Night] {
        var best: [String: HeldSpo2Night] = [:]   // by day and method
        for device in devices {
            guard let oldest = try? await store.oldestV18AuxTs(deviceId: device.id), oldest < before else { continue }
            let nights = (try? await store.sleepSessions(deviceId: computedId, from: oldest, to: before - 1, limit: 1_000)) ?? []
            let byDay = Dictionary(grouping: nights.filter { $0.endTs < before }) {
                AnalyticsEngine.dayString($0.endTs, offsetSec: TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval($0.endTs))))
            }
            for (day, blocks) in byDay {
                let spans = blocks.map { SleepSession(start: $0.startTs, end: $0.endTs, efficiency: 0, stages: [],
                                                         restingHR: nil, avgHRV: nil) }
                for night in heldSpo2Nights(day: day, sessions: spans,
                                            aux: await auxAsleep(spans, owner: device.id, store: store),
                                            strap: strapModel(device.id, in: devices))
                where night.readings > best["\(day)|\(night.method)"]?.readings ?? 0 {
                    best["\(day)|\(night.method)"] = night
                }
            }
        }
        return Array(best.values)
    }

    nonisolated static let dayCacheConfigFields: [String] = [
        "hrvBaseline", "rhrBaseline", "age", "sex", "stepTicksPerStep", "weightKg", "heightCm", "maxHROverride",
        "tzOffset",
        "experimentalSleepV2", "motionAwareWake", "deepHrvWindow",
        "effortMethod", "dayCycleMode", "dailyStrainRecipe", "dismissedWorkouts",
    ]

    /// Which config field(s) moved between two signatures, for the `configDropped` tally.
    ///
    /// `configDropped` said a 21-day re-score happened because the pass-global config changed, and stopped
    /// there. A field log pointed at a rolling BASELINE as the likeliest mover, but naming it from the
    /// outside is a guess; this names it from the data.
    ///
    /// Never guesses: "first" on the first drop of a process, because the signature starts EMPTY rather
    /// than nil and there is nothing to diff against, and "unknown" when the two signatures do not have
    /// the field count this list describes, because a mislabelled field sends a reader somewhere the data
    /// never pointed.
    ///
    /// `nonisolated` because it is a pure function of its arguments: the engine is @MainActor, and without
    /// this the rule would inherit that isolation and could not be driven from a synchronous test.
    /// Kotlin twin: `IntelligenceEngine.changedConfigField`.
    nonisolated static func changedConfigField(previous: String, current: String) -> String {
        if previous.isEmpty { return "first" }
        let a = previous.split(separator: "|", omittingEmptySubsequences: false)
        let b = current.split(separator: "|", omittingEmptySubsequences: false)
        guard a.count == b.count, b.count == dayCacheConfigFields.count else { return "unknown" }
        let moved = b.indices.filter { a[$0] != b[$0] }.map { dayCacheConfigFields[$0] }
        return moved.isEmpty ? "none" : moved.joined(separator: "+")
    }

    /// Who supplies the dashboard headline for a By-Day row. The By-Day card always shows NOOP's OWN
    /// on-device numbers, but the WHOLE-DASHBOARD value for the same day can come from an IMPORTED row
    /// that won the per-day merge (imports win field-by-field over computed , see Repository.mergeDaily).
    /// We resolve the REAL provenance so the card's badge tells a strap-scored night apart from an
    /// imported one, instead of always claiming "NOOP-computed". (Sleep overhaul §2.6 honesty fix.)
    /// The `stages=` token of the per-day sleep diagnostic line (#386): `<deep>+<rem>+<light>=<sum>` in
    /// rounded minutes when the day carries a full banked stage split, `nil` when any component is
    /// absent (an unstaged night, or an imported day that only brought a total). The sum is printed
    /// rather than left to the reader so a rollup-vs-stages divergence — the exact identity a "homepage
    /// disagrees with the Sleep tab" report hinges on — is a one-line visual check against the
    /// `totalSleepMin=` field beside it. Pure; mirrors the Android `sleepStagesLogToken` byte-for-byte.
    static func sleepStagesLogToken(deep: Double?, rem: Double?, light: Double?) -> String {
        guard let deep, let rem, let light else { return "nil" }
        return "\(Int(deep.rounded()))+\(Int(rem.rounded()))+\(Int(light.rounded()))=\(Int((deep + rem + light).rounded()))"
    }

    enum DaySource: Equatable {
        /// NOOP scored this day itself from the raw strap streams; no import covers it.
        case computed
        /// A WHOOP export covers this day and wins the dashboard merge.
        case whoopImport
        /// An Apple Health import covers this day and wins the dashboard merge.
        case appleHealth

        /// The badge shown on the By-Day card. Brand wording matches the rest of the app
        /// (SleepView "On-device"/"Whoop", Today "Apple Health"). NO em-dashes.
        var badge: String {
            switch self {
            case .computed:    return String(localized: "On-device")
            case .whoopImport: return "Whoop"
            case .appleHealth: return "Apple Health"
            }
        }

        /// The short token for the per-day strap-log diagnostic (privacy-safe; no device ids leak).
        var logToken: String {
            switch self {
            case .computed:    return "computed"
            case .whoopImport: return "imported:whoop"
            case .appleHealth: return "imported:apple"
            }
        }

        /// Resolve a day's provenance from the imported day-key sets. A WHOOP export covering the day
        /// WINS the dashboard merge over our computed row (imports win field-by-field , Repository
        /// .mergeDaily), so it takes precedence; Apple Health is next; otherwise the day is purely
        /// computed. WHOOP-over-Apple matches the merge's source priority (whoopImport 0 < appleHealth 2
        /// in DailyMetricSource.vitalPriority). Pure + set-based so it's unit-tested directly and is the
        /// SAME logic `analyzeRecent` ships. Mirrors the Android `IntelligenceEngine.daySourceToken`. (§2.6)
        static func classify(day: String, importedWhoopDays: Set<String>,
                             appleHealthDays: Set<String>) -> DaySource {
            if importedWhoopDays.contains(day) { return .whoopImport }
            if appleHealthDays.contains(day) { return .appleHealth }
            return .computed
        }
    }

    /// One day's off-actor scan output (FIX 1). Carries the pure `AnalyticsEngine.DayResult` produced by
    /// the off-main scan loop plus the pre-computed RHR floor-vs-mean diagnostic line (#691) , computed
    /// inside the detached task from pure inputs so the main actor can replay it through the
    /// MainActor-bound `diagnosticSink` in the SAME per-day order. Deliberately NOT marked `Sendable`:
    /// its `AnalyticsEngine.DayResult` member isn't formally `Sendable` either, and the per-day loop ALREADY
    /// returned a `DayResult` across the `Task.detached` boundary under this project's `minimal` strict-
    /// concurrency setting (SWIFT_STRICT_CONCURRENCY: minimal, Swift 5 mode) , this wraps the same value
    /// type the same way, so it crosses the boundary identically.
    private struct DayScan: Codable {
        let result: AnalyticsEngine.DayResult
        let rhrLine: String?
        /// #1943 measure-only bin-population line (see `SleepStager.rhrBinGateLogLine`); nil on a clean
        /// night, replayed with `rhrLine` so the two read together.
        let rhrBinLine: String?
        /// #1331 respiratory diagnostic line (see `respRateLogLine`); replayed with `rhrLine`.
        let respLine: String?
        /// CAPTURE-B (#814/#799): the resolved READ owner id this day was scored from, and how many HR rows
        /// that owner returned for the night window, carried out of the off-actor loop so the main-actor
        /// fold can emit the universal `dayOwner …` self-diagnostic line (it needs the registry active id +
        /// provenance sets, which are resolved on the main actor).
        let readOwner: String
        let hrRows: Int
        /// #195: the ALWAYS-ON whole-night HRV cleaning summary (`hrv diag …`), built off the main actor
        /// where `rr` is in scope and replayed through `diagnosticSink` in pass 2 (which is main-actor
        /// isolated). nil when the night has no in-sleep R-R.
        let hrvDiag: String?
        /// #103/queue-11a: the night's SpO₂ candidate, worked out on every scored night. A WHOOP owner gets the
        /// `spo2_candidate_82` V18Aux byte mean; an Oura owner gets the ring's ceiling@100 `0x6F` mean
        /// (`AnalyticsEngine.nightlySpo2CeilingMean`, queue 11a). nil when the night has no in-band reading for
        /// its owner's device. Pass 2 holds it out of sight (`WhoopStore.holdSpo2Nights`), and writes it to
        /// metricSeries as "spo2_candidate" under the "-noop" device ID only while the display toggle is ON.
        let heldSpo2: HeldSpo2Night?
        /// The same WHOOP night by the window rule: held beside `heldSpo2`, and never shown.
        let heldSpo2Window: HeldSpo2Night?
        /// #1118: whether this night's in-sleep R-R is OVER-COUNTED (`crossSecondOverCount` /
        /// `sameSecondOverCount`) — the WHOOP-4.0 two-optical-channel artifact that inflates R-R and
        /// contaminates the displayed HRV. nil when the night has no in-sleep R-R (no HRV to caveat).
        /// Persisted to metricSeries as "hrv_rr_overcount" (1/0) in pass 2 so the HRV card can flag the
        /// reading "unverified" until the de-dup fix lands. Same verdict the always-on `hrv diag` logs.
        let hrvOverCounted: Bool?
        /// #1169 SHADOW METRIC: the primary-session MEAN resting HR (PrimarySessionRestingHR, #1174) for this
        /// day, computed off the main actor beside the shipped nightly HR FLOOR (`daily.restingHr`). nil when
        /// no session clears the coverage gate. Written to metricSeries as "rhr_primary_session" in pass 2 —
        /// instrumentation only, never shown and never fed to any score.
        let primarySessionRHR: Double?
        /// #1169 coverage inputs for the shadow mean above (valid-sample count + primary-session duration),
        /// written as "rhr_primary_session_valid_samples" / "rhr_primary_session_duration_s" in pass 2. nil
        /// in lockstep with `primarySessionRHR`.
        let primarySessionRHRCoverage: PrimarySessionRestingHR.Coverage?
    }

    /// Exact pre-upgrade R-R-derived cells retained only while an unlabelled WHOOP 5 window is withheld.
    private struct LegacyScoreSnapshot {
        let avgHrv: Double
        let recovery: Double?
        let respRateBpm: Double?
        let avgSdnn: Double?
        let recoverySource: String?
    }

    struct Computed: Identifiable {
        let day: String
        let recovery: Double?
        let strain: Double?
        let sleepMin: Double?
        let hrv: Double?
        let rhr: Int?
        /// REAL provenance of the day's dashboard headline (computed vs an import that won the merge), so
        /// the By-Day badge is honest. Defaults to `.computed` (the engine always writes a computed row);
        /// set per day from the imported day-key sets resolved in `analyzeRecent`.
        var source: DaySource = .computed
        /// Charge (recovery) confidence for the day. Defaults `.solid` for a strap-scored night (the gauge
        /// already gates on the HRV baseline being usable); the Apple-Watch fold below sets this to the
        /// `WatchRecovery` confidence so a watch-only recovery reads "calibrating" until it has enough nights.
        var confidence: ScoreConfidence = .solid
        /// SHARED CONTRACT (engine <-> UI): the ordered "what shaped it" Charge driver list, biggest mover
        /// first. One row per term that actually fed the score (`RecoveryScorer.chargeDrivers`); empty when
        /// there is no score (cold-start) or for a non-strap row whose drivers we don't recompute. The UI
        /// renders one row per driver under the Charge ring and gates gracefully when this is empty.
        var drivers: [ChargeDriver] = []
        /// The night's skin temperature expressed as a RELATIVE deviation from the personal baseline
        /// (`RecoveryScorer.skinTempRelative`), or nil when no deviation is available. Surfaced as
        /// "+0.3 C vs your normal" with a relative tier tag; never a fake clinical absolute.
        var skinTempRel: SkinTempRelative? = nil
        var id: String { day }

        func withLegacyScore(hrv: Double, recovery: Double?) -> Computed {
            Computed(day: day, recovery: recovery, strain: strain, sleepMin: sleepMin, hrv: hrv, rhr: rhr,
                     source: source, confidence: confidence, drivers: drivers, skinTempRel: skinTempRel)
        }
    }

    /// Optional sink for the per-day scoring diagnostic, fed line-by-line into the SAME shareable strap
    /// log the user already exports (PII-scrubbed by `LiveState.append(log:)`). Defaults to nil so the
    /// engine stays testable with no UI. Each line is a concise, counts-only summary ("sleep day=…
    /// totalSleepMin=… matched=… source=…") so the next bug report ships proof of what was computed per
    /// day, addressing the project's log-failures-not-successes blind spot and the data needed to settle
    /// "Rest repeats across days". (Sleep overhaul §2.5.)
    /// `AppModel` wires it to `live.append(log:domain:)`. Each line is a concise, counts-only summary,
    /// optionally tagged with the TestDomain so the Sleep/Battery emitters land under their profile tag.
    @ObservationIgnored var diagnosticSink: ((String, TestDomain?) -> Void)?

    init(repo: Repository, profile: ProfileStore, deviceId: String) {
        self.repo = repo; self.profile = profile; self.deviceId = deviceId
    }

    // NOTE (#814 union-model follow-up): the engine intentionally has NO `adoptActiveDeviceId`. Its write
    // target (`deviceId + "-noop"`) and imported-baseline read (`hist` under `deviceId`) stay STABLE on the
    // canonical "my-whoop" so a remove+re-add never orphans the computed history. The active strap's raw is
    // still read + scored per day via `resolveDayOwner` (which uses the registry's own active id), and the
    // result lands on the canonical `-noop` sibling; the Repository unions the canonical history with the
    // active strap's live data at read time.

    /// The ONE place Body Age inputs are aggregated, so the headline and its breakdown cannot disagree.
    ///
    /// They did once: the breakdown meaned every input while the headline medianed resting HR and HRV,
    /// so a single outlier night pulled them apart. Resting HR and HRV are MEDIANED (robust to one bad
    /// night); sleep and steps are MEANED.
    ///
    /// `vo2max` is whatever the same pass wrote to `vo2max_est`. Its reference is the population
    /// age/sex norm, never either model's own reference person, so the comparison measures the wearer
    /// rather than cancelling the estimator's terms. Absent a VO₂max the whole term drops out: a fitness
    /// input with no reference is not evidence.
    nonisolated static func vitalityInputs(days: [DailyMetric], age: Double, sex: String,
                                           vo2max: Double?,
                                           sleepSessions: [(start: Int, end: Int)] = []) -> VitalityEngine.Inputs {
        let nights = days.compactMap { $0.totalSleepMin }.map { $0 / 60.0 }.filter { $0 > 0 }
        let hrvs = days.compactMap { $0.avgHrv }
        let rhrs = days.compactMap { $0.restingHr }.map(Double.init)
        let steps = days.compactMap { $0.steps }.map(Double.init)
        func mean(_ xs: [Double]) -> Double? { xs.isEmpty ? nil : xs.reduce(0, +) / Double(xs.count) }
        return VitalityEngine.Inputs(
            chronoAge: age,
            restingHR: rhrs.isEmpty ? nil : medianOf(rhrs),
            restingHRNorm: VitalityEngine.restingHRNorm(forAge: age, sex: sex),
            vo2max: vo2max,
            expectedVO2max: vo2max.map { _ in VitalityEngine.vo2maxNorm(forAge: age, sex: sex) },
            sleepHours: mean(nights),
            // Prefer the real Sleep Regularity Index over the duration proxy. The proxy measures
            // `1 − CV` over nightly LENGTHS, so a wearer who sleeps exactly 7.5 h every night scores a
            // perfect 1.0 whether they start at 23:00 or alternate 23:00 and 04:00 — it cannot see the
            // thing regularity means. SRI compares each minute's asleep/awake state with the same minute
            // 24 h later, which is what catches a shifted weekend. It needs a week of session timing, so
            // the proxy remains the fallback rather than being deleted.
            sleepConsistency: SleepRegularity.observedConsistency(sessions: sleepSessions)
                ?? VitalityEngine.sleepConsistency(nightlyHours: nights),
            rmssd: hrvs.isEmpty ? nil : medianOf(hrvs),
            rmssdNorm: VitalityEngine.rmssdNorm(forAge: age),
            steps: mean(steps),
            nightsObserved: nights.count)
    }

    /// Each day's nap minutes (`SleepNightDecode.napSleepMinutesSplit`), a nap before the day's main sleep under
    /// the day before. A block a later day's night also holds is
    /// that night's: the evening block of a night split across midnight is grouped into the next day's night
    /// (`SleepStageTotals.bridgedNightGroups` in `analyzeDay`), while the day before, which reads only to its own
    /// midnight, sees it alone. Counted on both, it was sleep twice (review 20 Dec 2026).
    nonisolated static func napMinutesByDay(_ nights: [(day: String, sessions: [CachedSleepSession])],
                                            habitualMidsleepSec: Int?) -> [String: Double] {
        var out: [String: Double] = [:]
        for night in nights {
            let own = night.sessions.filter { s in
                !nights.contains { later in
                    later.day > night.day && later.sessions.contains { $0.startTs < s.endTs && s.startTs < $0.endTs }
                }
            }
            let naps = SleepNightDecode.napSleepMinutesSplit(own, habitualMidsleepSec: habitualMidsleepSec)
            out[night.day, default: 0] += naps.after
            if naps.before > 0, let dayBefore = SleepNeed.dayBefore(night.day) { out[dayBefore, default: 0] += naps.before }
        }
        return out
    }

    /// Median of a list (0 when empty) , used to denoise the 7-day resting-HR for Fitness Age.
    nonisolated static func medianOf(_ xs: [Double]) -> Double {
        guard !xs.isEmpty else { return 0 }
        let s = xs.sorted(); let n = s.count
        return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
    }

    /// The per-day RHR floor-vs-mean diagnostic line (#691). NOOP's `floor` is the resting
    /// HR , the lowest SUSTAINED 5-min in-bed level (SleepStager picks the min 5-min rolling-mean HR per
    /// session, the day takes the .min() across them) , whereas a "sleeping HR" app reports the night MEAN
    /// over the whole asleep span. The mean always sits at-or-above the floor, so NOOP reading lower is BY
    /// DESIGN, not a bug; logging both makes a "NOOP RHR is lower than my other app" report explainable
    /// from the strap log. `inBedBpms` is the bpm of every HR sample inside a matched in-bed session (the
    /// SAME span the floor came from, so the two numbers are directly comparable). Empty in-bed → nightMean
    /// is "nil". Counts/bpm only , no timestamps or PII. Pure so it's unit-tested directly and is the SAME
    /// line `analyzeRecent` ships. Byte-identical to the Android `rhrFloorMeanLogLine`.
    /// #1331 diagnostic line: the night's computed respiratory rate (breaths/min) or "nil".
    ///
    /// When the rate is nil the line now carries WHY, because "nil" on its own sent an investigation
    /// across two subsystems to find out. The RSA estimate needs per-beat-accurate R-R, so
    /// `HRVAnalyzer.beatValuesAreTrustworthy` refuses a stream whose intervals are not beat-to-beat
    /// measurements — and on a WHOOP 4.0 carrying the #1008/#1118 over-count that gate is what empties
    /// the card, on nearly every night, silently. Printing the fraction beside the boundary turns
    /// "Respiratory: No data" from a mystery into a reading.
    ///
    /// It distinguishes the two cases rather than asserting one: below the boundary the gate refused the
    /// R-R; at or above it the gate passed and the cause is one of the estimator's other exits (too few
    /// beats, too short a span, too coarse a grid), which this deliberately does not guess between.
    /// Omitting `beatAccurate` restores the original one-field line exactly, so a night that never
    /// reached the HRV block reads as it always did.
    ///
    /// Byte-identical to the Android `respRateLogLine`.
    nonisolated static func respRateLogLine(day: String,
                                            respRateBpm: Double?,
                                            beatAccurate: Double? = nil,
                                            rrIntegrity: String? = nil) -> String {
        let base = "resp day=\(day) rpm=\(respRateBpm.map { String(format: "%.1f", $0) } ?? "nil")"
        guard respRateBpm == nil, let beatAccurate else { return base }
        // "NaN" explicitly rather than via %.2f: C-style %f renders a non-finite as "nan" while the
        // JVM renders it "NaN", so leaving it to the formatter would make the twin lines differ on
        // exactly the input the gate treats specially. One spelling, chosen here, on both platforms.
        let acc = beatAccurate.isNaN ? "NaN" : String(format: "%.2f", beatAccurate)
        let gate = String(format: "%.2f", HRVAnalyzer.beatAccuracyMinFraction)
        let integrity = rrIntegrity ?? "unknown"
        if beatAccurate < HRVAnalyzer.beatAccuracyMinFraction {
            return "\(base) beatAccurate=\(acc)<\(gate) rrIntegrity=\(integrity) — RSA gate refused the R-R"
        }
        return "\(base) beatAccurate=\(acc)>=\(gate) rrIntegrity=\(integrity) — gate passed, cause is elsewhere"
    }

    nonisolated static func rhrFloorMeanLogLine(day: String, floor: Int, inBedBpms: [Int]) -> String {
        let meanLog: String = inBedBpms.isEmpty ? "nil"
            : String(Int((Double(inBedBpms.reduce(0, +)) / Double(inBedBpms.count)).rounded()))
        return "rhr day=\(day) floor=\(floor) nightMean=\(meanLog) inBedSamples=\(inBedBpms.count) "
            + "(floor = lowest-sustained = NOOP RHR; mean = sleeping-HR-app number)"
    }

    /// #1244: one line for a day that CLEARED the ≥200-HR gate yet detected NO in-bed session, so the
    /// dashboard shows "HR tracked but no sleep". Today only the summary `sleep day=… totalSleepMin=nil`
    /// rides the log — with no clue WHY, since every other night trace (`rhr`/`rrsample`/`hrv diag`) only
    /// emits once a session exists. This names the raw inputs the stager was handed so the next capture
    /// separates the causes: `grav=0` = no motion offloaded (the in-bed detector can't gate — the WHOOP
    /// 4.0 sparse-motion path has no HR-only fallback); a large `hr` with a night still empty = coverage
    /// gap or the sleep hours fell outside `window`; `provided=` = a persisted hypnogram was (not) available.
    /// The END of the window the sleep pipeline reads for the night that finishes on `dayStart`'s day.
    ///
    /// A PAST day reads through to the next local midnight: the night may end any time before it — late
    /// sleepers, weekend lie-ins, shift workers who wake well after noon. A hard `dayStart + 18h` (6 PM)
    /// bound truncated the read at exactly 18:00 and reported a flat 18:00 wake (#500).
    ///
    /// **#500 follow-up — the half that was left broken.** TODAY kept the 18:00 cap, on the reasoning that
    /// "the store clamps to `now` anyway". That holds only for someone who wakes in the MORNING. A
    /// day-sleeper — asleep ~12:00, awake ~20:00 — is still inside today when they wake, so the cap cut the
    /// read three hours short and reported a flat 18:00 wake for the entire evening. At the next local
    /// midnight the day became PAST, the other branch took over, and the SAME night silently re-scored to
    /// the real time. That is exactly the reported symptom: *"it shows 18:00 every day no matter what time
    /// I wake up, then as soon as it hits 00:01 it updates to the actual wake time."* Not offload lag, not
    /// a stager gate, not clock drift — this bound.
    ///
    /// Today is now capped at `now`, which keeps the only property the old bound was there for — never read
    /// past the present — and is what that original comment already assumed was happening. It stops the
    /// window from asserting that nobody wakes after 6 PM.
    nonisolated static func sleepReadWindowEnd(dayStart: Int, nowLocalMidnight: Int, now: Int) -> Int {
        let nextMidnight = dayStart + 86_400
        return dayStart < nowLocalMidnight ? nextMidnight : min(nextMidnight, now)
    }

    /// The provided session the NO-NIGHT line reports as `providedLongest` / `providedLongestEnd`: the
    /// longest, ties broken by the later END.
    ///
    /// The tie-break is the point. Selecting on duration alone left the OUTPUT undefined whenever two
    /// sessions ran the same length, because `Array.max(by:)` and Kotlin's `maxByOrNull` do not agree on
    /// which of two equal elements they keep, and the field actually printed is the END day. Two equal
    /// sessions ending on different days would then render differently on the two platforms from
    /// identical input, on a line whose whole contract is being byte-identical across them.
    ///
    /// Equal-length sessions are not a corner case: the HR-only spine works in fixed epochs, so
    /// durations are quantised and repeat. Ordering by (duration, end) makes any surviving tie one where
    /// both printed fields are equal anyway, so the output is deterministic even where the choice of
    /// element is not.
    ///
    /// Pure and `nonisolated` so both the picked duration and its day key are unit-tested directly;
    /// byte-identical twin of the Kotlin `longestProvidedForDiag`.
    nonisolated static func longestProvidedForDiag(_ sessions: [SleepSession]) -> SleepSession? {
        return sessions.max(by: { ($0.end - $0.start, $0.end) < ($1.end - $1.start, $1.end) })
    }

    /// Counts, a window length and day keys only — same privacy class as the sibling `sleep day=` line,
    /// no PII. Pure so
    /// it's unit-tested directly; byte-identical to the Android `sleepDetectNoNightLogLine`.
/// Fold the per-day diagnostic lines onto the one channel that already replays them.
    ///
    /// `hrvDiag` is not really "the HRV line" any more — it is the loop-1 diagnostic channel, replayed
    /// on the main actor by splitting on newlines. The Effort funnel rides it for the same reason the
    /// NO-NIGHT line does: built where the inputs are in scope, emitted where the sink is safe to touch.
    nonisolated static func mergedDayDiag(_ hrvDiag: String?, _ extra: [String]) -> String? {
        var parts: [String] = []
        if let hrvDiag, !hrvDiag.isEmpty { parts.append(hrvDiag) }
        parts.append(contentsOf: extra)
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    nonisolated static func sleepDetectNoNightLogLine(day: String, hrCount: Int, rrCount: Int,
                                                      respCount: Int, gravCount: Int, stepCount: Int,
                                                      providedCount: Int, providedEndingOnDay: Int,
                                                      providedLongestMin: Int?,
                                                      providedLongestEndDay: String?,
                                                      windowHours: Int,
                                                      skinCount: Int) -> String {
        // `reason` names WHICH absence this is, because grav=0 is printed but its consequence is not.
        //
        // `no-motion` USED to mean "and therefore nothing further was attempted" — the stager had no
        // HR-only fallback, so no quantity of HR could stage a night. Since #1801 it does: a day with no
        // gravity now also runs `SleepStager.hrOnlySessions`.
        //
        // Which is why grav=0 alone can no longer name the outcome. A 5/MG overnight capture showed this
        // line reading `no-motion` while the HR-only spine on the SAME pass kept four sessions, the
        // longest 311 minutes, and handed them over as `provided=3`. The reader was told nothing could
        // stage a night while the log above said something had. So the no-gravity case splits by whether
        // anything was actually provided:
        //
        //   no-motion                 no gravity, and nothing was provided either
        //   no-motion-provided-unused no gravity, sessions WERE provided, and the night is still empty —
        //                             they went in and no night came out, which is a question about what
        //                             dropped them rather than about the strap
        //
        // Note "provided", not "HR-only". With no gravity `providedSleep` is the HR-only spine's output
        // in the no-hypnogram branch, but it is STORED sessions in the stored-hypnogram one, and from
        // here the two are indistinguishable. Naming the source would repeat the very over-claim this
        // split exists to remove. The `[sleep] hr-only gate` trace is what says which branch ran.
        //
        // With motion present the inputs were there and staging still produced nothing, which remains the
        // case most worth investigating.
        let reason: String
        if gravCount > 0 {
            reason = "staged-none"
        } else {
            reason = providedCount > 0 ? "no-motion-provided-unused" : "no-motion"
        }
        // #1118 follow-up: name any stream that came back AT its read cap. A read that returns exactly the
        // limit is the definition of truncated everywhere else here (`full.count >= limit`), and it is the
        // one thing a reader cannot infer from the counts alone — `grav=192698` looks healthy until you
        // know the cap it is 96% of.
        //
        // GRAVITY is why this exists. HR and R-R ride a SlidingStreamWindow, which counts its own
        // truncations; gravity is a plain read with no counter at all, so a night clipped of its newest
        // motion staged badly and said nothing. That is the difference between "this release fixes your
        // night" and "your offload never ran", and a log could not tell them apart.
        var atCap: [String] = []
        // ONLY the plain reads. Gravity and skin are read whole, so a result of exactly the cap IS the
        // truncation — the same `count >= limit` test used everywhere else here, and neither stream has a
        // counter of its own, which is why this marker exists.
        //
        // HR and R-R are deliberately absent even though their counts are printed. They arrive through
        // `SlidingStreamWindow.rows`, which returns `full.filter { ts in from...to }` — a SLICE of a read
        // that usually spans more than this night. A spliced window that WAS truncated still hands back a
        // slice under the cap, so the marker would silently fail to fire: a false negative on a line whose
        // only value is that its absence means "not clipped". Their exact truncation count is already
        // printed unconditionally once per pass by `WindowedStreamPlan.logLine` (`hrTruncated=`), so
        // nothing is lost by declining to guess it per night.
        //
        // resp and steps are plain reads too, and equally judgeable, but stay unmarked on purpose: neither
        // is a staging input, so clipping one cannot be the reason a night is missing. Their counts are
        // printed as context. The marker answers "did a stream that could explain this get cut short",
        // not "was every read complete".
        if gravCount >= StreamReadCap.gravity { atCap.append("grav") }
        if skinCount >= StreamReadCap.skin { atCap.append("skin") }
        let capNote = atCap.isEmpty ? "" : " atCap=" + atCap.joined(separator: ",")
        // WHERE the provided sessions fall, which `provided=` alone does not say and which is the next
        // question every time this line reads `no-motion-provided-unused`.
        //
        // A session is attributed to a day by where it ENDS (`AnalyticsEngine.analyzeDay`, the
        // `tsInDay(it.end)` filter), so `provided=3` with an empty night means those three ended
        // somewhere else. Without that, the line stops one field short of its own conclusion: a real
        // 5/MG capture showed `provided=3` beside an HR-only spine reporting a 240-minute session, on a
        // night the wearer demonstrably slept, and a reader still could not tell whether the spine had
        // missed the night or the attribution had moved it. Those two want opposite fixes.
        //
        // `providedHere` is the count that DID end on this day, and is therefore the number the night
        // was built from: seeing 0 next to a non-zero `provided` is the whole diagnosis. The longest
        // session and its end day come along because the longest is the one that should have matched,
        // and naming its day says which neighbour absorbed it.
        //
        // Self-checking on purpose: `providedLongestEnd` equal to `day` while `providedHere` is 0 is a
        // contradiction, and points at the filter rather than at the spine.
        //
        // Only when something was actually provided. With `provided=0` the three fields say nothing
        // that `reason=no-motion` has not already said, and the sibling `atCap` note sets the precedent
        // for a suffix that appears only when it carries information.
        let providedNote: String
        if providedCount > 0 {
            providedNote = " providedHere=\(providedEndingOnDay)"
                + " providedLongest=\(providedLongestMin.map(String.init) ?? "nil")"
                + " providedLongestEnd=\(providedLongestEndDay ?? "nil")"
        } else {
            providedNote = ""
        }
        return "sleep-detect day=\(day) NO-NIGHT hr=\(hrCount) rr=\(rrCount) resp=\(respCount) "
            + "grav=\(gravCount) skin=\(skinCount) steps=\(stepCount) provided=\(providedCount)"
            + providedNote + " "
            + "window=\(windowHours)h reason=\(reason)" + capNote
    }

    /// #674/#1244: the "sleep total with no matched session" divergence line. A COMPUTED day whose fresh
    /// scoring pass matched ZERO detected sleep sessions yet still carries a non-nil totalSleepMin — the
    /// value comes from a folded edited/hand-logged block (sleepEditedDaily) on a day the detector staged
    /// nothing (often a day absorbed into a neighbour's coupled window, so it never got its own pass). That
    /// total leaks to Today/Coupled while the Sleep tab (session-backed) shows nothing. `editFold` = how
    /// many edited/manual rows folded a total onto this session-less day, so the next capture proves whether
    /// it's an orphaned edit. Counts only, no PII. Pure; byte-identical to the Kotlin `sleepDivergenceLogLine`.
    nonisolated static func sleepDivergenceLogLine(day: String, totalSleepMin: Int, editFold: Int) -> String {
        return "sleep divergence day=\(day) totalSleepMin=\(totalSleepMin) matched=0 editFold=\(editFold)"
    }

    /// #1248: the device ids the banked-sleep heal (#899) must sweep — the computed-scores id AND every
    /// registered device id. A live source (an Oura ring) banks its OWN hypnogram under its OWN device id,
    /// so a computedId-only heal never sees (or collapses) those rows, and they are re-read as
    /// `providedSleep` and re-detected every pass — one night ballooned to 14 stored rows / 9 phantom
    /// "naps". The de-duplicated union, sorted for a deterministic sweep order. Pure so it's unit-tested
    /// directly; byte-identical to the Android `healDeviceIds`.
    nonisolated static func healDeviceIds(computedId: String, registeredIds: [String]) -> [String] {
        Set([computedId] + registeredIds).sorted()
    }

    /// The Saturday on-or-before a "yyyy-MM-dd" local-day string , the weekly key Fitness Age writes to.
    static func saturdayKey(onOrBefore dayStr: String) -> String {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = .current
        let fmt = DateFormatter(); fmt.calendar = cal; fmt.timeZone = cal.timeZone
        fmt.locale = Locale(identifier: "en_US_POSIX"); fmt.dateFormat = "yyyy-MM-dd"
        guard let d = fmt.date(from: dayStr) else { return dayStr }
        let back = cal.component(.weekday, from: d) % 7   // Sat(7)→0, Sun(1)→1 … Fri(6)→6
        let sat = cal.date(byAdding: .day, value: -back, to: d) ?? d
        return fmt.string(from: sat)
    }

    /// Assess Fitness Age readiness from `gateDays` (the merged last-7 the readiness card counts) and, when
    /// ready, build the fitness_age (+ optional vo2max) points for `satKey`. Empty when not ready. The
    /// SINGLE source of the gate + compute , shared by the recompute pass and the manual "refresh Fitness
    /// Age" button so the two can never drift. Profile passed as primitives (no cross-actor object read).
    /// Mirrors the Android `IntelligenceEngine.fitnessAgeRows`.
    nonisolated static func fitnessAgeRows(
        gateDays: [DailyMetric], age: Int, sex: String, waistCm: Double, heightCm: Double, weightKg: Double,
        computedId: String, satKey: String,
    ) -> [MetricPoint] {
        let rhrs = gateDays.compactMap { $0.restingHr }.map(Double.init)
        let strains = gateDays.compactMap { $0.strain }.filter { $0 >= 30 }
        let meanStrain = strains.isEmpty ? 0 : strains.reduce(0, +) / Double(strains.count)
        let waist: Double? = waistCm > 0 ? waistCm : nil
        let ready = FitnessAgeEngine.assessReadiness(
            hasAge: age > 0, hasSex: !sex.isEmpty,
            rhrDays: rhrs.count, activityDays: gateDays.compactMap { $0.strain }.count,
            hasHeightWeight: heightCm > 0 && weightKg > 0, hasWaist: waist != nil)
        guard ready.canCompute,
              let res = FitnessAgeEngine.compute(
                age: Double(age), sex: sex,
                restingHR: medianOf(rhrs),
                paIndex: FitnessAgeEngine.physicalActivityIndexFromStrain(
                    activeDaysPerWeek: strains.count, meanActiveStrain: meanStrain),
                waistCm: waist) else { return [] }
        var rows = [MetricPoint(day: satKey, key: "fitness_age", value: res.fitnessAge)]
        // #1391: offer a VO₂max even without a waist. res.vo2max is the Nes 2011 waist-based estimate (nil
        // when no waist is set). Fall back to the Uth 2004 HR-ratio estimate (15.3·HRmax/RHR — waist-free,
        // the SAME formula the calorie path already uses), so any user past the age+RHR fitness-age gate gets
        // a (rougher) VO₂max instead of a blank. HRmax via the shared Tanaka estimator (no HR history here →
        // age-predicted); RHR = the same median the Nes value used. Both persist under "vo2max_est"; the card
        // labels it "Estimated". Mirrors the Android twin.
        let vo2 = res.vo2max
            ?? Calories.vo2maxFor(hrmax: StrainScorer.estimateHRmax([], age: Double(age)).0, restingHR: medianOf(rhrs))
        if let v = vo2 { rows.append(MetricPoint(day: satKey, key: "vo2max_est", value: v)) }
        return rows
    }

    /// Method metadata for a newly computed VO₂max point. Empty when `points` contains no VO₂max value.
    /// Method selection is captured at compute time; UI readers must never reconstruct it from today's
    /// profile because changing/removing a waist is a legitimate transition between estimators.
    nonisolated static func vo2MaxProvenance(
        points: [MetricPoint], waistCm: Double
    ) -> [ScoreInputProvenanceRow] {
        guard let point = points.first(where: { $0.key == "vo2max_est" }) else { return [] }
        return [ScoreInputProvenanceRow(
            day: point.day,
            key: point.key,
            sourceId: Vo2MaxEstimator.forWaistCm(waistCm).rawValue
        )]
    }

    /// Daily 0-3 stress-proxy points — the SAME z-score formula `StressView` derives live when nothing
    /// is stored for a day (`StressMath.rawScore`/`.squash` over a rolling RHR/HRV baseline), computed
    /// here so it can be PERSISTED and therefore charted (`plot_metric`'s generic day-series lookup only
    /// finds keys that are actually in the store — "stress" never was). `days` must be oldest->newest;
    /// the baseline for each day is up to the 30 days ending the day BEFORE it, the exact window
    /// `StressModel.init` uses, so a plotted chart and the live Stress screen never disagree. A day with
    /// neither a resting HR nor an HRV reading (and no baseline to fall back on either) is skipped — no
    /// fabricated value.
    nonisolated static func stressProxyRows(days: [DailyMetric]) -> [MetricPoint] {
        var rows: [MetricPoint] = []
        for (idx, today) in days.enumerated() {
            let baseline = idx > 0 ? Array(days[0..<idx].suffix(30)) : []
            let rhrBase = baseline.compactMap { $0.restingHr }.map(Double.init)
            let hrvBase = baseline.compactMap { $0.avgHrv }
            let meanRHR = StressMath.mean(rhrBase)
            let sdRHR = StressMath.std(rhrBase, mean: meanRHR)
            let meanHRV = StressMath.mean(hrvBase)
            let sdHRV = StressMath.std(hrvBase, mean: meanHRV)
            let rhrToday = today.restingHr.map(Double.init)
            let hrvToday = today.avgHrv
            guard (rhrToday != nil && meanRHR != nil) || (hrvToday != nil && meanHRV != nil) else { continue }
            let raw = StressMath.rawScore(rhrToday: rhrToday, meanRHR: meanRHR, sdRHR: sdRHR,
                                          hrvToday: hrvToday, meanHRV: meanHRV, sdHRV: sdHRV)
            rows.append(MetricPoint(day: today.day, key: "stress", value: StressMath.squash(raw)))
        }
        return rows
    }

    /// Completion flag for the shared full-history Effort and sleep-wear repair pass.
    static let effortRescoreFlagKey = "intelligence.effortRescore.v313.done"

    /// One-shot, on-upgrade FULL-history Effort rescore (#313 PART B). The Effort hero gauge + numbers
    /// moved from the old 0–21 axis to NOOP's own 0–100 axis. On-device computed rows since v2.6.1
    /// already store 0–100, but rows the engine computed on an OLDER build (capped at `maxDays` per run,
    /// so deep history was never revisited) may still hold 0–21 strain.
    ///
    /// The SAFE fix is to recompute strain FROM SOURCE for every day with raw HR , those regenerate at
    /// 0–100 with NO double-rescale risk , rather than a blind `strain*21→100` multiply that would
    /// double-rescale the large population already on 0–100 (→ ~0–476). We do that by running the normal
    /// `analyzeRecent` once with the `maxDays` cap lifted to the full history, then persist a flag so it
    /// runs exactly once. IMPORTED rows are never rewritten here (the engine only ever writes under the
    /// "-noop" computed source) , those are handled by re-import. A day already on 0–100 is recomputed
    /// from the same raw HR and lands on 0–100 again: UNCHANGED axis (verified by test). This entry point
    /// now shares a pass with sleep-wear repair; cached-only days are preserved in both repairs.
    func runEffortRescoreIfNeeded(historyDays: Int = 4000) async {
        await runHistoryRepairIfNeeded(historyDays: historyDays)
    }

    /// Upgrade repair for nights rejected by an unmatched WRIST_OFF, including history older than
    /// the normal 21-day window. Reuses the full-history scoring path, including edited/dismissed
    /// sleep protection and dependent daily metrics. Both flags describe this shared pass: either
    /// pending flag triggers one run, and both are set only after every required write succeeds.
    /// Cached-only days are preserved, changing the old Effort-only repair from broad-window writes to
    /// writes only for days that were recomputed.
    static let sleepWearRescoreFlagKey = "intelligence.sleepWearRescore.v1.done"
    /// 2026-11-13: each day's Charge is now scored against the nights before it, so stored history scored
    /// against one baseline ending on the day it was computed is rescored once through the same pass.
    static let chargeBaselineRescoreFlagKey = "intelligence.chargeBaselinePerDay.v1.done"
    /// 2026-12-06: steps leave out swims, rides and rows (`WorkoutCatalog.noFootfallSportNames`), so stored
    /// history counted with their strokes and pedalling is rescored once through the same pass.
    static let noFootfallStepsRescoreFlagKey = "intelligence.noFootfallSteps.v1.done"
    /// 2026-12-11: the sleep score reads regularity over four days at weight 20, deep+REM at 10 and a mapped
    /// efficiency on trusted nights, and recovery's sleep centre moved with it, so stored history scored with
    /// the old formula is rescored once through the same pass and charts show no step on the update day.
    static let sleepScoreFormulaRescoreFlagKey = "intelligence.sleepScoreFormula.v2.done"
    @ObservationIgnored private var sleepWearRescoreRunning = false

    static func historyRepairIsPending(effortDone: Bool, sleepWearDone: Bool, chargeBaselineDone: Bool,
                                       noFootfallStepsDone: Bool = true, sleepScoreFormulaDone: Bool = true) -> Bool {
        !effortDone || !sleepWearDone || !chargeBaselineDone || !noFootfallStepsDone || !sleepScoreFormulaDone
    }

    func runSleepWearRescoreIfNeeded(historyDays: Int = 4000) async {
        await runHistoryRepairIfNeeded(historyDays: historyDays)
    }

    private func runHistoryRepairIfNeeded(historyDays: Int) async {
        guard Self.historyRepairIsPending(
                  effortDone: UserDefaults.standard.bool(forKey: Self.effortRescoreFlagKey),
                  sleepWearDone: UserDefaults.standard.bool(forKey: Self.sleepWearRescoreFlagKey),
                  chargeBaselineDone: UserDefaults.standard.bool(forKey: Self.chargeBaselineRescoreFlagKey),
                  noFootfallStepsDone: UserDefaults.standard.bool(forKey: Self.noFootfallStepsRescoreFlagKey),
                  sleepScoreFormulaDone: UserDefaults.standard.bool(forKey: Self.sleepScoreFormulaRescoreFlagKey)),
              !sleepWearRescoreRunning, !computing, !Task.isCancelled,
              !RescoreBackgroundScheduler.isBackgrounded else { return }
        // Launch and scene activation can overlap while the store handle is being awaited.
        sleepWearRescoreRunning = true
        defer { sleepWearRescoreRunning = false }
        await analyzeRecent(maxDays: historyDays, triggerLabel: "sleep-wear-history-repair",
                            preserveUnscoredHistory: true) {
            UserDefaults.standard.set(true, forKey: Self.effortRescoreFlagKey)
            UserDefaults.standard.set(true, forKey: Self.sleepWearRescoreFlagKey)
            UserDefaults.standard.set(true, forKey: Self.chargeBaselineRescoreFlagKey)
            UserDefaults.standard.set(true, forKey: Self.noFootfallStepsRescoreFlagKey)
            UserDefaults.standard.set(true, forKey: Self.sleepScoreFormulaRescoreFlagKey)
        }
    }

    /// The date of birth (`BirthDateHistory.stateKey`) the saved weekly age rows were last computed with.
    static let weeklyAgeRowsBirthDateKey = "intelligence.weeklyAgeRows.birthDate"
    /// The state saved under `weeklyAgeRowsBirthDateKey`: the date of birth, marked for rows computed with the exact
    /// age, so rows saved with whole years are rewritten once (review 20 Dec 2026).
    nonisolated static func weeklyAgeRowsState(dateOfBirth: Date) -> String {
        BirthDateHistory.stateKey(dateOfBirth: dateOfBirth) + "|exact"
    }
    @ObservationIgnored private var weeklyAgeRowsRunning = false

    /// Recompute every saved week's `fitness_age`, `vo2max_est`, `body_age` and `vitality` once, when the date
    /// of birth differs from the one they were computed with (`BirthDateHistory.step`; with no state yet the date
    /// is only recorded), or when `force` is set. Each week takes the age the wearer had on its last day and the
    /// seven days the scoring pass read for it. Only rows that exist are rewritten; a week whose inputs no
    /// longer pass the gate keeps its row. Day scores, sleep and recovery are not touched. The state is written
    /// only after every write succeeded, so a run that stops repeats. True when the state was written.
    @discardableResult
    func runWeeklyAgeRowsIfNeeded(force: Bool = false) async -> Bool {
        guard profile.age > 0 else { return false }
        let dateOfBirth = profile.dateOfBirth
        let birthKey = Self.weeklyAgeRowsState(dateOfBirth: dateOfBirth)
        let step = BirthDateHistory.step(stored: Self.marks.string(forKey: Self.weeklyAgeRowsBirthDateKey),
                                         current: birthKey, forced: force)
        if step == .recordOnly { Self.marks.set(birthKey, forKey: Self.weeklyAgeRowsBirthDateKey) }
        guard step == .rewrite, !weeklyAgeRowsRunning, !computing, !Task.isCancelled,
              !RescoreBackgroundScheduler.isBackgrounded else { return step == .recordOnly }
        weeklyAgeRowsRunning = true
        defer { weeklyAgeRowsRunning = false }
        guard let store = await repo.storeHandle() else { return false }
        let computedId = deviceId + "-noop"
        let now = Int(Date().timeIntervalSince1970)
        let today = AnalyticsEngine.dayString(now, offsetSec: TimeZone.current.secondsFromGMT())
        let keys = ["fitness_age", "vo2max_est", "body_age", "vitality"]
        var stored: Set<String> = []   // "day|key" of every saved weekly row
        var waistBySaturday: [String: Double] = [:]
        do {
            for key in keys {
                for p in try await store.metricSeries(deviceId: computedId, key: key, from: "0000-01-01", to: today) {
                    stored.insert(p.day + "|" + key)
                }
            }
            // A week keeps the VO₂max estimator it was computed with: the waist one or the heart-rate one.
            for entry in stored where entry.hasSuffix("|vo2max_est") {
                let day = String(entry.prefix { $0 != "|" })
                let source = try await store.scoreInputSource(deviceId: computedId, day: day, key: "vo2max_est")
                waistBySaturday[day] = Vo2MaxEstimator(rawValue: source ?? "") == .uth ? 0 : profile.waistCm
            }
        } catch {
            diagnosticSink?("weekly age rows: read failed, \(error)", nil)
            return false
        }
        let weeks = Set(stored.map { String($0.prefix { $0 != "|" }) }).sorted().compactMap { sat in
            BirthDateHistory.weekWindow(saturday: sat, today: today).map { (saturday: sat, from: $0.from, end: $0.end) }
        }
        var rewritten = 0
        if let earliest = weeks.first?.from, let earliestEnd = SleepRegularity.dayEnd(earliest, offsetSec: Self.utcOffset(forDayKey: earliest)) {
            let computed: [DailyMetric]
            do { computed = try await store.dailyMetrics(deviceId: computedId, from: earliest, to: today) } catch {
                diagnosticSink?("weekly age rows: read failed, \(error)", nil)
                return false
            }
            // The Fitness Age gate reads what the pass reads: imported days, the computed day winning.
            var gateByDay: [String: DailyMetric] = [:]
            for d in await repo.dailyMetrics(fromDay: earliest, toDay: today) { gateByDay[d.day] = d }
            for d in computed { gateByDay[d.day] = d }
            let gateDays = gateByDay.values.sorted { $0.day < $1.day }
            // The sleep history the pass reads for regularity, from two weeks before the first week on.
            let sessions = await Self.computeHabitualSleep(
                store: store, importedId: deviceId, computedId: computedId,
                windowStart: earliestEnd - 16 * 86_400, windowEnd: now,
                finishedBefore: Self.midnightLocal(now, offsetSec: TimeZone.current.secondsFromGMT()),
                offsetSec: TimeZone.current.secondsFromGMT()).sessions
            let sex = profile.sex, waist = profile.waistCm
            let height = profile.heightCm, weight = profile.weightKg
            let saved = stored, savedWaist = waistBySaturday
            let (fitness, provenance, vitality) = await Task.detached(priority: .utility) {
                var faRows: [MetricPoint] = [], faProvenance: [ScoreInputProvenanceRow] = [], vRows: [MetricPoint] = []
                for week in weeks {
                    guard let weekEnd = SleepRegularity.dayEnd(week.end, offsetSec: IntelligenceEngine.utcOffset(forDayKey: week.end))
                    else { continue }
                    let ageDate = Date(timeIntervalSince1970: TimeInterval(min(weekEnd - 1, now)))
                    let age = ProfileStore.years(from: dateOfBirth, to: ageDate)
                    guard age > 0 else { continue }
                    let inWeek: (DailyMetric) -> Bool = { $0.day >= week.from && $0.day <= week.end }
                    let weekWaist = savedWaist[week.saturday] ?? waist
                    let fa = IntelligenceEngine.fitnessAgeRows(
                        gateDays: gateDays.filter(inWeek), age: age, sex: sex,
                        waistCm: weekWaist, heightCm: height, weightKg: weight, computedId: computedId,
                        satKey: week.saturday)
                        .filter { saved.contains($0.day + "|" + $0.key) }
                    faRows += fa
                    faProvenance += IntelligenceEngine.vo2MaxProvenance(points: fa, waistCm: weekWaist)
                    let inputs = IntelligenceEngine.weeklyVitalityInputs(
                        days: computed.filter(inWeek).sorted { $0.day < $1.day },
                        age: ProfileStore.exactYears(from: dateOfBirth, to: ageDate), sex: sex,
                        sessions: sessions.filter { $0.end <= weekEnd })
                    if let v = VitalityEngine.compute(inputs) {
                        vRows += [MetricPoint(day: week.saturday, key: "vitality", value: v.vitality),
                                  MetricPoint(day: week.saturday, key: "body_age", value: v.bodyAge)]
                            .filter { saved.contains($0.day + "|" + $0.key) }
                    }
                }
                return (faRows, faProvenance, vRows)
            }.value
            do {
                if !fitness.isEmpty {
                    try await store.persistMetricSeriesWithProvenance(points: fitness, provenance: provenance,
                                                                      deviceId: computedId)
                }
                if !vitality.isEmpty { _ = try await store.upsertMetricSeries(vitality, deviceId: computedId) }
            } catch {
                diagnosticSink?("weekly age rows: write failed, \(error)", nil)
                return false
            }
            rewritten = fitness.count + vitality.count
            if rewritten > 0 { await repo.refresh(days: 120) }
        }
        diagnosticSink?("weekly age rows: \(weeks.count) week(s), \(rewritten) row(s) rewritten"
                        + (force ? " (forced)" : ""), nil)
        guard !Task.isCancelled else { return false }
        Self.marks.set(birthKey, forKey: Self.weeklyAgeRowsBirthDateKey)
        return true
    }

    /// The weekly Vitality / Body Age inputs from the days a week's row reads, in the form the scoring pass
    /// stores (no VO₂max term, unlike `vitalityInputs`). Shared by the pass and `runWeeklyAgeRowsIfNeeded`, so
    /// both write the same number for the same week.
    nonisolated static func weeklyVitalityInputs(days: [DailyMetric], age: Double, sex: String,
                                                 sessions: [(start: Int, end: Int)]) -> VitalityEngine.Inputs {
        let rhrs = days.compactMap { $0.restingHr }.map(Double.init)
        let nights = days.compactMap { $0.totalSleepMin }.map { Double($0) / 60.0 }.filter { $0 > 0 }
        let hrvs = days.compactMap { $0.avgHrv }
        let steps = days.compactMap { $0.steps }.map(Double.init)
        return VitalityEngine.Inputs(
            chronoAge: age,
            restingHR: rhrs.isEmpty ? nil : medianOf(rhrs),
            restingHRNorm: VitalityEngine.restingHRNorm(forAge: age, sex: sex),
            sleepHours: nights.isEmpty ? nil : nights.reduce(0, +) / Double(nights.count),
            sleepConsistency: SleepRegularity.observedConsistency(sessions: sessions)
                ?? VitalityEngine.sleepConsistency(nightlyHours: nights),
            rmssd: hrvs.isEmpty ? nil : medianOf(hrvs),
            rmssdNorm: VitalityEngine.rmssdNorm(forAge: age),
            steps: steps.isEmpty ? nil : steps.reduce(0, +) / Double(steps.count),
            nightsObserved: nights.count)
    }

    /// UserDefaults flag guarding the one-shot #547 implausible-timestamp DB heal (below). Set once the
    /// heal completes so it never re-runs.
    static let timestampHealFlagKey = "intelligence.timestampHeal.v547.done"

    /// #547 RE-POLLUTION re-arm: a one-shot heal isn't enough when a strap with a WANDERING clock keeps
    /// re-sending bad-dated records across syncs. Whenever a sync's ingest gate drops implausible records
    /// (the strap demonstrably has a bad clock THIS session), `BLEManager` sets this pending flag so the
    /// next analyze tick re-runs the purge , clearing any pollution that slipped in on an OLDER build whose
    /// gate was weaker, rather than permanently gating behind the one-shot `done` flag. Cleared once the
    /// re-heal runs. Pure UserDefaults so the BLE layer can set it without an engine reference.
    static let timestampHealPendingKey = "intelligence.timestampHeal.v547.pending"

    /// Mark the #547 heal as needing a re-run because a sync just dropped implausible (bad-clock) records.
    /// Called from `BLEManager.exitBackfilling` (no engine handle there); the next `runTimestampHealIfNeeded`
    /// honours it even after the one-shot `done` flag is set.
    static func requestTimestampReheal() {
        UserDefaults.standard.set(true, forKey: timestampHealPendingKey)
    }

    /// One-shot, on-upgrade heal of a database polluted by a bad-clock strap (#547, pikapik). The ingest
    /// gate now keeps garbage-timestamped records out, but a user who synced on an older build already has
    /// rows dated to scattered garbage (far-past, a bogus 2027, FUTURE dates) , which made one ~12h block
    /// re-attribute to every day (the repeated totalSleepMin=721 across many days) and a future row surface
    /// as the Today "last night" carry-over. This purges those rows ONCE, then rescores from the surviving
    /// real raw data so the genuine days recompute cleanly. Idempotent (a clean DB deletes nothing) and
    /// re-running is harmless, but a persisted flag skips it on every later launch. Runs BEFORE the normal
    /// `analyzeRecent` loop so the rescore it triggers operates on an already-cleaned DB.
    func runTimestampHealIfNeeded(historyDays: Int = 4000) async {
        // Run when the one-shot heal hasn't run yet OR a sync just flagged a re-heal (#547 re-pollution): a
        // wandering-clock strap re-sends bad-dated records across syncs, so a single on-upgrade pass can't
        // be the only line of defence. The pending flag is cleared below once the re-heal completes.
        let pending = UserDefaults.standard.bool(forKey: Self.timestampHealPendingKey)
        guard pending || !UserDefaults.standard.bool(forKey: Self.timestampHealFlagKey) else { return }
        guard let store = await repo.storeHandle() else { return }   // no store yet → retry next launch
        let result: WhoopStore.TimestampHealResult
        do {
            result = try await store.healImplausibleTimestamps()
        } catch {
            NSLog("IntelligenceEngine: timestamp heal (#547) FAILED , \(error); will retry next launch")
            return   // leave the flag unset so a transient failure retries
        }
        if result.didChange {
            diagnosticSink?("Heal(#547): purged \(result.rawRowsDeleted) raw + \(result.computedRowsDeleted) computed row(s) with implausible (bad-clock) timestamps; rescoring the real days.", nil)
            // Recompute the affected real days from the surviving raw rows so the polluted (e.g. 721)
            // blocks regenerate cleanly. The dashboard refresh happens inside analyzeRecent on persist.
            await analyzeRecent(maxDays: historyDays)
            // Only mark done once the rescore actually ran (wasn't skipped by a concurrent tick holding
            // the `computing` lock), so a skipped pass retries next launch , correctness over a one-time cost.
            guard !computing else { return }
        }
        UserDefaults.standard.set(true, forKey: Self.timestampHealFlagKey)
        // Clear the re-pollution request now that this re-heal has run , a future bad-clock sync re-arms it.
        UserDefaults.standard.set(false, forKey: Self.timestampHealPendingKey)
    }

    /// Compute on-device scores for each of the last `maxDays` that actually has raw HR data.
    /// Personal baselines (HRV / resting HR) are folded from the imported history, so even the first
    /// live night can be scored against your norm.
    /// Wall time after which a pass's inputs are too old to write when a newer forced re-score is queued.
    nonisolated static let staleSuspendedPassSeconds: TimeInterval = 10 * 60

    /// True when a pass should discard its results: it began long enough ago that the phone must have
    /// suspended it, and a forced re-score queued behind it means newer data exists.
    nonisolated static func staleSuspendedPass(startedAt: Date, now: Date, forcedPending: Bool) -> Bool {
        forcedPending && now.timeIntervalSince(startedAt) > staleSuspendedPassSeconds
    }

    /// A pass begun with the app open can freeze too, when the phone suspends it. Past the same age, a process
    /// that spent under a tenth of that time on the CPU was not working on it (7 % over 93 min in a tester's log
    /// of 30 Oct 2026). A genuinely slow pass on a heavy install keeps its CPU and is left to finish.
    nonisolated static func frozenPass(elapsed: TimeInterval, cpuSeconds: Double?) -> Bool {
        guard let cpuSeconds, elapsed > staleSuspendedPassSeconds else { return false }
        return cpuSeconds / elapsed < 0.1
    }

    func analyzeRecent(maxDays: Int = 21, force: Bool = true, skipIfUnchanged: Bool = false,
                       triggerLabel: String? = nil, preserveUnscoredHistory: Bool = false,
                       onPersisted: (() -> Void)? = nil) async {
        // #899-A: a concurrent pass already holds the lock. A NON-forced idle tick is safe to drop (the
        // in-flight pass already covers the same window). But a FORCED call is a real update path (a
        // post-backfill rescore after a sync) , dropping it would leave a freshly-synced night unscored
        // until the next cycle. Re-arm instead: flag it so the running pass's `defer` re-invokes once.
        guard !computing else {
            if force {
                // Said once per running pass, not per trigger: a pass that holds the lock for hours otherwise
                // turns every post-offload re-score into a silent no-op, and the log shows syncs but no scores.
                if !pendingForcedRescore, let started = runningPassStart {
                    let heldFor = Int(Double(DispatchTime.now().uptimeNanoseconds &- started) / 1_000_000_000)
                    diagnosticSink?("re-score: queued behind a \(runningPassDays)-day pass running for \(heldFor) s", nil)
                }
                pendingForcedRescore = true
                rescoreQueued.set(true)
            }
            return
        }
        // #2607: claim the pass before either store await can admit another MainActor caller.
        // Even a pass that exits through a gate must release the claim and honor a forced
        // trigger queued while that gate was suspended.
        computing = true
        rescoreQueued.set(false)
        runningPassStart = DispatchTime.now().uptimeNanoseconds
        runningPassDays = maxDays
        defer {
            computing = false
            runningPassStart = nil
            // Each pass is a chance new heart rate has landed: log any activity it finished.
            Task { @MainActor in
                if await self.repo.autoLogDetectedActivities() > 0 { await self.repo.refresh(changedSince: Date().addingTimeInterval(-Double(Repository.autoLogLookbackS))) }
            }
            if pendingForcedRescore {
                pendingForcedRescore = false
                // A forced update queued during the upgrade repair owes a normal recent pass,
                // not another full-history repair (#2606). Its completion belongs to this pass.
                let followUpDays = preserveUnscoredHistory ? 21 : maxDays
                Task {
                    await self.analyzeRecent(maxDays: followUpDays, force: true)
                }
            }
        }
        guard let store = await repo.storeHandle() else { note = String(localized: "No on-device store yet."); return }
        guard let hrvCfg = Baselines.metricCfg["hrv"],
              let rhrCfg = Baselines.metricCfg["resting_hr"],
              Baselines.metricCfg["resp"] != nil,
              Baselines.metricCfg["skin_temp"] != nil else { return }

        // #836 (idle-tick gate): re-scoring a 21-day window re-reads ~21×54 h of raw data and re-runs
        // analyzeDay over it. After a big Apple Health import (a reporter's: 2.1 M rows, ~190 k HR/day) that
        // is multi-second, memory-heavy work, and the 15-minute steady-state tick (AppModel) repeats it
        // every tick even when NOTHING new landed — the ongoing lag/crash in #836. A cheap whole-history HR
        // fingerprint (indexed row frontiers for every raw stream, no rows materialized) lets a NON-forced
        // caller short-circuit when the raw streams are unchanged since the last successful run. All-or-nothing: it
        // never produces a PARTIAL pass, so the window-wide reconciliation (stale-day eviction, detected-
        // workout delete) is untouched and no computed history is dropped. Every real update path (sync
        // backfill, import, sleep/workout edit, baseline recalibrate, timestamp heal) calls with the default
        // `force: true` and always rescores, so a skipped tick can never hide new data.
        // #1392: fingerprint raw scoring streams ACROSS ALL DEVICES, not the engine's construction-time
        // `deviceId` (a `let` pinned to "my-whoop", never re-pointed when the active strap changes). On an
        // Oura / Apple Watch / re-added-WHOOP install the per-device read returned 0, so this gate never
        // fired and a night finishing after launch stayed unscored until relaunch. Scoring below still reads
        // the registry's ACTIVE device (`owner`); only this change-detector needed to be cross-device.
        let rawAnalysisFingerprint = (try? await store.analysisFingerprint()) ?? ""
        // Recipe changes can change every scored day even when no new sensor rows arrive.
        // Resolve the method once for the watermark, day cache and scoring calls in this pass.
        let effortMethodGlobal = PuffinExperiment.effortMethod
        let dismissedWorkoutWindows = repo.dismissedWorkoutWindows
        // Sessions without footfalls (a swim, a ride): their strokes and pedalling are not the day's steps.
        let dayWorkoutRows = await repo.workoutRows(days: maxDays + 2, reconcileHrCap: 0)
        let stepExclusionSpans = WorkoutCatalog.stepExclusionSpans(dayWorkoutRows)
        // Sessions the wearer owns: inside them the day's energy uses the bout's gate (`Calories.estimateDayEnergy`).
        let energySpans = WorkoutSource.energySpans(dayWorkoutRows)
        let dailyStrainIdentity = DayStrainScorer.cacheIdentity(method: effortMethodGlobal)
        let wmKey = Self.analysisWatermark(rawFingerprint: rawAnalysisFingerprint,
                                          dailyStrainIdentity: dailyStrainIdentity)
        // #1538: read the stored watermark ONCE for both gates and the attribution line below. There is no
        // suspension point between them, so the three reads this replaces could not disagree — but the log
        // raw-data attribution and scoring-recipe attribution below therefore share the same saved
        // state as the gate deciding whether to run. Twin of the Android AppViewModel hoist.
        let storedWatermark = Self.marks.string(forKey: Self.analyzeWatermarkKey)
        if !force, !wmKey.isEmpty, storedWatermark == wmKey {
            return
        }
        // #1196/#1146: a FORCED post-offload pass can opt into the same fingerprint gate. An empty/duplicate
        // offload (fingerprint already == the watermark the last successful run advanced) has no new raw data to
        // score, so a re-score would reproduce IDENTICAL rows; skip the whole pass rather than churn the
        // window. Over a flapping-link offload storm that churn made the reactive Trends/streak reads
        // flicker between full and empty — a scare that looked like data loss (#1196). Scoped via
        // `skipIfUnchanged` to the post-offload caller (refreshAfterCompletedBackfill) ONLY, so an
        // import/edit/settings/recalibrate re-score — which changes scores WITHOUT changing the HR
        // fingerprint — always runs. Twin of the Android WhoopBleClient post-offload `newData` gate.
        if force, skipIfUnchanged, !wmKey.isEmpty, storedWatermark == wmKey {
            // #2238: name the caller that actually skipped. This label was hardcoded while the post-offload
            // path was the only one opting in; the resume opts in now, and a skip reported under someone
            // else's name is the same wrong-caller trail #1538 lost three nights to.
            let skipped = triggerLabel ?? "post-offload"
            diagnosticSink?("re-score: trigger=\(skipped) newData=no — skipped (nothing changed since last run)", nil)
            return
        }
        // Attribute the re-score that is ABOUT TO RUN. `trigger=post-offload` was previously logged only on
        // the SKIP path above, so a post-offload pass that actually RAN was labelled `forced` — in the strap
        // log it was indistinguishable from a settings edit or a recalibrate. #1538 lost three nights to
        // that: every one of the reporter's stalled background passes read `trigger=forced`, which pointed
        // the investigation at the wrong caller entirely. `skipIfUnchanged` is scoped to the post-offload
        // caller ONLY (see the gate directly above), so it is an exact witness for that trigger.
        //
        // A non-forced pass is the AppModel idle tick, which previously emitted NO trigger line at all when
        // it ran — a `re-score: done` with nothing before it. Every completed pass now carries one, so the
        // log can be read by pairing trigger→done instead of by inference.
        //
        // A completed offload / edit / recalibrate always re-scores past the gate above, so an empty or
        // duplicate offload still pays for a full maxDays pass over the whole raw store (#1146).
        // `newData=no` means the raw sensor fingerprint has not moved. A recipe-only change is named
        // separately as `scoringChanged=yes`; otherwise a forced pass is driven by its trigger, not data
        // (#1005 background battery). Diagnostic only; the pass runs either way.
        // #2238: a caller that knows its own name says so. The derivation below reads
        // `skipIfUnchanged` as "post-offload", which was an exact witness while that was the only
        // caller opting in; the #1538 resume now opts in too when its debt came from a completed
        // pass, and labelling it post-offload would put the investigation on the wrong caller for
        // the second time in this area.
        let trigger = triggerLabel ?? (!force ? "idle" : (skipIfUnchanged ? "post-offload" : "forced"))
        let hadNew = Self.rawAnalysisInputsChanged(rawFingerprint: rawAnalysisFingerprint,
                                                   storedWatermark: storedWatermark)
        let scoringChanged = !wmKey.isEmpty && storedWatermark != wmKey && !hadNew
        diagnosticSink?("re-score: trigger=\(trigger) "
                        + "newData=\(hadNew ? "yes" : "no")"
                        + (scoringChanged ? " scoringChanged=yes" : (hadNew ? "" : " (nothing changed since last run)")), nil)

        // #1005: time the whole pass — the trigger line above records WHY; this records how many nights
        // and how long (the CPU cost per run), so a re-score STORM is visible in the strap log.
        // Uptime, not `Date()`: the elapsed figure below is banked as what a pass COSTS, and a wall clock
        // also counts every minute the process spent suspended mid-pass. One overnight pass suspended by a
        // sleeping phone banked 19 003 s, which then deferred every background re-score after it.
        let reScoreStart = DispatchTime.now().uptimeNanoseconds
        // Wall clock, unlike the cost clock above: how old this pass's inputs are when it comes to write.
        let reScoreWallStart = Date()
        let reScoreStartedBackgrounded = RescoreBackgroundScheduler.isBackgrounded
        let reScoreCPUStart = RescoreBackgroundScheduler.processCPUSeconds()
        let reScoreExpiriesAtStart = RescoreBackgroundScheduler.assertionExpiries
        // #1538: the pass is now past every gate and will do real work. Mark it started durably, so that a
        // process killed mid-pass leaves evidence a LATER process can read — the killed process itself gets
        // no chance to record anything. Cleared beside the watermark at the end; persistence failures
        // also leave this mark outstanding so a later pass can retry. `RescoreBackgroundPolicy` stops
        // re-attempting a pass that cannot
        // finish in the background, which is the livelock in #1538.
        // #1681: keep the token this debt was stamped with. At the end of the pass it is what tells our
        // own debt apart from one a LATER trigger recorded while we were running - the latter must
        // survive us, because the data it was recorded for arrived after we had already read our inputs.
        //
        // This is the SAME discipline the watermark beside it already used and the owed flag did not:
        // capture the value at the start, compare against it at the end, never re-read. `wmKey` is read
        // once at the top and the pass writes back THAT value, so HR arriving mid-pass leaves the
        // watermark behind and the next trigger re-scores. The owed flag was the one piece of per-pass
        // state that skipped the capture and just cleared, which is exactly where #1681 lived. The
        // Kotlin post-offload gate makes the same point in its own words: "captured before the run,
        // written only on success".
        let owedToken = RescoreBackgroundScheduler.markRescoreOwed(passStarting: true)
        let up = UserProfile(weightKg: profile.weightKg, heightCm: profile.heightCm,
                             age: Double(profile.age), sex: profile.sex,
                             stepTicksPerStep: profile.stepTicksPerStep)

        let maxHR = profile.hrMaxOverride > 0 ? Double(profile.hrMaxOverride) : nil
        let now = Int(Date().timeIntervalSince1970)
        // Device wall-clock offset (seconds east of UTC) for the sleep detector's daytime
        // false-sleep guard (#90): the stager places each window's center on the LOCAL clock
        // so only genuinely-daytime windows face the stricter nap bar. (Computed once; a DST
        // boundary inside the window is a negligible edge case for an hour-of-day band.)
        let tzOffset = TimeZone.current.secondsFromGMT()

        // ── Pass 1: analyse each offloaded night against the IMPORTED-ONLY baseline. For a BLE-only
        // user the imported daily rows are empty, so the HRV baseline isn't usable yet and recovery is
        // null here , but each night's avgHrv/restingHr are computed baseline-INDEPENDENTLY, so we
        // harvest them to SEED the baseline and re-score in pass 2. foldHistory winsorizes outliers.
        //
        // Read the imported rows DIRECTLY (deviceId is the imported id; computed rows live under the
        // sibling `-noop` id) over the full history, sorted chronologically , NOT `repo.days`, which is
        // the merged published cache (it pre-loads prior computed `-noop` rows and back-fills nil
        // imported HRV/RHR/resp fields from computed values). Using the merge contaminated this very
        // "imported-only" baseline with computed values and made the fold window depend on whichever
        // refresh last ran (4000 vs 120 days). This mirrors the Android port's `days(importedDeviceId)`.
        let hist = ((try? await store.dailyMetrics(deviceId: deviceId, from: "0000-01-01", to: "9999-12-31")) ?? [])
            .sorted { $0.day < $1.day }
        // HRV baseline honours the manual "Recalibrate baseline" epoch (noop.hrvBaselineEpoch); the
        // resting-HR baseline honours the Charge-wide sibling (noop.recoveryBaselineEpoch). Pass the
        // per-value "yyyy-MM-dd" day keys (parallel to the values) so foldHistory can drop every night
        // before the epoch. A 0 / absent epoch makes this byte-identical to the plain fold, so scoring is
        // unchanged until the user taps Recalibrate.
        let hrvBase1 = Baselines.foldHistory(hist.map { $0.avgHrv }, dayKeys: hist.map { $0.day }, cfg: hrvCfg)
        let rhrBase1 = Baselines.foldHistory(hist.map { $0.restingHr.map(Double.init) }, dayKeys: hist.map { $0.day },
                                             cfg: rhrCfg, baselineEpoch: Baselines.recoveryBaselineEpoch())
        let baselines1 = AnalyticsEngine.ProfileBaselines(hrv: hrvBase1, restingHR: rhrBase1)

        // Keep each night's small result (daily metrics + sessions), NOT the raw streams , every field
        // except recovery is baseline-independent, so pass 2 only re-scores the cheap recovery
        // composite. The hr/rr/resp/gravity arrays go out of scope each iteration (memory stays bounded).
        var scoredNights: [(daily: DailyMetric, strain: Double?, cachedSleep: [CachedSleepSession],
                            workouts: [ExerciseSession], nightlySkin: Double?,
                            sessionMotion: [Int: [Double]],
                            sessionSleepState: [Int: [Int]],
                            hrvDiag: String?,
                            // #1545: carried beside `workouts` because it explains the times that list is
                            // EMPTY, and the emit happens in the main-actor loop below, not here.
                            detectionFunnel: WorkoutDetector.DetectionFunnel?)] = []   // #195: carried from loop 1
        // Nightly values harvested in pass 1, keyed by day, to seed the pass-2 baseline.
        var nightlyHrvByDay: [String: Double?] = [:]
        // Daytime HRV readings per day (`DaytimeHRV`), for the HRV sheet's daytime view and Apple Health.
        var daytimeHrvByDay: [String: [DaytimeHRVReading]] = [:]
        var nightlyRhrByDay: [String: Double?] = [:]
        // On-device RSA respiration + wear-gated skin-temp means (baseline-independent), harvested to
        // seed resp/skin-temp baselines the same way avgHrv seeds the HRV baseline.
        var nightlyRespByDay: [String: Double?] = [:]
        var nightlySkinByDay: [String: Double?] = [:]
        // Worn seconds behind each day's strap calorie total (`DayEnergy` splits it into resting and active).
        var strapWornByDay: [String: Double] = [:]

        // Device-registry snapshot for per-day owner resolution (invariant I2 , a day's scores come from
        // exactly ONE source). Read once before the loop: the paired-device list + the active id are
        // stable for the run. With only the seeded 'my-whoop' row paired (the default and every
        // single-WHOOP install) the active strap is `deviceId`, so `resolveDayOwner` below returns
        // `deviceId` for every day and the per-day reads are byte-identical to the pre-I2 behaviour.
        let registry = DeviceRegistryStore(dbQueue: store.registryWriter)
        // #1567: `try?` used to swallow this read, and an empty device list is NOT a neutral outcome —
        // every day then resolves to `.whoop5` (see `skinTempFamily(forOwner:devices:)`), so a WHOOP 4.0's
        // raw skin-temp ADC is read as centidegrees, misses the 28–42 °C worn gate, and the night yields
        // nothing. `regDevices` also supplies the owner's model/brand below, so a failed read degrades more
        // than skin temp alone. Still non-fatal — the pass proceeds on exactly the fallbacks it always did
        // — but it no longer does so in silence. The Kotlin twin reaches this state by a different route (a
        // caller omitting `ownerSource`), hence the different cause token; see `registryUnavailableLine`.
        let regDevices: [PairedDevice]
        do {
            regDevices = try registry.all()
        } catch {
            regDevices = []
            diagnosticSink?(AnalyticsEngine.registryUnavailableLine(importedDeviceId: deviceId), nil)
        }
        let regActiveId = (try? registry.activeDeviceId()) ?? deviceId
        // How each strap's steps are counted on each day (`StrapSteps`): a new rule or correction starts tomorrow.
        let stepPlans = await StrapSteps.settledPlans(devices: regDevices, manual: up.stepTicksPerStep, store: store,
                                                      now: Date(timeIntervalSince1970: TimeInterval(now))) {
            ((try? await store.dailyMetrics(deviceId: self.deviceId + "-noop", from: "0000-01-01", to: "9999-12-31")) ?? [])
                .contains { ($0.steps ?? 0) > 0 }
        }

        // Floor `now` to LOCAL midnight (#277) so each `dayStart` lands on a local-day boundary and the
        // day keys are LOCAL calendar days, consistent with the dashboard's local "today" lookup. A
        // west-of-UTC user's evening crosses midnight UTC; bucketing by UTC put it in the next UTC day,
        // which the local read never found (Toronto/UTC-4 report).
        let nowLocalMidnight = Self.midnightLocal(now, offsetSec: tzOffset)

        // ── Learned habitual midsleep (#547) ──────────────────────────────────
        // Compute the user's habitual midsleep ONCE per run from the trailing sleep history so the
        // main-night scored pick aligns to their REAL bedtime (a late/shift sleeper), not a fixed clock
        // band. Read the stored sleep sessions (imported WHOOP-export + computed "-noop") over the
        // analysis window, make one HistoryBlock per session keyed by the LOCAL calendar day of its
        // midpoint, and let the learner pick the longest block per day (so naps drop out automatically).
        // Returns nil under `habitualMinDays` of history → cold-start: every `analyzeDay`/`sleepEditedDaily`
        // call below stays on the overnight-band bonus. The same value threads into both seams so analytics
        // and the Sleep tab resolve to the identical block. (#547)
        let (habitualMidsleepSec, nightlyHours, habitualSessions, needNights) = await Self.computeHabitualSleep(
            store: store, importedId: deviceId, computedId: deviceId + "-noop",
            windowStart: nowLocalMidnight - maxDays * 86_400 - StreamReadCap.lookbackSeconds,
            windowEnd: now, finishedBefore: nowLocalMidnight, offsetSec: tzOffset, nightsLookbackDays: 90)
        // Wave 0 (SL1/T1): personal sleep REGULARITY + population-anchored NEED, computed ONCE from the
        // trailing per-night durations and threaded to every analyzeDay below (mirrors the midsleep
        // learner just above — one personal trait per run, applied to the whole re-scored history so
        // Rest stops running on a flat neutral-0.5 consistency and a fixed 8 h need). Recent 28-night
        // window for regularity (a recent-behaviour signal); full history for the need's upper-quartile
        // "unrestricted nights" estimate. Both degrade honestly on thin history (consistency → nil →
        // neutral term; need → population default), so cold-start is unchanged.
        // Real regularity when two weeks hold enough recorded days; the length proxy until then.
        let sleepConsistency = SleepRegularity.observedConsistency(sessions: habitualSessions)
            ?? VitalityEngine.sleepConsistency(nightlyHours: Array(nightlyHours.suffix(28)))
        // A need the wearer set by hand replaces the estimate, so Rest and the debt surfaces agree. The
        // estimate is used untouched otherwise: it feeds `dayCacheConfigSig` by bit pattern, and a minutes
        // round-trip could flip a bit and force a needless full re-score.
        let sleepNeedHours = SleepNeedPrefs.userMinutes().map { $0 / 60 }
            ?? AnalyticsEngine.Rest.personalizedNeedHours(nightlyHours: nightlyHours, age: profile.age)
        AnalyticsEngine.Rest.personal = .init(needHours: sleepNeedHours, consistency: sleepConsistency,
                                              nightNeedHoursByDay: AnalyticsEngine.Rest.personal?.nightNeedHoursByDay ?? [:],
                                              nightConsistencyByDay: AnalyticsEngine.Rest.personal?.nightConsistencyByDay ?? [:],
                                              inBedTrustedNightByDay: AnalyticsEngine.Rest.personal?.inBedTrustedNightByDay ?? [:],
                                              plannedNight: AnalyticsEngine.Rest.personal?.plannedNight)

        // ── FIX 1 (main-actor jank): run the ENTIRE per-day enumeration OFF the main actor ───────────
        // Every `await store.…` read inside this loop has its continuation RESUME on the main actor
        // (the engine is `@MainActor`), so on a fresh-import 4000-day pass the ~32 000 read-resumes
        // monopolise the main actor for ~1 minute and SwiftUI can't render. The per-day reads + scoring
        // touch NO observed/`repo`/`profile` state , only the captured immutable inputs, the
        // `WhoopStore` actor, the nonisolated `registry`, and the pure `resolveDayOwner` /
        // `bandSleepStateSamples` / `AnalyticsEngine.analyzeDay`. So we hoist the whole loop into ONE
        // `Task.detached(priority:.utility)` whose continuations resume OFF the main actor, then hop back
        // here only to fold the results into observed state and `refresh()` once at the end.
        // The per-day SCORING ORDER, the `hr.count >= 200` skip, and the maxDays semantics are unchanged;
        // only the executor the reads resume on changes. Diagnostic (#691) lines are computed inside (pure
        // inputs) and returned so they can be replayed through `diagnosticSink` here, in the SAME order.
        let computedId = deviceId + "-noop"
        // The level each day's workouts measured before it. A manual setting still wins, day by day.
        let measuredMaxHR = await Self.measuredMaxHRLevels(repo: repo, store: store, strapId: deviceId,
                                                           pairedIds: regDevices.map(\.id), computedId: computedId,
                                                           age: Double(profile.age), maxDays: maxDays, now: now,
                                                           tzOffset: tzOffset)
        // Bind `deviceId` (a MainActor instance `let`) to a local Sendable `String` so the @Sendable
        // detached closure captures the VALUE, never `self` (which would be an isolation violation).
        let ownerFallbackId = deviceId
        // HRV window (#141): read ONCE. When the user picked deep-sleep HRV, the nightly HRV is RMSSD over deep
        // sleep only; default whole-night otherwise. Captured into the detached loop, threaded to analyzeDay.
        let deepHrvWindow = UserDefaults.standard.string(forKey: UnitPrefs.hrvWindowKey) == HrvWindow.deep.rawValue
        // #103/queue-11a: the SpO₂ candidate display toggle, read ONCE here and used only in pass 2: the day
        // loop works the candidate out either way. When ON, each night's candidate mean (WHOOP:
        // `spo2_candidate_82`; Oura: ceiling@100 `0x6F`, see the per-day block below) is written to
        // metricSeries as "spo2_candidate" under the "-noop" device ID, so the Blood Oxygen tile can
        // surface it as a "strap estimate (unverified)" fallback. Default OFF per the derived-biosignal
        // rule (CONTRIBUTING.md) — neither candidate is a validated calibration.
        let spo2CandidateDisplayOn = PuffinExperiment.spo2CandidateDisplayEnabled
        // Lab › "Shadow checks" (default off, instrumentation only), read once here like the toggle above.
        let shadowChecksOn = PuffinExperiment.shadowChecksEnabled
        let dayCycleMode = DayCycleMode.persisted(UserDefaults.standard.string(forKey: DayCycleMode.storageKey))

        // Zero the per-day probe counters so the line emitted after the steps phase describes THIS pass
        // and never accumulates across the back-to-back passes an offload storm is made of. Must precede
        // the day loop below, which is the scoring half of the owner probes. See `StoreProbeTally`.
        _ = StoreProbeRecorder.take()
        // ── #1005 BATTERY: per-day reuse cache setup (see `dayScanCache`) ────────────────────────────
        // The stager toggles are read per-day inside the loop below, but they are global (same value every
        // day); read them ONCE here too so the config signature can fold them without reaching into the
        // detached loop.
        let useSleepStagerV2Global = PuffinExperiment.experimentalSleepV2Enabled
        let useMotionAwareWakeGlobal = PuffinExperiment.motionAwareWakeEnabled
        // Cache eligibility for the whole pass. Owner-level eligibility (registered WHOOP) is checked per day.
        let dayCacheEligible = true
        // The pass config signature — every input that feeds `analyzeDay` but is NOT in the per-day key, so
        // a change to any of them must invalidate every cached night. baselines1 is signed structurally
        // (any BaselineState field change ⇒ a different string); Doubles by raw bit-pattern (exact, locale-
        // free). Only ever compared to itself in memory, so cross-platform string identity isn't required.
        //
        // The learned sleep need, regularity and usual mid-sleep time are left out on purpose. They move at
        // every midnight, and a past day does not follow them: need and regularity reach only the day's own
        // sleep score and Recovery, which pass 2 scores again with each night's own values, and the usual
        // mid-sleep time only picks the main night, which the loop checks per day
        // (`AnalyzeRecentDayCache.mainNightStands`). Reading one of them anywhere else in `analyzeDay` would
        // make a kept day stale: `AnalyzeDayLearnedHabitsTests` guards that.
        // Field names live in `dayCacheConfigFields`, in this exact order. Kept there rather than here so
        // the construction stays a plain value list. Add or reorder here and add or reorder there:
        // `changedConfigField` refuses to name anything when the counts disagree, but it cannot see a
        // REORDER, which would quietly label the wrong field.
        let dayCacheConfigSig = [
            String(describing: baselines1.hrv),
            String(describing: baselines1.restingHR),
            String(up.age.bitPattern), up.sex, String(up.stepTicksPerStep.bitPattern),
            // Weight and height feed the calorie figure in every scored day: an edit must drop the cache, not
            // serve the old calories until it ages out (upstream #2950).
            String(up.weightKg.bitPattern), String(up.heightCm.bitPattern),
            // One field: no "|" inside it, or `changedConfigField` counts too many fields and names nothing.
            ((maxHR.map { String($0.bitPattern) } ?? "nil") + "/" + (measuredMaxHR.values.max { $0.confirmedOn < $1.confirmedOn }?.stored ?? ""))
                .replacingOccurrences(of: "|", with: "/"),
            "\(tzOffset)",
            "\(useSleepStagerV2Global)", "\(useMotionAwareWakeGlobal)", "\(deepHrvWindow)",
            // #1545: MUST be here. The Effort recipe changes every day's strain, so a cached scan
            // produced under one method is stale the moment the user switches — serving it would show a
            // window of days scored by a recipe the user just turned off, with nothing to explain it.
            "\(effortMethodGlobal)",
            dayCycleMode.rawValue,
            dailyStrainIdentity,
            "\(dismissedWorkoutWindows.map { "\($0.start):\($0.end)" })",
        ].joined(separator: "|")
        // Drop the whole cache on a config change, then snapshot it into a Sendable `let` for the detached
        // loop (the engine is @MainActor; the loop can't touch `self`). The loop returns the updated cache
        // and we write it back after `.value`.
        // #2073: recorded, because a dropped cache leaves no entry to compare and the miss tally would
        // otherwise stay silent on the very case it exists to explain.
        // The first pass of a launch starts from the scans the last launch kept. They pass through the same
        // two gates as a scan held in memory: the settings signature just below, the day's own key in the loop.
        if !dayScanCacheRead {
            dayScanCacheRead = true
            if dayScanCache.isEmpty,
               let kept = await Task.detached(priority: .userInitiated, operation: {
                   KeptScans.load("days", as: DayScan.self)
               }).value, dayScanCache.isEmpty {
                dayScanCache = kept.days.mapValues { (key: $0.key, scan: $0.scan) }
                dayScanCacheConfigSig = kept.config
                dayScanCacheKept = (kept.config, kept.days.mapValues(\.key))
            }
        }
        var dayCacheConfigDropped = false
        var dayCacheConfigMoved = ""
        if dayCacheConfigSig != dayScanCacheConfigSig {
            dayCacheConfigMoved = Self.changedConfigField(previous: dayScanCacheConfigSig,
                                                          current: dayCacheConfigSig)
            dayScanCache.removeAll()
            dayScanCacheConfigSig = dayCacheConfigSig
            dayCacheConfigDropped = true
        }
        let inDayScanCache = dayScanCache
        // While the full-history repair is owed, a shorter pass keeps the days outside its window: a repair the app
        // was closed in resumes from them, also when a sync's pass runs first on the next launch.
        let keepsRepairDays = Self.historyRepairIsPending(
            effortDone: UserDefaults.standard.bool(forKey: Self.effortRescoreFlagKey),
            sleepWearDone: UserDefaults.standard.bool(forKey: Self.sleepWearRescoreFlagKey),
            chargeBaselineDone: UserDefaults.standard.bool(forKey: Self.chargeBaselineRescoreFlagKey),
            noFootfallStepsDone: UserDefaults.standard.bool(forKey: Self.noFootfallStepsRescoreFlagKey),
            sleepScoreFormulaDone: UserDefaults.standard.bool(forKey: Self.sleepScoreFormulaRescoreFlagKey))

        let queuedFlag = rescoreQueued
        // With the app open someone is waiting on these scores, so the pass does not yield to everything else.
        // The work and the results are the same either way; only how soon they land changes.
        let passPriority: TaskPriority = reScoreStartedBackgrounded ? .utility : .userInitiated
        let loopStart = DispatchTime.now().uptimeNanoseconds
        let (scanned, skippedDayLines, updatedDayScanCache, keptInLoop):
            ([DayScan], [String], [String: (key: String, scan: DayScan)], [String: String]?) = await Task.detached(priority: passPriority) {
            var out: [DayScan] = []
            // Days skipped below (too few HR samples) never get a DayScan, so this diagnostic can't ride
            // along on one; carried out alongside `out` and replayed through `diagnosticSink` on the main
            // actor below, same as `rhrLine`/the trace arrays. Mirrors the Kotlin `diag` sink.
            var skippedDayLines: [String] = []
            // #1121: days skipped for too little raw HR, collected and emitted as ONE line after the loop
            // instead of one line each, every pass — see `skippedSleepDaysLine`. A LOCAL here, where the
            // Kotlin twin has to use a field: its `analyzeRecentOnCpu` is `suspend` and sits against the JVM
            // method-size ceiling, so an extra local live across the loop costs a save/restore at every
            // suspension point. No such constraint applies here, and the emitted line is identical either
            // way — do not "align" the two shapes.
            var skippedSleepDays: [(day: String, hrSamples: Int)] = []
            // #1005: the reuse cache, snapshotted in from the main-actor stored property; mutated here and
            // returned so it can be written back after `.value`. `dayCacheReused` counts hits for a one-line
            // diagnostic carried on `skippedDayLines`.
            var dayScanCacheLocal = inDayScanCache
            // The day keys last written to the kept scans from inside this loop; nil when nothing was written.
            var keptInLoop: [String: String]?
            // When the loop last wrote them (the loop's start before the first write), how long that write took,
            // and whether a day was scored since.
            var keptInLoopAt = Date()
            var keptInLoopTook: TimeInterval = 0
            var keptInLoopOwed = false
            var dayCacheReused = 0
            // #2073: WHY a night missed, tallied by cause. The reuse count alone cannot separate "today's
            // heart rate grew" from "something shared by all 21 keys moved", and those need different fixes.
            var dayCacheMissBy: [String: Int] = [:]
            // #2073: a cache dropped wholesale leaves NO entry to compare, so without this the tally would
            // stay silent and the line would read reused=0/21 with nothing saying why.
            if dayCacheConfigDropped { dayCacheMissBy["configDropped(\(dayCacheConfigMoved))"] = 1 }
            // #1538: per-phase cost tally. `prep` brackets the nine windowed store reads plus the
            // session matching that sits between them and `analyzeDay`; `score` brackets `analyzeDay`
            // itself. Emitted once per pass beside the reuse line.
            var dayPrepSeconds = 0.0
            var dayScoreSeconds = 0.0
            // #1538: days that were actually cacheable this pass (freshly scored AND stored under a key).
            // Together with `dayCacheReused` this is the honest denominator for the reuse ratio — see the
            // diagnostic at the end of the loop.
            var dayCacheCacheable = 0
            // #1538: backward sliding read buffers for the two heavy streams. Pass 1 walks backwards over
            // 54-hour windows on a 24-hour stride, so consecutive days overlap by 30 hours and every row
            // was being materialised ~2.25x per pass. These read the missing stride only; every case the
            // planner cannot prove safe falls back to exactly the read that shipped before them. HR and
            // R-R only: the other eight streams are thousands of rows against these two's tens of
            // thousands, so this is nearly all of the win for two call sites of blast radius.
            // Each window's read cap and its truncation threshold must be the SAME number: the window
            // declines to slice a read that came back at the cap, because `ORDER BY ts ASC LIMIT` drops the
            // NEWEST rows. Were the two to drift apart, a truncated read would stop being recognised and the
            // buffer would be sliced while missing its tail — wrong scoring inputs, silently. Passing one
            // `StreamReadCap` value into both slots below keeps that guarantee per stream.
            //
            // #1538: the two streams no longer share ONE cap. 200,000 was sized for HR (a full 54h window is
            // ~194,400 rows, 3% under) and silently truncated R-R, which is per-BEAT and runs to 233k-389k
            // over the same window. A field capture showed `rr[... truncated=10]` — ten nights scored on R-R
            // missing its tail. See `StreamReadCap` for the arithmetic.
            let hrWindow = SlidingStreamWindow<HRSample>(tsOf: { $0.ts }, limit: StreamReadCap.hr) { o, f, t in
                try? await store.hrSamples(deviceId: o, from: f, to: t, limit: StreamReadCap.hr)
            }
            let activeWhoop5RR = (try? await store.isWhoop5RRSource(deviceId: regActiveId)) ?? true
            let rrWindow = SlidingStreamWindow<RRInterval>(tsOf: { $0.ts }, limit: StreamReadCap.rr) { o, f, t in
                try? await store.rrIntervals(deviceId: o, from: f, to: t, limit: StreamReadCap.rr,
                                            unlabelledAliasOfWhoop5: activeWhoop5RR && o == Repository.whoopSource)
            }
            // Motion, the same way: a night's gravity overlaps the next one's by 30 hours as well.
            let gravWindow = SlidingStreamWindow<GravitySample>(tsOf: { $0.ts }, limit: StreamReadCap.gravity) { o, f, t in
                try? await store.gravitySamples(deviceId: o, from: f, to: t, limit: StreamReadCap.gravity)
            }
            var paceMark = DispatchTime.now().uptimeNanoseconds
            for offset in 0..<maxDays {
                // A pass frozen overnight wakes when the app opens, holding inputs from before the sync. Its
                // results will be discarded below, so stop here: every further day only delays the pass that
                // scores the real night (2 min 14 s of it in a tester's log of 30 Oct 2026).
                let elapsed = Date().timeIntervalSince(reScoreWallStart)
                let cpu = RescoreBackgroundScheduler.processCPUSeconds().flatMap { end in reScoreCPUStart.map { end - $0 } }
                if !preserveUnscoredHistory, maxDays <= 21,
                   reScoreStartedBackgrounded || IntelligenceEngine.frozenPass(elapsed: elapsed, cpuSeconds: cpu),
                   IntelligenceEngine.staleSuspendedPass(startedAt: reScoreWallStart, now: Date(),
                                                         forcedPending: queuedFlag.isSet) { break }
                if offset > 0 { await RescoreBackgroundScheduler.paceIfBackgrounded(since: &paceMark) }
                // The day's own local midnight and UTC offset, so a summer day scored in winter (a repair
                // pass) starts at its own midnight, not an hour off it.
                let (dayStart, dayTzOffset) = Self.localDay(daysBefore: offset, nowLocalMidnight: nowLocalMidnight,
                                                            nowOffset: tzOffset)
                let day = AnalyticsEngine.dayString(dayStart, offsetSec: dayTzOffset)
                // Read a generous window around the night that ends on `day`; the stager finds the span.
                let from = dayStart - StreamReadCap.lookbackSeconds
                // Sleep read-window END — see `sleepReadWindowEnd`.
                let to = Self.sleepReadWindowEnd(dayStart: dayStart,
                                                 nowLocalMidnight: nowLocalMidnight,
                                                 now: now)

                // I2: pick the single device that owns this day, and read ITS streams below. With one device
                // this resolves to `deviceId` (active strap, has data → priority 0), so nothing changes; with
                // multiple sources the day is scored from exactly one (active strap > other live straps >
                // imports, or a locked override). Falls back to `deviceId` if the registry is unreadable.
                let owner = await Self.resolveDayOwner(day: day, from: from, to: to, store: store,
                                                       devices: regDevices, activeId: regActiveId,
                                                       registry: registry, fallbackDeviceId: ownerFallbackId)

                // ── #1005 BATTERY: per-day reuse (see `dayScanCache`) ───────────────────────────────
                // Reuse this night's already-scored `DayScan` when its scored inputs are provably unchanged
                // since we last scored it THIS session, skipping the 7 stream reads + `analyzeDay`. Gated to a
                // registered WHOOP owner (4.0 or 5/MG) via the UN-coalesced `forRegistryDevice` — which
                // returns nil for a ring/import/unknown, so the cache never treats one as a WHOOP (a ring's
                // `providedSleep` could change a day without an HR move; a WHOOP normally streams gravity, so
                // its `providedSleep` is empty and the reuse is byte-identical — and since #1801 a WHOOP with
                // NO gravity gets an HR-only `providedSleep` instead, which is derived from the very HR the
                // key already fingerprints, so the reuse stays sound by a different route). The per-day key folds the
                // night's HR fingerprint (a narrower per-day witness than the whole-pass raw-input gate).
                // Pass-global inputs (profile/baselines1/toggles) already dropped the whole cache above on
                // change. A miss falls straight through to the identical full path.
                var dayCacheKey: String? = nil
                if dayCacheEligible,
                   DeviceFamily.forRegistryDevice(
                        model: regDevices.first(where: { $0.id == owner })?.model,
                        brand: regDevices.first(where: { $0.id == owner })?.brand) != nil {
                    if let inputs = try? await store.dayInputFingerprints(deviceId: owner, from: from, to: to) {
                        let fp = inputs.hr, streamFp = inputs.streams
                        let imported = owner == Repository.whoopSource
                            ? (try? await store.sleepSessions(deviceId: owner, from: from, to: to, limit: 4000)) ?? [] : []
                        let key = AnalyzeRecentDayCache.cacheKey(
                            owner: owner, hrCount: fp.count, hrMaxTs: fp.maxTs,
                            // #29: the OTHER scored streams for this night. Without it a night whose R-R
                            // (or resp/SpO2) landed after its HR keys identically to the HR-only scan it
                            // was scored from, and the HRV-less result is re-served for the rest of the
                            // session — force refresh included, since `force` only bypasses the whole-pass
                            // watermark gate above, never this one. Both reads are index-only aggregates
                            // over the same `(deviceId, ts)` keys; a miss costs the 7 full stream reads
                            // this gate exists to skip.
                            // A ride or swim added or re-labelled moves the day's steps without moving a stream.
                            streams: streamFp + "|rrAlias5=\(activeWhoop5RR && owner == Repository.whoopSource)"
                                + "|noFootfall=\(Self.daySpans(stepExclusionSpans, dayStart: dayStart).map { "\($0.lowerBound)-\($0.upperBound)" })"
                                + Self.energySpanKey(energySpans, dayStart: dayStart)
                                + (stepPlans[owner]?.recipe(for: day).map { "|steps=\($0.key)" } ?? "")
                                + AnalyzeRecentDayCache.outsideStreams(
                                    windowEnd: to, isToday: offset == 0, now: now, maxHR: measuredMaxHR[day]?.bpm,
                                    importedNights: imported.map { (start: $0.startTs, end: $0.endTs) }),
                            hrvWindowDetail: false)
                        dayCacheKey = key
                        if dayScanCacheLocal[day] == nil {
                            // No entry at all: a first pass, a night new to the window, or a cache just
                            // dropped wholesale. Counted so a total miss always carries a cause.
                            dayCacheMissBy["absent", default: 0] += 1
                        }
                        if let cached = dayScanCacheLocal[day] {
                            let sameNight = AnalyzeRecentDayCache.mainNightStands(
                                cached.scan.result, offsetSec: dayTzOffset, habitualMidsleepSec: habitualMidsleepSec)
                            if cached.key == key, sameNight {
                                out.append(cached.scan)
                                dayCacheReused += 1
                                continue
                            }
                            let why = cached.key == key ? "mainNight"
                                : AnalyzeRecentDayCache.missReason(cachedKey: cached.key, freshKey: key)
                            dayCacheMissBy[why, default: 0] += 1
                        }
                    }
                }

                // #1538: split the per-day cost into the READ+PREP phase and the SCORE phase. The pass has
                // only ever timed itself end to end, so whether ~22.6 s per night is spent materialising
                // ~2.25 windows' worth of rows or inside `analyzeDay` is unmeasured — and that split is
                // what decides whether narrowing the read windows is worth building at all. Measured, not
                // guessed, for the same reason the day-cache duration is.
                let tPrep0 = Date()
                let hr = await hrWindow.rows(owner: owner, from: from, to: to)
                guard hr.count >= IntelligenceEngine.minHrSamples else {
                    // This day still paid for its read; count it, or the tally under-reports exactly the
                    // sparse-history installs where reads dominate most.
                    dayPrepSeconds += Date().timeIntervalSince(tPrep0)
                    skippedSleepDays.append((day: day, hrSamples: hr.count))
                    continue
                }
                let strictWhoop5RR = (try? await store.isWhoop5RRSource(deviceId: owner,
                    unlabelledAliasOfWhoop5: activeWhoop5RR && owner == Repository.whoopSource)) ?? true
                let rr = await rrWindow.rows(owner: owner, from: from, to: to, allowReuse: !strictWhoop5RR)
                // `forScoring` drops an Oura ring's respiration rows: those are the ring's OWN per-window
                // RATE (0x6A, milli-bpm, ~1 row per 5 min), stored as instrumentation, while the stager
                // reads this stream as a ~1 Hz raw ADC waveform. Refusing by provenance keeps the
                // instrumentation out of every scored path by construction rather than by cadence luck.
                // A WHOOP owner is unaffected, and this day scores exactly as it did before those rows
                // existed. See `OuraRespScale.forScoring`.
                // ONE read, TWO consumers, and they must not be confused for each other. `forScoring`
                // strips an Oura ring's rows from the STAGER's input: the stager reads this stream as a
                // ~1 Hz raw ADC waveform and peak-detects it, and the ring's rows are a per-window RATE —
                // the wrong shape, however good the rate. `forVendorRate` hands those same rows to
                // `analyzeDay` as what they are: the device's OWN measured respiratory rate, which
                // becomes the night's `respRateBpm` instead of the RSA estimate. A WHOOP owner gets the
                // rows in the first list and nothing in the second, so its night is unchanged.
                let respRows = (try? await store.respSamples(deviceId: owner, from: from, to: to,
                                                             limit: 200_000)) ?? []
                let resp = OuraRespScale.forScoring(respRows, deviceId: owner)
                let vendorResp = OuraRespScale.forVendorRate(respRows, deviceId: owner)
                let grav = await gravWindow.rows(owner: owner, from: from, to: to)
                let steps = (try? await store.stepSamples(deviceId: owner, from: from, to: to, limit: 200_000)) ?? []
                let skin = (try? await store.skinTempSamples(deviceId: owner, from: from, to: to, limit: StreamReadCap.skin)) ?? []
                // #93: WHOOP 4.0 raw SpO2 PPG samples for the night; analyzeDay banks the nightly red/IR ADC
                // means on the DailyMetric. Empty on a 5/MG (no v24 spo2 channels) → the raw means stay nil.
                let spo2 = (try? await store.spo2Samples(deviceId: owner, from: from, to: to, limit: 200_000)) ?? []
                // #938: the strap family that WROTE this owner's skin-temp rows, so analyzeDay converts the raw
                // register on the right scale (5/MG banks centidegrees, a WHOOP 4.0 v24 tenths). The
                // registry knows each device's model; unknown/non-WHOOP owners fall back to `.whoop5` (the prior
                // /100 behaviour), so this only changes the mapping for a device positively identified as a 4.0.
                let skinFamily = Self.skinTempFamily(forOwner: owner, devices: regDevices)
                // #1467: the worn-gate timestamp tolerance for this owner (0 for WHOOP, byte-identical).
                let skinWornToleranceSec = Self.skinTempWornToleranceSec(forOwner: owner, devices: regDevices)
                // Wrist-wear events in the night window, paired into off-wrist [start, end) intervals for the
                // off-wrist sleep backstop (#500). The HR-gap proxy in the stager is the always-on guard;
                // these explicit intervals sharpen it under the FRACTIONAL rule (#504) , a session is dropped
                // only when its off-wrist coverage reaches maxOffWristSleepFraction, so a real night with a
                // short off-wrist tail survives. Pairing needs WRIST_ON too (to bound each interval); a span
                // still open at the window end closes at `to`. Empty when the strap emitted no wrist events.
                let wristEvents = (try? await store.events(deviceId: owner, from: from, to: to, limit: 50_000)) ?? []
                let wristOff = AnalyticsEngine.offWristIntervals(events: wristEvents, windowEnd: to, hr: hr)

                // Calendar-day window for the ADDITIVE daily totals (steps + calories). The night window
                // above is anchored to the current time-of-day and ends at dayStart+12h, so for a PAST
                // day whose late hours sit after that bound those hours are never read and the totals
                // undercount. Read exactly [localMidnight(day), localMidnight(day)+86400) and hand it to
                // analyzeDay's dayHr/daySteps, which use it ONLY for those totals. `dayStart` is already a
                // LOCAL midnight; midnightLocal is idempotent on it (the store range is inclusive, so end
                // at -1 s). (#277 , local-day bucketing.)
                let dayMid = Self.midnightLocal(dayStart, offsetSec: dayTzOffset)
                let dayEnd = dayMid + 86_400 - 1
                let dayHrEndTimestamp = Double(min(dayEnd + 1, now))
                // Same `owner` as the night window above (I2): the additive day totals must come from the
                // one device that owns the day, never a mix.
                // #997 (ryanbr): for a PAST day (20 of 21 in the default scan) the night window above reads
                // through to nextMidnight, so the calendar day [dayMid, dayEnd] is a strict subset of the
                // hr/steps/grav lists already in memory — derive the day streams by filtering them
                // (AnalyticsEngine.daySliceFromNight) instead of a second store read (~60 redundant reads
                // per pass, incl. the big HR ones). TODAY (its day runs past the 18 h night cap) and a
                // night read that hit the 200_000 limit DECLINE (nil) and read directly, so the shortcut
                // can only ever skip work, never change data. Byte-identical: same owner, same inclusive
                // bounds, same ts-ASC order as the direct read. (`??` can't take an `await` right-hand
                // side, hence the explicit if/else at each site.)
                let dayHr: [HRSample]
                if let slice = AnalyticsEngine.daySliceFromNight(hr, nightLo: from, nightHi: to,
                                                                 dayLo: dayMid, dayHi: dayEnd, ts: { $0.ts }) {
                    dayHr = slice
                } else {
                    dayHr = (try? await store.hrSamples(deviceId: owner, from: dayMid, to: dayEnd, limit: 200_000)) ?? []
                }
                let daySteps: [StepSample]
                if let slice = AnalyticsEngine.daySliceFromNight(steps, nightLo: from, nightHi: to,
                                                                 dayLo: dayMid, dayHi: dayEnd, ts: { $0.ts }) {
                    daySteps = slice
                } else {
                    daySteps = (try? await store.stepSamples(deviceId: owner, from: dayMid, to: dayEnd, limit: 200_000)) ?? []
                }
                // Full calendar-day gravity for WORKOUT detection. The night window above ends at
                // dayStart+12h (≈ noon), so an afternoon/evening workout sits outside it and was only
                // detected once a later pass re-read it through the next night window , a ~day lag. This
                // [localMidnight, localMidnight+24h) read (today: clamped to `now` by the store) lets the
                // detector see the whole day, so a 5 pm run shows up on the same day.
                let dayGrav: [GravitySample]
                if let slice = AnalyticsEngine.daySliceFromNight(grav, nightLo: from, nightHi: to,
                                                                 dayLo: dayMid, dayHi: dayEnd, ts: { $0.ts }) {
                    dayGrav = slice
                } else {
                    dayGrav = (try? await store.gravitySamples(deviceId: owner, from: dayMid, to: dayEnd, limit: 200_000)) ?? []
                }
                // The day's beats, for the loose-strap filter on Effort (`LooseStrapHR`). Read only for a confirmed
                // WHOOP 4.0, the one family that filter applies to.
                let strainFamily = DeviceFamily.confirmedRegistryFamily(
                    model: regDevices.first(where: { $0.id == owner })?.model,
                    brand: regDevices.first(where: { $0.id == owner })?.brand)
                var dayRr: [RRInterval] = []
                if strainFamily == .whoop4 {
                    if let slice = AnalyticsEngine.daySliceFromNight(rr, nightLo: from, nightHi: to,
                                                                     dayLo: dayMid, dayHi: dayEnd,
                                                                     limit: StreamReadCap.rr, ts: { $0.ts }) {
                        dayRr = slice
                    } else {
                        dayRr = (try? await store.rrIntervals(deviceId: owner, from: dayMid, to: dayEnd,
                                                              limit: StreamReadCap.rr)) ?? []
                    }
                }

                // CONSUME (#531 / #175): the strap's OWN band sleep_state for the night window as timestamped
                // (ts, state) samples, so the H7 morning-stillness guard can confirm a borderline re-onset
                // against the strap's OWN scored band, AND analyzeDay can grid it per session for persistence.
                // #175 wired the RAW `sleepStateSample` stream end to end: read it directly from `owner` (the
                // strap that owns this night) so it is available THIS pass, not one pass behind, and it comes
                // from the real offload rather than a read-its-own-write of the per-session JSON. A WHOOP 4.0
                // banks only asleep and wake (v24 @84). An unbanded window → the guard falls back to the HR
                // bar and no per-session state is persisted. Honest: only real banded epochs are ever surfaced.
                // Fall back to the prior pass's persisted per-session state when the raw stream is absent (an
                // older DB banded before the v21 stream landed), so a legacy install keeps the H7 confirm.
                var bandSleepState = (try? await store.sleepStateSamples(deviceId: owner, from: from, to: to))?
                    .map { (ts: $0.ts, state: $0.state) } ?? []
                if bandSleepState.isEmpty {
                    bandSleepState = await Self.bandSleepStateSamples(computedId: computedId,
                                                                     from: from, to: to, store: store)
                }
                // Alarm rings the wearer heard in this window: after one, lying awake in bed is not sleep.
                let alarmRings = await AlarmRings.heard(store: store, deviceId: owner, from: from, to: to)

                // #690: read the experimental-V2 toggle ONCE here (off the detached executor, matching the
                // Repository self-heal call site) and capture the Bool, so the Settings toggle now drives the
                // NORMAL detected-night staging path , not only the userEdited self-heal restage.
                // V2 is the default staging engine for EVERY strap (the toggle defaults on); turn it off to
                // fall back to V1. WHOOP 4.0 is unvalidated either way — V2 can over-stage on sparse motion
                // (#319) and V1 can badly UNDER-stage deep/REM (kavemang, #347), so neither is proven; the
                // toggle is the honest escape until real 4.0 ground truth settles it (#271/#319). Matches the
                // self-heal restage below, which reads the same toggle.
                let useSleepStagerV2 = PuffinExperiment.experimentalSleepV2Enabled
                // #364 follow-up: read the motion-aware wake refinement toggle the same way (once, off the
                // detached executor). Default OFF — see `PuffinExperiment.motionAwareWakeEnabled`. It only
                // ever runs AFTER whichever stager above just ran, and self-gates on the night's observed
                // gravity + step density, so flipping it on is a no-op for any night too sparse to trust.
                let useMotionAwareWake = PuffinExperiment.motionAwareWakeEnabled

                // Already OFF the main actor , score directly (the prior nested `Task.detached` here only
                // existed to hop off the main actor; the whole loop now runs off it, so the score is computed
                // inline with the identical inputs and identical result).
                // #804 Fix A: when this day's owner is a device that sends NO usable gravity vector — so the
                // motion detector can't stage the night and it scored blank — AND it has persisted its OWN
                // hypnogram under its device namespace (an Oura ring's SleepNet night, #773), hand that
                // hypnogram to analyzeDay so the night scores. Gated on absent gravity (`grav.count < 2` — a
                // ring streams zero; a WHOOP always streams a gravity vector, sparse-but-present on a 4.0) plus
                // a non-canonical-WHOOP-import owner, so WHOOP straps and the "my-whoop" import namespace are
                // untouched; analyzeDay still lets a DETECTED session win where the two overlap. Reconstruct the
                // pure SleepSession from each stored CachedSleepSession (a minute-dict import row decodes to
                // nothing and is skipped, so only real stage timelines are injected).
                // #804 Fix A + #1801. #804 hands over a device's OWN persisted hypnogram (an Oura ring's SleepNet
                // night) on a day with no motion in its night, and is deliberately not applied to the import
                // namespace. #1801 stages from heart rate where nothing else covers the night, for any owner:
                // `resolveDayOwner` returns the imported id whenever the owner source is absent, so an owner check
                // there skipped a live 5/MG install. Each heart-rate night is judged inside its own interval
                // (`SleepStager.hrFallbackSessions`), so motion elsewhere in the window cannot hide it, and only a
                // stored night it overlaps drops it (audit 2026-12-19).
                var providedSleep: [SleepSession] = []
                var stored: [SleepSession]? = nil
                // The night's own motion, not the read window's: a stalled offload leaves older rows in the
                // 54 h window while the night after has none (DX c87dc8d03, ryanbr/noop#2890).
                if owner != Repository.whoopSource, SleepStager.nightMotionRows(grav, dayStart: dayStart) < 2 {
                    stored = ((try? await store.sleepSessions(deviceId: owner, from: from, to: to,
                                                              limit: 4000)) ?? [])
                        .compactMap { AnalyticsEngine.sleepSession(fromProvided: $0) }
                    providedSleep = stored ?? []
                }
                if providedSleep.isEmpty {
                    // The phone's locks can move a motionless night's start back to going to bed (issue 9).
                    let candidates = SleepStager.hrFallbackSessions(day: day, hr: hr, rr: rr, resp: resp, grav: grav,
                                                                    dayStart: dayStart,
                                                                    phoneLocks: SleepStager.nightMotionRows(grav, dayStart: dayStart) < 2
                                                                        ? PhoneUse.locks(PhoneUse.events(), from: from, to: to) : [])
                    if !candidates.isEmpty {
                        if stored == nil {
                            stored = ((try? await store.sleepSessions(deviceId: owner, from: from, to: to,
                                                                      limit: 4000)) ?? [])
                                .compactMap { AnalyticsEngine.sleepSession(fromProvided: $0) }
                        }
                        providedSleep = candidates.filter { c in
                            !(stored ?? []).contains { $0.start < c.end && c.start < $0.end }
                        }
                    }
                }

                let tScore0 = Date()
                dayPrepSeconds += tScore0.timeIntervalSince(tPrep0)
                // #1770 follow-up: the Effort ring's funnel. Collected here rather than sent straight
                // to `diagnosticSink`, because that sink is main-actor isolated and this loop is not —
                // the same reason `hrvDiag` is carried on the scan and replayed below. A local buffer
                // crosses no actor.
                var strainDiagLines: [String] = []
                let res = AnalyticsEngine.analyzeDay(day: day,
                                                     strainDiag: { strainDiagLines.append($0) },
                                                     hr: hr, rr: rr, resp: resp,
                                                     vendorResp: vendorResp, gravity: grav,
                                                     steps: steps, dayHr: dayHr,
                                                     dayHrEndTimestamp: dayHrEndTimestamp,
                                                     daySteps: daySteps,
                                                     stepExclusions: Self.daySpans(stepExclusionSpans, dayStart: dayStart),
                                                     stepRecipe: stepPlans[owner]?.recipe(for: day),
                                                     energySpans: Self.daySpans(energySpans, dayStart: dayStart),
                                                     dayGravity: dayGrav,
                                                     dayRr: dayRr, strainFamily: strainFamily,
                                                     skinTemp: skin,
                                                     skinTempFamily: skinFamily,   // #938
                                                     coldSkinOffWrist: Self.coldSkinOffWrist(forOwner: owner, devices: regDevices),
                                                     skinTempWornToleranceSec: skinWornToleranceSec,   // #1467
                                                     spo2: spo2,                   // #93
                                                     profile: up, baselines: baselines1, maxHROverride: maxHR ?? measuredMaxHR[day].map { $0.bpm }.flatMap { MaxHeartRate.resolve(override: nil, age: up.age, measured: $0).bpm },
                                                     tzOffsetSeconds: dayTzOffset, wristOff: wristOff,
                                                     sleepNeedHours: sleepNeedHours,
                                                     sleepConsistency: sleepConsistency,
                                                     habitualMidsleepSec: habitualMidsleepSec,
                                                     bandSleepState: bandSleepState,
                                                     alarmRings: alarmRings,
                                                     // #690: thread the V2 toggle into the NORMAL staging path so
                                                     // it affects detected nights, not just the self-heal restage.
                                                     useSleepStagerV2: useSleepStagerV2,
                                                     // #364 follow-up: same threading for the motion-aware wake
                                                     // refinement post-pass.
                                                     useMotionAwareWake: useMotionAwareWake,
                                                     // 11 Nov 2026: lying down and the final waking come from
                                                     // the night model, see `NightTimesMix`.
                                                     mixNightTimes: true,
                                                     phoneUse: PhoneUse.intervals(from: from, to: to),
                                                     phoneLongUse: PhoneUse.lockedUse(from: from, to: to),
                                                     // #804 Fix A: the owner's own device-provided hypnogram
                                                     // (empty for WHOOP / non-ring days → default path).
                                                     providedSleep: providedSleep,
                                                     deepHrvWindow: deepHrvWindow,
                                                     effortMethod: effortMethodGlobal)
                dayScoreSeconds += Date().timeIntervalSince(tScore0)
                // #195: whole-night HRV cleaning-pipeline summary for the always-on strap log, so a "reads ~2x
                // too high" report is triageable without the HRV test mode: RMSSD vs SDNN (rmssd >> sdnn =
                // beat-to-beat jitter surviving the ectopic filter, not real HRV), meanNN as an HR sanity-check,
                // and how many R-R intervals survived cleaning (a low count also flags the sparse-capture /
                // calibration side — `nInput` is set before the min-beats gate, so a sparse night still shows
                // its count with rmssd=nil). A SEPARATE analyzer pass over the in-sleep R-R — does NOT touch the
                // shipped windowed avgHrv. Built here (loop 1) where `rr` is in scope, but EMITTED in the
                // main-actor replay loop below (diagnosticSink is main-actor isolated), carried on `hrvDiag`.
                // Byte-identical to the Kotlin line.
                // #2425: the MAIN night the #1118 gate judged, not every session of the day pooled over the
                // gaps between them; see `AnalyticsEngine.hrvDiagnosticRows`. `hrvOverCounted` and the RSA
                // resp gate below read the same rows, so they now agree with the gate too.
                let sleepRrRows = AnalyticsEngine.hrvDiagnosticRows(
                    rr, mainNight: res.mainNightBlocks,
                    fallback: res.cachedSleep.map { SleepStageTotals.NightBlock(start: $0.startTs, end: $0.endTs) })
                let sleepRr = sleepRrRows.map { Double($0.rrMs) }
                let hrvDiag: String?
                let hrvOverCounted: Bool?   // #1118: nil = no in-sleep R-R (no HRV to caveat)
                // #1331: the RSA gate's inputs, carried to the resp diagnostic below. Declared out here because
                // the HRV block is one scope deeper; a night with no sleep R-R leaves them nil and the resp line
                // falls back to its original one-field form.
                var respGateAcc: Double?
                var respGateIntegrity: String?
                if sleepRr.isEmpty {
                    hrvOverCounted = nil
                    // #1244: no in-sleep R-R means no HRV summary. If the whole night also detected NO
                    // session (past the ≥200-HR gate → this is the "HR tracked, no sleep" case), carry a
                    // counts-only reason line on the SAME loop-1 diagnostic channel (emitted in the
                    // main-actor replay below) so the report says WHY the stager found nothing. `window` is
                    // the read span in whole hours (30 h back → next local midnight, or +18 h for today).
                    if res.cachedSleep.isEmpty {
                        // from/to are Int unix seconds; the span is always a whole-hour multiple
                        // (30 h + 24 h, or 30 h + 18 h), so integer division is exact. Matches Kotlin.
                        let windowHours = (to - from) / 3_600
                        // Attribute each provided session the same way `analyzeDay` does — by the LOCAL
                        // day its END falls in — so this line and the filter that emptied the night agree
                        // by construction rather than by two readings of the same rule.
                        let longestProvided = Self.longestProvidedForDiag(providedSleep)
                        hrvDiag = Self.sleepDetectNoNightLogLine(
                            day: day, hrCount: hr.count, rrCount: rr.count, respCount: resp.count,
                            gravCount: grav.count, stepCount: steps.count,
                            providedCount: providedSleep.count,
                            providedEndingOnDay: providedSleep.filter {
                                AnalyticsEngine.dayString($0.end, offsetSec: dayTzOffset) == day
                            }.count,
                            providedLongestMin: longestProvided.map { ($0.end - $0.start) / 60 },
                            providedLongestEndDay: longestProvided.map {
                                AnalyticsEngine.dayString($0.end, offsetSec: dayTzOffset)
                            },
                            windowHours: windowHours,
                            skinCount: skin.count)
                    } else {
                        hrvDiag = nil
                    }
                } else {
                    let h = HRVAnalyzer.analyze(rawRR: sleepRr)
                    func ms(_ v: Double?) -> String { v.map { String(format: "%.0f", $0) } ?? "nil" }
                    let rej = h.nInput > 0 ? String(format: "%.0f", 100 * (1 - Double(h.nClean) / Double(h.nInput))) : "0"
                    // #257: coverage (sum of NN ÷ wall-clock span; > 1.0 is impossible without double-counted
                    // R-R) + exact-duplicate beat count, so a "reads ~2x too high" report is self-diagnosing
                    // from the always-on log instead of hand-computing beat density.
                    let ts = sleepRrRows.map { $0.ts }
                    // Computed ONCE and reused for both the formatted field and the verdict below:
                    // collapsedCoverage sorts and de-dups the whole night's R-R (tens of thousands of rows
                    // on a dense capture), and this runs per day across a full re-score.
                    let covVal = HRVAnalyzer.rrCoverage(tsSec: ts, rrMs: sleepRr)
                    let cov = String(format: "%.2f", covVal)
                    // #550: collapsedCov previews a same-second R-R de-dup — well below `coverage` ⇒ the
                    // over-count is same-second (a dedup fix would work); still high ⇒ cross-second overlap.
                    let colCovVal = HRVAnalyzer.collapsedCoverage(tsSec: ts, rrMs: sleepRr)
                    let colCov = String(format: "%.2f", colCovVal)
                    let dup = HRVAnalyzer.duplicateBeatCount(tsSec: ts, rrMs: sleepRr)
                    // #550: state the CONCLUSION, not just the evidence. Reading coverage against
                    // collapsedCov is what distinguishes a same-second over-count (a de-dup would fix it)
                    // from a cross-second one (it would not) — a rule that lived only in the comment above,
                    // so triaging an "HRV reads ~2x high" report required knowing it. Now the line says which.
                    let verdict = HRVAnalyzer.classifyCoverage(coverage: covVal, collapsed: colCovVal)
                    // #550 follow-up: having stated the conclusion, ACT on it. SDNN is a spread over every
                    // interval, so an over-counted night inflates it directly — a ring whose banked R-R
                    // covers 1.25x its wall-clock reads ~197 ms across a sleeping night, against a 40-100 ms
                    // physiological range. Printing that number beside the verdict that says it cannot be
                    // trusted invites it to be read as a measurement, so it is withheld instead; the
                    // `rrIntegrity=` field on the same line says why. meanNN is NOT withheld: mean rate
                    // survives an over-count. RMSSD is not withheld FROM THIS LINE either, but it no longer
                    // reaches the card, the daily row or the baseline on an over-counted night — the gate
                    // that stops it lives in `SleepStager.sessionAvgHRV` (#1118). Printing the computed
                    // value here while the app refused to use it is a known wart, held back to keep this
                    // line byte-identical to the Kotlin twin, whose method budget has no room for it.
                    // P7' follow-up: the over-count verdict is necessary but NOT sufficient. The
                    // 2026-08-06 Oura night measured coverage 1.03 / `plausible` — no duplication at
                    // all, its records tiling the timeline at a fill ratio of 0.990 — and still printed
                    // SDNN 174 ms. A BANKED stream stamps a whole record of intervals on one timestamp,
                    // so its stored values are a decomposition of a record period, not beat-to-beat
                    // measurements: the per-record SUM is right to ~1% (meanNN and RHR stay correct and
                    // WHOOP-validated) while the individual intervals are not. Gate on that too.
                    let accVal = HRVAnalyzer.beatAccurateFraction(tsSec: ts, rrMs: sleepRr)
                    respGateAcc = accVal
                    let acc = String(format: "%.2f", accVal)
                    let sdnnField = HRVAnalyzer.beatSpreadIsTrustworthy(verdict)
                        && HRVAnalyzer.beatValuesAreTrustworthy(beatAccurateFraction: accVal)
                        ? "\(ms(h.sdnn))ms" : "withheld"
                    var diagLine = "hrv diag day=\(res.daily.day) rmssd=\(ms(h.rmssd))ms sdnn=\(sdnnField) "
                        + "meanNN=\(ms(h.meanNN))ms rr=\(h.nInput)/\(h.nClean) rejected=\(rej)% coverage=\(cov) collapsedCov=\(colCov) dupBeats=\(dup) "
                        + "beatAccurate=\(acc) "
                        + "rrIntegrity=\(verdict.rawValue)"
                        respGateIntegrity = verdict.rawValue
                    // #1008: on an OVER-COUNT night only, append a raw-row sample around the densest second
                    // (carried as a second \n-joined line, split back apart at the emit site) so the
                    // over-count's MECHANISM is readable from the always-on log — clean nights stay quiet.
                    // srcChannel rides from the read model. Byte-identical to the Kotlin `hrv rrsample` line.
                    if verdict == .crossSecondOverCount || verdict == .sameSecondOverCount {
                        // Built ONCE for all three diagnostics below. Each call materialised its own copy
                        // of the night's ords — ~70k elements, on a path that runs ~21 times per
                        // analyzeRecent, every 15 minutes — so two of the three were pure waste. (#1510)
                        let rrOrds = sleepRrRows.map { $0.ord }
                        let sample = HRVAnalyzer.densestSecondWindowSample(
                            tsSec: ts, rrMs: sleepRr, srcCodes: sleepRrRows.map { $0.srcChannel?.rawValue },
                            ords: rrOrds)
                        if !sample.isEmpty { diagLine += "\nhrv rrsample day=\(res.daily.day) \(sample)" }
                        // #1331/#1008: the sample above shows ords for a handful of seconds; this counts
                        // them across the WHOLE night, which is what decides whether the fix belongs at
                        // ingest. Kotlin twin.
                        let deliveries = HRVAnalyzer.deliveryHistogram(
                            tsSec: ts, rrMs: sleepRr, ords: rrOrds)
                        if !deliveries.isEmpty { diagLine += "\n\(deliveries) day=\(res.daily.day)" }
                        // #1505: the histogram above counts deliveries per second but never compares what
                        // they wrote. If the live and historical copies are the same beat in two units, a
                        // duplicated second holds two values 1024/1000 apart; if they are different beats,
                        // the ratios scatter. One pair cannot tell those apart — a night's worth can.
                        // Measurement only, takes no view on the answer. Kotlin twin.
                        let dupPairs = HRVAnalyzer.duplicatePairRatios(
                            tsSec: ts, rrMs: sleepRr, ords: rrOrds)
                        if !dupPairs.isEmpty { diagLine += "\n\(dupPairs) day=\(res.daily.day)" }
                        // #1331/#1008/#1118 SHADOW: log the DEDUPED stream's HRV + coverage + beat-accuracy
                        // beside the raw (above), so the candidate two-channel de-dup can be validated
                        // against @artemc's Polar H10 BEFORE it becomes the read
                        // path. Instrumentation only — the shipped HRV/resp is unchanged. If de-dup works:
                        // coverage→~1.0, beatAccurate high (would pass #1127's RSA gate → resp returns, the
                        // #1331 fix), and rmssd/sdnn become physiological + should be physiological. Kotlin twin.
                        // Two candidates so validation isn't confounded: EXACT-dup collapse (rrTolMs 0 —
                        // same ts AND same value, provably no real-beat loss) is the safe floor; the ~40 ms
                        // same-second collapse is the aggressive UPPER BOUND (it also catches the two-channel
                        // twins but can over-merge two real neighbours whose values sit within 40 ms). The
                        // real de-dup lives between them; the log shows both so we can see where.
                        // #1331 RETIRED (two of them). `xsec` — the 40 ms collapse widened to a 1-second
                        // window — was a strict UPPER BOUND that over-merges real beats, kept only to size
                        // how far a cross-second collapse COULD get. It has now produced that number in the
                        // field: covXsec 0.80 with beatAccXsec 0.26, i.e. it eats real beats exactly as its
                        // own comment predicted. And the same-second TOLERANCE SWEEP (20/34/60) was sizing a
                        // fix already ruled out — every affected night reads `crossSecondOverCount`, so no
                        // same-second tolerance can reach duplicates that straddle the boundary.
                        //
                        // Both cost real work on the phones least able to spare it: this block runs for
                        // EVERY night of an affected strap, `analyzeRecent` re-scores ~21 days every 15
                        // minutes, and each `collapseOverCount` SORTS the night's ~50-70k intervals. Six
                        // sorts per night became two. What survives is the honest floor (`ex`, exact
                        // duplicates only — provably no real-beat loss) and the incumbent candidate (`dd`,
                        // 40 ms same-second). The delivery histogram above supersedes what both retired
                        // measurements were reaching for, and costs one pass instead of nine.
                        let ex = HRVAnalyzer.collapseOverCount(tsSec: ts, rrMs: sleepRr, rrTolMs: 0)
                        let dd = HRVAnalyzer.collapseOverCount(tsSec: ts, rrMs: sleepRr)
                        let hDd = HRVAnalyzer.analyze(rawRR: dd.rrMs)
                        let covEx = HRVAnalyzer.rrCoverage(tsSec: ex.tsSec, rrMs: ex.rrMs)
                        let covDd = HRVAnalyzer.rrCoverage(tsSec: dd.tsSec, rrMs: dd.rrMs)
                        let accDd = HRVAnalyzer.beatAccurateFraction(tsSec: dd.tsSec, rrMs: dd.rrMs)
                        diagLine += "\nhrv dedup day=\(res.daily.day) exactN=\(ex.rrMs.count)/\(sleepRr.count) "
                            + "covExact=\(String(format: "%.2f", covEx)) | ch40N=\(dd.rrMs.count) "
                            + "cov40=\(String(format: "%.2f", covDd)) beatAcc40=\(String(format: "%.2f", accDd)) "
                            + "rmssd40=\(ms(hDd.rmssd))ms sdnn40=\(ms(hDd.sdnn))ms meanNN40=\(ms(hDd.meanNN))ms "
                            + "| collapse candidates only; the DELIVERY histogram above sizes the fix"
                        // #1118 sweep: the same-second collapse at a range of tolerances, so a capture shows
                        // WHICH tolerance the over-count actually responds to instead of only the one 40 ms
                        // point. 34 ms is the two-optical-channel twin spacing; 0 is exact-duplicates-only.
                        // The 0 and 40 points are NOT recomputed: `ex` and `dd` above ARE those collapses
                        // (`collapseOverCount`'s default tolerance is 40), and each collapse sorts the night's
                        // intervals — ~50k on an over-count night. Reusing them keeps the sweep to three extra
                        // passes instead of five on a block that runs for EVERY night of an affected strap,
                        // inside the per-day rescore loop #836 already had to slim down. Twin of Kotlin.
                    }
                    hrvDiag = diagLine
                    // #1118: flag this night's HRV as over-counted (same verdict the diag logs) so the
                    // HRV card can mark the reading unverified until the two-channel de-dup lands.
                    hrvOverCounted = (verdict == .crossSecondOverCount || verdict == .sameSecondOverCount)
                }
                // ── RHR floor-vs-mean diagnostic (#691) ────────────────────────────────────────────────
                // Make the recurring "NOOP's resting HR reads LOWER than my sleeping-HR app" reports
                // explainable from the strap log instead of a guess. The two numbers measure different
                // things BY DESIGN, not a bug: NOOP's `restingHr` is the FLOOR (the lowest
                // sustained 5-min in-bed level , SleepStager picks the min 5-min rolling-mean HR per session,
                // and the day takes the .min() across them), whereas a "sleeping HR" app reports the night
                // MEAN over the whole asleep span. The mean always sits above the floor, so NOOP looking
                // lower is correct. Log BOTH so a report ships proof of the gap. Mean is computed over the
                // SAME matched in-bed span the floor came from (so they're directly comparable); a night
                // with no banked floor (no matched sleep) logs nil and the line is skipped. Logging only ,
                // no scoring change. Counts/bpm only; no timestamps or PII (LiveState.append also scrubs).
                // Computed here (pure inputs) and carried out so the main actor can replay it through
                // `diagnosticSink` in the SAME per-day order , the sink is a MainActor-bound closure.
                var rhrLine: String?
                var rhrBinLine: String?
                if let floor = res.daily.restingHr {
                    let inBedBpms = hr.filter { s in
                        res.cachedSleep.contains { s.ts >= $0.startTs && s.ts < $0.endTs }
                    }.map { $0.bpm }
                    rhrLine = Self.rhrFloorMeanLogLine(day: res.daily.day, floor: floor, inBedBpms: inBedBpms)
                    // #1943: conformance check that the gate `sessionRestingHR` now applies agrees with
                    // the shipped floor. Silent when the gate is correctly applied.
                    rhrBinLine = SleepStager.rhrBinGateLogLine(
                        day: res.daily.day,
                        sessions: res.cachedSleep.map { ($0.startTs, $0.endTs) },
                        hr: hr, shippedFloor: floor)
                }
                // #1331 respiratory diagnostic — a run of nil nights localises when it stopped. Same
                // pure-compute-here / replay-on-main-actor path as rhrLine.
                let respLine: String? = Self.respRateLogLine(day: res.daily.day,
                                                            respRateBpm: res.daily.respRateBpm,
                                                            beatAccurate: respGateAcc,
                                                            rrIntegrity: respGateIntegrity)
                // #103/queue-11a: SpO₂ candidate nightly mean, on every scored night: the raw rows are pruned
                // after about a week, so a night not worked out now is lost. The transform is
                // device-conditional: a WHOOP owner averages the in-band (70–100) `spo2_candidate_82` V18Aux
                // byte; an Oura owner averages the ring's own `0x6F` SpO2 (`spo2`, already fetched above for
                // `nightlySpo2RawMeans`) through the ceiling@100 transform — see
                // `AnalyticsEngine.nightlySpo2CeilingMean`'s doc for why ceiling@100 is queue 11a's starting
                // choice. nil on a WHOOP 4.0 (no v18 aux stream) and on an Oura night with no in-window
                // plausible sample. Never written to `spo2Pct` — the guard test
                // `testHistoricalV18OpticalFieldsAreNotNamedPhysiologically` enforces that boundary for the
                // WHOOP path.
                //
                // Through the catalog, NOT `regDevices…?.brand == "Oura"`. Kotlin resolves this with
                // `DeviceBrandCatalog.isOura(owner)` — id-PREFIX to `sourceKind` — and the Swift twin is
                // byte-identical, so the brand-string compare that shipped here made the two platforms
                // key on different things: a device with an `oura-` id but no registry row (or a row
                // whose brand text differs) was Oura on Android and not on iOS, so Android computed the
                // ceiling@100 candidate and iOS did not. `Repository.activeDeviceIsOura` already routes
                // through the catalog for exactly this reason ("rather than an ad-hoc 'oura' literal").
                let ownerIsOura = DeviceBrandCatalog.isOura(owner)
                let strapName = Self.strapModel(owner, in: regDevices)
                let nightAux = ownerIsOura ? [] : await Self.auxAsleep(res.sleepSessions, owner: owner, store: store)
                let held = ownerIsOura
                    ? AnalyticsEngine.nightlySpo2CeilingMean(res.sleepSessions, spo2: spo2).map {
                        [HeldSpo2Night(day: res.daily.day, percent: $0.exact, readings: $0.samples, strap: strapName,
                                       method: HeldSpo2Night.ouraCeilingMean)]
                    } ?? []
                    : Self.heldSpo2Nights(day: res.daily.day, sessions: res.sleepSessions, aux: nightAux, strap: strapName)
                // #1169 SHADOW METRIC (instrumentation only): the primary-session MEAN resting HR, recorded
                // beside the shipped nightly HR FLOOR (daily.restingHr = min per session) so the mean-vs-floor
                // comparison the issue asks for accrues on real devices. NEVER shown and NEVER fed to any
                // score; #1174's definition is unchanged — this only records its per-night output. The
                // windowing + delegation lives in the byte-identical, tested `AnalyticsEngine`.
                let (primarySessionRHR, primarySessionRHRCoverage) =
                    AnalyticsEngine.primarySessionRestingHRWithCoverage(sessions: res.sleepSessions, hr: hr)
                // Lab › "Shadow checks" (default off, instrumentation only): strap-log lines beside the shipped
                // values for the day's recent nights. Nothing reads them back. Each skips nights older than
                // three days, so a full-history rescore does not run them all, and reused days never get here.
                // `sleepNet`: `SleepStagerNet`'s stage minutes beside V2's for the longest night; skips nights
                // without `dynAccel` (WHOOP 4.0); staged once per input.
                if shadowChecksOn,
                   let night = res.cachedSleep.max(by: { ($0.endTs - $0.startTs) < ($1.endTs - $1.startTs) }),
                   let line = SleepStagerNet.shadowLine(day: day, start: night.startTs, end: night.endTs,
                                                        grav: grav, hr: hr, rr: rr,
                                                        now: Int(Date().timeIntervalSince1970)) {
                    strainDiagLines.append(line)
                }
                // `hrvGate`: the `BeatTimingGate` verdict for the longest night; judged once per input.
                // `spo2Window`: the `@82` window rule beside the candidate mean on the same sessions (5.0/MG;
                // recent nights only).
                if shadowChecksOn {
                    let nowSec = Int(Date().timeIntervalSince1970)
                    if let line = BeatTimingGate.shadowLine(day: day, sessions: res.sleepSessions, rr: rr, now: nowSec) {
                        strainDiagLines.append(line)
                    }
                    if let lastEnd = res.sleepSessions.map(\.end).max(), nowSec - lastEnd <= 3 * 86_400,
                       let line = AnalyticsEngine.spo2WindowShadowLine(day: day, sessions: res.sleepSessions,
                                                                       aux: nightAux) {
                        strainDiagLines.append(line)
                    }
                }
                let scan = DayScan(result: res, rhrLine: rhrLine, rhrBinLine: rhrBinLine,
                                   respLine: respLine,
                                   readOwner: owner, hrRows: hr.count,
                                   hrvDiag: Self.mergedDayDiag(hrvDiag, strainDiagLines),
                                   heldSpo2: held.first { $0.method != HeldSpo2Night.byte82Window },
                                   heldSpo2Window: held.first { $0.method == HeldSpo2Night.byte82Window },
                                   hrvOverCounted: hrvOverCounted,
                                   primarySessionRHR: primarySessionRHR,
                                   primarySessionRHRCoverage: primarySessionRHRCoverage)
                // #1005: cache this freshly-scored scan under its per-day key (only when the day was
                // cache-eligible this pass, i.e. a registered WHOOP owner with no trace active). Reused
                // days `continue`d above and never reach here, so the cache only ever holds fresh scans.
                if let key = dayCacheKey {
                    dayScanCacheLocal[day] = (key: key, scan: scan)
                    dayCacheCacheable += 1
                    // Kept as days finish, so closing the app mid-pass (also the full-history repair) loses little
                    // scoring. Each write encodes the whole file, so writes are spaced by `KeptScans.dueForWrite`:
                    // one write per day of a full-history repair grew with the days squared.
                    keptInLoopOwed = true
                }
                if keptInLoopOwed,
                   KeptScans.dueForWrite(now: Date(), lastWriteAt: keptInLoopAt, lastWriteTook: keptInLoopTook) {
                    keptInLoopOwed = false
                    let writeStart = Date()
                    keptInLoop = KeptScans.keep(dayScanCacheLocal, config: dayCacheConfigSig, name: "days")
                    keptInLoopAt = Date()
                    keptInLoopTook = keptInLoopAt.timeIntervalSince(writeStart)
                }
                out.append(scan)
            }
            // #1005: prune the reuse cache to the current 21-day window (the oldest day ages out at
            // midnight) and carry a one-line reuse diagnostic on the same channel as the skipped-day lines.
            let dayCacheWindow = Set((0..<maxDays).map {
                AnalyticsEngine.dayString(nowLocalMidnight - $0 * 86_400, offsetSec: tzOffset) })
            if !keepsRepairDays {
                dayScanCacheLocal = dayScanCacheLocal.filter { dayCacheWindow.contains($0.key) }
            }
            if let line = skippedSleepDaysLine(skippedSleepDays, minHrSamples: IntelligenceEngine.minHrSamples) {
                skippedDayLines.append(line)
            }
            // #1538: the denominator is the number of CACHEABLE days this pass (reused + freshly cached),
            // not `maxDays`. A day that never reaches the cache — an import/ring owner, an active Test-Centre
            // trace, an unreadable fingerprint, or a night under the ≥200-sample floor — can never be reused,
            // so counting it against the ratio made a healthy cache look broken and put a floor under how
            // good the number could ever get. On a store with gaps the old form could not reach `21/21` even
            // in principle, which is exactly the misreading #1538 opened with.
            // #2073: the miss tally rides the same line. Absent when nothing was cached to miss, so a
            // first pass and a healthy pass both read exactly as before.
            var missBy = ""
            if !dayCacheMissBy.isEmpty {
                let parts = dayCacheMissBy.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }
                missBy = " missBy=" + parts.joined(separator: ",")
            }
            skippedDayLines.append("analyzeRecent dayCache reused=\(dayCacheReused)/"
                                   + "\(dayCacheReused + dayCacheCacheable) "
                                   + "size=\(dayScanCacheLocal.count) days=\(maxDays)\(missBy)")
            // #1538: where the pass actually goes. `prep` is the nine windowed store reads plus the
            // session matching between them; `score` is `analyzeDay`. The two do not sum to the pass
            // total — pass 2, the baseline folds and the reconciliation are outside this loop — so read
            // them as a RATIO, which is the only thing the question needs. Reads dominating means the
            // 54-hour window on a 24-hour stride (each row materialised ~2.25x per pass) is worth
            // narrowing; `analyzeDay` dominating means it is not, whatever the row counts look like.
            skippedDayLines.append("analyzeRecent cost prep=\(Int(dayPrepSeconds * 1000))ms "
                                   + "score=\(Int(dayScoreSeconds * 1000))ms")
            // #1538: what the sliding windows saved, beside the line the decision to build them was made
            // from. A pass where `served` is ~0 means they are declining (truncation, an owner flip, or a
            // gap left by a dayCache hit) and the reads are back to what they were — the honest outcome
            // rather than a silent one. Byte-identical to the Kotlin `analyzeWindowsLogLine`.
            skippedDayLines.append(WindowedStreamPlan.logLine(
                hrRead: hrWindow.rowsRead, hrServed: hrWindow.rowsServed,
                hrTruncated: hrWindow.truncatedReads,
                rrRead: rrWindow.rowsRead, rrServed: rrWindow.rowsServed,
                rrTruncated: rrWindow.truncatedReads,
                hrOwnerFlips: hrWindow.ownerFlips, rrOwnerFlips: rrWindow.ownerFlips,
                hrReuseOff: hrWindow.reuseOffReads, rrReuseOff: rrWindow.reuseOffReads))
            return (out, skippedDayLines, dayScanCacheLocal, keptInLoop)
        }.value
        // #1005: write the loop's updated reuse cache back to the (main-actor) stored property. The pass ran
        // to completion above (`.value` awaited), so there is no concurrent access.
        dayScanCache = updatedDayScanCache
        // Keep them for the next launch, when the pass scored a day or the settings moved. Most days scored in
        // the loop are already on disk; the days scored after its last write, a prune of the oldest day, or a
        // settings move with no day scored write again here.
        if let keptInLoop { dayScanCacheKept = (dayCacheConfigSig, keptInLoop) }
        let keptKeys = updatedDayScanCache.mapValues(\.key)
        if keptKeys != dayScanCacheKept.keys || dayCacheConfigSig != dayScanCacheKept.config {
            dayScanCacheKept = (dayCacheConfigSig, keptKeys)
            let file = KeptScans.File(stamp: KeptScans.buildStamp, config: dayCacheConfigSig,
                                      days: updatedDayScanCache.mapValues { KeptScans.File<DayScan>.Day(key: $0.key, scan: $0.scan) })
            Task.detached(priority: .utility) { KeptScans.save(file, name: "days") }
        }
        // The per-day cost line cannot see waiting; these show where a slow pass's time really went.
        let loopEnd = DispatchTime.now().uptimeNanoseconds
        diagnosticSink?("re-score: stages beforeLoop=\(Int((loopStart &- reScoreStart) / 1_000_000))ms "
                        + "loop=\(Int((loopEnd &- loopStart) / 1_000_000))ms priority=\(passPriority.rawValue)", nil)
        // A pass the phone suspended (overnight, in the background) can wake hours later holding inputs read
        // before the night was synced. One read at 01:43 woke at 09:05 and wrote 56 min of sleep for a
        // 495-min night, which the queued pass corrected 40 s later (tester log, 27 Oct 2026). When a forced
        // re-score is already waiting, newer data has landed since these inputs were read: write nothing and
        // let the queued pass, which the `defer` starts, score it. The watermark is left behind on purpose.
        let passElapsed = Date().timeIntervalSince(reScoreWallStart)
        let passCPU = RescoreBackgroundScheduler.processCPUSeconds().flatMap { end in reScoreCPUStart.map { end - $0 } }
        if !preserveUnscoredHistory, maxDays <= 21,
           reScoreStartedBackgrounded || Self.frozenPass(elapsed: passElapsed, cpuSeconds: passCPU),
           Self.staleSuspendedPass(startedAt: reScoreWallStart, now: Date(), forcedPending: pendingForcedRescore) {
            diagnosticSink?("re-score: discarded — inputs read \(Int(Date().timeIntervalSince(reScoreWallStart) / 60)) min ago "
                            + "and newer data is queued; the queued pass scores it", nil)
            return
        }
        // #1538: the pass after the day loop was never measured. The cost line above brackets the loop and
        // is emitted the moment it returns, so a pass whose time went somewhere later reported a small
        // prep/score and no account of the rest — which is where the steps calibration was re-folding sixty
        // days of gravity every pass, unseen. Stamp each phase as it completes; `AnalysisPhaseTally` renders
        // them in execution order beside `re-score: done`. `Date()` matches the clock the loop's own tally
        // uses, and the formatter floors a backwards clock step at zero.
        var postLoopPhases: [(name: String, seconds: Double)] = []
        var postLoopMark = Date()
        func markPostLoopPhase(_ name: String) {
            let now = Date()
            postLoopPhases.append((name: name, seconds: now.timeIntervalSince(postLoopMark)))
            postLoopMark = now
        }

        // #714: replay each skipped day's diagnostic now that we're back on the main actor (diagnosticSink
        // is MainActor-bound). Always-on , not gated behind a test mode, mirroring the Kotlin `diag` sink.
        for line in skippedDayLines { diagnosticSink?(line, nil) }

        // CAPTURE-B (#814/#799): per-day resolved READ owner + that owner's HR-row count, keyed by day, so
        // the second pass (which has the provenance sets) can emit the universal `dayOwner …` line. The
        // owner is the id this day was actually scored/read from; the registry active id is what the WRITE
        // side uses; when they DIVERGE on a day that has data, that's the #814 read/write split made
        // visible in every export.
        var readOwnerByDay: [String: (owner: String, hrRows: Int)] = [:]
        var resolvedScoreOwnerByDay: [String: String] = [:]
        // #103: SpO₂ candidate @82 nightly mean per day, carried from pass 1 for metricSeries persistence.
        var spo2CandidateByDay: [String: Int] = [:]
        // Minutes in bed after the final wake of each day's main night (the last block of the main-night
        // group), carried from pass 1 for the sleep score's efficiency term (`Rest.minutesAfterFinalWake`).
        var afterFinalWakeMinByDay: [String: Double] = [:]
        // #1118: per-day HRV over-count flag, carried from pass 1 for metricSeries persistence. nil (absent)
        // for a night with no in-sleep R-R; otherwise true/false, so a re-score always overwrites the row.
        var hrvOverCountByDay: [String: Bool] = [:]
        // #1169: primary-session mean RHR shadow metric per day, carried from pass 1 for metricSeries persistence.
        var primarySessionRHRByDay: [String: Double] = [:]
        // #1169: its coverage inputs (valid-sample count + primary-session duration), same lifetime as the mean.
        var primarySessionRHRCoverageByDay: [String: PrimarySessionRestingHR.Coverage] = [:]

        // Back on the main actor: fold the off-actor results into the pass-2 state in the SAME order the
        // loop produced them. Pure assignment / appends , no further store reads , so this is cheap and the
        // main actor was free during the heavy enumeration above.
        let dismissedForDays = repo.sleepSkipWindows()
        for scan in scanned {
            let res = scan.result
            readOwnerByDay[res.daily.day] = (scan.readOwner, scan.hrRows)
            resolvedScoreOwnerByDay[res.daily.day] = scan.readOwner
            nightlyHrvByDay[res.daily.day] = res.daily.avgHrv
            daytimeHrvByDay[res.daily.day] = res.daytimeHrv
            nightlyRhrByDay[res.daily.day] = res.daily.restingHr.map(Double.init)
            nightlyRespByDay[res.daily.day] = res.daily.respRateBpm
            nightlySkinByDay[res.daily.day] = res.nightlySkinTempC
            if let worn = res.strapWornSeconds { strapWornByDay[res.daily.day] = worn }
            // #103: carry the SpO₂ candidate @82 nightly mean into pass 2 for metricSeries persistence.
            // Only while the display toggle is ON; the night itself is held either way.
            if spo2CandidateDisplayOn, let night = scan.heldSpo2 {
                spo2CandidateByDay[res.daily.day] = Int(night.percent.rounded())
            }
            // #1118: carry the HRV over-count flag into pass 2 for metricSeries persistence.
            if let oc = scan.hrvOverCounted {
                hrvOverCountByDay[res.daily.day] = oc
            }
            // #1169: carry the primary-session mean RHR shadow metric into pass 2 for persistence.
            if let v = scan.primarySessionRHR {
                primarySessionRHRByDay[res.daily.day] = v
            }
            if let cov = scan.primarySessionRHRCoverage {
                primarySessionRHRCoverageByDay[res.daily.day] = cov
            }
            if let line = scan.rhrLine { diagnosticSink?(line, nil) }
            if let line = scan.rhrBinLine { diagnosticSink?(line, nil) }
            if let line = scan.respLine { diagnosticSink?(line, nil) }
            // A night the wearer deleted is re-detected and then dropped before it is stored (below), but the
            // day's sleep figures were computed from it: a deleted 1h02m kept showing in Time asleep
            // (DerDenniis, 12.1.2). When the day's main night is one they deleted, its figures go too.
            if let last = res.mainNightBlocks.max(by: { $0.end < $1.end }),
               let block = res.sleepSessions.first(where: { $0.start == last.start }),
               let after = AnalyticsEngine.Rest.minutesAfterFinalWake(blockEnd: block.end, stages: block.stages) {
                afterFinalWakeMinByDay[res.daily.day] = after
            }
            var dayDaily = res.daily
            if let main = res.cachedSleep.max(by: { ($0.endTs - $0.startTs) < ($1.endTs - $1.startTs) }),
               DismissedSleepSpans.isSuppressed(sessionStart: main.startTs, sessionEnd: main.endTs,
                                                windows: dismissedForDays) {
                dayDaily = res.daily.with(totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil)
            }
            scoredNights.append((daily: dayDaily, strain: res.strain, cachedSleep: res.cachedSleep,
                                 workouts: res.workouts, nightlySkin: res.nightlySkinTempC,
                                 sessionMotion: res.sessionMotionByStart,
                                 sessionSleepState: res.sessionSleepStateByStart,
                                 hrvDiag: scan.hrvDiag,
                                 detectionFunnel: res.detectionFunnel))
        }

        markPostLoopPhase("dayReplay")
        // ── Charge baselines (#2525). Each baseline is folded from the wearer's OWN nights over the last
        // `ChargeBaselines.windowDays` calendar days, counted back from today; imported vendor nights only
        // SEED it until the own nights alone would be trusted, then drop out (see `ChargeBaselines`). This
        // is still the BLE-only recovery fix: the "-noop" nightly avgHrv/restingHr feed the baseline so a
        // strap-only user crosses Baselines.minNightsSeed and recovery lights up.
        //
        // Before #2525 the own nights came from this pass's scan window while `hist` (every imported row,
        // however old) was folded in full, so the import kept about a third of the weight for good. The
        // window is the scan window's own 21 days, so the own nights are exactly this pass's fresh values
        // (a full-history repair pass scores more days; the window trims it to the same 21), and a wearer
        // with no import folds the same nights as before.
        let oldestDay = AnalyticsEngine.dayString(nowLocalMidnight - (maxDays - 1) * 86_400,
                                                  offsetSec: tzOffset)
        let newestDay = AnalyticsEngine.dayString(nowLocalMidnight, offsetSec: tzOffset)
        func importedNights(_ value: (DailyMetric) -> Double?) -> [(day: String, value: Double?)] {
            hist.map { (day: $0.day, value: value($0)) }
        }
        // Each scored day reads the 90 nights before it, so the own nights older than this pass come from
        // the stored rows. A night this pass scored replaces its stored row.
        let priorOwnRows = ((try? await store.dailyMetrics(
            deviceId: computedId,
            from: ChargeBaselines.dayKey(oldestDay, plus: -ChargeBaselines.windowDays) ?? oldestDay,
            to: ChargeBaselines.dayKey(oldestDay, plus: -1) ?? oldestDay)) ?? [])
            .filter { $0.day < oldestDay }
        func ownNights(_ byDay: [String: Double?], stored: (DailyMetric) -> Double?) -> [(day: String, value: Double?)] {
            var merged: [String: Double?] = [:]
            for row in priorOwnRows where byDay[row.day] == nil { merged[row.day] = stored(row) }
            for (day, value) in byDay { merged[day] = value }
            return merged.map { (day: $0.key, value: $0.value) }
        }

        // Which SOURCE measured each night's respiration — the input `Baselines.deviceEraEpoch` (#459)
        // needs, and respiration is a metric that requires it: a WHOOP export reports its OWN measured rate
        // (~16.1 for this history) while an Oura ring reports the rate its firmware measured (~14.6), and
        // NOOP's own RSA estimate is a third method again. Pooling them in one baseline turns a strap SWITCH
        // into a ~3σ illness-ward step against a ~0.52 bpm spread — a device artifact scored as physiology,
        // which is exactly the failure #459 named for HRV (Oura RMSSD ~120-155 ms vs WHOOP ~72-112 ms).
        //
        // `resolvedScoreOwnerByDay` — THIS PASS's freshly resolved per-day owner (`resolveDayOwner`,
        // straight off `DayOwnerResolver`, BEFORE any re-homing) — is the only per-night source this pass
        // knows, and it covers every own night the window holds. The imported rows in `hist` are stored
        // under `deviceId` (the import id) and are tagged `deviceId`, which buckets to WHOOP; the days this
        // engine scores are written under `computedId`, never into `hist`.
        var respSourceByDay: [String: String] = [:]
        for (day, owner) in resolvedScoreOwnerByDay { respSourceByDay[day] = owner }
        let respCandidateDays = Set(hist.map(\.day)).union(nightlyRespByDay.keys).sorted()
        // rhr/resp/skin honour the Charge-wide recalibration epoch (noop.recoveryBaselineEpoch); 0 = no-op,
        // so the manual Recalibrate re-anchors the whole Charge build-up (HRV + resting HR + resp + skin)
        // together. The respiration baseline is additionally scoped to the CURRENT device era.
        // `deviceEraEpoch` returns 0.0 for a single-brand history — every WHOOP-origin id (import, strap,
        // the "-noop" computed sibling, the Apple/HC riders) buckets to one brand — so a WHOOP-only user is
        // unaffected; `max` keeps whichever cut is LATER, since both mean "ignore nights before this".
        // KNOWN GAP, and pre-existing: the bucket is per BRAND, so it does not separate an imported WHOOP
        // vendor rate from NOOP's own RSA estimate on WHOOP nights; since #2525 the two meet only while the
        // import seeds. #459's primitive is likewise still unwired for the HRV and resting-HR baselines it
        // was written for; that is #459's own scope, not this change's.
        let recoveryEpoch = Baselines.recoveryBaselineEpoch()
        // A WHOOP 4.0 stored @72, which is not a temperature, as its skin temperature until the @76 fix
        // (gdorgian/aura#6), so its stored nightly skin means up to then are on another scale. The skin
        // baseline starts after the newest such row (v65 `skinTempPreFixUntilCursor`); 0 when no registered
        // 4.0 had skin rows, so a 5/MG wearer is unchanged.
        var skinPreFixEpoch = 0.0
        for d in regDevices where Self.skinTempFamily(forOwner: d.id, devices: regDevices) == .whoop4 {
            if let until = try? await store.cursor(WhoopStore.skinTempPreFixUntilCursor(deviceId: d.id)) {
                skinPreFixEpoch = max(skinPreFixEpoch, Double(until + 1))
            }
        }
        let skinEpoch = max(recoveryEpoch, skinPreFixEpoch)
        // The HRV epoch is read ONCE, here, and handed to the history, the scored fold and the #1614 trace.
        // Baselines+Trace is deliberately pure so it cannot read the pref itself, and letting the scored
        // fold take its UserDefaults default while the trace read its own copy would leave a window -
        // however small - where a diagnostic describes a fold the score did not perform.
        let hrvEpoch = Baselines.hrvBaselineEpoch()
        let chargeHrvCfg = ChargeBaselines.hrvCfg, chargeRhrCfg = ChargeBaselines.restingHRCfg
        let chargeRespCfg = ChargeBaselines.respCfg, chargeSkinCfg = ChargeBaselines.skinTempCfg
        let importedHrv = importedNights { $0.avgHrv }
        let importedRhr = importedNights { $0.restingHr.map(Double.init) }
        let importedResp = importedNights { $0.respRateBpm }
        let ownHrv = ownNights(nightlyHrvByDay) { $0.avgHrv }
        let ownRhr = ownNights(nightlyRhrByDay) { $0.restingHr.map(Double.init) }
        let ownResp = ownNights(nightlyRespByDay) { $0.respRateBpm }
        // Skin temperature has no imported counterpart (imported rows carry skinTempDevC, not the raw mean),
        // so its history is the own nights alone.
        let ownSkin = ownNights(nightlySkinByDay) { $0.skinTempC }

        // The baselines one day's Charge is scored against: only the nights before that day, so a night is
        // never judged by itself or by later nights, and a new night no longer moves the past. Resp and skin
        // are gated on `usable`: RecoveryScorer reads the term whenever a baseline object is present, so a
        // CALIBRATING (<4-night) baseline would let one noisy night move Charge.
        struct DayChargeBaselines {
            let profile: AnalyticsEngine.ProfileBaselines
            let anchorDay: String
            let hrv: ChargeBaselines.History, restingHR: ChargeBaselines.History
            let resp: ChargeBaselines.History, skin: ChargeBaselines.History
        }
        var chargeBaselinesByDay: [String: DayChargeBaselines] = [:]
        func chargeBaselines(forDay scoredDay: String) -> DayChargeBaselines {
            if let cached = chargeBaselinesByDay[scoredDay] { return cached }
            let anchor = ChargeBaselines.anchorDay(forScoredDay: scoredDay) ?? ""
            let respEraEpoch = Baselines.deviceEraEpoch(respCandidateDays.filter { $0 <= anchor }
                .map { (day: $0, sourceId: respSourceByDay[$0] ?? deviceId) })
            let respEpoch = max(recoveryEpoch, respEraEpoch)
            let hrvHistory = ChargeBaselines.history(imported: importedHrv, own: ownHrv, anchorDay: anchor,
                                                     cfg: chargeHrvCfg, baselineEpoch: hrvEpoch)
            let rhrHistory = ChargeBaselines.history(imported: importedRhr, own: ownRhr, anchorDay: anchor,
                                                     cfg: chargeRhrCfg, baselineEpoch: recoveryEpoch)
            let respHistory = ChargeBaselines.history(imported: importedResp, own: ownResp, anchorDay: anchor,
                                                      cfg: chargeRespCfg, baselineEpoch: respEpoch)
            let skinHistory = ChargeBaselines.history(imported: [], own: ownSkin, anchorDay: anchor,
                                                      cfg: chargeSkinCfg, baselineEpoch: skinEpoch)
            let respFold = Baselines.foldHistory(respHistory.values, dayKeys: respHistory.dayKeys,
                                                 cfg: chargeRespCfg, baselineEpoch: respEpoch)
            let skinFold = Baselines.foldHistory(skinHistory.values, dayKeys: skinHistory.dayKeys,
                                                 cfg: chargeSkinCfg, baselineEpoch: skinEpoch)
            let profile = AnalyticsEngine.ProfileBaselines(
                hrv: Baselines.foldHistory(hrvHistory.values, dayKeys: hrvHistory.dayKeys, cfg: chargeHrvCfg,
                                           baselineEpoch: hrvEpoch),
                restingHR: Baselines.foldHistory(rhrHistory.values, dayKeys: rhrHistory.dayKeys,
                                                 cfg: chargeRhrCfg, baselineEpoch: recoveryEpoch),
                resp: respFold.usable ? respFold : nil,
                skinTemp: skinFold.usable ? skinFold : nil)
            let built = DayChargeBaselines(profile: profile, anchorDay: anchor, hrv: hrvHistory,
                                           restingHR: rhrHistory, resp: respHistory, skin: skinHistory)
            chargeBaselinesByDay[scoredDay] = built
            return built
        }

        // Real (non-detected) workouts in the scored window, used to de-duplicate detected bouts so a
        // user who BOTH has real sessions AND wears the strap doesn't see the same session twice (the
        // per-day merge precedence does not cover the workout table). This covers BOTH directions of
        // the cross-source duplicate (#107): the strap source carries imported WHOOP rows AND manual /
        // re-labelled rows (both written under `deviceId`), and apple-health carries Health imports ,
        // a detected bout overlapping ANY of them is skipped below. Port of the Android dedup block.
        // (`computedId` is bound once above, before the off-actor scan loop.)
        let windowStart = now - maxDays * 86_400 - StreamReadCap.lookbackSeconds
        var realWorkouts = (try? await store.workouts(deviceId: deviceId, from: windowStart,
                                                       to: now, limit: 100_000)) ?? []
        realWorkouts += (try? await store.workouts(deviceId: "apple-health", from: windowStart,
                                                    to: now, limit: 100_000)) ?? []

        markPostLoopPhase("baselines")
        // ── Pass 2: re-score ONLY recovery against the now-seeded baseline (cheap, baseline-dependent);
        // every other field was computed once in pass 1. Recovery stays nil until the HRV baseline is
        // usable (≥ minNightsSeed valid nights) , honest cold-start, via RecoveryScorer's usable gate.
        var out: [Computed] = []
        var dailies: [DailyMetric] = []
        var cachedSleep: [CachedSleepSession] = []
        // #510: backfilled fields for a REAL (non-detected) row a dropped bout collided with, grouped by
        // the deviceId it must be upserted under (see the collision branch below). The detector remains an
        // analytics/enrichment input, but the opt-in confirmation card is now the only creator of a new
        // visible workout; legacy `sport="detected"` rows are preserved rather than reconciled here.
        var backfilledByDevice: [String: [WorkoutRow]] = [:]
        // Rest composite (0–100) per computed night, persisted as the `sleep_performance` metric
        // series so the dashboard's Rest score reflects the new composite, not raw efficiency.
        var restPoints: [MetricPoint] = []
        // User-corrected sleep windows override the detected sleep when scoring a day's sleep aggregates,
        // so Rest + recovery honor the edit , not just the Sleep tab's session view. An edited block
        // substitutes its detected twin (matched by the stable detected startTs) before totals recompute.
        // Scope (#318): this only covers the COMPUTED ("-noop") source , the days noop scores itself. An
        // edit to an IMPORTED (WHOOP-export) night updates the displayed session, but its dashboard
        // recovery/performance come verbatim from the export and are NOT recomputed here (we don't
        // reproduce WHOOP's cloud scoring). That's an accepted limitation, documented on the PR.
        // Self-heal any night edited before its raw streams synced (see `Repository.selfHealEditedStages`):
        // re-derive stages from the now-available raw over the night's locked bounds, then return the
        // refreshed rows so the daily aggregate below scores the corrected breakdown. A no-op for nights
        // already staged from raw (idempotent) and for imported nights (raw never dense). This MUST run
        // before the scoring loop so the healed stages flow into Rest/recovery this same pass.
        let editedRows = await repo.selfHealEditedStages(from: windowStart, to: now)
        let cycleCandidates = StrapSteps.candidates(regDevices, activeId: regActiveId)
        let physiologyOwners = ([regActiveId] + regDevices.filter {
            $0.brand.caseInsensitiveCompare("WHOOP") == .orderedSame
        }.map(\.id) + [Repository.whoopSource]).reduce(into: [String]()) {
            if !$0.contains($1) { $0.append($1) }
        }
        markPostLoopPhase("score2Heal")
        let cycleWorkouts = await repo.workoutsForDayEffort(await repo.workoutRows(days: maxDays + 2))
        let physiologicalSteps = await DayCycleIntelligenceIntegration.compute(
            nights: scoredNights.map { night in
                DayCycleIntelligenceIntegration.Night(
                    daily: night.daily,
                    sleeps: night.cachedSleep,
                    workouts: night.workouts,
                    owner: resolvedScoreOwnerByDay[night.daily.day] ?? regActiveId)
            },
            editedRows: editedRows,
            store: store,
            candidates: cycleCandidates,
            physiologyOwners: physiologyOwners,
            workouts: cycleWorkouts,
            windowStart: windowStart,
            now: now,
            offsetSec: tzOffset,
            habitualMidsleepSec: habitualMidsleepSec,
            ticksPerStep: up.stepTicksPerStep,
            stepPlans: stepPlans,
            mode: dayCycleMode,
            cache: dayCycleCache,
            profile: up,
            maxHROverride: maxHR ?? UserDefaults.standard.string(forKey: MaxHeartRate.measuredLevelKey)
                .flatMap { MaxHeartRate.Level(stored: $0) }
                .flatMap { MaxHeartRate.resolve(override: nil, age: Double(profile.age), measured: $0.bpm).bpm },
            effortMethod: effortMethodGlobal,
            whoop4Owners: Set(regDevices.filter {
                DeviceFamily.confirmedRegistryFamily(model: $0.model, brand: $0.brand) == .whoop4
            }.map(\.id)))
        // #299: `editsByStart` is now built PER DAY inside the scoring loop (scoped to the day each edit
        // belongs to), NOT window-wide here. sleepEditedDaily folds any edited row that isn't a twin of THIS
        // day's detected sessions in as a "manual" block, so a window-wide edit set let ONE user edit /
        // hand-logged nap substitute its total onto EVERY night in the window (incl. no-sleep nights) —
        // pinning totalSleepMin to a constant. See the loop below.

        // Provenance sets for the honest By-Day badge + the per-day diagnostic source token. `hist` is the
        // imported daily rows under `deviceId` (the WHOLE imported history, read above for the baseline) ,
        // a non-nil row means a WHOOP export covers that day and WINS the dashboard merge over our computed
        // row (Repository.mergeDaily: imports win field-by-field). Apple-Health daily rows are the same for
        // the Apple brand. Both are key-presence sets only (no values leave), so the lookup is O(1) per day
        // and nothing about the imported numbers is exposed. WHOOP wins over Apple, matching the merge's
        // source priority (whoopImport 0 < appleHealth 2 in DailyMetricSource.vitalPriority).
        let importedWhoopDays = Set(hist.map { $0.day })
        // The WHOLE apple-health daily history, chronological. Used both as a key-presence set for the
        // By-Day badge AND as the SDNN+RHR input for the Apple-Watch recovery fold below (a watch-only user
        // has these daily aggregates but no raw stream, so the raw-HR scoring loop never touched them).
        let appleRows = ((try? await store.dailyMetrics(deviceId: Repository.appleHealthSource,
                                                        from: "0000-01-01", to: "9999-12-31")) ?? [])
            .sorted { $0.day < $1.day }
        let appleHealthDays = Set(appleRows.map { $0.day })

        let strictCanonicalAlias = (try? await store.isWhoop5RRSource(deviceId: regActiveId)) ?? true
        let legacySnapshots = await Self.legacyScoreSnapshots(
            store: store, computedId: computedId, from: oldestDay, to: newestDay,
            fresh: scoredNights.map { $0.daily }, ownerByDay: resolvedScoreOwnerByDay,
            nowLocalMidnight: nowLocalMidnight, now: now, offsetSec: tzOffset,
            maxDays: maxDays, strictCanonicalAlias: strictCanonicalAlias)
        var appliedLegacySnapshots: [String: LegacyScoreSnapshot] = [:]
        var paceMark = DispatchTime.now().uptimeNanoseconds
        markPostLoopPhase("score2Prep")
        // Each night's total need for the score, from the edited nights the loop below scores, so a
        // night's score and its Recovery both read the need the debt ledger measured it against.
        var needRowsByDay = Dictionary(appleRows.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
        for night in scoredNights {
            let edits = Self.editedRowsForDay(editedRows, day: night.daily.day,
                                                 tzOffsetSeconds: Self.utcOffset(forDayKey: night.daily.day))
            needRowsByDay[night.daily.day] = sleepEditedDaily(
                night.daily, detected: night.cachedSleep,
                editsByStart: Dictionary(edits.map { ($0.startTs, $0) }, uniquingKeysWith: { a, _ in a }),
                habitualMidsleepSec: habitualMidsleepSec)
        }
        let napMinByDay = Self.napMinutesByDay(scoredNights.map { (day: $0.daily.day, sessions: $0.cachedSleep) },
                                               habitualMidsleepSec: habitualMidsleepSec)
        let needRows = needRowsByDay.values.sorted { $0.day < $1.day }
        // Each night's regularity as it stood at the end of its own day, so Rest never scores a night with
        // later nights' regularity. The 14-day figure is stored as that day's `sleep_consistency`; the score
        // reads the last four days when they hold enough recorded nights (`SleepRegularity.scoreConsistency`).
        var nightConsistencyByDay: [String: Double] = [:]
        var scoreConsistencyByDay: [String: Double] = [:]
        // Nights whose lay-down and get-up times are trusted, so the score's efficiency term reads asleep /
        // (lay-down to final wake), mapped (`AnalyticsEngine.Rest.inBedTrusted`): the wearer edited the night
        // (a block of 2 h or more, not a nap), or its longest block carries the strap's own sleep state and
        // was not staged from heart rate alone. The final wake is the end of the last asleep stage: of the
        // longest edited block on an edited night, else of the main-night group's last block. A night whose
        // final wake is unknown stays on asleep / in bed. Kept with the efficiency the loop below scores (the
        // edited night's), so a row from another device on the same day is not mapped.
        var inBedTrustedNightByDay: [String: AnalyticsEngine.Rest.TrustedNight] = [:]
        for night in scoredNights {
            let edits = Self.editedRowsForDay(editedRows, day: night.daily.day,
                                              tzOffsetSeconds: Self.utcOffset(forDayKey: night.daily.day))
                .filter { $0.endTs - $0.effectiveStartTs >= 2 * 3_600 }
            let main = night.cachedSleep.max(by: { ($0.endTs - $0.startTs) < ($1.endTs - $1.startTs) })
            let afterFinalWake: Double?
            if let edited = edits.max(by: { ($0.endTs - $0.effectiveStartTs) < ($1.endTs - $1.effectiveStartTs) }) {
                afterFinalWake = AnalyticsEngine.Rest.minutesAfterFinalWake(
                    blockEnd: edited.endTs, stages: AnalyticsEngine.decodeStages(edited.stagesJSON))
            } else {
                afterFinalWake = afterFinalWakeMinByDay[night.daily.day]
            }
            if AnalyticsEngine.Rest.inBedTrusted(
                userEdited: !edits.isEmpty,
                hrOnly: night.daily.sleepHrOnly ?? false,
                // A WHOOP 4.0's strap state does not count: the night model stays off for a 4.0
                // (`NightTimesMix.apply`), so its lay-down is not read from it.
                strapSleepState: Self.skinTempFamily(forOwner: resolvedScoreOwnerByDay[night.daily.day] ?? regActiveId,
                                                     devices: regDevices) != .whoop4
                    && (main.map { !(night.sessionSleepState[$0.startTs] ?? []).isEmpty } ?? false)),
               let scored = needRowsByDay[night.daily.day], let efficiency = scored.efficiency,
               let asleep = scored.totalSleepMin, let after = afterFinalWake,
               let toFinalWake = AnalyticsEngine.Rest.efficiencyToFinalWake(
                   asleepMinutes: asleep, efficiency: efficiency, minutesAfterFinalWake: after) {
                inBedTrustedNightByDay[night.daily.day] = .init(efficiency: efficiency,
                                                                efficiencyToFinalWake: toFinalWake)
            }
            guard let end = SleepRegularity.dayEnd(night.daily.day, offsetSec: tzOffset) else { continue }
            if let consistency = SleepRegularity.observedConsistency(sessions: habitualSessions, through: end) {
                nightConsistencyByDay[night.daily.day] = consistency
            }
            if let consistency = SleepRegularity.scoreConsistency(sessions: habitualSessions, through: end) {
                scoreConsistencyByDay[night.daily.day] = consistency
            }
        }
        let needSeries = needRows.map { (day: $0.day, totalSleepMin: $0.totalSleepMin) }
        let needAdjust = SleepNeed.nightAdjustments(strainByDay: needRows.reduce(into: [:]) { $0[$1.day] = $1.strain },
                                                    napMinByDay: napMinByDay)
        let manualNeed = SleepNeedPrefs.userMinutes()
        AnalyticsEngine.Rest.personal = .init(
            needHours: sleepNeedHours, consistency: sleepConsistency,
            nightNeedHoursByDay: SleepNeed.nightNeedHours(
                series: needSeries,
                baseMinutes: sleepNeedHours * 60,
                adjustMinByDay: needAdjust,
                // Each night's base from the 90 days before it, not from the whole pass (later nights included).
                baseMinutesByDay: Self.baseNeedMinutesByDay(days: needRows.map(\.day), nights: needNights,
                                                            age: profile.age, manualMinutes: manualNeed)),
            nightConsistencyByDay: scoreConsistencyByDay,
            inBedTrustedNightByDay: inBedTrustedNightByDay,
            plannedNight: Self.plannedNight(series: needSeries, adjustMinByDay: needAdjust,
                                            baseMinutes: sleepNeedHours * 60, nights: needNights,
                                            age: profile.age, manualMinutes: manualNeed,
                                            // The held nights do not have the ones just scored yet.
                                            cycle: NoopCycleDay.Nights(repo.sleeps + Self.keptSleep(
                                                scoredNights.flatMap(\.cachedSleep), edited: editedRows, dismissed: dismissedForDays),
                                                                       seedWake: NoopCycleDay.scheduleWake),
                                            now: Date(timeIntervalSince1970: TimeInterval(now))))
        // Cycle tracking: on a luteal night the wearer's usual warmth is the cycle, not a strained body.
        let lutealShifts = await cycleLutealShifts(days: scoredNights.map(\.daily.day))
        for night in scoredNights {
            await RescoreBackgroundScheduler.paceIfBackgrounded(since: &paceMark)
            // #299: scope the edits to THIS day before folding. A userEdited row / hand-logged nap belongs
            // to exactly ONE day — the day its night ENDS on, matching the daily's end-day bucket. `endTs`
            // is stable under a bedtime edit (only the onset/`startTsAdjusted` moves), so end-day is the
            // right key. Filtering here keeps a single-night edit overriding only its OWN night instead of
            // every night. `effectiveStartTs` (the #318 user-corrected onset) is preserved on the row.
            let dayEditedRows = Self.editedRowsForDay(editedRows, day: night.daily.day,
                                                 tzOffsetSeconds: Self.utcOffset(forDayKey: night.daily.day))
            let editsByStart = Dictionary(dayEditedRows.map { ($0.startTs, $0) }, uniquingKeysWith: { a, _ in a })
            var daily = sleepEditedDaily(night.daily, detected: night.cachedSleep, editsByStart: editsByStart,
                                         habitualMidsleepSec: habitualMidsleepSec)
            daily = DayCycleIntelligenceIntegration.applying(physiologicalSteps, to: daily)
            // Every workout the app shows holds its day up, not only the bouts detected here. Days on the
            // sleep-onset cycle already did this over their own window.
            if !DayCycleIntelligenceIntegration.isCycleDay(daily.day, in: physiologicalSteps) {
                daily = Self.heldUpByWorkouts(daily, workouts: cycleWorkouts,
                                              tzOffsetSeconds: tzOffset, method: effortMethodGlobal)
            }
            let baselines2 = chargeBaselines(forDay: daily.day).profile
            daily = Self.recomputeRecoveryDaily(daily, nightlySkinTempC: night.nightlySkin,
                                               baselines: baselines2, lutealShiftC: lutealShifts[daily.day])
            let recovery = daily.recovery
            let skinDev = daily.skinTempDevC
            let source = DaySource.classify(day: daily.day, importedWhoopDays: importedWhoopDays,
                                            appleHealthDays: appleHealthDays)
            // SHARED CONTRACT enrichment: the ordered Charge driver list + the relative skin-temp marker,
            // built from the SAME inputs `recomputeRecovery` reads so the rows can never disagree with the
            // headline. Both are empty/nil pre-baseline (cold-start), matching the score's own null-honesty.
            let drivers = recomputeChargeDrivers(daily, baselines2, lutealShiftC: lutealShifts[daily.day])
            let skinRel = RecoveryScorer.skinTempRelative(deviationC: skinDev)
            // Honest per-day Charge confidence (A3): the strap night reads `.solid`/`.building`/`.calibrating`
            // off the HRV baseline state rather than a blanket `.solid`, so a thin/provisional baseline shows
            // EST. not REL. Pure presentation upstream of the UI; the score itself is unchanged.
            let chargeConf = ScoreConfidence.charge(recovery: recovery, hrvBaseline: baselines2.hrv)
            out.append(Computed(day: daily.day, recovery: recovery, strain: daily.strain,
                                sleepMin: daily.totalSleepMin, hrv: daily.avgHrv,
                                rhr: daily.restingHr, source: source, confidence: chargeConf,
                                drivers: drivers, skinTempRel: skinRel))
            // ── Per-day scoring diagnostic (Sleep overhaul §2.5) ─────────────────────────────────────
            // ONE concise, privacy-safe line per scored day into the shareable strap log: the day key, the
            // FINAL computed total-sleep minutes (after any edit substitution), how many sleep blocks the
            // detector matched on the day, and the provenance of the dashboard headline. Counts + a rounded
            // minute only , no HR/HRV/timestamps , so the next report ships PROOF of what was computed per
            // day (the project's log-failures-not-successes blind spot) and lets us settle the "Rest repeats
            // across days" question with data rather than a guess. Gated by the existing strap-log export.
            let tsmLog = daily.totalSleepMin.map { String(Int($0.rounded())) } ?? "nil"
            // #386: the banked stage split + efficiency ride beside the rollup, so a "homepage disagrees
            // with the Sleep tab" report is self-diagnosing from the export alone — totalSleepMin vs the
            // deep+rem+light sum is the identity both screens must agree on, now verifiable per pass, per
            // day, without screenshots. Rounded minutes only (same privacy class as the rest of the line);
            // stages=nil when the day has no banked stage split (an unstaged or imported-total-only day).
            let effLog = daily.efficiency.map { String(format: "%.2f", $0) } ?? "nil"
            diagnosticSink?("sleep day=\(daily.day) totalSleepMin=\(tsmLog) "
                            + "stages=\(Self.sleepStagesLogToken(deep: daily.deepMin, rem: daily.remMin, light: daily.lightMin)) "
                            + "eff=\(effLog) "
                            + "matched=\(night.cachedSleep.count) source=\(source.logToken)", nil)
            // #674/#1244: flag a COMPUTED day carrying a sleep total with NO matched session — the folded
            // edited/hand-logged block on a day the detector staged nothing (see sleepDivergenceLogLine).
            // Scoped to computed days: an imported-total-only day legitimately has a total without our
            // sessions, so it is NOT a divergence.
            let dayImported = importedWhoopDays.contains(daily.day) || appleHealthDays.contains(daily.day)
            if !dayImported, let tsm = daily.totalSleepMin, night.cachedSleep.isEmpty {
                diagnosticSink?(Self.sleepDivergenceLogLine(day: daily.day,
                                                            totalSleepMin: Int(tsm.rounded()),
                                                            editFold: dayEditedRows.count), nil)
            }
            // #195: one always-on line per scored night with the computed HRV value + the window it used,
            // so an "HRV reads high / deep-sleep window not changing" report is self-diagnosing straight
            // from the strap log — the whole-night vs deep-sleep value, and `avgHrv=nil window=deep` when a
            // deep-window night has no detected deep sleep — without needing the HRV & Autonomic test mode.
            // Counts-only (a rounded ms + the window), PII-free; byte-identical to the Kotlin line.
            let hrvLog = daily.avgHrv.map { String(format: "%.1f", $0) } ?? "nil"
            diagnosticSink?("hrv day=\(daily.day) window=\(deepHrvWindow ? "deep" : "whole") avgHrv=\(hrvLog)", nil)
            // #195: the whole-night HRV cleaning summary built in loop 1 (rmssd vs sdnn / cleaning counts).
            // #1008: on an over-count night this carries a second `hrv rrsample …` line, \n-joined at the
            // build site; split it back into one diagnosticSink call per line so each is its own log line.
            if let hrvDiagLine = night.hrvDiag {
                for line in hrvDiagLine.split(separator: "\n", omittingEmptySubsequences: true) {
                    diagnosticSink?(String(line), nil)
                }
            }
            // Persist the ABSOLUTE beside the deviation derived from it (#1636). Same value, same pass,
            // same `night.nightlySkin` the line above takes the deviation from — so the two can never
            // describe different nights, and no second derivation exists to drift.
            dailies.append(daily)
            restPoints += DaytimeHRV.metricPoints(day: daily.day, readings: daytimeHrvByDay[daily.day] ?? [])
            if let rest = AnalyticsEngine.Rest.shownComposite(daily: daily) {
                restPoints.append(MetricPoint(day: daily.day, key: "sleep_performance", value: rest))
            }
            // The worn time behind the day's calorie total: the sleep cycle's on a cycle day, the
            // calendar day's otherwise (the same rule `DayCycleIntelligenceIntegration.applying` uses).
            let onCycle = DayCycleIntelligenceIntegration.isCycleDay(daily.day, in: physiologicalSteps)
            if daily.activeKcalEst != nil,
               let worn = onCycle ? physiologicalSteps.wornSecondsByWakeDay[daily.day] : strapWornByDay[daily.day] {
                restPoints.append(MetricPoint(day: daily.day, key: DayEnergy.wornSecondsKey, value: worn))
            }
            // The calendar day's worn time, which the merge compares with another device's (`Repository.dayOwners`).
            if let worn = strapWornByDay[daily.day] {
                restPoints.append(MetricPoint(day: daily.day, key: DayEnergy.dayWornSecondsKey, value: worn))
            }
            // The 14-day regularity as it stood at the end of each day, so Sleep consistency has a history
            // of its own (0–100) instead of only an import's. The score reads a shorter window.
            if let consistency = nightConsistencyByDay[daily.day] {
                restPoints.append(MetricPoint(day: daily.day, key: "sleep_consistency", value: consistency * 100))
            }
            if let onset = physiologicalSteps.onsetByWakeDay[daily.day] {
                restPoints.append(MetricPoint(day: daily.day,
                                              key: DayCycleIntelligenceIntegration.onsetKey,
                                              value: Double(onset)))
            }
            // #103: persist the SpO₂ candidate @82 nightly mean to metricSeries as "spo2_candidate" so the
            // Blood Oxygen tile can surface it as a "strap estimate (unverified)" fallback when the toggle
            // is ON. Written under the "-noop" computed device ID, never to `spo2Pct` — the candidate has
            // split cross-device evidence and stays behind the experimental display toggle.
            if let cand = spo2CandidateByDay[daily.day] {
                restPoints.append(MetricPoint(day: daily.day, key: "spo2_candidate", value: Double(cand)))
            }
            // #1118: persist the HRV over-count flag (1/0) so the HRV card can mark an over-counted 4.0
            // night's reading "unverified" until the two-channel de-dup lands. 0 written on a clean night
            // (not just absent) so a night that flips clean on re-score clears its prior flag.
            if let oc = hrvOverCountByDay[daily.day] {
                restPoints.append(MetricPoint(day: daily.day, key: "hrv_rr_overcount", value: oc ? 1.0 : 0.0))
            }
            // #1169 shadow metric: the primary-session mean RHR, stored beside the shipped floor
            // (daily.restingHr) under the "-noop" computed ID. Instrumentation only — never shown, never
            // scored — so the mean-vs-floor comparison the issue needs can be evaluated from exports later.
            if let v = primarySessionRHRByDay[daily.day] {
                restPoints.append(MetricPoint(day: daily.day, key: "rhr_primary_session", value: v))
            }
            // #1169: its coverage inputs beside the mean — valid-sample count + primary-session duration (s)
            // — so a thin-coverage night can be down-weighted in the later holdout. Raw inputs, not a fraction.
            if let cov = primarySessionRHRCoverageByDay[daily.day] {
                restPoints.append(MetricPoint(day: daily.day, key: "rhr_primary_session_valid_samples", value: Double(cov.validSamples)))
                restPoints.append(MetricPoint(day: daily.day, key: "rhr_primary_session_duration_s", value: cov.durationSec))
            }
            cachedSleep.append(contentsOf: night.cachedSleep)
            // Keep the analytics detector as an enrichment input for real imported/manual workouts, but do
            // not publish its generic bouts. The opt-in Today card is the single confirmation boundary for
            // creating a visible workout; this pass neither creates nor reconciles `sport="detected"` rows.
            // #1545: where the detector lost every candidate workout on this day, emitted BEFORE the
            // per-bout loop so it is present even when that loop runs zero times — which is exactly the
            // report it exists for. The `effort bout` line below explains a bout that exists; a strap log
            // showing 37 days and no workouts at all previously carried nothing to explain the absence.
            if let f = night.detectionFunnel {
                diagnosticSink?(WorkoutDetector.detectionFunnelLine(day: daily.day, funnel: f), nil)
            }
            for s in night.workouts {
                let durMin = max(0, (s.end - s.start) / 60)
                let avgBpm = Int(s.avgHR)
                // #1545: always-on, one line per detected bout naming what this Effort was SCORED AGAINST.
                // A user reporting "my hard session scored 1.7" cannot currently see the HRmax that set the
                // zone boundaries, where it came from, or whether the strap even saw most of the bout — and
                // those three answers separate the three different causes ("the floor is doing its job",
                // "your HRmax is wrong", "the sensor dropped out"). Reversing the arithmetic out of the
                // displayed score is what diagnosing #1545 actually took. Same privacy class as the sibling
                // `sleep day=` line: a day key, a duration, bpm and percentages.
                diagnosticSink?(WorkoutDetector.boutCalibrationLine(
                    day: daily.day, durMin: durMin, hrmax: s.hrmax, hrmaxSource: s.hrmaxSource,
                    avgHRRPct: s.avgHRRPct, hrCoveragePct: s.hrCoveragePct, strain: s.strain), nil)
                // The overlap test is bare time overlap (any source), so a detected bout collapses against a
                // manual session even though their SPORTS differ ("detected" vs the user's sport) , the
                // #975 "two workouts, one vanished" seam. Find the collider so the trace can name its source.
                if let hit = realWorkouts.first(where: { s.start < $0.endTs && $0.startTs < s.end }) {
                    // #510: the detected bout's own avgHR/calories/maxHR/strain come from the SAME
                    // motion+HR trace the detector used to find this activity's actual boundaries —
                    // often a tighter match than the colliding row's own [startTs,endTs] (e.g. a manual
                    // entry typed in afterward, whose guessed boundaries can clip most of the real
                    // HR-rich period and leave the display-time strap-HR fill's raw window read too
                    // thin, silently showing no HR/calories). Same natural key (deviceId, startTs,
                    // sport), so the upsert below updates the existing row in place rather than
                    // duplicating it.
                    let backfilled = WorkoutDetector.backfillWorkout(
                        hit, avgBpm: avgBpm, peakHR: s.peakHR, caloriesKcal: s.caloriesKcal, strain: s.strain)
                    let didBackfill = backfilled != hit
                    if didBackfill {
                        // realWorkouts merges TWO device groups (see above): the strap's own `deviceId`
                        // (imported WHOOP rows AND manual/re-labelled ones) and "apple-health" — the
                        // Swift WorkoutRow carries no deviceId of its own, so route by that same split.
                        let hitDeviceId = hit.source == "apple-health" ? "apple-health" : deviceId
                        backfilledByDevice[hitDeviceId, default: []].append(backfilled)
                    }
                }
            }
        }

        markPostLoopPhase("score2")
        // ── Apple-Watch recovery fold (M1 "Watch as a device") ──────────────────────────────────────
        // A watch-only user has apple-health DAILY aggregates (SDNN HRV + resting HR) but no raw stream, so
        // the raw-HR scoring loop above never touched their days and the import left `recovery: nil`. Fill
        // that one gap from the daily aggregate vs the person's own baseline (the cross-lane `WatchRecovery`
        // engine, which mirrors our Charge recovery shape). WHOOP/computed recovery MUST keep winning where
        // both exist, so we skip any day a strap already OWNS: every day the raw-HR loop scored (in `out`,
        // even a cold-start nil-recovery night , that day belongs to the strap, not the watch) plus every
        // WHOOP-imported day (the export carries its own recovery). The result is written back onto the
        // apple-health rows so the source-aware dashboard reads it, and the watch-only days are appended to
        // `out` so the By-Day list shows them with their honest confidence.
        let strapRecoveryDays = Set(out.map { $0.day }).union(importedWhoopDays)
        let watchScored = Self.watchRecoveries(appleRows: appleRows, strapRecoveryDays: strapRecoveryDays)
        // Persist the recovery onto each apple-health row that gained one (nil-recovery days are left as-is,
        // never fabricated). Rebuild the row with the new recovery; every other field is unchanged.
        var appleRecoveryRows: [DailyMetric] = []
        let appleByDay = Dictionary(appleRows.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
        for w in watchScored {
            guard let recovery = w.recovery, let row = appleByDay[w.day] else { continue }
            appleRecoveryRows.append(row.with(recovery: recovery, skinTempDevC: row.skinTempDevC,
                                              skinTempC: row.skinTempC))
            // Surface the watch-only day in the By-Day list with its watch provenance + confidence.
            out.append(Computed(day: w.day, recovery: recovery, strain: row.strain,
                                sleepMin: row.totalSleepMin, hrv: row.avgHrv, rhr: row.restingHr,
                                source: .appleHealth, confidence: w.confidence))
        }
        if !appleRecoveryRows.isEmpty {
            _ = try? await store.upsertDailyMetrics(appleRecoveryRows, deviceId: Repository.appleHealthSource)
        }

        markPostLoopPhase("watchFold")
        // #277 migration: the loop now keys days by the LOCAL calendar day. A prior run (before this
        // fix) wrote the SAME period under UTC-day keys, so without a cleanup an off-by-one UTC row and
        // the new local row would coexist as duplicate days. We reconcile the COMPUTED ("-noop") daily
        // rows across the recompute window [oldest enumerated local day, newest]: UPSERT the freshly
        // local-keyed rows FIRST, then delete only the STALE rows the new run no longer produces.
        //
        // #521: the old order was delete-the-whole-window THEN re-upsert , a non-atomic gap where a
        // concurrent refresh could read `repo.days.count` LOWER (post-delete) then HIGHER (post-upsert),
        // which the Today inbox mistook for new history and announced as "New data added" on a loop. By
        // upserting before deleting, the row count is MONOTONIC (it only grows or holds during a
        // recompute), so recompute churn can never masquerade as growth. Scoped to the computed source
        // only , imported "my-whoop" rows are never touched (a BLE-only WHOOP 4.0 user has no import
        // fallback). Rows older than the window keep their old keys (cosmetic off-by-one, acceptable).
        // yyyy-MM-dd sorts chronologically, so the string range IS a date range.
        // Each wearable's own Charge and Effort. A wearable (a Fitbit, an Oura or
        // Garmin export, …) is scored on every day it recorded, against its own baseline, with the strap's whole
        // formula (HRV, resting HR, breathing, the night's Rest and skin temperature, each when the night has it),
        // and the scores are kept in its own rows. One device is one baseline: a Fitbit's Google, Apple Health and
        // export rows are its days together (`Repository.wearableDevices`), so an export's history carries on into
        // the nights read since. Like the strap, each day's baseline reads `ChargeBaselines.windowDays` nights
        // before this pass, not just the pass's own days. Which device's night and Charge a day shows is the
        // Sources order's choice (`SourceOrder`), so a device put first for nights brings its own Charge, and no
        // night is scored from two devices. HONEST DATA: Charge stays nil while that device's HRV baseline is
        // calibrating. The By-Day list still shows only the days no strap or WHOOP/Apple import scored.
        let strapOwnedDays = Set(dailies.map { $0.day }).union(importedWhoopDays).union(appleRecoveryRows.map(\.day))
        // The age formula when nothing was set or measured: a Fitbit's own peaks never set a level
        // (`measuredMaxHRLevels`), so without a strap there is none.
        let effortMaxHR = Double(profile.hrMax)
        let lookbackDay = ChargeBaselines.dayKey(oldestDay, plus: -ChargeBaselines.windowDays) ?? oldestDay
        var wearableScoresMoved = false
        for device in Repository.wearableDevices {
            var bySource: [String: [String: DailyMetric]] = [:]
            for source in device {
                let rows = (try? await store.dailyMetrics(deviceId: source, from: lookbackDay, to: newestDay)) ?? []
                if !rows.isEmpty { bySource[source] = Dictionary(rows.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a }) }
            }
            guard !bySource.isEmpty else { continue }
            let deviceDays = Repository.deviceDays(device, bySource)
            var changed: [String: [DailyMetric]] = [:]
            var worn: [String: [MetricPoint]] = [:]
            for w in Self.watchRecoveries(appleRows: deviceDays, allTerms: true) where w.day >= oldestDay {
                var shown: (strain: Double?, row: DailyMetric)?
                for source in device {
                    guard let row = bySource[source]?[w.day] else { continue }
                    // A wearable whose heart rate Aura holds (a Fitbit read through Apple Health or Google) also
                    // gives the day's Effort, scored like a strap day from its own readings and the day's
                    // workouts, and its worn time.
                    var strain = row.strain
                    if source == Repository.fitbitHealthSource {
                        let read = await Self.importedDayEffort(store: store, deviceId: source, day: w.day,
                                                                restingHr: row.restingHr, maxHR: effortMaxHR,
                                                                workouts: cycleWorkouts, sex: profile.sex,
                                                                method: effortMethodGlobal)
                        strain = read?.effort
                        if let seconds = read?.wornSeconds {
                            worn[source, default: []].append(MetricPoint(day: w.day, key: DayEnergy.dayWornSecondsKey,
                                                                         value: seconds))
                        }
                    }
                    let scored = row.with(recovery: w.recovery, skinTempDevC: row.skinTempDevC,
                                          skinTempC: row.skinTempC).with(strain: strain)
                    if scored != row { changed[source, default: []].append(scored) }
                    if shown == nil { shown = (strain, scored) }
                }
                if let shown, !strapOwnedDays.contains(w.day), w.recovery != nil || shown.strain != nil {
                    out.append(Computed(day: w.day, recovery: w.recovery, strain: shown.strain,
                                        sleepMin: shown.row.totalSleepMin, hrv: shown.row.avgHrv, rhr: shown.row.restingHr,
                                        source: .computed, confidence: w.confidence))
                }
            }
            wearableScoresMoved = wearableScoresMoved || !changed.isEmpty
            for (source, rows) in changed { _ = try? await store.upsertDailyMetrics(rows, deviceId: source) }
            for (source, points) in worn { try? await store.upsertMetricSeries(points, deviceId: source) }
        }

        // Apply the exact snapshot only after current-score traces and derived series were produced from the
        // current inputs. A legacy snapshot must not masquerade as a value recalculated against today's
        // baselines; it only protects persisted R-R-derived cells from a destructive nil overwrite.
        var persistedDailies = dailies
        for index in persistedDailies.indices {
            let fresh = persistedDailies[index]
            guard let snapshot = legacySnapshots[fresh.day], fresh.avgHrv == nil,
                  (fresh.totalSleepMin ?? 0) > 0 else { continue }
            persistedDailies[index] = fresh.with(avgHrv: snapshot.avgHrv, recovery: snapshot.recovery,
                                                 respRateBpm: snapshot.respRateBpm,
                                                 avgSdnn: snapshot.avgSdnn)
            appliedLegacySnapshots[fresh.day] = snapshot
        }
        for index in out.indices {
            guard let snapshot = appliedLegacySnapshots[out[index].day] else { continue }
            out[index] = out[index].withLegacyScore(hrv: snapshot.avgHrv, recovery: snapshot.recovery)
        }

        // Persist the computed scores under a dedicated "-noop" source so the WHOLE dashboard
        // (Today / Recovery / Strain / Sleep / Trends), not just this screen, reads them. The
        // Repository merges these UNDER any imported "my-whoop" rows, so a real WHOOP import
        // always wins; this only fills the days the strap collected but no import covered.
        // Snapshot the persisted/merged daily history BEFORE the upsert + stale-evict below , the
        // accumulated view the readiness card + dashboard read (incl. IMPORTED Apple Health / Health Connect
        // resting HR, which the engine's computed-only `dailies` never carries). Captured here so the
        // Fitness Age gate can't be undercut by this pass's own scoring/eviction. Windowed to the range.
        let faPriorDaily = await repo.dailyMetrics(fromDay: oldestDay, toDay: newestDay)

        // Score provenance is metric-specific and lives outside dayOwnership (which remains solely a
        // resolver override). Persist scores + provenance atomically so a failed write can never label an
        // older score with a newer provider. The last row for a duplicate day wins, matching the upsert.
        var provenanceByCell: [String: ScoreInputProvenanceRow] = [:]
        for daily in persistedDailies {
            guard let source = resolvedScoreOwnerByDay[daily.day] else { continue }
            if daily.recovery != nil {
                if let snapshot = appliedLegacySnapshots[daily.day] {
                    if let oldSource = snapshot.recoverySource {
                        provenanceByCell["\(daily.day)\u{1F}recovery"] =
                            ScoreInputProvenanceRow(day: daily.day, key: "recovery", sourceId: oldSource)
                    }
                } else {
                    provenanceByCell["\(daily.day)\u{1F}recovery"] =
                        ScoreInputProvenanceRow(day: daily.day, key: "recovery", sourceId: source)
                }
            }
            if daily.strain != nil {
                provenanceByCell["\(daily.day)\u{1F}strain"] =
                    ScoreInputProvenanceRow(day: daily.day, key: "strain", sourceId: source)
            }
        }
        for point in restPoints {
            guard let source = resolvedScoreOwnerByDay[point.day] else { continue }
            provenanceByCell["\(point.day)\u{1F}\(point.key)"] =
                ScoreInputProvenanceRow(day: point.day, key: point.key, sourceId: source)
        }
        let markerKeys: [String]
        let markerPoints: [SourcedMetricPoint]
        let markerSources: [String]
        switch physiologicalSteps.markerUpdate {
        case .preserve:
            markerKeys = []; markerPoints = []; markerSources = []
        case let .replace(points, sourceIds):
            markerKeys = [DayCycleIntelligenceIntegration.onsetKey]
            markerPoints = points.map {
                SourcedMetricPoint(deviceId: $0.deviceId, point: $0.point)
            }
            markerSources = sourceIds
        }
        do {
            // Repair only the days actually recomputed. A full-history repair must not erase
            // older cached scores/provenance whose raw inputs are no longer retained.
            let dailiesByDay = Dictionary(grouping: persistedDailies, by: \.day)
            let restPointsByDay = Dictionary(grouping: restPoints, by: \.day)
            let provenanceByDay = Dictionary(grouping: provenanceByCell.values, by: \.day)
            let markerPointsByDay = Dictionary(grouping: markerPoints, by: { $0.point.day })
            let windows = preserveUnscoredHistory
                ? dailiesByDay.keys.sorted().map { ($0, $0) }
                : [(oldestDay, newestDay)]
            for (from, to) in windows {
                try await store.persistComputedScores(
                    dailyMetrics: preserveUnscoredHistory
                        ? dailiesByDay[from, default: []] : persistedDailies,
                    metricPoints: preserveUnscoredHistory
                        ? restPointsByDay[from, default: []] : restPoints,
                    provenance: preserveUnscoredHistory
                        ? provenanceByDay[from, default: []] : Array(provenanceByCell.values),
                    deviceId: computedId, from: from, to: to,
                    replaceMetricKeys: markerKeys + DaytimeHRV.allKeys,
                    additionalMetricPoints: preserveUnscoredHistory
                        ? markerPointsByDay[from, default: []] : markerPoints,
                    replaceMetricSourceIds: markerSources)
            }
        } catch {
            diagnosticSink?("re-score: daily persistence failed; history repair remains pending", nil)
            return
        }
        await holdSpo2(scanned.flatMap { [$0.heldSpo2, $0.heldSpo2Window].compactMap { $0 } }, store: store, devices: regDevices,
                       scoredFrom: nowLocalMidnight - (maxDays - 1) * 86_400)

        // Now evict only the STALE computed rows in the window , those a prior (e.g. UTC-keyed) run left
        // behind that the current local-keyed run no longer produces. Read the window, diff against the
        // keys we just upserted, and delete each leftover day individually (from == to == key). This
        // removes #277's UTC/local duplicates WITHOUT the wide delete-then-reinsert dip. No-op in steady
        // state (the new keys cover the window), so it adds nothing once the migration has settled.
        // #1196: skip stale-eviction on an EMPTY pass so a transient/degenerate empty `dailies` (a read
        // over a still-incomplete raw store during a reconnect/offload storm, or the active strap
        // momentarily resolving to an empty id) never evicts the whole window. In steady state `dailies`
        // covers the window, so eviction runs exactly as before; `persistComputedScores` is guarded the
        // same way, so an empty pass leaves the persisted window untouched. Twin of the Android
        // WhoopDao.replaceComputedScoreWindow empty guard.
        // 12.1.5: only a day this pass actually scored can be stale. A day it skipped for too little strap
        // data (under `minHrSamples`, or the day's owner read nothing) keeps its stored row. A tester restored
        // a backup and every scored day of the last three weeks vanished, because the pass could not read
        // those nights and evicted them as "no longer produced" (4 Nov 2026).
        if !preserveUnscoredHistory && !persistedDailies.isEmpty {
            let freshKeys = Set(persistedDailies.map { $0.day })
            let existingWindow = (try? await store.dailyMetrics(deviceId: computedId, from: oldestDay, to: newestDay)) ?? []
            for stale in existingWindow where !freshKeys.contains(stale.day) {
                guard let read = readOwnerByDay[stale.day], read.hrRows >= IntelligenceEngine.minHrSamples else {
                    diagnosticSink?("re-score: kept \(stale.day), this pass had no data for it", nil)
                    continue
                }
                _ = try? await store.deleteDailyMetrics(deviceId: computedId, from: stale.day, to: stale.day)
            }
        }
        markPostLoopPhase("persist")
        // ── Fitness Age (Phase 2) , weekly, keyed to the week's Saturday ────────────────────────────
        // Roll the last 7 computed days into the Nes/HUNT inputs and upsert a weekly Fitness Age (+ an
        // optional VO₂max when a waist is set) under the same "-noop" source. Idempotent on the Saturday
        // key, so the number refines through the week and finalises on Saturday. Engine = FitnessAgeEngine
        // (StrandAnalytics), fully unit-tested; the body term cancels so the headline needs no body metric.
        let fa7 = dailies.sorted { $0.day < $1.day }.suffix(7)
        // The Fitness Age gate + compute read the PERSISTED/MERGED last-7 days , the SAME history the
        // readiness card + dashboard show , NOT this pass's freshly scored `dailies`. A recompute only
        // re-scores nights whose raw HR still lives in the store, so a nightly wearer whose card reads
        // "7 of 7 nights" could still leave the engine seeing <4 RHR nights on `dailies`, and Fitness Age
        // never computed (Vitality did , it needs only 3 of ANY input, which is why Body Age showed but
        // Fitness Age did not). Kept SEPARATE from `fa7` so Vitality (below), which already computes, is
        // untouched. Gate on the UNION of the pre-rewrite persisted history and THIS pass's fresh scores
        // (by day, fresh wins), so an RHR night counts whether it survives in the store, was just scored,
        // or came from an import. The gate + compute live in `fitnessAgeRows`, shared with the manual
        // "refresh Fitness Age" button so the two can never drift.
        var faGateByDay: [String: DailyMetric] = [:]
        for d in faPriorDaily { faGateByDay[d.day] = d }
        for d in dailies { faGateByDay[d.day] = d }
        let faGate7 = Array(faGateByDay.values.sorted { $0.day < $1.day }.suffix(7))
        let faPts = Self.fitnessAgeRows(
            gateDays: faGate7, age: profile.age, sex: profile.sex, waistCm: profile.waistCm,
            heightCm: profile.heightCm, weightKg: profile.weightKg, computedId: computedId,
            satKey: IntelligenceEngine.saturdayKey(onOrBefore: newestDay))
        if !faPts.isEmpty {
            try? await store.persistMetricSeriesWithProvenance(
                points: faPts,
                provenance: Self.vo2MaxProvenance(points: faPts, waistCm: profile.waistCm),
                deviceId: computedId
            )
        }

        // ── Vitality / Body Age (Phase 7) , weekly, keyed to the week's Saturday ────────────────────
        // Roll the last 7 days' wearable signals into the mortality-hazard model and upsert a weekly
        // Vitality (0–100) + Body Age. VitalityEngine gates on ≥3 inputs, so a sparse week writes nothing.
        // (VO₂max is omitted here , fitness is already its own Fitness Age headline; Vitality leans on
        // resting HR, sleep duration + regularity, HRV-vs-age-norm, and steps.)
        let vInputs = Self.weeklyVitalityInputs(days: Array(fa7),
                                                age: ProfileStore.exactYears(from: profile.dateOfBirth, to: Date()),
                                                sex: profile.sex,
                                                sessions: habitualSessions)
        // A first week's figure is a calibration, not a reading: store nothing until the history
        // holds `calibrationNights` recorded nights, so Svea and older screens never quote it.
        var recordedNights = Set(await repo.dailyMetrics(fromDay: "0000-00-00", toDay: newestDay)
            .filter { ($0.totalSleepMin ?? 0) > 0 }.map(\.day))
        recordedNights.formUnion(dailies.filter { ($0.totalSleepMin ?? 0) > 0 }.map(\.day))
        if recordedNights.count >= VitalityEngine.calibrationNights, let vRes = VitalityEngine.compute(vInputs) {
            let satKey = IntelligenceEngine.saturdayKey(onOrBefore: newestDay)
            _ = try? await store.upsertMetricSeries([
                MetricPoint(day: satKey, key: "vitality", value: vRes.vitality),
                MetricPoint(day: satKey, key: "body_age", value: vRes.bodyAge),
            ], deviceId: computedId)
        }

        markPostLoopPhase("weekly")
        // ── Steps ESTIMATE (WHOOP 4.0) , DAILY, keyed to each strap-only day ────────────────────────
        // A WHOOP 4.0 sends no step count over BLE, so for days the phone DIDN'T also count steps we
        // estimate them: calibrate the strap's daily MOTION VOLUME against the phone's real step count
        // on the days both exist, then apply that personal coefficient to the strap-only days. Engine =
        // StepsEstimateEngine (StrandAnalytics), fully unit-tested; this block is pure orchestration ,
        // gather points, fit, store under the same "-noop" source, mirror to ProfileStore for the UI.
        //
        // Idempotent: re-upserts the same (computedId, day, "steps_est") rows. Inert until there's a
        // calibration , a single-source / no-phone user sees no estimate until they set a manual `k`.
        //
        // Calibration window: a generous 60 days (not just the 7 the weekly engines use) so enough
        // both-have days accumulate to fit. Reference steps = the apple-health daily `steps` value
        // (the same source the dashboard's `steps` metric reads, Repository.swift). Motion = the
        // [localMidnight, +24h) gravity volume, the same calendar-day window the daily totals use.
        let stepsCalDays = 60
        let calOldest = AnalyticsEngine.dayString(
            nowLocalMidnight - (stepsCalDays - 1) * 86_400, offsetSec: tzOffset)
        // ── FIX 2 (main-actor jank): hoist the 60-day steps-calibration STORE READS off the main actor ──
        // Same residual stall FIX 1 fixed, smaller scale: this class is `@MainActor`, so each `await store.…`
        // below resumes its continuation ON the main actor , the apple-health read + the per-day
        // owner-resolve/gravity reads add 60+ read-resumes of main-actor contention every analyzeRecent.
        // The reads touch NO observed/`profile`/`registry`-isolated state , only the captured immutable
        // inputs (calOldest/newestDay/nowLocalMidnight/tzOffset/regDevices/regActiveId/the incoming motion
        // cache), the `WhoopStore` actor, the nonisolated `registry`, the nonisolated-static
        // `resolveDayOwner`, and the pure static `StepsEstimateEngine.dayMotionIntensity`. So we hoist the
        // whole gather into ONE `Task.detached(priority:.utility)` whose continuations resume OFF the main
        // actor, returning plain value types only: two `[String: Double]`, the updated
        // `[String: (key: String, motion: Double)]` motion cache, and its log line. All fully Sendable ,
        // tuples of Sendable elements, the same shape the day loop already returns its `dayScanCache` in.
        // The pure `StepsEstimateEngine.calibrate/estimate/status` fit + the `profile.*` assignments stay on
        // the main actor below, consuming those dictionaries. Same per-day inputs (same window, same owner
        // resolution, same `m > 0` / `steps > 0` filters), same outputs , only the executor the reads resume
        // on changes, and — since the motion cache — which days need their gravity read at all. Bind
        // `deviceId` (a MainActor instance `let`) to a local Sendable `String` so the @Sendable detached
        // closure captures the VALUE, never `self`, exactly as FIX 1's `ownerFallbackId`.
        let stepsFallbackId = deviceId
        // Seed the fold cache from storage on the first pass of the process. Without this the sixty-day
        // fold is re-paid in full after every relaunch — the cache's whole win is a repeat, and a relaunch
        // is a repeat the process boundary hid. Nothing pass-global feeds the fold, so a payload written by
        // a previous launch is as good as one written by the previous pass; see `StepsMotionCache`.
        if !stepsMotionCacheLoaded {
            stepsMotionCacheLoaded = true
            if let raw = Self.marks.string(forKey: Self.stepsMotionCacheDefaultsKey) {
                stepsMotionCache = StepsMotionCache.deserialize(raw)
                // Seed the write guard with what is actually stored. A payload this build renders identically
                // then costs no write at all; one carrying a line we dropped is rewritten clean on this pass.
                stepsMotionCachePersisted = raw
            }
        }
        let inStepsMotionCache = stepsMotionCache
        // One cheap read decides which days can have changed: none when no gravity was written since the last
        // pass, else only those on or after the earliest new row. Probing all sixty days' COUNT/MAX cost
        // 3.7-5.6 s of every pass, and once 223 s (tester log, 27 Oct 2026), even with 59 of 60 days reused.
        let gravityMark = Self.marks.object(forKey: Self.stepsGravityMarkKey) as? Int
        let gravityNow = try? await store.gravityMaxRowid()
        // Int.max: nothing new, every cached day stands. Int.min: unknown, probe every day as before.
        var gravityDirtyFrom = Int.min
        if let gravityMark, let gravityNow {
            if gravityNow == gravityMark {
                gravityDirtyFrom = Int.max
            } else if let earliest = try? await store.gravityEarliestTs(afterRowid: gravityMark) {
                gravityDirtyFrom = earliest
            }
        }
        let (refStepsByDay, motionByDay, updatedStepsMotionCache, stepsMotionLogLine):
            ([String: Double], [String: Double], [String: (key: String, motion: Double)], String) =
            await Task.detached(priority: passPriority) {
            // Phone reference steps per day, from the apple-health daily rows (steps > 0 only).
            // #693: read `appleDaily`, NOT `dailyMetrics`. Apple-Health import writes the phone step count into
            // `appleDaily.steps` (Int?), never into a dailyMetric `steps` row , so the old `dailyMetrics` read
            // was always empty and the calibration never advanced past "Need 3 more days" (Android already reads
            // appleDaily here, IntelligenceEngine.kt:676). `store.appleDaily(deviceId:from:to:)` already exists.
            let appleRows = (try? await store.appleDaily(deviceId: Repository.appleHealthSource,
                                                         from: calOldest, to: newestDay)) ?? []
            var refSteps: [String: Double] = [:]
            for r in appleRows { if let s = r.steps, s > 0 { refSteps[r.day] = Double(s) } }
            // Per-day motion volume over the calibration window, read from the owner-resolved strap streams.
            // (Owner resolution mirrors the scoring loop; one device installs resolve to `deviceId`.)
            //
            // Each day is re-folded only when its own gravity witness moved. The fold is pure over that one
            // stream, so an unchanged witness means an unchanged volume — see `StepsMotionCache`. The
            // fingerprint is a COUNT/MAX aggregate over the same `(deviceId, ts)` index the read walks, so a
            // hit replaces a read capped at 200,000 rows with one that returns a single row.
            var motion: [String: Double] = [:]
            var motionCacheLocal = inStepsMotionCache
            var motionReused = 0
            var motionFolded = 0
            var motionWindow: Set<String> = []
            for off in 0..<stepsCalDays {
                let dayMid = Self.midnightLocal(nowLocalMidnight - off * 86_400, offsetSec: tzOffset)
                let dayEnd = dayMid + 86_400 - 1
                let dayKey = AnalyticsEngine.dayString(dayMid, offsetSec: tzOffset)
                motionWindow.insert(dayKey)
                let owner = await Self.resolveDayOwner(day: dayKey, from: dayMid, to: dayEnd, store: store,
                                                       devices: regDevices, activeId: regActiveId,
                                                       registry: registry, fallbackDeviceId: stepsFallbackId)
                // A witness that could not be READ is not a witness. `(0, 0)` would be indistinguishable
                // from a genuinely empty day, so a failed aggregate could serve a stale zero for a day that
                // has since gained gravity. On a nil fingerprint the cache is bypassed in both directions:
                // fold fresh, and store nothing under a key that does not describe anything.
                // A cached day that ends before the earliest new gravity row cannot have changed: keep it
                // without asking the store, as long as it was folded for the same owner.
                if dayEnd < gravityDirtyFrom, let cached = motionCacheLocal[dayKey],
                   cached.key.hasPrefix(owner + "|") {
                    motionReused += 1
                    if cached.motion > 0 { motion[dayKey] = cached.motion }
                    continue
                }
                let fp = try? await store.gravityFingerprint(deviceId: owner, from: dayMid, to: dayEnd)
                let key = fp.map { StepsMotionCache.cacheKey(owner: owner, gravityCount: $0.count,
                                                             gravityMaxTs: $0.maxTs) }
                let m: Double
                if let key, let cached = motionCacheLocal[dayKey], cached.key == key {
                    m = cached.motion
                    motionReused += 1
                } else {
                    // nil is a FAILED read; `[]` is a day that genuinely banked nothing. The old code
                    // collapsed both to zero, which cost one pass. Caching would make it cost every pass
                    // until that day's gravity happened to change — a transient store error turned into a
                    // stale zero feeding the step estimate for the life of the process.
                    let gravRead = try? await store.gravitySamples(deviceId: owner, from: dayMid, to: dayEnd,
                                                                   limit: 200_000)
                    m = StepsEstimateEngine.dayMotionIntensity(gravRead ?? [])
                    motionFolded += 1
                    // A ZERO fold from a read that SUCCEEDED is cached. Storing only the days that moved
                    // would leave every unworn gap re-reading its whole stream on every pass to rediscover
                    // that it is empty, which is most of the window on the sparse libraries this is worst
                    // for. A zero that only means "we could not look" is not cached.
                    if let key, gravRead != nil { motionCacheLocal[dayKey] = (key: key, motion: m) }
                }
                // Unchanged: only a positive volume becomes a calibration/estimation input. The cache holds
                // the fold, this holds the filter, so `motionByDay` is byte-identical to the old loop's — and
                // `#1816`'s stepsHasBankedMotion, which reads its emptiness, is untouched.
                if m > 0 { motion[dayKey] = m }
            }
            motionCacheLocal = motionCacheLocal.filter { motionWindow.contains($0.key) }
            let motionLog = StepsMotionCache.logLine(reused: motionReused, folded: motionFolded,
                                                     size: motionCacheLocal.count)
            return (refSteps, motion, motionCacheLocal, motionLog)
        }.value
        stepsMotionCache = updatedStepsMotionCache
        if let gravityNow { Self.marks.setIfChanged(gravityNow, forKey: Self.stepsGravityMarkKey) }
        // Write the pruned cache back, only when it moved. `serialize` renders sorted, so a pass that reused
        // every day produces the string already stored and skips the write entirely.
        let stepsMotionPayload = StepsMotionCache.serialize(stepsMotionCache)
        if stepsMotionPayload != stepsMotionCachePersisted {
            stepsMotionCachePersisted = stepsMotionPayload
            Self.marks.set(stepsMotionPayload, forKey: Self.stepsMotionCacheDefaultsKey)
        }
        diagnosticSink?(stepsMotionLogLine, nil)
        // What the pass spent on its per-day probe queries, beside the `stepsMotion reused=N/M` line above.
        // Together they say whether a warm pass that folded nothing still went into the round trips.
        let probeCounts = StoreProbeRecorder.take()
        diagnosticSink?(StoreProbeTally.logLine([
            (name: "dayOwner", calls: probeCounts.dayOwner.calls, seconds: probeCounts.dayOwner.seconds),
            (name: "ownerHr", calls: probeCounts.ownerHr.calls, seconds: probeCounts.ownerHr.seconds),
            (name: "gravityFp", calls: probeCounts.gravityFp.calls, seconds: probeCounts.gravityFp.seconds),
        ]), nil)
        // #1816: persist whether the strap has banked ANY motion in the calibration scan window, so the
        // Today tile can distinguish "Need N more phone-step days" (motion exists, phone half missing)
        // from "No motion synced yet" (the motion half is the blocker, and no number of phone-step days
        // will move the estimate or the fit). A step estimate is `motion * coefficient`, so with the
        // motion half missing the caption that names only the phone half is a lie — it sent a field
        // reporter to enter Apple Health steps by hand expecting calibration to start, which it cannot.
        // Each ProfileStore set below rebuilds every observer of the profile and writes UserDefaults,
        // which rebuilds every `@AppStorage` view, even for an equal value; this runs on every refresh,
        // so a value is set only when it changes.
        func keep<T: Equatable>(_ key: ReferenceWritableKeyPath<ProfileStore, T>, _ value: T) {
            if profile[keyPath: key] != value { profile[keyPath: key] = value }
        }
        keep(\.stepsHasBankedMotion, !motionByDay.isEmpty)
        // Build calibration points only for days with BOTH a motion volume and a real phone step count.
        let calPoints = motionByDay.compactMap { (day, motion) -> StepsEstimateEngine.CalibrationPoint? in
            guard let s = refStepsByDay[day] else { return nil }
            return StepsEstimateEngine.CalibrationPoint(motion: motion, steps: s)
        }
        if let cal = StepsEstimateEngine.calibrate(calPoints, manualOverride: profile.stepsManualOverride) {
            // Estimate + upsert for each recent scored day that has motion but NO real phone step count.
            // (Days the phone DID count keep their real value , surfaced directly by the Today tile, not
            // overwritten by an estimate.) This runs AFTER any timestamp-heal upstream, so the motion it
            // reads is the healed-day motion, never pre-heal.
            var estPts: [MetricPoint] = []
            for dm in dailies where refStepsByDay[dm.day] == nil {
                guard let motion = motionByDay[dm.day],
                      let est = StepsEstimateEngine.estimate(motion: motion, calibration: cal) else { continue }
                estPts.append(MetricPoint(day: dm.day, key: "steps_est", value: Double(est)))
            }
            if !estPts.isEmpty { _ = try? await store.upsertMetricSeries(estPts, deviceId: computedId) }
            // Mirror the fit into ProfileStore so the Settings/Steps screen can show + adjust it.
            keep(\.stepsCalibrationCoefficient, cal.coefficient)
            keep(\.stepsCalibrationSampleDays, cal.sampleDays)
            keep(\.stepsCalibrationConfidence, cal.confidence)
            keep(\.stepsCalibrationManual, cal.manual)
        } else {
            // Not yet calibrated (too few overlapping phone-counted days, no manual override). Classify the
            // STATE (#589) and persist the PROGRESS so the Today tile/Settings can say how many more days are
            // needed rather than going silently blank. `status` uses the SAME usable-day filter the fit does.
            // Coefficient stays 0 (the "not calibrated" gate the UI already keys off); sampleDays carries the
            // usable-day count so the message can compute "need N more".
            let stepsStatus = StepsEstimateEngine.status(calPoints, manualOverride: profile.stepsManualOverride)
            if case let .needsMoreDays(have, _) = stepsStatus {
                keep(\.stepsCalibrationCoefficient, 0)
                keep(\.stepsCalibrationSampleDays, have)
                keep(\.stepsCalibrationConfidence, 0)
                keep(\.stepsCalibrationManual, false)
            }
        }

        markPostLoopPhase("steps")
        // Drop any freshly-detected session that overlaps a night the user has already hand-corrected.
        // A detected onset can drift second-to-second as more raw data arrives, so without this the
        // re-detected night would upsert as a SECOND row beside the edited one (different startTs ⇒ no
        // ON CONFLICT match), and mergeDay would DOUBLE-COUNT both into an inflated time-in-bed. The
        // edited row is already stored (preserved by the upsert guard), so we simply don't re-insert its
        // detected twin. Sleep has no delete-reinsert pass (unlike dailyMetric/workout), so this is the
        // idempotency guard for the edited case. (#318)
        let editedWindows = editedRows.map { (start: $0.effectiveStartTs, end: $0.endTs) }
        // #68: also drop any re-detected night the user has DELETED , a dismissedSleep tombstone keeps it
        // from regenerating, mirroring the dismissed-WORKOUT guard above. Overlap (not exact startTs)
        // because a re-detected onset drifts as more raw data arrives. (Android twin: dismissedWindows.)
        // A deleted window drops a night only when it covers most of it (`DismissedSleepSpans.isSuppressed`).
        let dismissedWindows = repo.sleepSkipWindows()
        let cachedSleepKept = Self.keptSleep(cachedSleep, edited: editedRows, dismissed: dismissedWindows)
        do {
            if !cachedSleepKept.isEmpty {
                _ = try await store.upsertSleepSessions(cachedSleepKept, deviceId: computedId)
            }
        } catch {
            diagnosticSink?("re-score: sleep persistence failed; history repair remains pending", nil)
            return
        }
        // ── Persist per-epoch motion (H8) beside each kept session's stagesJSON ──────────────────────────
        // The sleepSession rows exist now (just upserted), so the targeted motion UPDATE lands. Persist ONLY
        // for the sessions actually kept (not edited/dismissed), keyed by the detected start `analyzeDay`
        // returned. A session whose gravity wouldn't grid was omitted from the map and is left as NULL , an
        // absent motion series stays absent, never a fabricated zero array.
        let keptStarts = Set(cachedSleepKept.map { $0.startTs })
        var motionByStart: [Int: [Double]] = [:]
        for night in scoredNights {
            for (start, motion) in night.sessionMotion where keptStarts.contains(start) {
                motionByStart[start] = motion
            }
        }
        for (start, motion) in motionByStart {
            _ = try? await store.persistSessionMotion(deviceId: computedId, sessionStart: start, motionEpochs: motion)
        }
        // ── Persist per-epoch BAND sleep_state (#175) beside each kept session's stagesJSON ──────────────
        // This is the source `sessionSleepStateJSON` lacked (v7.7.0 finding: the write path had no producer
        // because the raw stream was dropped at extraction). Now analyzeDay grids the RAW `sleepStateSample`
        // stream per session; persist it here so the NEXT pass's `bandSleepStateSamples` read (the H7 confirm)
        // and the display can see the strap's OWN scored band. ONLY for kept (not edited/dismissed) sessions;
        // a session with no band samples was omitted (no key) and stays NULL — an absent signal stays absent.
        var sleepStateByStart: [Int: [Int]] = [:]
        for night in scoredNights {
            for (start, states) in night.sessionSleepState where keptStarts.contains(start) {
                sleepStateByStart[start] = states
            }
        }
        for (start, states) in sleepStateByStart {
            _ = try? await store.persistSessionSleepState(deviceId: computedId, sessionStart: start, states: states)
        }
        markPostLoopPhase("sleepWrite")
        // ── Overlap-aware banked-sleep heal (#899) ────────────────────────────────────────────────────
        // An unstable strap clock re-banks the SAME night under a shifted timebase, so successive passes
        // detect it at shifted bounds and the upsert above lands a SECOND row beside the stale one (the
        // (deviceId, startTs) key differs, and sleep has no delete-reinsert reconcile like dailyMetric /
        // workout). Collapse the window's stored sessions with the overlap rule, treating the rows THIS
        // pass just banked as the bank-recency witness (the strap's current timebase), and delete the
        // stale copies. Scoped to sessions whose wake day lies inside the [oldestDay, newestDay] daily
        // reconcile window: exactly the days this pass re-scored/evicted, so a session row is never
        // deleted out from under a daily row the pass did not refresh. Edited rows are never dropped.
        // #1248: heal EVERY device that banks sleep in this window, not just `computedId`. A live source
        // (an Oura ring) banks its OWN hypnogram under its device id; a night re-banked there accumulates
        // overlapping copies the computedId-only heal never saw — and, worse, those un-healed ring rows are
        // re-read as `providedSleep` and re-detected every pass, so one night ballooned to 14 rows / 9
        // "naps". Dedup each device's rows AMONG THEMSELVES and delete stale copies under that SAME id
        // (never across ids, so a survivor is never orphaned under an id the day-owner read skips).
        // `freshStarts` (this pass's computed bank witness) is handed ONLY to the computedId sweep; every
        // other id falls back to longest-wins, the read-side dedup's own default. It used to be passed to
        // every id on the claim that it "only matches the computedId rows" — false on an Oura day, where the
        // pass's sessions ARE the ring's `providedSleep` rows with `startTs` copied verbatim. The ring row
        // the pass had READ was then ranked "fresh" in the ring's own sweep and outranked every fuller
        // re-serve the ring banked while the pass was in flight (hours, when iOS suspends the app between
        // the read and this heal): on 09-19/20 the heal deleted the 598-min full night one second after it
        // landed and kept the 337-min row read at 04:14, so the day ended at 04:48 instead of 08:21.
        // `SleepSessionDedup.healWitness` is the one shared rule (twin of Kotlin's). Sorted for a
        // deterministic order.
        let healDeviceIds = Self.healDeviceIds(computedId: computedId, registeredIds: regDevices.map { $0.id })
        // Compact shape of a row for the #1284 heal log — the two measures that adjudicate WHICH copy is
        // fuller (stage-segment count + decoded JSON length), in the SAME format as the dup-gen diagnostic
        // (`dupGenShape`) so the two lines parse identically. Window + shape counts only, never stage content
        // or vitals; the strap log stays local and is shared only when the user exports it (as dup-gen does).
        func sleepShape(_ s: CachedSleepSession) -> String {
            let json = s.stagesJSON ?? ""
            let segs = json.components(separatedBy: "\"stage\"").count - 1
            return "[\(s.startTs) -> \(s.endTs)] min=\((s.endTs - s.effectiveStartTs) / 60) segs=\(segs) json=\(json.utf8.count)"
        }
        // A computed session this pass no longer finds is removed once the same wake day was re-detected
        // from real data. 27 Oct 2026: a pass at 00:05 banked 22:23–00:05 (lying awake in bed) from the
        // evening alone; every later pass rejected it, but nothing ever deleted it, so the night showed
        // as two sleeps.
        let storedComputed = (try? await store.sleepSessions(deviceId: computedId, from: windowStart,
                                                             to: now, limit: 4000)) ?? []
        for stale in Self.supersededSleep(stored: storedComputed, fresh: cachedSleepKept,
                                          skipWindows: editedWindows + dismissedWindows, tzOffset: tzOffset) {
            _ = try? await store.deleteSleepSession(deviceId: computedId, startTs: stale.startTs)
            diagnosticSink?("Sleep: removed [\(stale.startTs) -> \(stale.endTs)], no longer detected", nil)
        }
        var healDropped: [CachedSleepSession] = []
        for healId in healDeviceIds {
            let storedSessions = (try? await store.sleepSessions(deviceId: healId, from: windowStart,
                                                                 to: now, limit: 4000)) ?? []
            let healable = storedSessions.filter {
                (oldestDay...newestDay).contains(AnalyticsEngine.dayString($0.endTs, offsetSec: tzOffset))
            }
            let witness = SleepSessionDedup.healWitness(for: healId, computedId: computedId, keptStarts: keptStarts)
            let sweep = SleepSessionDedup.dedupe(healable, freshStarts: witness)
            for stale in sweep.dropped {
                _ = try? await store.deleteSleepSession(deviceId: healId, startTs: stale.startTs)
                // #1284: log which copy was dropped and which survived, so the corpus can confirm the heal
                // keeps the fuller / end-correct row (the survivor the collapse resolved this stale into).
                if let survivor = sweep.kept.first(where: { SleepSessionDedup.isDuplicate($0, stale) }) {
                    diagnosticSink?("Dedup(#1284): dropped \(sleepShape(stale)) kept \(sleepShape(survivor)) - heal", nil)
                }
            }
            healDropped.append(contentsOf: sweep.dropped)
        }
        // #1284: log the sweep ALWAYS, even at zero removals — a heal that collapsed rows was previously
        // silent (the line below only fired on a non-empty drop), so from the strap log alone it was
        // indistinguishable from never having run. Counts only, no PII.
        diagnosticSink?("Dedup(#899): swept \(healDeviceIds.count) device id(s), removed "
            + "\(healDropped.count) overlapping duplicate session(s).", nil)
        if !healDropped.isEmpty {
            diagnosticSink?("Dedup(#899): removed \(healDropped.count) overlapping duplicate sleep "
                + "session(s) re-banked under a shifted strap timebase; re-scoring the affected days.", nil)
            // Re-score against the cleaned store via the existing #899-A re-arm: the days scored THIS
            // pass consumed the read-side deduped view, but that view had no bank-recency witness (the
            // fresh detections weren't banked yet), so its survivor can differ from the heal's. One
            // forced re-pass reconciles them. HARD-BOUNDED: if the re-pass's own heal drops rows
            // again (detection oscillating under its own feedback), it does NOT re-arm a second time,
            // matching the Android one-re-pass bound; the budget restores once a pass heals nothing.
            if !healRearmedThisCycle {
                healRearmedThisCycle = true
                pendingForcedRescore = true
            }
        } else {
            healRearmedThisCycle = false
        }
        // #1735/#2187: never delete/reinsert legacy detected history during scoring. A disabled toggle,
        // rescoring pass, missing stream or failed insert must not erase a workout the user already saw.
        // #510: still write back any real (manual/imported) rows an analytics bout backfilled, one upsert
        // per owning deviceId.
        for (devId, rows) in backfilledByDevice {
            _ = try? await store.upsertWorkouts(rows, deviceId: devId)
        }

        markPostLoopPhase("sleepHeal")
        // #137: a manually-started workout is scored from sparse live HR at save time , near-zero
        // calories/strain on a 5/MG. Now that offloaded HR may cover the window, re-score the
        // under-sampled ones from that denser data.
        // #950: score the workout against the wearer's MEASURED resting HR, not the hardcoded 60 —
        // the day total above already uses the measured value, and the mismatch is what made a workout's
        // Effort incomparable to its own day's. The most recent scored day that has one is the best
        // available estimate; nil (cold start) keeps the old default. Twin of the Kotlin derivation.
        // FIRST, not last: `out` is NEWEST-FIRST, because the scoring loop counts backwards from today
        // (`for offset in 0..<maxDays` with `dayStart = nowLocalMidnight - offset * 86_400`), so out[0] is
        // today and the tail is the oldest day in the window. Taking the last match would have scored
        // today's workout against a resting HR up to `maxDays` old.
        let measuredResting = out.first(where: { $0.rhr != nil })?.rhr.map(Double.init)
        await rescoreManualWorkouts(store: store, profile: up, restingHR: measuredResting,
                                    effortMethod: effortMethodGlobal)

        results = out
        note = out.isEmpty
            ? "No scored nights yet. Wear the strap with Aura connected overnight and the engine will score your charge, effort and rest itself, no WHOOP cloud required."
            : nil

        // Reload the dashboard caches so the freshly computed scores show up immediately. A heal-only
        // pass (#899 dedup deleted stale session rows but no daily changed) must refresh too, so the
        // Sleep tab stops showing the removed duplicates right away.
        // Over the recent past only, like the refresh after a sync: the pass scored `maxDays`, and the caches keep
        // their older days (`Repository.refresh`). A pass over a long history reads it all.
        // Without a strap `dailies` is empty, and a wearable's new scores are what there is to show.
        if !dailies.isEmpty || !healDropped.isEmpty || wearableScoresMoved { await repo.refresh(days: maxDays <= 100 ? 120 : 4000) }

        markPostLoopPhase("workouts")
        // #836/#sleep-sync: record the raw inputs and daily recipe this run scored against, so a later
        // NON-forced tick can short-circuit while it's unchanged. Written ONLY at the end of a completed run (never on an
        // early guard-return), so an interrupted/failed run can't advance the watermark past unscored data.
        if !wmKey.isEmpty { Self.marks.setIfChanged(wmKey, forKey: Self.analyzeWatermarkKey) }
        markPostLoopPhase("tail")
        diagnosticSink?(AnalysisPhaseTally.logLine(scope: "postLoop", postLoopPhases), nil)
        // #1538: clear the started-mark and bank how long a COMPLETED pass costs on this install. The
        // measurement is what lets `RescoreBackgroundPolicy` tell an install that finishes comfortably in a
        // background wake from one that never could, instead of guessing from a constant — the cost varies
        // by more than an order of magnitude with history size.
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds &- reScoreStart) / 1_000_000_000
        let settled = RescoreBackgroundScheduler.markRescoreCompleted(seconds: elapsed, owedToken: owedToken)
        diagnosticSink?("re-score: done — scored \(scoredNights.count) night(s) in \(Int(elapsed * 1000)) ms (#1005)", nil)
        PhoneActivity.countRescore(cpuSeconds: RescoreBackgroundScheduler.processCPUSeconds().flatMap { end in reScoreCPUStart.map { end - $0 } })
        diagnosticSink?(RescoreBackgroundScheduler.passCostLogLine(
            cpuSeconds: RescoreBackgroundScheduler.processCPUSeconds().flatMap { end in reScoreCPUStart.map { end - $0 } },
            elapsedSeconds: elapsed,
            assertionExpiries: RescoreBackgroundScheduler.assertionExpiries - reScoreExpiriesAtStart,
            backgroundedAtEnd: RescoreBackgroundScheduler.isBackgrounded), nil)
        // #1681: a pass that completes while leaving the mark SET looks identical in a capture to one that
        // cleared it. Rare-event evidence, so always-on: it costs a line only when it actually happens,
        // and it is exactly what is missing when someone reports the app re-scoring on every launch.
        if !settled {
            diagnosticSink?("re-score: debt NOT settled — a newer re-score was recorded while this pass "
                            + "was running, so the mark stays and another pass will run (#1681)", nil)
        }
        // New-data debt does not invalidate the repair writes that just succeeded (#2606).
        // Cancellation and persistence failures still leave the repair flags unset.
        if !Task.isCancelled { onPersisted?() }
    }

    /// Stable watermark for both unchanged-input gates. An unreadable raw fingerprint stays empty,
    /// preserving the fail-open behavior; recipe identity alone must never skip an unobserved store.
    /// The no-footfall spans that can touch the day read around `dayStart` (its read window reaches a day each side).
    nonisolated static func daySpans(_ spans: [Range<Int>], dayStart: Int) -> [Range<Int>] {
        spans.filter { $0.lowerBound < dayStart + 2 * 86_400 && dayStart - 86_400 < $0.upperBound }
    }

    /// The owned sessions that can touch the day read around `dayStart`, by the same reach as `daySpans`.
    nonisolated static func daySpans(_ spans: [Calories.WorkoutSpan], dayStart: Int) -> [Calories.WorkoutSpan] {
        spans.filter { $0.start < dayStart + 2 * 86_400 && dayStart - 86_400 < $0.end }
    }

    /// The day cache key's part for the owned sessions inside the day's calories: empty on a day without any, so
    /// its key is unchanged and a session added or edited re-scores only its own days.
    nonisolated static func energySpanKey(_ spans: [Calories.WorkoutSpan], dayStart: Int) -> String {
        let witness = WorkoutSource.energySpanWitness(spans, from: dayStart, to: dayStart + 86_400)
        return witness.isEmpty ? "" : "|energySpans=\(witness)"
    }

    nonisolated static func analysisWatermark(rawFingerprint: String, dailyStrainIdentity: String) -> String {
        guard !rawFingerprint.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: [
                "raw": rawFingerprint, "dailyStrain": dailyStrainIdentity,
              ], options: [.sortedKeys]) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Keep the trigger's `newData` attribution about raw sensor inputs. A recipe-only invalidation
    /// runs the pass too, but is reported separately rather than claiming new sensor rows arrived.
    /// Legacy raw-only watermarks deliberately miss the new gate once, while retaining this attribution.
    nonisolated static func rawAnalysisInputsChanged(rawFingerprint: String, storedWatermark: String?) -> Bool {
        guard !rawFingerprint.isEmpty, let storedWatermark else { return true }
        if storedWatermark == rawFingerprint { return false }
        guard let data = storedWatermark.data(using: .utf8),
              let values = (try? JSONSerialization.jsonObject(with: data)) as? [String: String] else { return true }
        return values["raw"] != rawFingerprint
    }

    /// UserDefaults key for the #836 idle-tick gate: raw inputs plus daily recipe from the last completed
    /// `analyzeRecent`. Sensor inserts, recipe versions, method changes and table changes all invalidate it.
    private static let analyzeWatermarkKey = "noop.analyzeWatermark"

    /// Forget the watermark so the next tick rescores although no scoring stream grew. A wipe of a device's
    /// recordings needs it: the fingerprint reads each stream's rowid frontier, which a delete that spares a
    /// table's newest row does not move, and the recent window still holds scores computed from what went.
    static func forgetAnalyzeWatermark() {
        marks.removeObject(forKey: analyzeWatermarkKey)
    }

    /// Resolve the SINGLE device that owns `day` (invariant I2), so the day is scored from exactly one
    /// source, never a mix. A locked override wins first; otherwise devices are probed in priority order
    /// (0 = active strap, 1 = other live straps, 2 = imports, 3 = activity files,
    /// 4 = archived devices; lower wins) until one has HR for the day. Returns `fallbackDeviceId`
    /// when the registry has no owner, so the legacy single-source path is preserved.
    ///
    /// Single-device install: the only paired row is the seeded active 'my-whoop' (== `fallbackDeviceId`).
    /// The single-device shortcut returns `fallbackDeviceId` without a presence probe, preserving the
    /// caller's legacy reads. With multiple devices, each probe covers the window the caller reads.
    ///
    /// `nonisolated static` (FIX 1): the body touches NO observed/instance-isolated state , only the
    /// passed-in `store` actor, the nonisolated `registry` struct, the value params, and `fallbackDeviceId`
    /// (the former `self.deviceId`). Making it `nonisolated` lets the off-main scan loop call it WITHOUT
    /// hopping back to the main actor each iteration, which is the whole point of FIX 1. Logic identical.
    nonisolated static func resolveDayOwner(day: String, from: Int, to: Int, store: WhoopStore,
                                            devices: [PairedDevice], activeId: String,
                                            registry: DeviceRegistryStore,
                                            fallbackDeviceId: String) async -> String {
        // A locked override wins outright and skips the presence checks entirely. Timed because it runs on
        // EVERY call, ahead of any presence probe, and the first cut of this instrumentation counted only
        // the probe: that reported the cheap half of owner resolution while a warm pass still had seconds
        // unaccounted for. See `StoreProbeRecorder`.
        let lockedStarted = DispatchTime.now().uptimeNanoseconds
        let lockedOwner = (try? registry.dayOwner(day))?.deviceId
        StoreProbeRecorder.record(.dayOwner, nanos: DispatchTime.now().uptimeNanoseconds &- lockedStarted)
        if let lockedOwner {
            return lockedOwner
        }
        // No registry rows (shouldn't happen , v15 seeds one , but be safe): keep the legacy id.
        guard !devices.isEmpty else { return fallbackDeviceId }

        // #970: the default single-WHOOP install has exactly one device that IS the fallback id, so
        // the owner is a foregone conclusion — the resolver returns that id whether or not it has data in
        // this window (active priority 0 -> its id; or no candidate has data -> nil -> fallbackDeviceId,
        // both == fallbackDeviceId here). Skip the per-day LIMIT-1 HR probe in that case (called once per
        // scanned day, so it saves ~maxDays tiny reads per analyzeRecent). Byte-identical to the loop. The
        // guard is deliberately `== fallbackDeviceId`: a lone IMPORT device whose id differs would NOT be
        // byte-identical (no-data -> fallback, not its own id), so it must still take the probe path.
        if devices.count == 1, devices[0].id == fallbackDeviceId {
            return fallbackDeviceId
        }

        // Probe in PRIORITY ORDER and stop at the first candidate that has data.
        //
        // `DayOwnerResolver.resolve` is `candidates.filter(hasData).min(by: priority)`, so the winner is
        // the lowest-priority-number candidate with data, and every probe after it cannot change the
        // answer. Probing them anyway cost a query per candidate per day: on the 60-day steps window with
        // two straps that is 120 per pass, and the active strap usually answers on the first.
        // `DayOwnerResolverEquivalenceTests` pins this against the resolver itself rather than trusting
        // the reasoning, because the two must not be allowed to drift.
        //
        // The probe is a scalar EXISTS now, not a fetched `LIMIT 1` row: the question is one bit, and it
        // used to be answered by materialising a row and an `HRSample` to test an array for emptiness.
        //
        // #137: an activity-file ride ranks BELOW whole-day imports (priority 3 vs 2), so a full-day
        // WHOOP CSV/cloud import keeps ownership of a day it has HR for; the ride only wins a day that
        // nothing else covers (a strap-less day). Kotlin RegistryDayOwnerSource mirrors this ordering.
        let ranked: [(id: String, priority: Int)] = devices.map { d in
            let isImport = d.sourceKind == .cloudImport || d.sourceKind == .fileImport
            let priority: Int
            if d.id == activeId { priority = 0 }
            else if d.status == .archived { priority = 4 }
            else if d.sourceKind == .activityFile { priority = 3 }
            else if isImport { priority = 2 }
            else { priority = 1 }
            return (d.id, priority)
        }
        // Sorted on (priority, ORIGINAL INDEX), not priority alone. Swift's `sorted` is not a stable sort
        // by contract, so two candidates sharing a priority — which two non-active straps do, both being
        // priority 1 — could come back in either order and the first-with-data probe would then pick
        // either one. Kotlin's `sortedBy` is stable and its resolver's `minByOrNull` takes the first
        // minimum, so leaving this to the sort would let the platforms disagree on a tie. Carrying the
        // index makes the order total and matches Kotlin exactly.
        .enumerated().sorted { ($0.element.priority, $0.offset) < ($1.element.priority, $1.offset) }
        .map(\.element)
        for c in ranked {
            guard (try? await store.hasHrInWindow(deviceId: c.id, from: from, to: to)) == true else { continue }
            guard c.id == activeId else { return c.id }
            // #2880: Remove + re-add can leave the night under an archived row for this same strap while the
            // active row holds only minutes of live HR. Counted only when such a row exists (rare).
            let peripheral = devices.first { $0.id == activeId }?.peripheralId
            let siblings = devices.filter {
                $0.status == .archived && peripheral?.isEmpty == false && $0.peripheralId == peripheral
            }
            if siblings.isEmpty { return activeId }
            func hrRows(_ id: String) async -> Int {
                (try? await store.hrFingerprint(deviceId: id, from: from, to: to).count) ?? 0
            }
            var counted: [(id: String, hrRows: Int)] = []
            for d in siblings { counted.append((d.id, await hrRows(d.id))) }
            return DayOwnerResolver.sameStrapOwner(activeId: activeId, activeHrRows: await hrRows(activeId),
                                                   siblings: counted)
        }
        return fallbackDeviceId
    }

    /// The strap family that wrote `owner`'s skin-temp rows (#938), so the nightly funnel converts the raw
    /// register on the right scale. The model-label → family mapping (and the `.whoop5` fallback for
    /// unknowns) lives in `DeviceFamily.forRegistryDevice` (#171, #1086).
    nonisolated static func skinTempFamily(forOwner owner: String, devices: [PairedDevice]) -> DeviceFamily {
        let d = devices.first(where: { $0.id == owner })
        // Non-WHOOP owner (nil) shares the non-4.0 temp scale, so coalesce to `.whoop5` — same conversion
        // as before; the brand-aware resolver just no longer mislabels the owner as a WHOOP (#1086).
        return DeviceFamily.forRegistryDevice(model: d?.model, brand: d?.brand) ?? .whoop5
    }

    /// Whether cold skin may mark `owner` off the wrist: only for a registry row that positively names a 5/MG.
    /// `skinTempFamily` falls back to `.whoop5` for an unknown owner or model, and a WHOOP 4.0's raw skin ADC
    /// read on that scale looks like 5–20 °C, so the fallback must never switch the rule on.
    nonisolated static func coldSkinOffWrist(forOwner owner: String, devices: [PairedDevice]) -> Bool {
        let d = devices.first(where: { $0.id == owner })
        return DeviceFamily.confirmedRegistryFamily(model: d?.model, brand: d?.brand) == .whoop5
    }

    /// #1467: the skin-temp "worn" gate's timestamp tolerance for `owner` — 0 (exact match) for a WHOOP
    /// strap, whose HR and skin-temp are one co-sampled 1 Hz stream, so this is byte-identical to before
    /// this change for every WHOOP night. An Oura ring streams the two on independent clocks (dense HR,
    /// ~1/min skin-temp), so an exact-second match only ever caught ~40-55% of real worn samples — every
    /// one of 7 straight real nights landed just under `minSkinTempSamples`, ground-truthed against the
    /// Oura app's own reported skin-temp trend (queue 11b, `worklog/BOARD.md`). Same registry lookup
    /// `skinTempFamily` uses; deliberately its own small helper rather than folding into `DeviceFamily`,
    /// which has no Oura case (#1086) and a tolerance-in-seconds isn't a temperature-scale concern.
    nonisolated static func skinTempWornToleranceSec(forOwner owner: String, devices: [PairedDevice]) -> Int {
        devices.first(where: { $0.id == owner })?.brand == "Oura"
            ? AnalyticsEngine.defaultOuraWornToleranceSec : 0
    }

    /// #137: re-score under-sampled manual workouts. A `manual` workout is scored from the live HR
    /// captured during the session; on a 5/MG that stream is sparse, so calories/strain land near zero.
    /// The strap banks its own HR and offloads it on sync , once that denser HR covers the workout's
    /// window, recompute from it. Conservative + idempotent: only `manual` rows that look under-scored
    /// (negligible calories), and only when the recompute is a genuine improvement , so a well-scored
    /// 4.0 workout is never touched and a still-sparse window is a no-op.
    private func rescoreManualWorkouts(store: WhoopStore, profile up: UserProfile,
                                       restingHR: Double? = nil,
                                       // #1545: the recipe THIS PASS scored its days with, threaded in
                                       // rather than re-read. Re-reading would let a toggle flipped
                                       // mid-pass score a manual workout by one recipe and the day it
                                       // sits in by the other — the exact day-vs-bout contradiction the
                                       // threading exists to prevent. Twin of the Kotlin parameter.
                                       effortMethod: StrainScorer.Method = .edwards) async {
        let now = Int(Date().timeIntervalSince1970)
        let since = now - ManualWorkoutRescore.lookbackDays * 86_400
        guard let rows = try? await store.workouts(deviceId: deviceId, from: since, to: now, limit: 200)
        else { return }
        let hrMax = Double(profile.hrMax)
        var updated: [WorkoutRow] = []
        // A manual row is eligible when it looks under-scored (negligible kcal, #137), when its kcal are far under
        // what its own average heart rate asks for (live readings missed), OR it's missing
        // strain (the merged-workout case, where kcal is the SUM of inputs so it never looks under-scored
        // yet Effort stays blank forever). `improves` then accepts a strain-only gain for the latter.
        for row in rows where row.source == "manual"
            && (ManualWorkoutRescore.looksUnderScored(currentKcal: row.energyKcal) || row.strain == nil
                || (row.kcalTyped != true && ManualWorkoutRescore.missedReadings(
                    currentKcal: row.energyKcal, avgHr: row.avgHr, durationS: row.durationS, profile: up, hrMax: hrMax,
                    restingHR: restingHR))) {
            guard let samples = try? await store.hrSamples(deviceId: deviceId, from: row.startTs,
                                                           to: row.endTs, limit: 20_000),
                  let s = ManualWorkoutRescore.scored(windowSamples: samples, profile: up, hrMax: hrMax,
                                                      restingHR: restingHR,
                                                      effortMethod: effortMethod),
                  ManualWorkoutRescore.improves(s, over: row.energyKcal, currentStrain: row.strain,
                                                allowStrainOnlyFill: true, kcalTyped: row.kcalTyped == true)
            else { continue }
            // Never lower a summed kcal and never replace a typed one: the recomputed kcal is taken only
            // when it genuinely beats the stored value; strain and peak heart rate are still filled. A typed
            // average heart rate stays too.
            let energyKcal = ManualWorkoutRescore.keptKcal(s, currentKcal: row.energyKcal,
                                                           kcalTyped: row.kcalTyped == true)
            let avgHr = ManualWorkoutRescore.keptAvgHr(s, currentAvgHr: row.avgHr, avgHrTyped: row.avgHrTyped == true)
            updated.append(WorkoutRow(
                startTs: row.startTs, endTs: row.endTs, sport: row.sport, source: row.source,
                durationS: row.durationS, energyKcal: energyKcal, avgHr: avgHr, maxHr: s.maxHr,
                strain: s.strain, distanceM: row.distanceM, zonesJSON: row.zonesJSON, notes: row.notes,
                steps: row.steps, kcalTyped: row.kcalTyped, avgHrTyped: row.avgHrTyped))
        }
        if !updated.isEmpty { _ = try? await store.upsertWorkouts(updated, deviceId: deviceId) }
    }

    /// Pass 1 has no seeded skin baseline. Attach the deviation before scoring so the score,
    /// explanation, trace and persisted row all consume the same temperature. Internal for regression tests.
    /// `lutealShiftC`: the wearer's own luteal temperature rise on a luteal night while cycle tracking is on
    /// (`CycleTracking.lutealShifts`), nil otherwise. The stored deviation stays as measured; only the score reads
    /// the part above the rise.
    static func recomputeRecoveryDaily(_ daily: DailyMetric, nightlySkinTempC: Double?,
                                       baselines: AnalyticsEngine.ProfileBaselines,
                                       lutealShiftC: Double? = nil) -> DailyMetric {
        let skinDev = recomputeSkinTempDev(nightlySkinTempC, baselines.skinTemp)
        let input = daily.with(recovery: daily.recovery, skinTempDevC: skinDev, skinTempC: nightlySkinTempC)
        return input.with(recovery: recomputeRecovery(input, baselines, lutealShiftC: lutealShiftC), skinTempDevC: skinDev,
                          skinTempC: nightlySkinTempC)
    }

    /// The luteal shift for each of `days` that is a luteal night, while cycle tracking is on for a natural cycle.
    private func cycleLutealShifts(days: [String]) async -> [String: Double] {
        guard CycleLog.on, CycleLog.mode == .natural else { return [:] }
        let nights = repo.days.map {
            CycleTracking.Night(day: $0.day, tempDev: $0.skinTempDevC, rhr: $0.restingHr.map(Double.init), hrv: $0.avgHrv)
        }
        return CycleTracking.lutealShifts(for: days, nights: nights, periods: await repo.cyclePeriods(),
                                          typicalCycle: CycleLog.cycleLength, typicalPeriod: CycleLog.periodLength)
    }

    /// Resolve conservative legacy snapshots before the computed-window upsert can replace them. The date
    /// loop reuses the scorer's own day/window arithmetic instead of parsing calendar dates, keeping both
    /// DST behaviour and today's shortened forward window identical to the scoring read.
    private static func legacyScoreSnapshots(
        store: WhoopStore, computedId: String, from: String, to: String,
        fresh: [DailyMetric], ownerByDay: [String: String],
        nowLocalMidnight: Int, now: Int, offsetSec: Int, maxDays: Int,
        strictCanonicalAlias: Bool
    ) async -> [String: LegacyScoreSnapshot] {
        let existing = (try? await store.dailyMetrics(deviceId: computedId, from: from, to: to)) ?? []
        let existingByDay = Dictionary(existing.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
        var snapshots: [String: LegacyScoreSnapshot] = [:]
        for day in fresh {
            guard day.avgHrv == nil, let old = existingByDay[day.day], let oldHrv = old.avgHrv,
                  let owner = ownerByDay[day.day] else { continue }
            var dayStart: Int?
            for offset in 0..<maxDays {
                let candidate = nowLocalMidnight - offset * 86_400
                if AnalyticsEngine.dayString(candidate, offsetSec: offsetSec) == day.day {
                    dayStart = candidate
                    break
                }
            }
            guard let dayStart else { continue }
            let readFrom = dayStart - StreamReadCap.lookbackSeconds
            let readTo = sleepReadWindowEnd(dayStart: dayStart, nowLocalMidnight: nowLocalMidnight, now: now)
            let alias = strictCanonicalAlias && owner == Repository.whoopSource
            guard (try? await store.legacyWhoop5RRWithheld(
                deviceId: owner, from: readFrom, to: readTo,
                unlabelledAliasOfWhoop5: alias)) == true else { continue }
            snapshots[day.day] = LegacyScoreSnapshot(
                avgHrv: oldHrv, recovery: old.recovery,
                respRateBpm: old.respRateBpm, avgSdnn: old.avgSdnn,
                recoverySource: try? await store.scoreInputSource(
                    deviceId: computedId, day: day.day, key: "recovery"))
        }
        return snapshots
    }

    /// Re-score ONLY the recovery composite for a day against a (re-seeded) baseline. Every other field
    /// in `daily` is baseline-independent and already final from pass 1. Returns nil until the HRV
    /// baseline is usable (RecoveryScorer gates on `hrvBaseline.usable`, i.e. ≥ minNightsSeed valid
    /// nights) , so the honest null-until-4-nights cold-start is free. Mirrors AnalyticsEngine's own
    /// recovery call + Android IntelligenceEngine.recomputeRecovery. (#78)
    private static func recomputeRecovery(_ daily: DailyMetric, _ baselines: AnalyticsEngine.ProfileBaselines,
                                          lutealShiftC: Double? = nil) -> Double? {
        guard let hrvVal = daily.avgHrv, let rhrVal = daily.restingHr, let hrvBase = baselines.hrv else { return nil }
        // Charge enrichment: feed the Rest COMPOSITE (÷100) as the sleep-quality term instead of raw
        // efficiency, and fold in the night's skin-temp deviation. Both come from the persisted daily
        // fields (the raw streams are gone in pass 2). (Charge/Effort/Rest scoring redesign.)
        let restQuality = AnalyticsEngine.Rest.shownComposite(daily: daily).map { $0 / 100.0 } ?? daily.efficiency
        return RecoveryScorer.recovery(hrv: hrvVal, rhr: Double(rhrVal), resp: daily.respRateBpm,
                                       hrvBaseline: hrvBase, rhrBaseline: baselines.restingHR,
                                       respBaseline: baselines.resp, sleepPerf: restQuality,
                                       skinTempDev: CycleTracking.recoveryTempDev(daily.skinTempDevC, lutealShift: lutealShiftC))
    }

    /// The ordered "what shaped it" Charge driver list for one day (SHARED CONTRACT). Pure: it feeds the
    /// SAME inputs `recomputeRecovery` reads (the SAME `restQuality` derivation) into
    /// `RecoveryScorer.chargeDrivers`, whose per-term deltas come from `RecoveryScorer.recovery` verbatim, so
    /// the rows can never diverge from the Charge number written for the day. Empty when a hard input
    /// (HRV / RHR / HRV-baseline) is missing or the baseline isn't usable yet, mirroring `recomputeRecovery`'s
    /// own early-nil so a cold-start night shows the calibrating state rather than fabricated rows.
    private func recomputeChargeDrivers(_ daily: DailyMetric,
                                        _ baselines: AnalyticsEngine.ProfileBaselines,
                                        lutealShiftC: Double? = nil) -> [ChargeDriver] {
        guard let hrvVal = daily.avgHrv, let rhrVal = daily.restingHr, let hrvBase = baselines.hrv else {
            return []
        }
        let restQuality = AnalyticsEngine.Rest.shownComposite(daily: daily).map { $0 / 100.0 } ?? daily.efficiency
        return RecoveryScorer.chargeDrivers(hrv: hrvVal, rhr: Double(rhrVal), resp: daily.respRateBpm,
                                            hrvBaseline: hrvBase, rhrBaseline: baselines.restingHR,
                                            respBaseline: baselines.resp, sleepPerf: restQuality,
                                            skinTempDev: CycleTracking.recoveryTempDev(daily.skinTempDevC, lutealShift: lutealShiftC))
    }

    /// One day's watch-derived recovery output, keyed by day.
    struct WatchScoredDay: Equatable {
        let day: String
        let recovery: Double?
        let confidence: ScoreConfidence
    }

    /// Compute Apple-Watch recovery (Charge) for the apple-health days that lack a strap recovery.
    ///
    /// The Apple Watch gives DAILY aggregates (an SDNN HRV reading + a resting HR), not a WHOOP-density raw
    /// stream, so the normal `analyzeRecent` raw-HR path (`hr.count >= 200`) never scores these days and the
    /// import leaves `recovery: nil`. This fills that one gap: for each apple-health day it folds the TRAILING
    /// SDNN + RHR history (every earlier apple-health day's `avgHrv` / `restingHr`) into the cross-lane
    /// `WatchRecovery` engine, which mirrors our Charge recovery shape but reads Apple's daily values. It stays
    /// nil + `.calibrating` until there are enough usable nights of HRV baseline, so we never fabricate a number.
    ///
    /// `strapRecoveryDays` are the days a strap (WHOOP / computed) already scored a recovery , those are SKIPPED
    /// so the strap keeps winning (matching the source precedence; we never overwrite a strap recovery with a
    /// lower-density watch one). Pure (no store) so it's unit-tested directly and is the SAME logic
    /// `analyzeRecent` ships. `appleRows` must be chronological (oldest first).
    nonisolated static func watchRecoveries(appleRows: [DailyMetric],
                                strapRecoveryDays: Set<String> = [],
                                allTerms: Bool = false) -> [WatchScoredDay] {
        let rows = appleRows.sorted { $0.day < $1.day }
        var out: [WatchScoredDay] = []
        for (i, row) in rows.enumerated() where !strapRecoveryDays.contains(row.day) {
            // Trailing baseline history = every earlier apple-health day with a usable value. Today is the
            // current row; the baseline is built from the days BEFORE it so it can't see its own value.
            let prior = rows[..<i]
            let sdnnHistory = prior.compactMap { $0.avgHrv }
            let rhrHistory = prior.compactMap { $0.restingHr.map(Double.init) }
            // `allTerms` (a wearable's nights, 27 Nov 2026): the strap's other terms too, from the same inputs the
            // strap's Charge reads (`recomputeRecovery`): breathing, the night's Rest ÷ 100 (else its efficiency)
            // and the skin-temperature deviation.
            let res = allTerms
                ? WatchRecovery.compute(todaySDNN: row.avgHrv, todayRHR: row.restingHr,
                                        sdnnHistory: sdnnHistory, rhrHistory: rhrHistory,
                                        todayResp: row.respRateBpm, respHistory: prior.compactMap { $0.respRateBpm },
                                        sleepPerf: AnalyticsEngine.Rest.shownComposite(daily: row).map { $0 / 100 }
                                            ?? row.efficiency,
                                        skinTempDev: row.skinTempDevC)
                : WatchRecovery.compute(todaySDNN: row.avgHrv,
                                        todayRHR: row.restingHr,
                                        sdnnHistory: sdnnHistory,
                                        rhrHistory: rhrHistory)
            out.append(WatchScoredDay(day: row.day, recovery: res.recovery, confidence: res.confidence))
        }
        return out
    }

    /// Override a day's detected sleep aggregates with the user's hand-corrected window when one of the
    /// night's blocks was edited. Substitutes each edited block (matched by its stable startTs) for its
    /// detected twin and recomputes totalSleep / efficiency / stage minutes from the reshaped stages, so
    /// the Rest composite and recovery score the corrected sleep , not the auto-detected window. No edit
    /// touching the night → the detected daily is returned unchanged. (#318)
    /// #299: the edited / hand-logged sleep rows that belong to `day` — the ones whose edits may be folded
    /// into THAT day's sleep total. An edit belongs to the day its night ENDS on (`dayString(endTs)`),
    /// matching AnalyticsEngine's end-day session bucket; `endTs` is stable under a bedtime edit (only the
    /// onset moves). Scoping this per day is the fix: the edit set was built window-wide and
    /// `sleepEditedDaily` folds any row that isn't a twin of a day's detected sessions in as a "manual"
    /// block, so one edit / nap leaked its total onto EVERY night. Byte-identical twin of Android
    /// `IntelligenceEngine.editedRowsForDay`.
    static func editedRowsForDay(_ editedRows: [CachedSleepSession], day: String,
                                 tzOffsetSeconds: Int) -> [CachedSleepSession] {
        editedRows.filter { AnalyticsEngine.dayString($0.endTs, offsetSec: tzOffsetSeconds) == day }
    }

    private func sleepEditedDaily(_ daily: DailyMetric, detected: [CachedSleepSession],
                                 editsByStart: [Int: CachedSleepSession],
                                 habitualMidsleepSec: Int?) -> DailyMetric {
        guard !editsByStart.isEmpty else { return daily }
        let detectedTuples = detected.map { (startTs: $0.startTs, stagesJSON: $0.stagesJSON) }
        let editedStages = editsByStart.mapValues { $0.stagesJSON }
        // A hand-logged nap is a userEdited row with NO detected twin , it would never be
        // visited by the substitution pass, so its minutes were dropped from the day's Rest
        // total. Pass those twinless rows through the union channel so they fold in. (#518/#508)
        let detectedStarts = Set(detected.map { $0.startTs })
        let manualTuples = editsByStart
            .filter { !detectedStarts.contains($0.key) }
            .map { (startTs: $0.key, stagesJSON: $0.value.stagesJSON) }
        // #525/#547: supply each block's EFFECTIVE onset (audit finding C / #8) keyed by its stable
        // detected startTs, plus the device tz offset + learned habitual midsleep, so the edited recompute
        // picks the SAME MAIN NIGHT the Sleep tab shows. The onset must be the user-CORRECTED bedtime
        // (`startTsAdjusted ?? startTs`) when a block was edited, NOT the immutable detected start , a
        // bedtime edit crossing the overnight boundary would otherwise let the seam and the Sleep tab pick
        // different blocks. For a detected block the effective onset is its edited twin's effectiveStartTs
        // (an edit moves the onset) when edited, else the detected block's own effectiveStartTs; for a
        // twinless manual block it's that row's effectiveStartTs. Without these the seam falls back to the
        // legacy SUM and an overnight+nap day would re-include the nap in the headline total.
        var onsetByStart: [Int: Int] = [:]
        for d in detected {
            onsetByStart[d.startTs] = editsByStart[d.startTs]?.effectiveStartTs ?? d.effectiveStartTs
        }
        for (start, edit) in editsByStart where !detectedStarts.contains(start) {
            onsetByStart[start] = edit.effectiveStartTs
        }
        guard let r = SleepStageTotals.dailyAggregateHonoringEdits(detected: detectedTuples,
                                                                   edited: editedStages,
                                                                   manual: manualTuples,
                                                                   onsetByStart: onsetByStart,
                                                                   offsetSec: TimeZone.current.secondsFromGMT(),
                                                                   habitualMidsleepSec: habitualMidsleepSec),
              r.editApplied else { return daily }
        let agg = r.sleep
        return daily.with(totalSleepMin: agg.totalSleepMin, efficiency: agg.efficiency,
                          deepMin: agg.deepMin, remMin: agg.remMin, lightMin: agg.lightMin)
    }

    /// Re-derive the skin-temperature deviation (°C) for a night against the freshly-seeded personal
    /// baseline, mirroring the avgHrv→recovery re-score. Nil when the night had no wear-gated mean or
    /// the skin-temp baseline isn't usable yet (< minNightsSeed) , honest cold-start. Rounded to 2 dp
    /// to match the imported/demo precision. APPROXIMATE.
    private static func recomputeSkinTempDev(_ nightly: Double?, _ base: BaselineState?) -> Double? {
        guard let v = nightly, let b = base, b.usable else { return nil }
        return (Baselines.deviation(v, state: b).delta * 100.0).rounded() / 100.0
    }

    /// The user's habitual midsleep (local time-of-day seconds), or nil under `habitualMinDays` of
    /// history (cold-start). Reads the stored sleep sessions (imported + computed) over the window, makes
    /// one `HistoryBlock` per session , start/end are the EFFECTIVE (edited) bounds so a corrected bedtime
    /// is learned, dayKey is the LOCAL calendar day of the midpoint , and defers to
    /// `SleepStageTotals.habitualMidsleepSec`, which keeps the longest block per day (naps drop out). The
    /// imported + computed sets can overlap; both are unioned and the learner de-dupes per day by length.
    /// (#547) Mirrors the Android `computeHabitualSleep`.
    /// CONSUME (#531 / H8): the prior pass's persisted v18 BAND sleep_state for sessions overlapping
    /// `[from, to]`, expanded to timestamped `(ts, state)` samples on the 30 s epoch grid, for the H7
    /// morning-stillness guard's re-onset confirmation. Reads the computed sessions in the window, then each
    /// one's persisted per-epoch sleep_state (NULL when never banded , first pass / imported night), and maps
    /// epoch `i` to `startTs + i*30`. Empty when nothing is banded yet, so the guard simply falls back to the
    /// HR bar. Honest: only real banded states are surfaced, never a fabricated reading. The grid here mirrors
    /// `SleepStager`'s 30 s epoch grid, so an epoch's timestamp lands inside the candidate run it scores.
    /// `nonisolated static` (FIX 1): touches only the `store` actor + value params, so the off-main scan
    /// loop calls it without hopping back to the main actor each iteration. Logic identical.
    nonisolated static func bandSleepStateSamples(computedId: String, from: Int, to: Int,
                                                  store: WhoopStore) async -> [(ts: Int, state: Int)] {
        let epochS = 30
        // #899: collapse overlapping timebase-shifted duplicates BEFORE consuming band state. A stale
        // re-banked copy of the night would otherwise feed "asleep" epochs at the OLD times into the H7
        // re-onset guard, letting the stale block keep confirming itself. Read-side only (no bank-recency
        // witness here); the store itself is healed post-upsert in analyzeRecent.
        let sessions = SleepSessionDedup.dedupe(
            (try? await store.sleepSessions(deviceId: computedId, from: from, to: to,
                                            limit: 4000)) ?? []).kept
        // One range read of the window's banked band state, keyed by startTs, instead of a single-row SELECT
        // per kept session. We still expand ONLY the kept (deduped) sessions, in order, so the output is
        // identical to the old per-session loop — just without the N round-trips.
        let stateByStart = (try? await store.sessionSleepStates(deviceId: computedId,
                                                                from: from, to: to)) ?? [:]
        var samples: [(ts: Int, state: Int)] = []
        for s in sessions {
            guard let states = stateByStart[s.startTs], !states.isEmpty else { continue }
            for (i, st) in states.enumerated() {
                samples.append((ts: s.startTs + i * epochS, state: st))
            }
        }
        return samples
    }

    /// Habitual midsleep (local seconds) AND the trailing per-night sleep DURATIONS (hours,
    /// chronological) from the stored sessions over the window — the longest block per LOCAL day, so
    /// naps drop out. One read serves both the main-night midsleep learner (#547) and the personal
    /// sleep-need + regularity that thread into `analyzeDay` (Wave 0 · SL1/T1). The midsleep result is
    /// byte-identical to before; the nightly-hours output is the Swift-side extension.
    ///
    /// Only sessions that ended before `finishedBefore` (the pass's local midnight) are learned from. Tonight's
    /// session is re-banked by every sync while it is still growing, and each time it moved the learned
    /// consistency and midsleep, so every pass through a morning found the day-cache signature changed and
    /// re-scored all 21 nights from scratch. On a backgrounded phone that turned a seconds-long pass into
    /// hours (a field log: 8 813 s and 2 345 s, back to back). A night still being slept is not a habit yet;
    /// it joins the history the day after, once, when the window rolls anyway.
    ///
    /// Internal rather than private only so a test can drive the `finishedBefore` cutoff directly.
    /// `nightsLookbackDays` also reads that many days before `windowStart`, for `nights` only (each night's own
    /// sleep need is learned from the nights before it); the midsleep, `nightlyHours` and `sessions` read the
    /// window alone, exactly as without it.
    static func computeHabitualSleep(
        store: WhoopStore, importedId: String, computedId: String,
        windowStart: Int, windowEnd: Int, finishedBefore: Int, offsetSec: Int, nightsLookbackDays: Int = 0
    ) async -> (midsleepSec: Int?, nightlyHours: [Double], sessions: [(start: Int, end: Int)],
                nights: [(day: String, hours: Double)]) {
        let readStart = windowStart - max(0, nightsLookbackDays) * 86_400
        let importedAll = (try? await store.sleepSessions(deviceId: importedId, from: readStart,
                                                          to: windowEnd, limit: 8000)) ?? []
        let computedAll = (try? await store.sleepSessions(deviceId: computedId, from: readStart,
                                                          to: windowEnd, limit: 8000)) ?? []
        let nights = Self.longestNights(SleepSessionDedup.dedupe(importedAll + computedAll).kept
            .filter { $0.endTs < finishedBefore }, offsetSec: offsetSec)
        let imported = importedAll.filter { $0.startTs >= windowStart }
        let computed = computedAll.filter { $0.startTs >= windowStart }
        // #899: collapse overlapping timebase-shifted duplicates BEFORE the learner sees the history.
        // A stale re-banked copy of a night lands on a DIFFERENT day key, so the per-day longest-block
        // de-dup below never caught it and the learned midsleep drifted toward the stale timing, which
        // then steered the main-night pick (day assignment) to the stale block. The same collapse also
        // covers an imported night and its computed twin (the longest capture wins, exactly what the
        // per-day length rule chose anyway).
        let merged = SleepSessionDedup.dedupe(imported + computed).kept.filter { $0.endTs < finishedBefore }
        // Longest block per LOCAL day (naps drop out), chosen by in-bed SPAN — reused for BOTH the
        // midsleep learner and the per-night durations (Wave 0 · SL1/T1), so the two can never read a
        // different history. For the DURATIONS we keep TST (span × efficiency), NOT the in-bed span:
        // the need/regularity estimate must be in the same asleep-time units as the `tstSeconds` Rest
        // scores against, or need reads systematically high (validated on real data — an in-bed span
        // over-counts ~0.85 h vs TST). Efficiency is 0..1 (post the v26 unit-heal); a rare nil main
        // night falls back to a typical 0.9.
        var longestByDay: [String: (span: Int, tstHours: Double)] = [:]
        let blocks = merged.compactMap { s -> SleepStageTotals.HistoryBlock? in
            let start = s.effectiveStartTs, end = s.endTs
            guard end > start else { return nil }
            let mid = start + (end - start) / 2
            let dayKey = AnalyticsEngine.dayString(mid, offsetSec: offsetSec)
            let span = end - start
            if span > (longestByDay[dayKey]?.span ?? 0) {
                let eff = s.efficiency.flatMap { (0.0 < $0 && $0 <= 1.0) ? $0 : nil } ?? 0.9
                longestByDay[dayKey] = (span, Double(span) / 3600.0 * eff)
            }
            return SleepStageTotals.HistoryBlock(start: start, end: end, dayKey: dayKey)
        }
        let midsleep = SleepStageTotals.habitualMidsleepSec(blocks, offsetSec: offsetSec)
        // Chronological (day-key string sort == date order) so a recent-window suffix is well-defined.
        let nightlyHours = longestByDay.keys.sorted().compactMap { longestByDay[$0]?.tstHours }
        return (midsleep, nightlyHours, blocks.map { (start: $0.start, end: $0.end) }, nights)
    }

    /// The longest block of each local day as asleep hours, oldest first: the same rule as `nightlyHours`.
    nonisolated static func longestNights(_ sessions: [CachedSleepSession], offsetSec: Int) -> [(day: String, hours: Double)] {
        var longest: [String: (span: Int, hours: Double)] = [:]
        for s in sessions {
            let start = s.effectiveStartTs, end = s.endTs
            guard end > start else { continue }
            let day = AnalyticsEngine.dayString(start + (end - start) / 2, offsetSec: offsetSec)
            if end - start > (longest[day]?.span ?? 0) {
                let eff = s.efficiency.flatMap { (0.0 < $0 && $0 <= 1.0) ? $0 : nil } ?? 0.9
                longest[day] = (end - start, Double(end - start) / 3600.0 * eff)
            }
        }
        return longest.keys.sorted().compactMap { day in longest[day].map { (day: day, hours: $0.hours) } }
    }

    /// Each scored night's base sleep need, learned from the nights of the 90 days before it (none after it), so a
    /// stored Rest does not move when later nights arrive. Empty when the wearer set their need by hand.
    nonisolated static func baseNeedMinutesByDay(days: [String], nights: [(day: String, hours: Double)], age: Int?,
                                     manualMinutes: Double?) -> [String: Double] {
        guard manualMinutes == nil else { return [:] }
        var out: [String: Double] = [:]
        for day in days {
            guard let from = ChargeBaselines.dayKey(day, plus: -90) else { continue }
            let before = nights.filter { $0.day >= from && $0.day < day }.map(\.hours)
            out[day] = AnalyticsEngine.Rest.personalizedNeedHours(nightlyHours: before, age: age) * 60
        }
        return out
    }

    /// Detected sleep less what the wearer corrected (the edited row stands in for it) or removed.
    nonisolated static func keptSleep(_ detected: [CachedSleepSession], edited: [CachedSleepSession],
                                      dismissed: [(start: Int, end: Int)]) -> [CachedSleepSession] {
        detected.filter { s in
            !edited.contains { s.startTs < $0.endTs && $0.effectiveStartTs < s.endTs }   // time-overlap test
                && !DismissedSleepSpans.isSuppressed(sessionStart: s.startTs, sessionEnd: s.endTs, windows: dismissed)
        }
    }

    /// The coming night's need, from the same rows, base and adjustments the scored nights read, so the bedtime
    /// plan asks for the need the night will be scored against: today's Effort so far, today's naps and the debt
    /// carried from the nights before it. With a need set by hand that need is the base, as for a scored night.
    nonisolated static func plannedNight(series: [(day: String, totalSleepMin: Double?)],
                                         adjustMinByDay: [String: Double], baseMinutes: Double,
                                         nights: [(day: String, hours: Double)], age: Int?, manualMinutes: Double?,
                                         cycle: NoopCycleDay.Nights, now: Date) -> AnalyticsEngine.Rest.PlannedNight? {
        guard let day = cycle.comingNight(after: series, now: now) else { return nil }
        let base = baseNeedMinutesByDay(days: [day], nights: nights, age: age, manualMinutes: manualMinutes)[day]
            ?? baseMinutes
        return .init(day: day, needMinutes: SleepNeed.plannedNightNeedMinutes(
            night: day, series: series, baseMinutes: base, adjustMinByDay: adjustMinByDay))
    }

    /// Floor a unix-seconds timestamp to 00:00:00 of its UTC calendar day. Mirrors the Android
    /// IntelligenceEngine.midnightUtc; the floorMod form is correct for any sign.
    nonisolated static func midnightUtc(_ ts: Int) -> Int { ts - floorMod(ts, 86_400) }

    /// Floor a unix-seconds timestamp to 00:00:00 of its LOCAL calendar day (#277). `offsetSec` is
    /// seconds EAST of UTC. Shift into local time, floor to the local day, shift back:
    /// `ts - floorMod(ts + offsetSec, 86400)`. floorMod keeps the floor correct for negative offsets
    /// and negative timestamps. `offsetSec == 0` reduces exactly to `midnightUtc`. Mirrors the
    /// Android IntelligenceEngine.midnightLocal byte-for-byte.
    nonisolated static func midnightLocal(_ ts: Int, offsetSec: Int) -> Int {
        ts - floorMod(ts + offsetSec, 86_400)
    }

    /// The local midnight and UTC offset of the day `daysBefore` days before today. The offset is the one
    /// in force at that day's noon, so a day across a daylight-saving change starts at its own midnight.
    nonisolated static func localDay(daysBefore: Int, nowLocalMidnight: Int, nowOffset: Int,
                                     offsetAt: (Int) -> Int = IntelligenceEngine.deviceOffset(at:)) -> (start: Int, offsetSec: Int) {
        let naive = nowLocalMidnight - daysBefore * 86_400
        let dayOffset = offsetAt(naive + 43_200)
        return (naive - (dayOffset - nowOffset), dayOffset)
    }

    nonisolated static func deviceOffset(at ts: Int) -> Int {
        TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: Double(ts)))
    }

    /// The UTC offset in force at noon of a `yyyy-MM-dd` day; today's offset for an unparseable key.
    /// A day's Effort from a wearable's heart rate stored under `deviceId` (a Fitbit's) and the wearer's own
    /// `workouts` that day, with the same recipe and inputs as a strap day (`DayStrainScorer.wearableDay`), and the
    /// seconds that heart rate covers (`Calories.wornSeconds`). nil when that day has no readings.
    nonisolated static func importedDayEffort(store: WhoopStore, deviceId: String, day: String,
                                              restingHr: Int?, maxHR: Double, workouts: [WorkoutRow], sex: String,
                                              method: StrainScorer.Method) async -> (effort: Double?, wornSeconds: Double)? {
        let offset = utcOffset(forDayKey: day)
        let parts = day.split(separator: "-").compactMap { Int($0) }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        guard parts.count == 3,
              let midnight = utc.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else {
            return nil
        }
        let start = Int(midnight.timeIntervalSince1970) - offset
        let end = start + 86_400
        guard let hr = try? await store.hrSamples(deviceId: deviceId, from: start, to: end - 1, limit: 200_000),
              !hr.isEmpty else { return nil }
        let effort = DayStrainScorer.wearableDay(
            hr, maxHR: maxHR, restingHR: restingHr.map(Double.init),
            workouts: ownWorkoutStrains(day: day, workouts: workouts, tzOffsetSeconds: offset),
            method: method, sex: sex, day: day, endTimestamp: Double(end))
        return (effort, Calories.wornSeconds(hr))
    }

    nonisolated static func utcOffset(forDayKey day: String,
                                      offsetAt: (Int) -> Int = IntelligenceEngine.deviceOffset(at:)) -> Int {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        guard parts.count == 3,
              let start = utc.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else {
            return offsetAt(Int(Date().timeIntervalSince1970))
        }
        return offsetAt(Int(start.timeIntervalSince1970) + 43_200)
    }

    /// Euclidean modulo (result has the sign of the divisor) , matches Kotlin/Java Math.floorMod, so
    /// the LOCAL-midnight floor is identical across platforms for any sign of ts/offset. Swift's `%`
    /// is a remainder (sign of the dividend), which would mis-floor negative inputs.
    nonisolated private static func floorMod(_ a: Int, _ b: Int) -> Int {
        let r = a % b
        return (r != 0 && (r < 0) != (b < 0)) ? r + b : r
    }
}

// `internal`, not `private`: the two `with(...)` rebuilds below are the seams a new DailyMetric column
// is most easily dropped at (they respell every field by name), so StrandTests asserts them directly
// rather than through a copy that could drift. Nothing outside this module can see them either way.
extension DailyMetric {
    /// Rebuild with the exact legacy R-R-derived snapshot while keeping every other freshly-scored cell.
    func with(avgHrv hrv: Double, recovery r: Double?, respRateBpm resp: Double?,
              avgSdnn sdnn: Double?) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: totalSleepMin, efficiency: efficiency, deepMin: deepMin,
                    remMin: remMin, lightMin: lightMin, disturbances: disturbances, restingHr: restingHr,
                    avgHrv: hrv, recovery: r, strain: strain, exerciseCount: exerciseCount,
                    spo2Pct: spo2Pct, skinTempDevC: skinTempDevC, respRateBpm: resp,
                    steps: steps, activeKcalEst: activeKcalEst,
                    spo2Red: spo2Red, spo2Ir: spo2Ir, avgSdnn: sdnn, skinTempC: skinTempC,
                    sleepHrOnly: sleepHrOnly)
    }

    /// Rebuild the immutable DailyMetric with a substituted recovery + skin-temp deviation
    /// (the struct has no `copy()`). (#78)
    func with(recovery r: Double?, skinTempDevC sd: Double?, skinTempC sa: Double?) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: totalSleepMin, efficiency: efficiency, deepMin: deepMin,
                    remMin: remMin, lightMin: lightMin, disturbances: disturbances, restingHr: restingHr,
                    avgHrv: avgHrv, recovery: r, strain: strain, exerciseCount: exerciseCount,
                    spo2Pct: spo2Pct, skinTempDevC: sd, respRateBpm: respRateBpm,
                    steps: steps, activeKcalEst: activeKcalEst,
                    spo2Red: spo2Red, spo2Ir: spo2Ir, avgSdnn: avgSdnn, skinTempC: sa,
                    sleepHrOnly: sleepHrOnly)
    }

    func with(strain s: Double?) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: totalSleepMin, efficiency: efficiency, deepMin: deepMin,
                    remMin: remMin, lightMin: lightMin, disturbances: disturbances, restingHr: restingHr,
                    avgHrv: avgHrv, recovery: recovery, strain: s, exerciseCount: exerciseCount,
                    spo2Pct: spo2Pct, skinTempDevC: skinTempDevC, respRateBpm: respRateBpm,
                    steps: steps, activeKcalEst: activeKcalEst,
                    spo2Red: spo2Red, spo2Ir: spo2Ir, avgSdnn: avgSdnn, skinTempC: skinTempC,
                    sleepHrOnly: sleepHrOnly)
    }

    /// Rebuild with substituted sleep-derived fields (a user-corrected wake window), leaving every
    /// non-sleep field untouched. Used by `sleepEditedDaily` so Rest/recovery score the edited sleep. (#318)
    func with(totalSleepMin tsm: Double?, efficiency eff: Double?,
              deepMin dm: Double?, remMin rm: Double?, lightMin lm: Double?) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: tsm, efficiency: eff, deepMin: dm, remMin: rm, lightMin: lm,
                    disturbances: disturbances, restingHr: restingHr, avgHrv: avgHrv, recovery: recovery,
                    strain: strain, exerciseCount: exerciseCount, spo2Pct: spo2Pct,
                    skinTempDevC: skinTempDevC, respRateBpm: respRateBpm, steps: steps,
                    activeKcalEst: activeKcalEst, spo2Red: spo2Red, spo2Ir: spo2Ir, avgSdnn: avgSdnn,
                    skinTempC: skinTempC, sleepHrOnly: sleepHrOnly)
    }
}

extension IntelligenceEngine {
    /// Stored computed sessions this pass's detection has superseded: unedited, not re-detected, not
    /// overlapping a fresh session (the overlap heal owns those) or an edited/deleted window, and waking on
    /// a day this pass re-detected a session for, so a day whose raw streams are gone keeps its history.
    nonisolated static func supersededSleep(stored: [CachedSleepSession], fresh: [CachedSleepSession],
                                skipWindows: [(start: Int, end: Int)], tzOffset: Int) -> [CachedSleepSession] {
        let freshStarts = Set(fresh.map { $0.startTs })
        let freshDays = Set(fresh.map { AnalyticsEngine.dayString($0.endTs, offsetSec: tzOffset) })
        return stored.filter { s in
            !s.userEdited && !freshStarts.contains(s.startTs)
                && freshDays.contains(AnalyticsEngine.dayString(s.endTs, offsetSec: tzOffset))
                && !fresh.contains { $0.startTs < s.endTs && s.startTs < $0.endTs }
                && !skipWindows.contains { $0.start < s.endTs && s.startTs < $0.end }
        }
    }
}
