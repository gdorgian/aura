import XCTest
@testable import StrandAnalytics

final class RacePredictionsTests: XCTestCase {
    private let now = 1_762_300_000
    private func days(_ d: Int) -> Int { now - d * 86_400 }

    func testRiegelFromAFiveK() throws {
        // 20:00 for 5 km: 10K = 1200 × 2^1.06 = 2501.7 s.
        let p = RacePredictions.predict([.init(meters: 5_000, seconds: 1_200, ts: days(3))], asOf: now)
        XCTAssertEqual(try XCTUnwrap(p[0].seconds), 1_200, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(p[1].seconds), 2_501.7, accuracy: 0.5)
        XCTAssertNotNil(p[2].seconds)                       // 5 km ≥ 21.1 / 8
        XCTAssertNil(p[3].seconds)                          // marathon needs 5.27 km
        XCTAssertEqual(p[3].neededMeters, 5_274.375, accuracy: 0.01)
    }

    func testTheFastestPredictionWinsAndShortEffortsDoNotStretchFar() throws {
        let efforts = [RacePredictions.Effort(meters: 1_000, seconds: 200, ts: days(5)),   // very fast km
                       RacePredictions.Effort(meters: 10_000, seconds: 2_700, ts: days(10))]
        let p = RacePredictions.predict(efforts, asOf: now)
        // The 1 km may predict the 5K (1 km ≥ 625 m) but not the 10K (needs 1.25 km).
        XCTAssertEqual(try XCTUnwrap(p[0].seconds), 200 * pow(5, 1.06), accuracy: 0.01)
        XCTAssertEqual(p[1].from?.meters, 10_000)
    }

    func testOnlyTheLast90DaysCount() {
        let p = RacePredictions.predict([.init(meters: 5_000, seconds: 1_200, ts: days(91))], asOf: now)
        XCTAssertTrue(p.allSatisfy { $0.seconds == nil })
    }

    func testTrendAgainstAMonthAgo() throws {
        let efforts = [RacePredictions.Effort(meters: 5_000, seconds: 1_260, ts: days(40)),
                       RacePredictions.Effort(meters: 5_000, seconds: 1_200, ts: days(2))]
        let t = RacePredictions.trend(efforts, asOf: now)
        XCTAssertEqual(try XCTUnwrap(t[RacePredictions.races[0]]), -60, accuracy: 0.01)
        XCTAssertNil(t[RacePredictions.races[3]])
    }
}
