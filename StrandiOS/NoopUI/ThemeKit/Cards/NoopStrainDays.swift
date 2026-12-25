import Foundation

/// One day's strain against the target its own recovery gave it: the band today's strain ring draws.
struct NoopStrainDay: Equatable {
    /// "yyyy-MM-dd".
    let key: String
    /// 0–100 both, as they are stored; nil when not measured.
    let recovery: Double?
    let strain: Double?
    /// The day is still running.
    let isToday: Bool

    enum Verdict: Equatable { case under, inside, over }

    var target: ClosedRange<Double>? { StrainTargetNotifier.auraTarget(recovery: recovery) }

    /// Nil without both readings, and while a running day may still reach its target.
    var verdict: Verdict? {
        guard let target, let strain else { return nil }
        if strain > target.upperBound { return .over }
        if strain >= target.lowerBound { return .inside }
        return isToday ? nil : .under
    }

    /// How far past the target's end.
    var past: Double { max(0, (strain ?? 0) - (target?.upperBound ?? .infinity)) }

    // The month's map: where its corners meet.
    static let ready = 67.0
    /// 10 of 21, where a day begins to be a hard one.
    static let hard = 10.0 / 21 * 100
    var isReady: Bool { (recovery ?? 0) >= Self.ready }
    var isHard: Bool { (strain ?? 0) >= Self.hard }

    typealias Row = (day: String, recovery: Double?, strain: Double?)

    /// `keys` as days, oldest first; a day without a row is there without readings. `now` is what the page shows for the
    /// last one, which its rings may know before the stored row does.
    static func days(_ keys: [String], rows: [Row], now: (recovery: Double?, strain: Double?), isToday: Bool) -> [NoopStrainDay] {
        let wanted = Set(keys)
        let known = Dictionary(rows.filter { wanted.contains($0.day) }.map { ($0.day, $0) }) { $1 }
        return keys.enumerated().map { i, key in
            let last = i == keys.count - 1, row = known[key]
            return NoopStrainDay(key: key, recovery: (last ? now.recovery : nil) ?? row?.recovery, strain: (last ? now.strain : nil) ?? row?.strain,
                                 isToday: last && isToday)
        }
    }

    /// The seven days up to `last`.
    static func week(to last: Date, calendar: Calendar = .current) -> [String] {
        (0..<7).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: last) }.map(Repository.localDayKey)
    }

    /// The days of `last`'s month up to it.
    static func month(to last: Date, calendar: Calendar = .current) -> [String] {
        (0..<calendar.component(.day, from: last)).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: last) }.map(Repository.localDayKey)
    }
}

/// What the week's card says.
struct NoopStrainWeek: Equatable {
    let days: [NoopStrainDay]
    /// Days with a verdict, and those inside their target.
    let judged: Int
    let inside: Int
    /// The day furthest past its target, and whether it also had the lowest recovery of the week.
    let furthest: NoopStrainDay?
    let furthestWasLowest: Bool

    init(_ days: [NoopStrainDay]) {
        self.days = days
        let verdicts = days.compactMap(\.verdict)
        judged = verdicts.count
        inside = verdicts.filter { $0 == .inside }.count
        let far = days.filter { $0.verdict == .over }.max { $0.past < $1.past }
        furthest = far
        let recoveries = days.compactMap(\.recovery)
        furthestWasLowest = recoveries.count > 1 && far?.recovery == recoveries.min()
    }

    var isEmpty: Bool { days.allSatisfy { $0.recovery == nil } }
}

/// What the month's map says: only days with both readings are on it.
struct NoopStrainMonth: Equatable {
    let days: [NoopStrainDay]
    let hardTired: Int
    let hardReady: Int
    let easyTired: Int
    let easyReady: Int
    /// Hard days on a recovery under 67 % that also went past that day's own target: the only ones it advises on.
    let past: Int

    init(_ all: [NoopStrainDay]) {
        let both = all.filter { $0.recovery != nil && $0.strain != nil }
        func count(_ ready: Bool, _ hard: Bool) -> Int { both.filter { $0.isReady == ready && $0.isHard == hard }.count }
        days = both
        hardTired = count(false, true)
        hardReady = count(true, true)
        easyTired = count(false, false)
        easyReady = count(true, false)
        past = both.filter { !$0.isReady && $0.isHard && $0.verdict == .over }.count
    }
}
