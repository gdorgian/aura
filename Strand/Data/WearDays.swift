import Foundation
import Observation
import StrandFitness

/// The wear-day streak (`WearDayStreak`) as the You page draws it. Made after a strap sync that brought
/// something new and when Aura comes to the front, and kept until the next one: the page reads this one value
/// and runs no query when it opens.
@MainActor @Observable
final class WearDays {
    static let shared = WearDays()

    /// nil until the first reading is made, or with no store.
    private(set) var shown: Shown?
    /// Every day of the last reading, oldest first, for the progression (`WearRun`). No view reads it.
    @ObservationIgnored private(set) var history: [WearDayStreak.WeekDay] = []
    /// Seconds of heart data today and the sync the last reading was made against, for the streak-at-risk state
    /// (`NoopProgressStore.atRiskShare`). No view reads them.
    @ObservationIgnored private(set) var todaySeconds = 0
    @ObservationIgnored private(set) var syncedThrough: Date?
    /// Moves when `history` changes, so the progression re-reads it (`NoopProgressStore`). No view reads it.
    private(set) var revision = 0

    /// Days read back. The progression carries a longer run past it (`WearRun.Seed`).
    nonisolated static let historyDays = 400

    /// Seconds of heart rate per final day (by day key) and the ids they were read from. No view reads them.
    /// v2: the first key also kept days cached mid-day at the worn bar, so it is dropped once.
    nonisolated static let secondsKey = "noop.wearDays.seconds.v2"
    nonisolated private static let oldSecondsKey = "noop.wearDays.seconds"
    nonisolated private static let idsKey = "noop.wearDays.ids"
    @ObservationIgnored private var seconds: [String: Int]?
    @ObservationIgnored private var ids: [String] = []
    @ObservationIgnored private var making = false
    /// A reading asked for while one was being made, with its sync state: made once that one ends.
    @ObservationIgnored private var askedAgain: (syncedThrough: Date?, backfilling: Bool)?
    /// The local day the last reading was made on.
    @ObservationIgnored private var madeOn: Date?
    /// The days read back from `madeOn`, with their keys, made once a day.
    @ObservationIgnored private var span: (days: [Date], keys: [String]) = ([], [])

    /// Monday first, as the week row.
    nonisolated static var calendar: Calendar { var c = Calendar.current; c.firstWeekday = 2; return c }

    /// Makes the reading. A day's count is kept only once it is final: ended before a completed sync that was
    /// not backfilling. With no sync at all (no strap), a worn day is final once the day after it has ended.
    /// Every other day (today, and the days the strap has not handed over yet, usually one or two) is counted
    /// again each time, so the flame ends with the whole day. `syncedThrough` is the last completed sync, nil when none;
    /// `backfilling` says a sync is still handing history over. `onlyIfNewDay` skips it when a reading was already
    /// made today (a sync with nothing new).
    func make(repo: Repository, syncedThrough: Date?, backfilling: Bool, onlyIfNewDay: Bool = false,
              now: Date = Date()) async {
        let cal = Self.calendar
        let today = cal.startOfDay(for: now)
        guard !(onlyIfNewDay && madeOn == today) else { return }
        guard !making else { askedAgain = (syncedThrough, backfilling); return }
        making = true
        defer { making = false }

        if madeOn != today || span.days.isEmpty {
            let days: [Date] = (0..<Self.historyDays).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: today) }
            span = (days, days.map(Repository.localDayKey))
        }
        let (days, keys) = span
        func end(_ day: Date) -> Date { cal.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400) }
        func window(_ day: Date) -> ClosedRange<Int> {
            Int(day.timeIntervalSince1970)...(Int(end(day).timeIntervalSince1970) - 1)
        }
        let defaults = UserDefaults.bookkeeping(moving: [])
        if seconds == nil {
            seconds = defaults.dictionary(forKey: Self.secondsKey) as? [String: Int] ?? [:]
            defaults.removeIfPresent(forKey: Self.oldSecondsKey)
            ids = defaults.stringArray(forKey: Self.idsKey) ?? []
        }
        var known = seconds ?? [:]
        var asked = days.indices.filter { known[keys[$0]] == nil }
        guard var read = await repo.heartSeconds(in: asked.map { window(days[$0]) }) else { return }
        if read.ids != ids, asked.count < days.count {
            // Another strap: the kept days were read from other ids, so read every day again.
            known = [:]
            asked = Array(days.indices)
            guard let again = await repo.heartSeconds(in: asked.map { window(days[$0]) }) else { return }
            read = again
        }
        let yesterday = cal.date(byAdding: .day, value: -1, to: today) ?? today
        var counted: [String: Int] = [:]
        for (i, s) in zip(asked, read.seconds) {
            counted[keys[i]] = s
            let final = if let syncedThrough { !backfilling && end(days[i]) <= syncedThrough }
                        else { Double(s) >= WearDayStreak.wornSeconds && end(days[i]) <= yesterday }
            if final { known[keys[i]] = s }
        }
        let inSpan = Set(keys)
        known = known.filter { inSpan.contains($0.key) }
        seconds = known
        ids = read.ids
        defaults.setIfChanged(known, forKey: Self.secondsKey)
        defaults.setIfChanged(read.ids, forKey: Self.idsKey)

        var coverage: [Date: Double] = [:]
        for i in days.indices { coverage[days[i]] = Double(counted[keys[i]] ?? known[keys[i]] ?? 0) }
        let reading = WearDayStreak.reading(coverage: coverage, syncedThrough: syncedThrough ?? now, today: now, calendar: cal)
        let next = Shown(reading, coverage: coverage, today: today, calendar: cal)
        if shown != next { shown = next }
        if history != reading.history { history = reading.history; revision += 1 }
        todaySeconds = Int(coverage[today] ?? 0)
        self.syncedThrough = syncedThrough
        madeOn = today

        if let again = askedAgain {
            askedAgain = nil
            making = false
            await make(repo: repo, syncedThrough: again.syncedThrough, backfilling: again.backfilling, now: Date())
        }
    }

    /// What the streak card draws, with every word and date already made, so its body formats nothing.
    struct Shown: Equatable, Sendable {
        struct Day: Equatable, Sendable {
            let date: Date
            /// "M", "T" ...
            let letter: String
            let state: WearDayStreak.Day
            let isToday: Bool
            /// "Monday, worn".
            let spoken: String
            /// Seconds of heart data that day, for the tile's flame.
            let seconds: Double
            /// "18", shown on the days ahead.
            let number: String
        }
        /// The plain count of worn days, before freezes and repair; the progression's run replaces it once read.
        let current: Int
        let best: Int
        let week: [Day]

        /// `coverage`: seconds of heart data by local day start, as the reading was made from.
        init(_ r: WearDayStreak.Reading, coverage: [Date: Double] = [:], today: Date, calendar: Calendar) {
            current = r.current
            best = r.best
            week = r.week.map { (d) -> Day in
                let isToday = calendar.isDate(d.date, inSameDayAs: today)
                let state: String = switch d.day {
                case .worn: String(localized: "worn")
                case .missed: String(localized: "missed")
                case .pending: isToday ? String(localized: "today") : String(localized: "not synced yet")
                case .upcoming: String(localized: "ahead")
                case .beforeStart: String(localized: "before the streak")
                }
                let name = d.date.formatted(.dateTime.weekday(.wide))
                return Day(date: d.date, letter: NoopWeekdayText.initial(of: d.date), state: d.day,
                           isToday: isToday, spoken: "\(name), \(state)", seconds: coverage[d.date] ?? 0,
                           number: d.date.formatted(.dateTime.day()))
            }
        }
    }
}
