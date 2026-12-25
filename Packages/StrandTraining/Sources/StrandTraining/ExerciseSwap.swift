import Foundation

/// Which exercises can stand in for one being replaced, best first.
///
/// The method, in order of weight:
/// 1. **Same movement pattern.** A pattern is only known for the reviewed anatomy entries and the program
///    generator's exercises; an unknown pattern (nil or `other`) never counts as a match, so unmapped
///    exercises do not all match each other.
/// 2. **More shared main muscles.**
/// 3. **Equipment the wearer has.** An exercise that needs a kind of equipment the wearer said they do not
///    have leaves the list. Equipment the question never asked about (bands, boxes, rings…) and bodyweight
///    never count against an exercise; with no answer at all, nothing does.
///
/// A candidate must share the pattern or at least one main muscle, and be of the same kind (strength,
/// stretching, yoga…; no kind reads as strength). Ties go to the more common exercise, then by name.
public enum ExerciseSwap {

    public struct Candidate: Equatable, Sendable {
        /// The identity used to leave an exercise out: the caller's folded name.
        public let key: String
        public let name: String
        public let pattern: String?
        public let mainMuscles: Set<String>
        public let equipment: Set<String>
        public let kind: String?
        /// Lower is more common (`ExerciseSearch.commonness`); 0 for the wearer's own exercises.
        public let commonness: Int

        public init(key: String, name: String, pattern: String?, mainMuscles: Set<String>,
                    equipment: Set<String> = [], kind: String? = nil, commonness: Int = 0) {
            self.key = key
            self.name = name
            self.pattern = pattern
            self.mainMuscles = mainMuscles
            self.equipment = equipment
            self.kind = kind
            self.commonness = commonness
        }
    }

    /// How many rows the Similar group shows.
    public static let similarLimit = 5

    /// The best stand-ins for `target`. `excluded` holds keys never to suggest (the routine's exercises, the
    /// ones reported as hurting); the target itself is always left out. `owned` is the wearer's equipment,
    /// nil when they never said.
    public static func similar(to target: Candidate, from candidates: [Candidate], excluding excluded: Set<String>,
                               owned: Set<ProgramGenerator.Equipment>?, limit: Int = similarLimit) -> [Candidate] {
        let targetPattern = known(target.pattern)
        let targetKind = target.kind ?? "strength"
        var seen = Set<String>()
        let scored: [(c: Candidate, samePattern: Bool, shared: Int)] = candidates.compactMap { c in
            guard c.key != target.key, !excluded.contains(c.key), seen.insert(c.key).inserted,
                  (c.kind ?? "strength") == targetKind, !lacksEquipment(c.equipment, owned: owned) else { return nil }
            let samePattern = targetPattern != nil && known(c.pattern) == targetPattern
            let shared = c.mainMuscles.intersection(target.mainMuscles).count
            guard samePattern || shared > 0 else { return nil }
            return (c, samePattern, shared)
        }
        return scored.sorted { a, b in
            if a.samePattern != b.samePattern { return a.samePattern }
            if a.shared != b.shared { return a.shared > b.shared }
            if a.c.commonness != b.c.commonness { return a.c.commonness < b.c.commonness }
            return a.c.name.localizedStandardCompare(b.c.name) == .orderedAscending
        }.prefix(max(0, limit)).map(\.c)
    }

    /// True when the exercise needs a kind of equipment the wearer said they do not have.
    public static func lacksEquipment(_ equipment: Set<String>, owned: Set<ProgramGenerator.Equipment>?) -> Bool {
        guard let owned else { return false }
        return equipment.contains { id in kind(ofEquipment: id).map { !owned.contains($0) } ?? false }
    }

    /// The program builder's equipment question an equipment id answers to; nil when it never asks about it.
    public static func kind(ofEquipment id: String) -> ProgramGenerator.Equipment? {
        switch TrainingEquipmentCatalog.canonical(id) {
        case "barbell", "ez-bar", "trap-bar": .barbell
        case "squat-rack": .rack
        case "bench": .bench
        case "dumbbell": .dumbbell
        case "cable": .cable
        case "machine", "smith-machine": .machine
        case "pull-up-bar", "dip-bar": .pullUpBar
        case "kettlebell": .kettlebell
        default: nil
        }
    }

    // MARK: - What an exercise is

    /// The exercise's movement pattern: the reviewed anatomy's, else the program generator's; nil when unknown.
    public static func pattern(for exercise: TrainingExercise) -> String? {
        if let anatomy = TrainingMuscleProjection.anatomy(for: exercise), anatomy.movementPattern != .other {
            return anatomy.movementPattern.rawValue
        }
        return generatorPatterns[exercise.id] ?? generatorPatterns[ExerciseAnatomyCatalog.normalize(exercise.title)]
    }

    /// The program generator's patterns by exercise id and by normalised title, built once.
    private static let generatorPatterns: [String: String] = {
        var out: [String: String] = [:]
        for o in ProgramGenerator.options {
            guard let p = movement(o.pattern)?.rawValue else { continue }
            out[o.id] = out[o.id] ?? p
            out[ExerciseAnatomyCatalog.normalize(o.title)] = out[ExerciseAnatomyCatalog.normalize(o.title)] ?? p
        }
        return out
    }()

    /// The catalogue muscle ids the exercise mainly trains: the reviewed anatomy's primaries, else its own.
    public static func mainMuscleIds(for exercise: TrainingExercise) -> [String] {
        if let anatomy = TrainingMuscleProjection.anatomy(for: exercise), !anatomy.primaryMuscleIds.isEmpty {
            return anatomy.primaryMuscleIds
        }
        return exercise.primaryMuscleId.map { [$0] } ?? []
    }

    private static func known(_ pattern: String?) -> String? {
        guard let pattern, pattern != TrainingMovementPattern.other.rawValue else { return nil }
        return pattern
    }

    /// The program generator's patterns in the anatomy catalogue's terms (an incline press and a chest fly
    /// are horizontal pushes there, raises are shoulder isolation).
    static func movement(_ p: ProgramGenerator.Pattern) -> TrainingMovementPattern? {
        switch p {
        case .squat: .squat
        case .hinge: .hinge
        case .lunge: .lunge
        case .kneeFlexion: .kneeFlexion
        case .kneeExtension: .kneeExtension
        case .calves: .calfRaise
        case .horizontalPush, .inclinePush, .chestIsolation: .horizontalPush
        case .verticalPush: .verticalPush
        case .horizontalPull: .horizontalPull
        case .verticalPull: .verticalPull
        case .sideDelts, .rearDelts: .shoulderIsolation
        case .elbowFlexion: .elbowFlexion
        case .elbowExtension: .elbowExtension
        case .core: nil
        }
    }
}

/// The wearer's "it hurts" reports for one exercise, as report times in seconds since 1970.
///
/// After a report the exercise stays out of suggestions for `window` (14 days, half-open: a report at t
/// holds it out until just before t + 14 days). A report that lands inside the window of a first report is
/// the repeat worth mentioning, once: a third report in the same run is not.
public enum ExerciseHurt {
    public static let window: TimeInterval = 14 * 86_400

    /// Is the exercise held out of suggestions at `now`?
    public static func isHeldOut(_ reports: [Double], now: Double) -> Bool {
        reports.contains { $0 <= now && now - $0 < window }
    }

    /// The reports after one more at `now` (older than two windows dropped), and whether this report is
    /// the repeat to mention.
    public static func record(_ reports: [Double], now: Double) -> (reports: [Double], isRepeat: Bool) {
        let earlier = reports.filter { $0 <= now }.sorted()
        let inWindow = earlier.filter { now - $0 < window }
        var isRepeat = false
        if inWindow.count == 1, let first = inWindow.first {
            // Only when that one report began its own run: a report inside the window of an even earlier
            // one means the repeat was already mentioned.
            isRepeat = !earlier.contains { $0 < first && first - $0 < window }
        }
        let kept = (earlier + [now]).filter { now - $0 < 2 * window }
        return (kept, isRepeat)
    }
}
