import XCTest
import StrandAnalytics
import WhoopStore
@testable import NOOP_Staging

/// When Today asks for Maintenance's marks, and what Svea is told.
final class NoopMaintenanceNudgesTests: XCTestCase {
    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        var c = DateComponents(); c.year = 2026; c.month = 3; c.day = 10; c.hour = hour; c.minute = minute
        return Calendar.current.date(from: c)!
    }

    func testTheEveningQuestionComesBeforeTheUsualBedtime() {
        let cal = Calendar.current
        XCTAssertFalse(NoopMaintenanceNudges.eveningDue(now: at(21, 0), bedtimeMinute: 23 * 60, calendar: cal))
        XCTAssertTrue(NoopMaintenanceNudges.eveningDue(now: at(21, 30), bedtimeMinute: 23 * 60, calendar: cal))
        XCTAssertTrue(NoopMaintenanceNudges.eveningDue(now: at(0, 30), bedtimeMinute: 23 * 60, calendar: cal), "still up after midnight")
        XCTAssertFalse(NoopMaintenanceNudges.eveningDue(now: at(16, 0), bedtimeMinute: 17 * 60, calendar: cal), "never before 5 pm")
        XCTAssertFalse(NoopMaintenanceNudges.eveningDue(now: at(22, 0), bedtimeMinute: 60, calendar: cal), "a 1 am bedtime asks from 11:30")
        XCTAssertTrue(NoopMaintenanceNudges.eveningDue(now: at(23, 45), bedtimeMinute: 60, calendar: cal))
    }

    func testSveaIsToldTheFigureAndWhereItComesFrom() {
        let body = UserProfile(weightKg: 80, heightCm: 180, age: 35, sex: "male")
        let e = MaintenanceModel.estimate(days: [], weighIns: [], bodyFatPercent: nil, profile: body, today: "2026-03-10")
        let line = SveaProfile.maintenanceLine(e)!
        XCTAssertTrue(line.text.contains("first guess"))
        XCTAssertTrue(line.text.contains("calorie goal"))
        XCTAssertEqual(line.grants, [.body], "shared only with body data allowed")
        XCTAssertNil(SveaProfile.maintenanceLine(nil))
    }

    // MARK: Hevy weights

    private func weight(_ id: String, _ at: Date) -> BodyMeasurementRow {
        BodyMeasurementRow(id: id, deviceId: "d", ts: Int(at.timeIntervalSince1970), kind: .weight, value: 80)
    }

    /// A Hevy weight has a date and no time (stored at noon): it must not teach the weigh-in a noon habit.
    func testHevyWeightsDoNotTeachTheTimeOfDay() {
        let rows = [weight("body-weight-1", at(7, 15)), weight("hevy-2026-03-10-weight", at(12)),
                    BodyMeasurementRow(id: "w", deviceId: "d", ts: Int(at(8).timeIntervalSince1970), kind: .waist, value: 80)]
        XCTAssertEqual(NoopWeighInReminder.timed(rows), [at(7, 15)])
    }

    /// Only a weight dated today marks today's weigh-in done; one posted with no date was weighed now.
    @MainActor
    func testOnlyAWeightDatedTodayMarksTodaysWeighIn() {
        let now = at(18)
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: at(12))!
        let old = HevySync.newestWeightDay([weight("hevy-a", yesterday)])
        let today = HevySync.newestWeightDay([weight("hevy-a", yesterday), weight("hevy-b", at(12))])
        XCTAssertEqual(today, at(12), "the newest weight's day")
        XCTAssertNil(HevySync.newestWeightDay([BodyMeasurementRow(id: "w", deviceId: "d", ts: 0, kind: .waist, value: 80)]))
        func note(_ day: Date?) -> Notification { Notification(name: .noopWeightRecorded, object: day) }
        XCTAssertFalse(note(old).isWeighInToday(now: now), "an old Hevy weight")
        XCTAssertTrue(note(today).isWeighInToday(now: now))
        XCTAssertTrue(note(nil).isWeighInToday(now: now), "weighed in Aura just now")
    }
}
