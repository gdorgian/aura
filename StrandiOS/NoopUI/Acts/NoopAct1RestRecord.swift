#if os(iOS)
import Foundation
import Observation
import StrandAnalytics
import StrandDesign
import WhoopStore

/// The Rest home screen's real-data model, for the production shell.
///
/// Built from the SAME pure pipeline the classic Sleep tab uses (`SleepModel.navDays`,
/// `SleepModel.decodedNight`, `SleepModel.debtNeedMin`), so the night, its stages and the need the
/// ring closes at are the numbers the rest of the app already reports. Nothing here is drawn from the
/// design's example person, and nothing is estimated to fill a gap:
///
/// - A day with no recorded night stays an empty slot in the seven-night strip.
/// - A night with no per-epoch timeline (an imported night carries totals only) gets its stage totals
///   and NO ring or hypnogram stage sequence. `Night.intervals` would synthesize "a plausible
///   architecture" for it; drawing that would present an invented order of stages as a measurement.
struct NoopRestRecord: Equatable {
    enum Phase: Equatable { case loading, empty, ready }

    /// Debt ranges the screen offers, in nights.

    struct StageMinutes: Equatable, Codable {
        let deep: Double
        let rem: Double
        let light: Double
        let awake: Double
        var asleep: Double { deep + rem + light }
    }

    struct Night: Equatable, Codable {
        let dayKey: String
        let weekdayLetter: String
        /// "Sat 12 Sep" — the header and row titles when this is not the latest night.
        let longDate: String
        /// "12 Sep".
        let shortDate: String
        let endDate: Date
        let asleepMin: Double
        /// "23:14 – 06:41", in the wearer's clock setting.
        let window: String
        let stages: StageMinutes
        /// Stage per equal slice of the night (0 awake · 1 light · 2 REM · 3 deep), only when a real
        /// timeline exists.
        let slices: [Int]?
        /// Four clock labels across the night for the hypnogram, only when a real timeline exists.
        let axis: [String]?
        /// The device the night came from when it is not the strap ("Fitbit Air"); nil for the strap's own.
        var source: String? = nil
        /// Every sleep of the day was read from heart rate alone, without movement: the page calls it an estimate.
        var hrOnly: Bool? = nil
        /// Every stage run at its true length, as fractions of `span`; only when a real timeline exists.
        var runs: [StageRun]? = nil
        /// The recorded timeline's first and last moment, which `runs` and `axis` are measured across.
        var span: ClosedRange<Date>? = nil
        /// The in-bed span and, inside it, when sleep began and when the final waking came. The edges are
        /// only known from a real timeline; without one they are nil and only the totals are shown.
        var bed: Bed? = nil
        /// The engine's 0–100 sleep score (`sleep_performance`: duration, efficiency, deep and REM,
        /// consistency) for the day this night ended on. Nil until the engine has scored it.
        var score: Double? = nil
        /// The stored block behind this night, for editing its times or deleting it.
        var edit: EditTarget? = nil

        /// "23:25 – 06:30": first sleep to final waking when the timeline shows them, else the in-bed window.
        var asleepWindow: String {
            guard let bed else { return window }
            let f = AppClock.hourMinuteFormatter()
            return "\(f.string(from: bed.fellAsleep)) \u{2013} \(f.string(from: bed.finalWake))"
        }
    }

    /// The real stored block a night is drawn from: its immutable detected key, the onset and wake the
    /// editor starts from, and the stages to reshape when the strap has no raw data for a new window.
    struct EditTarget: Equatable, Codable {
        let detectedStartTs: Int
        let bedTs: Int
        let wakeTs: Int
        let stagesJSON: String?
        let userEdited: Bool
    }

    struct StageRun: Equatable, Codable {
        /// 0 awake · 1 light · 2 REM · 3 deep.
        let stage: Int
        let from: Double
        let to: Double
    }

    /// In bed against asleep, the split the night is judged on. In-bed is the detected window (wrist
    /// settled to getting up); asleep is every minute not staged awake inside it.
    struct Bed: Equatable, Codable {
        let inBedMin: Double
        let asleepMin: Double
        let awakeMin: Double
        /// Before the first sleep, and after the final waking.
        let latencyMin: Double
        let afterWakeMin: Double
        let inBed: Date, fellAsleep: Date, finalWake: Date, outOfBed: Date
        var efficiency: Double { inBedMin > 0 ? asleepMin / inBedMin : 0 }
        /// Awake minutes between first sleep and final waking.
        var interruptionsMin: Double { max(0, awakeMin - latencyMin - afterWakeMin) }

        /// `segments` carry seconds from `start` (the night's onset), as `SleepModel` builds them.
        init?(segments: [SleepInterval], start: Date, end: Date) {
            let sleep = segments.filter { $0.stage != .awake }
            guard let first = sleep.map(\.start).min(), let last = sleep.map(\.end).max(),
                  end > start else { return nil }
            let total = end.timeIntervalSince(start) / 60
            let asleep = sleep.reduce(0) { $0 + ($1.end - $1.start) } / 60
            inBedMin = total
            asleepMin = asleep
            awakeMin = max(0, total - asleep)
            inBed = start
            outOfBed = end
            fellAsleep = start.addingTimeInterval(max(0, first))
            finalWake = min(end, start.addingTimeInterval(last))
            latencyMin = max(0, fellAsleep.timeIntervalSince(start) / 60)
            afterWakeMin = max(0, end.timeIntervalSince(finalWake) / 60)
        }
    }

    let phase: Phase
    /// Seven calendar days ending today, oldest → newest. Nil where no night was recorded.
    let slots: [Night?]
    /// The night of the day before `dayKey`, where the week has it.
    func before(_ dayKey: String) -> Night? {
        slots.firstIndex { $0?.dayKey == dayKey }.flatMap { $0 > 0 ? slots[$0 - 1] : nil }
    }
    /// The newest recorded night, however old; a nap on a shift (`NoopCycleDay.Nights.napDates`) is none until its
    /// day has begun. The hero shows it (with its date) when the last seven days hold none — an older night on
    /// record is not "no night recorded".
    let latest: Night?
    /// `latest` when it is the present day's night (`NoopCycleDay`, with its 40-hour cap); nil for an older one.
    /// Today and the Sleep page's day 0 show this, so an old night is never shown as today's.
    var current: Night?
    /// Nights before the seven-day strip, back to `olderDays`, by the day they ended on: a past day opened
    /// from Today or the calendar reads its night here.
    var older: [String: Night] = [:]
    static let olderDays = 90
    /// Each night's total need in minutes: the need its score and debt were measured against.
    var nightNeedMinByDay: [String: Double] = [:]
    /// The need one night was measured against. A night the scoring pass has not reached reads the baseline.
    func needMin(of night: Night) -> Double { nightNeedMinByDay[night.dayKey] ?? needMin }
    /// Asleep minutes in separate naps, by the day they fell on. They lower the following night's need.
    var napMinByDay: [String: Double] = [:]
    /// The normative per-wearer need `SleepDebt` measures against (`SleepModel.debtNeedMin`). One need
    /// for the ring, the seven-night dashes and the debt surfaces, so the screen never shows two.
    let needMin: Double
    /// The need the coming night is planned with (`SleepModel.planNeedMin`): bedtime, the alarm row and the
    /// bedtime tile count back from it, so the plan asks for the need the ring will measure the night against.
    var planNeedMin: Double = 0
    /// Nights behind the need estimate — the count the confidence chip reports.
    let needNights: Int
    struct DayMinutes: Equatable { var day: String; var minutes: Double }
    /// The running debt in minutes (positive = behind) per day with a usable night, oldest → newest,
    /// from `SleepDebt.debtSeries` — the same recurrence every debt surface reads.
    var debt: [DayMinutes] = []
    /// Each usable night's sleep against the need, in minutes (negative = short).
    var nightDeltas: [DayMinutes] = []
    /// Each day's stored Effort (0–100), for the need a night was measured against.
    var strainByDay: [String: Double] = [:]
    /// Time from getting into bed to first sleep. The current store has a detected sleep-session
    /// onset and sleep stages, but no verified in-bed start, so this stays nil. An awake segment at
    /// the start of a detected timeline is not evidence of when the wearer lay down.
    var latencyMin: Double?

    /// The design's full-confidence window for the need ("21 of 90 nights").
    static let needSolidNights = 90
    /// Slices in the ring and the hypnogram — the prototype's count, so bars keep the drawn width.
    static let sliceCount = 34

    static let loading = NoopRestRecord(phase: .loading, slots: Array(repeating: nil, count: 7),
                                        latest: nil, needMin: 0, needNights: 0)

    enum Confidence: Equatable { case calibrating, building, solid }

    /// Calibrating while the engine is still answering with the population default (fewer than
    /// `minNeedNights` nights); building until the design's 90-night window is full; solid after.
    var confidence: Confidence {
        if needNights < AnalyticsEngine.Rest.minNeedNights { return .calibrating }
        return needNights < Self.needSolidNights ? .building : .solid
    }

    var newestIndex: Int? { slots.lastIndex { $0 != nil } }

    /// Days the Sleep page's day 0 lags the calendar: while today holds no night, day 0 shows the week's
    /// newest night, this many days back. 0 when today has a night or the week holds none.
    var todayLag: Int {
        guard slots.last.map({ $0 == nil }) == true, current != nil, let newest = newestIndex else { return 0 }
        return slots.count - 1 - newest
    }

    // MARK: - Build

    static func build(days: [DailyMetric],
                      sessions: [CachedSleepSession],
                      habitualMidsleepSec: Int?,
                      importedDebtMin: [String: Double] = [:],
                      sleepScores: [String: Double] = [:],
                      keepsOlder: Bool = false,
                      pastDay: Bool = false,
                      now: Date = Date(),
                      calendar: Calendar = .current) -> NoopRestRecord {
        let dayGroups = SleepModel.navDays(navSessions: sessions)
        // The newest 40 days with sleep hold the newest night and the three weeks its usual wake is read from.
        let cycle = NoopCycleDay.Nights(dayGroups.prefix(40).flatMap { $0 }, seedWake: NoopCycleDay.scheduleWake)
        // A finished day shows its own sleep even when that was only a nap, and so does the present one once it has
        // begun (past the usual wake, or at midnight in 00:00 mode): a short night does not leave Today on yesterday.
        let present = cycle.day(for: now)
        var byDay: [String: Night] = [:]
        var latest: Night?
        let today = calendar.startOfDay(for: now)
        let windowStart = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        // Only the Sleep page reads older nights; the widget and Today's own record skip decoding them.
        let olderStart = keepsOlder ? calendar.date(byAdding: .day, value: -olderDays, to: today) ?? windowStart : windowStart
        var older: [String: Night] = [:]
        let hrOnlyDays = Set(days.filter { $0.sleepHrOnly == true }.map(\.day))
        for offset in dayGroups.indices {
            guard let night = SleepModel.decodedNight(at: offset, navDays: dayGroups,
                                                      habitualMidsleepSec: habitualMidsleepSec,
                                                      motionByStart: [:]) else { continue }
            let end = Date(timeIntervalSince1970: TimeInterval(night.session.endTs))
            let endDay = calendar.startOfDay(for: end)
            // navDays is newest first. Before the seven-day strip, nights are kept back to `olderDays`
            // so a past day can still open its night; past that only the newest older night matters.
            if endDay < olderStart && latest != nil { break }
            let stages = StageMinutes(deep: night.stages.deep, rem: night.stages.rem,
                                      light: night.stages.light, awake: night.stages.awake)
            guard stages.asleep > 0 else { continue }
            let key = Repository.localDayKey(end)
            let real = (night.realSegments?.count ?? 0) >= 2 ? night.realSegments : nil
            var built = Night(
                dayKey: key,
                weekdayLetter: weekdayLetter(end, calendar: calendar),
                longDate: longDateFormatter.string(from: end),
                shortDate: shortDateFormatter.string(from: end),
                endDate: end,
                asleepMin: stages.asleep,
                window: "\(night.onsetText) \u{2013} \(night.wakeText)",
                stages: stages,
                slices: real.map { slices(of: $0) },
                axis: real.map { _ in axis(onset: night.onsetDate, wake: end, calendar: calendar) },
                runs: real.map { runs(of: $0) },
                span: real.flatMap { span(of: $0, onset: night.onsetDate) },
                bed: real.flatMap { Bed(segments: $0, start: night.onsetDate, end: end) }
            )
            built.score = sleepScores[key]
            built.source = night.session.deviceId.flatMap(Repository.nightSourceName)
            // The flag is Aura's own reading ("-noop"): an imported night or another device's is not it.
            if hrOnlyDays.contains(key), night.session.deviceId?.hasSuffix("-noop") == true { built.hrOnly = true }
            built.edit = night.editTarget.map {
                EditTarget(detectedStartTs: $0.startTs, bedTs: $0.effectiveStartTs, wakeTs: $0.endTs,
                           stagesJSON: $0.stagesJSON, userEdited: $0.userEdited)
            }
            if latest == nil, pastDay || !cycle.napDates.contains(key) || key <= present { latest = built }
            if endDay >= windowStart { byDay[key] = built } else if endDay >= olderStart { older[key] = built }
        }

        let slots: [Night?] = (0..<7).map { index in
            guard let day = calendar.date(byAdding: .day, value: index - 6, to: today) else { return nil }
            return byDay[Repository.localDayKey(day)]
        }
        // The night before the nap can be on record without stages: then the nap is all there is to show.
        latest = latest ?? slots.compactMap { $0 }.last
        let needNights = days.filter { ($0.totalSleepMin ?? 0) > 0 }.count
        let needMin = SleepModel.debtNeedMin(days: days)
        var record = NoopRestRecord(
            phase: latest == nil ? .empty : .ready,
            slots: slots,
            latest: latest,
            needMin: needMin,
            needNights: needNights
        )
        record.older = older
        record.current = current(latest, now: now)
        let series = days.map { (day: $0.day, totalSleepMin: SleepDebt.creditedSleepMin(mainSleepMin: $0.totalSleepMin)) }
        let napSleepMinByDay = SleepModel.napSleepMinutesByDay(navDays: dayGroups, habitualMidsleepSec: habitualMidsleepSec)
        record.napMinByDay = napSleepMinByDay
        let personal = AnalyticsEngine.Rest.personal
        record.nightNeedMinByDay = (personal?.nightNeedHoursByDay ?? [:]).mapValues { $0 * 60 }
        record.planNeedMin = SleepModel.planNeedMin(days: days, baseMin: needMin, planned: personal?.plannedNight,
                                                      cycle: cycle, now: now)
        record.debt = SleepDebt.debtSeries(series: series, needHours: needMin / 60, importedDebtMin: importedDebtMin,
                                           adjustMinByDay: SleepModel.nightAdjustments(days: days, napSleepMinByDay: napSleepMinByDay))
            .suffix(90).map { DayMinutes(day: $0.day, minutes: max(0, $0.value)) }
        record.nightDeltas = series.compactMap { row in row.totalSleepMin.map { DayMinutes(day: row.day, minutes: $0 - needMin) } }
            .suffix(90).map { $0 }
        record.strainByDay = Dictionary(days.compactMap { d in d.strain.map { (d.day, $0) } }.suffix(14),
                                        uniquingKeysWith: { _, new in new })
        return record
    }

    /// `build` off the main thread: a full history of nights is decoded and laid out there, not between two frames.
    static func builtAside(days: [DailyMetric],
                           sessions: [CachedSleepSession],
                           habitualMidsleepSec: Int?,
                           importedDebtMin: [String: Double] = [:],
                           sleepScores: [String: Double] = [:],
                           keepsOlder: Bool = false,
                           pastDay: Bool = false,
                           now: Date = Date(),
                           calendar: Calendar = .current) async -> NoopRestRecord {
        build(days: days, sessions: sessions, habitualMidsleepSec: habitualMidsleepSec, importedDebtMin: importedDebtMin,
              sleepScores: sleepScores, keepsOlder: keepsOlder, pastDay: pastDay, now: now, calendar: calendar)
    }

    /// `night` when the present day (`NoopCycleDay.key`) is its day, else nil.
    static func current(_ night: Night?, now: Date) -> Night? {
        guard let night, NoopCycleDay.key(latest: night, now: now) == night.dayKey else { return nil }
        return night
    }

    /// The dominant stage in each of `sliceCount` equal time slices of the recorded timeline.
    static func slices(of intervals: [SleepInterval]) -> [Int] {
        guard let first = intervals.map(\.start).min(),
              let last = intervals.map(\.end).max(), last > first else { return [] }
        let width = (last - first) / Double(sliceCount)
        return (0..<sliceCount).map { index in
            let lo = first + Double(index) * width, hi = lo + width
            var seconds: [Int: Double] = [:]
            for interval in intervals {
                let overlap = min(hi, interval.end) - max(lo, interval.start)
                if overlap > 0 { seconds[stageIndex(interval.stage), default: 0] += overlap }
            }
            return seconds.max { $0.value < $1.value }?.key ?? 0
        }
    }

    /// Each interval as a fraction of the timeline from its first start to its last end.
    static func runs(of intervals: [SleepInterval]) -> [StageRun] {
        guard let first = intervals.map(\.start).min(),
              let last = intervals.map(\.end).max(), last > first else { return [] }
        let total = last - first
        return intervals.sorted { $0.start < $1.start }.map {
            StageRun(stage: stageIndex($0.stage), from: ($0.start - first) / total, to: ($0.end - first) / total)
        }
    }

    /// `intervals` carry seconds from `onset`.
    static func span(of intervals: [SleepInterval], onset: Date) -> ClosedRange<Date>? {
        guard let first = intervals.map(\.start).min(),
              let last = intervals.map(\.end).max(), last > first else { return nil }
        return onset.addingTimeInterval(first)...onset.addingTimeInterval(last)
    }

    static func stageIndex(_ stage: SleepStage) -> Int {
        switch stage {
        case .awake: 0
        case .light: 1
        case .rem: 2
        case .deep: 3
        }
    }

    /// Onset, two half-hour-rounded points between, and wake — the prototype's four labels.
    static func axis(onset: Date, wake: Date, calendar: Calendar) -> [String] {
        let span = wake.timeIntervalSince(onset)
        func rounded(_ date: Date) -> Date {
            let half: TimeInterval = 30 * 60
            return Date(timeIntervalSince1970: (date.timeIntervalSince1970 / half).rounded() * half)
        }
        let fmt = AppClock.hourMinuteFormatter()
        return [onset, rounded(onset.addingTimeInterval(span / 3)),
                rounded(onset.addingTimeInterval(span * 2 / 3)), wake].map { fmt.string(from: $0) }
    }

    private static func weekdayLetter(_ date: Date, calendar: Calendar) -> String {
        NoopWeekdayText.initial(of: date, calendar: calendar)
    }

    private static let longDateFormatter: DateFormatter = {
        let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEE d MMM"); return f
    }()
    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("d MMM"); return f
    }()

    /// The engine's sleep score by day key, for `build(sleepScores:)`.
    static func sleepScores(_ repo: Repository) async -> [String: Double] {
        let series = await repo.exploreSeries(key: "sleep_performance", source: "my-whoop", days: 120)
        return Dictionary(series.map { ($0.day, $0.value) }, uniquingKeysWith: { _, last in last })
    }

    // MARK: - Formatting, computed once and shared by every place a number is printed

    /// "7h 12m", "6h 06m", "48m".
    static func duration(_ minutes: Double) -> String {
        NoopDurationText.short(minutes: max(0, Int(minutes.rounded())), padMinutes: true)
    }

    /// "7m over", "1h 35m short", "5m short — even". Within five minutes either way reads as even.
    static func delta(asleepMin: Double, needMin: Double) -> (text: String, closes: Bool) {
        let diff = (asleepMin - needMin).rounded()
        if diff >= 0 { return (String(localized: "\(duration(diff)) over"), true) }
        let short = String(localized: "\(duration(-diff)) short")
        return -diff <= 5 ? (String(localized: "\(short) \u{2014} even"), true) : (short, false)
    }
}

/// Loads `NoopRestRecord` off the repository, once per data change.
@MainActor
@Observable
final class NoopRestStore {
    private(set) var record: NoopRestRecord = .loading
    /// Loads asked for, and the newest of them that has landed: an older one finishing after it is dropped.
    @ObservationIgnored private var asked = 0
    @ObservationIgnored private var landed = 0

    func load(from repo: Repository) async {
        asked += 1
        let turn = asked
        guard repo.loaded else { landed = turn; if record != .loading { record = .loading }; return }
        let sessions = await repo.allSleepSessions()
        let habitual = await repo.habitualMidsleepSec()
        let next = await NoopRestRecord.builtAside(days: repo.days,
                                                   sessions: sessions.isEmpty ? repo.sleeps : sessions,
                                                   habitualMidsleepSec: habitual,
                                                   importedDebtMin: repo.importedSleep.compactMapValues(\.debtMin),
                                                   sleepScores: await NoopRestRecord.sleepScores(repo),
                                                   keepsOlder: true)
        guard turn > landed else { return }
        landed = turn
        if next != record { record = next }
    }
}
extension NoopRestRecord {
    /// The record the sleep page draws, built afresh, for a sheet that needs its nights or its need.
    @MainActor
    static func current(_ repo: Repository) async -> NoopRestRecord {
        let store = NoopRestStore()
        await store.load(from: repo)
        return store.record
    }

    /// Over the nights in `window`: the need, nights with no shortfall, sleep paid back and the worst night,
    /// as the Sleep debt sheet lists them.
    func debtFigures(in window: ClosedRange<Date>) -> [(label: String, value: String)] {
        let parser = DateFormatter(); parser.locale = Locale(identifier: "en_US_POSIX"); parser.dateFormat = "yyyy-MM-dd"
        let deltas = nightDeltas.filter { parser.date(from: $0.day).map(window.contains) ?? false }.map(\.minutes)
        let clear = deltas.filter { $0 >= 0 }.count
        let paid = deltas.filter { $0 > 0 }.reduce(0, +)
        let worst = -(deltas.min() ?? 0)
        return [(String(localized: "Your need"), Self.duration(needMin)),
                (String(localized: "Nights without a shortfall"), deltas.isEmpty ? "\u{2014}" : String(localized: "\(clear) of \(deltas.count)")),
                (String(localized: "Paid back"), deltas.isEmpty ? "\u{2014}" : Self.duration(paid)),
                (String(localized: "Worst night"), worst > 0 ? Self.duration(worst) : "\u{2014}")]
    }

    /// The measures the sleep page works out itself rather than stores: sleep debt and time in bed, night
    /// by night, from the same record the page draws, so the Trends rows and their sheet show the page's
    /// own numbers. Nil for any other key.
    @MainActor
    static func derivedPoints(key: String, repo: Repository) async -> [NoopMetricPoint]? {
        guard key == "sleep_debt_min" || key == "in_bed_min" else { return nil }
        let record = await current(repo)
        let rows: [(day: String, value: Double)]
        if key == "sleep_debt_min" {
            rows = record.debt.map { ($0.day, $0.minutes) }
        } else {
            var byDay: [String: Double] = [:]
            for night in record.slots.compactMap({ $0 }) + Array(record.older.values) + [record.latest].compactMap({ $0 }) {
                if let bed = night.bed { byDay[night.dayKey] = bed.inBedMin }
            }
            rows = byDay.map { ($0.key, $0.value) }
        }
        return rows.compactMap { r in NoopMetricSheet.dayDate(r.day).map { NoopMetricPoint(date: $0, value: r.value) } }
            .sorted { $0.date < $1.date }
    }
}
#endif
