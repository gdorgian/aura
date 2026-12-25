import XCTest
@testable import StrandTraining

final class SkillLadderTests: XCTestCase {
    func testEveryStepIsInTheLibraryOnce() {
        for (ladder, order) in zip(SkillLadder.all, SkillLadder.order) {
            XCTAssertEqual(ladder.steps.map(\.id), order.steps, ladder.id)
            XCTAssertEqual(Set(order.steps).count, order.steps.count, ladder.id)
            XCTAssertGreaterThanOrEqual(ladder.steps.count, 4, ladder.id)
        }
        XCTAssertEqual(Set(SkillLadder.all.map(\.id)).count, SkillLadder.all.count)
    }

    func testAnExerciseFindsItsLaddersByName() {
        XCTAssertEqual(SkillLadder.containing("Pull-up").map(\.id), ["pull-up", "muscle-up"])
        XCTAssertEqual(SkillLadder.containing("Hangboard Max Hang").first?.index(of: "Hangboard Max Hang"), 2)
        XCTAssertTrue(SkillLadder.containing("Leg Press").isEmpty)
    }

    func testClimbingExercisesHaveStepsAndNoBorrowedPicture() {
        let climbing = AuraExerciseCatalog.exercises.filter { !$0.instructions.isEmpty }
        XCTAssertEqual(climbing.count, 22)
        XCTAssertTrue(climbing.allSatisfy { $0.sourceId.flatMap { AuraExerciseCatalog.mediaNumbers[$0] } == nil })
        XCTAssertTrue(TrainingEquipmentCatalog.isKnown("Fingerboard"))
        XCTAssertFalse(TrainingEquipmentCatalog.carriesExternalLoad(["hangboard", "climbing-wall"]))
    }
}
