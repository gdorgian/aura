import XCTest
@testable import StrandAnalytics
import WhoopProtocol

/// The heart-rate-only gate counts motion in the night the day owns (noon to noon), not in the 54 h read window,
/// so a night after a stalled offload stages from heart rate (DX c87dc8d03, ryanbr/noop#2890).
final class NightMotionRowsTests: XCTestCase {
    private let dayStart = 1_763_337_600

    private func grav(_ offsets: [Int]) -> [GravitySample] {
        offsets.map { GravitySample(ts: dayStart + $0, x: 0, y: 0, z: 1) }
    }

    func testMotionFromBeforeTheNightDoesNotCount() {
        XCTAssertEqual(SleepStager.nightMotionRows(grav([-30 * 3_600, -26 * 3_600, -20 * 3_600, -13 * 3_600]), dayStart: dayStart), 0)
    }

    func testMotionInTheNightCounts() {
        XCTAssertEqual(SleepStager.nightMotionRows(grav([-2 * 3_600, -3_600, 0, 3_600, 3 * 3_600, 6 * 3_600]), dayStart: dayStart), 6)
    }

    func testTheSpanIsNoonToNoon() {
        XCTAssertEqual(SleepStager.nightMotionRows(grav([-12 * 3_600, 12 * 3_600]), dayStart: dayStart), 2)
        XCTAssertEqual(SleepStager.nightMotionRows(grav([-12 * 3_600 - 1, 12 * 3_600 + 1]), dayStart: dayStart), 0)
    }

    func testNoMotionAtAllIsZero() {
        XCTAssertEqual(SleepStager.nightMotionRows([], dayStart: dayStart), 0)
    }

    func testTheRowsNeedNotBeSorted() {
        XCTAssertEqual(SleepStager.nightMotionRows(grav([6 * 3_600, -30 * 3_600, 0, -2 * 3_600, 20 * 3_600]), dayStart: dayStart), 3)
    }
}
