import XCTest
@testable import StrandImport

/// FIT dates: a device-relative time or a clock far ahead is not a date to file a workout under.
final class FitDateTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_796_500_000)   // Dec 2026

    func testARealDateReads() {
        let v = UInt64(1_796_400_000 - 631_065_600)
        XCTAssertEqual(FitParser.date(fitSeconds: v, now: now)?.timeIntervalSince1970, 1_796_400_000)
    }

    func testDeviceRelativeTimeIsNotADate() {
        XCTAssertNil(FitParser.date(fitSeconds: 3_600, now: now))
        XCTAssertNil(FitParser.date(fitSeconds: 0x0FFF_FFFF, now: now))
        XCTAssertNotNil(FitParser.date(fitSeconds: 0x1000_0000, now: now), "1998 is a real date")
    }

    func testAClockDaysAheadAndTheSentinelAreRefused() {
        XCTAssertNil(FitParser.date(fitSeconds: UInt64(1_796_500_000 + 5 * 86_400 - 631_065_600), now: now))
        XCTAssertNil(FitParser.date(fitSeconds: 0xFFFF_FFFF, now: now))
    }
}
