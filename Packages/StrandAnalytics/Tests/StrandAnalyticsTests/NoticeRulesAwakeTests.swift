import XCTest
@testable import StrandAnalytics

final class NoticeRulesAwakeTests: XCTestCase {
    private let usual = 8 * 60

    func testAsleepAfterAnEarlySplitDoesNotSend() {
        // A first stretch scored at 05:30, still in bed at 06:22 with no steps.
        XCTAssertFalse(NoticeRules.isAwake(minutesSinceNightEnded: 52, stepsToday: 0, minuteOfDay: 6 * 60 + 22, usualWakeMinute: usual))
    }

    func testUpEarlierThanUsualStillSends() {
        XCTAssertTrue(NoticeRules.isAwake(minutesSinceNightEnded: 50, stepsToday: 400, minuteOfDay: 6 * 60, usualWakeMinute: usual))
    }

    func testAQuietMorningAtTheUsualTimeSends() {
        XCTAssertTrue(NoticeRules.isAwake(minutesSinceNightEnded: 60, stepsToday: 0, minuteOfDay: 9 * 60, usualWakeMinute: usual))
    }

    func testAMissingCheckHasNoVote() {
        XCTAssertFalse(NoticeRules.isAwake(minutesSinceNightEnded: 60, stepsToday: 0, minuteOfDay: 9 * 60, usualWakeMinute: nil),
                       "one of two is not 60%")
        XCTAssertTrue(NoticeRules.isAwake(minutesSinceNightEnded: 60, stepsToday: 300, minuteOfDay: 9 * 60, usualWakeMinute: nil))
        XCTAssertFalse(NoticeRules.isAwake(minutesSinceNightEnded: nil, stepsToday: nil, minuteOfDay: 9 * 60, usualWakeMinute: nil))
    }
}
