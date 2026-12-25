import XCTest
import WhoopStore
@testable import NOOP_Staging

/// What Aura offers as the reason a weigh-in jumped.
final class NoopWaterHintsTests: XCTestCase {
    private let day = "2026-03-10"

    private func reasons(sodium: [String: Double] = [:], logs: [(day: String, item: String)] = [],
                         starts: [String] = []) -> Set<BodyMeasurementRow.WaterReason> {
        Set(NoopWaterHints.hints(day: day, sodiumByDay: sodium, logs: logs, periodStarts: starts).map(\.reason))
    }

    func testASaltyDayBeforeIsOffered() {
        XCTAssertEqual(reasons(sodium: ["2026-03-09": 4_600]), [.salty])
        XCTAssertEqual(reasons(sodium: ["2026-03-09": 2_400]), [], "an ordinary day is not salty")
    }

    func testOnlyTheFirstWeeksOfCreatineCount() {
        XCTAssertEqual(reasons(logs: [("2026-03-01", "creatine"), ("2026-03-09", "creatine")]), [.creatine])
        XCTAssertEqual(reasons(logs: [("2026-01-01", "creatine"), ("2026-03-09", "creatine")]), [],
                       "a daily user's weight has already settled")
        XCTAssertEqual(reasons(logs: [("2026-03-01", "creatine")]), [], "stopped a week ago")
    }

    func testAPeriodStartingOrDueIsOffered() {
        XCTAssertEqual(reasons(starts: ["2026-03-08"]), [.period])
        XCTAssertEqual(reasons(starts: ["2026-01-14", "2026-02-11"]), [.period], "due on 11 March, one day away")
        XCTAssertEqual(reasons(starts: ["2026-02-20"]), [], "mid-cycle")
    }

    func testTravellingIsOffered() {
        XCTAssertEqual(reasons(logs: [("2026-03-08", "travelling")]), [.travel])
        XCTAssertEqual(reasons(logs: [("2026-02-20", "travelling")]), [])
    }

    func testANormalDayOffersNothing() {
        XCTAssertTrue(NoopWaterHints.hints(day: day, sodiumByDay: [:], logs: [], periodStarts: []).isEmpty)
    }
}
