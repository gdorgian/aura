import Foundation
import StrandAnalytics

/// Process-level reuse of the resolved daytime-stress lens, keyed on the inputs that can change it.
///
/// The resolver folds the THIRTY DAYS BEFORE today, so its answer is fixed for the whole local day unless a
/// backfill lands rows inside that past window. Today's own heart rate, which arrives all day, is outside it
/// and cannot move the key. Without this memo every surface paid the full fold independently: Today's hosted
/// card, Stress detail on open, and each foreground pass, all reading up to thirty days of HR.
///
/// The drain it closes (#2535, reported on Android): with the lens on, Today showed 09:30 at 22:20 while
/// detail showed the current curve fifteen seconds after opening. Both are the same latency, and the card
/// holds its previous curve while a pass runs, so the morning's curve stayed on screen looking current.
///
/// `inFlight` is the half a plain memo misses, and on this platform it is also what makes the dedupe work at
/// all: a MainActor method that awaits is REENTRANT, so a second caller can arrive while the first is still
/// folding and would otherwise start its own. Sharing the task means the second awaits the first's answer.
///
/// In memory and per process, the same contract `AnalyzeRecentDayCache` keeps: never persisted, never across
/// the backup boundary, and a miss is byte-for-byte the full path. Nothing is banked from here, so there is
/// no data-loss surface.
///
/// ONE slot for the lens rather than a dictionary, deliberately: a missed lens costs only the fingerprints
/// once each day's aggregate is kept (`days`). Kotlin twin: `com.noop.ui.StressLensCache`.
@MainActor
final class StressLensCache {
    static let shared = StressLensCache()

    private var key: String?
    private var mode: DaytimeStress.ScoringMode?
    private var inFlight: (key: String, task: Task<DaytimeStress.ScoringMode, Never>)?
    /// Each past day's daytime aggregate, kept on disk under that day's own heart rate fingerprint. The lens
    /// above is still one slot, but Aura also resolves for days stepped back to on Today and on the Stress
    /// page, and each of those keys missed and read thirty days of raw heart rate again (2 Dec 2026, phone:
    /// 4.0 to 4.4 s a step). The spans of neighbouring days share 29 days, so with these kept a step reads
    /// one day, and a launch reads none.
    private let days = DayResultStore<StoredAggregate>(name: "stress-baseline", version: 1)
    struct StoredAggregate: Codable { var hr: Double?; var rmssd: Double? }
    typealias DayAggregate = (hr: Double?, rmssd: Double?)

    /// The lens each span resolved to, with the raw-change check it was resolved under (`Repository
    /// .rawChangeSeq`). While no row in the span changed after that check, its days need no fingerprint.
    private var settledSpans: [String: (seq: Int, mode: DaytimeStress.ScoringMode)] = [:]

    func settled(_ span: String) -> (seq: Int, mode: DaytimeStress.ScoringMode)? { settledSpans[span] }

    func settle(_ span: String, seq: Int, mode: DaytimeStress.ScoringMode) {
        if settledSpans.count >= 64 { settledSpans.removeAll() }
        settledSpans[span] = (seq, mode)
    }

    /// The aggregate kept for the day `key` while its `token` holds; otherwise read through `read` and kept.
    /// Nil is a day with no heart rate.
    func dayAggregate(_ key: String, token: String, read: () async -> DayAggregate?) async -> DayAggregate? {
        if let kept = days.entry(key), kept.token == token { return kept.value.map { ($0.hr, $0.rmssd) } }
        let value = await read()
        days.keep(key, token: token, value: value.map { StoredAggregate(hr: $0.hr, rmssd: $0.rmssd) })
        return value
    }

    /// The lens for `candidate`, folding through `fold` only if neither a stored answer nor an in-flight one
    /// already matches.
    func resolve(_ candidate: String,
                 fold: @escaping () async -> DaytimeStress.ScoringMode) async -> DaytimeStress.ScoringMode {
        if let mode, key == candidate { return mode }
        if let inFlight, inFlight.key == candidate { return await inFlight.task.value }
        let task = Task { @MainActor in await fold() }
        inFlight = (key: candidate, task: task)
        let resolved = await task.value
        if inFlight?.key == candidate { inFlight = nil }
        key = candidate
        mode = resolved
        return resolved
    }

    /// For tests, and for any future caller that needs to force the fold.
    func clear() {
        key = nil
        mode = nil
        inFlight = nil
        settledSpans = [:]
        days.removeAll()
    }
}

/// The one foreground-surface resolver for daytime-stress scoring.
///
/// Stress detail and Today's hosted Stress card both call this funnel. With the personal lens off it
/// returns immediately, preserving the historical day-relative path without trailing-history reads.
/// Background widget publishing deliberately does not opt in: a display preference must not turn an
/// unprompted periodic publisher into 30 days of raw reads.
enum DaytimeStressMode {
    static let baselineHistoryDays = 30

    @MainActor
    static func selected(repo: Repository, startOfToday: Date,
                         calendar: Calendar = .current,
                         personalBaseline: Bool) async -> DaytimeStress.ScoringMode {
        guard personalBaseline else { return .dayRelative }

        // No row of the span's days changed since it last resolved: its answer stands, with no read at all.
        // The span ENDS yesterday, so a live strap's rows never touch it.
        let withRR = DaytimeStress.daytimeRMSSDScoringEnabled
        let spanStart = Int(calendar.startOfDay(for: startOfToday).timeIntervalSince1970)
        let spanFirst = calendar.date(byAdding: .day, value: -baselineHistoryDays, to: startOfToday)
            .map { Int(calendar.startOfDay(for: $0).timeIntervalSince1970) } ?? spanStart - baselineHistoryDays * 86_400
        let span = "\(repo.deviceId)|\(spanStart)|\(TimeZone.current.identifier)|\(withRR)"
        let seq = await repo.rawChangeSeq()
        if let kept = StressLensCache.shared.settled(span),
           !repo.rawChanged(from: spanFirst - 3600, to: spanStart, since: kept.seq) { return kept.mode }

        // One fingerprint per past day, each asked of the database only when that day changed
        // (`Repository.keptFingerprint`), then the memo. The check number is taken before any row is read,
        // so rows landing in between can only cause a later re-read, never a stale answer.
        var windows: [(from: Int, to: Int, tz: Int, token: String)] = []
        windows.reserveCapacity(baselineHistoryDays)
        // Oldest -> newest so the EWMA fold replays history in order.
        for back in stride(from: baselineHistoryDays, through: 1, by: -1) {
            // Re-anchored, because a day-add preserves the TIME of day: in a zone whose clocks shift at
            // midnight, `startOfToday` on the transition date is 01:00 and every window walked back from
            // it runs 01:00 to 01:00, taking an hour of the next day and dropping its own first hour. A
            // sweep of two years in America/Santiago puts 60 of 21900 windows an hour out.
            guard let rawStart = calendar.date(byAdding: .day, value: -back, to: startOfToday) else { continue }
            let dayStart = calendar.startOfDay(for: rawStart)
            guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart)
                .map({ calendar.startOfDay(for: $0) }) else { continue }
            let from = Int(dayStart.timeIntervalSince1970)
            let to = Int(dayEnd.timeIntervalSince1970) - 1
            let dayTz = TimeZone.current.secondsFromGMT(for: dayStart)
            // The aggregate reads R-R only while the RMSSD term scores, so only then must R-R move it.
            let fingerprint = withRR ? await repo.dayStreamFingerprintUnion(from: from, to: to)
                : await repo.hrFingerprintUnion(from: from, to: to)
            windows.append((from, to, dayTz, "\(repo.deviceId)|\(to)|\(dayTz)|\(withRR)|\(fingerprint)"))
        }
        let cacheKey = "\(TimeZone.current.identifier)|" + windows.map { "\($0.from)|\($0.token)" }.joined(separator: ";")
        let mode = await StressLensCache.shared.resolve(cacheKey) {
            var aggregates: [(hr: Double?, rmssd: Double?)] = []
            aggregates.reserveCapacity(baselineHistoryDays)
            // Reduce each day immediately: the fold needs two Doubles per day, not 30 days of raw HR and
            // R-R retained together (#2107).
            for window in windows {
                let aggregate = await StressLensCache.shared.dayAggregate("\(window.from)", token: window.token) {
                    let dayHR = await repo.hrSamples(from: window.from, to: window.to, limit: 200_000)
                    guard !dayHR.isEmpty else { return nil }
                    // The live baseline scores HR only while the RMSSD term is disabled. Skip the
                    // 30 days of historical R-R reads; they cannot change the selected mode.
                    let dayRR = withRR ? await repo.rrIntervals(from: window.from, to: window.to, limit: 200_000) : []
                    return DaytimeStress.dayDaytimeAggregate(hr: dayHR, rr: dayRR, tzOffsetSeconds: window.tz)
                }
                if let aggregate { aggregates.append(aggregate) }
            }
            return DaytimeStress.scoringModeFromAggregates(aggregates)
        }
        if let seq { StressLensCache.shared.settle(span, seq: seq, mode: mode) }
        return mode
    }
}
