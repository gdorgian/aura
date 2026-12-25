import XCTest
@testable import NOOP_Staging

/// Pins how Get younger hands out its weekly habits.
final class AgesCoachTests: XCTestCase {

    func testWeekOneGivesOneHabit() {
        XCTAssertEqual(AgesCoach.thisWeek("steps", weeksIn: 0, onPace: true).count, 1)
        XCTAssertEqual(AgesCoach.thisWeek("steps", weeksIn: 3.9, onPace: true).count, 1)
    }

    func testANewHabitEveryFourWeeksOnPace() {
        XCTAssertEqual(AgesCoach.unlocked("rhr", weeksIn: 4, onPace: true), 2)
        XCTAssertEqual(AgesCoach.unlocked("rhr", weeksIn: 8, onPace: true), 3)
        XCTAssertEqual(AgesCoach.unlocked("rhr", weeksIn: 40, onPace: true), AgesCoach.habits("rhr").count)
    }

    func testBehindPaceTheNewestHabitWaits() {
        XCTAssertEqual(AgesCoach.unlocked("hrv", weeksIn: 4, onPace: false), 1)
        XCTAssertEqual(AgesCoach.unlocked("hrv", weeksIn: 0, onPace: false), 1)
        XCTAssertNil(AgesCoach.weeksToNext("hrv", weeksIn: 1, onPace: false))
    }

    func testWeeksToTheNextHabit() {
        XCTAssertEqual(AgesCoach.weeksToNext("sleep", weeksIn: 1, onPace: true), 3)
        XCTAssertEqual(AgesCoach.weeksToNext("sleep", weeksIn: 5, onPace: true), 3)
        XCTAssertNil(AgesCoach.weeksToNext("sleep", weeksIn: 12, onPace: true))
    }

    func testEveryFactorTheEngineUsesHasHabitsAndAnExpectation() {
        for key in ["consistency", "sleep", "steps", "vo2max", "rhr", "hrv", "waist", "bodyfat"] {
            XCTAssertFalse(AgesCoach.habits(key).isEmpty, key)
            XCTAssertNotNil(AgesCoach.expect(key), key)
        }
        XCTAssertTrue(AgesCoach.habits("unknown").isEmpty)
        XCTAssertEqual(AgesCoach.unlocked("unknown", weeksIn: 9, onPace: true), 0)
    }
}
