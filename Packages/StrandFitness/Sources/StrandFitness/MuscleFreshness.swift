import Foundation

/// The muscle groups the body map and freshness list show. Finer catalogue ids (upper chest, side
/// delts, outer quads) fold into these, because recovery is not tracked usefully finer than this.
public enum FitnessMuscleGroup: String, CaseIterable, Sendable, Codable {
    case chest, shoulders, biceps, triceps, forearms
    case lats, upperBack, traps, lowerBack
    case abs, obliques
    case quads, hamstrings, glutes, adductors, abductors, hipFlexors, calves, tibialis
    case neck

    public var title: String {
        switch self {
        case .chest: "Chest"
        case .shoulders: "Shoulders"
        case .biceps: "Biceps"
        case .triceps: "Triceps"
        case .forearms: "Forearms"
        case .lats: "Lats"
        case .upperBack: "Upper back"
        case .traps: "Traps"
        case .lowerBack: "Lower back"
        case .abs: "Abs"
        case .obliques: "Obliques"
        case .quads: "Quads"
        case .hamstrings: "Hamstrings"
        case .glutes: "Glutes"
        case .adductors: "Adductors"
        case .abductors: "Abductors"
        case .hipFlexors: "Hip flexors"
        case .calves: "Calves"
        case .tibialis: "Shins"
        case .neck: "Neck"
        }
    }

    /// Hours for half of a session's fatigue to clear. Large, slow-recovering muscles hold fatigue
    /// longest; small and postural muscles turn over fastest. Chosen so a hard session on a large
    /// muscle is mostly cleared after about three days, in line with the 48–72 h recovery the
    /// resistance-training literature reports for trained lifters.
    public var halfLifeHours: Double {
        switch self {
        case .quads, .hamstrings, .glutes, .lowerBack, .adductors: 36
        case .chest, .lats, .upperBack, .traps: 30
        case .shoulders, .biceps, .triceps, .forearms, .abductors, .hipFlexors: 24
        case .abs, .obliques, .calves, .tibialis, .neck: 18
        }
    }

    /// The group a muscle id belongs to: a `TrainingMuscleCatalog` id or a Lift log `LiftMuscle` raw value.
    public static func forMuscleId(_ id: String) -> FitnessMuscleGroup? {
        switch id {
        case "chest", "upper_chest", "lower_chest": .chest
        case "shoulders", "front_delts", "side_delts", "rear_delts", "rotator_cuff",
             "frontDelts", "sideDelts", "rearDelts": .shoulders
        case "biceps": .biceps
        case "triceps": .triceps
        case "forearms": .forearms
        case "lats": .lats
        case "back", "upper_back", "rhomboids", "upperBack": .upperBack
        case "traps", "upper_traps", "lower_traps": .traps
        case "lower_back", "lowerBack": .lowerBack
        case "core", "abdominals", "upper_abs", "lower_abs", "serratus", "abs": .abs
        case "obliques": .obliques
        case "legs", "quadriceps", "inner_quadriceps", "outer_quadriceps", "quads": .quads
        case "hamstrings": .hamstrings
        case "glutes": .glutes
        case "adductors": .adductors
        case "abductors": .abductors
        case "hip_flexors": .hipFlexors
        case "calves": .calves
        case "tibialis": .tibialis
        case "neck": .neck
        default: nil
        }
    }
}

/// How ready each muscle group is for more work, 1–100 %.
///
/// Every set (and every cardio session's leg share) leaves fatigue on a muscle equal to its muscular
/// load. Fatigue halves every `halfLifeHours` for that group:
///
///     fatigue(t) = Σ load_i × 0.5^((t − t_i) / halfLife)
///     freshness  = clamp(100 × 0.4^(fatigue / capacity), 1, 100)
///
/// The curve is exponential, so each extra set costs less than the one before it and a big day reads
/// low but never empty. A straight line hit 1 % after any session about twice the usual size (22 Nov).
///
/// Capacity is personal: the group's heavy-day load, the 90th percentile of its daily loads over the
/// last 42 days, recent days weighted more (`exp(−age / 28 d)`). A day at capacity reads 40 % right after
/// it. Light days cannot drag capacity down, as a mean did, and only days before the latest training
/// day count, so a huge session cannot raise its own capacity. Until a group has been trained on at
/// least `minimumTrainingDays` days in that window the reading is marked calibrating. Capacity never
/// drops below `defaultCapacity` (six hard sets): a muscle whose history is a few light cardio days
/// would otherwise read 1 % after one real session (tester, 23 Oct). Six hard sets on a fresh muscle read 40 %.
///
/// Status: recovered at 75 % and above, fatigued from 40 %, depleted below.
public enum MuscleFreshness {
    public enum Status: String, Sendable, CaseIterable { case calibrating, recovered, fatigued, depleted }

    public struct Reading: Equatable, Sendable {
        public let group: FitnessMuscleGroup
        public let percent: Double
        public let status: Status
        /// The underlying 0…100 status ignoring calibration, for colouring a still-calibrating map.
        public let provisionalStatus: Status

        /// Nothing logged has ever loaded this muscle, so 100% is a default, not a reading. Shown as
        /// "no data" rather than recovered, or a fresh install paints the whole body green.
        public var untracked: Bool { status == .calibrating && percent >= 100 }
    }

    public static let windowDays = 42
    public static let minimumTrainingDays = 3
    public static let defaultCapacity = 6 * MuscularLoad.pointsPerSet
    /// What a day at capacity reads, as a fraction, right after it.
    public static let capacityReading = 0.4
    static let capacityPercentile = 0.9
    static let capacityRecencyDays = 28.0

    /// Weighted 90th percentile of the daily loads, newer days weighted more.
    static func heavyDayLoad(_ days: [Date: Double], asOf now: Date) -> Double? {
        let items = days.map { (load: $0.value, weight: exp(-abs(now.timeIntervalSince($0.key)) / 86_400 / capacityRecencyDays)) }
            .sorted { $0.load < $1.load }
        let total = items.reduce(0) { $0 + $1.weight }
        var sum = 0.0
        for i in items {
            sum += i.weight
            if sum >= capacityPercentile * total { return i.load }
        }
        return items.last?.load
    }

    public static func status(percent: Double) -> Status {
        percent >= 75 ? .recovered : percent >= 40 ? .fatigued : .depleted
    }

    /// The groups ready to train while others still recover, freshest first; empty when nothing is
    /// recovering (everything is ready, which needs no list) or nothing has a settled reading yet. Only
    /// calibrated readings count, as on the freshness card.
    public static func readyWhileOthersRecover(_ readings: [Reading]) -> [FitnessMuscleGroup] {
        let settled = readings.filter { !$0.untracked && $0.status != .calibrating }
        guard settled.contains(where: { $0.status == .fatigued || $0.status == .depleted }) else { return [] }
        return settled.filter { $0.status == .recovered }
            .sorted { $0.percent != $1.percent ? $0.percent > $1.percent
                : FitnessMuscleGroup.allCases.firstIndex(of: $0.group)! < FitnessMuscleGroup.allCases.firstIndex(of: $1.group)! }
            .map(\.group)
    }

    /// How sore the wearer said a muscle group felt, and when (3 Nov 2026). The model only sees sets;
    /// a quick answer corrects it for someone who recovers faster or slower than the average.
    public struct Soreness: Equatable, Sendable, Codable {
        public enum Level: Int, Codable, Sendable, CaseIterable { case none, little, sore, verySore }
        public let group: FitnessMuscleGroup
        public let level: Level
        public let date: Date
        public init(group: FitnessMuscleGroup, level: Level, date: Date) {
            self.group = group; self.level = level; self.date = date
        }

        /// Where an answer points the reading.
        var target: Double {
            switch level { case .none: 90; case .little: 65; case .sore: 40; case .verySore: 20 }
        }
    }

    /// An answer carries half the weight when given, fading to none over this long.
    public static let sorenessFadeHours = 48.0
    public static let sorenessWeight = 0.5

    /// The model's reading pulled toward what the wearer said, by a weight that fades with the answer's age.
    /// Only the newest answer per group counts.
    public static func applying(_ soreness: [Soreness], to readings: [Reading], asOf now: Date) -> [Reading] {
        var newest: [FitnessMuscleGroup: Soreness] = [:]
        for s in soreness where s.date <= now {
            if let old = newest[s.group], old.date >= s.date { continue }
            newest[s.group] = s
        }
        return readings.map { r in
            guard let s = newest[r.group] else { return r }
            let age = now.timeIntervalSince(s.date) / 3600
            guard age < sorenessFadeHours else { return r }
            let w = sorenessWeight * (1 - age / sorenessFadeHours)
            let pct = min(100, max(1, r.percent * (1 - w) + s.target * w))
            let provisional = status(percent: pct)
            return Reading(group: r.group, percent: pct,
                           status: r.status == .calibrating ? .calibrating : provisional,
                           provisionalStatus: provisional)
        }
    }

    /// - Parameter events: muscular load per catalogue muscle id, with when it happened.
    public static func readings(events: [(date: Date, muscleLoad: [String: Double])], asOf now: Date,
                                calendar: Calendar = .current) -> [Reading] {
        let windowStart = now.addingTimeInterval(-Double(windowDays) * 86_400)
        var fatigue: [FitnessMuscleGroup: Double] = [:]
        var dayLoad: [FitnessMuscleGroup: [Date: Double]] = [:]
        for e in events where e.date <= now {
            for (id, load) in e.muscleLoad {
                guard let g = FitnessMuscleGroup.forMuscleId(id), load > 0 else { continue }
                let hours = now.timeIntervalSince(e.date) / 3600
                fatigue[g, default: 0] += load * pow(0.5, hours / g.halfLifeHours)
                if e.date >= windowStart { dayLoad[g, default: [:]][calendar.startOfDay(for: e.date), default: 0] += load }
            }
        }
        return FitnessMuscleGroup.allCases.map { g in
            let days = dayLoad[g] ?? [:]
            let calibrated = days.count >= minimumTrainingDays
            let earlier = days.keys.max().map { latest in days.filter { $0.key < latest } } ?? [:]
            let capacity = calibrated
                ? max(defaultCapacity, heavyDayLoad(earlier, asOf: now) ?? defaultCapacity)
                : defaultCapacity
            let pct = min(100, max(1, 100 * pow(capacityReading, (fatigue[g] ?? 0) / capacity)))
            let provisional = status(percent: pct)
            return Reading(group: g, percent: pct, status: calibrated ? provisional : .calibrating,
                           provisionalStatus: provisional)
        }
    }
}
