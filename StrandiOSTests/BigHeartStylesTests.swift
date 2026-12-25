import XCTest
import StrandAnalytics
@testable import NOOP_Staging

/// Pins the numbers the Zones heart card shows.
final class BigHeartStylesTests: XCTestCase {
    func testDurationReadsMinutesThenHours() {
        XCTAssertEqual(NoopBigHeartCard.duration(42), "42 min")
        XCTAssertEqual(NoopBigHeartCard.duration(75), "1 h 15 min")
    }
}
