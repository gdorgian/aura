import XCTest
@testable import NOOP_Staging
import WhoopStore
import StrandTraining

/// A planned backup exercise: offered until the line's first set is logged, swapped in with the line's
/// sets, reps and rest, swappable back, and never writing its numbers onto the program's exercise.
@MainActor
final class LiftSessionBackupTests: XCTestCase {
    private let t0 = 1_700_000_000

    private func plan() -> [LiftPlanItem] {
        var routine = RoutineExercise(exerciseId: "bench", sets: [.init(targetWeightKg: 60, repsMin: 8),
                                                                  .init(targetWeightKg: 60, repsMin: 8)],
                                      restSeconds: 90, backupExercise: "Dumbbell Bench Press")
        routine.sets[1].restSeconds = 120
        return [LiftPlanItem(exercise: "Bench press", primaryMuscle: .chest, targetSets: 2, restSec: 90,
                             targetRepsLow: 8, targetWeightKg: 60, programItemId: "bench", routinePlan: routine)]
    }

    private func slot(_ e: Int, _ s: Int) -> LiftSlot { LiftSlot(exerciseIndex: e, setIndex: s) }

    func testTheBackupSwapsInWithTheSameSetsAndRepsAndCanSwapBack() throws {
        var engine = LiftSessionEngine(plan: plan(), startTs: t0)
        XCTAssertEqual(engine.backup(forExercise: 0), "Dumbbell Bench Press")
        XCTAssertTrue(engine.swapToBackup(exerciseIndex: 0, primaryMuscle: .chest, secondaryMuscles: [.triceps]))
        XCTAssertEqual(engine.plan[0].exercise, "Dumbbell Bench Press")
        XCTAssertEqual(engine.plan[0].targetSets, 2)
        let item = try XCTUnwrap(engine.planItem(for: slot(0, 2)))
        XCTAssertEqual(item.targetRepsLow, 8)
        XCTAssertEqual(item.restSec, 120)
        XCTAssertNil(item.targetWeightKg, "the bench's weight is not the dumbbells' weight")
        XCTAssertEqual(engine.backup(forExercise: 0), "Bench press", "swapping again goes back")
        engine.undo()
        XCTAssertEqual(engine.plan[0].exercise, "Bench press")
        XCTAssertEqual(engine.planItem(for: slot(0, 1))?.targetWeightKg, 60)
    }

    func testOnceASetIsLoggedTheBackupIsNoLongerOffered() {
        var engine = LiftSessionEngine(plan: plan(), startTs: t0)
        engine.start(slot(0, 1), now: t0 + 5)
        engine.advance(now: t0 + 40)
        XCTAssertNil(engine.backup(forExercise: 0))
        XCTAssertFalse(engine.swapToBackup(exerciseIndex: 0, primaryMuscle: nil, secondaryMuscles: []))
    }

    func testABackupDoneInTheLinesPlaceLeavesTheProgramsNumbersAlone() {
        var swapped = plan()
        swapped[0].exercise = "Dumbbell Bench Press"
        let rows = [LiftProgramItemRow(id: "bench", deviceId: "d", programId: "p", ord: 0, exercise: "Bench press",
                                       targetSets: 2, targetRepsLow: 8, targetRepsHigh: nil, targetRpe: nil,
                                       targetWeightKg: 60, restSec: 90, note: nil)]
        let set = LiftSessionController.FinishedSet(slot: slot(0, 1), weightKg: 30, reps: 10, rpe: nil, isWarmup: false,
                                                    startTs: 100, endTs: 160, restSec: nil)
        XCTAssertEqual(LiftSessionController.applyingHeaviestSets([set], plan: swapped, to: rows), rows)
        swapped[0].targetSets = 3
        XCTAssertTrue(LiftSessionController.setCountChanges(plan: swapped, program: rows).isEmpty)
    }
}
