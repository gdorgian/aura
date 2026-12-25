import Foundation
import WhoopStore

// MARK: - Meals other apps wrote to Apple Health
//
// A meal logged in Bevel or any other food app comes into Aura's food log with its calories, macros and
// nutrients, so Nutrition, the Timeline, fasting and Svea read it like Aura's own. People log in one app or the
// other, so nothing is merged. Each import is a food row whose id starts `h-food-`: the Health read
// replaces those rows for its window, Aura never writes them back to Health, and they are read-only in Aura
// (an edit belongs in the app that logged it). The Health read lives in `OtherAppFood` (iOS).

struct OtherAppMeal: Codable, Equatable, Sendable {
    /// Unix seconds of the meal's first sample.
    var start: Int
    /// The app that wrote it, as Health names it ("Bevel").
    var app: String
    /// Stable across reads: the meal's own id, or its first sample's.
    var id: String
    /// What the app called it, when it said.
    var name: String?
    var nutrients: Nutrients

    var kcal: Double { nutrients[.energy] ?? nutrients.energyFromMacros }
}

enum OtherAppMeals {
    static let idPrefix = "h-food-"
    /// Bevel's meal id on every sample of one logged meal (Health survey, 24 Nov 2026).
    static let bevelMealKey = "BevelFoodLogId"
    /// Samples from one app this close together, with no meal id, are one meal.
    static let joinSeconds = 10 * 60

    /// One nutrient sample as read from Health. `meal` is the meal id it carries (Bevel's, or the food entry's).
    struct Sample: Equatable {
        var start: Int
        var nutrient: Nutrient
        var value: Double
        var app: String
        var meal: String?
        var name: String?
        var id: String
    }

    /// Samples into meals: the same meal id first, then the same app within ten minutes. Oldest first.
    static func group(_ samples: [Sample]) -> [OtherAppMeal] {
        func add(_ s: Sample, to m: inout OtherAppMeal) {
            m.nutrients[s.nutrient] = (m.nutrients[s.nutrient] ?? 0) + s.value
            m.start = min(m.start, s.start)
            if m.name == nil { m.name = s.name }
        }
        func new(_ s: Sample, id: String) -> OtherAppMeal {
            var m = OtherAppMeal(start: s.start, app: s.app, id: id, name: s.name, nutrients: Nutrients())
            m.nutrients[s.nutrient] = s.value
            return m
        }
        var byMeal: [String: OtherAppMeal] = [:]
        var loose: [Sample] = []
        for s in samples where s.value.isFinite && s.value >= 0 {
            guard let meal = s.meal else { loose.append(s); continue }
            let key = s.app + "|" + meal
            if var m = byMeal[key] { add(s, to: &m); byMeal[key] = m } else { byMeal[key] = new(s, id: meal) }
        }
        var out = Array(byMeal.values)
        var open: [String: OtherAppMeal] = [:]
        for s in loose.sorted(by: { $0.start != $1.start ? $0.start < $1.start : $0.id < $1.id }) {
            if var m = open[s.app], s.start - m.start <= joinSeconds {
                add(s, to: &m); open[s.app] = m
            } else {
                if let done = open[s.app] { out.append(done) }
                open[s.app] = new(s, id: s.id)
            }
        }
        out += open.values
        return out.filter { $0.kcal > 0 || !$0.nutrients.values.isEmpty }
            .sorted { $0.start != $1.start ? $0.start < $1.start : $0.id < $1.id }
    }

    static func isImported(_ id: String) -> Bool { id.hasPrefix(idPrefix) }

    /// The food rows one meal becomes.
    static func rows(_ m: OtherAppMeal) -> (entry: LogEntryRow, food: FoodLogRow) {
        let id = idPrefix + m.id
        let name = m.name?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
            ?? FoodLog.mealName(at: Date(timeIntervalSince1970: TimeInterval(m.start)))
        let entry = LogEntryRow(id: id, deviceId: LogBook.deviceId, item: FoodLog.item,
                                day: Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval(m.start))),
                                start: m.start, amount: m.kcal.rounded(), unit: "kcal",
                                source: LogBook.Source.health.rawValue, note: name, createdAt: m.start)
        var nutrients = m.nutrients
        if nutrients[.energy] == nil, m.kcal > 0 { nutrients[.energy] = m.kcal }
        let food = FoodLogRow(id: id, deviceId: LogBook.deviceId, name: name, brand: m.app, source: "health",
                              nutrients: nutrients, createdAt: m.start)
        return (entry, food)
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

extension Repository {
    /// Replace the imported meals on `from...to` with `meals`. Rows Aura logged itself are never touched; a row
    /// that did not change is not written again. False when the log could not be read or written.
    func replaceOtherAppMeals(_ meals: [OtherAppMeal], from: String, to: String) async -> Bool {
        guard let store = await storeHandle(),
              let logged = try? await store.logEntries(deviceId: LogBook.deviceId, from: from, to: to) else { return false }
        let have = logged.filter { OtherAppMeals.isImported($0.id) }
        let wanted = meals.map(OtherAppMeals.rows).filter { $0.entry.day >= from && $0.entry.day <= to }
        let haveFoods = (try? await store.foodLogs(deviceId: LogBook.deviceId, ids: have.map(\.id))) ?? []
        let same = Set(have.map(\.id)) == Set(wanted.map(\.entry.id))
            && wanted.allSatisfy { w in
                have.contains { $0.id == w.entry.id && $0.start == w.entry.start && $0.amount == w.entry.amount && $0.note == w.entry.note }
                    && haveFoods.contains { $0.id == w.food.id && $0.nutrients == w.food.nutrients }
            }
        guard !same else { return true }
        let gone = have.map(\.id)
        _ = try? await store.deleteLogEntries(ids: gone)
        _ = try? await store.deleteFoodLogs(ids: gone)
        var landed = true
        if !wanted.isEmpty {
            let entries = try? await store.upsertLogEntries(wanted.map(\.entry))
            let foods = try? await store.upsertFoodLogs(wanted.map(\.food))
            landed = entries != nil && foods != nil
        }
        FastLog.invalidate()
        FoodLog.changed()
        return landed
    }
}
