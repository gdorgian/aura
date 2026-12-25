import XCTest
import StrandAnalytics
import WhoopStore
@testable import NOOP_Staging

final class FitnessTestLogTests: XCTestCase {
    func testResultsComeBackOldestFirstByTest() {
        let day = "2026-12-24"
        let rows = [
            FitnessTestLog.row(.grip, value: 48.5, day: day, at: Date(timeIntervalSince1970: 200), id: "b"),
            FitnessTestLog.row(.grip, value: 45, day: day, at: Date(timeIntervalSince1970: 100), id: "a"),
            FitnessTestLog.row(.chairStand, value: 9.2, day: day, at: Date(timeIntervalSince1970: 150), id: "c"),
        ]
        let results = FitnessTestLog.results(rows)
        XCTAssertEqual(results[.grip]?.map(\.id), ["a", "b"])
        XCTAssertEqual(results[.chairStand]?.map(\.value), [9.2])
        XCTAssertNil(results[.balance])
    }

    func testRowsThatAreNotATestResultAreLeftOut() {
        var unknown = FitnessTestLog.row(.grip, value: 40, day: "2026-12-24", at: Date(timeIntervalSince1970: 1))
        unknown.item = "fitnesstest.jump"
        let tooLong = FitnessTestLog.row(.balance, value: 90, day: "2026-12-24", at: Date(timeIntervalSince1970: 1))
        XCTAssertTrue(FitnessTestLog.results([unknown, tooLong]).isEmpty)
    }

    func testResultsStayOutOfTheDayLog() {
        XCTAssertNotEqual(FitnessTestLog.deviceId, LogBook.deviceId)
    }
}
