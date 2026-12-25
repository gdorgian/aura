import XCTest
@testable import NOOP_Staging
import StrandTraining

/// A routine's warm-up row keeps its own fixed weight ("empty bar × 10"), and the working set after it never takes
/// that weight as its own.
@MainActor
final class LiftRoutineWarmupTests: XCTestCase {

    override func tearDown() {
        LiftSessionPersistence.clear()
        super.tearDown()
    }

    func testAFixedWarmupWeightStaysOutOfTheWorkingSet() {
        let routine = RoutineExercise(exerciseId: "squat", sets: [
            .init(phase: .warmup, targetWeightKg: 20, repsMin: 10, repsMax: 10),
            .init(repsMin: 5, repsMax: 5)
        ])
        let c = LiftSessionController(buzz: { _ in }, setStrapHandler: { _ in })
        c.start(plan: [LiftPlanItem(exercise: "Squat", targetSets: 2, restSec: 60, routinePlan: routine)],
                programId: nil, programName: nil)
        let warmup = LiftSlot(exerciseIndex: 0, setIndex: 1), work = LiftSlot(exerciseIndex: 0, setIndex: 2)
        XCTAssertTrue(c.isWarmup(warmup), "a routine's warm-up row starts as a warm-up")
        XCTAssertEqual(c.carry(for: warmup), .init(weightKg: 20, reps: 10))
        c.advance()                                              // the warm-up, working
        c.advance()                                              // the warm-up, done
        XCTAssertEqual(c.carry(for: work).weightKg, nil, "the empty bar is not the working weight")
        XCTAssertEqual(c.carry(for: work).reps, 5)
        c.discard()
    }

    func testPlannedDropAndFailureSetsStartMarked() {
        let routine = RoutineExercise(exerciseId: "curl", sets: [
            .init(phase: .warmup, repsMin: 5, repsMax: 5), .init(intensifier: .failure, repsMin: 10, repsMax: 15),
            .init(intensifier: .dropSet, repsMin: 10, repsMax: 15)
        ])
        let c = LiftSessionController(buzz: { _ in }, setStrapHandler: { _ in })
        c.start(plan: [LiftPlanItem(exercise: "Curl", targetSets: 3, restSec: 60, routinePlan: routine)], programId: nil, programName: nil)
        XCTAssertNil(c.kind(of: LiftSlot(exerciseIndex: 0, setIndex: 1)))
        XCTAssertEqual(c.kind(of: LiftSlot(exerciseIndex: 0, setIndex: 2)), .failure)
        XCTAssertEqual(c.kind(of: LiftSlot(exerciseIndex: 0, setIndex: 3)), .drop)
        c.discard()
    }
}
