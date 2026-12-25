import XCTest
@testable import NOOP_Staging

final class BannerHeartRateTests: XCTestCase {
    func testTheAllDayBannerRestsAtNightAndWhenSaving() {
        XCTAssertTrue(BannerHeartRate.streams(.allDay, isWhoop4: true, night: false, saving: false))
        XCTAssertFalse(BannerHeartRate.streams(.allDay, isWhoop4: true, night: true, saving: false))
        XCTAssertFalse(BannerHeartRate.streams(.allDay, isWhoop4: true, night: false, saving: true))
    }

    func testASessionKeepsItsHeartRate() {
        XCTAssertTrue(BannerHeartRate.streams(.session, isWhoop4: true, night: true, saving: true))
    }

    func testNothingIsHeldForNobodyOrForAnotherStrap() {
        XCTAssertFalse(BannerHeartRate.streams(.none, isWhoop4: true, night: false, saving: false))
        XCTAssertFalse(BannerHeartRate.streams(.session, isWhoop4: false, night: false, saving: false))
        XCTAssertFalse(BannerHeartRate.streams(.allDay, isWhoop4: false, night: false, saving: false))
    }
}
