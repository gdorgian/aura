import XCTest
@testable import StrandAnalytics

final class NightHeartSettleTests: XCTestCase {
    private let asleep = 1_765_000_000.0

    /// One reading every 90 s, like the Sleep page's thinned heart line.
    private func line(hours: Double, _ bpm: (Double) -> Double) -> [(time: Double, bpm: Double)] {
        stride(from: 0.0, to: hours * 3600, by: 90).map { (time: asleep + $0, bpm: bpm($0 / 60)) }
    }

    func testAFlatNightSettlesInTheFirstQuarterHourWhereverItsLowFalls() {
        // Within a beat of 55 all night, the lowest minutes near the end.
        let heart = line(hours: 7) { min in min > 400 && min < 410 ? 54 : 55 + (Int(min) % 2 == 0 ? 0.5 : 0) }
        XCTAssertEqual(NightHeartSettle.minutes(heart: heart, asleep: asleep, woke: asleep + 7 * 3600), 15)
    }

    func testAPulseThatFallsAllNightSettlesLate() {
        // 70 falling to 55 over the night: within 3 bpm of the low only in the last hours.
        let heart = line(hours: 8) { 70 - 15 * $0 / 480 }
        let m = NightHeartSettle.minutes(heart: heart, asleep: asleep, woke: asleep + 8 * 3600)
        XCTAssertNotNil(m)
        XCTAssertGreaterThan(m!, 360)
    }

    func testAQuickDropSettlesWhenItReachesTheLow() {
        // 72 for the first 40 minutes, then 52.
        let heart = line(hours: 7) { $0 < 40 ? 72 : 52 }
        XCTAssertEqual(NightHeartSettle.minutes(heart: heart, asleep: asleep, woke: asleep + 7 * 3600), 45)
    }

    func testNoReadingsOrAVeryShortNightTellNothing() {
        XCTAssertNil(NightHeartSettle.minutes(heart: [], asleep: asleep, woke: asleep + 7 * 3600))
        XCTAssertNil(NightHeartSettle.minutes(heart: line(hours: 0.2) { _ in 60 }, asleep: asleep, woke: asleep + 600))
    }
}
