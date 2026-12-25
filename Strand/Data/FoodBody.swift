import Foundation
import WhoopStore
import StrandAnalytics

// MARK: - Food and the night after
//
// Builds the facts FoodBodyEngine needs from the last 90 days: the food log for what and when, the
// strap's nights for bedtime and how the night went. Read once when the Nutrition page opens and kept
// until the food log or the nights change, so it costs nothing in the background.

/// The calorie goal of each day, as the Nutrition page showed it on that day, so a past day is judged against the
/// goal it had. A day with none recorded takes the last one before it; before the first, the goal is unknown.
enum CalorieGoalHistory {
    static let key = "noop.nutrition.goalByDay"
    /// Days kept: the Food card reads 90.
    static let keepDays = 120

    static func record(day: String, kcal: Double, defaults: UserDefaults = .standard) {
        var all = load(defaults)
        guard all[day] != kcal else { return }
        all[day] = kcal
        if let oldest = all.keys.sorted().dropLast(keepDays).last { all = all.filter { $0.key > oldest } }
        if let data = try? JSONEncoder().encode(all) { defaults.set(data, forKey: key) }
    }

    static func goal(on day: String, defaults: UserDefaults = .standard) -> Double? {
        goal(on: day, in: load(defaults))
    }

    static func goal(on day: String, in all: [String: Double]) -> Double? {
        all.filter { $0.key <= day }.max { $0.key < $1.key }?.value
    }

    static func load(_ defaults: UserDefaults = .standard) -> [String: Double] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([String: Double].self, from: $0) } ?? [:]
    }
}

extension Repository {
    func foodBodyReport(kcalGoal: Double, weightKg: Double, sex: String) async -> FoodBodyReport {
        let window = 90
        let cal = Calendar.current
        let today = Date()
        guard let start = cal.date(byAdding: .day, value: -window, to: today) else { return .empty }
        let foodByDay = await foodDays(from: Repository.localDayKey(start), to: Repository.localDayKey(today))
        guard !foodByDay.isEmpty else { return .empty }
        let sleeps = await allSleepSessions(days: window + 2)
        // Water by day as the water screen counts it, against that day's own need; a day with none logged
        // stays unknown.
        let water = Dictionary(await hydrationHistory(days: window + 1, sex: sex).filter(\.logged)
            .map { (Repository.localDayKey($0.date), $0) }, uniquingKeysWith: { a, _ in a })
        let metrics = days
        // Sick and travel days are on neither side, as in every other comparison.
        let journal = await journalEntries(days: window + 2)
        let logs = await logEntries(from: Repository.localDayKey(start), to: Repository.localDayKey(today))
        let excluded = PersonalInsightsStore.excludedDays(journal: journal, logs: logs,
                                                          tripDays: PersonalInsightsStore.tripDays(JetLagTrips.load()))

        // The main sleep after each evening: the longest one starting between 18:00 that day and 08:00 the next.
        var bedByDay: [String: Int] = [:]
        var longest: [String: Int] = [:]
        for s in sleeps {
            let began = Date(timeIntervalSince1970: TimeInterval(s.startTs))
            let hour = cal.component(.hour, from: began)
            let evening = hour >= 18 ? began : (hour < 8 ? cal.date(byAdding: .day, value: -1, to: began) : nil)
            guard let evening else { continue }
            let key = Repository.localDayKey(evening)
            let length = s.endTs - s.startTs
            if length > longest[key] ?? 0 {
                longest[key] = length
                bedByDay[key] = s.startTsAdjusted ?? s.startTs
            }
        }

        let goals = CalorieGoalHistory.load()
        let caffeineByDay = Dictionary(grouping: logs.filter { LogCatalog.caffeineItems.contains($0.item) }, by: \.day)
        let facts: [FoodDayFacts] = foodByDay.map { day, food in
            let total = food.total
            var lateSugar = 0.0
            var last: Int?
            for (entry, row) in food.foods {
                guard let ts = entry.start else { continue }
                last = max(last ?? ts, ts)
                let hour = cal.component(.hour, from: Date(timeIntervalSince1970: TimeInterval(ts)))
                if hour >= 18 { lateSugar += row.nutrients[.addedSugar] ?? 0 }
            }
            // Caffeine from every drink of the day, logged as food or on the Water page, once each.
            let lateCaffeine = Repository.lateCaffeineMg((caffeineByDay[day] ?? []) + LogBook.caffeineRows(food), calendar: cal)
            return FoodDayFacts(day: day, kcal: food.kcal, protein: total[.protein] ?? 0, fiber: total[.fiber] ?? 0,
                                alcohol: total[.alcohol] ?? 0, lateCaffeineMg: lateCaffeine, lastMealTs: last,
                                bedTs: bedByDay[day], entries: food.foods.count, lateSugarG: lateSugar,
                                waterMl: water[day]?.totalMl, waterGoalMl: Double(water[day]?.needMl ?? 0),
                                kcalGoal: CalorieGoalHistory.goal(on: day, in: goals))
        }

        var outcomes: [FoodBodyOutcome: [String: Double]] = [.sleep: [:], .hrv: [:], .recovery: [:]]
        var strain: [String: Double] = [:]
        for m in metrics {
            if let v = m.totalSleepMin, v > 0 { outcomes[.sleep]?[m.day] = v }
            if let v = m.avgHrv, v > 0 { outcomes[.hrv]?[m.day] = v }
            if let v = m.recovery { outcomes[.recovery]?[m.day] = v }
            if let v = m.strain, v > 0 { strain[m.day] = v }
        }
        return await Task.detached(priority: .utility) {
            FoodBodyEngine.report(days: facts, outcomes: outcomes, strainByDay: strain, excludedDays: excluded, kcalGoal: kcalGoal, weightKg: weightKg)
        }.value
    }

    /// Caffeine taken at or after 14:00, in mg, from a day's caffeine rows. Nil when a late dose is unknown: a
    /// cup nobody gave the dose of is not zero.
    static func lateCaffeineMg(_ rows: [LogEntryRow], calendar: Calendar = .current) -> Double? {
        var mg = 0.0
        for row in rows where row.answer != false {
            guard let ts = row.start,
                  calendar.component(.hour, from: Date(timeIntervalSince1970: TimeInterval(ts))) >= 14 else { continue }
            guard row.unit == "mg", let amount = row.amount else { return nil }
            mg += amount
        }
        return mg
    }
}
