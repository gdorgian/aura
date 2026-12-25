import XCTest
@testable import NOOP_Staging

/// A set imported under a name the catalogue does not know still counts toward its muscles (openGym #1618).
@MainActor
final class ImportedMuscleGuessTests: XCTestCase {
    func testUnknownNamesBorrowTheClosestExercisesMuscles() {
        XCTAssertEqual(NoopFitnessExerciseChoice.guessedMuscles("Seated Machine Chest Press (Hammer Strength)")?.primary, .chest)
        XCTAssertEqual(NoopFitnessExerciseChoice.guessedMuscles("Hamstring curl machine")?.primary, .hamstrings)
        XCTAssertEqual(NoopFitnessExerciseChoice.guessedMuscles("Inner thigh machine")?.primary, .adductors)
        XCTAssertNil(NoopFitnessExerciseChoice.guessedMuscles("Zzzq"))
    }
}
