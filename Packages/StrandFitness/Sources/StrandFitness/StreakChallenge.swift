import Foundation

/// One leg of the streak, from one rung of the ladder to the next: 0 to 7, then 7 to 14 or 7 to 20, then
/// on. A chest waits at the end. The first leg starts on its own; at each end the wearer picks the next
/// of two (the near one, or the one past it for a bigger chest), never whether to go on. Only the leg
/// is drawn, so the next chest always looks close. A break ends it, and the leg after a break is short.
public struct StreakChallenge: Codable, Equatable, Sendable {
    /// The run length to reach.
    public var target: Int
    public var acceptedAt: Date
    /// The run the challenge rides on, by its first day; nil when accepted with no run going, in which
    /// case the next run to start counts.
    public var runStart: Date?
    /// The count when accepted.
    public var startCount: Int
    /// The rung the leg starts from, where its bar begins; nil on one set before legs, which starts
    /// from the count when accepted.
    public var base: Int?
    /// The highest count seen while it ran, so a break can say how far it got.
    public var peak: Int?

    public init(target: Int, acceptedAt: Date, runStart: Date?, startCount: Int, base: Int? = nil) {
        self.target = target; self.acceptedAt = acceptedAt; self.runStart = runStart; self.startCount = startCount
        self.base = base
    }

    /// A leg from `base` to `target` against the run as it stands now.
    public init(base: Int, target: Int, reading: ActivityStreak.Reading, now: Date) {
        self.init(target: target, acceptedAt: now, runStart: reading.current > 0 ? reading.since : nil,
                  startCount: reading.current, base: base)
    }

    /// Where the leg's bar starts.
    public var legStart: Int { min(base ?? startCount, target - 1) }

    public enum State: Equatable, Sendable {
        case active(done: Int)
        case complete
        /// The run it rode on ended before the target.
        case broken
    }

    /// The rungs. 20 sits between 14 and 30 so the step after 20 is a natural ten; past the last, every
    /// year.
    public static let ladder = [7, 14, 20, 30, 50, 75, 100, 150, 200, 250, 300, 365, 500, 730, 1000]
    /// The short leg after a break.
    public static let comeback = 3

    /// The rungs past `n`, in order.
    static func rungs(after n: Int, count: Int) -> [Int] {
        var out = Array(ladder.filter { $0 > n }.prefix(count))
        var year = ((max(n, ladder.last ?? 0) / 365) + 1) * 365
        while out.count < count { if year > (out.last ?? n) { out.append(year) }; year += 365 }
        return out
    }

    /// The leg for a run with no leg going: from the rung it has passed to the next one, or the short
    /// one after a break.
    public static func leg(for current: Int, afterBreak: Bool) -> (base: Int, target: Int) {
        if afterBreak, current < comeback { return (0, comeback) }
        let target = rungs(after: current, count: 1)[0]
        return (ladder.last { $0 <= current && $0 < target } ?? 0, target)
    }

    /// The two legs on offer when one ends at `reached`: the next rung, and the one past it.
    public static func options(after reached: Int) -> [Int] { rungs(after: reached, count: 2) }

    public func state(_ r: ActivityStreak.Reading, calendar cal: Calendar = .current) -> State {
        if let runStart {
            guard r.current > 0, r.since == runStart else { return .broken }
        } else if r.current > 0, let since = r.since, since < cal.startOfDay(for: acceptedAt) {
            // Accepted with nothing going, yet the run now started before then: a stale reading.
            return .active(done: 0)
        }
        return r.current >= target ? .complete : .active(done: r.current)
    }

    /// The day the target is reached if every day from now keeps the streak. Today counts as one of
    /// those days until it has been kept. A pause through `pausedThrough` holds the count, so the days
    /// to go start after it.
    public static func reachDate(_ target: Int, reading r: ActivityStreak.Reading, today: Date,
                                 pausedThrough: Date? = nil, calendar cal: Calendar = .current) -> Date {
        let need = max(0, target - r.current)
        if let end = pausedThrough, cal.startOfDay(for: end) >= cal.startOfDay(for: today) {
            return cal.date(byAdding: .day, value: need, to: cal.startOfDay(for: end)) ?? today
        }
        let todayKept = r.todayCover == .trained || r.todayCover == .earnedRest
        let offset = todayKept ? need : max(0, need - 1)
        return cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: today)) ?? today
    }
}
