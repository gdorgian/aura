#if os(iOS)
import XCTest
@testable import NOOP_Staging

final class NoopChartAxisTests: XCTestCase {
    /// The load chart's four ranges. The last bucket (today's) is always named, and the label before it stands no
    /// closer than any other pair: the last one hangs inward, so a shorter gap there made the two dates touch.
    func testTheLastBucketIsNamedWithRoomBeforeIt() {
        XCTAssertEqual(NoopChartAxis.buckets(7, count: 4), [0, 2, 4, 6])
        XCTAssertEqual(NoopChartAxis.buckets(30, count: 4), [0, 9, 19, 29])
        XCTAssertEqual(NoopChartAxis.buckets(13, count: 4), [0, 4, 8, 12])
        XCTAssertEqual(NoopChartAxis.buckets(12, count: 4), [0, 3, 7, 11])
        for n in 2...30 {
            for count in 2...20 {
                let shown = NoopChartAxis.buckets(n, count: count)
                let gaps = zip(shown, shown.dropFirst()).map { $1 - $0 }
                XCTAssertEqual(shown.last, n - 1, "\(n) buckets, \(count) labels")
                XCTAssertEqual(gaps.last, gaps.max(), "\(n) buckets, \(count) labels")
                XCTAssertGreaterThan(gaps.min() ?? 0, 0, "\(n) buckets, \(count) labels: no bucket twice")
            }
        }
    }

    func testFewBuckets() {
        XCTAssertEqual(NoopChartAxis.buckets(0, count: 4), [])
        XCTAssertEqual(NoopChartAxis.buckets(1, count: 4), [0])
        XCTAssertEqual(NoopChartAxis.buckets(3, count: 4), [0, 1, 2])
    }

    /// The scale starts at zero, holds every value, and both its ends carry a label.
    func testAmountsEndOnRoundValues() {
        XCTAssertEqual(NoopChartAxis.amounts([]), 0...1)
        XCTAssertEqual(NoopChartAxis.amounts([0, 0]), 0...1)
        for top in [0.7, 3, 11, 42, 99, 260, 7340] {
            let domain = NoopChartAxis.amounts([top / 3, top])
            let labels = NoopChartAxis.yValues(domain, count: 3)
            XCTAssertEqual(domain.lowerBound, 0)
            XCTAssertGreaterThanOrEqual(domain.upperBound, top)
            XCTAssertLessThan(domain.upperBound, top * 2.1)
            XCTAssertGreaterThanOrEqual(labels.count, 2, "\(top)")
        }
    }

    // MARK: Gaps

    private func at(_ minutes: [Double]) -> [Date] { minutes.map { Date(timeIntervalSinceReferenceDate: $0 * 60) } }

    func testAFingerOverAHoleInTheNightReadsNoData() {
        let night = at([0, 5, 10, 15, 20, 140, 145, 150])
        let limit = NoopChartGaps.threshold(night, minimum: 1200)
        func over(_ minute: Double) -> Bool {
            NoopChartGaps.inGap(at([minute])[0], among: night, limit: limit, reach: 6 * 60)
        }
        XCTAssertTrue(over(80))
        XCTAssertTrue(over(27))
        XCTAssertFalse(over(12), "between two readings five minutes apart")
        XCTAssertFalse(over(20), "on a reading")
        XCTAssertFalse(over(25), "a fingertip from the last reading before the hole")
        XCTAssertFalse(over(135), "a fingertip from the first reading after it")
        XCTAssertFalse(over(-30), "before the first reading")
        XCTAssertFalse(over(200), "after the last reading")
    }

    func testOneMissedDayIsNoGapInADailyLine() {
        let day = 24.0 * 60
        let days = at([0, 1, 2, 4, 5, 6, 14].map { $0 * day })
        let limit = NoopChartGaps.threshold(days)
        XCTAssertFalse(NoopChartGaps.inGap(at([3 * day])[0], among: days, limit: limit, reach: 0))
        XCTAssertTrue(NoopChartGaps.inGap(at([10 * day])[0], among: days, limit: limit, reach: 0))
        XCTAssertFalse(NoopChartGaps.inGap(at([10 * day])[0], among: [], limit: limit, reach: 0))
    }
}
#endif
