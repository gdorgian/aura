import Foundation

/// What Aura records for the trophies because nothing kept it before 12.3.0: rotation steps, suggested load steps
/// reached, interval-timer rounds, the 5K prediction, the body age gap and segment passes. Each is recorded where the value is made,
/// small and append-only, so these trophies count from the day the wearer installed 12.3.0. A backup merges two logs
/// by union, so nothing recorded on either phone is lost.
public struct TrophyHistory: Codable, Equatable, Sendable {
    /// One finished session of a routine in the rotation, with the rotation's order at that time.
    public struct RotationStep: Codable, Equatable, Sendable {
        public let date: Date
        public let routine: String
        public let order: [String]
        public init(date: Date, routine: String, order: [String]) { self.date = date; self.routine = routine; self.order = order }
    }

    public var rotation: [RotationStep] = []
    /// Each exercise where a suggested load increase was done for every working set, grouped by the exercise.
    public var loadSteps: [TrophyEvent] = []
    /// Interval rounds done, one event per finished timer.
    public var timerRounds: [TrophyEvent] = []
    /// The predicted 5K in seconds, at most one a day.
    public var race5k: [TrophyEvent] = []
    /// Body age minus the wearer's age in whole years (negative is younger), at most one a day.
    public var ageGap: [TrophyEvent] = []
    /// Each pass along a personal segment, grouped by "<segment>|<session start>". Kept here because passes are
    /// worked out again from routes the capped route map may since have dropped.
    public var segmentPasses: [TrophyEvent] = []

    public init() {}

    /// Every list may be missing, so a record written before a list existed still reads, with nothing lost.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rotation = try c.decodeIfPresent([RotationStep].self, forKey: .rotation) ?? []
        loadSteps = try c.decodeIfPresent([TrophyEvent].self, forKey: .loadSteps) ?? []
        timerRounds = try c.decodeIfPresent([TrophyEvent].self, forKey: .timerRounds) ?? []
        race5k = try c.decodeIfPresent([TrophyEvent].self, forKey: .race5k) ?? []
        ageGap = try c.decodeIfPresent([TrophyEvent].self, forKey: .ageGap) ?? []
        segmentPasses = try c.decodeIfPresent([TrophyEvent].self, forKey: .segmentPasses) ?? []
    }

    /// Saves a daily value: today's replaces an earlier one of the same day, and an unchanged value is not added.
    public static func daily(_ list: inout [TrophyEvent], _ value: Double, at date: Date, calendar cal: Calendar) {
        if let last = list.last, cal.isDate(last.date, inSameDayAs: date) {
            list[list.count - 1] = TrophyEvent(date: last.date, amount: value)
        } else if list.last?.amount != value {
            list.append(TrophyEvent(date: date, amount: value))
        }
    }

    /// Both logs, each entry once, oldest first.
    public static func merged(_ a: TrophyHistory, _ b: TrophyHistory) -> TrophyHistory {
        func union<T: Equatable>(_ x: [T], _ y: [T], by date: (T) -> Date) -> [T] {
            (x + y.filter { !x.contains($0) }).sorted { date($0) < date($1) }
        }
        var m = TrophyHistory()
        m.rotation = union(a.rotation, b.rotation, by: \.date)
        m.loadSteps = union(a.loadSteps, b.loadSteps, by: \.date)
        m.timerRounds = union(a.timerRounds, b.timerRounds, by: \.date)
        m.race5k = union(a.race5k, b.race5k, by: \.date)
        m.ageGap = union(a.ageGap, b.ageGap, by: \.date)
        m.segmentPasses = union(a.segmentPasses, b.segmentPasses, by: \.date)
        return m
    }

    // MARK: Rules

    /// Whether a suggested load increase was done: every working set at the new weight or more, with its reps.
    public static func stepDone(toKg: Double, reps: Int, sets: [(weightKg: Double?, reps: Int?)]) -> Bool {
        !sets.isEmpty && sets.allSatisfy { ($0.weightKg ?? 0) >= toKg - 0.01 && ($0.reps ?? 0) >= reps }
    }

    /// One event each time every routine of the rotation was done since the last completion. A change of the
    /// rotation's order starts the count again.
    static func rotations(_ steps: [RotationStep]) -> [TrophyEvent] {
        var order: [String] = []
        var done = Set<String>()
        var out: [TrophyEvent] = []
        for s in steps.sorted(by: { $0.date < $1.date }) where s.order.count >= 2 && s.order.contains(s.routine) {
            if s.order != order { order = s.order; done = [] }
            done.insert(s.routine)
            if done.isSuperset(of: order) { out.append(TrophyEvent(date: s.date)); done = [] }
        }
        return out
    }

    /// Per cent faster than the first prediction, each time it is faster.
    static func faster(_ predictions: [TrophyEvent]) -> [TrophyEvent] {
        let sorted = predictions.sorted { $0.date < $1.date }
        guard let first = sorted.first?.amount, first > 0 else { return [] }
        return sorted.dropFirst().compactMap { p in
            p.amount < first ? TrophyEvent(date: p.date, amount: (first - p.amount) / first * 100) : nil
        }
    }

    /// Years below the first reading, each time the gap is lower than it; as a best, a tier is paid once per new low.
    static func lowered(_ gaps: [TrophyEvent]) -> [TrophyEvent] {
        let sorted = gaps.sorted { $0.date < $1.date }
        guard let first = sorted.first?.amount else { return [] }
        return sorted.dropFirst().compactMap { g in g.amount < first ? TrophyEvent(date: g.date, amount: first - g.amount) : nil }
    }
}
