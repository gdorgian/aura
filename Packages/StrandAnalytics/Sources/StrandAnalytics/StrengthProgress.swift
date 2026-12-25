import Foundation
import WhoopStore

// MARK: - Measured bests
//
// `StrengthSession` says what a session held. This holds the RECORDS: the heaviest set ever logged, the best
// single-session volume, the best set inside a rep band. Every one of them was performed on a nameable day.

/// One measured best, with the day it happened on.
public struct StrengthRecordPoint: Equatable, Sendable {
    /// Kilograms for a load record, kilogram-reps for a volume record.
    public let value: Double
    public let day: String
    public let startTs: Int
    public let workoutId: String
    /// Reps of the set that set the record, when the record is about a single set. Nil for a
    /// session-level record, where "reps" would mean nothing.
    public let reps: Int?

    public init(value: Double, day: String, startTs: Int, workoutId: String, reps: Int?) {
        self.value = value
        self.day = day
        self.startTs = startTs
        self.workoutId = workoutId
        self.reps = reps
    }
}

/// The rep bands records are kept in.
///
/// Bands rather than a single "best set", because 100 kg × 3 and 70 kg × 12 are both bests and neither
/// is comparable to the other. The cut points are the conventional strength / hypertrophy / endurance
/// split; they decide only how records are GROUPED, never how anything is scored.
public enum StrengthRepBand: String, CaseIterable, Sendable, Codable {
    case oneToThree, fourToSix, sevenToTwelve, thirteenPlus

    public static func of(reps: Int) -> StrengthRepBand? {
        switch reps {
        case ..<1:   return nil
        case 1...3:  return .oneToThree
        case 4...6:  return .fourToSix
        case 7...12: return .sevenToTwelve
        default:     return .thirteenPlus
        }
    }

    /// A locale-stable label. The display layer localizes; this is a key.
    public var label: String {
        switch self {
        case .oneToThree:    return "1–3"
        case .fourToSix:     return "4–6"
        case .sevenToTwelve: return "7–12"
        case .thirteenPlus:  return "13+"
        }
    }
}

/// Everything measured about one exercise's history, plus the one estimate, clearly separated.
public struct ExerciseRecords: Equatable, Sendable {
    public let templateId: String
    /// The heaviest working set ever logged. Measured.
    public let heaviestSet: StrengthRecordPoint?
    /// The best single session's volume load for this exercise. Measured.
    public let bestSessionVolume: StrengthRecordPoint?
    /// The heaviest working set inside each rep band. Measured.
    public let bestByRepBand: [StrengthRepBand: StrengthRecordPoint]
    /// The best ESTIMATED one-rep max. The only modelled entry here, and the UI must label it as such.
    public let bestE1RM: StrengthRecordPoint?

    public init(templateId: String, heaviestSet: StrengthRecordPoint?,
                bestSessionVolume: StrengthRecordPoint?,
                bestByRepBand: [StrengthRepBand: StrengthRecordPoint],
                bestE1RM: StrengthRecordPoint?) {
        self.templateId = templateId
        self.heaviestSet = heaviestSet
        self.bestSessionVolume = bestSessionVolume
        self.bestByRepBand = bestByRepBand
        self.bestE1RM = bestE1RM
    }

    /// Whether anything at all was recorded — an exercise with no weighted set has no records to show,
    /// and a card of four dashes is worse than no card.
    public var isEmpty: Bool {
        heaviestSet == nil && bestSessionVolume == nil && bestByRepBand.isEmpty && bestE1RM == nil
    }
}

public enum StrengthProgress {

    // MARK: - Records

    /// Every measured best for one exercise, over the sessions given.
    ///
    /// Warmups are excluded throughout — `workingSets` is the only set list read — so a heavy single
    /// taken as a warmup ramp never becomes a "record".
    public static func records(templateId: String,
                               workouts: [HevyWorkout],
                               templates: [String: HevyExerciseTemplate],
                               tzOffsetSeconds: Int = 0) -> ExerciseRecords {
        let template = templates[templateId]
        var heaviest: StrengthRecordPoint?
        var bestVolume: StrengthRecordPoint?
        var bestE1RM: StrengthRecordPoint?
        var byBand: [StrengthRepBand: StrengthRecordPoint] = [:]

        // Ascending, so ties keep the EARLIEST day: the record was set the first time it was reached,
        // and re-dating it to the most recent repeat would quietly erase how long it has stood.
        for workout in workouts.sorted(by: { $0.startTs < $1.startTs }) {
            let sets = workout.exercises
                .filter { $0.templateId == templateId }
                .flatMap(\.workingSets)
            guard !sets.isEmpty else { continue }
            let day = AnalyticsEngine.dayString(workout.startTs, offsetSec: tzOffsetSeconds)

            func point(_ value: Double, reps: Int?) -> StrengthRecordPoint {
                StrengthRecordPoint(value: value, day: day, startTs: workout.startTs,
                                    workoutId: workout.id, reps: reps)
            }

            var sessionVolume = 0.0
            for set in sets {
                if let volume = set.volumeLoadKg { sessionVolume += volume }
                if let weight = set.weightKg, weight > 0 {
                    if weight > (heaviest?.value ?? 0) { heaviest = point(weight, reps: set.reps) }
                    if let reps = set.reps, let band = StrengthRepBand.of(reps: reps),
                       weight > (byBand[band]?.value ?? 0) {
                        byBand[band] = point(weight, reps: reps)
                    }
                }
                if let estimate = OneRepMax.forSet(set, template: template),
                   estimate > (bestE1RM?.value ?? 0) {
                    bestE1RM = point(estimate, reps: set.reps)
                }
            }
            if sessionVolume > (bestVolume?.value ?? 0) {
                bestVolume = point(sessionVolume, reps: nil)
            }
        }

        return ExerciseRecords(templateId: templateId, heaviestSet: heaviest,
                               bestSessionVolume: bestVolume, bestByRepBand: byBand,
                               bestE1RM: bestE1RM)
    }

    /// Days since the heaviest set was lifted, or nil when there is no record to age.
    ///
    /// Deliberately NOT named "days stagnant". How long a best has stood is a fact; whether that is a
    /// problem depends on the block someone is running, and this file has no way to know that.
    public static func daysSinceHeaviestSet(_ records: ExerciseRecords, today: String) -> Int? {
        guard let record = records.heaviestSet else { return nil }
        return StrengthSession.daysBetween(record.day, and: today)
    }
}
