import Foundation

// MARK: - Tally stats — what the Fitness cards say
//
// Pure: fed every set of a move (Tally rows and the same move's sets from Lift workouts), it answers the
// lifetime count, the day-by-day strip, bests, the streak, the next milestone and the one headline a card
// leads with. No store, no UI, so every line a card can say is testable.

extension Tally {
    /// One set: when, how many, and whether it came from a Lift workout.
    struct Rep: Equatable, Sendable {
        let key: String
        /// The day it counts on (start of day, local).
        let day: Date
        /// Unix seconds; nil when only the day is known.
        let ts: Int?
        let amount: Int
        let fromWorkout: Bool
    }

    /// Everything one move has added up to.
    struct Summary: Equatable, Sendable {
        let key: String
        let total: Int
        let quick: Int
        let workouts: Int
        /// Amount per day, keyed by start of day.
        let byDay: [Date: Int]
        let firstDay: Date?
        let bestDay: Date?
        let bestDayAmount: Int
        let bestSet: Int
        /// Amount by hour of day, 0…23, from sets with a time.
        let hours: [Int]

        static func empty(_ key: String) -> Summary {
            Summary(key: key, total: 0, quick: 0, workouts: 0, byDay: [:], firstDay: nil, bestDay: nil,
                    bestDayAmount: 0, bestSet: 0, hours: Array(repeating: 0, count: 24))
        }

        /// The amount on the days from `from` through `to`, both included.
        func amount(from: Date, to: Date) -> Int {
            byDay.reduce(0) { $0 + ($1.key >= from && $1.key <= to ? $1.value : 0) }
        }
    }

    /// The lifetime counts worth marking.
    static let milestones = [100, 500, 1_000, 2_500, 5_000, 10_000, 25_000, 50_000, 100_000]

    /// The milestone a set of `before` → `after` just passed, the highest one if it passed several.
    static func milestone(crossedFrom before: Int, to after: Int) -> Int? {
        milestones.last { $0 > before && $0 <= after }
    }

    static func nextMilestone(after total: Int) -> Int? { milestones.first { $0 > total } }

    static func summaries(_ reps: [Rep], calendar: Calendar = .current) -> [String: Summary] {
        Dictionary(grouping: reps, by: \.key).mapValues { summary($0, calendar: calendar) }
    }

    static func summary(_ reps: [Rep], calendar: Calendar = .current) -> Summary {
        guard let key = reps.first?.key else { return .empty("") }
        var byDay: [Date: Int] = [:]
        var hours = Array(repeating: 0, count: 24)
        for r in reps {
            byDay[calendar.startOfDay(for: r.day), default: 0] += r.amount
            if let ts = r.ts { hours[calendar.component(.hour, from: Date(timeIntervalSince1970: TimeInterval(ts)))] += r.amount }
        }
        let best = byDay.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }
        return Summary(key: key, total: reps.reduce(0) { $0 + $1.amount },
                       quick: reps.filter { !$0.fromWorkout }.reduce(0) { $0 + $1.amount },
                       workouts: reps.filter(\.fromWorkout).reduce(0) { $0 + $1.amount },
                       byDay: byDay, firstDay: byDay.keys.min(), bestDay: best?.key, bestDayAmount: best?.value ?? 0,
                       bestSet: reps.map(\.amount).max() ?? 0, hours: hours)
    }

    /// Days in a row with a set, ending today, or yesterday when today has none yet.
    static func streak(_ s: Summary, today: Date, calendar: Calendar = .current) -> Int {
        var day = calendar.startOfDay(for: today)
        if s.byDay[day] == nil { day = calendar.date(byAdding: .day, value: -1, to: day) ?? day }
        var n = 0
        while (s.byDay[day] ?? 0) > 0 {
            n += 1
            guard let prev = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = prev
        }
        return n
    }

    /// The last seven days (today included) against the seven before.
    static func weekChange(_ s: Summary, today: Date, calendar: Calendar = .current) -> (this: Int, last: Int) {
        let t = calendar.startOfDay(for: today)
        func shift(_ d: Int) -> Date { calendar.date(byAdding: .day, value: d, to: t) ?? t }
        return (s.amount(from: shift(-6), to: t), s.amount(from: shift(-13), to: shift(-7)))
    }

    /// The same pick as `headline`, in a few words for a small tile: "Record day", "60 to 5K", "12-day streak",
    /// "Up 30%", "40 this week".
    static func shortHeadline(_ s: Summary, of e: Exercise, today: Date, calendar: Calendar = .current) -> String {
        guard s.total > 0 else { return String(localized: "No sets yet") }
        let t = calendar.startOfDay(for: today)
        let todayAmount = s.byDay[t] ?? 0
        let earlierBest = s.byDay.filter { $0.key < t }.values.max() ?? 0
        if todayAmount > 0, earlierBest > 0, todayAmount > earlierBest { return String(localized: "Record day") }
        if let next = nextMilestone(after: s.total), s.total >= next * 9 / 10 {
            return String(localized: "\((next - s.total).formatted()) to \(next.formatted(.number.notation(.compactName)))")
        }
        let run = streak(s, today: today, calendar: calendar)
        if run >= 3 { return String(localized: "\(run)-day streak") }
        let w = weekChange(s, today: today, calendar: calendar)
        if w.last >= 10 {
            let change = Int((Double(w.this - w.last) / Double(w.last) * 100).rounded())
            if change >= 15 { return String(localized: "Up \(change)%") }
            if change <= -15 { return String(localized: "Down \(-change)%") }
        }
        return e.seconds ? String(localized: "\(holdText(w.this)) this week") : String(localized: "\(w.this.formatted()) this week")
    }

    /// What a card leads with: the one thing most worth knowing today. A record day first, then a milestone
    /// close by, a streak of three days or more, a real change on last week, else this week's count.
    static func headline(_ s: Summary, of e: Exercise, today: Date, calendar: Calendar = .current) -> String {
        let t = calendar.startOfDay(for: today)
        let todayAmount = s.byDay[t] ?? 0
        let earlierBest = s.byDay.filter { $0.key < t }.values.max() ?? 0
        if todayAmount > 0, earlierBest > 0, todayAmount > earlierBest {
            return String(localized: "Best day ever: \(amountText(todayAmount, of: e))")
        }
        if let next = nextMilestone(after: s.total), s.total >= next * 9 / 10 {
            return String(localized: "\((next - s.total).formatted()) to go to \(next.formatted())")
        }
        let run = streak(s, today: today, calendar: calendar)
        if run >= 3 { return String(localized: "\(run) days in a row") }
        let w = weekChange(s, today: today, calendar: calendar)
        if w.last >= 10 {
            let change = Int((Double(w.this - w.last) / Double(w.last) * 100).rounded())
            if change >= 15 { return String(localized: "Up \(change)% on last week") }
            if change <= -15 { return String(localized: "Down \(-change)% on last week") }
        }
        return e.seconds ? String(localized: "\(holdText(w.this)) this week") : String(localized: "\(w.this.formatted()) this week")
    }
}
