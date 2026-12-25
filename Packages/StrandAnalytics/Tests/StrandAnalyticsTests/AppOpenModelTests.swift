import XCTest
@testable import StrandAnalytics

final class AppOpenModelTests: XCTestCase {
    private var utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        return c
    }()

    /// 2 Nov 2026 is a Monday.
    private func date(day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    private func learnedMondays(_ weeks: Int = 12) -> AppOpenModel {
        var model = AppOpenModel()
        for week in 0..<weeks { model.recordOpen(at: date(day: 2 + 7 * week - 84, 7, 10), calendar: utc) }
        return model
    }

    func testNothingIsPredictedBeforeThereIsAPattern() {
        var model = AppOpenModel()
        for i in 0..<3 { model.recordOpen(at: date(day: 2 + i, 7), calendar: utc) }
        XCTAssertNil(model.nextLikelyOpen(after: date(day: 9, 6), calendar: utc))
    }

    func testAHabitIsFoundOnItsDay() {
        let model = learnedMondays()
        XCTAssertTrue(model.openIsLikelySoon(at: date(day: 2, 6, 40), calendar: utc))
        XCTAssertFalse(model.openIsLikelySoon(at: date(day: 3, 6, 40), calendar: utc))
        XCTAssertFalse(model.openIsLikelySoon(at: date(day: 2, 3), calendar: utc))
    }

    func testOpensInOneVisitCountOnce() {
        var model = AppOpenModel()
        model.recordOpen(at: date(day: 2, 7), calendar: utc)
        model.recordOpen(at: date(day: 2, 7, 5), calendar: utc)
        XCTAssertEqual(model.opens, 1)
    }

    func testANewRoutineTakesOver() {
        var model = learnedMondays(12)
        for week in 0..<100 { model.recordOpen(at: date(day: 2 + 7 * week - 700, 21), calendar: utc) }
        XCTAssertTrue(model.openIsLikelySoon(at: date(day: 2, 20, 40), calendar: utc))
    }

    func testItSurvivesSaving() throws {
        let model = learnedMondays()
        let back = try JSONDecoder().decode(AppOpenModel.self, from: JSONEncoder().encode(model))
        XCTAssertEqual(back, model)
    }

    func testSyncsStretchOnlyWhenNobodyIsLooking() {
        let idle = { (locked: TimeInterval?, soon: Bool, fresh: Bool) in
            BackgroundWorkPolicy.syncInterval(baseSeconds: 600, lockedFor: locked, openLikelySoon: soon, needsFreshReadings: fresh)
        }
        XCTAssertEqual(idle(3600, false, false), 1800)
        XCTAssertEqual(idle(600, false, false), 600)
        XCTAssertEqual(idle(nil, false, false), 600)
        XCTAssertEqual(idle(3600, true, false), 600)
        XCTAssertEqual(idle(3600, false, true), 600)
    }

    func testASlowerBaseIsNeverSpedUp() {
        XCTAssertEqual(BackgroundWorkPolicy.syncInterval(baseSeconds: 3600, lockedFor: 7200, openLikelySoon: false,
                                                         needsFreshReadings: false), 3600)
    }

    func testScoringWaitsOnlyWhileThePhoneIsInUse() {
        let hold = { (bg: Bool, locked: Bool, charging: Bool, soon: Bool) in
            BackgroundWorkPolicy.holdScoringWhilePhoneInUse(isBackground: bg, phoneLocked: locked, charging: charging, openLikelySoon: soon)
        }
        XCTAssertTrue(hold(true, false, false, false))
        XCTAssertFalse(hold(false, false, false, false))
        XCTAssertFalse(hold(true, true, false, false))
        XCTAssertFalse(hold(true, false, true, false))
        XCTAssertFalse(hold(true, false, false, true))
    }

    func testAWaitingNightIsNeverSkipped() {
        XCTAssertFalse(BackgroundWorkPolicy.skipForegroundRescore(secondsSinceLastPass: 30, todayIsScored: false))
        XCTAssertTrue(BackgroundWorkPolicy.skipForegroundRescore(secondsSinceLastPass: 30, todayIsScored: true))
        XCTAssertFalse(BackgroundWorkPolicy.skipForegroundRescore(secondsSinceLastPass: 600, todayIsScored: true))
        XCTAssertFalse(BackgroundWorkPolicy.skipForegroundRescore(secondsSinceLastPass: nil, todayIsScored: true))
    }

    // MARK: Heat (4 Nov 2026)

    func testHotPhoneWaitsTheIdleSyncIntervalEvenWhenInUse() {
        XCTAssertEqual(BackgroundWorkPolicy.syncInterval(baseSeconds: 300, lockedFor: nil, openLikelySoon: true,
                                                         needsFreshReadings: false, hot: true),
                       BackgroundWorkPolicy.idleSyncSeconds)
        XCTAssertEqual(BackgroundWorkPolicy.syncInterval(baseSeconds: 300, lockedFor: nil, openLikelySoon: true,
                                                         needsFreshReadings: true, hot: true), 300)
    }

    func testHotPhoneHoldsBackgroundScoringEvenOnCharge() {
        XCTAssertTrue(BackgroundWorkPolicy.holdScoringWhilePhoneInUse(isBackground: true, phoneLocked: true,
                                                                      charging: true, openLikelySoon: true, hot: true))
        XCTAssertFalse(BackgroundWorkPolicy.holdScoringWhilePhoneInUse(isBackground: false, phoneLocked: false,
                                                                       charging: false, openLikelySoon: false, hot: true))
    }

    func testHotPhoneSpacesForegroundPassesButNeverLeavesTodayUnscored() {
        XCTAssertTrue(BackgroundWorkPolicy.skipForegroundRescore(secondsSinceLastPass: 10 * 60, todayIsScored: true, hot: true))
        XCTAssertFalse(BackgroundWorkPolicy.skipForegroundRescore(secondsSinceLastPass: 10 * 60, todayIsScored: true))
        XCTAssertFalse(BackgroundWorkPolicy.skipForegroundRescore(secondsSinceLastPass: 10 * 60, todayIsScored: false, hot: true))
    }

    func testBackgroundRescoreWaitsForItsSpacing() {
        XCTAssertTrue(BackgroundWorkPolicy.skipBackgroundRescore(secondsSinceLastPass: 5 * 60, todayIsScored: true, nightWanted: false))
        XCTAssertFalse(BackgroundWorkPolicy.skipBackgroundRescore(secondsSinceLastPass: 16 * 60, todayIsScored: true, nightWanted: false))
        XCTAssertTrue(BackgroundWorkPolicy.skipBackgroundRescore(secondsSinceLastPass: 20 * 60, todayIsScored: true, nightWanted: false, hot: true))
    }

    func testBackgroundRescoreNeverWaitsForANewNightOrAnUnscoredDay() {
        XCTAssertFalse(BackgroundWorkPolicy.skipBackgroundRescore(secondsSinceLastPass: 60, todayIsScored: true, nightWanted: true))
        XCTAssertFalse(BackgroundWorkPolicy.skipBackgroundRescore(secondsSinceLastPass: 60, todayIsScored: false, nightWanted: false))
        XCTAssertFalse(BackgroundWorkPolicy.skipBackgroundRescore(secondsSinceLastPass: nil, todayIsScored: true, nightWanted: false))
    }
}
