import XCTest
@testable import StrandTraining

final class SkippedExercisesTests: XCTestCase {
    private func item(_ name: String, group: UUID? = nil) -> SkippedExercise {
        .init(exercise: name, plan: .init(exerciseId: name, sets: [.init(repsMin: 10)], supersetId: group))
    }

    private func line(_ name: String, done: Int = 0, swapped: Bool = false, added: Bool = false) -> SkippedExercises.Line {
        .init(exercise: item(name), setsDone: done, swapped: swapped, added: added)
    }

    func testOnlyAPlannedLineWithNoSetIsSkipped() {
        let lines = [line("Bench", done: 3), line("Row", done: 1), line("Face Pull"),
                     line("Leg Press", swapped: true), line("Curl", added: true)]
        XCTAssertEqual(SkippedExercises.skipped(lines, lighter: false).map(\.exercise), ["Face Pull"])
    }

    func testDoneElsewhereInTheWorkoutIsNotSkipped() {
        XCTAssertEqual(SkippedExercises.skipped([line("Bench", done: 3), line("Bench")], lighter: false), [])
    }

    func testALighterWorkoutSkipsNothing() {
        XCTAssertEqual(SkippedExercises.skipped([line("Face Pull")], lighter: true), [])
    }

    func testOfferLeavesOutWhatIsPlannedAndStandsAlone() {
        let record = SkippedExercises.Record(day: 100, exercises: [item("Face Pull", group: UUID()), item("Squat")])
        let offer = SkippedExercises.offer(record, planned: ["Squat"], today: 102)
        XCTAssertEqual(offer.map(\.exercise), ["Face Pull"])
        XCTAssertNil(offer[0].plan.supersetId)
        XCTAssertEqual(offer[0].plan.sets.first?.repsMin, 10)
    }

    func testOfferEndsAfterTwoWeeksAndHoldsThree() {
        let record = SkippedExercises.Record(day: 100, exercises: ["A", "B", "C", "D"].map { item($0) })
        XCTAssertEqual(SkippedExercises.offer(record, planned: [], today: 114).count, 3)
        XCTAssertEqual(SkippedExercises.offer(record, planned: [], today: 115), [])
        XCTAssertEqual(SkippedExercises.offer(nil, planned: [], today: 100), [])
    }
}
