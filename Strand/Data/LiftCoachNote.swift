import Foundation
import StrandTraining
import WhoopStore

/// What to aim for on an exercise, read from its last session through the training package's rule
/// (`NextLoad`): the routine's progression setting, or reps alone, adjusted by how hard that session felt.
/// Advice, never an instruction: the numbers the lifter types are what is saved.
///
/// Only working sets count. With nothing to read there is no note, which is the honest answer for a
/// first time.
struct LiftCoachNote: Equatable {
    typealias Advice = NextLoad.Advice

    let advice: Advice
    let reason: NextLoad.Reason
    /// The reps of last time's sets, in order, for "8, 8, 7 last time".
    let lastReps: [Int]

    /// - Parameter bodyweight: whether an exercise logged without weight gets a note. The live sheet's
    ///   line names a weight, so it asks for weighted ones only.
    static func make(lastSession: [Int: LiftSetCarry], item: LiftPlanItem, incrementKg: Double,
                     effort: NextLoad.Effort? = nil, bodyweight: Bool = false) -> LiftCoachNote? {
        let sets = lastSession.sorted { $0.key < $1.key }.map { LiftLoad(weightKg: $0.value.weightKg, reps: $0.value.reps) }
        let configured = item.routinePlan?.progression.flatMap { $0.policy == .off ? nil : $0 }
        guard let next = NextLoad.suggest(lastSets: sets, repsLow: item.targetRepsLow, repsHigh: item.targetRepsHigh,
                                          configured: configured, incrementKg: incrementKg, effort: effort) else { return nil }
        if !bodyweight {
            switch next.advice {
            case .addRep(.none, _), .repeatTarget(.none, _): return nil
            default: break
            }
        }
        return LiftCoachNote(advice: next.advice, reason: next.reason, lastReps: next.lastReps)
    }

    /// How hard one exercise's session felt: its working sets' RPE, else the session's own rating.
    static func effort(sets: [LiftSetRow], sessionRpe: Double?) -> NextLoad.Effort? {
        NextLoad.effort(setRpe: sets.filter { !$0.isWarmup }.map(\.rpe), sessionRating: sessionRpe)
    }
}
