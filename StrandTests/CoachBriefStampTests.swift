import XCTest
@testable import NOOP_Staging
import StrandAnalytics

/// The second half of the wake-time report: after correcting the sleep by hand, the WRONG brief used to
/// stand for the rest of the day, because the day had already been stamped.
///
/// `CoachBriefStamp` owns that bookkeeping now; these pin its rules. The suite writes to a scoped
/// UserDefaults so a test run never rewrites a real install's brief history.
@MainActor
final class CoachBriefStampTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUpWithError() throws {
        try super.setUpWithError()
        suiteName = "CoachBriefStampTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDown() {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    /// Noon today: "an hour ago" from a real clock between 04:00 and 05:00 falls before the 04:00 day roll.
    private let now = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
    private var today: String { Repository.logicalDayKey(now) }

    func testStampAndRead() {
        XCTAssertNil(CoachBriefStamp.lastBriefDay(defaults: defaults))
        CoachBriefStamp.stamp(day: today, defaults: defaults)
        XCTAssertEqual(CoachBriefStamp.lastBriefDay(defaults: defaults), today)
    }

    /// Correcting TODAY's night drops the stamp and marks the brief stale — the two together are what
    /// let the next open write a brief against the corrected recovery.
    func testCorrectingTonightInvalidatesTheBrief() {
        CoachBriefStamp.stamp(day: today, defaults: defaults)
        let wokeThisMorning = Int(now.timeIntervalSince1970) - 3600

        XCTAssertTrue(CoachBriefStamp.invalidateAfterSleepCorrection(wakeTs: wokeThisMorning, now: now, defaults: defaults))
        XCTAssertNil(CoachBriefStamp.lastBriefDay(defaults: defaults))
        XCTAssertTrue(CoachBriefStamp.isStale(today: today, defaults: defaults))
    }

    /// Fixing a night from last week changes that week's history, not this morning's plan. Re-briefing
    /// for it would be noise, so the stamp survives.
    func testCorrectingAnOldNightLeavesTodaysBriefAlone() {
        CoachBriefStamp.stamp(day: today, defaults: defaults)
        let lastWeek = Int(now.timeIntervalSince1970) - 7 * 86_400

        XCTAssertFalse(CoachBriefStamp.invalidateAfterSleepCorrection(wakeTs: lastWeek, now: now, defaults: defaults))
        XCTAssertEqual(CoachBriefStamp.lastBriefDay(defaults: defaults), today)
        XCTAssertFalse(CoachBriefStamp.isStale(today: today, defaults: defaults))
    }

    func testClearStale() {
        CoachBriefStamp.invalidateAfterSleepCorrection(
            wakeTs: Int(now.timeIntervalSince1970) - 3600, now: now, defaults: defaults)
        XCTAssertTrue(CoachBriefStamp.isStale(today: today, defaults: defaults))
        CoachBriefStamp.clearStale(defaults: defaults)
        XCTAssertFalse(CoachBriefStamp.isStale(today: today, defaults: defaults))
    }

    /// The wearer's word outranks the heuristic for the rest of the day — the gate exists to protect
    /// them from a wrong number, not to make them argue with one.
    func testConfirmingTheWakeTimeIsRememberedForTheDay() {
        XCTAssertFalse(CoachBriefStamp.wakeConfirmed(today: today, defaults: defaults))
        CoachBriefStamp.confirmWake(day: today, defaults: defaults)
        XCTAssertTrue(CoachBriefStamp.wakeConfirmed(today: today, defaults: defaults))
        XCTAssertFalse(CoachBriefStamp.wakeConfirmed(today: "1999-01-01", defaults: defaults),
                       "a confirmation is for ONE day, not forever")
    }

    // MARK: - The caveat wording

    /// A doubtful night has to reach every path that quotes a Charge, and say something the model can
    /// act on rather than a vague hedge.
    func testCaveatsNameTheProblemAndTheFix() throws {
        XCTAssertNil(AICoachEngine.wakeTimeCaveat(.settled))

        let awaiting = try XCTUnwrap(AICoachEngine.wakeTimeCaveat(.awaitingSync))
        XCTAssertTrue(awaiting.contains("CAUTION"), awaiting)
        XCTAssertTrue(awaiting.lowercased().contains("sync"), awaiting)

        let early = try XCTUnwrap(AICoachEngine.wakeTimeCaveat(.wakeLooksEarly))
        XCTAssertTrue(early.contains("CAUTION"), early)
        XCTAssertTrue(early.contains("Sleep"), "it should point at the screen that fixes it: \(early)")
    }
}
