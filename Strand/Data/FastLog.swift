import Foundation
import WhoopStore

// MARK: - Fasting
//
// The food log already knows when you ate, so a fast is the time since your last calories: people who log food
// never press Start. A started fast is a day-log row (item "fast", `start`, no `end` while it runs), so it rides
// the Timeline and backups like any other entry; ending it sets `end`. What breaks a fast follows the plan's rule:
// Clean lets water, black coffee, plain tea, sugar-free electrolytes and calorie-free supplements through;
// Strict counts any calories. Alcohol always breaks a fast.

enum FastLog {
    static let item = "fast"
    static let idPrefix = "fast-"
    /// Food at or under this many kcal leaves a Clean fast running (black coffee, a splash of milk, gum).
    static let cleanKcal = 20.0
    /// The longest fast Aura times (safety screen, research 4 Dec 2026).
    static let maxHours = 72
    /// Past this, a started fast asks first.
    static let checkHours = 24
    /// How far back a fast can be started: yesterday evening at any hour today, well inside `maxHours` so the fast
    /// still shows as running.
    static let startBackHours = 48
    /// How far back the log is read for the last calories.
    static let lookbackDays = 4
    /// Without food logged in this long, Aura cannot tell a fast from an unlogged day, so only a started fast counts.
    static let loggerWindow = 48 * 3600
    static let safetySeenKey = "noop.fasting.safetySeen"

    enum Rule: String, Codable, CaseIterable {
        case clean, strict
    }

    /// The fast running now.
    struct State: Equatable {
        /// Unix seconds.
        var start: Int
        /// True for a fast the wearer started; false for one read from the food log.
        var started: Bool
        /// The open row, for a started fast.
        var row: LogEntryRow?
        /// The app the last food came from when another app logged it in Health ("Bevel"); nil for Aura's own.
        var app: String? = nil

        func hours(now: Int) -> Double { Double(max(0, now - start)) / 3600 }
    }

    /// A fast that has ended (or the one running, cut at now), for history.
    struct Past: Equatable, Identifiable {
        var start: Int
        var end: Int
        /// True when the wearer started it; false when it was read from the food log.
        var started: Bool
        var id: Int { start }
        var hours: Double { Double(end - start) / 3600 }
    }

    /// The shortest gap between two meals that counts as a fast in history: an overnight fast, not an afternoon.
    static let historyMinHours = 10

    /// Fasts in the last `days` days: every started fast, and for those who log food, every gap of ten hours or more
    /// between calories. Overlaps join into one; gaps that only touch at a meal stay two. None runs past 72 hours.
    static func history(entries: [LogEntryRow], foods: [String: FoodLogRow], rule: Rule, now: Int, days: Int) -> [Past] {
        let since = now - days * 86_400
        let breaks = entries.filter { ($0.start ?? .max) <= now && breaks($0, food: foods[$0.id], rule: rule) }
            .compactMap(\.start).sorted()
        var raw: [Past] = []
        for f in entries where f.item == item && f.answer != false {
            guard let s = f.start, s <= now else { continue }
            let e = end(of: f, entries: entries, foods: foods, rule: rule) ?? now
            if e > s { raw.append(Past(start: s, end: e, started: true)) }
        }
        let logsFood = entries.contains { $0.item == FoodLog.item || eatingItems.contains($0.item) }
        if logsFood {
            for (a, b) in zip(breaks, breaks.dropFirst()) where b - a >= historyMinHours * 3600 {
                raw.append(Past(start: a, end: b, started: false))
            }
        }
        var merged: [Past] = []
        for p in raw.sorted(by: { $0.start < $1.start }) {
            if var last = merged.last, p.start < last.end {
                last.end = max(last.end, p.end)
                last.started = last.started || p.started
                merged[merged.count - 1] = last
            } else {
                merged.append(p)
            }
        }
        return merged.filter { $0.end >= since && $0.end - $0.start <= maxHours * 3600 }
    }

    /// The wake day of the main sleep (3 hours or more) a fast overlaps most: the day the store files that night
    /// under. Nil for a fast that covers no night. The Fasting page, Insights and Experiments all read a fast's
    /// night through this, so they pick the same one.
    static func wakeDay(of fast: Past, sleeps: [CachedSleepSession]) -> String? {
        let overlaps = sleeps.filter { $0.endTs - $0.startTs >= 3 * 3600 }.map { s in
            (end: s.endTs, overlap: min(fast.end, s.endTs) - max(fast.start, s.startTs))
        }.filter { $0.overlap > 0 }
        return overlaps.max { $0.overlap < $1.overlap }
            .map { Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval($0.end))) }
    }

    /// Nights inside a fast of at least `goalHours` against nights inside a shorter one. A night with no fast
    /// logged around it is on neither side: nothing says what was eaten.
    static func nightSplit(history: [Past], days: [DailyMetric], goalHours: Int,
                           sleeps: [CachedSleepSession]) -> (with: [DailyMetric], without: [DailyMetric]) {
        let long = Set(history.filter { $0.hours >= Double(goalHours) }.compactMap { wakeDay(of: $0, sleeps: sleeps) })
        let short = Set(history.filter { $0.hours < Double(goalHours) }.compactMap { wakeDay(of: $0, sleeps: sleeps) })
            .subtracting(long)
        return (days.filter { long.contains($0.day) }, days.filter { short.contains($0.day) })
    }

    static func nights(history: [Past], days: [DailyMetric], goalHours: Int, sleeps: [CachedSleepSession]) -> DetoxLog.Comparison {
        let split = nightSplit(history: history, days: days, goalHours: goalHours, sleeps: sleeps)
        return DetoxLog.compare(with: split.with, without: split.without)
    }

    // MARK: Cache

    /// The last reading, so Today and the card do not re-read four days of log on every visit. Any log write clears it.
    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var cached: (rule: Rule, at: Date, state: State?)?
    static let cacheSeconds: TimeInterval = 60

    static func invalidate() {
        cacheLock.lock(); cached = nil; cacheLock.unlock()
    }

    fileprivate static func cachedState(rule: Rule, now: Date) -> State?? {
        cacheLock.lock(); defer { cacheLock.unlock() }
        guard let c = cached, c.rule == rule, now.timeIntervalSince(c.at) < cacheSeconds, now >= c.at else { return nil }
        return .some(c.state)
    }

    fileprivate static func store(_ state: State?, rule: Rule, at: Date) {
        cacheLock.lock(); cached = (rule, at, state); cacheLock.unlock()
    }

    /// Day-log items that are eating without a food row behind them.
    static let eatingItems: Set<String> = ["meal", "lateMeal", "addedSugar", "dairy"]

    /// Whether one log row ends a fast under `rule`. `food` is the row's nutrients when it is a logged food.
    static func breaks(_ entry: LogEntryRow, food: FoodLogRow?, rule: Rule) -> Bool {
        guard entry.answer != false, entry.start != nil else { return false }
        switch entry.item {
        case FoodLog.item:
            let kcal = food.map { $0.nutrients[.energy] ?? $0.nutrients.energyFromMacros } ?? entry.amount ?? 0
            return rule == .strict ? kcal > 0 : kcal > cleanKcal
        case "alcohol": return true
        case "energyDrink": return rule == .strict
        default: return eatingItems.contains(entry.item)
        }
    }

    /// When a started fast really ended: at the first food after its start, or where the wearer ended it if that came
    /// first. Food is often logged hours after it was eaten, so a fast ended at 17:00 with a meal at 14:00 ended at
    /// 14:00. A fast already ended is cut only by what breaks every rule. Nil while it runs.
    static func end(of fast: LogEntryRow, entries: [LogEntryRow], foods: [String: FoodLogRow], rule: Rule) -> Int? {
        guard let start = fast.start else { return fast.end }
        let rule = fast.end == nil ? rule : .clean
        let broke = entries.filter { ($0.start ?? 0) > start && breaks($0, food: foods[$0.id], rule: rule) }.compactMap(\.start).min()
        return [fast.end, broke].compactMap { $0 }.min()
    }

    /// The fast running at `now`, from the log: a started fast still open, else the time since the last calories
    /// (or since a started fast ended), when the wearer logs food. Nil when nothing tells.
    static func current(entries: [LogEntryRow], foods: [String: FoodLogRow], rule: Rule, now: Int) -> State? {
        let past = entries.filter { ($0.start ?? .max) <= now }
        let lastFood = past.filter { breaks($0, food: foods[$0.id], rule: rule) }.max { ($0.start ?? 0) < ($1.start ?? 0) }
        let lastBreak = lastFood?.start
        let fasts = past.filter { $0.item == item && $0.answer != false }
        if let open = fasts.filter({ $0.end == nil }).max(by: { ($0.start ?? 0) < ($1.start ?? 0) }),
           let start = open.start, (lastBreak ?? 0) < start, now - start < maxHours * 3600 {
            return State(start: start, started: true, row: open)
        }
        let logsFood = past.contains { ($0.item == FoodLog.item || eatingItems.contains($0.item)) && now - ($0.start ?? 0) < loggerWindow }
        guard logsFood else { return nil }
        let endedFast = fasts.filter { $0.end != nil }.compactMap { end(of: $0, entries: past, foods: foods, rule: rule) }
            .filter { $0 <= now }.max()
        guard let since = [lastBreak, endedFast].compactMap({ $0 }).max(), now - since < maxHours * 3600 else { return nil }
        // A meal another app logged in Health carries that app as its brand (`OtherAppMeals`).
        let app = since == lastBreak ? lastFood.flatMap { OtherAppMeals.isImported($0.id) ? foods[$0.id]?.brand : nil } : nil
        return State(start: since, started: false, row: nil, app: app)
    }
}

extension Repository {

    /// The fast running now, read from the last few days of the log.
    func currentFast(now: Date = Date(), rule: FastLog.Rule) async -> FastLog.State? {
        if let hit = FastLog.cachedState(rule: rule, now: now) { return hit }
        let to = Repository.localDayKey(now.addingTimeInterval(86_400))
        let from = Repository.localDayKey(now.addingTimeInterval(-Double(FastLog.lookbackDays) * 86_400))
        let entries = await logEntries(from: from, to: to)
        let foodIds = entries.filter { $0.item == FoodLog.item }.map(\.id)
        var foods: [String: FoodLogRow] = [:]
        if !foodIds.isEmpty, let store = await storeHandle() {
            for row in (try? await store.foodLogs(deviceId: LogBook.deviceId, ids: foodIds)) ?? [] { foods[row.id] = row }
        }
        let rule = rule
        // A started fast that food has since ended closes at that food, so the Timeline shows how long it ran. One
        // already ended moves back when a meal eaten earlier is logged late.
        for fast in entries where fast.item == FastLog.item && fast.answer != false {
            guard let start = fast.start, let end = FastLog.end(of: fast, entries: entries, foods: foods, rule: rule),
                  end != fast.end else { continue }
            await updateLogEntry(fast, start: start, end: end, amount: fast.amount, note: fast.note)
        }
        let state = FastLog.current(entries: await logEntries(from: from, to: to), foods: foods, rule: rule,
                                    now: Int(now.timeIntervalSince1970))
        FastLog.store(state, rule: rule, at: now)
        return state
    }

    /// Fasts over the last `days` days.
    func fastHistory(days: Int, rule: FastLog.Rule, now: Date = Date()) async -> [FastLog.Past] {
        let to = Repository.localDayKey(now.addingTimeInterval(86_400))
        let from = Repository.localDayKey(now.addingTimeInterval(-Double(days + 1) * 86_400))
        let entries = await logEntries(from: from, to: to)
        let foodIds = entries.filter { $0.item == FoodLog.item }.map(\.id)
        var foods: [String: FoodLogRow] = [:]
        if !foodIds.isEmpty, let store = await storeHandle() {
            for row in (try? await store.foodLogs(deviceId: LogBook.deviceId, ids: foodIds)) ?? [] { foods[row.id] = row }
        }
        return FastLog.history(entries: entries, foods: foods, rule: rule, now: Int(now.timeIntervalSince1970), days: days)
    }

    /// Start a fast at `start` on `day`. Returns the new row.
    @discardableResult
    func startFast(day: String, start: Date = Date(), source: LogBook.Source = .sheet) async -> LogEntryRow? {
        // A row of its own per fast (not the day's yes/no answer), so two fasts in a day both stay.
        guard let store = await storeHandle() else { return nil }
        let now = Int(Date().timeIntervalSince1970)
        let row = LogEntryRow(id: FastLog.idPrefix + UUID().uuidString, deviceId: LogBook.deviceId, item: FastLog.item, day: day,
                              start: Int(start.timeIntervalSince1970), answer: true, source: source.rawValue, createdAt: now)
        guard (try? await store.upsertLogEntries([row])) != nil else { return nil }
        FastLog.invalidate()
        NotificationCenter.default.post(name: .noopFastChanged, object: nil)
        return row
    }

    /// End a started fast at `end`.
    func endFast(_ row: LogEntryRow, at end: Date = Date()) async {
        await updateLogEntry(row, start: row.start, end: Int(end.timeIntervalSince1970), amount: row.amount, note: row.note)
        FastLog.invalidate()
        NotificationCenter.default.post(name: .noopFastChanged, object: nil)
    }
}

extension Notification.Name {
    static let noopFastChanged = Notification.Name("noop.fast.changed")
}
