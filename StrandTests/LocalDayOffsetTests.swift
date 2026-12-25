import XCTest
@testable import NOOP_Staging
import StrandAnalytics

/// Each scored day is cut at its own local midnight, with the UTC offset in force that day (2026-11-13).
final class LocalDayOffsetTests: XCTestCase {

    /// Athens-like zone: +3 h until 2026-10-25 01:00 UTC, +2 h after.
    private static let switchTs = 1_792_890_000
    private static func athens(_ ts: Int) -> Int { ts < switchTs ? 10_800 : 7_200 }

    /// 2026-11-13 00:00 local (+2 h) in unix seconds.
    private static let nowLocalMidnight = 1_794_528_000 - 7_200

    func testASummerDayScoredInWinterStartsAtItsOwnMidnight() {
        let (start, offset) = IntelligenceEngine.localDay(daysBefore: 30, nowLocalMidnight: Self.nowLocalMidnight,
                                                         nowOffset: 7_200, offsetAt: Self.athens)
        XCTAssertEqual(offset, 10_800)
        XCTAssertEqual((start + offset) % 86_400, 0, "the day starts at 00:00 local summer time")
        XCTAssertEqual(AnalyticsEngine.dayString(start, offsetSec: offset), "2026-10-14")
    }

    func testAWinterDayIsUnchanged() {
        let (start, offset) = IntelligenceEngine.localDay(daysBefore: 5, nowLocalMidnight: Self.nowLocalMidnight,
                                                         nowOffset: 7_200, offsetAt: Self.athens)
        XCTAssertEqual(offset, 7_200)
        XCTAssertEqual(start, Self.nowLocalMidnight - 5 * 86_400)
    }

    func testOffsetForADayKeyReadsThatDaysNoon() {
        XCTAssertEqual(IntelligenceEngine.utcOffset(forDayKey: "2026-10-14", offsetAt: Self.athens), 10_800)
        XCTAssertEqual(IntelligenceEngine.utcOffset(forDayKey: "2026-11-12", offsetAt: Self.athens), 7_200)
    }
}
