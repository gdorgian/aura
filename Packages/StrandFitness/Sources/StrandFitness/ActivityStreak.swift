import Foundation

/// Days in a row you trained or rested on purpose.
///
/// A daily streak that lets rest count when the body asks for it. A day keeps the
/// streak when it is:
///  • trained;
///  • earned rest: the body asked for it (recovery or HRV below your normal that morning);
///  • one of your free rest days for the week;
///  • paused (ill, injured, away), which holds the count without adding to it;
///  • frozen: the one freeze a month, also holding without adding. Freezes won from chests protect the wear
///    streak (`WearRun`), the one daily streak since 12.3.0; this one is kept as a record.
/// Today never breaks it: until the day is over it is `pending`. A streak starts on a trained day.
public enum ActivityStreak {

    public enum Day: String, Equatable, Sendable {
        /// Before the first trained day of a run: nothing to keep.
        case idle
        case trained
        case earnedRest
        case rest
        case paused
        case frozen
        case missed
        /// Today, not trained yet.
        case pending

        /// Adds a day to the count.
        public var counts: Bool { self == .trained || self == .earnedRest || self == .rest }
    }

    public struct Input: Sendable {
        public var trained: Set<Date>
        public var lowRecovery: Set<Date>
        public var paused: Set<Date>
        /// Free rest days per calendar week, 0...3.
        public var restPerWeek: Int
        public var freezesPerMonth: Int
        public init(trained: Set<Date>, lowRecovery: Set<Date> = [], paused: Set<Date> = [],
                    restPerWeek: Int = 2, freezesPerMonth: Int = 1) {
            self.trained = trained; self.lowRecovery = lowRecovery; self.paused = paused
            self.restPerWeek = restPerWeek; self.freezesPerMonth = freezesPerMonth
        }
    }

    /// What would hold today if it ends without training.
    public enum Cover: Equatable, Sendable { case trained, earnedRest, rest, paused, freeze, none }

    public struct Reading: Equatable, Sendable {
        /// Oldest first, one per calendar day from the first trained day through today.
        public let days: [(date: Date, day: Day)]
        public let current: Int
        public let longest: Int
        /// The streak ends at midnight unless today is trained.
        public let atRisk: Bool
        public let todayCover: Cover
        public let restLeftThisWeek: Int
        public let freezesLeftThisMonth: Int
        /// The date the current run started, when there is one.
        public let since: Date?

        public static func == (a: Reading, b: Reading) -> Bool {
            a.current == b.current && a.longest == b.longest && a.atRisk == b.atRisk && a.todayCover == b.todayCover
                && a.restLeftThisWeek == b.restLeftThisWeek && a.freezesLeftThisMonth == b.freezesLeftThisMonth
                && a.since == b.since && a.days.map(\.day) == b.days.map(\.day) && a.days.map(\.date) == b.days.map(\.date)
        }

        public func day(_ date: Date, calendar: Calendar = .current) -> Day? {
            let d = calendar.startOfDay(for: date)
            return days.last { $0.date == d }?.day
        }
    }

    /// The milestones a run is celebrated at.
    public static let milestones = [7, 14, 30, 50, 100, 150, 200, 250, 300, 365, 500, 730, 1000]

    public static func nextMilestone(after n: Int) -> Int {
        milestones.first { $0 > n } ?? ((n / 365) + 1) * 365
    }

    public static func reading(_ input: Input, today now: Date, calendar cal: Calendar = .current) -> Reading {
        let today = cal.startOfDay(for: now)
        let norm: (Set<Date>) -> Set<Date> = { Set($0.map { cal.startOfDay(for: $0) }) }
        let trained = norm(input.trained).filter { $0 <= today }
        let low = norm(input.lowRecovery), paused = norm(input.paused)
        let restCap = max(0, min(3, input.restPerWeek)), freezeCap = max(0, input.freezesPerMonth)

        guard let first = trained.min() else {
            return Reading(days: [], current: 0, longest: 0, atRisk: false,
                           todayCover: paused.contains(today) ? .paused : .none,
                           restLeftThisWeek: restCap, freezesLeftThisMonth: freezeCap, since: nil)
        }

        var out: [(date: Date, day: Day)] = []
        var run = 0, longest = 0
        var since: Date?
        var restUsed: [DateComponents: Int] = [:], freezeUsed: [DateComponents: Int] = [:]
        func week(_ d: Date) -> DateComponents { cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: d) }
        func month(_ d: Date) -> DateComponents { cal.dateComponents([.year, .month], from: d) }

        var d = first
        while d <= today {
            let isToday = d == today
            let day: Day
            if trained.contains(d) {
                day = .trained
            } else if run == 0 && since == nil {
                day = .idle
            } else if low.contains(d) {
                day = .earnedRest
            } else if paused.contains(d) {
                day = .paused
            } else if isToday {
                day = .pending
            } else if restUsed[week(d), default: 0] < restCap {
                restUsed[week(d), default: 0] += 1
                day = .rest
            } else if freezeUsed[month(d), default: 0] < freezeCap {
                freezeUsed[month(d), default: 0] += 1
                day = .frozen
            } else {
                day = .missed
            }
            switch day {
            case .trained, .earnedRest, .rest:
                if run == 0 && since == nil { since = d }
                run += 1
                longest = max(longest, run)
            case .missed:
                run = 0; since = nil
            case .idle, .paused, .frozen, .pending:
                break
            }
            out.append((d, day))
            guard let next = cal.date(byAdding: .day, value: 1, to: d) else { break }
            d = next
        }

        let restLeft = max(0, restCap - restUsed[week(today), default: 0])
        let freezeLeft = max(0, freezeCap - freezeUsed[month(today), default: 0])
        let todayDay = out.last?.day ?? .idle
        let cover: Cover
        switch todayDay {
        case .trained: cover = .trained
        case .earnedRest: cover = .earnedRest
        case .paused: cover = .paused
        default: cover = restLeft > 0 ? .rest : freezeLeft > 0 ? .freeze : .none
        }
        // A run held only by pauses and freezes still has a count to lose.
        let alive = run > 0
        return Reading(days: out, current: alive ? run : 0, longest: longest,
                       atRisk: alive && todayDay == .pending && cover == .none, todayCover: cover,
                       restLeftThisWeek: restLeft, freezesLeftThisMonth: freezeLeft,
                       since: alive ? since : nil)
    }
}
