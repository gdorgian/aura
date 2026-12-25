import SwiftUI
import Foundation
import StrandDesign
import StrandAnalytics
import WhoopStore

// MARK: - Shared sleep model
//
// The value types and the pure derivation pipeline behind the Sleep tab. Extracted out of
// `SleepView` so the SAME model can be built by another host (e.g. the Today tab's hosted sleep
// card) without a `SleepView` instance. Nothing here reads view state: `SleepModel.build(_:)` is a
// pure function of its `SleepModelInputs`. The Sleep-tab renderers still live on `SleepView` and read
// the fields below; only the DATA-BUILDING moved here. Behaviour is byte-identical to the previous
// `SleepView.buildModel()` — see that call site's history for the per-line rationale.

struct Stages {
    var awake: Double
    var light: Double
    var deep: Double
    var rem: Double
    /// All stages (includes awake) — total time-in-bed minutes.
    var total: Double { awake + light + deep + rem }
    /// Asleep time = total minus awake.
    var asleep: Double { light + deep + rem }
}

struct Night {
    let session: CachedSleepSession
    let stages: Stages
    /// The REAL per-segment timeline for on-device computed nights (nil for imported nights,
    /// whose export carries totals only — those keep the synthetic reconstruction below). (#77)
    var realSegments: [SleepInterval]? = nil
    /// The actual stored block(s) this merged Night was built from. `session` above is a SYNTHETIC
    /// merge for display; an edit must target a real row, so it resolves it from here by identity
    /// rather than re-scanning by wake time. (#318)
    var sourceBlocks: [CachedSleepSession] = []

    /// Per-epoch MOTION for the MAIN-night GROUP, laid fragment-by-fragment in the SAME order `intervals`
    /// lays the group's stage timeline (#407). Empty when no group fragment has a persisted `motionJSON`
    /// (older rows) — the Sleep tab then shows an honest empty state instead of a fabricated zero trace.
    /// This is read off the already-resolved group, NOT a re-resolution of the night.
    var motionEpochs: [Double] = []

    /// The LEARNED habitual midsleep (local time-of-day seconds) the owning view loaded for the user — the
    /// SAME value the engine threaded into the daily total — so `editTarget` resolves the SAME main block
    /// the hero and the analytics rollup did, for a shift/late sleeper too. nil = cold-start band. (#547)
    var habitualMidsleepSec: Int? = nil

    /// The real stored block a sleep-time edit writes against — the day's MAIN block, resolved by the
    /// SAME shared selector (`SleepNightDecode.mainNightSession` → `SleepStageTotals.mainNightIndex`) the hero,
    /// the naps card, and `AnalyticsEngine.analyzeDay` use, so all of them and the edit affordance agree
    /// (no re-derived overnight gate). Passes the same learned habitual the hero used, so the edit target
    /// matches the hero block even for a shift/late sleeper. Its `startTs` is a genuine detected key, so
    /// `applySleepEdit` matches. nil when there's no underlying block (a synthetic stub) — the edit
    /// affordance is then hidden. (#318, #518, #547)
    var editTarget: CachedSleepSession? {
        SleepNightDecode.mainNightSession(sourceBlocks, habitualMidsleepSec: habitualMidsleepSec)
    }

    /// The wall-clock start of the night (for the Hypnogram's clock labels).
    var onsetDate: Date { Date(timeIntervalSince1970: TimeInterval(session.effectiveStartTs)) }

    var onsetText: String { Night.timeFmt.string(from: Date(timeIntervalSince1970: TimeInterval(session.effectiveStartTs))) }
    var wakeText: String { Night.timeFmt.string(from: Date(timeIntervalSince1970: TimeInterval(session.endTs))) }

    /// Date label that becomes a span when the night crosses midnight (onset on a different
    /// calendar day from wake) — e.g. "Fri 13 → Sat 14 Jun" — otherwise a single date. Lets an
    /// aggregated day that started the previous evening read honestly. (#170)
    var spanLabel: String {
        let onsetDay = Date(timeIntervalSince1970: TimeInterval(session.effectiveStartTs))
        let wakeDay  = Date(timeIntervalSince1970: TimeInterval(session.endTs))
        let cal = Calendar.current
        // A night that BEGINS after midnight has onset and wake on one calendar date, and naming it
        // by that date makes it repeat the date the row above already leads with: the carousel is
        // keyed by wake day, so the night before it woke on this same date. Name it by the evening it
        // belongs to instead, its wake day minus one, which is what the cross-midnight branch below
        // already leads with and what Android prints (#2199).
        //
        // `byAdding:` rather than subtracting 86_400 seconds: a DST day is 23 or 25 hours long and
        // the arithmetic form lands on the wrong calendar date.
        if cal.isDate(onsetDay, inSameDayAs: wakeDay) {
            let nightDay = cal.date(byAdding: .day, value: -1, to: wakeDay) ?? wakeDay
            return Night.dateFmt.string(from: nightDay)
        }
        return "\(Night.spanFmt.string(from: onsetDay)) → \(Night.dateFmt.string(from: wakeDay))"
    }

    // Clock for the Asleep/Woke row — the times people read at a glance. The "jmm" skeleton
    // follows the device's 12-/24-hour setting ("11:42 PM" or "23:42") instead of forcing one
    // on everyone, matching the HR-tooltip / workout times (#337).
    /// #1821: routed through `AppClock` so the Clock format setting reaches every night time on screen -
    /// this is the formatter behind the sleep card's ASLEEP/WOKE values in the report. It used the `jmm`
    /// template, whose `j` resolves the hour from the locale, which is how a reader's explicit 12-hour
    /// choice was being discarded. `AppClock` caches per resolved template, so this is no more expensive
    /// than the `static let` it replaces and it responds when the setting changes.
    private static var timeFmt: DateFormatter { AppClock.hourMinuteFormatter() }
    private static let dateFmt: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "EEE d MMM"; return f
    }()
    /// Onset side of a cross-midnight span — no month (the wake side carries it): "Fri 13".
    private static let spanFmt: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "EEE d"; return f
    }()
}

/// Memoized result of every expensive SleepView derivation. Built once per data change in
/// `SleepModel.build(_:)` and read by the subviews, so full passes over the day rows / sleep sessions
/// and the Night.intervals reconstruction no longer run on every render.
struct SleepModel {
    /// (latest, latestDay, typical mean, full history) per metric — mirrors SleepView's per-tile series.
    /// `latestDay` is the yyyy-MM-dd the `latest` value was carried from (nil when there is no latest
    /// value, or when the latest value IS today's). #1946: a carried prior-day value is stamped with its
    /// day so it is not passed off as tonight's read.
    typealias Metric = (latest: Double?, latestDay: String?, typical: Double?, series: [Double])

    /// #1946: the caption for a metric tile whose `latest` value was carried from a prior day.
    /// Returns nil when the value is NOT carried (today's own, or no value) so the caller falls through
    /// to the normal "vs typical" caption. When carried, returns "Carried · <date>" so a prior night's
    /// number is never passed off as tonight's read. Pure + unit-testable. Mirror EXACTLY in Kotlin.
    static func carriedMetricCaption(latestDay: String?, latest: Double?) -> String? {
        guard let latestDay, latest != nil else { return nil }
        return String(localized: "Carried · \(Self.shortDayLabel(latestDay))")
    }

    /// "12 Jul" for a "yyyy-MM-dd" key — the SAME format `TodayView.carriedCaption` uses for the
    /// recovery carry stamp, so a carried Rest on Today and a carried metric on Sleep read identically.
    static func shortDayLabel(_ key: String) -> String {
        guard let date = dayKeyParser.date(from: key) else { return key }
        return Self.shortDayFormatter.string(from: date)
    }

    private static let dayKeyParser: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        return f
    }()

    private static let shortDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = AppLanguage.activeLocale
        f.setLocalizedDateFormatFromTemplate("dMMM")
        return f
    }()

    let night: Night
    /// Stage intervals for the hypnogram — computed once (Night.intervals is a computed
    /// property; it was previously re-derived on each access during render).
    let intervals: [SleepInterval]
    /// True when `intervals` are the stager's persisted per-epoch segments (on-device
    /// APPROXIMATE staging), not the synthesized architecture.
    let isPersistedHypnogram: Bool
    /// True when `night` is the stage-less STUB for a newest day that failed to merge (#940: e.g.
    /// an impossible hand-edit staged all-awake). The hero then renders the honest no-stage-data
    /// header for it, exactly as the navigated ◀/▶ stub path does, while the tiles / ledger /
    /// trends (all full-history) stay up. It must NEVER blank the whole tab: every older night is
    /// still in the DB and the edit/delete affordance must stay reachable to fix the bad night.
    let isStubNight: Bool

    let performance: Metric
    let efficiency: Metric
    let consistency: Metric
    let hoursVsNeeded: Metric
    let restorative: Metric
    let respiratory: Metric
    let sleepDebt: Metric

    let typicalDeepMin: Double?
    let typicalRemMin: Double?
    let typicalLightMin: Double?

    let trendPoints: [TrendPoint]

    /// Recency-weighted sleep-debt estimate across the latest 14 usable nights, with
    /// raw per-night deltas for context. Computed once per data change.
    let sleepDebtLedger: SleepDebtLedger
}

// MARK: - Pure derivation pipeline
//
// Every static below is the pure form of a computed that previously lived on `SleepView` and read
// `self`/`repo`. They now take their inputs explicitly, so `build(_:)` and the Sleep-tab renderer/nav
// wrappers on `SleepView` share ONE source of truth for the math (no duplication). The stage-decode
// seams (`SleepNightDecode.decodeStages` / `decodeSegments` / `decodedAsleepMinutes`) and the shared
// main-night selectors (`SleepNightDecode.mainNightGroup`, `napSleepMinutes`, `stubDaySession`) stay on
// `SleepView` because they are reused by other screens/tests; these statics call them.
extension SleepModel {

    /// The browsable DAY list: every block grouped by the calendar day it ENDS on (matching the
    /// dashboard's per-night merge), newest day first, blocks within a day oldest→newest. Each day
    /// is ONE ◀/▶ stop. Mirrors the former `SleepView.navDays`. (#170)
    static func navDays(navSessions: [CachedSleepSession]) -> [[CachedSleepSession]] {
        let cal = Calendar.current
        func endDay(_ s: CachedSleepSession) -> Date {
            cal.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(s.endTs)))
        }
        let groups = Dictionary(grouping: navSessions, by: endDay)
        return groups.keys.sorted(by: >).map { key in
            (groups[key] ?? []).sorted { $0.effectiveStartTs < $1.effectiveStartTs }
        }
    }

    /// The night's DISPLAYED onset (bedtime): the first fragment that is NOT a spurious leading
    /// pre-onset awake stub, falling back to the earliest onset when the whole group is stub-like.
    /// Mirrors the former `SleepView.nightOnsetTs`. (#736, #259)
    static func nightOnsetTs(_ group: [CachedSleepSession]) -> Int {
        guard let first = group.first else { return 0 }
        let refAsleepMin = group.map {
            SleepNightDecode.decodedAsleepMinutes($0.stagesJSON, effectiveStartTs: $0.effectiveStartTs)
        }.max() ?? 0
        for frag in group {
            if !isPreOnsetAwakeStub(frag, refAsleepMin: refAsleepMin) { return frag.effectiveStartTs }
        }
        return first.effectiveStartTs
    }

    /// Fragment-level spurious-stub test, decoding the fragment's span + asleep minutes and delegating
    /// to the shared pure rule on `SleepView`. Mirrors the former `SleepNightDecode.isPreOnsetAwakeStub(_:)`. (#736)
    static func isPreOnsetAwakeStub(_ frag: CachedSleepSession, refAsleepMin: Double = 0) -> Bool {
        let spanMin = Double(frag.endTs - frag.effectiveStartTs) / 60.0
        let asleepMin = SleepNightDecode.decodedAsleepMinutes(frag.stagesJSON,
                                                       effectiveStartTs: frag.effectiveStartTs)
        return SleepNightDecode.isPreOnsetAwakeStub(spanMin: spanMin, asleepMin: asleepMin, refAsleepMin: refAsleepMin)
    }

    /// Build the hero `Night` for a day around its MAIN-night GROUP, bridged the way
    /// `AnalyticsEngine.analyzeDay` bridges it. Mirrors the former `SleepView.mergeDay`. Returns nil
    /// if the group decodes to no usable stages. (#170, #318, #518, #555, #561, #736, #364, #407)
    static func mergeDay(_ sessions: [CachedSleepSession],
                         habitualMidsleepSec: Int?,
                         motionByStart: [Int: [Double]]) -> Night? {
        let fullGroup = SleepNightDecode.mainNightGroup(sessions, habitualMidsleepSec: habitualMidsleepSec)
        guard let last = fullGroup.last else { return nil }
        let onset = nightOnsetTs(fullGroup), wake = last.endTs
        let group = fullGroup.drop { $0.effectiveStartTs < onset }
        var stages = Stages(awake: 0, light: 0, deep: 0, rem: 0)
        var segs: [SleepInterval] = []
        var motion: [Double] = []
        for frag in group {
            if let seg = SleepNightDecode.decodeSegments(frag.stagesJSON, sessionStart: frag.effectiveStartTs), seg.stages.total > 0 {
                stages.awake += seg.stages.awake; stages.light += seg.stages.light
                stages.deep  += seg.stages.deep;  stages.rem   += seg.stages.rem
                let shift = TimeInterval(frag.effectiveStartTs - onset)
                for iv in seg.intervals {
                    segs.append(SleepInterval(stage: iv.stage, start: iv.start + shift, end: iv.end + shift))
                }
            } else if let st = SleepNightDecode.decodeStages(frag.stagesJSON), st.total > 0 {
                stages.awake += st.awake; stages.light += st.light
                stages.deep  += st.deep;  stages.rem   += st.rem
            }
            if let m = motionByStart[frag.startTs] { motion.append(contentsOf: m) }
        }
        let orderedFrags = Array(group)
        for (prev, next) in zip(orderedFrags, orderedFrags.dropFirst()) {
            let gapStart = prev.endTs, gapEnd = next.effectiveStartTs
            guard gapEnd > gapStart else { continue }
            segs.append(SleepInterval(stage: .awake,
                                      start: TimeInterval(gapStart - onset),
                                      end: TimeInterval(gapEnd - onset)))
        }
        guard stages.asleep > 0 else { return nil }
        let eff = stages.total > 0 ? stages.asleep / stages.total : nil
        let synth = CachedSleepSession(startTs: onset, endTs: wake, efficiency: eff,
                                       restingHr: nil, avgHrv: nil, stagesJSON: nil, deviceId: last.deviceId)
        let realSegs = segs.count >= 2 ? segs.sorted { $0.start < $1.start } : nil
        return Night(session: synth, stages: stages, realSegments: realSegs, sourceBlocks: sessions,
                     motionEpochs: motion, habitualMidsleepSec: habitualMidsleepSec)
    }

    /// The merged Night for the DAY `offset` stops back from the most recent (0 = last night).
    /// Mirrors the former `SleepView.decodedNight(at:)`. (#160, #170)
    static func decodedNight(at offset: Int, navDays: [[CachedSleepSession]],
                             habitualMidsleepSec: Int?, motionByStart: [Int: [Double]]) -> Night? {
        guard offset >= 0, offset < navDays.count else { return nil }
        return mergeDay(navDays[offset], habitualMidsleepSec: habitualMidsleepSec, motionByStart: motionByStart)
    }

    /// Per-local-wake-day nap credit, derived from the same day grouping and main-night selector the
    /// hero/naps card use. Mirrors the former `SleepView.napSleepMinutesByDay`.
    /// A block the next day's night bridges into (the evening block of a night split across midnight,
    /// `SleepStageTotals.bridgedNightGroups`, the rule `analyzeDay` dates nights by) is that night's sleep, not
    /// this day's nap (review 20 Dec 2026).
    static func napSleepMinutesByDay(navDays: [[CachedSleepSession]], habitualMidsleepSec: Int?) -> [String: Double] {
        func day(_ ts: Int) -> String { Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(ts))) }
        let all = navDays.flatMap { $0 }
        var groupEnd: [Int: Int] = [:]   // startTs → end of its bridged group
        for g in SleepStageTotals.bridgedNightGroups(all.map { SleepStageTotals.NightBlock(start: $0.effectiveStartTs, end: $0.endTs) },
                                                     offsetSec: SleepNightDecode.tzOffsetSec) {
            let end = g.indices.map { all[$0].endTs }.max() ?? 0
            for i in g.indices { groupEnd[all[i].startTs] = end }
        }
        var result: [String: Double] = [:]
        for blocks in navDays {
            guard let endTs = blocks.first?.endTs else { continue }
            let key = day(endTs)
            let own = blocks.filter { day(groupEnd[$0.startTs] ?? $0.endTs) == key }
            let naps = SleepNightDecode.napSleepMinutesSplit(own, habitualMidsleepSec: habitualMidsleepSec)
            result[key, default: 0] += naps.after
            if naps.before > 0, let dayBefore = SleepNeed.dayBefore(key) { result[dayBefore, default: 0] += naps.before }
        }
        return result
    }

    // MARK: Typical / need

    static func mean(_ vals: [Double]) -> Double? {
        guard !vals.isEmpty else { return nil }
        return vals.reduce(0, +) / Double(vals.count)
    }

    /// The NORMATIVE per-user sleep need (minutes) the DEBT surfaces measure against — the
    /// population-anchored, age-floored, upper-quartile `personalizedNeedHours`, the SAME estimator
    /// Rest/Intelligence score against. Deliberately NOT the descriptive `sleepNeedMin` (mean total
    /// sleep): the mean drifts DOWN toward a chronic under-sleeper's own deficit and quietly erases
    /// their debt, whereas the upper-quartile floored at the ~8 h adult target only adjusts UP for
    /// genuine long sleepers. Age isn't plumbed to this screen (age: nil → adult target); wiring it
    /// would only raise it for under-18s. One need across every debt surface, agreeing with the engine.
    /// (#242; need-unification from #464 by @vishk23. The descriptive `sleepNeedMin` still drives the
    /// non-debt "hours vs needed" performance tile.)
    /// A need the wearer set by hand (`SleepNeedPrefs`) replaces the estimate.
    static func debtNeedMin(days: [DailyMetric]) -> Double {
        SleepNeedPrefs.resolve(estimatedMinutes: estimatedNeedMin(days: days))
    }

    /// Aura's own estimate of the need (minutes), whatever the wearer set by hand: what the sleep need picker offers.
    static func estimatedNeedMin(days: [DailyMetric]) -> Double {
        AnalyticsEngine.Rest.personalizedNeedHours(
            nightlyHours: days.compactMap { $0.totalSleepMin.map { $0 / 60.0 } },
            age: nil) * 60.0
    }

    /// The need the coming night is planned with (bedtime, the alarm row, the bedtime nudge), in whole minutes:
    /// the scoring pass's `plannedNight`, the need the ring will measure that night against. While the pass has
    /// planned no night, or planned one that is no longer the coming one, `baseMin` (the baseline `debtNeedMin`).
    static func planNeedMin(days: [DailyMetric], baseMin: Double, planned: AnalyticsEngine.Rest.PlannedNight?,
                            cycle: NoopCycleDay.Nights, now: Date = Date()) -> Double {
        let coming = cycle.comingNight(after: days.map { ($0.day, $0.totalSleepMin) }, now: now)
        if let planned, planned.day == coming { return planned.needMinutes.rounded() }
        return baseMin
    }

    /// TONIGHT'S sleep need (`SleepNeed.tonight`) — WHOOP's STRUCTURE on top of the #242 baseline:
    /// the normative `debtNeedMin` + a one-night add-on for YESTERDAY'S stored Effort + the debt
    /// ledger's still-owed balance − today's naps. Weights are trial-tunable; see `SleepNeed.swift`.
    ///
    /// `ledgerDebtBalanceMin` is the ledger's SIGNED balance (negative = debt, its own convention);
    /// `napMinutesNotInLedger` is today's naps, which lower the need of tonight, not of last night.
    /// Each night's need on top of the baseline: the day before's strain, less that day's naps.
    static func nightAdjustments(days: [DailyMetric], napSleepMinByDay: [String: Double]) -> [String: Double] {
        SleepNeed.nightAdjustments(
            strainByDay: days.reduce(into: [:]) { $0[$1.day] = $1.strain },
            napMinByDay: napSleepMinByDay)
    }

    // MARK: Per-tile series (latest, typical mean, sparkline history)

    /// Build a metric from a per-day transform, keeping only finite values.
    ///
    /// `latest` is STALENESS-BOUNDED (`Baselines.vitalCarryDays`): it is the newest value only while
    /// that value's own day is recent enough to still be presented as this night's reading, and nil
    /// otherwise. Without the bound `series.last` reached back arbitrarily far — a respiratory rate
    /// last written by a WHOOP CSV import on 30 Jul kept rendering as "Respiratory 15.6" in the Night
    /// detail card two weeks later, with no date anywhere beside it, and was read (by the project's own
    /// investigation) as a current measurement. `typical` and `series` are deliberately UNBOUNDED: they
    /// are explicitly historical — the trend line and the "vs typical" mean are supposed to span the
    /// whole history, and it is only the headline number that claims to be current.
    static func metric(days: [DailyMetric], now: Date = Date(),
                       _ transform: (DailyMetric) -> Double?) -> Metric {
        let points = days.compactMap { d -> (day: String, value: Double)? in
            guard let v = transform(d), v.isFinite else { return nil }
            return (d.day, v)
        }
        let series = points.map(\.value)
        // `BodyVitalSigns.logicalDayKey` rather than `Repository.logicalDayKey`: same 04:00 boundary,
        // but self-contained, so this stays pure and independent of the @MainActor Repository.
        let fresh = Baselines.freshestCarried(points, todayKey: BodyVitalSigns.logicalDayKey(now))
        // #1946: track the day the carried value came from so the tile can stamp it. nil when there is
        // no carried value, or when the carried value IS today's own (no stamp needed for today's read).
        let todayKey = BodyVitalSigns.logicalDayKey(now)
        let latestDay = (fresh != nil && fresh!.day != todayKey) ? fresh!.day : nil
        return (fresh?.value, latestDay, mean(series), series)
    }

    /// Sleep debt (minutes): imported `sleep_debt_min` remains export-verbatim. Otherwise use
    /// the same recency-weighted ledger as the card, including nap credit and its 14-night window.
    static func sleepDebtSeries(days: [DailyMetric], importedSleep: [String: ImportedSleepFigures],
                                napSleepMinByDay: [String: Double]) -> Metric {
        let need = debtNeedMin(days: days)   // #242: normative need, not the self-referential mean
        let credited = days.map { d in
            (day: d.day, totalSleepMin: SleepDebt.creditedSleepMin(mainSleepMin: d.totalSleepMin))
        }
        let importedDebt = importedSleep.compactMapValues(\.debtMin)
        let series = SleepDebt.debtSeries(
            series: credited,
            needHours: need / 60.0,
            importedDebtMin: importedDebt,
            adjustMinByDay: nightAdjustments(days: days, napSleepMinByDay: napSleepMinByDay)
        ).map(\.value)
        return (series.last, nil, mean(series), series)
    }

    // MARK: Trend points

    // MARK: Sleep-debt ledger

    /// The 14-night recency-weighted estimate from cached daily metrics. It measures against the
    /// normative `debtNeedMin` (the engine's `personalizedNeedHours`) — the SAME need and recurrence
    /// the local "Sleep Debt" tile uses — with each night's strain add-on and the naps before it. (#242)
    static func debtLedger(days: [DailyMetric], napSleepMinByDay: [String: Double]) -> SleepDebtLedger {
        SleepDebt.ledger(
            series: days.map { day in
                (day: day.day, totalSleepMin: SleepDebt.creditedSleepMin(mainSleepMin: day.totalSleepMin))
            },
            needHours: debtNeedMin(days: days) / 60.0,
            adjustMinByDay: nightAdjustments(days: days, napSleepMinByDay: napSleepMinByDay))
    }

    // MARK: - Build

}
