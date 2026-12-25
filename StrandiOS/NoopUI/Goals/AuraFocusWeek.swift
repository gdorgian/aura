#if os(iOS)
import Foundation
import StrandFitness

/// Keep the agreed target, time zone and Monday boundaries through travel and late sync.
struct AuraFocusWeek: Codable, Equatable, Sendable {
    let quest: WeeklyQuests.Quest
    let accepted: Date
    let start: Date
    let end: Date
    let zone: TimeZone
    var won = false

    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2
        c.timeZone = zone
        return c
    }

    var seasonID: String {
        let middle = calendar.date(byAdding: .day, value: 3, to: start) ?? start
        let month = calendar.component(.month, from: middle)
        let year = calendar.component(.year, from: middle) + (month == 12 ? 1 : 0)
        return SeasonMedal.id(year: year, season: SeasonMedal.Season(rawValue: month % 12 / 3 + 1) ?? .winter)
    }

    /// The same nominal Monday in different time zones can be up to 26 hours apart.
    func sameWeek(_ monday: Date) -> Bool { abs(start.timeIntervalSince(monday)) < 2 * 86_400 }

    static func paid(_ start: Date, chestIDs: [String]) -> Bool {
        chestIDs.contains { id in
            guard id.hasPrefix("qa-"), let timestamp = Int(id.dropFirst(3)) else { return false }
            return abs(Double(timestamp) - start.timeIntervalSince1970) < 2 * 86_400
        }
    }

    static func chestIDs(for wins: Int) -> [String] {
        guard wins > 0 else { return [] }
        return ["focus-1"] + stride(from: 4, through: wins, by: 4).map { "focus-\($0)" }
    }

    static func joined(_ a: [Self], _ b: [Self]) -> [Self] {
        var all = a
        for plan in b {
            if let i = all.firstIndex(where: { $0.sameWeek(plan.start) }) {
                if plan.won && !all[i].won { all[i] = plan }
            } else { all.append(plan) }
        }
        return all.sorted { $0.start < $1.start }
    }

    static func options(_ quests: [WeeklyQuests.Quest], inputs: WeeklyQuests.Inputs,
                        now: Date, week: DateInterval, calendar: Calendar) -> [WeeklyQuests.Quest] {
        let today = calendar.startOfDay(for: now)
        let remaining = max(1, calendar.dateComponents([.day], from: today, to: week.end).day ?? 1)
        var offers = quests
        // The fixed starter week has only training quests. Offer a familiar step day if data exists.
        if !offers.contains(where: { $0.area == .sleep || $0.kind.isStepFocus }) {
            let recent = inputs.days.filter { $0.date < today }.compactMap(\.steps).filter { $0 > 0 }.suffix(7).sorted()
            if !recent.isEmpty {
                offers.append(.init(kind: .stepDays(steps: min(3000, recent[recent.count / 2])), tier: .bronze, target: 1))
            } else if inputs.nights.contains(where: { $0.onset < now }) {
                offers.append(.init(kind: .longNights(minutes: 420), tier: .bronze, target: 1))
            }
        }
        var result: [WeeklyQuests.Quest] = []
        for var q in offers {
            if case let .distance(sport) = q.kind, AuraSportMedals.lookup(sport).isPrivate { continue }
            switch q.kind {
            case .waterDays, .easyAfterHard: continue
            case .tallyDays, .tallyReps, .stepDays:
                guard remaining > 1 else { continue }
                if q.kind == .tallyReps {
                    q.target = max(1, (q.target * Double(remaining - 1) / 7).rounded(.down))
                } else { q.target = min(q.target, Double(remaining - 1)) }
            case .sessions, .lifts, .earlyNights, .longNights:
                q.target = min(q.target, Double(remaining))
            case .minutes, .distance:
                q.target = max(1, (q.target * Double(remaining) / 7).rounded(.up))
            }
            if !result.contains(where: { $0.kind == q.kind && $0.target == q.target }) { result.append(q) }
        }
        return result
    }

    /// A daily total cannot tell how much happened before opt-in. Exclude partial days.
    func progress(_ inputs: WeeklyQuests.Inputs, through now: Date) -> Double {
        func eligible(_ t: Date) -> Bool { t >= accepted && t < end && t <= now }
        let cal = calendar
        switch quest.kind {
        case .sessions, .minutes, .distance, .lifts:
            var scoped = inputs
            scoped.sessions = inputs.sessions.filter { eligible($0.start) && $0.start.addingTimeInterval($0.durationS) <= now }
            return WeeklyQuests.done(quest, weekStart: start, inputs: scoped, calendar: cal)
        case .earlyNights, .longNights:
            var main = [Date: WeeklyQuests.Night]()
            for night in inputs.nights where eligible(night.onset) {
                let key = cal.startOfDay(for: night.onset.addingTimeInterval(-18 * 3600))
                guard key >= start, (main[key]?.asleepMin ?? 0) < night.asleepMin else { continue }
                main[key] = night
            }
            return Double(main.values.filter { night in
                if case let .longNights(mins) = quest.kind { return night.asleepMin >= Double(mins) }
                if case let .earlyNights(by) = quest.kind {
                    let mins = cal.component(.hour, from: night.onset) * 60 + cal.component(.minute, from: night.onset)
                    return (mins + 360) % 1440 <= by
                }
                return false
            }.count)
        case .stepDays, .tallyDays, .tallyReps:
            var byDay = [Date: Int]()
            for day in inputs.days where eligible(day.date) {
                let date = cal.startOfDay(for: day.date)
                guard date >= accepted else { continue }
                switch quest.kind {
                case let .stepDays(steps) where (day.steps ?? 0) >= steps: byDay[date] = 1
                case .tallyDays where day.tallyReps != nil: byDay[date] = 1
                case .tallyReps: byDay[date] = max(byDay[date] ?? 0, day.tallyReps ?? 0)
                default: break
                }
            }
            return Double(byDay.values.reduce(0, +))
        case .waterDays, .easyAfterHard: return 0
        }
    }
}

private extension WeeklyQuests.Kind {
    var isStepFocus: Bool {
        if case .stepDays = self { return true }
        return false
    }
}
#endif
