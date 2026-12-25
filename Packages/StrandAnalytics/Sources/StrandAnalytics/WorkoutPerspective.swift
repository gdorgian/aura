import Foundation

/// One line that puts a finished workout against the wearer's own history: "Same sets and weights as last
/// time, with 22 % less rest", "Fastest 5 km since March". Pure and database-free.
///
/// It picks at most ONE fact, in a fixed order, and only a fact that clears its threshold; a session with
/// nothing notable gets no line. It leaves out what the session page already says elsewhere: personal
/// records (the records strip and the best-efforts medals) and the comparison with the usual session
/// (`NoopCompareCard`: time and pace against the last five).
public enum WorkoutPerspective {

    public enum Fact: Equatable, Sendable {
        /// Every exercise, weight and rep count as the last session of the same exercises, with less rest.
        case sameWorkLessRest(percent: Int)
        /// The same exercises as last time, more weight lifted in total (or more reps, for body weight).
        case moreWork(percent: Int, reps: Bool)
        /// Farther than every earlier session of the sport (`sinceTs` nil), or than every one since `sinceTs`,
        /// the last session that went farther.
        case farthest(sinceTs: Int?)
        /// The fastest time over a distance since `sinceTs`, the last session that was faster.
        case fastestSince(distance: String, sinceTs: Int)
    }

    /// Less rest than this share is not called.
    public static let restChange = 0.10
    /// Less extra work than this share is not called.
    public static let workChange = 0.05
    /// A "since" shorter than this is not worth a line: "fastest since last week" says little.
    public static let minimumGapDays = 45
    /// Earlier sessions needed before "farthest yet" means anything.
    public static let minimumHistory = 2

    // MARK: Strength

    /// One working set (warm-ups are left out by the caller).
    public struct LiftSet: Equatable, Sendable {
        public let exercise: String
        public let weightKg: Double?
        public let reps: Int?
        public let restSec: Int?

        public init(exercise: String, weightKg: Double?, reps: Int?, restSec: Int?) {
            self.exercise = exercise
            self.weightKg = weightKg
            self.reps = reps
            self.restSec = restSec
        }
    }

    public struct LiftSession: Equatable, Sendable {
        public let startTs: Int
        public let sets: [LiftSet]

        public init(startTs: Int, sets: [LiftSet]) {
            self.startTs = startTs
            self.sets = sets
        }
    }

    /// The fact for a lift, against the newest earlier session of exactly the same exercises.
    public static func lift(_ now: LiftSession, earlier: [LiftSession]) -> Fact? {
        let exercises = Set(now.sets.map(\.exercise))
        guard !exercises.isEmpty,
              let last = earlier.filter({ $0.startTs < now.startTs && Set($0.sets.map(\.exercise)) == exercises })
                .max(by: { $0.startTs < $1.startTs }) else { return nil }
        if sameWork(now.sets, last.sets) {
            guard let restNow = meanRest(now.sets), let restThen = meanRest(last.sets), restThen > 0 else { return nil }
            let change = (restNow - restThen) / restThen
            return change <= -restChange ? .sameWorkLessRest(percent: Int((-change * 100).rounded())) : nil
        }
        let workNow = work(now.sets), workThen = work(last.sets)
        if workNow > 0, workThen > 0 {
            let change = (workNow - workThen) / workThen
            return change >= workChange ? .moreWork(percent: Int((change * 100).rounded()), reps: false) : nil
        }
        // Body weight only on both sides: the reps are the work.
        guard workNow == 0, workThen == 0 else { return nil }
        let repsNow = Double(now.sets.compactMap(\.reps).reduce(0, +))
        let repsThen = Double(last.sets.compactMap(\.reps).reduce(0, +))
        guard repsThen > 0 else { return nil }
        let change = (repsNow - repsThen) / repsThen
        return change >= workChange ? .moreWork(percent: Int((change * 100).rounded()), reps: true) : nil
    }

    /// Each exercise holds the same sets: the same weight (to 0.1 kg) and reps, in any order.
    static func sameWork(_ a: [LiftSet], _ b: [LiftSet]) -> Bool {
        func shape(_ sets: [LiftSet]) -> [String: [String]] {
            Dictionary(grouping: sets, by: \.exercise).mapValues { rows in
                rows.map { "\(Int(((($0.weightKg ?? 0) * 10)).rounded()))x\($0.reps ?? 0)" }.sorted()
            }
        }
        return shape(a) == shape(b)
    }

    /// The mean rest of the sets that kept one; nil when fewer than half of them did, so an import
    /// without rest times never reads as "no rest".
    static func meanRest(_ sets: [LiftSet]) -> Double? {
        let rests = sets.compactMap(\.restSec).filter { $0 > 0 }
        guard rests.count >= 2, rests.count * 2 >= sets.count else { return nil }
        return Double(rests.reduce(0, +)) / Double(rests.count)
    }

    static func work(_ sets: [LiftSet]) -> Double {
        sets.reduce(0) { sum, s in
            guard let kg = s.weightKg, kg > 0, let reps = s.reps, reps > 0 else { return sum }
            return sum + kg * Double(reps)
        }
    }

    // MARK: Cardio

    /// One session of the sport: when it started and how far it went.
    public struct Outing: Equatable, Sendable {
        public let startTs: Int
        public let meters: Double

        public init(startTs: Int, meters: Double) {
            self.startTs = startTs
            self.meters = meters
        }
    }

    /// A session's best time over one distance.
    public struct Effort: Equatable, Sendable {
        public let sessionStart: Int
        public let seconds: Double

        public init(sessionStart: Int, seconds: Double) {
            self.sessionStart = sessionStart
            self.seconds = seconds
        }
    }

    /// The fact for a run or a ride. `outings` are the sport's sessions (this one included or not);
    /// `efforts` are every session's best time per distance name, this one included.
    public static func cardio(startTs: Int, meters: Double?, outings: [Outing],
                              efforts: [(distance: String, entries: [Effort])]) -> Fact? {
        let earlierOutings = outings.filter { $0.startTs < startTs && $0.meters > 0 }
        // Farthest ever is a milestone the page shows nowhere else, so it leads.
        if let meters, meters > 0, earlierOutings.count >= minimumHistory,
           earlierOutings.allSatisfy({ $0.meters < meters }) {
            return .farthest(sinceTs: nil)
        }
        // Of the distances where this session's time is the best in a while, the longest while.
        var best: (distance: String, since: Int)?
        for (distance, entries) in efforts {
            guard let mine = entries.first(where: { $0.sessionStart == startTs }),
                  let since = lastBetter(-mine.seconds, at: startTs,
                                         in: entries.map { (ts: $0.sessionStart, value: -$0.seconds) }) else { continue }
            if best.map({ since < $0.since }) ?? true { best = (distance, since) }
        }
        if let best { return .fastestSince(distance: best.distance, sinceTs: best.since) }
        if let meters, meters > 0,
           let since = lastBetter(meters, at: startTs, in: earlierOutings.map { (ts: $0.startTs, value: $0.meters) }) {
            return .farthest(sinceTs: since)
        }
        return nil
    }

    /// The newest earlier session at least as good as `value` (higher is better), when this one beats every
    /// session between it and this one and it lies far enough back.
    private static func lastBetter(_ value: Double, at startTs: Int, in history: [(ts: Int, value: Double)]) -> Int? {
        let earlier = history.filter { $0.ts < startTs }
        guard let since = earlier.filter({ $0.value >= value }).map(\.ts).max() else { return nil }
        // Something must lie between, or "since" only names the session before this one.
        guard earlier.contains(where: { $0.ts > since }),
              startTs - since >= minimumGapDays * 86_400 else { return nil }
        return since
    }
}
