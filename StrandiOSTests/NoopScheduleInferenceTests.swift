#if os(iOS)
import XCTest
import StrandAnalytics
@testable import NOOP_Staging

@MainActor
final class NoopScheduleInferenceTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "NoopScheduleInferenceTests"

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        SleepSchedule.current = .dayWorker
        super.tearDown()
    }

    func testALateNightIsStillANight() {
        for hour in [22, 0, 3, 4, 7] {
            XCTAssertEqual(NoopScheduleInference.learned(midpointHour: hour), .dayWorker, "midpoint \(hour)")
        }
    }

    func testSleepingByDayMovesTheHours() {
        for hour in 8..<20 {
            store(NoopScheduleInference.learned(midpointHour: hour))
            XCTAssertTrue(NoopScheduleInference.isNightWorker(kind: "learned", defaults: defaults), "midpoint \(hour)")
        }
    }

    /// 00:30 to 08:30 was saved as awake from 12 to 0 by earlier versions.
    func testHoursLearnedWronglyGoBack() {
        store(SleepSchedule(awakeStartHour: 12, awakeEndHour: 0))
        NoopScheduleInference.repairLateSleeper(defaults)
        XCTAssertEqual(SleepSchedulePrefs.resolve(defaults), .dayWorker)
        XCTAssertFalse(NoopScheduleInference.isNightWorker(kind: "learned", defaults: defaults))
    }

    func testADaySleeperAndAChosenScheduleAreLeftAlone() {
        let day = SleepSchedule(awakeStartHour: 22, awakeEndHour: 10)
        store(day)
        NoopScheduleInference.repairLateSleeper(defaults)
        XCTAssertEqual(SleepSchedulePrefs.resolve(defaults), day)

        let chosen = SleepSchedule(awakeStartHour: 12, awakeEndHour: 0)
        store(chosen, kind: "rotating")
        NoopScheduleInference.repairLateSleeper(defaults)
        XCTAssertEqual(SleepSchedulePrefs.resolve(defaults), chosen)
    }

    private func store(_ schedule: SleepSchedule, kind: String = "learned") {
        SleepSchedulePrefs.store(schedule, in: defaults)
        defaults.set(kind, forKey: "noop.schedule.kind")
    }
}
#endif
