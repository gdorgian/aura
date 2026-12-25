#if os(iOS)
import Foundation
import Observation
import StrandFitness
import WhoopStore

/// The year bar as its screens read it: the kept record, and the count made from the days. The days are read once per
/// change of data and counted off the main thread; nothing but the record is stored.
@MainActor
@Observable
final class NoopYearBarStore {
    static let shared = NoopYearBarStore()
    static let sectionID = "year-bar"

    private(set) var record: YearBarRecord?
    private(set) var read: NoopYearBarRead?
    /// From the lock until its sheet is away.
    private(set) var justLocked = false
    /// What the pictures show in place of the wearer's own (`NoopYearBarDemo`); nothing is written while it is set.
    var demo: Demo?

    struct Demo {
        var record: YearBarRecord?
        var read: NoopYearBarRead
    }

    @ObservationIgnored private var inputs: (key: String, value: YearBarInputs)?
    @ObservationIgnored private var readFor: String?
    @ObservationIgnored private var loading: Task<Void, Never>?

    private init() { record = YearBarRecord.load() }

    var shownRecord: YearBarRecord? { demo.map(\.record) ?? record }
    var shownRead: NoopYearBarRead? { demo?.read ?? read }

    /// The wearer's date today.
    static var today: YearBarDay { YearBarDay(Date()) }

    // MARK: What Today asks

    /// What the card on Today is.
    enum Card: Equatable {
        case none
        /// Seen but not locked: the way back in, until 31 January.
        case invite
        /// Locked, the days not counted yet.
        case waiting
        case week, direction, number, checkIn, year, reached
    }

    var card: Card {
        guard let record = shownRecord, record.goal != .water || demo != nil || NoopHydration.on else { return .none }
        let today = demo?.read.today ?? Self.today
        guard record.year == today.year else { return .none }
        guard record.locked else { return today.month == 1 && (record.shownOn ?? record.closedOn) != nil ? .invite : .none }
        guard let standing = shownRead?.standing else { return .waiting }
        guard record.bar != nil else {
            if standing.number != nil { return .number }
            return record.weekly != nil ? .week : .direction
        }
        if standing.checkIn != nil { return .checkIn }
        return standing.reached ? .reached : .year
    }

    /// Whether anything of it can show today, so nothing is read in a year without one.
    var wanted: Bool {
        let today = Self.today
        guard let record, record.year == today.year else { return today.month == 1 }
        return record.locked || today.month == 1
    }

    /// Moves when the days, the date or the record may have changed.
    func token(_ repo: Repository) -> String {
        "\(dataKey(repo))|\(repo.loaded)|\(record?.lockedAt ?? 0)|\(record?.bar ?? 0)|\(record?.lastCheckIn ?? "")|\(record?.closedOn ?? "")"
    }

    /// Whether the wearer's last sleep belongs to today: past midnight and not yet slept, the sheet waits.
    static func waiting(now: Date = Date()) -> Bool {
        NoopCycleDay.day(for: now) != Repository.localDayKey(now)
            || Calendar.current.component(.hour, from: now) < Repository.logicalDayRolloverHour
    }

    var isDue: Bool { YearBarMath.isDue(today: Self.today, waiting: Self.waiting(), record: record) }

    // MARK: Reading

    private func dataKey(_ repo: Repository) -> String {
        "\(NoopWorkoutList.seq(repo))|\(NoopHydration.on ? repo.hydrationSeq : -1)|\(Self.today.key)"
    }

    func load(_ repo: Repository) async {
        // One at a time, so an older read never lands over a newer one.
        while let loading { await loading.value }
        let key = token(repo)
        guard demo == nil, wanted, repo.loaded, key != readFor else { return }
        let task = Task {
            await reload(repo, key: key)
            loading = nil
        }
        loading = task
        await task.value
    }

    private func reload(_ repo: Repository, key: String) async {
        let data = dataKey(repo)
        // The nights' own times cost a decode each, so they are read only for what needs them.
        let needs = YearBarMath.reads(today: Self.today, record: record)
        let inputsKey = "\(data)|\(needs)"
        let days: YearBarInputs
        if let inputs, inputs.key == inputsKey { days = inputs.value } else {
            days = await Self.inputs(repo, today: Self.today, onsets: needs.onsets, choosing: needs.steps)
            inputs = (inputsKey, days)
        }
        fixLimit(days)
        let today = Self.today, waterOn = NoopHydration.on
        var kept: YearBarRecord?, made: NoopYearBarRead
        // A bar locked or moved meanwhile is counted again.
        repeat {
            let now = record
            kept = now
            made = await Task.detached(priority: .userInitiated) {
                NoopYearBarRead.make(days, today: today, record: now, waterOn: waterOn)
            }.value
        } while record != kept
        readFor = key
        if made != read { read = made }
    }

    /// An easy-day direction chosen in the first days gets its limits as soon as there are enough days, and keeps them.
    private func fixLimit(_ days: YearBarInputs) {
        guard let kept = record, kept.locked, !kept.hasLimit, let goal = kept.goal,
              let limit = YearBarMath.limit(goal, inputs: days) else { return }
        change { $0.limit = limit }
    }

    /// Last year and this one, by day. The rows come from the store, not from `repo.days`, which may hold only the
    /// latest months; a day that is in `repo.days` reads as it does there.
    private static func inputs(_ repo: Repository, today: YearBarDay, onsets: Bool, choosing: Bool) async -> YearBarInputs {
        // One day more, for an easy 1 January after a hard 31 December.
        let from = YearBarDay(today.year - 1, 1, 1).adding(-1).key, to = today.key
        var rows: [[DailyMetric]] = [repo.days.filter { $0.day >= from && $0.day <= to }]
        var logged = Set<String>()
        if let store = await repo.storeHandle() {
            var seen = Set<String>()
            for id in repo.importedReadIds + repo.computedReadIds + Repository.historyFillSources + [Repository.appleHealthSource]
            where seen.insert(id).inserted {
                rows.append((try? await store.dailyMetrics(deviceId: id, from: from, to: to)) ?? [])
            }
            if NoopHydration.on {
                for key in [HydrationStore.key, HydrationStore.importedKey] {
                    let series = (try? await store.metricSeries(deviceId: HydrationStore.sourceId, key: key, from: from, to: to)) ?? []
                    logged.formUnion(series.lazy.filter { $0.value > 0 }.map(\.day))
                }
            }
        }
        let hits = NoopHydration.on ? await TrophyWater.hitDays(repo, now: Date()).map(Repository.localDayKey) : []
        let start = Int((Repository.dayKeyDate(from) ?? .distantPast).timeIntervalSince1970)
        let sessions = NoopGoalsStore.sessions(await NoopWorkoutList.rows(repo).filter { $0.startTs >= start }, climb: nil)
        let steps = choosing ? await repo.resolvedSteps(from: from, to: YearBarDay(today.year - 1, 12, 31).key).points : []
        var nights: [CachedSleepSession] = []
        var habitual: Int?
        if onsets {
            let days = today.number - YearBarDay(today.year - 1, 1, 1).number + 2
            nights = await repo.allSleepSessions(days: days)
            habitual = await repo.habitualMidsleepSec()
        }
        let read = rows, drunk = logged, enough = hits, sleeps = nights, midsleep = habitual
        return await Task.detached(priority: .utility) {
            var out = YearBarInputs()
            for list in read {
                for d in list {
                    guard let day = YearBarDay(key: d.day) else { continue }
                    if let m = d.totalSleepMin, m > 0, out.asleepMin[day] == nil { out.asleepMin[day] = m }
                    if let s = d.strain, out.strain[day] == nil { out.strain[day] = s }
                }
            }
            for key in drunk { if let day = YearBarDay(key: key) { out.water[day] = 0 } }
            for key in enough { if let day = YearBarDay(key: key), key >= from, key <= to { out.water[day] = 1 } }
            out.sessions = sessions.map {
                YearBarInputs.Session(day: YearBarDay($0.start), hours: $0.durationS / 3600, metres: $0.distanceM, sport: $0.sport)
            }
            for p in steps { if let day = YearBarDay(key: p.day) { out.steps[day] = p.value } }
            if !sleeps.isEmpty {
                var cal = Calendar(identifier: .gregorian)
                cal.timeZone = .current
                let start = cal.date(from: DateComponents(year: today.year - 1, month: 1, day: 1)) ?? .distantPast
                let end = cal.date(from: DateComponents(year: today.year + 1, month: 1, day: 1)) ?? .distantFuture
                let span = DateInterval(start: start, end: end)
                for n in NoopYearRecap.yearSleep(sleeps, habitualMidsleepSec: midsleep, span: span, year: span, calendar: cal).nights {
                    out.onset[YearBarDay(n.wake)] = NoopYearRecap.minutesAfterNoon(n.onset, calendar: cal)
                }
            }
            return out
        }.value
    }

    // MARK: Changing it

    private func change(begins: Bool = false, _ edit: (inout YearBarRecord) -> Void) {
        // The process that restored a backup still holds the old record.
        guard demo == nil, !LiveStoreReplacement.landed,
              var next = YearBarRecord.editing(record, on: Self.today, begins: begins) else { return }
        edit(&next)
        guard next != record else { return }
        next.save()
        record = next
    }

    /// Delete my account: the bar leaves memory with the settings that held it.
    func forget() {
        record = nil
        read = nil
        inputs = nil
        readFor = nil
        justLocked = false
    }

    /// The sheet is up: it does not open by itself again this year. Its card is on Today from here on, so the way back
    /// is there even when the app is closed over the open sheet.
    func shown() {
        let first = record?.year != Self.today.year || record?.shownOn == nil
        change(begins: true) { if $0.shownOn == nil { $0.shownOn = Self.today.key } }
        if first { place() }
    }

    /// Closed without a lock: one card stays on Today until 31 January.
    func closed() {
        guard record?.year != Self.today.year || record?.locked != true else { return }
        change(begins: true) { $0.closedOn = Self.today.key }
    }

    /// The bar was locked and its sheet has gone: the card may show what is lit of it.
    func seen() { if justLocked { justLocked = false } }

    func lock(_ offer: NoopYearBarRead.Offer, height: YearBarHeight?, weekly: Bool) {
        justLocked = true
        change(begins: true) {
            $0.goal = offer.goal
            $0.limit = offer.limit
            $0.lockedOn = Self.today.key
            $0.lockedAt = Date().timeIntervalSince1970
            $0.bar = weekly ? nil : height?.value
            $0.weekly = weekly ? height.map { Int($0.value) } : nil
        }
    }

    /// The first number, picked on the day it came or later.
    func setNumber(_ value: Double) {
        change {
            $0.bar = value
            $0.numberOn = Self.today.key
        }
    }

    /// The check-in is seen, with the bar moved or not.
    func checkedIn(_ key: String, bar: Double? = nil) {
        change {
            $0.lastCheckIn = max($0.lastCheckIn ?? "", key)
            guard let bar, let old = $0.bar, old != bar else { return }
            $0.moves.append(.init(on: Self.today.key, from: old, to: bar))
            $0.bar = bar
        }
    }

    /// Puts the card under Today's stack: after the header, or first on a page without one. Only the first time there
    /// is a card this year, so one taken off stays off.
    private func place() {
        guard demo == nil else { return }
        NoopPageLayout.place(Self.sectionID, page: "today", catalog: NoopAct2Screens.todaySections,
                             after: NoopAgesPlanTodayCard.heroes + ["heart-big"])
    }
}
#endif
