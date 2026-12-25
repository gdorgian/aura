import XCTest
@testable import StrandAnalytics

/// Pins how the wearer's answers move the line between "ask" and "log it".
final class PersonalStepsLineTests: XCTestCase {
    func testTheDefaultUntilBothSidesHaveEnoughAnswers() {
        XCTAssertEqual(PersonalStepsLine.line(workouts: [80, 90], busy: [30, 35, 40]), PersonalStepsLine.defaultLine)
    }

    func testSeparatedAnswersPutTheLineBetweenThem() {
        XCTAssertEqual(PersonalStepsLine.line(workouts: [70, 80, 90], busy: [30, 40, 50]), 60)
    }

    func testOverlappingAnswersKeepAsking() {
        // Answers that overlap: no line separates them.
        XCTAssertEqual(PersonalStepsLine.line(workouts: [29, 33, 38, 41, 52], busy: [34, 37, 45, 51]),
                       PersonalStepsLine.ceiling)
    }

    func testTheLineStaysWithinItsBounds() {
        XCTAssertEqual(PersonalStepsLine.line(workouts: [200, 210, 220], busy: [100, 110, 120]), PersonalStepsLine.ceiling)
        XCTAssertEqual(PersonalStepsLine.line(workouts: [40, 42, 44], busy: [0, 1, 2]), PersonalStepsLine.floor)
    }

    func testOnlyLightBoutsUnderTheLineAreAsked() {
        var light = ActivityBoutDetector.Bout(startSec: 0, endSec: 1200, avgBpm: 100, peakBpm: 110, trimp: 6,
                                              sport: .activity, reason: "")
        light.light = true
        light.stepsPerMin = 40
        XCTAssertTrue(ActivityBoutDetector.isUnsure(light, stepsLine: 60))
        XCTAssertFalse(ActivityBoutDetector.isUnsure(light, stepsLine: 30))
        var hard = light
        hard.light = false
        XCTAssertFalse(ActivityBoutDetector.isUnsure(hard, stepsLine: 60))
    }
}
