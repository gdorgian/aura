import Foundation
import StrandAnalytics
import WhoopStore

// MARK: - LogBook — the one store for everything the wearer logs
//
// Every logged thing is one `LogEntryRow` under `LogBook.deviceId`. While the timeline and journal
// screens are being built, the older stores (day-log counts, the native journal table, the caffeine
// list, the water entries, mood) keep working exactly as before: each of their write doors also writes
// here, and their history was copied in once. Nothing old is deleted until the new screens read only
// from here. `logBookParity` proves the two agree.

enum LogBook {
    /// Dedicated source id, like `Repository.journalDeviceId`: imports can never touch it.
    static let deviceId = "noop-log"

    enum Source: String {
        case tap, sheet, voice, text, svea, health, strap, widget, control, nfc, copy, journal, migration, auto
        /// A journal answer Aura filled from data it holds (`JournalFill.Source`): a workout, a nap, a drink in the food log.
        case workout, sleep, food
    }

    /// A journal answer filled from data Aura holds. That data is on the Timeline already, so the row is not drawn again.
    static func isFilled(_ row: LogEntryRow) -> Bool { JournalFill.isFill(row.source) }

    /// Who is writing. Svea's tools and the sheets set it around their writes; a plain tap is the default.
    @TaskLocal static var source: Source = .tap
    /// The day a write is for, when it is not the calendar day of its time (a 1 AM cup on the day still
    /// open). Read by the caffeine list's change hook so its copy lands on the same day.
    @TaskLocal static var day: String?

    /// Items that are counted one per tap ("Meal ×2"). The journal stores their day total.
    static let countedItems: Set<String> = Set(LogCatalog.items.filter { $0.kind == .count }.map(\.id)).subtracting(ownedElsewhere)

    /// Coffee and water are owned by the caffeine list and the water entries, which carry the time and
    /// the amount. Their journal counts are the same taps again, so they are never copied twice.
    static let ownedElsewhere: Set<String> = ["coffee", "water", "weight"]

    /// The item id for a journal question. Unknown questions keep their exact text, so nothing is lost.
    static func item(forQuestion question: String) -> String {
        LogCatalog.item(forQuestion: question)?.id ?? "q:" + question
    }

    static let migratedKey = "noop.logbook.migrated.v1"

    // MARK: Pure helpers (unit-tested)

    /// How much one entry counts toward its item's day total: its amount for counted items, else 1.
    static func weight(_ e: LogEntryRow) -> Double { e.amount ?? 1 }

    /// The changes that bring a counted item's day entries to `target`: entries to delete and entries
    /// to rewrite, newest taken back first. Growth is not handled here — the caller adds one entry.
    static func shrink(_ entries: [LogEntryRow], to target: Double) -> (delete: [String], rewrite: [LogEntryRow]) {
        var excess = entries.reduce(0) { $0 + weight($1) } - max(0, target)
        var delete: [String] = []
        var rewrite: [LogEntryRow] = []
        for e in entries.sorted(by: { ($0.createdAt, $0.id) > ($1.createdAt, $1.id) }) where excess > 1e-9 {
            let w = weight(e)
            if w <= excess + 1e-9 {
                delete.append(e.id)
                excess -= w
            } else {
                var kept = e
                kept.amount = w - excess
                rewrite.append(kept)
                excess = 0
            }
        }
        return (delete, rewrite)
    }

    /// Entries copied from one native journal row. Coffee and water are skipped (see `ownedElsewhere`).
    static func entries(fromJournal j: JournalEntry, now: Int) -> [LogEntryRow] {
        let item = item(forQuestion: j.question)
        guard !ownedElsewhere.contains(item) else { return [] }
        let counted = countedItems.contains(item)
        return [LogEntryRow(
            id: "j-\(j.day)-\(item)", deviceId: deviceId, item: item, day: j.day,
            amount: counted ? (j.answeredYes ? max(1, j.numericValue ?? 1) : nil) : j.numericValue,
            answer: counted && j.answeredYes ? nil : j.answeredYes,
            source: Source.journal.rawValue, note: j.notes, createdAt: now)]
    }

    /// `day`: the day it was logged on when the caller knows it (a 1 AM cup on the day still open); else
    /// the calendar day of its time.
    static func entry(fromCaffeine c: CaffeineIntake, source: Source, day: String? = nil) -> LogEntryRow {
        let at = Int(c.at.timeIntervalSince1970)
        return LogEntryRow(id: "caffeine-\(c.id.uuidString)", deviceId: deviceId, item: "coffee",
                           day: day ?? NoopCycleDay.day(for: c.at), start: at, amount: c.mg, unit: c.mg == nil ? nil : "mg",
                           source: c.isImported ? Source.health.rawValue : source.rawValue, createdAt: at)
    }

    /// The caffeine in a day's logged food, as day-log rows under each food's own id: a food with caffeine, or a
    /// coffee or tea whose dose nobody gave (no amount: unknown, never zero). A food never writes a coffee row of its
    /// own, so with the day's coffee and tea rows every drink is counted once, wherever it was logged.
    @MainActor static func caffeineRows(_ day: FoodLog.Day) -> [LogEntryRow] {
        day.foods.compactMap { entry, food in
            let kind = Repository.drinkKind(food)
            let mg = food.nutrients[.caffeine]
            if let mg, mg <= 0 { return nil }
            guard mg != nil || kind == .coffee || kind == .tea else { return nil }
            return LogEntryRow(id: entry.id, deviceId: deviceId, item: kind == .tea ? "tea" : "coffee", day: entry.day,
                               start: entry.start, amount: mg, unit: mg == nil ? nil : "mg", source: entry.source,
                               note: food.name, createdAt: entry.createdAt)
        }
    }

    /// The water a logged drink brings: its usual size per cup. Coffee given in mg is one cup; alcohol counts
    /// only when the note names beer or wine, and wine's water counts nothing (`HydrationDrink.factor`).
    static func drinkCredit(item: String, amount: Double?, unit: String?, note: String?) -> (drink: HydrationDrink, ml: Int)? {
        let drink: HydrationDrink
        switch item {
        case "tea": drink = .tea
        case "coffee": drink = .coffee
        case "electrolytes": drink = .electrolyte
        case "alcohol":
            let n = (note ?? "").lowercased()
            if n.contains("beer") { drink = .beer } else if n.contains("wine") { drink = .wine } else { return nil }
        default: return nil
        }
        let cups = unit == nil ? max(1, Int((amount ?? 1).rounded())) : 1
        return (drink, drink.usualSize * cups)
    }

    /// The Body measurement a logged weigh-in wrote: named by the row's first time, which an edit never changes.
    static func weightMeasurementId(_ row: LogEntryRow) -> String? {
        guard row.item == "weight", row.id.hasPrefix("m-weight-") else { return nil }
        return "body-weight-" + row.id.dropFirst("m-weight-".count)
    }

    static func entry(fromWater w: HydrationEntry, day: String, source: Source) -> LogEntryRow {
        let at = Int(w.loggedAt.timeIntervalSince1970)
        return LogEntryRow(id: "water-\(w.id.uuidString)", deviceId: deviceId, item: "water", day: day,
                           start: at, amount: Double(w.amountMl), unit: "ml", source: source.rawValue,
                           note: w.kind == .water ? nil : w.kind.name, createdAt: at)
    }

    static func importedWater(day: String, ml: Double, now: Int) -> LogEntryRow {
        LogEntryRow(id: "health-water-\(day)", deviceId: deviceId, item: "water", day: day, amount: ml,
                    unit: "ml", source: Source.health.rawValue, createdAt: now)
    }

    /// Drinks another app wrote to Health: `h-water-<kind>-<sample id>`.
    static let importedDrinkPrefix = "h-water-"
    static func isImportedWater(_ id: String) -> Bool { id.hasPrefix(importedDrinkPrefix) || id.hasPrefix("health-water-") }

    /// Filed under the calendar day of its time, as everything read from Health is. The note names the app, after the
    /// drink's own name when it was not water ("Coffee · Bottle").
    static func entry(fromImported d: ImportedDrinks.Drink) -> LogEntryRow {
        let kind = d.kind.flatMap(HydrationDrink.init(rawValue:)) ?? .water
        return LogEntryRow(id: "\(importedDrinkPrefix)\(kind.rawValue)-\(d.id)", deviceId: deviceId, item: "water",
                           day: Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(d.at))), start: d.at,
                           amount: d.ml, unit: "ml", source: Source.health.rawValue,
                           note: kind == .water ? d.app : "\(kind.name) · \(d.app)", createdAt: d.at)
    }

    static func mood(day: String, value: Int, now: Int) -> LogEntryRow {
        LogEntryRow(id: "mood-\(day)", deviceId: deviceId, item: "mood", day: day, amount: Double(value),
                    unit: "score", source: source.rawValue, createdAt: now)
    }
}

// MARK: - Reads and the write doors

extension Repository {

    /// Points the caffeine list at the log and copies the older stores in once. Called at launch.
    func startLogBook() {
        CaffeineLogStore.shared.onChange = { [weak self] old, new, source in
            let day = LogBook.day
            Task { await self?.mirrorCaffeine(old: old, new: new, source: source, day: day) }
        }
        Task { await migrateToLogBookIfNeeded() }
        NoopJournalPrefs.addEnergyOnce()
    }

    func logEntries(from: String, to: String) async -> [LogEntryRow] {
        guard let store = await storeHandle() else { return [] }
        // Sober's notes (a reason, an urge) are read by `SoberStore` alone.
        return ((try? await store.logEntries(deviceId: LogBook.deviceId, from: from, to: to)) ?? [])
            .filter { !DetoxLog.quietItems.contains($0.item) }
    }

    func logEntries(day: String) async -> [LogEntryRow] { await logEntries(from: day, to: day) }

    private var nowSeconds: Int { Int(Date().timeIntervalSince1970) }

    /// The caffeine list changed: copy what was added, drop what was removed.
    func mirrorCaffeine(old: [CaffeineIntake], new: [CaffeineIntake], source: LogBook.Source, day: String? = nil) async {
        guard let store = await storeHandle() else { return }
        let oldIds = Set(old.map(\.id)), newIds = Set(new.map(\.id))
        var added = new.filter { !oldIds.contains($0.id) }.map { LogBook.entry(fromCaffeine: $0, source: source, day: day) }
        let removed = old.filter { !newIds.contains($0.id) }.map { "caffeine-\($0.id.uuidString)" }
        // An intake Undo put back finds its row already restored, note and day as they were: keep that row.
        let restored = Set(((try? await store.logEntries(deviceId: LogBook.deviceId, ids: added.map(\.id))) ?? []).map(\.id))
        added.removeAll { restored.contains($0.id) }
        // The day each removed cup was filed under, read before its row goes.
        let filed = Dictionary(((try? await store.logEntries(deviceId: LogBook.deviceId, ids: removed)) ?? []).map { ($0.id, $0.day) },
                               uniquingKeysWith: { a, _ in a })
        _ = try? await store.upsertLogEntries(added)
        _ = try? await store.deleteLogEntries(ids: removed)
        let changed = Set(added.map(\.day) + old.filter { !newIds.contains($0.id) }.map {
            filed["caffeine-\($0.id.uuidString)"] ?? NoopCycleDay.day(for: $0.at)
        })
        for day in changed { await syncLateCaffeine(day: day) }
        for row in added { HealthIntakeOutbox.mark(row) }
        for c in old where !newIds.contains(c.id) && !c.isImported { HealthIntakeOutbox.mark(.caffeine, id: "caffeine-\(c.id.uuidString)") }
    }

    /// When this wearer usually sleeps, from their last three weeks of nights.
    func usualRoutine() async -> (bedtime: Int, wake: Int) {
        let now = Int(Date().timeIntervalSince1970)
        // Strap and imported nights alike (`sleepSessions(from:to:)` reads imports only); naps don't set the routine.
        let nights = await allSleepSessions(days: 21).filter { $0.endTs <= now && $0.endTs - $0.startTs >= 3 * 3600 }
        let cal = Calendar.current
        func minute(_ ts: Int) -> Int {
            let parts = cal.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: TimeInterval(ts)))
            return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
        return (LogTimeline.usualMinute(nights.map { minute($0.startTs) }) ?? 23 * 60,
                LogTimeline.usualMinute(nights.map { minute($0.endTs) }) ?? 7 * 60)
    }

    /// Tonight's bedtime by the alarm, else the usual one.
    func eveningBedtime() async -> Int {
        if let bed = TonightBed.alarmMinute() { return bed }
        return await usualRoutine().bedtime
    }

    /// Late caffeine is never asked: any caffeine logged late answers yes, and taking the last one
    /// away takes the answer back. An answer the wearer gave by hand is theirs and stays.
    func syncLateCaffeine(day: String) async {
        guard let item = LogCatalog.item(id: "lateCaffeine") else { return }
        let rows = await logEntries(day: day)
        let routine = await usualRoutine()
        let cal = Calendar.current
        let late = rows.contains { row in
            guard LogCatalog.caffeineItems.contains(row.item), let start = row.start else { return false }
            let parts = cal.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: TimeInterval(start)))
            return LogTimeline.isLateCaffeine(minute: (parts.hour ?? 0) * 60 + (parts.minute ?? 0),
                                              bedtime: routine.bedtime, wake: routine.wake)
        }
        let current = rows.first { $0.item == item.id }
        if late, current == nil {
            await LogBook.$source.withValue(.auto) {
                await saveJournalAnswer(day: day, question: item.question, answeredYes: true)
            }
        } else if !late, current?.source == LogBook.Source.auto.rawValue {
            for q in item.questions { await clearJournalAnswer(day: day, question: q) }
        }
    }

    func mirrorWater(_ entry: HydrationEntry, day: String) async {
        // Tea, coffee, electrolytes and alcohol are on the timeline as themselves already.
        guard entry.kind.sideItem == nil, let store = await storeHandle() else { return }
        _ = try? await store.upsertLogEntries([LogBook.entry(fromWater: entry, day: day, source: LogBook.source)])
    }

    func mirrorWaterRemoved(id: UUID) async {
        guard let store = await storeHandle() else { return }
        _ = try? await store.deleteLogEntries(ids: ["water-\(id.uuidString)"])
    }

    func mirrorWaterEdited(id: UUID, amountMl: Int) async {
        guard let store = await storeHandle(),
              var row = try? await store.logEntries(deviceId: LogBook.deviceId, ids: ["water-\(id.uuidString)"]).first
        else { return }
        guard amountMl > 0 else { _ = try? await store.deleteLogEntries(ids: [row.id]); return }
        row.amount = Double(amountMl)
        row.editedAt = nowSeconds
        _ = try? await store.upsertLogEntries([row])
    }

    func mirrorImportedWater(_ mlByDay: [String: Double]) async {
        guard let store = await storeHandle() else { return }
        let now = nowSeconds
        let keep = mlByDay.filter { $0.value > 0 }.map { LogBook.importedWater(day: $0.key, ml: $0.value, now: now) }
        let drop = mlByDay.filter { $0.value <= 0 }.map { "health-water-\($0.key)" }
        _ = try? await store.upsertLogEntries(keep)
        _ = try? await store.deleteLogEntries(ids: drop)
    }

    func mirrorMood(day: String, value: Int?) async {
        guard let store = await storeHandle() else { return }
        if let value {
            _ = try? await store.upsertLogEntries([LogBook.mood(day: day, value: value, now: nowSeconds)])
        } else {
            _ = try? await store.deleteLogEntries(ids: ["mood-\(day)"])
        }
    }

    /// A native journal answer was written. Counted items keep one entry per tap; everything else keeps
    /// one entry per day.
    func mirrorJournal(day: String, question: String, answeredYes: Bool, value: Double?, notes: String?) async {
        PersonalInsightsStore.invalidate()
        let item = LogBook.item(forQuestion: question)
        guard !LogBook.ownedElsewhere.contains(item), let store = await storeHandle() else { return }
        let now = nowSeconds
        let dayId = "j-\(day)-\(item)"
        let source = LogBook.source
        guard LogBook.countedItems.contains(item) else {
            let row = LogEntryRow(id: dayId, deviceId: LogBook.deviceId, item: item, day: day, amount: value,
                                  answer: answeredYes, source: source.rawValue, note: notes, createdAt: now,
                                  editedAt: now)
            _ = try? await store.upsertLogEntries([row])
            return
        }
        let all = (try? await store.logEntries(deviceId: LogBook.deviceId, from: day, to: day)) ?? []
        let taps = all.filter { $0.item == item && $0.answer != false }
        let target = answeredYes ? max(1, value ?? 1) : 0
        let total = taps.reduce(0) { $0 + LogBook.weight($1) }
        if target > total + 1e-9 {
            // A day other than today has no honest time for the tap, so it goes on the shelf.
            let today = day == NoopCycleDay.day()
            let row = LogEntryRow(id: UUID().uuidString, deviceId: LogBook.deviceId, item: item, day: day,
                                  start: today ? now : nil, amount: target - total == 1 ? nil : target - total,
                                  source: source.rawValue, note: notes, createdAt: now)
            _ = try? await store.upsertLogEntries([row])
            // A tap after a "no" replaces the no.
            if all.contains(where: { $0.id == dayId && $0.answer == false }) {
                _ = try? await store.deleteLogEntries(ids: [dayId])
            }
        } else {
            let plan = LogBook.shrink(taps, to: target)
            _ = try? await store.deleteLogEntries(ids: plan.delete)
            // A filled count the wearer changed is theirs from now on.
            _ = try? await store.upsertLogEntries(plan.rewrite.map { row in
                guard LogBook.isFilled(row) else { return row }
                var r = row
                r.source = source.rawValue
                return r
            })
            // Teas and energy drinks taken back or cut down from the journal's count.
            for row in taps where plan.delete.contains(row.id) || plan.rewrite.contains(where: { $0.id == row.id }) {
                HealthIntakeOutbox.mark(row)
            }
        }
        if !answeredYes {
            // A "no" is an answer, not just an empty day.
            let no = LogEntryRow(id: dayId, deviceId: LogBook.deviceId, item: item, day: day, answer: false,
                                 source: source.rawValue, createdAt: now, editedAt: now)
            _ = try? await store.upsertLogEntries([no])
        }
    }

    func mirrorJournalCleared(day: String, question: String) async {
        PersonalInsightsStore.invalidate()
        let item = LogBook.item(forQuestion: question)
        guard !LogBook.ownedElsewhere.contains(item), let store = await storeHandle() else { return }
        let rows = (try? await store.logEntries(deviceId: LogBook.deviceId, from: day, to: day)) ?? []
        let cleared = rows.filter { $0.item == item && $0.source != LogBook.Source.health.rawValue }
        _ = try? await store.deleteLogEntries(ids: cleared.map(\.id))
        for row in cleared { HealthIntakeOutbox.mark(row) }
        // The wearer cleared it: a fill never answers that day again.
        if JournalFill.canFill(item), !JournalFill.isFill(LogBook.source.rawValue) {
            _ = try? await store.upsertLogEntries([JournalFill.declinedRow(day: day, item: item, now: nowSeconds)])
        }
    }

    // MARK: One-time copy

    /// Copies every older store into the log once. Ids are derived from the source rows, so running it
    /// twice writes the same rows again rather than doubling them.
    func migrateToLogBookIfNeeded(defaults: UserDefaults = .standard) async {
        guard !defaults.bool(forKey: LogBook.migratedKey), let store = await storeHandle() else { return }
        let now = nowSeconds
        let today = Repository.localDayKey(Date())
        var rows: [LogEntryRow] = []

        let journal = (try? await store.journalEntries(deviceId: Self.journalDeviceId, from: "1970-01-01", to: today)) ?? []
        rows += journal.flatMap { LogBook.entries(fromJournal: $0, now: now) }

        let caffeine = CaffeineLogStore.shared.intakes
        rows += caffeine.map { LogBook.entry(fromCaffeine: $0, source: .migration) }

        // Coffee before the caffeine list's two-day memory only survives as the journal's day count.
        let cupsByDay = Dictionary(grouping: caffeine.filter { !$0.isImported }, by: { Repository.localDayKey($0.at) })
        for j in journal where j.question == "Coffee" && j.answeredYes {
            let missing = Int((j.numericValue ?? 1).rounded()) - (cupsByDay[j.day]?.count ?? 0)
            guard missing > 0 else { continue }
            rows.append(LogEntryRow(id: "m-coffee-\(j.day)", deviceId: LogBook.deviceId, item: "coffee", day: j.day,
                                    amount: missing == 1 ? nil : Double(missing), unit: missing == 1 ? nil : "cups",
                                    source: LogBook.Source.migration.rawValue, createdAt: now))
        }

        for (day, entries) in allHydrationEntryDays() {
            rows += entries.filter { $0.kind.sideItem == nil }.map { LogBook.entry(fromWater: $0, day: day, source: .migration) }
            // An older build banked the day total without keeping each drink: keep the difference.
            let banked = await hydrationManualTotal(day: day)
            let listed = HydrationEntries.total(entries)
            if banked - listed > 0.5 {
                rows.append(LogEntryRow(id: "m-water-\(day)", deviceId: LogBook.deviceId, item: "water", day: day,
                                        amount: banked - listed, unit: "ml",
                                        source: LogBook.Source.migration.rawValue, createdAt: now))
            }
        }
        let imported = (try? await store.metricSeries(deviceId: HydrationStore.sourceId, key: HydrationStore.importedKey,
                                                      from: "1970-01-01", to: today)) ?? []
        // A restored log can already hold the day's drinks one by one.
        let detailed = await importedDrinks(from: "1970-01-01", to: today)
        rows += imported.filter { $0.value > 0 && detailed[$0.day] == nil }.map { LogBook.importedWater(day: $0.day, ml: $0.value, now: now) }

        for point in await moodSeries() {
            var row = LogBook.mood(day: point.day, value: Int(point.value.rounded()), now: now)
            row.source = LogBook.Source.migration.rawValue
            rows.append(row)
        }

        guard (try? await store.upsertLogEntries(rows)) != nil else { return }
        defaults.set(true, forKey: LogBook.migratedKey)
        #if DEBUG
        let problems = await logBookParity(days: 4000, defaults: defaults)
        print("[LogBook] copied \(rows.count) entries; parity \(problems.isEmpty ? "ok" : "\(problems.count) mismatches: \(problems.prefix(10))")")
        #endif
    }

    /// Every day that has per-drink water entries, read straight from their keys.
    func allHydrationEntryDays() -> [(String, [HydrationEntry])] {
        UserDefaults.standard.dictionaryRepresentation().keys
            .filter { $0.hasPrefix(HydrationStore.entriesKeyPrefix) }
            .map { String($0.dropFirst(HydrationStore.entriesKeyPrefix.count)) }
            .sorted()
            .map { ($0, hydrationEntries(day: $0)) }
            .filter { !$0.1.isEmpty }
    }

    // MARK: Parity — the old stores and the log must say the same thing

    /// Each line is one disagreement. Empty means the log holds everything the old stores hold.
    func logBookParity(days: Int = 60, defaults: UserDefaults = .standard) async -> [String] {
        guard let store = await storeHandle() else { return ["no store"] }
        let today = Repository.localDayKey(Date())
        let from = Repository.localDayKey(Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date())
        let log = (try? await store.logEntries(deviceId: LogBook.deviceId, from: from, to: today)) ?? []
        let byDayItem = Dictionary(grouping: log, by: { "\($0.day)|\($0.item)" })
        var problems: [String] = []

        let journal = (try? await store.journalEntries(deviceId: Self.journalDeviceId, from: from, to: today)) ?? []
        for j in journal {
            let item = LogBook.item(forQuestion: j.question)
            guard !LogBook.ownedElsewhere.contains(item) else { continue }
            let rows = byDayItem["\(j.day)|\(item)"] ?? []
            if LogBook.countedItems.contains(item) {
                let total = rows.filter { $0.answer != false }.reduce(0) { $0 + LogBook.weight($1) }
                let want = j.answeredYes ? max(1, j.numericValue ?? 1) : 0
                if abs(total - want) > 1e-6 { problems.append("\(j.day) \(item): journal \(want), log \(total)") }
                if !j.answeredYes, !rows.contains(where: { $0.answer == false }) { problems.append("\(j.day) \(item): no missing") }
            } else if rows.first?.answer != j.answeredYes || rows.first?.amount != j.numericValue {
                problems.append("\(j.day) \(item): journal \(j.answeredYes)/\(j.numericValue.map { "\($0)" } ?? "-"), log \(rows.first.map { "\($0.answer.map { "\($0)" } ?? "-")/\($0.amount.map { "\($0)" } ?? "-")" } ?? "none")")
            }
        }

        let ids = Set(log.map(\.id))
        for c in CaffeineLogStore.shared.intakes where !ids.contains("caffeine-\(c.id.uuidString)") {
            problems.append("caffeine \(c.at) missing")
        }

        for (day, entries) in allHydrationEntryDays() where day >= from {
            let logged = (byDayItem["\(day)|water"] ?? []).filter { $0.source != LogBook.Source.health.rawValue }
                .reduce(0) { $0 + ($1.amount ?? 0) }
            let banked = await hydrationManualTotal(day: day)
            if abs(logged - max(banked, HydrationEntries.total(entries))) > 0.5 {
                problems.append("\(day) water: store \(banked) ml, log \(logged) ml")
            }
        }

        let moods = await moodSeries(days: days + 1)
        for point in moods where point.day >= from {
            if byDayItem["\(point.day)|mood"]?.first?.amount != point.value.rounded() {
                problems.append("\(point.day) mood: store \(point.value), log missing")
            }
        }
        return problems
    }
}

// MARK: - Changing the log directly (the Timeline)
//
// While older stores still feed other screens, an edit goes through the door that owns the row, so
// the two never disagree. A row from Apple Health belongs to Health and stays read-only here.

extension Repository {

    func question(forItem id: String) -> String {
        LogCatalog.item(id: id)?.question ?? String(id.dropFirst(id.hasPrefix("q:") ? 2 : 0))
    }

    func questions(forItem id: String) -> [String] {
        LogCatalog.item(id: id)?.questions.nilIfEmpty ?? [question(forItem: id)]
    }

    private func dayRows(_ day: String, item: String) async -> [LogEntryRow] {
        await logEntries(day: day).filter { $0.item == item }
    }

    /// Log something for a day, at a time or with none. Returns the rows it made, which is what an undo
    /// takes back: reading the day afterwards can miss a row that is still on its way, or one that replaced another.
    /// A drink (tea, coffee, electrolytes, beer, wine) also counts toward water, as on the water screen. It
    /// keeps one row, its own: deleting it takes its water too (`deletePairedWater`). `creditWater` is false
    /// where the water screen has already logged it.
    @discardableResult
    func addLogEntry(item: String, day: String, start: Int?, end: Int? = nil, amount: Double? = nil, unit: String? = nil,
                     answer: Bool? = nil, note: String? = nil, source: LogBook.Source = .sheet,
                     creditWater: Bool = true) async -> [LogEntryRow] {
        FastLog.invalidate()
        PersonalInsightsStore.invalidate()
        // "Fast" from the Add sheet or Svea starts a fast: a row of its own, not the day's yes/no answer.
        if item == FastLog.item {
            let at = start.map { Date(timeIntervalSince1970: TimeInterval($0)) } ?? Date()
            return await startFast(day: day, start: at, source: source).map { [$0] } ?? []
        }
        let rows = await addLogRows(item: item, day: day, start: start, end: end, amount: amount, unit: unit,
                                    answer: answer, note: note, source: source)
        await noteTallyChange(item)
        // A sick day has no Sober notices (`SoberReminders`).
        if PersonalInsightsStore.sickItems.contains(item), let row = rows.first { DetoxLog.noteChange(row) }
        guard creditWater, !rows.isEmpty, answer != false,
              let credit = LogBook.drinkCredit(item: item, amount: amount, unit: unit, note: note) else { return rows }
        let at = rows.first?.start.map { Date(timeIntervalSince1970: TimeInterval($0)) } ?? Date()
        await logHydration(amountMl: credit.ml, day: day, at: at, drink: credit.drink)
        return rows
    }

    /// The water a drink row brought, logged at the same moment: removed with the row.
    /// Tells Health a Tally set changed, so its bout is rewritten (`HealthKitBridge.tallyChanged`).
    private func noteTallyChange(_ item: String) async {
        guard Tally.isTally(item) else { return }
        await MainActor.run { NotificationCenter.default.post(name: .noopTallyChanged, object: nil) }
    }

    private func deletePairedWater(_ row: LogEntryRow) async {
        if let match = pairedWater(row) { await deleteHydrationEntry(id: match.id, day: row.day) }
    }

    /// The water a drink's own row (coffee, tea, beer) credited: same kind, logged at the row's time.
    private func pairedWater(_ row: LogEntryRow) -> HydrationEntry? {
        guard let credit = LogBook.drinkCredit(item: row.item, amount: row.amount, unit: row.unit, note: row.note),
              let start = row.start else { return nil }
        // The nearest one: a drink moved next to another of its kind keeps its own water, which moved with it.
        let gap = { (e: HydrationEntry) in abs(e.loggedAt.timeIntervalSince1970 - Double(start)) }
        return hydrationEntries(day: row.day).filter { $0.kind == credit.drink && gap($0) < 2 }.min { gap($0) < gap($1) }
    }

    private func addLogRows(item: String, day: String, start: Int?, end: Int?, amount: Double?, unit: String?,
                            answer: Bool?, note: String?, source: LogBook.Source) async -> [LogEntryRow] {
        await LogBook.$source.withValue(source) { () -> [LogEntryRow] in
            guard let store = await storeHandle() else { return [] }
            let before = Set(await dayRows(day, item: item).map(\.id))
            let at = start.map { Date(timeIntervalSince1970: TimeInterval($0)) }
            switch item {
            case "coffee":
                if let at {
                    let old = CaffeineLogStore.shared.intakes
                    LogBook.$day.withValue(day) { CaffeineLogStore.shared.log(at: at, mg: unit == "mg" ? amount : nil) }
                    let now = CaffeineLogStore.shared.intakes
                    await mirrorCaffeine(old: old, new: now, source: source, day: day)
                    await syncOwnedJournal(day: day, item: item)
                    let oldIds = Set(old.map(\.id))
                    return now.filter { !oldIds.contains($0.id) }.map { LogBook.entry(fromCaffeine: $0, source: source, day: day) }
                } else {
                    let row = LogEntryRow(id: "m-coffee-\(UUID().uuidString)", deviceId: LogBook.deviceId, item: item, day: day,
                                          amount: amount, unit: unit, source: source.rawValue, createdAt: Int(Date().timeIntervalSince1970))
                    _ = try? await store.upsertLogEntries([row])
                    return [row]
                }
            case "weight":
                guard let amount, let start else { return [] }
                // The measurement is the record; the row is its place on the day.
                let body = BodyMeasurementRow(id: "body-weight-\(start)", deviceId: deviceId, ts: start, kind: .weight, value: amount)
                _ = try? await store.upsertBodyMeasurements([body])
                noteBodyChanged()
                await MainActor.run { NotificationCenter.default.post(name: .noopWeightRecorded, object: nil) }
                let row = LogEntryRow(id: "m-weight-\(start)", deviceId: LogBook.deviceId, item: item, day: day, start: start,
                                      amount: amount, unit: "kg", source: source.rawValue, createdAt: Int(Date().timeIntervalSince1970))
                _ = try? await store.upsertLogEntries([row])
                return [row]
            case "water":
                // A water row names its drink in the note (`entry(fromWater:)`): Undo and Copy keep juice as juice.
                let drink = HydrationDrink.allCases.first { $0 != .water && $0.name == note } ?? .water
                await logHydration(amountMl: Int((amount ?? 250).rounded()), day: day, at: at ?? Date(), drink: drink)
            case "mood":
                await saveMood(day: day, value: Int((amount ?? 3).rounded()))
            case FeltEnergy.item:
                // A copy is one more point at its own time; never a sum.
                guard let amount else { return [] }
                let now = Int(Date().timeIntervalSince1970)
                let row = LogEntryRow(id: "m-\(item)-\(UUID().uuidString)", deviceId: LogBook.deviceId, item: item, day: day,
                                      start: start, amount: amount, unit: "score", source: source.rawValue, createdAt: now)
                _ = try? await store.upsertLogEntries([row])
                return [row]
            case let id where Tally.isTally(id):
                // A Tally set is its own row and never a journal answer (`Tally`). The "m-" id keeps edits and
                // deletes away from the journal too.
                guard let amount, amount > 0 else { return [] }
                let row = LogEntryRow(id: "m-tally-\(UUID().uuidString)", deviceId: LogBook.deviceId, item: item, day: day,
                                      start: start ?? Int(Date().timeIntervalSince1970), end: end, amount: amount, unit: unit,
                                      source: source.rawValue, note: note, createdAt: Int(Date().timeIntervalSince1970))
                _ = try? await store.upsertLogEntries([row])
                return [row]
            default:
                let q = question(forItem: item)
                let kind = LogCatalog.item(id: item)?.kind
                if LogBook.countedItems.contains(item) || kind == .count || (answer == nil && amount != nil) {
                    let total = await dayRows(day, item: item).filter { $0.answer != false }.reduce(0) { $0 + LogBook.weight($1) }
                    await saveJournalNumeric(day: day, question: q, value: total + (amount ?? 1), notes: note)
                } else if let start, await dayRows(day, item: item).contains(where: { $0.answer == true && $0.start != nil }) {
                    // A second sauna the same day: the journal's yes stands, the timeline gains a row.
                    let row = LogEntryRow(id: UUID().uuidString, deviceId: LogBook.deviceId, item: item, day: day, start: start,
                                          end: end, answer: true, source: source.rawValue, note: note, createdAt: Int(Date().timeIntervalSince1970))
                    _ = try? await store.upsertLogEntries([row])
                    return [row]
                } else {
                    await saveJournalAnswer(day: day, question: q, answeredYes: answer ?? true, notes: note)
                }
            }
            // The doors stamp "now" or nothing; the wearer chose the time.
            let fresh = await dayRows(day, item: item).filter {
                !before.contains($0.id) || ($0.id.hasPrefix("j-") && $0.start == nil)
            }
            let stamped = fresh.map { row -> LogEntryRow in
                var r = row
                r.start = start
                r.end = end
                return r
            }
            _ = try? await store.upsertLogEntries(stamped)
            for row in stamped { HealthIntakeOutbox.mark(row) }
            if LogCatalog.caffeineItems.contains(item) { await syncLateCaffeine(day: day) }
            await syncOwnedJournal(day: day, item: item)
            return stamped
        }
    }

    /// Insights read coffee and water as day counts in the journal. The tiles that kept those are gone,
    /// so the count follows the log. Water from Health is not a glass you logged.
    /// The journal's coffee count for `day`, after rows moved day (`IntakeRefile`).
    func resyncCoffeeJournal(day: String) async { await syncOwnedJournal(day: day, item: "coffee") }

    private func syncOwnedJournal(day: String, item: String) async {
        guard LogBook.ownedElsewhere.contains(item) else { return }
        let n = await dayRows(day, item: item).filter { $0.source != LogBook.Source.health.rawValue }
            .reduce(0) { $0 + (item == "water" ? 1 : LogBook.weight($1)) }
        let question = question(forItem: item)
        if n > 0 {
            await saveJournalNumeric(day: day, question: question, value: n)
        } else {
            await clearJournalAnswer(day: day, question: question)
        }
    }

    /// A row about to be deleted, with what it wrote beside itself, so Undo puts back the same records: the same
    /// ids, end time, drink and amount, not a new row rebuilt from what the Timeline shows.
    struct DeletedLogEntry {
        let row: LogEntryRow
        /// A water row's own drink, or the water a drink row brought.
        var water: HydrationEntry?
        var caffeine: CaffeineIntake?
    }

    func deletedLogEntry(_ row: LogEntryRow) -> DeletedLogEntry {
        var kept = DeletedLogEntry(row: row)
        if row.id.hasPrefix("water-"), let id = UUID(uuidString: String(row.id.dropFirst(6))) {
            kept.water = hydrationEntries(day: row.day).first { $0.id == id }
        } else {
            kept.water = pairedWater(row)
        }
        if row.id.hasPrefix("caffeine-"), let id = UUID(uuidString: String(row.id.dropFirst(9))) {
            kept.caffeine = CaffeineLogStore.shared.intakes.first { $0.id == id }
        }
        return kept
    }

    /// Undo of a delete. Rows that are records of their own (a weigh-in, a fast, a coffee, a drink, a tally) come
    /// back as they were; a journal answer is logged again, as the journal keeps one per day.
    func restoreLogEntry(_ kept: DeletedLogEntry) async {
        let row = kept.row
        let ownRecord = ["m-", "water-", "caffeine-", FastLog.idPrefix, DetoxLog.idPrefix].contains { row.id.hasPrefix($0) } || row.item == FeltEnergy.item
        guard ownRecord, let store = await storeHandle() else {
            await addLogEntry(item: row.item, day: row.day, start: row.start, end: row.end, amount: row.amount, unit: row.unit,
                              answer: row.answer, note: row.note, source: LogBook.Source(rawValue: row.source) ?? .sheet)
            return
        }
        defer { DetoxLog.noteChange(row) }
        FastLog.invalidate()
        PersonalInsightsStore.invalidate()
        // The row first: the drink and intake below would otherwise write a bare copy of it.
        _ = try? await store.upsertLogEntries([row])
        if let water = kept.water {
            await LogBook.$source.withValue(LogBook.Source(rawValue: row.source) ?? .sheet) {
                await logHydration(amountMl: water.amountMl, day: row.day, at: water.loggedAt, drink: water.kind, id: water.id)
            }
            // A water row keeps its own note ("Orange juice"), which the mirror of its drink does not know.
            if row.id.hasPrefix("water-") { _ = try? await store.upsertLogEntries([row]) }
        }
        if let intake = kept.caffeine {
            LogBook.$day.withValue(row.day) { CaffeineLogStore.shared.restore(intake) }
        }
        if let measurement = LogBook.weightMeasurementId(row), let ts = row.start, let kg = row.amount {
            _ = try? await store.upsertBodyMeasurements([BodyMeasurementRow(id: measurement, deviceId: deviceId, ts: ts,
                                                                            kind: .weight, value: kg)])
            noteBodyChanged()
            await MainActor.run { NotificationCenter.default.post(name: .noopWeightRecorded, object: nil) }
        }
        if row.item == FastLog.item { await MainActor.run { NotificationCenter.default.post(name: .noopFastChanged, object: nil) } }
        if LogCatalog.caffeineItems.contains(row.item) { await syncLateCaffeine(day: row.day) }
        await syncOwnedJournal(day: row.day, item: row.item)
        HealthIntakeOutbox.mark(row)
        await noteTallyChange(row.item)
    }

    /// False when the row is not ours to remove (it came from Apple Health).
    @discardableResult
    func deleteLogEntry(_ row: LogEntryRow) async -> Bool {
        FastLog.invalidate()
        PersonalInsightsStore.invalidate()
        defer {
            Task { await noteTallyChange(row.item) }
            DetoxLog.noteChange(row)
        }
        guard row.source != LogBook.Source.health.rawValue, let store = await storeHandle() else { return false }
        await deletePairedWater(row)
        if row.id.hasPrefix("water-"), let id = UUID(uuidString: String(row.id.dropFirst(6))) {
            await deleteHydrationEntry(id: id, day: row.day)
        } else if row.id.hasPrefix("caffeine-"), let id = UUID(uuidString: String(row.id.dropFirst(9))) {
            CaffeineLogStore.shared.remove(id)
            _ = try? await store.deleteLogEntries(ids: [row.id])
        } else if row.item == "mood" {
            await clearMood(day: row.day)
        } else if row.item == FeltEnergy.item {
            _ = try? await store.deleteLogEntries(ids: [row.id])
        } else if row.id.hasPrefix("m-") {
            _ = try? await store.deleteLogEntries(ids: [row.id])
            if row.item == FoodLog.item { await deleteFoodDetails(id: row.id) }
            if let measurement = LogBook.weightMeasurementId(row) {
                _ = try? await store.deleteBodyMeasurement(id: measurement)
                noteBodyChanged()
            }
            if CycleLog.isCycleItem(row.item) { await cycleChanged(ids: [row.id]) }
        } else {
            _ = try? await store.deleteLogEntries(ids: [row.id])
            let others = await dayRows(row.day, item: row.item).filter { $0.answer != false }
            let left = others.reduce(0) { $0 + LogBook.weight($1) }
            if row.answer == true, !others.isEmpty {
                // Another one that day remains, so the journal's yes stays true. Keep the day's row id.
                if !others.contains(where: { $0.id == row.id }), row.id.hasPrefix("j-"), var heir = others.first {
                    _ = try? await store.deleteLogEntries(ids: [heir.id])
                    HealthIntakeOutbox.mark(heir)
                    heir = LogEntryRow(id: row.id, deviceId: heir.deviceId, item: heir.item, day: heir.day, start: heir.start,
                                       end: heir.end, amount: heir.amount, unit: heir.unit, answer: heir.answer, source: heir.source,
                                       note: heir.note, createdAt: heir.createdAt, editedAt: heir.editedAt)
                    _ = try? await store.upsertLogEntries([heir])
                }
            } else if left > 0, row.answer == nil {
                await saveJournalNumeric(day: row.day, question: question(forItem: row.item), value: left)
            } else {
                for q in questions(forItem: row.item) { await clearJournalAnswer(day: row.day, question: q) }
            }
        }
        if LogCatalog.caffeineItems.contains(row.item) { await syncLateCaffeine(day: row.day) }
        await syncOwnedJournal(day: row.day, item: row.item)
        HealthIntakeOutbox.mark(row)
        return true
    }

    /// Set a row's time, end, amount and note. An end before the start is dropped.
    func updateLogEntry(_ row: LogEntryRow, start: Int?, end: Int?, amount: Double?, note: String?) async {
        FastLog.invalidate()
        PersonalInsightsStore.invalidate()
        defer {
            Task { await noteTallyChange(row.item) }
            DetoxLog.noteChange(row)
        }
        guard row.source != LogBook.Source.health.rawValue, let store = await storeHandle() else { return }
        var next = row
        next.start = start
        next.end = start.flatMap { from in end.flatMap { $0 > from ? $0 : nil } }
        next.amount = amount
        next.note = note
        next.editedAt = Int(Date().timeIntervalSince1970)
        let at = start.map { Date(timeIntervalSince1970: TimeInterval($0)) }
        // A drink's water moves with its row, so the two stay paired by time and go together on delete.
        if !row.id.hasPrefix("water-"), let at, start != row.start, let water = pairedWater(row) {
            retimeHydrationEntry(id: water.id, at: at, day: row.day)
        }
        if row.id.hasPrefix("water-"), let id = UUID(uuidString: String(row.id.dropFirst(6))) {
            if amount != row.amount, let amount { await updateHydrationEntry(id: id, amountMl: Int(amount.rounded()), day: row.day) }
            if let at { retimeHydrationEntry(id: id, at: at, day: row.day) }
        } else if row.id.hasPrefix("caffeine-"), let id = UUID(uuidString: String(row.id.dropFirst(9))), let at {
            CaffeineLogStore.shared.update(id, at: at, mg: amount)
        }
        _ = try? await store.upsertLogEntries([next])
        if CycleLog.isCycleItem(row.item) { await cycleChanged(ids: [row.id]) }
        // The weigh-in's measurement moves with its row; it keeps the id the row was logged with.
        if let measurement = LogBook.weightMeasurementId(row), let ts = next.start ?? row.start, let kg = next.amount {
            _ = try? await store.updateBodyMeasurement(id: measurement, ts: ts, value: kg)
            noteBodyChanged()
        }
        if amount != row.amount, !row.id.hasPrefix("water-"), !row.id.hasPrefix("caffeine-"), !row.id.hasPrefix("m-"), row.item != "mood", row.item != FeltEnergy.item {
            let total = await dayRows(row.day, item: row.item).filter { $0.answer != false }.reduce(0) { $0 + LogBook.weight($1) }
            await saveJournalNumeric(day: row.day, question: question(forItem: row.item), value: total)
        }
        if row.item == "mood", let amount { await saveMood(day: row.day, value: Int(amount.rounded())) }
        if LogCatalog.caffeineItems.contains(row.item) { await syncLateCaffeine(day: row.day) }
        // A food's kcal edited on the Timeline scales everything it held; its name follows the note.
        if row.item == FoodLog.item, var food = await food(for: row) {
            if let amount, let old = row.amount, old > 0, abs(amount - old) > 0.5 {
                food.nutrients = food.nutrients.scaled(by: amount / old)
                food.servings *= amount / old
                food.grams = food.grams.map { $0 * amount / old }
            }
            if let note, !note.trimmingCharacters(in: .whitespaces).isEmpty { food.name = note }
            _ = try? await store.upsertFoodLogs([food])
            FoodLog.changed()
        }
        HealthIntakeOutbox.mark(row)
    }

    /// The entry on another day, with the water, coffee or food details that belong to it. Returns it as it stands
    /// there. A row of its own keeps its id; a journal answer is given again on the new day, as the journal keeps
    /// one per day, and taken back from the old one only once that is written.
    @discardableResult
    func moveLogEntry(_ row: LogEntryRow, to day: String, start: Int?, end: Int?, amount: Double?, note: String?) async -> LogEntryRow? {
        guard day != row.day, row.source != LogBook.Source.health.rawValue, row.item != "mood",
              let store = await storeHandle() else { return nil }
        // Its new time and figures first, by the same door as any edit; then the day.
        await updateLogEntry(row, start: start, end: end, amount: amount, note: note)
        guard var moved = (try? await store.logEntries(deviceId: LogBook.deviceId, ids: [row.id]))?.first else { return nil }
        let ownRecord = ["m-", "water-", "caffeine-", FastLog.idPrefix, DetoxLog.idPrefix].contains { row.id.hasPrefix($0) } || row.item == FeltEnergy.item
        guard ownRecord else {
            let made = await addLogEntry(item: moved.item, day: day, start: moved.start, end: moved.end, amount: moved.amount, unit: moved.unit,
                                         answer: moved.amount == nil ? moved.answer : nil, note: moved.note,
                                         source: LogBook.isFilled(moved) ? .sheet : LogBook.Source(rawValue: moved.source) ?? .sheet,
                                         creditWater: pairedWater(moved) != nil)
            guard let there = made.first else { return nil }
            await deleteLogEntry(moved)
            return there
        }
        let water = row.id.hasPrefix("water-")
            ? hydrationEntries(day: row.day).first { "water-\($0.id.uuidString)" == row.id } : pairedWater(moved)
        if let water {
            await moveHydrationEntries([water], from: row.day, to: day)
            HealthIntakeOutbox.mark(.water, id: water.id.uuidString, day: day)
        }
        moved.day = day
        guard (try? await store.upsertLogEntries([moved])) != nil else { return nil }
        if row.item == FoodLog.item { FoodLog.changed() }
        if CycleLog.isCycleItem(row.item) { await cycleChanged(ids: [row.id]) }
        for d in [row.day, day] {
            if LogCatalog.caffeineItems.contains(row.item) { await syncLateCaffeine(day: d) }
            await syncOwnedJournal(day: d, item: row.item)
        }
        HealthIntakeOutbox.mark(moved)
        await noteTallyChange(row.item)
        return moved
    }

    /// A copy lands on `day`; `start` nil keeps it on that day's shelf.
    func copyLogEntry(_ row: LogEntryRow, to day: String, start: Int?) async {
        defer { Task { await noteTallyChange(row.item) } }
        if row.item == FoodLog.item {
            guard let food = await food(for: row) else { return }
            await addFood(FoodDraft(name: food.name, brand: food.brand, serving: food.serving, servings: food.servings,
                                    grams: food.grams, nutrients: food.nutrients, source: food.source,
                                    barcode: food.barcode, foodId: food.foodId, estimate: food.estimate, makeup: food.makeup),
                          day: day, start: start, source: .copy)
            return
        }
        await addLogEntry(item: row.item, day: day, start: start,
                          end: row.end.flatMap { end in row.start.flatMap { from in start.map { $0 + end - from } } },
                          amount: row.amount, unit: row.unit, answer: row.answer, note: row.note, source: .copy)
    }
}

private extension Array {
    var nilIfEmpty: [Element]? { isEmpty ? nil : self }
}

// MARK: - What the Timeline draws (pure, unit-tested)

enum LogTimeline {
    struct Span: Identifiable, Equatable {
        enum Kind { case sleep, workout }
        let id: String
        let kind: Kind
        let title: String
        let symbol: String
        let start: Int
        let end: Int
        /// When it really began; a night that started yesterday still sits at the top of today.
        var began: Int?
        /// "412 kcal · 142 bpm".
        var detail: String?
        var stages: [Stage] = []
        /// The sport, for its logo; nil on sleep.
        var sport: String?
        /// Lifting wears the strength colour and figure, as across Fitness.
        var strength = false
        /// A workout's stored strain, 0–100.
        var strain: Double?

        struct Stage: Equatable, Decodable {
            let start: Int
            let end: Int
            let stage: String
        }

        var duration: Int { end - (began ?? start) }
        /// A sleep under three hours.
        var isNap: Bool { kind == .sleep && duration < 3 * 3600 }
    }

    struct Total: Equatable {
        let item: String
        let value: String?
    }

    enum Node: Identifiable, Equatable {
        case entry(LogEntryRow)
        case cluster([LogEntryRow])
        /// Foods eaten together: one meal card.
        case meal([LogEntryRow])
        case span(Span)
        /// Something planned: its id, start and end (equal for a moment).
        case plan(String, Int, Int)
        /// An hour with nothing in it, offering to log there.
        case hour(Int)
        case now(Int)
        /// Later today, from the wearer's own routine: "kitchen" or "bedtime", and when.
        case ahead(String, Int)

        var id: String {
            switch self {
            case .entry(let r): r.id
            case .cluster(let rows): "cluster-" + (rows.first?.id ?? "")
            case .meal(let rows): "meal-" + (rows.first?.id ?? "")
            case .span(let s): s.id
            case .plan(let id, _, _): "plan-\(id)"
            case .hour(let ts): "hour-\(ts)"
            case .now: "now"
            case .ahead(let kind, _): "ahead-\(kind)"
            }
        }

        var time: Int {
            switch self {
            case .entry(let r): r.start ?? 0
            case .cluster(let rows): rows.first?.start ?? 0
            case .meal(let rows): rows.first?.start ?? 0
            case .span(let s): s.start
            case .plan(_, let start, _): start
            case .hour(let ts): ts
            case .now(let t): t
            case .ahead(_, let t): t
            }
        }
    }

    static let clusterWindow = 30 * 60
    /// Foods logged this close together are one meal.
    static let mealWindow = 45 * 60

    /// Untimed entries, for the shelf. A "no" is an answer for the Journal, not a thing that happened.
    static func shelf(_ rows: [LogEntryRow]) -> [LogEntryRow] {
        rows.filter { $0.start == nil && $0.answer != false && !LogCatalog.automatic.contains($0.item) && !LogBook.isFilled($0) }
    }

    /// The day as rows. `now` is set only on today. With `dayStart`, every hour with nothing in it gets
    /// a row of its own, from the first thing of the day (6:00 at the latest) to 23:00.
    static func nodes(rows: [LogEntryRow], spans: [Span], now: Int?, dayStart: Int? = nil,
                      plans: [(id: String, start: Int, end: Int)] = [], ahead: [(kind: String, at: Int)] = []) -> [Node] {
        let all = rows.filter { $0.start != nil && $0.answer != false }.sorted { ($0.start ?? 0) < ($1.start ?? 0) }
        let foods = all.filter { $0.item == FoodLog.item }
        let timed = all.filter { $0.item != FoodLog.item }
        var events: [(time: Int, end: Int, node: Node)] = []
        // Foods gather into meals of their own; a coffee beside breakfast stays its own row.
        var meal: [LogEntryRow] = []
        for food in foods {
            if let last = meal.last?.start, (food.start ?? 0) - last > mealWindow {
                events.append((meal[0].start ?? 0, last, .meal(meal)))
                meal = []
            }
            meal.append(food)
        }
        if let first = meal.first?.start, let last = meal.last?.start { events.append((first, last, .meal(meal))) }
        var run: [LogEntryRow] = []
        func flush() {
            guard let first = run.first?.start, let last = run.last?.start else { return }
            events.append((first, last, run.count == 1 ? .entry(run[0]) : .cluster(run)))
            run = []
        }
        for row in timed {
            // Something that lasts stands on its own and holds the hours it covers.
            if let start = row.start, let end = row.end, end > start {
                flush()
                events.append((start, end, .entry(row)))
                continue
            }
            if let last = run.last?.start, (row.start ?? 0) - last > clusterWindow { flush() }
            run.append(row)
        }
        flush()
        events += spans.map { ($0.start, $0.end, .span($0)) }
        events += plans.map { ($0.start, $0.end, .plan($0.id, $0.start, $0.end)) }
        if let now { events.append((now, now, .now(now))) }
        events += ahead.map { ($0.at, $0.at, .ahead($0.kind, $0.at)) }
        if let dayStart {
            let first = events.map(\.time).min().map { ($0 - dayStart) / 3600 } ?? 6
            let taken = events
            for hour in max(0, min(first, 6))...23 {
                let from = dayStart + hour * 3600, to = from + 3600
                if !taken.contains(where: { $0.time < to && $0.end >= from }) {
                    events.append((from, from, .hour(from)))
                }
            }
        }
        return events.sorted { $0.time < $1.time }.map(\.node)
    }

    /// Hours before bed that a meal counts as late, as in Food and your nights (`FoodBodyHabit.lateMeal`).
    static let kitchenLead = 3 * 3600

    /// Tonight's marks still ahead of `now`: when the kitchen closes and the usual bedtime.
    /// A bedtime before noon is after midnight, so it lands on the next calendar day.
    /// With an eating window (`windowEnd`, minutes past midnight, `windowMinutes` long), the kitchen closes when the
    /// window does, and the window's opening is a mark of its own ("window").
    static func ahead(bedtime: Int, dayStart: Int, now: Int, eats: Bool, windowEnd: Int? = nil, windowMinutes: Int = 8 * 60) -> [(kind: String, at: Int)] {
        let bed = dayStart + (bedtime < 12 * 60 ? bedtime + 1440 : bedtime) * 60
        var out: [(kind: String, at: Int)] = []
        let closes = windowEnd.map { dayStart + $0 * 60 } ?? bed - kitchenLead
        if eats, let windowEnd {
            let opens = dayStart + (windowEnd - windowMinutes) * 60
            if opens > now { out.append(("window", opens)) }
        }
        if eats, closes > now { out.append(("kitchen", closes)) }
        if bed > now { out.append(("bedtime", bed)) }
        return out
    }

    /// The row a finger on the ribbon is pointing at.
    static func nodeID(at ts: Int, in nodes: [Node]) -> String? {
        (nodes.last { $0.time <= ts } ?? nodes.first)?.id
    }

    /// The usual time of day for a set of minutes-past-midnight. Circular, so 23:50 and 00:10 average to midnight.
    static func usualMinute(_ minutes: [Int]) -> Int? {
        guard !minutes.isEmpty else { return nil }
        let angles = minutes.map { Double($0) / 1440 * 2 * .pi }
        let mean = atan2(angles.map { sin($0) }.reduce(0, +), angles.map { cos($0) }.reduce(0, +))
        let minute = Int((mean / (2 * .pi) * 1440).rounded())
        return ((minute % 1440) + 1440) % 1440
    }

    /// Hours before your usual bedtime that caffeine counts as late.
    static let lateCaffeineLead = 8 * 60

    /// The last good minute for caffeine before `bedtime`.
    static func caffeineCutoff(bedtime: Int) -> Int { ((bedtime - lateCaffeineLead) % 1440 + 1440) % 1440 }

    /// Late is relative to you: from eight hours before your usual bedtime until your usual wake-up.
    /// Asleep at 05:00 and up at 14:00, a coffee at 18:00 is an ordinary coffee.
    static func isLateCaffeine(minute: Int, bedtime: Int, wake: Int) -> Bool {
        let from = caffeineCutoff(bedtime: bedtime)
        let span = ((wake - from) % 1440 + 1440) % 1440
        let at = ((minute - from) % 1440 + 1440) % 1440
        return at < span
    }

    /// Identical entries in a run become one card with a count, the latest standing for them.
    static func stacks(_ rows: [LogEntryRow]) -> [[LogEntryRow]] {
        var out: [[LogEntryRow]] = []
        for row in rows {
            if let at = out.firstIndex(where: {
                let f = $0[0]
                return f.item == row.item && f.amount == row.amount && f.unit == row.unit && f.note == row.note
                    && f.end == nil && row.end == nil
            }) {
                out[at].append(row)
            } else {
                out.append([row])
            }
        }
        return out
    }

    /// What a run of entries came to, per item, in first-logged order: water 750 ml, coffee 2.
    static func totals(_ rows: [LogEntryRow]) -> [Total] {
        var order: [String] = []
        var groups: [String: [LogEntryRow]] = [:]
        for r in rows {
            if groups[r.item] == nil { order.append(r.item) }
            groups[r.item, default: []].append(r)
        }
        return order.map { item in
            let group = groups[item] ?? []
            if let unit = group.first?.unit, unit == "ml" || unit == "mg" {
                return Total(item: item, value: "\(Int(group.reduce(0) { $0 + ($1.amount ?? 0) }.rounded())) \(unit)")
            }
            // Food sums its energy: "1,058 kcal", however many foods it was.
            if group.first?.unit == "kcal" {
                return Total(item: item, value: "\(Int(group.reduce(0) { $0 + ($1.amount ?? 0) }.rounded()).formatted()) kcal")
            }
            let n = Int(group.reduce(0) { $0 + LogBook.weight($1) }.rounded())
            return Total(item: item, value: n > 1 ? "\(n)" : nil)
        }
    }

    /// "Water 750 ml · Coffee 2".
    static func summary(_ rows: [LogEntryRow], name: (String) -> String) -> String {
        totals(rows).map { t in t.value.map { "\(name(t.item)) \($0)" } ?? name(t.item) }.joined(separator: " · ")
    }

    static func hoursMinutes(_ seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        return minutes >= 60 ? String(localized: "\(minutes / 60)h \(minutes % 60)m") : String(localized: "\(minutes)m")
    }

    /// The day in one line: "7h 11m asleep · 750 ml water · 2 coffees · 3 more". Empty when nothing happened.
    static func headline(rows: [LogEntryRow], spans: [Span]) -> String {
        var parts: [String] = []
        let asleep = spans.filter { $0.kind == .sleep }.reduce(0) { $0 + $1.duration }
        if asleep > 0 { parts.append("\(hoursMinutes(asleep)) asleep") }
        let trained = spans.filter { $0.kind == .workout }.reduce(0) { $0 + $1.duration }
        if trained > 0 { parts.append(String(localized: "\(hoursMinutes(trained)) trained")) }
        let done = rows.filter { $0.answer != false }
        let water = done.filter { $0.item == "water" }.reduce(0) { $0 + ($1.amount ?? 0) }
        if water > 0 { parts.append(String(localized: "\(Int(water.rounded())) ml water")) }
        let cups = done.filter { $0.item == "coffee" }.count
        if cups > 0 { parts.append(cups == 1 ? "1 coffee" : String(localized: "\(cups) coffees")) }
        let others = done.filter { $0.item != "water" && $0.item != "coffee" && !LogCatalog.automatic.contains($0.item) && !LogBook.isFilled($0) }.count
        if others > 0 { parts.append(parts.isEmpty ? String(localized: "\(others) logged") : String(localized: "\(others) more")) }
        return parts.joined(separator: " · ")
    }

    static let starterUsuals = ["water", "coffee", "meal", "tea", "magnesium", "sauna", "stretching", "nap"]

    /// The dock's order: what the wearer pinned, then water, then what they log most.
    static func dock(pinned: [String], learned: [String], limit: Int = 8) -> [String] {
        var out: [String] = []
        // A weight needs its number, so it is typed, never a one-tap tile.
        for id in pinned + ["water"] + learned where !out.contains(id) && id != "weight" && fitsTile(id) { out.append(id) }
        return Array(out.prefix(limit))
    }

    /// A tile is a thing, not something once typed: "My mom was sick all week" and "10 min running" stay
    /// in the log and off the tiles.
    static func fitsTile(_ id: String) -> Bool {
        guard id.hasPrefix("q:") else { return true }
        let name = id.dropFirst(2)
        return name.split(separator: " ").count < 4 && !name.contains(where: \.isNumber)
    }

    /// What was happening at a moment, for a finger on the ribbon. Empty when nothing was.
    static func moment(at ts: Int, rows: [LogEntryRow], spans: [Span], name: (String) -> String) -> String {
        let near = rows.filter { row in
            guard let start = row.start, row.answer != false else { return false }
            return abs(start - ts) <= 15 * 60
        }
        if !near.isEmpty { return summary(near, name: name) }
        return spans.first { $0.start <= ts && ts <= $0.end }?.title ?? ""
    }

    static func stages(json: String?) -> [Span.Stage] {
        guard let data = json?.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([Span.Stage].self, from: data)) ?? []
    }
}
