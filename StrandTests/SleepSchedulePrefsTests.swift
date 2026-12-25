import XCTest
import StrandAnalytics
@testable import NOOP_Staging

/// Pins the host-side seam that installs the wearer's awake window into the pure analytics package.
///
/// The precedence matters more than it looks: the schedule drives the daytime false-sleep guard (#90),
/// so a resolution bug does not produce a visible error — it silently stages the wearer's real sleep
/// under the wrong bar, or their sofa under the right one.
final class SleepSchedulePrefsTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUpWithError() throws {
        suiteName = "SleepSchedulePrefsTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        SleepSchedule.current = .dayWorker   // never leak a schedule into another test
    }

    func testUnsetDefaultsResolveToTheFallback() {
        XCTAssertEqual(SleepSchedulePrefs.resolve(defaults), SleepSchedulePrefs.fallback)
    }

    func testStoredHoursWin() {
        defaults.set(7, forKey: SleepSchedulePrefs.awakeStartKey)
        defaults.set(23, forKey: SleepSchedulePrefs.awakeEndKey)
        let resolved = SleepSchedulePrefs.resolve(defaults)
        XCTAssertEqual(resolved.awakeStartHour, 7)
        XCTAssertEqual(resolved.awakeEndHour, 23)
    }

    // `integer(forKey:)` returns 0 for a missing key, so it cannot tell "unset" from a stored 0 — and 0
    // is a legitimate hour. Resolution must use `object(forKey:)`, which this pins.
    func testStoredZeroHourIsHonouredNotTreatedAsUnset() {
        defaults.set(0, forKey: SleepSchedulePrefs.awakeStartKey)
        defaults.set(9, forKey: SleepSchedulePrefs.awakeEndKey)
        let resolved = SleepSchedulePrefs.resolve(defaults)
        XCTAssertEqual(resolved.awakeStartHour, 0)
        XCTAssertEqual(resolved.awakeEndHour, 9)
        XCTAssertNotEqual(resolved, SleepSchedulePrefs.fallback)
    }

    // Half-written defaults (one key set, the other not) must not build a half-schedule.
    func testPartiallyStoredScheduleFallsBack() {
        defaults.set(19, forKey: SleepSchedulePrefs.awakeStartKey)
        XCTAssertEqual(SleepSchedulePrefs.resolve(defaults), SleepSchedulePrefs.fallback)
    }

    // A corrupt stored value must not produce a degenerate band that matches nothing.
    func testCorruptStoredHoursFallBackToDayWorker() {
        defaults.set(99, forKey: SleepSchedulePrefs.awakeStartKey)
        defaults.set(-4, forKey: SleepSchedulePrefs.awakeEndKey)
        XCTAssertEqual(SleepSchedulePrefs.resolve(defaults), .dayWorker)
    }

    func testApplyInstallsTheResolvedSchedule() {
        defaults.set(21, forKey: SleepSchedulePrefs.awakeStartKey)
        defaults.set(8, forKey: SleepSchedulePrefs.awakeEndKey)
        SleepSchedulePrefs.apply(defaults)
        XCTAssertEqual(SleepStager.daytimeBandStartHour, 21)
        XCTAssertEqual(SleepStager.daytimeBandEndHour, 8)
        // …and the overnight band follows structurally.
        XCTAssertEqual(SleepStageTotals.overnightStartHour, 8)
        XCTAssertEqual(SleepStageTotals.overnightEndHour, 21)
    }

    func testStorePersistsAndInstallsImmediately() {
        SleepSchedulePrefs.store(SleepSchedule(awakeStartHour: 18, awakeEndHour: 11), in: defaults)
        XCTAssertEqual(defaults.object(forKey: SleepSchedulePrefs.awakeStartKey) as? Int, 18)
        XCTAssertEqual(defaults.object(forKey: SleepSchedulePrefs.awakeEndKey) as? Int, 11)
        XCTAssertEqual(SleepStager.daytimeBandStartHour, 18)   // no relaunch needed
    }

    /// Hours nobody has chosen or learned yet give the ordinary band (S42, 25 Dec 2026).
    func testUnsetIsTheOrdinaryBand() {
        SleepSchedulePrefs.apply(defaults)
        XCTAssertEqual(SleepStager.daytimeBandStartHour, 11)
        XCTAssertEqual(SleepStager.daytimeBandEndHour, 20)
        XCTAssertEqual(SleepStageTotals.overnightStartHour, 20)
        XCTAssertEqual(SleepStageTotals.overnightEndHour, 11)
    }

    /// A night worker's stored window, awake 22:00 to 10:00, puts their sleep outside the strict band: it must
    /// clear the latest plausible wake, or a late wake is cut back into the awake band.
    func testStoredNightWorkerHoursPutTheirSleepOutsideTheStrictBand() {
        defaults.set(22, forKey: SleepSchedulePrefs.awakeStartKey)
        defaults.set(10, forKey: SleepSchedulePrefs.awakeEndKey)
        SleepSchedulePrefs.apply(defaults)
        XCTAssertEqual(SleepStager.daytimeBandStartHour, 22)
        XCTAssertEqual(SleepStager.daytimeBandEndHour, 10)
        XCTAssertEqual(SleepStageTotals.overnightStartHour, 10)   // sleep window opens
        XCTAssertEqual(SleepStageTotals.overnightEndHour, 22)     // …and closes
    }

    /// Onboarding's "Aura will learn it" stores no hours: every later launch keeps the ordinary band until then.
    func testLearnItKeepsTheOrdinaryBandOnTheNextLaunch() {
        defaults.removeObject(forKey: SleepSchedulePrefs.awakeStartKey)
        defaults.removeObject(forKey: SleepSchedulePrefs.awakeEndKey)
        defaults.set(true, forKey: "noop.schedule.inferFromHistory")
        SleepSchedule.current = SleepSchedule(awakeStartHour: 22, awakeEndHour: 10)
        SleepSchedulePrefs.apply(defaults)
        XCTAssertEqual(SleepSchedule.current, .dayWorker)
    }

    /// With unset hours and no learned sleep time, the night is the main sleep and not the afternoon.
    func testUnsetHoursPickTheNightOverAnAfternoonSleep() {
        SleepSchedulePrefs.apply(defaults)
        let midnight = 1_763_164_800   // 2025-11-15 00:00 UTC
        func block(_ from: Double, _ to: Double) -> SleepStageTotals.NightBlock {
            .init(start: midnight + Int(from * 3_600), end: midnight + Int(to * 3_600))
        }
        XCTAssertEqual(SleepStageTotals.mainNightGroupIndices([block(-1, 4), block(13, 16)], offsetSec: 0), [0])
        // An hour shorter, the old 22-to-10 default took the afternoon.
        XCTAssertEqual(SleepStageTotals.mainNightGroupIndices([block(-0.5, 3.5), block(13, 16)], offsetSec: 0), [0])
    }
}
