#if os(iOS)
import Combine
import Foundation
import Observation
import os
import StrandAnalytics
import SwiftUI
import WhoopStore

/// Today's measured record for the production shell.
///
/// Every value comes from the same seam another surface already uses, so Today cannot disagree with
/// it: the day anchor from `Repository.widgetAnchor` (the widgets and Live Activity), the stress curve
/// from `StressDayCurve.today` (the Stress widget), vitals banding from `BodyVitalSigns` (the Health
/// screen), the night from `NoopRestRecord` (the Rest tab) and energy from `EnergyEngine` behind the
/// same profile-confirmation gate the Energy screen and widget obey.
///
/// The day's Energy (`EnergyLevel`) is built last, from the fields above, so it reads the same day they show.
/// The day the present belongs to. The engine files every day from one main sleep to the next
/// (`DayCycleMode.sleepOnset`, the default), so after midnight and before the next sleep the waking day is
/// still the one that began with the last night: its strain, steps and recovery are stored under that
/// night's day. A night worker's day runs the same way, from their sleep to their next one. The 40-hour
/// cap is the engine's own (`DayCycleResolver.absoluteMaxOpenSeconds`); past it, or in 00:00 mode, the
/// calendar day stands.
enum NoopCycleDay {
    static func key(latest night: NoopRestRecord.Night?, now: Date) -> String {
        let today = Repository.localDayKey(now)
        #if DEBUG
        // Simulator check of the after-midnight state: the present cycle is yesterday's.
        if CommandLine.arguments.contains("--aura-cycle-lag"),
           let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now) {
            return Repository.localDayKey(yesterday)
        }
        #endif
        guard let night else { return today }
        let onset = night.bed?.inBed ?? night.span?.lowerBound ?? night.endDate.addingTimeInterval(-night.asleepMin * 60)
        return key(nightDay: night.dayKey, end: night.endDate, onset: onset, at: now)
    }

    /// The one rule: a moment after a night's end belongs to that night's day while the night began under
    /// 40 hours before it; otherwise, or in 00:00 mode, to its calendar day.
    static func key(nightDay: String, end: Date, onset: Date, at moment: Date) -> String {
        let calendarDay = Repository.localDayKey(moment)
        guard DayCycleMode.persisted(UserDefaults.standard.string(forKey: DayCycleMode.storageKey)) == .sleepOnset,
              nightDay < calendarDay, end <= moment,
              moment.timeIntervalSince(onset) < Double(DayCycleResolver.absoluteMaxOpenSeconds) else { return calendarDay }
        return nightDay
    }

    /// The nights in `sleeps`, grouped by the day they end on as the Sleep page groups them, so any moment
    /// (a workout, a journal entry, a coffee) is filed under the same day as Today.
    struct Nights: Sendable {
        private let nights: [(day: String, onset: Date, end: Date)]   // oldest first
        /// Dates that hold only a short sleep soon after a night: a nap on a shift. They open no day (S42) before the
        /// usual wake; past it, that short sleep was the night. Oldest first.
        private let naps: [(day: String, onset: Date, end: Date)]
        var napDates: Set<String> { Set(naps.map(\.day)) }
        /// In bed under this long in one go is a nap. Sleep pieces with a short wake between them count as one.
        static let napDateMax = 2 * 3600
        /// When each night was woken from, naps apart, oldest first.
        private let wakes: [(day: String, wake: Date)]
        /// The usual wake, minutes after midnight, from the last three weeks of nights three hours or longer;
        /// nil with fewer than three, so a new wearer never gets a made-up morning.
        let usualWake: Int?

        /// `seedWake` stands in until three nights exist (`NoopCycleDay.scheduleWake`).
        init(_ sleeps: [CachedSleepSession], seedWake: Int? = nil) {
            let groups = Dictionary(grouping: sleeps) { Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval($0.endTs))) }
            let dates = groups.map { day, group in
                (day: day, onset: Date(timeIntervalSince1970: TimeInterval(group.map(\.effectiveStartTs).min() ?? 0)),
                 end: Date(timeIntervalSince1970: TimeInterval(group.map(\.endTs).max() ?? 0)),
                 longest: Self.longestStretch(group))
            }.sorted { $0.end < $1.end }
            // A nap date needs a kept night that ended under 40 hours before it, so a first or a missed night counts.
            var kept: [(day: String, onset: Date, end: Date)] = [], short: [(day: String, onset: Date, end: Date)] = []
            for date in dates {
                if date.longest < Self.napDateMax, let night = kept.last,
                   date.end.timeIntervalSince(night.end) < Double(DayCycleResolver.absoluteMaxOpenSeconds) {
                    short.append((date.day, date.onset, date.end))
                } else {
                    kept.append((date.day, date.onset, date.end))
                }
            }
            nights = kept
            naps = short
            wakes = groups.compactMap { day, group in
                NightFiling.wake(of: group.map { (start: Date(timeIntervalSince1970: TimeInterval($0.effectiveStartTs)),
                                                  end: Date(timeIntervalSince1970: TimeInterval($0.endTs))) }).map { (day: day, wake: $0) }
            }.sorted { $0.wake < $1.wake }
            let newest = nights.last?.end ?? .distantPast
            let minutes = nights.filter { newest.timeIntervalSince($0.end) <= 21 * 86_400 && $0.end.timeIntervalSince($0.onset) >= 3 * 3600 }
                .map { Calendar.current.dateComponents([.hour, .minute], from: $0.end) }
                .map { ($0.hour ?? 0) * 60 + ($0.minute ?? 0) }
            usualWake = minutes.count >= 3 ? LogTimeline.usualMinute(minutes) : seedWake
        }

        /// The longest time in bed in one go, seconds: pieces with a wake under an hour between them are one. The
        /// scoring pass hands the same night in twice (held and just scored), so pieces may also overlap.
        private static func longestStretch(_ sleeps: [CachedSleepSession]) -> Int {
            var from = 0, to = 0, longest = 0
            for sleep in sleeps.sorted(by: { $0.effectiveStartTs < $1.effectiveStartTs }) {
                if sleep.effectiveStartTs - to >= SleepStageTotals.gapBridgeMaxMin * 60 { from = sleep.effectiveStartTs }
                to = max(to, sleep.endTs)
                longest = max(longest, to - from)
            }
            return longest
        }

        /// When the next day is expected to begin if no new night has landed yet: the first usual wake at least
        /// 16 hours after `end`. A glass on waking files under the new day before the strap has synced the night;
        /// a night worker who wakes at 15:00 gets 15:00. Nil without a usual wake.
        func expectedWake(after end: Date) -> Date? {
            guard let usualWake else { return nil }
            var wake = Calendar.current.startOfDay(for: end).addingTimeInterval(TimeInterval(usualWake * 60))
            while wake < end.addingTimeInterval(16 * 3600) { wake = wake.addingTimeInterval(86_400) }
            return wake
        }

        /// The day `moment` belongs to.
        func day(for moment: Date) -> String {
            #if DEBUG
            if CommandLine.arguments.contains("--aura-cycle-lag"), Calendar.current.isDateInToday(moment),
               let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: moment) {
                return Repository.localDayKey(yesterday)
            }
            #endif
            guard var night = nights.last(where: { $0.end <= moment }) else { return Repository.localDayKey(moment) }
            for nap in naps where nap.end > night.end && nap.end <= moment {
                if let wake = expectedWake(after: night.end), wake <= moment { night = nap }
            }
            let open = NoopCycleDay.key(nightDay: night.day, end: night.end, onset: night.onset, at: moment)
            // Past the usual wake and no night since: the new day has begun, the night is still on its way. A wake
            // earlier than usual is caught when the night lands (`refileIntakeAfterNights` moves what came after it).
            if open == night.day,
               DayCycleMode.persisted(UserDefaults.standard.string(forKey: DayCycleMode.storageKey)) == .sleepOnset,
               let wake = expectedWake(after: night.end), moment >= wake {
                return max(open, Repository.localDayKey(wake))
            }
            return open
        }

        /// The day key of the night to plan for at `now`, from daily rows oldest first: the one after the newest
        /// night (a nap date is none). The day is the wearer's own, sleep to sleep, or the 04:00 day when that is
        /// earlier, so a wearer still awake at 04:00 keeps the plan of the sleep ahead (S42). The bedtime plan and
        /// the scoring pass both ask here: with two answers the plan falls back to the bare baseline.
        func comingNight(after rows: [(day: String, totalSleepMin: Double?)], now: Date) -> String? {
            SleepNeed.comingNightDay(latestNight: rows.last { ($0.totalSleepMin ?? 0) > 0 && !napDates.contains($0.day) }?.day,
                                     today: min(day(for: now), BodyVitalSigns.logicalDayKey(now)))
        }

        /// The night something that happened in it belongs to, under the evening it began.
        func evening(for moment: Date) -> String {
            NightFiling.evening(for: moment, last: wakes.last(where: { $0.wake <= moment }), usualWake: usualWake)
        }

        /// When the day `now` belongs to ends if no new night lands first, to the minute: the rule above asked
        /// ahead of time, for a widget that has to turn over with Aura closed.
        func turn(after now: Date) -> Date {
            let today = day(for: now)
            let from = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 60).rounded(.down) * 60)
            var at = from.addingTimeInterval(900)
            while day(for: at) == today, at.timeIntervalSince(from) < 48 * 3600 { at.addTimeInterval(900) }
            while at.addingTimeInterval(-60) > now, day(for: at.addingTimeInterval(-60)) != today { at.addTimeInterval(-60) }
            return at
        }

        /// `minute` of the clock on `key`'s day. After midnight and before sleep, "0:10" is the night after `key`'s
        /// date, not the one before it. A time still to come, or slept through, stays on the calendar day.
        func moment(minute: Int, onDay key: String, now: Date = Date()) -> Date? {
            let calendar = Calendar.current
            guard let start = NoopCycleDay.date(key),
                  let clock = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: start) else { return nil }
            if day(for: clock) != key, let later = calendar.date(byAdding: .day, value: 1, to: clock),
               later <= now, day(for: later) == key,
               !nights.contains(where: { $0.onset <= later && later < $0.end }) { return later }
            return clock
        }

        /// The midnight that starts `moment`'s day.
        func dayStart(for moment: Date) -> Date { NoopCycleDay.date(day(for: moment)) ?? Calendar.current.startOfDay(for: moment) }
    }

    /// The present day from the app's recent nights.
    @MainActor static func today(_ repo: Repository, now: Date = Date()) -> String {
        Nights(repo.sleeps, seedWake: scheduleWake).day(for: now)
    }

    /// The wake the onboarding answer implies, for a wearer with fewer than three nights: the start of the stored
    /// awake band, which sits later than a real wake on purpose (`SleepSchedulePrefs`), so a guess errs late and
    /// the night's landing corrects it. None for rotating shifts or a schedule left to history.
    static var scheduleWake: Int? {
        let d = UserDefaults.standard
        guard ["mostly-nights", "permanent-nights"].contains(d.string(forKey: "noop.schedule.kind") ?? ""),
              let hour = d.object(forKey: SleepSchedulePrefs.awakeStartKey) as? Int else { return nil }
        return hour * 60
    }

    /// The nights the app holds now, kept current by `Repository.sleeps`, so code with no repository at hand
    /// (water hours, Siri, reminders) files a moment by the same rule as Today. One rule for food, water,
    /// caffeine and every log.
    private static let held = OSAllocatedUnfairLock(initialState: Nights([]))
    static func hold(_ sleeps: [CachedSleepSession]) {
        let nights = Nights(sleeps, seedWake: scheduleWake)
        held.withLock { $0 = nights }
    }
    /// The day `moment` belongs to.
    static func day(for moment: Date = Date()) -> String { held.withLock { $0 }.day(for: moment) }
    /// The night something that happened in it belongs to, under the evening it began.
    static func evening(for moment: Date = Date()) -> String { held.withLock { $0 }.evening(for: moment) }
    /// The day and time a tap at `moment` is kept under: the day the moment belongs to, or for what happened in the
    /// night, that night. Told about after waking, it has no time of its own.
    static func filing(_ item: String, at moment: Date) -> (day: String, start: Int?) {
        let day = Self.day(for: moment), ts = Int(moment.timeIntervalSince1970)
        guard LogCatalog.nightEvents.contains(item) else { return (day, ts) }
        let night = evening(for: moment)
        return (night, night == day ? ts : nil)
    }
    /// When the day `now` belongs to ends (`Nights.turn`).
    static func turn(after now: Date) -> Date { held.withLock { $0 }.turn(after: now) }
    /// The moment to stamp on something logged for `day`: now on the current day, midday on another, so the
    /// time agrees with the day it is filed under.
    static func logMoment(onDay day: String, now: Date = Date()) -> Int {
        guard day != self.day(for: now), let start = date(day) else { return Int(now.timeIntervalSince1970) }
        return Int(start.addingTimeInterval(12 * 3600).timeIntervalSince1970)
    }
    static func moment(minute: Int, onDay key: String) -> Date? { held.withLock { $0 }.moment(minute: minute, onDay: key) }
    /// The midnight that starts `moment`'s day: a drink at 00:30 before sleep sits 24.5 hours into its day.
    static func dayStart(for moment: Date = Date()) -> Date { held.withLock { $0 }.dayStart(for: moment) }

    /// Local midnight of a `yyyy-MM-dd` key.
    /// Read from the key's numbers, not a new `DateFormatter` per call: the water day calls this thousands of
    /// times and the formatters were 5% of Aura's CPU on Today.
    static func date(_ key: String) -> Date? {
        let parts = key.split(separator: "-")
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        guard let date = calendar.date(from: DateComponents(year: y, month: m, day: d)),
              calendar.component(.month, from: date) == m, calendar.component(.day, from: date) == d else { return nil }
        return Calendar.current.startOfDay(for: date)
    }

    /// Calendar days between `key` and today, for the pages that page back from Today.
    static func shift(key: String, now: Date) -> Int {
        guard let day = date(key) else { return 0 }
        let calendar = Calendar.current
        return max(0, calendar.dateComponents([.day], from: day, to: calendar.startOfDay(for: now)).day ?? 0)
    }

    /// Energy for the present day `key`, read at `now`. Each day record's strap total stops at its own
    /// midnight, so while the cycle lags the calendar (after midnight, before the night) the cycle's burn
    /// is its own day's total plus every later day's so far. The records do not overlap, so nothing
    /// counts twice, and nothing done after midnight is left out. A lagging day has no midnight left to
    /// forecast to, so it is read as finished. A past day (`isPast`) is that day alone. `sources`
    /// (`Repository.energySources`) says which figures are an import's active energy and how long the strap
    /// was worn behind each strap total.
    static func energy(days: [DailyMetric], key: String, profile: UserProfile, now: Date, isPast: Bool = false,
                       sources: DayEnergy.Sources, calendar: Calendar = .current) -> DailyEnergySummary {
        let today = Repository.localDayKey(now)
        let start = date(key) ?? calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        let lastDay = isPast ? key : today
        // Later rows replace earlier ones for the same key, as `days.last { $0.day == key }` reads them.
        let byDay = Dictionary(days.filter { $0.day >= key && $0.day <= lastDay }.map { ($0.day, $0) },
                               uniquingKeysWith: { _, later in later })
        let strapRows = byDay.values.filter { !sources.activeKcalDays.contains($0.day) && $0.activeKcalEst != nil }
        let strapKcal = strapRows.compactMap(\.activeKcalEst)
        // The worn time behind the strap totals; unknown (nil) if any of them lacks one.
        let worn = strapRows.map { sources.wornSecondsByDay[$0.day] }
        let strapWorn = worn.isEmpty || worn.contains(nil) ? nil : Int(worn.compactMap { $0 }.reduce(0, +).rounded())
        let activeKcal = byDay.values.filter { sources.activeKcalDays.contains($0.day) }.compactMap(\.activeKcalEst)
        let steps = byDay.values.compactMap(\.steps)
        let lagging = !isPast && key < today
        return EnergyEngine.summarize(
            .init(day: key, appleActiveKcal: activeKcal.isEmpty ? nil : activeKcal.reduce(0, +),
                  strapTotalKcal: strapKcal.isEmpty ? nil : strapKcal.reduce(0, +), strapCoverageSeconds: strapWorn,
                  steps: steps.isEmpty ? nil : steps.reduce(0, +)),
            profile: profile,
            context: lagging
                ? .init(isToday: false, dayDurationSeconds: now.timeIntervalSince(start), elapsedSeconds: 0)
                : .init(isToday: !isPast, dayDurationSeconds: end.timeIntervalSince(start),
                        elapsedSeconds: now.timeIntervalSince(start))
        )
    }

    /// A day pager that treats Today as the present cycle. When the cycle lags the calendar, a step back
    /// from Today skips the calendar days Today already covers, and a step onto one of them lands on Today,
    /// so no day shows twice. A jump from the calendar goes where it was sent. Same rule as the Sleep page.
    static func stepping(_ offset: Binding<Int>, shift: Int) -> Binding<Int> {
        Binding(get: { offset.wrappedValue }, set: { new in
            let old = offset.wrappedValue
            guard shift > 0, abs(new - old) == 1 else { offset.wrappedValue = new; return }
            if old == 0, new == 1 { offset.wrappedValue = shift + 1 }
            else if new <= shift { offset.wrappedValue = 0 }
            else { offset.wrappedValue = new }
        })
    }

    /// The day a pager's `offset` shows: the present cycle's day at 0, which lags the calendar by `shift`
    /// days after midnight before the next sleep; otherwise the calendar day `offset` days back.
    static func pagerDate(offset: Int, shift: Int, now: Date = Date(), calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: -(offset == 0 ? shift : offset), to: today) ?? today
    }

    /// The pager offset that opens `day`: 0 for the present cycle's day and the calendar days it covers.
    static func pagerOffset(for day: Date, shift: Int, now: Date = Date(), calendar: Calendar = .current) -> Int {
        let back = calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: calendar.startOfDay(for: now)).day ?? 0
        return back <= shift ? 0 : back
    }
}

struct NoopDayRecord: Equatable {
    struct HeartBucket: Equatable { var ts: Int; var bpm: Double; var maxBpm: Double }
    struct HeartPoint: Equatable { var time: Date; var bpm: Double }
    struct Span: Equatable { var start: Date; var end: Date }
    /// `kcal`: the session's own calories (`WorkoutRow.energyKcal`), for the Energy sheet's line per session.
    struct Session: Equatable { var start: Date; var end: Date; var sport: String; var kcal: Double? = nil }
    struct StressStep: Equatable { var start: Date; var step: Int? }
    struct StressPoint: Equatable { var time: Date; var level: Double?; var masked: Bool }
    struct StressHour: Equatable { var start: Date; var level: Double?; var masked: Bool }
    struct FitnessAge: Equatable { var value: Double; var chrono: Int }

    /// The night the "Last night" row describes, with the need it is measured against.
    var rest: NoopRestRecord = .loading
    /// Five-minute heart-rate means since the start of the waking day, for the day-so-far strip.
    var dayHR: [Double] = []
    /// When the day-so-far strip starts: the end of the newest night if it ended today, else midnight.
    var dayStart: Date?
    /// The moment a past day's record was read at, its own end.
    var dayEnd: Date?
    /// The same five-minute buckets with their start times, for the scrubbable day and the Heart chart.
    var dayHRPoints: [HeartBucket] = []
    /// Today's ribbon: bedtime to now as one line, with the sleep and the sessions inside it.
    var ribbonStart: Date?
    var ribbonSleep: Span?
    var ribbonPoints: [HeartPoint] = []
    var ribbonSessions: [Session] = []
    /// Times the strap sat on the charger off the wrist, for the bolt in a heart-rate gap.
    var ribbonCharging: [Span] = []
    /// Where the latest scored stress hour sits on the 0–3 proxy. Nil when nothing has been scored.
    var stressLevel: Double?
    /// Today's hourly stress steps (0–3), earliest first. Nil for an hour with too little signal.
    var stressHours: [StressStep] = []
    /// Today's stress on the 0–3 scale for the Your day strip and the Stress sheet: the half-hourly
    /// display timeline (each point an hour of data), the non-overlapping scored hours (for time in
    /// band), and whether it was scored against the personal 30-day baseline.
    var stressTimeline: [StressPoint] = []
    var stressScoredHours: [StressHour] = []
    var stressPersonal = false
    /// Vitals with a band, and how many of them sit outside it. Nil when none could be banded.
    var vitalsBanded: Int = 0
    var vitalsOut: Int = 0
    var energy: DailyEnergySummary?
    var energyConfirmed = false
    /// Energy, the waking day's battery from this morning's Charge; nil before a measured wake and Charge.
    var energyLevel: EnergyLevel.Day?
    /// When grogginess lifts, a nap after a short night, the body clock's peaks and dip; today only.
    var ahead: DayAhead?
    /// When today's Svea brief was written, if one was.
    var briefWrittenAt: Date?
    /// The Vitals screen's five cards, in the design's order. A vital with no value is left out.
    var vitals: [NoopVital] = []
    /// The latest weekly Fitness Age and the calendar age it is read against. Nil until the engine has
    /// scored one and the profile's age is confirmed — an example birthday cannot anchor "under your own".
    var fitnessAge: FitnessAge?
    /// Today's recovery, strain and sleep for the rings.
    var rings = NoopRingValues()
    /// The start of the present cycle's day this record shows; nil for a past day's record.
    var cycleDay: Date?
    /// Whole days the present cycle lags the calendar: 1 after midnight before tonight's sleep, else 0. Counted
    /// from the record's own day, so a record read before midnight and shown after it still dates its data right.
    var cycleShift: Int { cycleShift(at: Date()) }
    func cycleShift(at now: Date) -> Int {
        guard let cycleDay else { return 0 }
        let calendar = Calendar.current
        return max(0, calendar.dateComponents([.day], from: cycleDay, to: calendar.startOfDay(for: now)).day ?? 0)
    }
    var loaded = false

    /// The stress page's three bands for a 0–3 level: Low under 1, Medium under 2, High from 2.
    static var stressNames: [String] { [String(localized: "Low"), String(localized: "Medium"), String(localized: "High")] }

    static func stressStep(_ level: Double) -> Int { level >= DaytimeStress.highBandFloor ? 2 : level >= 1 ? 1 : 0 }
}

@MainActor
@Observable
final class NoopDayStore {
    /// `recordChanges` is for Biscuit (`NoopBiscuit`): it sends in the setter, before the
    /// value lands, on every write, and replays the current value on subscribe.
    private(set) var record: NoopDayRecord {
        get { access(keyPath: \.record); return recordStore }
        set {
            recordChanges.send(newValue)
            withMutation(keyPath: \.record) { recordStore = newValue }
            TonightBed.night = EveningPlan.Night(day: newValue)
        }
    }
    /// Read on first use, not in `init`: the shell's `@State` builds a new store each time the shell is made and
    /// keeps only the first, so `init` must not decode the saved day.
    @ObservationIgnored private lazy var recordStore: NoopDayRecord = {
        guard let saved = Self.savedToday() else { return NoopDayRecord() }
        TonightBed.night = EveningPlan.Night(day: saved)
        return saved
    }()
    @ObservationIgnored private(set) lazy var recordChanges = CurrentValueSubject<NoopDayRecord, Never>(recordStore)
    /// The day Today has been stepped back to, whole; the day before it stays here while the next one is built.
    private(set) var past: NoopDayRecord?

    /// What Today's first screen needs, kept from the last load so reopening the app draws at once and the load
    /// then replaces it. Only ever today's own: a morning's first open waits for its real scores rather than
    /// showing yesterday's under today's date.
    private struct SavedToday: Codable {
        let dayKey: String
        let recovery: Double?
        let strain: Double?
        let sleep: Double?
        let sleepMinutes: Double?
        let sleepRuns: [NoopRestRecord.StageRun]?
        let night: NoopRestRecord.Night?
        let needMin: Double
        let planNeedMin: Double?
    }

    static let savedTodayKey = "noop.today.saved"

    /// Its own store: Today saves this on every load, and a write to `UserDefaults.standard` redraws every view
    /// holding `@AppStorage` (8 Dec 2026).
    nonisolated static let store = UserDefaults.bookkeeping(moving: [savedTodayKey])

    private static func savedToday(now: Date = Date()) -> NoopDayRecord? {
        guard let data = store.data(forKey: savedTodayKey),
              let saved = try? JSONDecoder().decode(SavedToday.self, from: data),
              saved.dayKey == Repository.localDayKey(now) else { return nil }
        var record = NoopDayRecord()
        record.rings = NoopRingValues(recovery: saved.recovery, strain: saved.strain, sleep: saved.sleep,
                                      sleepMinutes: saved.sleepMinutes, sleepRuns: saved.sleepRuns)
        if let night = saved.night {
            record.rest = NoopRestRecord(phase: .ready, slots: Array(repeating: nil, count: 7), latest: night,
                                         needMin: saved.needMin, needNights: 0)
            record.rest.planNeedMin = saved.planNeedMin ?? saved.needMin
            record.rest.current = NoopRestRecord.current(night, now: now)
        }
        return record
    }

    private static func saveToday(_ record: NoopDayRecord, now: Date) {
        let saved = SavedToday(dayKey: Repository.localDayKey(now), recovery: record.rings.recovery,
                               strain: record.rings.strain, sleep: record.rings.sleep,
                               sleepMinutes: record.rings.sleepMinutes, sleepRuns: record.rings.sleepRuns,
                               night: record.rest.latest, needMin: record.rest.needMin,
                               planNeedMin: record.rest.planNeedMin)
        if let data = try? JSONEncoder().encode(saved) { store.setIfChanged(data, forKey: savedTodayKey) }
    }

    func load(from repo: Repository, profile: ProfileStore, now: Date = Date()) async {
        guard repo.loaded else { return }
        let next = await NoopPerf.time("today.load") { await build(from: repo, profile: profile, now: now, isPast: false) }
        if next != record { record = next }
        Self.saveToday(next, now: now)
    }

    /// Past days already built, by day key, with the stamp each was built under. A day stepped back to is
    /// shown from here at once; one built under an older stamp is shown too, then built again and replaced.
    @ObservationIgnored private var pastKept: [String: (stamp: String, record: NoopDayRecord)] = [:]

    /// The whole sleep history and what is derived from it, as the last build read it: a past day reads the
    /// same rows, so stepping back does not read four thousand days of nights at every step.
    @ObservationIgnored private var history: (seq: Int, sessions: [CachedSleepSession], habitual: Int?, scores: [String: Double])?

    /// A day gone by, read as it stood at its own end. `stamp`: everything a past day's build depends on
    /// besides the day itself; a day built under another stamp is built again. `show` moves Today to the day in
    /// the same turn as `past` changes, so its numbers and its date change together; false when another day has been
    /// picked since, and then neither changes.
    func loadPast(daysBack: Int, from repo: Repository, profile: ProfileStore, stamp: String, show: () -> Bool) async {
        guard repo.loaded, daysBack > 0 else { return }
        let kept = pastKept[Self.pastKey(daysBack)]
        if let kept, show(), kept.record != past { past = kept.record }
        if kept?.stamp != stamp {
            let next = await NoopPerf.time("today.past") { await buildPast(daysBack, from: repo, profile: profile, stamp: stamp) }
            guard !Task.isCancelled, let next, show() else { return }
            if next != past { past = next }
        }
        // The day before, ahead of the next step back.
        let before = daysBack + 1
        if !Task.isCancelled, pastKept[Self.pastKey(before)]?.stamp != stamp {
            _ = await buildPast(before, from: repo, profile: profile, stamp: stamp)
        }
    }

    /// Yesterday, built ahead once Today is on screen, so the first step back shows at once.
    func loadAhead(from repo: Repository, profile: ProfileStore, stamp: String) async {
        guard repo.loaded, pastKept[Self.pastKey(1)]?.stamp != stamp else { return }
        _ = await buildPast(1, from: repo, profile: profile, stamp: stamp)
    }

    private static func pastKey(_ daysBack: Int) -> String {
        Repository.localDayKey(Calendar.current.date(byAdding: .day, value: -daysBack, to: Date()) ?? Date())
    }

    /// Builds in flight, by day and stamp: a step onto a day that is being built ahead joins that build.
    /// A build is not cancelled with the step that asked for it, as its result stays true.
    @ObservationIgnored private var building: [String: Task<NoopDayRecord?, Never>] = [:]

    private func buildPast(_ daysBack: Int, from repo: Repository, profile: ProfileStore, stamp: String) async -> NoopDayRecord? {
        let key = Self.pastKey(daysBack), id = key + "|" + stamp
        if let running = building[id] { return await running.value }
        let task = Task { @MainActor () -> NoopDayRecord? in
            let calendar = Calendar.current
            let midnight = calendar.startOfDay(for: Date())
            guard let nextMidnight = calendar.date(byAdding: .day, value: 1 - daysBack, to: midnight) else { return nil }
            let next = await build(from: repo, profile: profile, now: nextMidnight.addingTimeInterval(-1), isPast: true)
            if pastKept.count >= 40 { pastKept.removeAll() }
            pastKept[key] = (stamp, next)
            return next
        }
        building[id] = task
        let next = await task.value
        building[id] = nil
        return next
    }

    private func build(from repo: Repository, profile: ProfileStore, now: Date, isPast: Bool) async -> NoopDayRecord {
        var next = NoopDayRecord()
        let calendar = Calendar.current

        // Today reads the sleep history afresh; a past day uses what the last build read, while nothing
        // has been refreshed since.
        let seq = repo.refreshSeq
        let allSessions: [CachedSleepSession], habitual: Int?, sleepScores: [String: Double]
        if isPast, let history, history.seq == seq {
            (allSessions, habitual, sleepScores) = (history.sessions, history.habitual, history.scores)
        } else {
            allSessions = await repo.allSleepSessions()
            habitual = await repo.habitualMidsleepSec()
            sleepScores = await NoopRestRecord.sleepScores(repo)
            history = (seq, allSessions, habitual, sleepScores)
        }
        // A past day knows nothing of the nights after it.
        let sessions = isPast ? allSessions.filter { $0.endTs <= Int(now.timeIntervalSince1970) } : allSessions
        let shownDays = isPast ? repo.days.filter { $0.day <= Repository.localDayKey(now) } : repo.days
        next.rest = await NoopRestRecord.builtAside(days: shownDays,
                                                    sessions: sessions.isEmpty && !isPast ? repo.sleeps : sessions,
                                                    habitualMidsleepSec: habitual,
                                                    sleepScores: sleepScores,
                                                    pastDay: isPast,
                                                    now: now, calendar: calendar)

        let midnight = calendar.startOfDay(for: now)
        // Today is the present cycle; a past day is its calendar day, read at its own end.
        let cycleKey = isPast ? Repository.localDayKey(now) : NoopCycleDay.key(latest: next.rest.latest, now: now)
        let inLaggingCycle = cycleKey != Repository.localDayKey(now)
        if !isPast { next.cycleDay = NoopCycleDay.date(cycleKey) }
        // The waking day runs from the last wake: after midnight too while that cycle is still open.
        let start: Date = {
            guard let woke = next.rest.latest?.endDate, woke >= midnight || inLaggingCycle, woke < now else { return midnight }
            return woke
        }()
        next.dayStart = start
        let buckets = await repo.wornHrBuckets(from: Int(start.timeIntervalSince1970),
                                               to: Int(now.timeIntervalSince1970), bucketSeconds: 300)
        let clean = buckets.filter { $0.bpm.isFinite && $0.bpm > 0 }
        next.dayHR = clean.map(\.bpm)
        next.dayHRPoints = clean.map { NoopDayRecord.HeartBucket(ts: $0.ts, bpm: $0.bpm, maxBpm: $0.maxBpm) }

        // The ribbon starts at last night's bedtime when that night ended in the last 20 hours, so
        // the night's low line runs straight into the day; otherwise it starts at midnight.
        let ribbonStart: Date
        if let night = next.rest.latest, now.timeIntervalSince(night.endDate) < (isPast ? 24 : 20) * 3600 {
            let sleepStart = night.bed?.inBed
                ?? night.endDate.addingTimeInterval(-(night.asleepMin + night.stages.awake) * 60)
            next.ribbonSleep = NoopDayRecord.Span(start: sleepStart, end: night.bed?.outOfBed ?? night.endDate)
            ribbonStart = sleepStart
        } else {
            ribbonStart = midnight
        }
        next.ribbonStart = ribbonStart
        // Only the night is read here: the day's own buckets are the ones read above.
        let dayFrom = Int(start.timeIntervalSince1970), dayBucket = dayFrom / 300 * 300
        let night = ribbonStart < start ? await repo.wornHrBuckets(from: Int(ribbonStart.timeIntervalSince1970),
                                                                   to: min(dayBucket + 299, Int(now.timeIntervalSince1970)),
                                                                   bucketSeconds: 300) : []
        // With no night to join, the ribbon can also start after the wake (a night not slept yet, past midnight).
        let ribbonBucket = Int(ribbonStart.timeIntervalSince1970) / 300 * 300
        let ribbonBuckets = night.isEmpty ? buckets.filter { $0.ts >= ribbonBucket } : night + buckets.filter { $0.ts > dayBucket }
        next.ribbonPoints = ribbonBuckets.filter { $0.bpm.isFinite && $0.bpm > 0 }
            .map { NoopDayRecord.HeartPoint(time: Date(timeIntervalSince1970: TimeInterval($0.ts)), bpm: $0.bpm) }
        #if DEBUG
        // `--noop-ribbon-demo`: a synthetic night-into-day line for checking the Today ribbon.
        if CommandLine.arguments.contains("--noop-ribbon-demo"), next.ribbonPoints.count < 2 {
            let wake = next.ribbonSleep?.end ?? ribbonStart.addingTimeInterval(7 * 3600)
            next.ribbonPoints = stride(from: ribbonStart, to: now, by: 300).map { t in
                let asleep = t < wake
                let x = t.timeIntervalSince(ribbonStart) / 3600
                let workout = abs(t.timeIntervalSince(wake.addingTimeInterval(3 * 3600))) < 1500
                let base = asleep ? 54 + 3 * sin(x * 1.3) : 68 + 6 * sin(x * 0.9) + 4 * sin(x * 3.1)
                return NoopDayRecord.HeartPoint(time: t, bpm: workout ? base + 70 : base)
            }
            next.ribbonSessions = [NoopDayRecord.Session(start: wake.addingTimeInterval(3 * 3600 - 1500),
                                                         end: wake.addingTimeInterval(3 * 3600 + 1500), sport: "Running")]
        }
        #endif
        // Every visible session, detected ones included, so an auto-logged activity shows on the line too. Its
        // heart rate is not used here, so none is read (`reconcileHrCap: 0`).
        let fromTs = Int(ribbonStart.timeIntervalSince1970), toTs = Int(now.timeIntervalSince1970)
        let rows = (await repo.workoutRows(days: isPast ? Calendar.current.dateComponents([.day], from: midnight, to: Date()).day.map { $0 + 2 } ?? 2 : 2, reconcileHrCap: 0)).filter { $0.endTs > fromTs && $0.startTs < toTs }
        if !rows.isEmpty {
            next.ribbonSessions = (next.ribbonSessions + rows.map {
                NoopDayRecord.Session(start: Date(timeIntervalSince1970: TimeInterval($0.startTs)),
                                      end: Date(timeIntervalSince1970: TimeInterval($0.endTs)), sport: $0.sport,
                                      kcal: $0.energyKcal)
            }).sorted { $0.start < $1.start }
        }
        // Read from six hours earlier so a WRIST_OFF before the ribbon starts still counts.
        next.ribbonCharging = NoopChargeSpans.offWrist(
            edges: await repo.chargeAndWristEdges(from: fromTs - 6 * 3600, to: toTs), until: toTs)
        #if DEBUG
        // `--noop-ribbon-gaps`: a synthetic day with one charging gap and one plain gap.
        if CommandLine.arguments.contains("--noop-ribbon-gaps") {
            let t0 = now.addingTimeInterval(-12 * 3600)
            let charge = (t0.addingTimeInterval(3 * 3600), t0.addingTimeInterval(4.5 * 3600))
            let plain = (t0.addingTimeInterval(7 * 3600), t0.addingTimeInterval(8 * 3600))
            next.ribbonPoints = stride(from: t0, to: now, by: 300).compactMap { t in
                if (t > charge.0 && t < charge.1) || (t > plain.0 && t < plain.1) { return nil }
                let x = t.timeIntervalSince(t0) / 3600
                return NoopDayRecord.HeartPoint(time: t, bpm: 70 + 6 * sin(x * 0.9) + 4 * sin(x * 3.1))
            }
            next.ribbonSleep = nil
            next.ribbonSessions = []
            next.ribbonCharging = [NoopDayRecord.Span(start: charge.0.addingTimeInterval(60), end: charge.1.addingTimeInterval(-1800))]
        }
        #endif

        // Scored against the personal 30-day daytime baseline (validated r≈0.6 against Oura, where a
        // day judged against itself scored 0.43–0.53 and always finds a "high" hour). With too little
        // history the resolver falls back to the day-relative lens on its own.
        // Stress follows "Day ends at": past midnight before sleep it is still the cycle's day, scored from
        // that day's start, as the line above it is.
        let stressDayStart = inLaggingCycle ? calendar.date(byAdding: .day, value: -next.cycleShift(at: now), to: midnight) : nil
        if isPast {
            // A finished day's stress is the one the Stress page shows for it, scored once and kept.
            if let stress = await NoopStressDays.refresh(midnight, repo: repo).day {
                next.stressPersonal = stress.personal
                next.stressTimeline = stress.timeline.map { NoopDayRecord.StressPoint(time: $0.time, level: $0.level, masked: $0.masked) }
                next.stressScoredHours = stress.hours.map { NoopDayRecord.StressHour(start: $0.start, level: $0.level, masked: $0.masked) }
                next.stressLevel = stress.timeline.last(where: { $0.level != nil })?.level
                next.stressHours = stress.hours.map { NoopDayRecord.StressStep(start: $0.start, step: $0.level.map(NoopDayRecord.stressStep)) }
            }
        } else {
            let stressMode = await DaytimeStressMode.selected(repo: repo, startOfToday: stressDayStart ?? midnight,
                                                              calendar: calendar, personalBaseline: true)
            if case .baselineRelative = stressMode { next.stressPersonal = true }
            let asleep = next.ribbonSleep.map { Int($0.start.timeIntervalSince1970)...Int($0.end.timeIntervalSince1970) }
            if let stress = await StressDayCurve.today(repo: repo, now: now, calendar: calendar, personalBaseline: true,
                                                       asleep: asleep, dayStart: stressDayStart) {
                next.stressTimeline = stress.result.timeline.map {
                    NoopDayRecord.StressPoint(time: Date(timeIntervalSince1970: TimeInterval($0.startTs + DaytimeStress.bucketSeconds / 2)),
                                              level: $0.level, masked: $0.maskedForActivity)
                }
                next.stressScoredHours = stress.result.hours.map {
                    NoopDayRecord.StressHour(start: Date(timeIntervalSince1970: TimeInterval($0.startTs)), level: $0.level,
                                             masked: $0.maskedForActivity)
                }
                next.stressLevel = stress.result.timeline.last(where: { $0.level != nil })?.level
                next.stressHours = stress.result.hours.map {
                    NoopDayRecord.StressStep(start: Date(timeIntervalSince1970: TimeInterval($0.startTs)),
                                             step: $0.level.map(NoopDayRecord.stressStep))
                }
            }
        }
        #if DEBUG
        if CommandLine.arguments.contains("--noop-ribbon-demo"), next.stressTimeline.allSatisfy({ $0.level == nil }) {
            let from = max(midnight.addingTimeInterval(6 * 3600), next.ribbonSleep?.end ?? midnight)
            next.stressTimeline = stride(from: from, to: now, by: 1800).enumerated().map { i, t in
                let workout = next.ribbonSessions.contains { t >= $0.start && t <= $0.end }
                return NoopDayRecord.StressPoint(time: t, level: workout ? nil : min(3, max(0, 0.6 + 0.9 * sin(Double(i) * 0.7) + Double(i) * 0.05)),
                                                 masked: workout)
            }
            next.stressScoredHours = next.stressTimeline.enumerated().filter { $0.offset % 2 == 0 }
                .map { NoopDayRecord.StressHour(start: $0.element.time, level: $0.element.level, masked: $0.element.masked) }
            next.stressPersonal = true
        }
        #endif

        let readings = BodyVitalSigns.readings(sourceRows: repo.vitalMetricRows,
                                               temperatureUnit: .celsius, now: now)
            .filter { Self.todayVitalKeys.contains($0.key) }
        let banded = readings.filter { $0.banding.band != .noData }
        next.vitalsBanded = banded.count
        next.vitalsOut = banded.filter { $0.banding.band == .outOfRange }.count
        next.vitals = NoopVital.designOrder.compactMap { key in
            readings.first { $0.key == key }.flatMap { NoopVital(reading: $0) }
        }

        if UserDefaults.standard.bool(forKey: "noop.energy.profileConfirmed"), profile.age > 0,
           let latest = await repo.exploreSeries(key: "fitness_age", source: "my-whoop", days: 60).last {
            next.fitnessAge = NoopDayRecord.FitnessAge(value: latest.value, chrono: profile.age)
        }

        next.energyConfirmed = UserDefaults.standard.bool(forKey: "noop.energy.profileConfirmed")
        let dayKey = cycleKey
        let day = repo.days.last { $0.day == dayKey }
        // Recovery belongs to the morning it was scored; strain to the present cycle; sleep to the present day's night.
        next.rings.recovery = isPast ? day?.recovery : day?.recovery ?? repo.days.last { $0.recovery != nil && $0.day >= Repository.localDayKey(midnight.addingTimeInterval(-86_400)) }?.recovery
        next.rings.strain = day?.strain
        if !isPast {
            // From the row recovery is scored from: a night with sleep but no HRV had no beat timing.
            // A wearable's first score needs more nights than the strap's, counted from its own.
            let wearable = await repo.wearableRecoveryHistory(day: dayKey)
            let young = wearable.flatMap { WatchRecovery.calibration(hrvHistory: $0, hasRecovery: next.rings.recovery != nil) }
            let nights = wearable == nil ? repo.chargeBaselines?.hrv.nValid : nil
            next.rings.recoveryGap = RecoveryScorer.gap(hasRecovery: next.rings.recovery != nil,
                                                        nightRecorded: day?.totalSleepMin != nil,
                                                        nightHasHrv: day?.avgHrv != nil,
                                                        calibrationNights: nights.flatMap { $0 < Baselines.minNightsSeed ? $0 : nil })
            if next.rings.recovery == nil {
                next.rings.recoveryGap = next.rings.recoveryGap ?? young
            } else if let young {
                next.rings.recoveryDrift = NoopRecoveryGapLine.text(young)
            } else {
                next.rings.recoveryDrift = await NoopRecoveryDrift.line(repo: repo, today: dayKey, charge: next.rings.recovery)
            }
        }
        if let night = next.rest.current, next.rest.needMin > 0 {
            next.rings.sleep = night.score.map { $0 / 100 } ?? night.asleepMin / next.rest.needMin
            next.rings.sleepMinutes = night.asleepMin
            next.rings.sleepRuns = night.runs
        }
        // Measured from the start of the cycle's own day, so a lagging cycle is not read as two hours old.
        next.energy = NoopCycleDay.energy(
            days: repo.days, key: dayKey,
            profile: UserProfile(weightKg: profile.weightKg, heightCm: profile.heightCm,
                                 age: Double(profile.age), sex: profile.sex,
                                 stepTicksPerStep: profile.stepTicksPerStep),
            now: now, isPast: isPast, sources: repo.energySources, calendar: calendar)

        if let written = UserDefaults(suiteName: WidgetSnapshot.suiteName)?
            .object(forKey: "coachBrief.widgetDate") as? Date,
           calendar.isDate(written, inSameDayAs: now) {
            next.briefWrittenAt = written
        }
        if let wake = next.ribbonSleep?.end {
            // Only the asleep stretches of naps since waking, split from the main night the way Sleep Need splits
            // them (`SleepNightDecode.napAsleepSpans`), so an hour in bed with half of it asleep refills for half.
            let (wakeTs, nowTs) = (Int(wake.timeIntervalSince1970), Int(now.timeIntervalSince1970))
            let naps = SleepNightDecode.napAsleepSpans(allSessions.filter { $0.endTs > wakeTs - 12 * 3600 && $0.startTs < nowTs },
                                                       habitualMidsleepSec: habitual)
                .filter { $0.start >= wakeTs && $0.end <= nowTs }
                .map { EnergyLevel.Span(start: Date(timeIntervalSince1970: TimeInterval($0.start)), end: Date(timeIntervalSince1970: TimeInterval($0.end))) }
            next.energyLevel = NoopEnergyLevel.make(record: next, charge: day?.recovery, naps: naps,
                                                    restingHR: next.vitals.first { $0.key == "rhr" }?.value ?? day?.restingHr.map(Double.init),
                                                    maxHR: profile.effortHRmax ?? Double(profile.hrMax), female: profile.sex == "female", now: now)
            if !isPast { next.ahead = NoopEnergyLevel.ahead(record: next, naps: naps, now: now) }
        }
        #if DEBUG
        if CommandLine.arguments.contains("--aura-energy-demo") {
            next.energyLevel = NoopEnergyLevel.demo(now: now)
        }
        #endif
        if isPast { next.dayEnd = now }
        next.loaded = true
        return next
    }

    /// The five signals the Vitals screen draws, by `BodyVitalSigns` key.
    static let todayVitalKeys: Set<String> = ["rhr", "hrv", "resp", "spo2", "skin"]
}

/// One Vitals card: the reading, the zone it was judged against and the scale the zone is drawn on,
/// following the final HTML's geometry (the band sits in the middle of a scale 0.8 of its width wider on
/// each side). The zone is the same one `VitalBands` used to call the value in or out — your own baseline
/// ± 2σ once it is trusted, the population range before that — so the dot and the count never disagree.
struct NoopVital: Equatable {
    let key: String
    let name: String
    let window: String
    let unit: String
    let decimals: Int
    let value: Double
    /// The personal baseline, only when the zone is personal. Nil draws no tick and no delta.
    let baseline: Double?
    let low: Double
    let high: Double
    let outside: Bool
    /// Which way is good: +1 higher, −1 lower, 0 neither (the HTML's `dir`).
    let direction: Int

    static let designOrder = ["rhr", "hrv", "resp", "spo2", "skin"]

    init?(reading: BodyVitalReading,
          fahrenheit: Bool = UnitPrefs.resolveTemperature(
              system: UnitSystem(rawValue: UserDefaults.standard.string(forKey: UnitPrefs.systemKey) ?? "") ?? .metric,
              override: UserDefaults.standard.string(forKey: UnitPrefs.temperatureKey) ?? "") == .fahrenheit) {
        guard let value = reading.value, reading.banding.band != .noData else { return nil }
        let absoluteSkin = reading.key == "skin" && VitalBands.isAbsoluteSkinTemp(value)
        switch reading.key {
        case "rhr": (name, window, unit, decimals, direction) = ("Resting heart rate", "overnight average", "bpm", 0, -1)
        case "hrv": (name, window, unit, decimals, direction) = ("HRV", "overnight variability", "ms", 0, 1)
        case "resp": (name, window, unit, decimals, direction) = ("Breathing rate", "overnight average", "/min", 1, 0)
        case "spo2": (name, window, unit, decimals, direction) = ("Blood oxygen", "overnight average", "%", 0, 0)
        case "skin":
            (name, unit, decimals, direction) = ("Skin temperature", fahrenheit ? "\u{00B0}F" : "\u{00B0}C", 1, 0)
            window = absoluteSkin ? "overnight average" : "deviation from your normal"
        default: return nil
        }
        // Skin temperature is stored in °C. In °F an absolute reading takes the +32 offset; a deviation
        // only scales, because the offset cancels in a difference.
        let toShown: (Double) -> Double = reading.key == "skin" && fahrenheit
            ? (absoluteSkin ? UnitFormatter.celsiusToFahrenheit : UnitFormatter.celsiusDeltaToFahrenheit)
            : { $0 }
        key = reading.key
        self.value = toShown(value)
        outside = reading.banding.band == .outOfRange
        if reading.banding.basis == .personal, let state = reading.personal, state.trusted {
            let reach = VitalBands.sigmaK * Baselines.sigma(state)
            baseline = toShown(state.baseline)
            low = toShown(state.baseline - reach)
            high = toShown(state.baseline + reach)
        } else {
            baseline = nil
            let population: ClosedRange<Double> = switch reading.key {
            case "rhr": 40...60
            case "hrv": 40...120
            case "resp": 12...20
            case "spo2": 95...100
            default: absoluteSkin ? 33...36 : (-0.6)...0.6
            }
            low = toShown(population.lowerBound)
            high = toShown(population.upperBound)
        }
    }

    /// The drawn scale: the HTML's band-plus-0.8-widths, stretched to keep the dot on the track.
    var scale: ClosedRange<Double> {
        let width = max(high - low, 1e-6)
        var lo = low - width * 0.8, hi = high + width * 0.8
        lo = min(lo, value - width * 0.15)
        hi = max(hi, value + width * 0.15)
        if key == "spo2" { hi = min(hi, 100) }
        return lo...max(hi, lo + 1e-6)
    }

    func fraction(_ x: Double) -> Double {
        let s = scale
        return min(1, max(0, (x - s.lowerBound) / (s.upperBound - s.lowerBound)))
    }

    func format(_ x: Double) -> String {
        let text = String(format: "%.\(decimals)f", locale: AppLanguage.activeLocale, abs(x))
        return (x < 0 && text.contains(where: { $0 != "0" && $0 != "." }) ? "\u{2212}" : "") + text
    }

    /// "−2 bpm vs baseline" / "at your baseline"; nil without a personal baseline.
    var delta: String? {
        guard let baseline else { return nil }
        let diff = value - baseline
        if abs(diff) < (high - low) * 0.12 { return String(localized: "at your baseline") }
        let sign = diff > 0 ? "+" : "\u{2212}"
        return String(localized: "\(sign)\(format(abs(diff))) \(unit.noopLocalized) vs baseline")
    }

    /// The chip reads blue when the value sits in the zone on its good side, grey when on the other.
    var deltaIsGood: Bool {
        guard let baseline, !outside else { return false }
        let diff = value - baseline
        return direction == 0 || (direction > 0 ? diff >= 0 : diff <= 0)
    }

    /// The HTML's count line, over the vitals that could be judged.
    static func summary(_ vitals: [NoopVital]) -> String? {
        guard !vitals.isEmpty else { return nil }
        let words = ["none", "one", "two", "three", "four", "five"]
        let out = vitals.filter(\.outside).count, inZone = vitals.count - out
        let lead = inZone.noopSpelled(words), outWord = out.noopSpelled(words)
        let capped = lead.noopCapitalizedFirst
        return String(localized: "\(capped) in your normal zone, \(outWord) outside it")
    }
}
#endif

#if os(iOS)
/// The Energy card's words and numbers for one engine summary, following the final HTML's five
/// designed readings (measured · learning · partial · steps · cold) and nothing in between. Shared by
/// Today's card and the Energy screen so the two cannot state different figures.
struct NoopEnergyReading: Equatable {
    enum Case: Equatable { case measured, learning, partial, steps, cold }
    struct Segment: Equatable { let fraction: Double; let kind: Kind }
    enum Kind: Equatable { case basal, active, basalSoft, activeSoft, hairline }

    let kind: Case
    let hero: String
    let heroNote: String
    let segments: [Segment]
    let legend: [(label: String, kind: Kind)]
    let projection: String
    let projectionIsLive: Bool
    let coverage: String
    /// Confidence chip label; nil when solid.
    let chip: String?
    let chipCalibrating: Bool
    /// The Energy screen's sentence under the hero; nil where the HTML's sentence names facts
    /// (an hour count, a gap's clock times) this reading cannot state.
    var lead: String? = nil
    /// The Energy screen's "What it read" rows: label, value, note.
    var rows: [(k: String, v: String, note: String)] = []

    static func == (a: Self, b: Self) -> Bool {
        a.kind == b.kind && a.hero == b.hero && a.heroNote == b.heroNote && a.projection == b.projection
            && a.coverage == b.coverage && a.chip == b.chip
    }

    /// Nil when the profile is unconfirmed or the engine produced nothing it can defend.
    /// `past` is a finished day: the whole of it has elapsed and nothing more can be worn into it.
    /// `since` is the midnight the present cycle began; before an earlier day's midnight (after midnight,
    /// before the night) the hours run from there and the words name that day.
    static func make(_ summary: DailyEnergySummary?, confirmed: Bool, past: Bool = false, since: Date? = nil,
                     now: Date = Date(), calendar: Calendar = .current) -> NoopEnergyReading? {
        guard confirmed, let s = summary else { return nil }
        let midnight = calendar.startOfDay(for: now)
        let start = min(since ?? midnight, midnight)
        let lagging = !past && start < midnight
        let sinceMidnight = lagging
            ? String(localized: "since \(start.formatted(.dateTime.weekday(.wide))) midnight") : String(localized: "since midnight")
        let elapsedH = past ? 24 : now.timeIntervalSince(start) / 3600
        switch s.source {
        case .profileOnly:
            guard let bmr = s.estimatedBMR24h, bmr > 0 else { return nil }
            if past {
                return .init(kind: .cold, hero: String(localized: "about \(grouped(tens(bmr)))"),
                             heroNote: "modelled for a full day at rest, from your profile",
                             segments: [.init(fraction: 1, kind: .hairline)],
                             legend: [("modelled basal, nothing measured", .hairline)],
                             projection: "No projection for a day that is over.",
                             projectionIsLive: false,
                             coverage: "Nothing was recorded on this day, so the figure is a model from your profile.",
                             chip: "not measured", chipCalibrating: true,
                             lead: "Nothing measured this day. What is here is what a body your height, weight, age and sex spends doing nothing at all.",
                             rows: [("Read from", "Your profile only", "height, weight, age, sex. Nothing else is read"),
                                    ("How much of the day it saw", "None of it", "which is why the figure is a model and says so"),
                                    ("Unattributed heart rate", "\u{2014}", "no heart rate was recorded this day")])
            }
            return .init(kind: .cold, hero: String(localized: "about \(grouped(tens(bmr)))"),
                         heroNote: "modelled for a full day at rest, from your profile",
                         segments: [.init(fraction: 1, kind: .hairline)],
                         legend: [("modelled basal, nothing measured", .hairline)],
                         projection: "No projection. There is nothing measured to project from, and Aura would rather say so than draw a line through one number.",
                         projectionIsLive: false,
                         coverage: "Wear your device for a day and this becomes a reading rather than a model. Nothing here is waiting on a setting.",
                         chip: "no measured day yet", chipCalibrating: true,
                         lead: "Nothing has measured today yet. What is here is the one figure Aura can always stand behind: what a body your height, weight, age and sex spends doing nothing at all.",
                         rows: [("Read from", "Your profile only", "height, weight, age, sex. Nothing else is read"),
                                ("How much of the day it saw", "None of it", "which is why the figure is a model and says so"),
                                ("Unattributed heart rate", "\u{2014}", "there is no heart rate recorded today"),
                                ("The forecast\u{2019}s width", "\u{2014}", "no forecast is offered at all, rather than one with a width nobody could use")])
        case .stepsEstimate:
            guard let total = s.totalBurnedSoFar, total > 0 else { return nil }
            let band = (s.uncertaintyFraction ?? 0.30)
            let basal = s.basalBurnedSoFar ?? 0, active = s.activeBurnedSoFar ?? 0
            let projection = s.projectedRangeKcal.map {
                String(localized: "Heading for \(fifties($0.lowerBound)) to \(fifties($0.upperBound)) by midnight, on the same steps.")
            }
            return .init(kind: .steps,
                         hero: "\(fifties(total * (1 - band)))\u{2013}\(fifties(total * (1 + band)))",
                         heroNote: "a range, because steps are all it had to go on",
                         segments: split(basal, active, soft: true),
                         legend: [("basal, modelled", .basalSoft), ("active, from steps", .activeSoft)],
                         projection: projection ?? "",
                         projectionIsLive: projection != nil,
                         coverage: "Your phone counted the walking. Aura will not show you that count, and it is not a target \u{2014} it is only an input to this estimate.",
                         chip: "steps only", chipCalibrating: true,
                         lead: "No heart rate today, so the day is modelled from your phone\u{2019}s step data. That is a shape of a day rather than a measurement of one, and it is stated as a range.",
                         rows: [("Read from", "Your phone\u{2019}s step data", "named as a source. The count itself is never displayed"),
                                ("Unattributed heart rate", "\u{2014}", "no heart rate was recorded today, so there is none to attribute"),
                                ("The forecast\u{2019}s width", "\u{00B1}\(Int((band * 100).rounded()))%", "the widest band Aura will publish; below this it stops being a reading")])
        case .appleSplit, .strapWornTime, .mixed:
            guard let total = s.totalBurnedSoFar, total > 0 else { return nil }
            let measuredH = (s.coverage.overall ?? 1) * elapsedH
            var basal = s.basalBurnedSoFar ?? 0, active = s.activeBurnedSoFar ?? 0
            var hasSplit = s.basalBurnedSoFar != nil && s.activeBurnedSoFar != nil && basal + active > 0
            // The strap writes one whole-day total. Without a split, a midnight-to-now total reads as
            // "what I did", when most of it is the body at rest (sleep included). Split it with the
            // profile's modelled resting rate over the measured hours, and say that it is modelled.
            var modelledSplit = false
            if !hasSplit, let bmr = s.estimatedBMR24h, bmr > 0, measuredH > 0 {
                basal = min(total, bmr * measuredH / 24)
                active = max(0, total - basal)
                hasSplit = true
                modelledSplit = true
            }
            let missed = Int((elapsedH - measuredH).rounded())
            let seen = hoursWord(measuredH), all = hoursWord(elapsedH)
            let partial = missed >= 2
            let projection: String?
            if let r = s.projectedRangeKcal {
                projection = partial
                    ? String(localized: "Heading for \(fifties(r.lowerBound)) to \(fifties(r.upperBound)) by midnight \u{2014} a wider range than usual, because it saw less of today.")
                    : String(localized: "Heading for \(fifties(r.lowerBound)) to \(fifties(r.upperBound)) by midnight, if the rest of the evening looks like the rest of your week.")
            } else { projection = lagging ? String(localized: "No forecast tonight: this day runs until you sleep.") : nil }
            let coverage: String
            switch missed {
            case ..<1: coverage = String(localized: "\(capitalized(seen)) of the \(all) hours \(sinceMidnight) were measured.")
            case 1: coverage = String(localized: "\(capitalized(seen)) of the \(all) hours \(sinceMidnight) were measured. The other one counts your resting rate only; movement in it is not in the figure.")
            default: coverage = String(localized: "\(capitalized(seen)) of the \(all) hours \(sinceMidnight) were measured. The other \(hoursWord(Double(missed))) count your resting rate only; movement in them is not in the figure.")
            }
            let covPct = String(localized: "\(Int(((s.coverage.overall ?? 1) * 100).rounded()))%")
            let width = s.uncertaintyFraction.map { "\u{00B1}\(Int(($0 * 100).rounded()))%" }
            let unattributed = Self.minutes(s.unresolvedElevatedHRSeconds)
            let source: (String, String) = s.source == .appleSplit
                ? ("Apple Health", "") : ("Your device", partial || s.source == .mixed ? "" : "by worn time, with Apple Health as the fallback")
            let rows: [(k: String, v: String, note: String)] = partial
                ? [("Read from", source.0, source.1),
                   ("How much of the day it saw", covPct, "and the band widens as it falls"),
                   ("Unattributed heart rate", unattributed, ""),
                   (String(localized: "The forecast\u{2019}s width"), width ?? "\u{2014}", width == nil ? "" : String(localized: "wider today than on a full day, by the coverage term"))]
                : [("Read from", source.0, source.1),
                   ("How much of the day it saw", covPct, "stated in hours on the card; the percentage lives here"),
                   ("Unattributed heart rate", unattributed, "elevated and not matched to a session, so it is counted as active and named here"),
                   projection != nil && width != nil
                    ? ("The forecast\u{2019}s width", width!, "widens as coverage falls")
                    : ("The forecast\u{2019}s width", "\u{2014}", "no forecast yet, so there is no width to state")]
            return .init(kind: partial ? .partial : (s.projectedRangeKcal == nil ? .learning : .measured),
                         hero: grouped(tens(total)),
                         heroNote: partial
                            ? String(localized: "resting for every hour, movement from the \(seen) hours it saw")
                            : modelledSplit
                                ? (active < 25
                                   ? String(localized: "\(sinceMidnight), sleep included. Almost all of it is your body at rest, about \(grouped(tens(basal / max(measuredH, 1)))) an hour")
                                   : String(localized: "\(sinceMidnight), sleep included. About \(grouped(tens(active))) of it is movement; the rest is your body at rest"))
                                : String(localized: "\(sinceMidnight), sleep included: resting and active together"),
                         segments: hasSplit ? split(basal, active, soft: modelledSplit) : [],
                         legend: hasSplit
                            ? (modelledSplit
                               ? [(String(localized: "resting \u{2248}\(grouped(tens(basal)))"), .basalSoft), (String(localized: "moving \u{2248}\(grouped(tens(active)))"), .activeSoft)]
                               : [(String(localized: "resting \(grouped(tens(basal)))"), .basal), (String(localized: "moving \(grouped(tens(active)))"), .active)])
                            : [],
                         projection: projection ?? "",
                         projectionIsLive: s.projectedRangeKcal != nil,
                         coverage: coverage,
                         chip: partial ? String(localized: "\(seen) of \(all) hours") : nil,
                         chipCalibrating: false,
                         lead: !partial && missed == 1
                            ? String(localized: "Measured by your device, which you have worn for all but one hour of the day so far.") : nil,
                         rows: rows)
        }
    }

    private static func split(_ basal: Double, _ active: Double, soft: Bool) -> [Segment] {
        let total = max(1, basal + active)
        return [.init(fraction: basal / total, kind: soft ? .basalSoft : .basal),
                .init(fraction: active / total, kind: soft ? .activeSoft : .active)]
    }

    /// "1 h 10 m", "24 m" — the HTML's unattributed-time format.
    static func minutes(_ seconds: Int) -> String {
        let m = max(0, seconds) / 60
        return m >= 60 ? "\(m / 60) h \(m % 60) m" : "\(m) m"
    }

    static func tens(_ v: Double) -> Int { Int((v / 10).rounded()) * 10 }
    static func grouped(_ v: Int) -> String { v.formatted(.number.grouping(.automatic)) }
    static func fifties(_ v: Double) -> String { grouped(Int((v / 50).rounded()) * 50) }

    private static let words = ["no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine",
        "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen",
        "eighteen", "nineteen", "twenty", "twenty-one", "twenty-two", "twenty-three", "twenty-four"]
    static func hoursWord(_ h: Double) -> String {
        Int(h.rounded()).noopSpelled(words)
    }
    private static func capitalized(_ s: String) -> String { s.noopCapitalizedFirst }
}

private struct AuraDayStoreKey: EnvironmentKey { static let defaultValue: NoopDayStore? = nil }

extension EnvironmentValues {
    /// The shell's day store, for screens that read today without owning it: a Share button when it
    /// opens, Biscuit picking its coat. Optional, so a screen shown outside the shell (a preview, the
    /// debug lab) goes without the day rather than crashing.
    var auraDayStore: NoopDayStore? {
        get { self[AuraDayStoreKey.self] }
        set { self[AuraDayStoreKey.self] = newValue }
    }
}
#endif
