import XCTest
@testable import NOOP_Staging

final class HealthWritebackSchedulePolicyTests: XCTestCase {
    func testSchedulesOnlyWithAppleHealthOrAFitbitThroughGoogle() {
        XCTAssertTrue(HealthWritebackSchedulePolicy.shouldSchedule(isAuthorized: true, readsGoogle: false))
        XCTAssertTrue(HealthWritebackSchedulePolicy.shouldSchedule(isAuthorized: false, readsGoogle: true),
                      "a Fitbit without Apple Health")
        XCTAssertFalse(HealthWritebackSchedulePolicy.shouldSchedule(isAuthorized: false, readsGoogle: false))
    }

    func testRequestsNextRefreshOneHourAfterScheduling() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(
            HealthWritebackSchedulePolicy.earliestBeginDate(after: now),
            now.addingTimeInterval(3_600)
        )
    }
}
