import XCTest
import WhoopProtocol
@testable import StrandAnalytics

/// One second more unlocked adds at most that second of wake (audit 2026-12-19). The app passes every unlock
/// that ended with a lock (`PhoneUse.lockedUse`).
final class SleepReplayUnlockTests: XCTestCase {

    func testOneSecondMoreUnlockedAddsAtMostThatSecond() {
        let mid = SleepReplay.night().mid
        var last: Int? = nil
        for seconds in 590...610 {
            let wake = SleepReplay.unlockWake(seconds, rise: 0, long: [(start: mid, end: mid + seconds)])
            if let last { XCTAssertLessThanOrEqual(abs(wake - last), 1, "\(seconds) s") }
            last = wake
        }
    }
}
