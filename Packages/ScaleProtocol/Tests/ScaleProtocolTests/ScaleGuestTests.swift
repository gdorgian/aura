import XCTest
@testable import ScaleProtocol

final class ScaleGuestTests: XCTestCase {
    private typealias Earlier = ScaleGuest.Earlier

    func testTheWearersOwnDayToDayWeightPasses() {
        for kg in [78.0, 79.4, 81.9] {
            XCTAssertEqual(ScaleGuest.check(weightKg: kg, earlier: Earlier(weightKg: 80)), .wearer)
        }
    }

    func testANewbornInTheArmsIsAskedAbout() {
        XCTAssertEqual(ScaleGuest.check(weightKg: 83.4, earlier: Earlier(weightKg: 80)), .ask(.weight))
    }

    func testAChildOrABagAloneNeverCounts() {
        XCTAssertEqual(ScaleGuest.check(weightKg: 8.2, earlier: Earlier(weightKg: 80)), .tooLight)
        XCTAssertEqual(ScaleGuest.check(weightKg: 8.2, earlier: nil), .tooLight)
    }

    func testAVisitorIsAskedAbout() {
        XCTAssertEqual(ScaleGuest.check(weightKg: 64, earlier: Earlier(weightKg: 80)), .ask(.weight))
        XCTAssertEqual(ScaleGuest.check(weightKg: 80.5, ohm: 640, earlier: Earlier(weightKg: 80, ohm: 450)),
                       .ask(.resistance))
        XCTAssertEqual(ScaleGuest.check(weightKg: 80.5, ohm: 487, earlier: Earlier(weightKg: 80, ohm: 439)), .wearer)
    }

    func testTheFirstWeighInIsAskedAbout() {
        XCTAssertEqual(ScaleGuest.check(weightKg: 80, earlier: nil), .ask(.first))
        XCTAssertEqual(ScaleGuest.check(weightKg: 80, earlier: Earlier(weightKg: 0)), .ask(.first))
    }

    func testTheLimitIsTheSameHoweverOldTheLastWeighInIs() {
        XCTAssertEqual(ScaleGuest.limitKg, 2.5)
        XCTAssertEqual(ScaleGuest.check(weightKg: 82.5, earlier: Earlier(weightKg: 80)), .wearer)
        XCTAssertEqual(ScaleGuest.check(weightKg: 82.6, earlier: Earlier(weightKg: 80)), .ask(.weight))
    }
}
