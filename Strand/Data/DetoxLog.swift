import Foundation
import StrandAnalytics
import WhoopStore

// MARK: - Sober (grown into Sober 21 Dec 2026)
//
// "I quit drinking, smoking, sugar…", or anything the wearer names: the time since they last had it, counted live
// from the quit time, read from the same log as everything else. A counter is a day-log row (item "detox", `note` =
// its target's key, `start` = the quit time, `end` set when it is stopped), so it rides the Timeline and backups.
// The row's `unit` carries the wearer's own cost (`Setup`); rows from before Sober say "days" and carry none.
// A slip either starts the count again or is only noted; the longest stretch is kept either way.
//
// What it is: one of the kinds below, read from food, drinks and the log; a log item (Tobacco, Late meal…), where
// each entry is a slip; or the wearer's own words ("Social media"), where "I slipped" logs the slip. "I slipped"
// works for every counter, for the times nothing else was logged. The stored names stay "detox" so every counter
// from before Sober keeps counting.

enum DetoxLog {
    static let item = "detox"
    static let idPrefix = "detox-"
    /// A slip the wearer tapped on the card: `note` = the counter's target key.
    static let slipItem = "detoxSlip"
    /// On a slip row's `unit`: the slip is only noted and the count goes on.
    static let keptUnit = "kept"
    /// On the `unit` of a slip that brought an ended counter back: "gap|<when it had ended>". The days in between count for
    /// nothing. An older Aura reads it as any slip that starts the count again.
    static let gapPrefix = "gap|"
    /// What the wearer wrote for a counter (`SoberPlan`) and an urge they had (`SoberUrge`).
    static let planItem = "soberPlan"
    static let urgeItem = "soberUrge"
    /// Sober's own notes, read by `SoberStore` alone: never an entry on the Timeline, in a count or an export
    /// (`Repository.logEntries`).
    static let quietItems: Set<String> = [planItem, urgeItem, SoberGoal.item, SoberDay.item]
    /// Every log item Sober writes: kept out of Svea's log reads and the insights unless the wearer allows it.
    static let items: Set<String> = quietItems.union([item, slipItem])

    enum Kind: String, CaseIterable, Codable, Identifiable {
        case alcohol, smoking, drugs, sugar, caffeine
        var id: String { rawValue }

        var title: String {
            switch self {
            case .alcohol: "Alcohol"
            case .smoking: "Smoking"
            case .drugs: "Drugs"
            case .sugar: "Sugar"
            case .caffeine: "Caffeine"
            }
        }

        var symbol: String {
            switch self {
            case .alcohol: "wineglass.fill"
            case .smoking: "smoke.fill"
            case .drugs: "pills.fill"
            case .sugar: "cube.fill"
            case .caffeine: "cup.and.saucer.fill"
            }
        }

        /// What counts, in words for the start sheet.
        var counts: String {
            switch self {
            case .alcohol: String(localized: "Any drink you log, and food with alcohol in it.")
            case .smoking: String(localized: "Tobacco in your log, and each time you tap I slipped.")
            case .drugs: String(localized: "Each time you tap I slipped.")
            case .sugar: String(localized: "Food with \(Int(DetoxLog.sugarGrams)) g or more of added sugar, and Added sugar in your log.")
            case .caffeine: String(localized: "Coffee, tea and energy drinks, and food with caffeine. Decaf does not count.")
            }
        }
    }

    /// What a counter cuts out.
    enum Target: Hashable, Identifiable {
        case kind(Kind)
        /// A log catalog item: each entry of it is a slip.
        case item(String)
        /// The wearer's own words: slips come from "I slipped".
        case own(String)

        var id: String { key }

        /// Stored in the counter row's `note`.
        var key: String {
            switch self {
            case .kind(let k): k.rawValue
            case .item(let id): "item:" + id
            case .own(let name): "own:" + name
            }
        }

        init?(key: String) {
            if let k = Kind(rawValue: key) { self = .kind(k); return }
            if key.hasPrefix("item:") { self = .item(String(key.dropFirst(5))); return }
            if key.hasPrefix("own:"), key.count > 4 { self = .own(String(key.dropFirst(4))); return }
            return nil
        }

        /// A typed name: the habit it names, so nothing is counted twice; a catalog item when the log knows it ("nicotine"
        /// is Tobacco); else the wearer's words.
        static func named(_ name: String) -> Target? {
            let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return nil }
            if let known = SoberPack.target(named: clean) { return known }
            if let item = LogCatalog.resolve(clean), item.id != FoodLog.item, item.id != "water" {
                return item.id == "vape" ? SoberPack.vaping.target : .item(item.id)
            }
            return .own(clean)
        }

        /// The log items that can be a slip for this target, beside `slipItem`: what `slips` looks at.
        var items: Set<String> {
            switch self {
            case .kind(.sugar): ["addedSugar", FoodLog.item]
            case .kind(.caffeine): ["coffee", "tea", "energyDrink", "lateCaffeine", FoodLog.item]
            case .kind(.alcohol): ["alcohol", FoodLog.item]
            case .kind(.smoking), .item("tobacco"): ["tobacco", "vape"]
            case .kind(.drugs): ["cannabis"]
            case .item(let id): [id]
            case .own: isVaping ? ["vape"] : []
            }
        }

        /// The vaping counter is stored under its own word, and a vape in the log is a slip for it.
        var isVaping: Bool { if case .own(let name) = self { name.lowercased() == "vaping" } else { false } }

        /// The log item that stops counting when the wearer says "smoking only", or that cannabis is not one of their drugs
        /// (`Setup.only`).
        var optionalItem: String? {
            switch self {
            case .kind(.smoking), .item("tobacco"): "vape"
            case .kind(.drugs): "cannabis"
            default: nil
            }
        }

        var title: String {
            switch self {
            case .kind(let k): k.title
            case .item(let id): LogCatalog.item(id: id)?.name ?? (id.hasPrefix("q:") ? String(id.dropFirst(2)) : id)
            case .own(let name): SoberPack.ownTitle(name) ?? name
            }
        }

        var symbol: String {
            switch self {
            case .kind(let k): k.symbol
            case .item(let id): LogCatalog.item(id: id)?.symbol ?? "nosign"
            case .own(let name):
                SoberPack.ownTitle(name) != nil ? SoberPack.of(self).symbol : LogCatalog.match(forName: name)?.symbol ?? "nosign"
            }
        }
    }

    /// The wearer's own cost of the habit, kept on the counter row: `amount` = money a day, `unit` =
    /// "sober|<currency>|<minutes a day>|<only>". A row from before Sober ("days", its old goal in `amount`) has none.
    struct Setup: Equatable {
        var moneyPerDay: Double?
        var currency: String?
        var minutesPerDay: Double?
        /// The counter's `optionalItem` counts only before this time: 0 when the wearer said so at the start, later when they
        /// said it on a running counter, so what already counted stays. Nil on every counter from before 23 Dec 2026: there
        /// it always counts.
        var only: Int?

        static let prefix = "sober|"

        init(moneyPerDay: Double? = nil, currency: String? = nil, minutesPerDay: Double? = nil, only: Int? = nil) {
            self.only = only
            self.moneyPerDay = moneyPerDay.flatMap { $0 > 0 ? $0 : nil }
            self.currency = currency.flatMap { $0.isEmpty ? nil : $0 }
            self.minutesPerDay = minutesPerDay.flatMap { $0 > 0 ? $0 : nil }
        }

        init(row: LogEntryRow) {
            guard let unit = row.unit, unit.hasPrefix(Self.prefix) else { self.init(); return }
            let parts = unit.dropFirst(Self.prefix.count).split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            self.init(moneyPerDay: row.amount, currency: parts.first,
                      minutesPerDay: parts.count > 1 ? Double(parts[1]) : nil,
                      only: parts.count > 2 ? Int(parts[2]) : nil)
        }

        /// What the row stores: (`amount`, `unit`).
        var stored: (amount: Double?, unit: String) {
            (moneyPerDay, Self.prefix + (currency ?? "") + "|" + (minutesPerDay.map { String(Int($0.rounded())) } ?? "")
                + (only.map { "|" + String($0) } ?? ""))
        }
    }

    /// Added sugar in one food at or over this breaks a sugar counter (about a teaspoon).
    static let sugarGrams = 5.0
    /// Caffeine at or under this is decaf.
    static let decafMg = 5.0

    /// A Sober row changed on the Timeline or was undone: the page and Today's card read again. A sick day has no Sober
    /// notices, so it counts as a change too.
    static func noteChange(_ row: LogEntryRow) {
        if items.contains(row.item) || PersonalInsightsStore.sickItems.contains(row.item) {
            NotificationCenter.default.post(name: .noopDetoxChanged, object: nil)
        }
    }

    /// Whether one log row is a slip for `target`. `food` is its nutrients when it is a logged food; `only` is the
    /// counter's `Setup.only`.
    static func slips(_ entry: LogEntryRow, food: FoodLogRow?, target: Target, only: Int? = nil) -> Bool {
        guard entry.answer != false, let at = entry.start else { return false }
        if entry.item == slipItem { return entry.note == target.key }
        if let only, at >= only, entry.item == target.optionalItem { return false }
        return holds(entry, food: food, target: target)
    }

    /// Whether one log row, with a time or without, holds what `target` is about.
    static func holds(_ entry: LogEntryRow, food: FoodLogRow?, target: Target) -> Bool {
        switch target {
        case .kind(.sugar):
            if entry.item == "addedSugar" { return true }
            return entry.item == FoodLog.item && (food?.nutrients[.addedSugar] ?? 0) >= sugarGrams
        case .kind(.caffeine):
            if entry.item == "coffee" { return (entry.amount ?? 100) > decafMg }
            if entry.item == "tea" || entry.item == "energyDrink" || entry.item == "lateCaffeine" { return true }
            return entry.item == FoodLog.item && (food?.nutrients[.caffeine] ?? 0) > decafMg
        case .kind(.alcohol):
            if entry.item == "alcohol" { return true }
            return entry.item == FoodLog.item && (food?.nutrients[.alcohol] ?? 0) > 0
        case .kind(.smoking), .item("tobacco"):
            return entry.item == "tobacco" || entry.item == "vape"
        case .kind(.drugs):
            return entry.item == "cannabis"
        case .item(let id):
            return entry.item == id
        case .own:
            return target.isVaping && entry.item == "vape"
        }
    }

    /// One counter, as the card shows it.
    struct State: Equatable, Identifiable {
        var row: LogEntryRow
        var target: Target
        var setup: Setup
        /// Unix seconds the counter began: the quit time.
        var started: Int
        /// The last slip that started the count again, if any.
        var lastSlip: Int?
        /// Slips that started the count again.
        var slips: Int
        /// Slips only noted, the count kept.
        var noted: Int
        /// The longest stretch since it began, seconds (the current one included).
        var longest: Int
        /// The newest slip that was only noted, if any.
        var lastNoted: Int?
        /// The stretches already over: before each slip that started the count again, and those of an earlier counter for
        /// the same thing that was stopped. Their chips stay earned.
        var closed: [SoberMath.Stretch] = []

        var id: String { row.id }
        /// Free since: the last slip that started the count again, else the quit time.
        var since: Int { lastSlip ?? started }
        func seconds(now: Int) -> Int { max(0, now - since) }
        /// Seconds until a counter with a start still ahead begins; nil once it runs.
        func waits(now: Int) -> Int? { started > now ? started - now : nil }
        func days(now: Int) -> Int { seconds(now: now) / SoberMath.day }
        /// The last moment that counts: now, or when the counter was ended. An ended one grows no more.
        func last(now: Int) -> Int { min(row.end ?? now, now) }
        /// Every clean stretch, the one running now last.
        func stretches(now: Int) -> [SoberMath.Stretch] { closed + [.init(from: since, to: max(since, now))] }
        /// Every chip earned here, with its dates. `given` are those whose moment played (`NoopChipMarks.given`).
        func chips(now: Int, given: [SoberChips.Given] = [], calendar: Calendar = .current) -> [SoberChips.Earned] {
            SoberChips.earned(stretches(now: now), given: given, calendar: calendar)
        }
        /// A slip in the last 24 hours: no celebration then.
        func slippedToday(now: Int) -> Bool { [lastSlip, lastNoted].contains { $0.map { now - $0 < SoberMath.day } ?? false } }
    }

    /// One counter's slips since it began, as they are in the log.
    static func slipRows(_ row: LogEntryRow, target: Target, entries: [LogEntryRow], foods: [String: FoodLogRow], now: Int) -> [LogEntryRow] {
        guard let start = row.start else { return [] }
        let stop = min(row.end ?? now, now), only = Setup(row: row).only
        return entries.filter {
            ($0.start ?? 0) >= start && ($0.start ?? .max) <= stop && slips($0, food: foods[$0.id], target: target, only: only)
        }
    }

    /// The times that started the count again, and those of the noted ones.
    private static func slipTimes(_ row: LogEntryRow, target: Target, entries: [LogEntryRow], foods: [String: FoodLogRow],
                                  now: Int) -> (resets: [Int], noted: [Int]) {
        let hits = slipRows(row, target: target, entries: entries, foods: foods, now: now)
        let kept = hits.filter { $0.item == slipItem && $0.unit == keptUnit }
        return (hits.filter { !($0.item == slipItem && $0.unit == keptUnit) }.compactMap(\.start).sorted(), kept.compactMap(\.start))
    }

    /// The free stretches of one counter. A counter that was ended and brought back with a slip was not counted in between:
    /// that slip row says since when (`gapPrefix`), and those days are in no stretch.
    private static func free(_ row: LogEntryRow, start: Int, resets: [Int], entries: [LogEntryRow], now: Int) -> [SoberMath.Stretch] {
        let all = SoberMath.stretches(start: start, end: row.end, resets: resets, now: now)
        let gaps = entries.compactMap { e -> (from: Int, to: Int)? in
            guard e.item == slipItem, e.note == row.note, let to = e.start, let unit = e.unit, unit.hasPrefix(gapPrefix),
                  let from = Int(unit.dropFirst(gapPrefix.count)), from >= start else { return nil }
            return (from, to)
        }
        guard !gaps.isEmpty else { return all }
        return all.compactMap { s in
            guard let gap = gaps.first(where: { s.to > $0.from && s.to <= $0.to }) else { return s }
            return s.from >= gap.from ? nil : .init(from: s.from, to: gap.from)
        }
    }

    /// One counter as it stands at `now`, or as it stood when it was ended.
    private static func state(_ row: LogEntryRow, target: Target, start: Int, entries: [LogEntryRow], foods: [String: FoodLogRow], now: Int) -> State {
        let (resets, noted) = slipTimes(row, target: target, entries: entries, foods: foods, now: now)
        let own = free(row, start: start, resets: resets, entries: entries, now: now)
        // An ended one keeps what it had then: a counter ended after it is not its past.
        let others = entries.filter {
            $0.item == item && $0.answer != false && $0.note == row.note && $0.id != row.id
                && $0.end.map { $0 <= row.end ?? .max } == true
        }
        return State(row: row, target: target, setup: Setup(row: row), started: start, lastSlip: resets.last,
                     slips: resets.count, noted: noted.count, longest: own.map(\.seconds).max() ?? 0,
                     lastNoted: noted.max(),
                     closed: stretches(entries: entries, foods: foods, now: now, of: others) + own.dropLast())
    }

    /// The counters running at `now`, from the log, one per target.
    static func running(entries: [LogEntryRow], foods: [String: FoodLogRow], now: Int) -> [State] {
        let open = entries.filter { $0.item == item && $0.end == nil && $0.answer != false && ($0.start ?? .max) <= now }
        var out: [State] = []
        for row in open.sorted(by: { ($0.start ?? 0) < ($1.start ?? 0) }) {
            guard let target = Target(key: row.note ?? ""), let start = row.start,
                  !out.contains(where: { $0.target == target }) else { continue }
            out.append(state(row, target: target, start: start, entries: entries, foods: foods, now: now))
        }
        return out
    }

    /// The rows of the ended counters, the last ended first. Every counter stopped with the old button is one too.
    static func endedRows(_ entries: [LogEntryRow]) -> [LogEntryRow] {
        entries.filter { $0.item == item && $0.end != nil && $0.answer != false && $0.start != nil && Target(key: $0.note ?? "") != nil }
            .sorted { ($0.end ?? 0) > ($1.end ?? 0) }
    }

    /// The ended counters as they stood when they were ended.
    static func ended(entries: [LogEntryRow], foods: [String: FoodLogRow], now: Int) -> [State] {
        endedRows(entries).compactMap { row in
            guard let target = Target(key: row.note ?? ""), let start = row.start else { return nil }
            return state(row, target: target, start: start, entries: entries, foods: foods, now: now)
        }
    }

    /// Whether a counter may go with one plain confirmation: made within the last day, with nothing in it yet. That is
    /// someone who picked the wrong habit or date. `moments` are its urges and slips.
    static func isJustMade(_ counter: State, plan: SoberPlan?, moments: [SoberMoment], now: Int) -> Bool {
        now - counter.row.createdAt < SoberMath.day && counter.slips == 0 && counter.noted == 0 && moments.isEmpty && plan?.hasNotes != true
    }

    /// The counters whose start is still ahead at `now`, soonest first, one per target. `running` leaves them out, so a
    /// count, a chip or a trophy never sees one before it begins.
    static func upcoming(entries: [LogEntryRow], now: Int) -> [State] {
        var out: [State] = []
        for row in entries.sorted(by: { ($0.start ?? 0) < ($1.start ?? 0) })
        where row.item == item && row.end == nil && row.answer != false {
            guard let target = Target(key: row.note ?? ""), let start = row.start, start > now,
                  !out.contains(where: { $0.target == target }) else { continue }
            out.append(State(row: row, target: target, setup: Setup(row: row), started: start, lastSlip: nil,
                             slips: 0, noted: 0, longest: 0))
        }
        return out
    }

    /// The ids a counter takes with it when it is deleted: its row, its notes, and its slips and urges among `rows`.
    static func belongings(of counter: LogEntryRow, in rows: [LogEntryRow]) -> [String] {
        let span = (counter.start ?? .max)...max(counter.start ?? .max, counter.end ?? .max)
        return [counter.id, SoberPlan.id(counter: counter.id)]
            + rows.filter { ($0.item == slipItem || $0.item == urgeItem) && $0.note == counter.note && span.contains($0.start ?? -1) }.map(\.id)
    }

    /// Every free stretch of every counter, stopped ones too: what the progression's Clear Run counts.
    static func stretches(entries: [LogEntryRow], foods: [String: FoodLogRow], now: Int) -> [SoberMath.Stretch] {
        stretches(entries: entries, foods: foods, now: now, of: entries.filter { $0.item == item && $0.answer != false })
    }

    private static func stretches(entries: [LogEntryRow], foods: [String: FoodLogRow], now: Int, of counters: [LogEntryRow]) -> [SoberMath.Stretch] {
        counters.flatMap { row -> [SoberMath.Stretch] in
            guard let target = Target(key: row.note ?? ""), let start = row.start else { return [] }
            let resets = slipTimes(row, target: target, entries: entries, foods: foods, now: now).resets
            return free(row, start: start, resets: resets, entries: entries, now: now)
        }
    }

    // MARK: What changed

    /// A night measure compared before and during a detox.
    enum Metric: String, CaseIterable, Identifiable {
        case hrv, restingHR, sleep, recovery
        var id: String { rawValue }

        var title: String {
            switch self {
            case .hrv: "HRV"
            case .restingHR: "Resting heart rate"
            case .sleep: "Time asleep"
            case .recovery: "Recovery"
            }
        }

        var symbol: String {
            switch self {
            case .hrv: "waveform.path.ecg"
            case .restingHR: "heart.fill"
            case .sleep: "bed.double.fill"
            case .recovery: "bolt.heart.fill"
            }
        }

        /// Lower resting heart rate is better; higher of the rest.
        var higherIsBetter: Bool { self != .restingHR }

        func value(_ d: DailyMetric) -> Double? {
            switch self {
            case .hrv: d.avgHrv
            case .restingHR: d.restingHr.map(Double.init)
            case .sleep: d.totalSleepMin
            case .recovery: d.recovery
            }
        }

        /// The smallest difference worth showing: past the night-to-night wobble of an average over a week or more.
        func visible(before: Double, during: Double) -> Bool {
            switch self {
            case .hrv: before > 0 && abs(during - before) / before >= 0.05
            case .restingHR: abs(during - before) >= 2
            case .sleep: abs(during - before) >= 15
            case .recovery: abs(during - before) >= 5
            }
        }
    }

    struct Change: Equatable, Identifiable {
        var metric: Metric
        var before: Double
        var during: Double
        var id: String { metric.rawValue }
        var delta: Double { during - before }
        var visible: Bool { metric.visible(before: before, during: during) }
        /// Nil when the difference is inside the wobble.
        var better: Bool? { visible ? (delta > 0) == metric.higherIsBetter : nil }
    }

    struct Comparison: Equatable {
        /// Nights measured since the detox began, and in the 30 days before.
        var duringNights: Int
        var beforeNights: Int
        var changes: [Change]
        /// Enough nights on both sides to compare.
        var ready: Bool { duringNights >= minNights && beforeNights >= minNights }
        var visible: [Change] { ready ? changes.filter(\.visible) : [] }
    }

    static let minNights = 7
    static let beforeDays = 30

    /// Nights since `start` against the 30 days before it. Nights are keyed by the day they end on, so the night
    /// that ends on the start day is the last one before.
    static func compare(days: [DailyMetric], start: Date, now: Date = Date()) -> Comparison {
        let startKey = Repository.localDayKey(start)
        let firstBefore = Repository.localDayKey(start.addingTimeInterval(-Double(beforeDays) * 86_400))
        let nowKey = Repository.localDayKey(now)
        let during = days.filter { $0.day > startKey && $0.day <= nowKey }
        let before = days.filter { $0.day > firstBefore && $0.day <= startKey }
        return compare(with: during, without: before)
    }

    /// The nights in `with` against the nights in `without`: their means, metric by metric.
    static func compare(with during: [DailyMetric], without before: [DailyMetric]) -> Comparison {
        func mean(_ rows: [DailyMetric], _ m: Metric) -> (Double, Int)? {
            let v = rows.compactMap { m.value($0) }.filter { $0 > 0 }
            return v.isEmpty ? nil : (v.reduce(0, +) / Double(v.count), v.count)
        }
        var changes: [Change] = []
        for m in Metric.allCases {
            guard let b = mean(before, m), let d = mean(during, m) else { continue }
            changes.append(Change(metric: m, before: b.0, during: d.0))
        }
        let nights = { (rows: [DailyMetric]) in rows.filter { $0.totalSleepMin != nil || $0.avgHrv != nil }.count }
        return Comparison(duringNights: nights(during), beforeNights: nights(before), changes: changes)
    }
}

extension Repository {

    /// Start a counter of `target` from the quit time `start`, with the wearer's own cost.
    @discardableResult
    func startDetox(_ target: DetoxLog.Target, setup: DetoxLog.Setup, day: String, start: Date) async -> LogEntryRow? {
        let stored = setup.stored
        return await writeDetoxRow(item: DetoxLog.item, note: target.key, amount: stored.amount, unit: stored.unit,
                                   day: day, at: start)
    }

    /// A new quit time or cost for a running counter.
    func updateDetox(_ row: LogEntryRow, setup: DetoxLog.Setup, day: String, start: Date) async {
        guard SoberStore.shared.sample == nil, let store = await storeHandle() else { return }
        var next = row
        let stored = setup.stored
        next.start = Int(start.timeIntervalSince1970)
        next.day = day
        next.amount = stored.amount
        next.unit = stored.unit
        next.editedAt = Int(Date().timeIntervalSince1970)
        _ = try? await store.upsertLogEntries([next])
        NotificationCenter.default.post(name: .noopDetoxChanged, object: nil)
    }

    /// "I slipped": a slip for `target` at `at`. `kept` notes it without starting the count again. `event` is the end of the
    /// id it shares with the urge row that says what was going on (`SoberMoment`). `gapFrom` is when the counter had been
    /// ended, for the slip it is brought back with.
    @discardableResult
    func logDetoxSlip(_ target: DetoxLog.Target, kept: Bool, day: String, at: Date = Date(), event: String = UUID().uuidString,
                      gapFrom: Int? = nil) async -> LogEntryRow? {
        await writeDetoxRow(item: DetoxLog.slipItem, note: target.key, amount: nil,
                            unit: kept ? DetoxLog.keptUnit : gapFrom.map { DetoxLog.gapPrefix + String($0) },
                            day: day, at: at, event: event)
    }

    private func writeDetoxRow(item: String, note: String, amount: Double?, unit: String?, day: String, at: Date,
                               event: String = UUID().uuidString) async -> LogEntryRow? {
        guard SoberStore.shared.sample == nil, let store = await storeHandle() else { return nil }
        let now = Int(Date().timeIntervalSince1970)
        let row = LogEntryRow(id: DetoxLog.idPrefix + event, deviceId: LogBook.deviceId, item: item, day: day,
                              start: Int(at.timeIntervalSince1970), amount: amount, unit: unit, answer: true,
                              source: LogBook.Source.sheet.rawValue, note: note, createdAt: now)
        guard (try? await store.upsertLogEntries([row])) != nil else { return nil }
        NotificationCenter.default.post(name: .noopDetoxChanged, object: nil)
        return row
    }

    /// Stop a counter now. Its days stay on the Timeline, its chips stay earned and its notes stay with it.
    func stopDetox(_ row: LogEntryRow, at end: Date = Date()) async {
        guard SoberStore.shared.sample == nil else { return }
        // One that has not begun yet ends at its start: the log takes no end before it.
        await updateLogEntry(row, start: row.start, end: max((row.start ?? 0) + 1, Int(end.timeIntervalSince1970)), amount: row.amount, note: row.note)
    }

    /// An ended counter counts again, as if it had never ended; a slip in between is the caller's to add. False when the
    /// same thing already has a running counter, or one ended later: there is only ever one, and it goes on from the last. Marked as edited now, so the chips of the days
    /// in between lie in the case and no moment plays for them, nor again for the older ones.
    @discardableResult
    func bringBackDetox(_ id: String) async -> Bool {
        guard SoberStore.shared.sample == nil, let store = await storeHandle() else { return false }
        let rows = ((try? await store.logEntries(deviceId: LogBook.deviceId, items: [DetoxLog.item], from: "0000-01-01", to: "9999-12-31")) ?? [])
            .filter { $0.answer != false }
        guard var row = rows.first(where: { $0.id == id }), let end = row.end,
              !rows.contains(where: { $0.note == row.note && ($0.end ?? .max) > end }) else { return false }
        row.end = nil
        row.editedAt = Int(Date().timeIntervalSince1970)
        // Vaping or cannabis may have got a counter of its own since: this one stops counting it from its end on.
        let item = DetoxLog.Target(key: row.note ?? "")?.optionalItem
        var setup = DetoxLog.Setup(row: row)
        if let item, setup.only == nil, rows.contains(where: { $0.end == nil && DetoxLog.Target(key: $0.note ?? "")?.items == [item] }) {
            setup.only = end
            (row.amount, row.unit) = (setup.stored.amount, setup.stored.unit)
        }
        guard (try? await store.upsertLogEntries([row])) != nil else { return false }
        await restDetox(id, false)
        return true
    }

    /// A break: the counter leaves Today and is told of nowhere, its days go on (`SoberPlan.resting`, read as
    /// `SoberStore.shown.resting`). It lasts until the wearer brings it back.
    func restDetox(_ id: String, _ resting: Bool) async {
        guard SoberStore.shared.sample == nil, let store = await storeHandle() else { return }
        let rows = (try? await store.logEntries(deviceId: LogBook.deviceId, ids: [id, SoberPlan.id(counter: id)])) ?? []
        guard let counter = rows.first(where: { $0.id == id }) else { return }
        var plan = rows.lazy.compactMap { SoberPlan(row: $0) }.first ?? SoberPlan()
        plan.resting = resting ? Int(Date().timeIntervalSince1970) : nil
        await saveSoberPlan(plan, counter: counter)
    }

    /// The ended counters, for the sheet that lists them. Read when it opens: their days need the log since the first.
    func endedDetoxes(now: Date = Date()) async -> [DetoxLog.State] {
        let at = Int(now.timeIntervalSince1970)
        if let sample = SoberStore.shared.sample { return DetoxLog.ended(entries: sample.ended, foods: [:], now: at) }
        guard let store = await storeHandle() else { return [] }
        let log = await SoberStore.log(in: store, runningOnly: false)
        return DetoxLog.ended(entries: log.entries, foods: log.foods, now: at)
    }
}

extension Notification.Name {
    static let noopDetoxChanged = Notification.Name("noop.detox.changed")
}
