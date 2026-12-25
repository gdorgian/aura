#if os(iOS)
import XCTest
@testable import NOOP_Staging

/// A 22° halo is an uncommon sight: it needs a near-closed sheet of high ice cloud with almost nothing below it,
/// and never shows in rain, snow or fog.
final class DaySkyHaloTests: XCTestCase {
    private func halo(_ condition: DaySky.Condition = .partly, low: Double = 0.05, mid: Double = 0.05, high: Double = 0.85) -> Bool {
        DaySky.haloWeather(condition: condition, clouds: DaySky.Clouds(low: low, mid: mid, high: high))
    }

    func testAnEvenVeilOverClearAirShowsAHalo() {
        XCTAssertTrue(halo())
        XCTAssertTrue(halo(.clear, low: 0.15, mid: 0.15, high: 0.8))
        XCTAssertTrue(halo(.cloudy, high: 1))
    }

    func testThinnerHighCloudShowsNone() {
        XCTAssertFalse(halo(high: 0.79))
        XCTAssertFalse(halo(high: 0.55))
    }

    func testCloudBelowTheVeilShowsNone() {
        XCTAssertFalse(halo(low: 0.16))
        XCTAssertFalse(halo(mid: 0.16))
        XCTAssertFalse(halo(low: 0.39, mid: 0.39))
    }

    func testRainSnowAndFogShowNone() {
        for c in [DaySky.Condition.fog, .drizzle, .rain, .downpour, .snow, .storm] {
            XCTAssertFalse(halo(c), "\(c)")
        }
    }
}
#endif
