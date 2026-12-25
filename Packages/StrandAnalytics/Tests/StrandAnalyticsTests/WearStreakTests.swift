import XCTest
@testable import StrandAnalytics
import WhoopProtocol

final class WearStreakTests: XCTestCase {
    private let now = 1_000_000

    func testOnSinceTheLastTakeOff() {
        let events = [(ts: now - 200_000, kind: "WRIST_OFF"), (ts: now - 190_000, kind: "WRIST_ON"),
                      (ts: now - 100_000, kind: "WRIST_OFF"), (ts: now - 90_000, kind: "WRIST_ON")]
        XCTAssertEqual(WearStreak.reading(events: events, hr: [], readFrom: now - 2_592_000, now: now),
                       .wornSince(now - 90_000))
    }

    /// A loose strap or a quick adjust (under a minute off) does not end the streak.
    func testAShortOffKeepsTheStreak() {
        let events = [(ts: now - 100_000, kind: "WRIST_OFF"), (ts: now - 90_000, kind: "WRIST_ON"),
                      (ts: now - 5_000, kind: "WRIST_OFF"), (ts: now - 4_950, kind: "WRIST_ON")]
        XCTAssertEqual(WearStreak.reading(events: events, hr: [], readFrom: 0, now: now), .wornSince(now - 90_000))
    }

    /// A shower: twenty minutes off does not end the streak.
    func testATwentyMinuteOffKeepsTheStreak() {
        let events = [(ts: now - 100_000, kind: "WRIST_OFF"), (ts: now - 90_000, kind: "WRIST_ON"),
                      (ts: now - 5_000, kind: "WRIST_OFF"), (ts: now - 5_000 + 20 * 60, kind: "WRIST_ON")]
        XCTAssertEqual(WearStreak.reading(events: events, hr: [], readFrom: 0, now: now), .wornSince(now - 90_000))
    }

    /// Three hours off does end it: the streak starts again when the strap goes back on.
    func testAThreeHourOffEndsTheStreak() {
        let back = now - 5_000 + 3 * 3_600
        let events = [(ts: now - 100_000, kind: "WRIST_OFF"), (ts: now - 90_000, kind: "WRIST_ON"),
                      (ts: now - 5_000, kind: "WRIST_OFF"), (ts: back, kind: "WRIST_ON")]
        XCTAssertEqual(WearStreak.reading(events: events, hr: [], readFrom: 0, now: now + 3 * 3_600), .wornSince(back))
    }

    /// Back on after a short take-off whose heart rate has not synced yet: still on since the last long one.
    func testARecentOpenOffKeepsTheStreak() {
        let events = [(ts: now - 100_000, kind: "WRIST_OFF"), (ts: now - 90_000, kind: "WRIST_ON"),
                      (ts: now - 600, kind: "WRIST_OFF")]
        XCTAssertEqual(WearStreak.reading(events: events, hr: [], readFrom: 0, now: now), .wornSince(now - 90_000))
    }

    func testAnOpenOffIsOffNow() {
        let events = [(ts: now - 7_200, kind: "WRIST_OFF")]
        XCTAssertEqual(WearStreak.reading(events: events, hr: [], readFrom: 0, now: now), .offNow)
    }

    /// An OFF the strap never closed ends at the first five minutes of steady heart rate after it.
    func testAnUnclosedOffEndsAtSustainedHeartRate() {
        let back = now - 3_000
        let hr = (0..<400).map { HRSample(ts: back + $0, bpm: 62) }
        let events = [(ts: now - 10_000, kind: "WRIST_OFF")]
        XCTAssertEqual(WearStreak.reading(events: events, hr: hr, readFrom: 0, now: now), .wornSince(back))
    }

    func testNoTakeOffReportsTheReadStart() {
        XCTAssertEqual(WearStreak.reading(events: [(ts: now - 50, kind: "CHARGING_ON")], hr: [],
                                          readFrom: now - 2_592_000, now: now),
                       .noTakeOffSince(now - 2_592_000))
    }

    func testLabel() {
        XCTAssertEqual(WearStreak.label(seconds: 29 * 3_600 + 20 * 60), "1d 5h")
        XCTAssertEqual(WearStreak.label(seconds: 5 * 86_400 + 2 * 3_600), "5d 2h")
        XCTAssertEqual(WearStreak.label(seconds: 23 * 3_600 + 2 * 60 + 30), "23h 2m")
        XCTAssertEqual(WearStreak.label(seconds: 42 * 60), "42m")
        XCTAssertEqual(WearStreak.label(seconds: 10), "1m")
    }
}
