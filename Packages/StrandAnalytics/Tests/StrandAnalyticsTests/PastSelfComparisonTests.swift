import XCTest
@testable import StrandAnalytics

final class PastSelfComparisonTests: XCTestCase {
    private let pulse = PastSelfComparison.Metric(id: "rhr", higherIsBetter: false, steadyWithin: 1, fullScale: 10)
    private let weight = PastSelfComparison.Metric(id: "weight", higherIsBetter: nil, steadyWithin: 0.5, fullScale: 5, minDays: 1)

    private func days(_ month: String, _ value: Double, device: String = "a", count: Int = 10) -> [PastSelfComparison.Sample] {
        (1...count).map { PastSelfComparison.Sample(day: String(format: "\(month)-%02d", $0 + 10), value: value, device: device) }
    }

    private func compare(_ metric: PastSelfComparison.Metric, _ samples: [PastSelfComparison.Sample]) -> PastSelfComparison.Result {
        PastSelfComparison.compare([(metric, samples)], anchorDay: "2026-10-31", monthsBack: 12)
    }

    func testLowerPulseOnOneDeviceIsBetter() {
        let result = compare(pulse, days("2025-10", 66) + days("2026-10", 62))
        XCTAssertEqual(result.rows.first?.call, .better)
        XCTAssertEqual(result.rows.first?.change, -4)
        XCTAssertEqual(result.headline, .better)
    }

    func testAChangeAcrossTwoDevicesIsNeverCalled() {
        let result = compare(pulse, days("2025-10", 66, device: "mi") + days("2026-10", 62, device: "google"))
        XCTAssertEqual(result.rows.first?.call, .differentDevices)
        XCTAssertEqual(result.headline, .roughGuide)
    }

    func testADeviceThatSawBothPeriodsWinsOverTheNewerOne() {
        let samples = days("2025-10", 66, device: "phone") + days("2026-10", 62, device: "phone") + days("2026-10", 90, device: "band")
        let row = compare(pulse, samples).rows.first
        XCTAssertEqual(row?.now, 62)
        XCTAssertEqual(row?.call, .better)
    }

    func testASmallChangeIsSteady() {
        XCTAssertEqual(compare(pulse, days("2025-10", 62) + days("2026-10", 62.5)).rows.first?.call, .steady)
    }

    func testTooFewDaysInEitherPeriodLeavesTheMetricOut() {
        XCTAssertTrue(compare(pulse, days("2025-10", 62, count: 6) + days("2026-10", 62)).rows.isEmpty)
        XCTAssertEqual(compare(pulse, days("2025-10", 62, count: 6) + days("2026-10", 62)).headline, .nothingYet)
    }

    func testPartialDaysAreNotAveragedIn() {
        let sleep = PastSelfComparison.Metric(id: "asleep", higherIsBetter: true, steadyWithin: 9, fullScale: 90, leastReading: 180)
        let result = compare(sleep, days("2025-10", 60, count: 5) + days("2025-10", 420) + days("2026-10", 430))
        XCTAssertEqual(result.rows.first?.then, 420)
    }

    func testNeutralMetricChangesWithoutAVerdict() {
        let result = compare(weight, days("2025-10", 82) + days("2026-10", 80))
        XCTAssertEqual(result.rows.first?.call, .changed)
        XCTAssertEqual(result.headline, .same)
    }

    func testTheMarkerStopsAtTheEndOfItsTrack() {
        XCTAssertEqual(compare(pulse, days("2025-10", 80) + days("2026-10", 50)).rows.first?.travel, -1)
    }

    func testDaysOutsideTheFourWeeksDoNotCount() {
        let old = (1...10).map { PastSelfComparison.Sample(day: String(format: "2025-07-%02d", $0), value: 90, device: "a") }
        XCTAssertTrue(compare(pulse, old + days("2026-10", 62)).rows.isEmpty)
    }
}
