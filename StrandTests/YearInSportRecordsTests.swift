import XCTest
@testable import NOOP_Staging

/// Year in Sport's records page: a row against earlier values, a tie, nothing earlier, and the 2-row gate.
final class YearInSportRecordsTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_780_000_000)

    func testARowMustBeatEveryEarlierValue() {
        let beat = NoopYearRecap.record(.steps, value: 24_000, date: date, before: 21_000)
        XCTAssertEqual(beat?.beatsEarlier, true)
        XCTAssertNil(NoopYearRecap.record(.steps, value: 18_000, date: date, before: 21_000))
        // A tie is not a record.
        XCTAssertNil(NoopYearRecap.record(.night, value: 600, date: date, before: 600))
    }

    func testWithNothingEarlierTheRowIsTheBestOfTheYear() {
        let r = NoopYearRecap.record(.session, value: 7_200, date: date, before: nil)
        XCTAssertEqual(r?.beatsEarlier, false)
        XCTAssertNil(NoopYearRecap.record(.session, value: 0, date: date, before: nil))
    }

    func testThePageNeedsTwoRows() {
        let night = NoopYearRecap.record(.night, value: 640, date: date, before: 600)
        let steps = NoopYearRecap.record(.steps, value: 18_000, date: date, before: 21_000)
        let session = NoopYearRecap.record(.session, value: 7_200, date: date, before: nil)
        XCTAssertNil(NoopYearRecap.records([night, steps]))
        let page = NoopYearRecap.records([night, steps, session])
        XCTAssertEqual(page?.rows.map(\.kind), [.night, .session])
    }
}
