import XCTest
@testable import NOOP_Staging

/// OpenGym's exercise ids land on Aura's own catalogue (13 Nov 2026).
final class OpenGymImportTests: XCTestCase {
    /// OpenGym names 0027 "barbell bent over row", 0293 "dumbbell bent over row" and 0861 "cable seated row"
    /// in its catalogue; the same ExerciseDB numbers must be the same exercises in Aura's.
    func testExerciseDBNumbersAreTheSameExercisesInAurasCatalogue() throws {
        let barbell = try XCTUnwrap(NoopLiftFlowModel.catalogueName(exerciseDBId: "0027")).lowercased()
        XCTAssertTrue(barbell.contains("barbell") && barbell.contains("row"), barbell)
        let dumbbell = try XCTUnwrap(NoopLiftFlowModel.catalogueName(exerciseDBId: "0293")).lowercased()
        XCTAssertTrue(dumbbell.contains("dumbbell") && dumbbell.contains("row"), dumbbell)
        let cable = try XCTUnwrap(NoopLiftFlowModel.catalogueName(exerciseDBId: "0861")).lowercased()
        XCTAssertTrue(cable.contains("cable") && cable.contains("row"), cable)
        XCTAssertNil(NoopLiftFlowModel.catalogueName(exerciseDBId: nil))
        XCTAssertNil(NoopLiftFlowModel.catalogueName(exerciseDBId: "not-a-number"))
    }
}
