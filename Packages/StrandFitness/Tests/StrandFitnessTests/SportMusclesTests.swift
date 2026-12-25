import XCTest
@testable import StrandFitness

final class SportMusclesTests: XCTestCase {
    func testClimbingPullsRatherThanRuns() throws {
        let share = try XCTUnwrap(SportMuscles.share(forSport: "Bouldering"))
        XCTAssertNotNil(share["forearms"])
        XCTAssertNil(share["quadriceps"])
    }

    func testTennisAndYogaAreNotLegsOnly() throws {
        XCTAssertNotNil(try XCTUnwrap(SportMuscles.share(forSport: "Tennis"))["forearms"])
        XCTAssertNil(try XCTUnwrap(SportMuscles.share(forSport: "Yoga"))["quadriceps"])
    }

    func testASportWithNoHonestAnswerHasNone() {
        XCTAssertNil(SportMuscles.share(forSport: "Darts"))
        XCTAssertEqual(MuscularLoad.cardioMuscleLoad(trimp: 100, sport: "Darts", kind: .other), [:])
    }

    func testARunStillUsesItsKind() {
        XCTAssertEqual(MuscularLoad.cardioMuscleLoad(trimp: 100, sport: "Running", kind: .running),
                       MuscularLoad.cardioMuscleLoad(trimp: 100, kind: .running))
    }

    func testSharesStayOnTheKindsScale() {
        for sport in ["Tennis", "Soccer", "Boxing", "Climbing", "Skiing", "Kayaking", "Yoga", "HIIT", "Dancing"] {
            let total = SportMuscles.share(forSport: sport)?.values.reduce(0, +) ?? 0
            XCTAssertLessThanOrEqual(total, 0.5, sport)
            XCTAssertGreaterThan(total, 0.2, sport)
        }
    }
}
