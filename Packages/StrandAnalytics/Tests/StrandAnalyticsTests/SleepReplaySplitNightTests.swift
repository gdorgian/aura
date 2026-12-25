import XCTest
import WhoopProtocol
@testable import StrandAnalytics

/// A night split across midnight is grouped before it is given a date (audit 2026-12-19).
final class SleepReplaySplitNightTests: XCTestCase {

    /// 21:50–23:50, a 30-minute break, then 00:20–06:20, and the same 20 minutes later.
    func testASplitNightCountsWholeOnItsWakeDay() {
        for shift in [0, 20] {
            let parts = [SleepReplay.block(-130 + shift, -10 + shift), SleepReplay.block(20 + shift, 380 + shift)]
            let r = AnalyticsEngine.analyzeDay(day: SleepReplay.day, hr: [], profile: UserProfile(), providedSleep: parts)
            XCTAssertEqual(r.daily.totalSleepMin ?? 0, 480, accuracy: 0.5, "shift \(shift)")
            XCTAssertEqual(r.daily.disturbances, 1, "the break stays outside sleep")
        }
    }

    /// The day before reads only to its own midnight, so it sees the evening block alone. Its night stays its own.
    func testTheDayBeforeKeepsItsOwnNight() {
        let ownNight = SleepReplay.block(-1440 + 0, -1440 + 420)
        let r = AnalyticsEngine.analyzeDay(day: "2026-03-14", hr: [], profile: UserProfile(),
                                           providedSleep: [ownNight, SleepReplay.block(-130, -10)])
        XCTAssertEqual(r.daily.totalSleepMin ?? 0, 420, accuracy: 0.5)
    }
}
