import Foundation

/// A daily target for one Tally move, and the optional weekly step up.
///
/// The step is 5%, at least one rep, and only after a whole week in which the target was met on most days. A
/// missed week changes nothing: the target never goes down by itself and never goes up unearned.
public struct TallyTarget: Codable, Equatable, Sendable {
    public private(set) var amount: Int
    public var stepsUp: Bool
    /// The day the wearer set this amount, `yyyy-MM-dd`: a week it was not there for is not judged.
    public private(set) var since: String
    /// The first day of the last week judged, so a week is judged once however often the app opens.
    public private(set) var judged: String?
    /// What it was before last week's step, while that is news.
    public private(set) var raisedFrom: Int?

    /// Days of seven that are "most days".
    public static let daysNeeded = 4
    public static let weeklyStep = 0.05

    public init(amount: Int, stepsUp: Bool = false, now: Date, calendar: Calendar) {
        self.amount = max(1, amount)
        self.stepsUp = stepsUp
        since = Self.key(now, calendar)
    }

    /// Changed by hand: judged from the next whole week on.
    public mutating func set(_ amount: Int, now: Date, calendar: Calendar) {
        self.amount = max(1, amount)
        since = Self.key(now, calendar)
        raisedFrom = nil
    }

    /// With the week just gone judged. `byDay` is the move's amount per start of day. Only the last whole week is
    /// looked at: a good week before a missed one is not paid out later.
    public func settled(byDay: [Date: Int], now: Date, calendar: Calendar) -> TallyTarget {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: now),
              let lastStart = calendar.date(byAdding: .day, value: -7, to: week.start) else { return self }
        let lastKey = Self.key(lastStart, calendar)
        guard judged != lastKey else { return self }
        var t = self
        t.judged = lastKey
        t.raisedFrom = nil
        guard stepsUp, since <= lastKey else { return t }
        let met = (0..<7).filter { i in
            calendar.date(byAdding: .day, value: i, to: lastStart).flatMap { byDay[$0] } ?? 0 >= amount
        }.count
        if met >= Self.daysNeeded {
            t.raisedFrom = amount
            t.amount = amount + max(1, Int((Double(amount) * Self.weeklyStep).rounded()))
        }
        return t
    }

    /// A first target to offer: what the days with a set in the last four weeks came to on average, rounded to
    /// `step`, so it starts where the wearer is.
    public static func suggested(byDay: [Date: Int], step: Int, now: Date, calendar: Calendar) -> Int {
        let from = calendar.date(byAdding: .day, value: -28, to: calendar.startOfDay(for: now)) ?? now
        let active = byDay.filter { $0.key >= from && $0.value > 0 }.map(\.value)
        guard !active.isEmpty else { return step }
        let mean = Double(active.reduce(0, +)) / Double(active.count)
        return max(step, Int((mean / Double(step)).rounded()) * step)
    }

    private static func key(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

/// Pushing sets against pulling sets, from one list that holds the Lift log's sets and Tally's, each once. Counted
/// by primary muscle, as every set count here. No ratio is called right: it is compared with the wearer's own.
public struct PushPullBalance: Equatable, Sendable {
    public enum Lean: Equatable, Sendable { case usual, morePush, morePull }

    /// Sets in the last four weeks.
    public let push: Int
    public let pull: Int
    /// Against the twelve weeks before, nil while those hold too little to be a usual.
    public let lean: Lean?

    public static let days = 28
    public static let earlierDays = 84
    /// Each side needs this many sets, or there is nothing to say.
    public static let minSets = 8
    /// A share of pushing this far from the usual one is worth words.
    public static let shift = 0.1

    public static func read(_ sets: [FitnessStrengthSet], now: Date, calendar: Calendar) -> PushPullBalance? {
        let today = calendar.startOfDay(for: now)
        guard let from = calendar.date(byAdding: .day, value: 1 - days, to: today),
              let earlier = calendar.date(byAdding: .day, value: -earlierDays, to: from) else { return nil }
        func count(_ range: Range<Date>) -> (push: Int, pull: Int)? {
            var push = 0, pull = 0
            for s in sets where range.contains(s.date) {
                switch s.primaryMuscleId.flatMap(FitnessMuscleGroup.forMuscleId) {
                case .chest, .shoulders, .triceps: push += 1
                case .lats, .upperBack, .biceps: pull += 1
                default: break
                }
            }
            return push >= minSets && pull >= minSets ? (push, pull) : nil
        }
        guard let recent = count(from..<now.addingTimeInterval(1)) else { return nil }
        func share(_ c: (push: Int, pull: Int)) -> Double { Double(c.push) / Double(c.push + c.pull) }
        let lean = count(earlier..<from).map { usual -> Lean in
            let moved = share(recent) - share(usual)
            return moved >= shift ? .morePush : moved <= -shift ? .morePull : .usual
        }
        return PushPullBalance(push: recent.push, pull: recent.pull, lean: lean)
    }
}
