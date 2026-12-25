import XCTest
@testable import StrandTraining

final class NextLoadTests: XCTestCase {
    private func sets(_ values: [(Double?, Int?)]) -> [LiftLoad] {
        values.map { LiftLoad(weightKg: $0.0, reps: $0.1) }
    }

    private func suggest(_ values: [(Double?, Int?)], low: Int? = 8, high: Int? = 12,
                         configured: ProgressionConfiguration? = nil,
                         effort: NextLoad.Effort?) -> NextLoad.Suggestion? {
        NextLoad.suggest(lastSets: sets(values), repsLow: low, repsHigh: high, configured: configured,
                         incrementKg: 2.5, effort: effort)
    }

    // MARK: Effort

    func testEffortFromEveryWorkingSetsRpe() {
        XCTAssertEqual(NextLoad.effort(setRpe: [7, 6.5, 7], sessionRating: 9), .easy, "set RPE wins over the session")
        XCTAssertEqual(NextLoad.effort(setRpe: [8, 9, 10], sessionRating: nil), .tooHard)
        XCTAssertEqual(NextLoad.effort(setRpe: [7, 8], sessionRating: nil), .onTarget)
    }

    func testEffortFallsBackToTheSessionRatingWhenAnySetIsUnrated() {
        XCTAssertEqual(NextLoad.effort(setRpe: [7, nil], sessionRating: 3), .easy)
        XCTAssertEqual(NextLoad.effort(setRpe: [], sessionRating: 4), .easy)
        XCTAssertEqual(NextLoad.effort(setRpe: [nil], sessionRating: 9), .tooHard)
        XCTAssertEqual(NextLoad.effort(setRpe: [nil], sessionRating: 10), .tooHard)
        XCTAssertNil(NextLoad.effort(setRpe: [nil, nil], sessionRating: nil))
    }

    func testAnUntouchedSessionRatingIsOnTarget() {
        // The finish sheet opens at 6: saving without moving it must not read as easy.
        XCTAssertEqual(NextLoad.effort(setRpe: [], sessionRating: 6), .onTarget)
        XCTAssertEqual(NextLoad.effort(setRpe: [], sessionRating: 5), .onTarget)
        XCTAssertEqual(NextLoad.effort(setRpe: [], sessionRating: 8), .onTarget)
    }

    // MARK: Weighted

    func testEasyInsideTheRangeAddsWeightNow() {
        let next = suggest([(80, 9), (80, 9), (80, 9)], effort: .easy)
        XCTAssertEqual(next?.advice, .addWeight(toKg: 82.5, byKg: 2.5, reps: 8))
        XCTAssertEqual(next?.reason, .feltEasy)
        XCTAssertEqual(next?.lastReps, [9, 9, 9])
    }

    func testOnTargetKeepsTheRepsRule() {
        XCTAssertEqual(suggest([(80, 10), (80, 9), (80, 9)], effort: .onTarget)?.advice, .addRep(weightKg: 80, reps: 10))
        let top = suggest([(80, 12), (80, 12)], effort: .onTarget)
        XCTAssertEqual(top?.advice, .addWeight(toKg: 82.5, byKg: 2.5, reps: 8))
        XCTAssertEqual(top?.reason, .reps)
    }

    func testTooHardHoldsEvenAtTheTopOfTheRange() {
        let inside = suggest([(80, 10), (80, 9)], effort: .tooHard)
        XCTAssertEqual(inside?.advice, .repeatTarget(weightKg: 80, reps: 9))
        XCTAssertEqual(inside?.reason, .feltTooHard)
        XCTAssertEqual(suggest([(80, 12), (80, 12)], effort: .tooHard)?.advice, .repeatTarget(weightKg: 80, reps: 12))
    }

    func testAMissedRepHoldsWhateverTheEffort() {
        for effort: NextLoad.Effort? in [.easy, .onTarget, .tooHard, nil] {
            let next = suggest([(80, 8), (80, 6)], effort: effort)
            XCTAssertEqual(next?.advice, .repeatTarget(weightKg: 80, reps: 8))
            XCTAssertEqual(next?.reason, .reps)
        }
    }

    func testMissingEffortIsTheRepsOnlyRule() {
        XCTAssertEqual(suggest([(80, 12), (80, 12), (80, 12)], effort: nil)?.advice, .addWeight(toKg: 82.5, byKg: 2.5, reps: 8))
        XCTAssertEqual(suggest([(80, 10), (80, 9), (80, 9)], effort: nil)?.advice, .addRep(weightKg: 80, reps: 10))
        // No target: last time's own reps set the range, so a set of five is not a failure.
        XCTAssertEqual(suggest([(100, 5), (100, 5)], low: nil, high: nil, effort: nil)?.advice, .addRep(weightKg: 100, reps: 6))
    }

    func testRampSetsAreNotTheWork() {
        let next = suggest([(40, 10), (60, 5), (80, 8), (80, 8)], low: 8, high: 8, effort: nil)
        XCTAssertEqual(next?.advice, .addWeight(toKg: 82.5, byKg: 2.5, reps: 8))
        XCTAssertEqual(next?.lastReps, [8, 8])
    }

    func testAConfiguredRoutinePolicyStaysInCharge() {
        let linear = ProgressionConfiguration(policy: .linear, weightIncrementKg: 5, repsMin: 5, repsMax: 5)
        XCTAssertEqual(suggest([(100, 5), (100, 5)], low: 5, high: 5, configured: linear, effort: nil)?.advice,
                       .addWeight(toKg: 105, byKg: 5, reps: 5))
        XCTAssertEqual(suggest([(100, 5), (100, 5)], low: 5, high: 5, configured: linear, effort: .easy)?.advice,
                       .addWeight(toKg: 105, byKg: 5, reps: 5))
    }

    func testAFirstTimeSaysNothing() {
        XCTAssertNil(suggest([], effort: .easy))
        XCTAssertNil(suggest([(80, nil), (80, 0)], effort: nil))
    }

    // MARK: Bodyweight

    func testBodyweightMovesByReps() {
        XCTAssertEqual(suggest([(nil, 10), (0, 9)], low: nil, high: nil, effort: nil)?.advice, .addRep(weightKg: nil, reps: 10))
        XCTAssertEqual(suggest([(nil, 10), (nil, 9)], low: nil, high: nil, effort: .easy)?.advice, .addRep(weightKg: nil, reps: 11))
        XCTAssertEqual(suggest([(nil, 10), (nil, 9)], low: nil, high: nil, effort: .tooHard)?.advice, .repeatTarget(weightKg: nil, reps: 9))
        XCTAssertEqual(suggest([(nil, 10), (nil, 6)], low: 8, high: nil, effort: .easy)?.advice, .repeatTarget(weightKg: nil, reps: 8))
    }
}
