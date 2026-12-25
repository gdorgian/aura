import Foundation
import WhoopStore
import StrandAnalytics

// MARK: - Food on the day log
//
// A logged food is a `logEntry` row (item "food", amount = kcal, note = the food's name) that the
// Timeline, Journal and week strip already draw, plus a `foodLog` row with everything it held. Both
// live under the day log's own device id, so a local reset clears them with the rest of the log.

/// A food about to be logged: what it is and how much of it was eaten.
struct FoodDraft: Equatable {
    var name: String
    var brand: String?
    var serving: String?
    var servings: Double = 1
    var grams: Double?
    /// For everything eaten (already times `servings`).
    var nutrients: Nutrients
    var source: String = "manual"
    var barcode: String?
    var foodId: String?
    /// Which nutrients are estimates, and from what.
    var estimate: NutrientEstimate?
    /// Its NOVA group and ingredients, when known.
    var makeup: FoodMakeup?

    /// Energy as given, or worked out from the macros when only those are known.
    var kcal: Double { nutrients[.energy] ?? nutrients.energyFromMacros }
}

enum FoodLog {
    static let item = "food"
    /// Library source for foods the AI read once and Aura kept: "Biscuit memory". The next time they are typed,
    /// the meal reader finds them on the phone and no AI is asked (9 Nov 2026).
    static let memorySource = "svea"
    static let idPrefix = "m-food-"

    /// The day's food, eaten in order.
    struct Day: Equatable {
        var foods: [(entry: LogEntryRow, food: FoodLogRow)]
        static func == (a: Day, b: Day) -> Bool { a.foods.map(\.food) == b.foods.map(\.food) && a.foods.map(\.entry) == b.foods.map(\.entry) }
        var total: Nutrients { Nutrients.total(foods.map(\.food.nutrients)) }
        var kcal: Double { foods.reduce(0) { $0 + ($1.food.nutrients[.energy] ?? $1.food.nutrients.energyFromMacros) } }
        var isEmpty: Bool { foods.isEmpty }
    }

    /// Breakfast, lunch, dinner or a snack, from the time of day. Used as a label, never stored as a rule.
    static func mealName(at date: Date, calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: date)
        switch hour {
        case 4..<11: return "Breakfast"
        case 11..<15: return "Lunch"
        case 17..<22: return "Dinner"
        default: return "Snack"
        }
    }
}

extension Repository {

    /// Log a food on `day` at `start`. Returns its day-log row (what an undo takes back).
    @discardableResult
    func addFood(_ draft: FoodDraft, day: String, start: Int?, source: LogBook.Source = .sheet) async -> LogEntryRow? {
        guard let store = await storeHandle() else { return nil }
        let now = Int(Date().timeIntervalSince1970)
        let id = FoodLog.idPrefix + UUID().uuidString
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let entry = LogEntryRow(id: id, deviceId: LogBook.deviceId, item: FoodLog.item, day: day, start: start,
                                amount: draft.kcal.rounded(), unit: "kcal", source: source.rawValue,
                                note: name.isEmpty ? "Food" : name, createdAt: now)
        var nutrients = draft.nutrients
        if nutrients[.energy] == nil, draft.kcal > 0 { nutrients[.energy] = draft.kcal }
        let food = FoodLogRow(id: id, deviceId: LogBook.deviceId, name: entry.note ?? "Food", brand: draft.brand,
                              serving: draft.serving, servings: draft.servings, grams: draft.grams, source: draft.source,
                              barcode: draft.barcode, foodId: draft.foodId, nutrients: nutrients, createdAt: now,
                              estimate: draft.estimate, makeup: draft.makeup)
        do {
            try await store.upsertLogEntries([entry])
            try await store.upsertFoodLogs([food])
        } catch {
            _ = try? await store.deleteLogEntries(ids: [id])
            return nil
        }
        if let foodId = draft.foodId { await markFoodUsed(foodId, at: now) }
        FoodLog.changed()
        HealthIntakeOutbox.mark(entry)
        return entry
    }

    /// Change what a logged food held or how much was eaten. The day-log row follows.
    func updateFood(_ entry: LogEntryRow, food: FoodLogRow) async {
        guard let store = await storeHandle() else { return }
        var e = entry
        e.amount = (food.nutrients[.energy] ?? food.nutrients.energyFromMacros).rounded()
        e.note = food.name
        e.editedAt = Int(Date().timeIntervalSince1970)
        _ = try? await store.upsertLogEntries([e])
        _ = try? await store.upsertFoodLogs([food])
        FoodLog.changed()
        HealthIntakeOutbox.mark(e)
    }

    /// The food eaten on `day`, in order.
    func foodDay(_ day: String) async -> FoodLog.Day {
        await foodDays(from: day, to: day)[day] ?? FoodLog.Day(foods: [])
    }

    /// Whether a day's food is logged in full. Once the wearer marks days, only the days marked as logged in full
    /// count; until then a day counts when it holds at least two foods and 800 kcal (a snack is not a day), unless it
    /// was marked as not. Maintenance and water read this one rule.
    nonisolated static func isCompleteFoodDay(_ day: String, food: [String: FoodLog.Day], marks: [String: Bool]) -> Bool {
        if let mark = marks[day] { return mark }
        guard !marks.values.contains(true), let d = food[day] else { return false }
        return d.foods.count >= 2 && d.kcal >= 800
    }

    /// The food of each day `from...to`, and which of those days are logged in full (`isCompleteFoodDay`). Marks are
    /// read eight weeks further back, so "the wearer marks days" means the same here as on the Maintenance card.
    func completeFoodDays(from: String, to: String) async -> (food: [String: FoodLog.Day], complete: Set<String>) {
        let food = await foodDays(from: from, to: to)
        let marksFrom = Repository.dayKeyDate(from).flatMap { Calendar.current.date(byAdding: .day, value: -56, to: $0) }
            .map(Repository.localDayKey) ?? from
        let marks = (try? await storeHandle()?.foodDayMarks(deviceId: LogBook.deviceId, from: marksFrom, to: to)) ?? [:]
        var complete = Set<String>()
        var day = from
        while day <= to {
            if Self.isCompleteFoodDay(day, food: food, marks: marks) { complete.insert(day) }
            guard let next = CorrelationEngine.shiftDay(day, by: 1) else { break }
            day = next
        }
        return (food, complete)
    }

    /// The food eaten on each day `from...to`.
    func foodDays(from: String, to: String) async -> [String: FoodLog.Day] {
        guard let store = await storeHandle() else { return [:] }
        let logged = (try? await store.foodLogs(deviceId: LogBook.deviceId, from: from, to: to)) ?? []
        let entries = (try? await store.logEntries(deviceId: LogBook.deviceId, ids: logged.map(\.food.id))) ?? []
        let byId = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [String: FoodLog.Day] = [:]
        for row in logged {
            guard let entry = byId[row.food.id] else { continue }
            out[row.day, default: FoodLog.Day(foods: [])].foods.append((entry, row.food))
        }
        return out
    }

    /// The nutrients behind one Timeline row, if it is a food.
    func food(for entry: LogEntryRow) async -> FoodLogRow? {
        guard entry.item == FoodLog.item, let store = await storeHandle() else { return nil }
        return try? await store.foodLogs(deviceId: LogBook.deviceId, ids: [entry.id]).first
    }

    /// Called by `deleteLogEntry` for a food row: its nutrients go with it.
    func deleteFoodDetails(id: String) async {
        guard let store = await storeHandle() else { return }
        _ = try? await store.deleteFoodLogs(ids: [id])
        FoodLog.changed()
    }

    // MARK: Library

    func foodLibrary() async -> [FoodItemRow] {
        guard let store = await storeHandle() else { return [] }
        return (try? await store.foodItems(deviceId: LogBook.deviceId)) ?? []
    }

    /// Whether the library holds any food, without reading it.
    func hasFoodLibrary() async -> Bool {
        guard let store = await storeHandle() else { return false }
        return (try? await store.hasFoodItems(deviceId: LogBook.deviceId)) ?? false
    }

    func saveFoodItem(_ item: FoodItemRow) async {
        guard let store = await storeHandle() else { return }
        _ = try? await store.upsertFoodItems([item])
    }

    /// Keeps foods the AI read in Biscuit memory, one library food each, skipping names already there.
    func rememberFoods(_ items: [FoodAI.Item]) async {
        guard let store = await storeHandle(), !items.isEmpty else { return }
        let known = Set(((try? await store.foodItems(deviceId: LogBook.deviceId)) ?? []).map { $0.name.lowercased() })
        let now = Int(Date().timeIntervalSince1970)
        var seen = known
        let rows: [FoodItemRow] = items.compactMap { item in
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !seen.contains(name.lowercased()) else { return nil }
            seen.insert(name.lowercased())
            return FoodItemRow(id: "memory-" + UUID().uuidString, deviceId: LogBook.deviceId, name: name,
                               source: FoodLog.memorySource,
                               servings: [FoodServing(label: item.serving, grams: item.grams)],
                               nutrients: item.nutrients, lastUsed: now, useCount: 1, createdAt: now, makeup: item.madeOf)
        }
        guard !rows.isEmpty else { return }
        _ = try? await store.upsertFoodItems(rows)
    }

    func deleteFoodItem(id: String) async {
        guard let store = await storeHandle() else { return }
        _ = try? await store.deleteFoodItems(ids: [id])
    }

    private func markFoodUsed(_ id: String, at now: Int) async {
        guard let store = await storeHandle(),
              var item = (try? await store.foodItems(deviceId: LogBook.deviceId))?.first(where: { $0.id == id }) else { return }
        item.lastUsed = now
        item.useCount += 1
        _ = try? await store.upsertFoodItems([item])
    }
}

extension FoodLog {
    /// Posted after any food is logged, changed or removed, so the nutrition views follow without each screen
    /// polling.
    static let didChange = Notification.Name("noop.food.didChange")
    static func changed() {
        FastLog.invalidate()
        PersonalInsightsStore.invalidate()
        Task { @MainActor in NotificationCenter.default.post(name: didChange, object: nil) }
    }
}
