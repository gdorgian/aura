#if os(iOS)
import XCTest
@testable import NOOP_Staging

/// The sounding backup notification honours "Phone rings: Off" when a strap or Fitbit buzzes.
final class SmartAlarmBackupTests: XCTestCase {
    func testPhoneOffWithABuzzSchedulesNoBackup() {
        XCTAssertFalse(AppModel.schedulesBackup(alarmAuthorized: false, phoneRings: false, buzzes: true))
    }

    func testPhoneOffWithNothingToBuzzKeepsTheBackup() {
        XCTAssertTrue(AppModel.schedulesBackup(alarmAuthorized: false, phoneRings: false, buzzes: false))
    }

    func testPhoneOnIsUnchanged() {
        XCTAssertTrue(AppModel.schedulesBackup(alarmAuthorized: false, phoneRings: true, buzzes: true))
        XCTAssertTrue(AppModel.schedulesBackup(alarmAuthorized: false, phoneRings: true, buzzes: false))
        XCTAssertFalse(AppModel.schedulesBackup(alarmAuthorized: true, phoneRings: true, buzzes: true), "a system alarm rings")
    }

    /// The "just woke you" notice needs no master switch; it only gives way to the backup for the same wake.
    func testTheWakeNoticePostsUnlessTheBackupSaysIt() {
        XCTAssertTrue(AppModel.postsWakeNotice(alarmAuthorized: true, phoneRings: true))
        XCTAssertTrue(AppModel.postsWakeNotice(alarmAuthorized: true, phoneRings: false))
        XCTAssertTrue(AppModel.postsWakeNotice(alarmAuthorized: false, phoneRings: false))
        XCTAssertFalse(AppModel.postsWakeNotice(alarmAuthorized: false, phoneRings: true))
    }

    /// B08: the backup rings once, at the resolved wake (a 05:45 one-off), never daily at the main alarm's time.
    func testTheBackupRingsOnceAtTheResolvedWake() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Athens")!
        let oneOff = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 5, minute: 45)))
        let trigger = AppModel.smartAlarmBackupTrigger(at: oneOff, calendar: cal)
        XCTAssertFalse(trigger.repeats)
        XCTAssertEqual(cal.date(from: trigger.dateComponents), oneOff)
    }
}
#endif
