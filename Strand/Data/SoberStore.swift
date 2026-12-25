import Foundation
import Observation
import StrandAnalytics
import WhoopStore

// MARK: - Sober's own records (22 Dec 2026)
//
// Beside the counter and slip rows (`DetoxLog`), each counter has one row with what the wearer wrote for it, and every
// urge is a row saved the moment it is tapped. Both are rows of the day log, so backups and Delete everything carry
// them, and both are quiet: `Repository.logEntries` leaves them out, only this file reads them.

/// What the wearer wrote and chose for one counter or cut-down goal: the reason, what to do instead, who to reach, and since
/// 23 Dec 2026 its pack, hard hour and treat.
struct SoberPlan: Codable, Equatable {
    struct Person: Codable, Equatable {
        var name: String
        var phone: String
    }

    /// Something the wearer saves for, out of the money kept.
    struct Treat: Codable, Equatable {
        var name: String
        var price: Double
        var currency: String?
    }

    var version = 1
    var reason: String?
    var plan: String?
    var person: Person?
    /// The reason may stand on the back of this counter's chips. Off until the wearer allows it.
    var reasonOnChips: Bool?
    /// The habit pack the wearer gave this counter (`SoberPack`), and the kind of drug (`SoberDrug`). Kept as words, so a
    /// name from a later Aura never makes the whole note unreadable.
    var pack: String?
    var drug: String?
    /// When it is hardest: the hour three hard ones begin (`SoberHard`).
    var hour: Int?
    var treat: Treat?
    /// A smoking counter that counted vapes from the start was asked whether vaping should have its own.
    var vapeAsked: Bool?
    /// Since when the counter is on a break; nil when it is not (`SoberStore.Shown.resting`).
    var resting: Int?

    var isEmpty: Bool {
        reason == nil && plan == nil && person == nil && pack == nil && drug == nil && hour == nil && treat == nil && vapeAsked == nil && resting == nil
    }
    /// Something the wearer wrote, apart from what they only chose.
    var hasNotes: Bool { reason != nil || plan != nil || person != nil || treat != nil }

    static func id(counter: String) -> String { DetoxLog.planItem + "-" + counter }

    init(reason: String? = nil, plan: String? = nil, person: Person? = nil) {
        self.reason = reason
        self.plan = plan
        self.person = person
    }

    init?(row: LogEntryRow) {
        guard row.item == DetoxLog.planItem, let note = row.note,
              let plan = try? JSONDecoder().decode(SoberPlan.self, from: Data(note.utf8)) else { return nil }
        self = plan
    }

    /// The notes in `rows`, by the id of their counter or goal.
    static func byCounter(_ rows: [LogEntryRow]) -> [String: SoberPlan] {
        let prefix = id(counter: "").count
        return Dictionary(rows.compactMap { row in SoberPlan(row: row).map { (String(row.id.dropFirst(prefix)), $0) } }, uniquingKeysWith: { a, _ in a })
    }

    func row(counter: LogEntryRow, now: Int) -> LogEntryRow? {
        guard let data = try? JSONEncoder().encode(self), let note = String(data: data, encoding: .utf8) else { return nil }
        return LogEntryRow(id: Self.id(counter: counter.id), deviceId: LogBook.deviceId, item: DetoxLog.planItem, day: counter.day,
                           source: LogBook.Source.sheet.rawValue, note: note, createdAt: now, editedAt: now)
    }
}

/// One urge: `note` = the counter's target key, `start` = the tap, `end` = when it was closed, `unit` = what set it off and
/// what helped ("stress|moving"),
/// `answer` = it passed (true), had some (false) or left open (nil). It never resets a count: a slip row does.
enum SoberUrge {
    enum Trigger: String, CaseIterable, Identifiable {
        case stress, people, bored, tired
        var id: String { rawValue }
        var title: String {
            switch self {
            case .stress: "Stress"
            case .people: "With people"
            case .bored: "Bored"
            case .tired: "Tired"
            }
        }
    }

    /// What the wearer did when it passed.
    enum Help: String, CaseIterable, Identifiable {
        case breathing, moving, leaving, someone
        var id: String { rawValue }
        var title: String {
            switch self {
            case .breathing: "Breathing"
            case .moving: "Moving"
            case .leaving: "Leaving the place"
            case .someone: "Someone"
            }
        }
    }

    /// The two answers in an urge row's `unit`.
    static func said(_ row: LogEntryRow) -> (trigger: Trigger?, helped: Help?) {
        let parts = (row.unit ?? "").split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        return (parts.first.flatMap(Trigger.init), parts.count > 1 ? Help(rawValue: parts[1]) : nil)
    }

    static func unit(_ trigger: Trigger?, _ helped: Help?) -> String? {
        guard let helped else { return trigger?.rawValue }
        return (trigger?.rawValue ?? "") + "|" + helped.rawValue
    }

    /// An urge left open is the one in front for this long.
    static let openFor = 3_600

    static func row(_ target: DetoxLog.Target, at now: Date, day: String) -> LogEntryRow {
        let start = Int(now.timeIntervalSince1970)
        return LogEntryRow(id: DetoxLog.urgeItem + "-" + UUID().uuidString, deviceId: LogBook.deviceId, item: DetoxLog.urgeItem,
                           day: day, start: start, source: LogBook.Source.sheet.rawValue, note: target.key, createdAt: start)
    }

    /// An urge's own number, for its banner: the row's id without the word for what it is.
    static func number(_ id: String) -> String { id.replacingOccurrences(of: DetoxLog.urgeItem + "-", with: "") }

    /// The target of the newest urge still open at `now`.
    static func open(_ rows: [LogEntryRow], now: Int) -> String? {
        rows.filter { $0.item == DetoxLog.urgeItem && $0.end == nil && $0.answer == nil && (($0.start ?? 0)...(($0.start ?? 0) + openFor)).contains(now) }
            .max { ($0.start ?? 0) < ($1.start ?? 0) }?.note
    }
}

/// The counters as the Sober page and Today's card show them. Read again when a counter, a slip or a food changes.
@MainActor
@Observable
final class SoberStore {
    static let shared = SoberStore()

    struct Shown: Equatable {
        /// The one in front first: an open urge, then the newest. Counters still to begin come last.
        var counters: [DetoxLog.State] = []
        var plans: [String: SoberPlan] = [:]
        /// The target key of an urge still open: nothing is celebrated during one.
        var openUrge: String?
        /// The cut-down goals, apart from the counters: no chip and no trophy ever reads them.
        var goals: [SoberGoal.State] = []
        /// The urges and slips of the last quarter, by counter or goal id: each one once (`SoberMoment`).
        var moments: [String: [SoberMoment]] = [:]
        /// The hours each counter learned.
        var hours: [String: SoberHours.Learned] = [:]
        /// The promises and evening answers of the last days, by day key.
        var days: [String: SoberDay] = [:]
        /// The counters on a break. They count on, but Today, the chips' moments, the notices and the widgets leave them out:
        /// whatever goes by `counters` does so by itself.
        var resting: [DetoxLog.State] = []
        /// The rows of the ended counters, the last first (`Repository.endedDetoxes` works out their days).
        var ended: [LogEntryRow] = []
    }

    private(set) var shown = Shown()
    private(set) var loaded = false
    /// `shown` comes from an open store. A locked one looks like no counters, and must not empty the widgets.
    @ObservationIgnored private(set) var readable = false
    /// A page state held in memory for pictures (`NoopSoberDemo`). While it is set nothing is read or written.
    @ObservationIgnored var sample: Shown?
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var readAgain = false

    /// Reads once however many views ask; a change during the read is read after it.
    func reload(_ repo: Repository) async {
        if let reading {
            readAgain = true
            await reading.value
            return
        }
        let work = Task {
            repeat {
                readAgain = false
                let next: Shown
                if let sample {
                    next = sample
                } else {
                    let open = await repo.storeHandle() != nil
                    next = await repo.soberShown()
                    readable = open
                }
                if next != shown { shown = next }
                if !loaded { loaded = true }
                publishOutside()
            } while readAgain
        }
        reading = work
        await work.value
        reading = nil
    }

    /// The order the page shows them in.
    nonisolated static func ordered(running: [DetoxLog.State], upcoming: [DetoxLog.State], openUrge: String?) -> [DetoxLog.State] {
        let newest = running.sorted { $0.started > $1.started }
        let front = newest.filter { $0.target.key == openUrge }
        return front + newest.filter { $0.target.key != openUrge }
            + upcoming.filter { u in !running.contains { $0.target == u.target } }
    }

    /// The rows the counters are worked out from: the counters and slips, and since the first start the log items that
    /// can be a slip for one of them. `runningOnly` leaves out the counters of anything no longer counted;
    /// an earlier counter for something still counted stays in, since its chips do. The trophies ask for all of them.
    static func log(in store: WhoopStore, runningOnly: Bool) async -> (entries: [LogEntryRow], foods: [String: FoodLogRow]) {
        let own = (try? await store.logEntries(deviceId: LogBook.deviceId, items: [DetoxLog.item, DetoxLog.slipItem],
                                               from: "0000-01-01", to: "9999-12-31")) ?? []
        let all = own.filter { $0.item == DetoxLog.item && $0.answer != false }
        let open = Set(all.filter { $0.end == nil }.map(\.note))
        let counters = runningOnly ? all.filter { open.contains($0.note) } : all
        let read = await logged(for: counters, in: store)
        return (own + read.entries, read.foods)
    }

    /// The goals' own rows, and what the log holds of their habits since the first began.
    static func goalLog(in store: WhoopStore) async -> (entries: [LogEntryRow], foods: [String: FoodLogRow]) {
        let own = (try? await store.logEntries(deviceId: LogBook.deviceId, items: [SoberGoal.item], from: "0000-01-01", to: "9999-12-31")) ?? []
        let read = await logged(for: own.filter { $0.end == nil && SoberGoal.Setup(row: $0) != nil }, in: store, untimed: true)
        return (own + read.entries, read.foods)
    }

    /// The log items the targets of `rows` look at, since the first of them. `untimed` keeps entries with only a day.
    private static func logged(for rows: [LogEntryRow], in store: WhoopStore, untimed: Bool = false) async -> (entries: [LogEntryRow], foods: [String: FoodLogRow]) {
        guard let first = rows.compactMap(\.start).min() else { return ([], [:]) }
        let items = Set(rows.compactMap { DetoxLog.Target(key: $0.note ?? "") }.flatMap(\.items))
        // A drink after midnight is filed under the evening's day, so the days start a little before the count.
        let from = Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(first - 2 * 86_400)))
        let logged = ((try? await store.logEntries(deviceId: LogBook.deviceId, items: items, from: from, to: "9999-12-31")) ?? [])
            .filter { $0.start.map { $0 >= first } ?? untimed }
        let foodIds = logged.filter { $0.item == FoodLog.item }.map(\.id)
        var foods: [String: FoodLogRow] = [:]
        if !foodIds.isEmpty {
            for row in (try? await store.foodLogs(deviceId: LogBook.deviceId, ids: foodIds)) ?? [] { foods[row.id] = row }
        }
        return (logged, foods)
    }
}

extension Repository {

    /// Every counter's log, stopped ones too: the progression's Clear Run.
    func soberLog() async -> (entries: [LogEntryRow], foods: [String: FoodLogRow]) {
        guard let store = await storeHandle() else { return ([], [:]) }
        return await SoberStore.log(in: store, runningOnly: false)
    }

    /// The counters running now.
    func runningDetoxes(now: Date = Date()) async -> [DetoxLog.State] {
        guard let store = await storeHandle() else { return [] }
        let log = await SoberStore.log(in: store, runningOnly: true)
        return DetoxLog.running(entries: log.entries, foods: log.foods, now: Int(now.timeIntervalSince1970))
    }

    func soberShown(now: Date = Date()) async -> SoberStore.Shown {
        guard let store = await storeHandle() else { return .init() }
        let at = Int(now.timeIntervalSince1970)
        let log = await SoberStore.log(in: store, runningOnly: true)
        let running = DetoxLog.running(entries: log.entries, foods: log.foods, now: at)
        let upcoming = DetoxLog.upcoming(entries: log.entries, now: at)
        let goalLog = await SoberStore.goalLog(in: store)
        let goals = SoberGoal.running(entries: goalLog.entries, foods: goalLog.foods, now: at)
        let ended = DetoxLog.endedRows(log.entries)
        guard !running.isEmpty || !upcoming.isEmpty || !goals.isEmpty || !ended.isEmpty else { return .init() }
        let ids = (running + upcoming).map(\.id) + goals.map(\.id) + ended.map(\.id)
        let plans = SoberPlan.byCounter((try? await store.logEntries(deviceId: LogBook.deviceId, ids: ids.map { SoberPlan.id(counter: $0) })) ?? [])
        // A quarter of a year: what looking back shows, and the wearer's own hours need sixty days of it.
        let quarter = Repository.localDayKey(now.addingTimeInterval(-Double(SoberLookBack.days + 1) * 86_400))
        let quiet = (try? await store.logEntries(deviceId: LogBook.deviceId, items: [DetoxLog.urgeItem, SoberDay.item],
                                                 from: quarter, to: "9999-12-31")) ?? []
        let urges = quiet.filter { $0.item == DetoxLog.urgeItem }
        let openUrge = SoberUrge.open(urges, now: at)
        let all = SoberStore.ordered(running: running, upcoming: upcoming, openUrge: openUrge)
        var next = SoberStore.Shown(counters: all.filter { plans[$0.id]?.resting == nil }, plans: plans, openUrge: openUrge, goals: goals,
                                    days: SoberDay.days(quiet), resting: all.filter { plans[$0.id]?.resting != nil }, ended: ended)
        let from = at - SoberLookBack.days * 86_400
        for c in running {
            let slips = DetoxLog.slipRows(c.row, target: c.target, entries: log.entries, foods: log.foods, now: at)
            next.moments[c.id] = SoberMoment.joined(slips: slips, urges: urges.filter { $0.note == c.target.key && ($0.start ?? 0) >= c.started })
                .filter { $0.at >= from }
        }
        for g in goals {
            next.moments[g.id] = SoberMoment.joined(slips: [], urges: urges.filter { $0.note == g.target.key && ($0.start ?? 0) >= g.started })
        }
        for (id, moments) in next.moments where !moments.isEmpty {
            next.hours[id] = SoberHours.learned(moments.map { Date(timeIntervalSince1970: TimeInterval($0.at)) }, now: now)
        }
        return next
    }

    /// Saves what the wearer wrote for a counter; an emptied one is removed.
    func saveSoberPlan(_ plan: SoberPlan, counter: LogEntryRow) async {
        guard SoberStore.shared.sample == nil, let store = await storeHandle() else { return }
        if plan.isEmpty {
            _ = try? await store.deleteLogEntries(ids: [SoberPlan.id(counter: counter.id)])
        } else if let row = plan.row(counter: counter, now: Int(Date().timeIntervalSince1970)) {
            _ = try? await store.upsertLogEntries([row])
        }
        NotificationCenter.default.post(name: .noopDetoxChanged, object: nil)
    }

    /// Saves the morning's promise or the evening's answer. A second answer the same day replaces the first; none removes it.
    func saveSoberDay(_ day: String, promise: Bool? = nil, felt: SoberDay.Felt? = nil, line: String? = nil) async {
        guard SoberStore.shared.sample == nil, let store = await storeHandle() else { return }
        let morning = promise != nil
        let row = LogEntryRow(id: SoberDay.id(day, morning: morning), deviceId: LogBook.deviceId, item: SoberDay.item, day: day,
                              amount: felt.map { Double($0.rawValue) }, unit: morning ? "am" : "pm", answer: promise,
                              source: LogBook.Source.sheet.rawValue, note: line, createdAt: Int(Date().timeIntervalSince1970))
        _ = try? await store.upsertLogEntries([row])
        NotificationCenter.default.post(name: .noopDetoxChanged, object: nil)
    }

    /// Saves a cut-down goal, a use of its own or a plan for a day.
    func saveSoberRow(_ row: LogEntryRow) async {
        guard SoberStore.shared.sample == nil, let store = await storeHandle() else { return }
        _ = try? await store.upsertLogEntries([row])
        NotificationCenter.default.post(name: .noopDetoxChanged, object: nil)
    }

    /// One more of a goal's habit, now: a log entry where the log knows it, else a row of the goal's own. Returns what it wrote.
    func logSoberUse(_ goal: SoberGoal.State, amount: Double, day: String) async -> [LogEntryRow] {
        guard SoberStore.shared.sample == nil else { return [] }
        let now = Date()
        guard let item = SoberGoal.logItem(goal.target, unit: goal.setup.unit) else {
            let row = SoberGoal.hadRow(goal.target, amount: amount, at: now, day: day)
            await saveSoberRow(row)
            return [row]
        }
        var rows: [LogEntryRow] = []
        for _ in 0..<max(1, Int(amount)) {
            rows += await addLogEntry(item: item, day: day, start: Int(now.timeIntervalSince1970), answer: true)
        }
        NotificationCenter.default.post(name: .noopDetoxChanged, object: nil)
        return rows
    }

    /// Ends a goal now; what was had stays in the log.
    func stopSoberGoal(_ goal: SoberGoal.State) async {
        var row = goal.row
        row.end = max(goal.started + 1, Int(Date().timeIntervalSince1970))
        await saveSoberRow(row)
    }

    func deleteSoberGoal(_ goal: SoberGoal.State) async {
        guard SoberStore.shared.sample == nil, let store = await storeHandle() else { return }
        let rows = (try? await store.logEntries(deviceId: LogBook.deviceId, items: [SoberGoal.item, DetoxLog.urgeItem],
                                                from: "0000-01-01", to: "9999-12-31")) ?? []
        _ = try? await store.deleteLogEntries(ids: SoberGoal.belongings(of: goal.row, in: rows))
        NotificationCenter.default.post(name: .noopDetoxChanged, object: nil)
    }

    /// Saves an urge: at the tap, and again with its answer.
    func saveSoberUrge(_ row: LogEntryRow) async {
        guard SoberStore.shared.sample == nil, let store = await storeHandle() else { return }
        _ = try? await store.upsertLogEntries([row])
        NotificationCenter.default.post(name: .noopDetoxChanged, object: nil)
    }

    /// One urge, by its number (`SoberUrge.number`).
    func soberUrge(_ number: String) async -> LogEntryRow? {
        guard SoberStore.shared.sample == nil, let store = await storeHandle() else { return nil }
        return ((try? await store.logEntries(deviceId: LogBook.deviceId, ids: [DetoxLog.urgeItem + "-" + number])) ?? []).first
    }

    /// Removes a counter with everything it holds: what the wearer wrote, its slips and its urges. The urges and slips of
    /// an older counter for the same thing, outside this one's days, stay.
    func deleteDetox(_ counter: LogEntryRow) async {
        guard SoberStore.shared.sample == nil, let store = await storeHandle() else { return }
        let rows = (try? await store.logEntries(deviceId: LogBook.deviceId, items: [DetoxLog.slipItem, DetoxLog.urgeItem],
                                                from: "0000-01-01", to: "9999-12-31")) ?? []
        _ = try? await store.deleteLogEntries(ids: DetoxLog.belongings(of: counter, in: rows))
        NotificationCenter.default.post(name: .noopDetoxChanged, object: nil)
    }
}
