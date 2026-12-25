import Foundation
import WhoopStore

// NoopWaterHints — when a weigh-in jumps, what Aura already knows that holds or sheds water: a salty day
// before it, the first weeks of creatine, a period starting or about to, travelling. Offered as the
// weigh-in's water reason, picked for the wearer, so the jump stays out of the maintenance trend.

enum NoopWaterHints {
    struct Hint: Equatable {
        let reason: BodyMeasurementRow.WaterReason
        /// Why Aura thinks so, in a few words.
        let why: String
    }

    /// A weigh-in this far from the last one is a jump worth explaining.
    static let jumpKg = 0.8
    /// Sodium that holds water the next morning: well past the 2.3 g a day guideline.
    static let saltyMg = 4_000.0
    /// Creatine draws water into muscle in its first weeks; after that the weight it added stays level.
    static let creatineNewDays = 21

    /// The hints for a weigh-in on `day` (pure: the caller reads the inputs).
    /// `sodiumByDay` mg per day; `logs` (day, item id) for the last month; `periodStarts` logged start days.
    static func hints(day: String, sodiumByDay: [String: Double], logs: [(day: String, item: String)],
                      periodStarts: [String], calendar: Calendar = .current) -> [Hint] {
        guard let date = Repository.dayKeyDate(day) else { return [] }
        func key(_ offset: Int) -> String {
            Repository.localDayKey(calendar.date(byAdding: .day, value: offset, to: date) ?? date)
        }
        func days(from a: String, to b: String) -> Int? {
            guard let x = Repository.dayKeyDate(a), let y = Repository.dayKeyDate(b) else { return nil }
            return calendar.dateComponents([.day], from: x, to: y).day
        }
        var out: [Hint] = []

        let yesterday = key(-1)
        if let mg = sodiumByDay[yesterday] ?? sodiumByDay[day], mg >= saltyMg {
            let grams = (mg / 100).rounded() / 10
            out.append(Hint(reason: .salty, why: String(localized: "\(grams.formatted()) g of sodium the day before")))
        }

        let creatine = logs.filter { $0.item == "creatine" }.map(\.day).sorted()
        if let first = creatine.first, let last = creatine.last,
           let sinceLast = days(from: last, to: day), sinceLast <= 2,
           let sinceFirst = days(from: first, to: day), sinceFirst <= creatineNewDays {
            out.append(Hint(reason: .creatine, why: String(localized: "Creatine started \(sinceFirst) days ago")))
        }

        let starts = periodStarts.sorted()
        if let lastStart = starts.last(where: { $0 <= day }), let since = days(from: lastStart, to: day), since <= 3 {
            out.append(Hint(reason: .period, why: String(localized: "Your period started \(since == 0 ? String(localized: "today") : String(localized: "\(since) days ago"))")))
        } else if let lastStart = starts.last, let next = expectedNext(starts), let until = days(from: day, to: next),
                  (0...5).contains(until), lastStart < day {
            out.append(Hint(reason: .period, why: String(localized: "Your period is due in about \(until) days")))
        }

        if logs.contains(where: { $0.item == "travelling" && (days(from: $0.day, to: day).map { (0...3).contains($0) } ?? false) }) {
            out.append(Hint(reason: .travel, why: String(localized: "You logged travelling")))
        }
        return out
    }

    /// The next start from the logged ones: the last plus the usual gap (28 days until there are two).
    static func expectedNext(_ starts: [String], calendar: Calendar = .current) -> String? {
        let dates = starts.compactMap(Repository.dayKeyDate).sorted()
        guard let last = dates.last else { return nil }
        let gaps = zip(dates, dates.dropFirst()).compactMap { calendar.dateComponents([.day], from: $0, to: $1).day }
            .filter { (20...45).contains($0) }
        let gap = gaps.isEmpty ? 28 : gaps.suffix(6).reduce(0, +) / gaps.suffix(6).count
        return calendar.date(byAdding: .day, value: gap, to: last).map(Repository.localDayKey)
    }

    /// Reads what the hints need for a weigh-in on `day`.
    @MainActor static func load(repo: Repository, day: String, calendar: Calendar = .current) async -> [Hint] {
        guard let date = Repository.dayKeyDate(day),
              let monthAgo = calendar.date(byAdding: .day, value: -30, to: date),
              let dayBefore = calendar.date(byAdding: .day, value: -1, to: date) else { return [] }
        let food = await repo.foodDays(from: Repository.localDayKey(dayBefore), to: day)
        let sodium = food.mapValues { $0.total[.sodium] ?? 0 }
        let logs = await repo.logEntries(from: Repository.localDayKey(monthAgo), to: day).map { (day: $0.day, item: $0.item) }
        let starts = await repo.periodStarts(to: day)
        return hints(day: day, sodiumByDay: sodium, logs: logs, periodStarts: starts, calendar: calendar)
    }
}
