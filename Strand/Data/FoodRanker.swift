import Foundation
import WhoopStore

// MARK: - What you are most likely eating now
//
// A small ranker that learns from the food log, on the phone, in a few milliseconds. No model and no
// server: every signal is a count, so it is exact, explainable and costs nothing between logs.
//
// For each food (by name) it adds up the past logs, each weighted by:
//   - recency: half-life two weeks, so habits that changed fade within a month;
//   - time of day: a bell curve around now (σ 75 min), so breakfast foods lead in the morning;
//   - kind of day: weekday logs count more on weekdays, weekend logs on weekends;
// plus a pairing term: foods eaten in the same meal as something already logged in this meal now.
// Foods the wearer hides never come back; foods offered and passed over again and again sink.
//
// A learned meal is a set of two to five foods logged together in the same meal on at least three
// different days of the last five weeks: "Usual breakfast". The largest such set wins.

enum FoodRanker {
    struct Logged: Equatable {
        var name: String
        var ts: Int
        var day: String
    }

    struct Ranked: Equatable {
        var key: String
        var score: Double
        /// True when most of the score comes from this time of day.
        var timely: Bool
    }

    static let halfLifeDays = 14.0
    static let timeSigmaMinutes = 75.0

    static func key(_ name: String) -> String {
        name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Foods ranked for `now`. `context`: foods already in this meal (for pairings). `hidden`: never offer.
    /// `passes`: times each food was offered and another was picked.
    static func rank(_ logged: [Logged], now: Date, context: Set<String> = [], hidden: Set<String> = [],
                     passes: [String: Int] = [:], calendar: Calendar = .current) -> [Ranked] {
        let nowTs = now.timeIntervalSince1970
        let nowMinute = minuteOfDay(now, calendar)
        let weekend = calendar.isDateInWeekend(now)
        var base: [String: Double] = [:]
        var timed: [String: Double] = [:]
        for l in logged {
            let k = key(l.name)
            guard !hidden.contains(k) else { continue }
            let date = Date(timeIntervalSince1970: TimeInterval(l.ts))
            let age = max(0, (nowTs - date.timeIntervalSince1970) / 86_400)
            let recency = pow(0.5, age / halfLifeDays)
            let gap = Double(abs(minuteOfDay(date, calendar) - nowMinute))
            let d = min(gap, 1440 - gap)
            let time = exp(-(d * d) / (2 * timeSigmaMinutes * timeSigmaMinutes))
            let day = calendar.isDateInWeekend(date) == weekend ? 1.0 : 0.6
            base[k, default: 0] += 0.25 * recency * day
            timed[k, default: 0] += recency * time * day
        }
        let pairs = pairBoost(logged, context: context, calendar: calendar)
        return base.keys.map { k in
            let skip = 1 / (1 + 0.2 * Double(passes[k] ?? 0))
            let score = (base[k]! + timed[k, default: 0]) * skip + (pairs[k] ?? 0)
            return Ranked(key: k, score: score, timely: timed[k, default: 0] >= base[k]!)
        }
        .filter { !context.contains($0.key) }
        .sorted { $0.score != $1.score ? $0.score > $1.score : $0.key < $1.key }
    }

    /// For each food, how often it shared a meal with something in `context`, over those meals.
    private static func pairBoost(_ logged: [Logged], context: Set<String>, calendar: Calendar) -> [String: Double] {
        guard !context.isEmpty else { return [:] }
        var out: [String: Double] = [:]
        for meal in meals(logged, calendar: calendar).values where !meal.isDisjoint(with: context) {
            for k in meal where !context.contains(k) { out[k, default: 0] += 0.6 }
        }
        return out
    }

    /// Foods grouped by day and meal (breakfast, lunch, dinner, snack).
    static func meals(_ logged: [Logged], calendar: Calendar = .current) -> [String: Set<String>] {
        var out: [String: Set<String>] = [:]
        for l in logged {
            let slot = FoodLog.mealName(at: Date(timeIntervalSince1970: TimeInterval(l.ts)), calendar: calendar)
            out["\(l.day)|\(slot)", default: []].insert(key(l.name))
        }
        return out
    }

    // MARK: Learned meals

    struct Template: Equatable {
        var meal: String
        var keys: [String]
        var days: Int
    }

    static let minTemplateDays = 3
    static let maxTemplateFoods = 5

    /// The meal usually eaten in `meal` (from the last five weeks): the largest set of 2–5 foods eaten
    /// together on at least three days, most days breaking a tie.
    static func template(_ logged: [Logged], meal: String, now: Date, calendar: Calendar = .current) -> Template? {
        let since = now.timeIntervalSince1970 - 35 * 86_400
        let recent = logged.filter { TimeInterval($0.ts) >= since }
        let sets = meals(recent, calendar: calendar).filter { $0.key.hasSuffix("|\(meal)") }.map(\.value)
        var support: [Set<String>: Int] = [:]
        for set in sets where set.count >= 2 {
            let foods = Array(set).sorted()
            for subset in subsets(foods, maxSize: maxTemplateFoods) where subset.count >= 2 {
                support[Set(subset), default: 0] += 1
            }
        }
        guard let best = support.filter({ $0.value >= minTemplateDays })
            .max(by: { ($0.key.count, $0.value, $1.key.sorted().joined()) < ($1.key.count, $1.value, $0.key.sorted().joined()) })
        else { return nil }
        return Template(meal: meal, keys: best.key.sorted(), days: best.value)
    }

    /// Every subset of up to `maxSize` items. A meal rarely has more than eight foods; past that only the
    /// eight most common are kept by the caller's order.
    private static func subsets(_ items: [String], maxSize: Int) -> [[String]] {
        let pool = Array(items.prefix(8))
        var out: [[String]] = [[]]
        for item in pool {
            out += out.filter { $0.count < maxSize }.map { $0 + [item] }
        }
        return out
    }

    private static func minuteOfDay(_ d: Date, _ cal: Calendar) -> Int {
        let c = cal.dateComponents([.hour, .minute], from: d)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }
}

// MARK: - What the wearer told it

/// Hidden foods and passed-over counts, kept on the phone in user defaults (small: names only).
enum FoodRankerMemory {
    private static let hiddenKey = "noop.food.ranker.hidden"
    private static let passesKey = "noop.food.ranker.passes"

    static var hidden: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: hiddenKey) ?? [])
    }

    static func hide(_ name: String) {
        var h = hidden
        h.insert(FoodRanker.key(name))
        UserDefaults.standard.set(Array(h), forKey: hiddenKey)
    }

    static var passes: [String: Int] {
        (UserDefaults.standard.dictionary(forKey: passesKey) as? [String: Int]) ?? [:]
    }

    /// After a save: the offered foods not picked count one pass each; the picked one starts over.
    static func record(offered: [String], picked: String?) {
        var p = passes
        let chosen = picked.map(FoodRanker.key)
        for k in offered.map(FoodRanker.key) where k != chosen { p[k, default: 0] += 1 }
        if let chosen { p[chosen] = nil }
        // Kept small: the 200 most passed.
        if p.count > 200 { p = Dictionary(uniqueKeysWithValues: p.sorted { $0.value > $1.value }.prefix(200).map { ($0.key, $0.value) }) }
        UserDefaults.standard.set(p, forKey: passesKey)
    }
}
