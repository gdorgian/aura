import XCTest
@testable import NOOP_Staging

/// The next wake across the main alarm, extra schedules, a one-off and a skipped wake (`WakeSchedules.next`).
final class WakeSchedulesTests: XCTestCase {

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    /// 2026-06-17 is a Wednesday (weekday 4).
    private func day(_ d: Int, _ hour: Int, _ minute: Int) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 6, day: d, hour: hour, minute: minute))!
    }

    private func next(main: (Int, Set<Int>)? = nil, extras: [WakeSchedule] = [], oneOff: Date? = nil,
                      skipped: Date? = nil, now: Date) -> Date? {
        WakeSchedules.next(main: main.map { ($0.0, $0.1, [:]) }, extras: extras, oneOff: oneOff,
                           skipped: skipped, from: now, calendar: cal)
    }

    func testMainOnly_matchesTheSingleAlarm() {
        XCTAssertEqual(next(main: (7 * 60, []), now: day(17, 22, 0)), day(18, 7, 0))
    }

    func testEarlierExtraWins() {
        let early = WakeSchedule(minutes: 6 * 60 + 30, weekdays: [])
        XCTAssertEqual(next(main: (7 * 60, []), extras: [early], now: day(17, 22, 0)), day(18, 6, 30))
    }

    func testDisabledExtraIsIgnored() {
        let off = WakeSchedule(minutes: 5 * 60, weekdays: [], enabled: false)
        XCTAssertEqual(next(main: (7 * 60, []), extras: [off], now: day(17, 22, 0)), day(18, 7, 0))
    }

    func testWeekendExtraOnlyOnItsDays() {
        // Wed night: weekdays 6:30 (Mon–Fri) and weekends 9:00. Thursday is a weekday, so 6:30.
        let weekdays = WakeSchedule(minutes: 6 * 60 + 30, weekdays: [2, 3, 4, 5, 6])
        let weekend = WakeSchedule(minutes: 9 * 60, weekdays: [1, 7])
        XCTAssertEqual(next(extras: [weekdays, weekend], now: day(17, 22, 0)), day(18, 6, 30))
        // Fri night: Saturday rings at 9:00.
        XCTAssertEqual(next(extras: [weekdays, weekend], now: day(19, 22, 0)), day(20, 9, 0))
    }

    func testSkippedWakeMovesToTheNextOccurrence() {
        XCTAssertEqual(next(main: (7 * 60, []), skipped: day(18, 7, 0), now: day(17, 22, 0)), day(19, 7, 0))
    }

    func testSkipOnlyHitsTheSkippedRule() {
        // Main 7:00 skipped; an extra at 7:30 still rings on the same morning.
        let extra = WakeSchedule(minutes: 7 * 60 + 30, weekdays: [])
        XCTAssertEqual(next(main: (7 * 60, []), extras: [extra], skipped: day(18, 7, 0), now: day(17, 22, 0)),
                       day(18, 7, 30))
    }

    func testOneOffEarlierThanScheduleWins() {
        XCTAssertEqual(next(main: (7 * 60, []), oneOff: day(18, 5, 45), now: day(17, 22, 0)), day(18, 5, 45))
    }

    func testOneOffAloneRings() {
        XCTAssertEqual(next(oneOff: day(18, 8, 0), now: day(17, 22, 0)), day(18, 8, 0))
    }

    func testPastOneOffIsIgnored() {
        XCTAssertNil(next(oneOff: day(17, 8, 0), now: day(17, 22, 0)))
    }

    func testNothingSet() {
        XCTAssertNil(next(now: day(17, 22, 0)))
    }

    // MARK: - Wake timing: the alarm time is the phone ring, the buzz comes before or after it

    func testBuzzAfterThePhone() {
        let t = WakeTiming.targets(alarm: day(18, 11, 0), buzzes: true, phoneRings: true, offset: 30)
        XCTAssertEqual(t.phone, day(18, 11, 0))
        XCTAssertEqual(t.buzz, day(18, 11, 30))
        XCTAssertEqual(t.first, day(18, 11, 0))
        XCTAssertEqual(t.last, day(18, 11, 30))
    }

    func testBuzzBeforeThePhone() {
        let t = WakeTiming.targets(alarm: day(18, 7, 0), buzzes: true, phoneRings: true, offset: -15)
        XCTAssertEqual(t.buzz, day(18, 6, 45))
        XCTAssertEqual(t.first, day(18, 6, 45))
        XCTAssertEqual(t.last, day(18, 7, 0))
    }

    func testPhoneOffTheBuzzHoldsTheAlarmTime() {
        let t = WakeTiming.targets(alarm: day(18, 7, 0), buzzes: true, phoneRings: false, offset: 30)
        XCTAssertNil(t.phone)
        XCTAssertEqual(t.buzz, day(18, 7, 0))
    }

    func testNothingToBuzzThePhoneRingsAtTheAlarm() {
        let t = WakeTiming.targets(alarm: day(18, 7, 0), buzzes: false, phoneRings: false, offset: 30)
        XCTAssertNil(t.buzz)
        XCTAssertEqual(t.phone, day(18, 7, 0))
    }

    // MARK: Wake in progress

    private func current(now: Date, offset: Int, stoppedAt: Date? = nil) -> Date? {
        let tail = TimeInterval(max(0, offset) * 60)
        return WakeTiming.current(now: now, tail: tail, stoppedAt: stoppedAt,
                                  next: { self.next(main: (11 * 60, []), now: $0) },
                                  targets: { WakeTiming.targets(alarm: $0, buzzes: true, phoneRings: true, offset: offset) })
    }

    /// Phone 11:00, strap 11:30: between the two the wake is still this morning's, so a re-arm keeps the strap at 11:30.
    func testPhoneRangBuzzStillToComeKeepsThisWake() {
        XCTAssertEqual(current(now: day(18, 11, 10), offset: 30), day(18, 11, 0))
    }

    func testStopOnThePhoneEndsTheBuzzToo() {
        XCTAssertEqual(current(now: day(18, 11, 3), offset: 30, stoppedAt: day(18, 11, 2)), day(19, 11, 0))
    }

    func testAfterTheLastSignalTheNextMorning() {
        XCTAssertEqual(current(now: day(18, 11, 31), offset: 30), day(19, 11, 0))
    }

    /// Strap 10:45, phone 11:00: a double tap at 10:46 stops the phone ring too.
    func testStopOnTheStrapBeforeThePhoneEndsThePhoneToo() {
        XCTAssertEqual(current(now: day(18, 10, 46), offset: -15), day(18, 11, 0))
        XCTAssertEqual(current(now: day(18, 10, 46), offset: -15, stoppedAt: day(18, 10, 46)), day(19, 11, 0))
    }

    func testYesterdaysStopDoesNotSkipToday() {
        XCTAssertEqual(current(now: day(18, 9, 0), offset: 30, stoppedAt: day(17, 11, 2)), day(18, 11, 0))
    }

    // MARK: Moving older alarms (they stored the buzz time; the phone rang `delay` min after it)

    func testLegacyShiftOnlyWhenSomethingBuzzed() {
        XCTAssertEqual(WakeTiming.legacyShift(delay: 2, buzzed: true), 2)
        XCTAssertEqual(WakeTiming.legacyShift(delay: nil, buzzed: true), 2)   // the old default
        XCTAssertNil(WakeTiming.legacyShift(delay: 0, buzzed: true))
        XCTAssertNil(WakeTiming.legacyShift(delay: -1, buzzed: true))
        XCTAssertNil(WakeTiming.legacyShift(delay: 5, buzzed: false))         // the phone already rang at the alarm
    }

    func testShiftPastMidnightMovesToTheNextDay() {
        let moved = WakeTiming.shift(minutes: 23 * 60 + 58, weekdays: [7, 3], by: 5)
        XCTAssertEqual(moved.minutes, 3)
        XCTAssertEqual(moved.weekdays, [1, 4])   // Saturday → Sunday, Tuesday → Wednesday
        XCTAssertEqual(WakeTiming.shift(minutes: 23 * 60 + 58, weekdays: [], by: 5).weekdays, [])
        XCTAssertEqual(WakeTiming.shift(overrides: [7: 23 * 60 + 59, 2: 420], by: 2), [1: 1, 2: 422])
    }

    func testMigrationKeepsBothTimesAndRunsOnce() {
        let d = UserDefaults(suiteName: "WakeTimingTests")!
        d.removePersistentDomain(forName: "WakeTimingTests")
        d.set(2, forKey: "alarm.phoneDelayMinutes")
        XCTAssertEqual(WakeTiming.migrateOnce(buzzed: true, defaults: d), 2)
        XCTAssertEqual(d.object(forKey: WakeTiming.strapOffsetKey) as? Int, -2)
        XCTAssertEqual(d.object(forKey: WakeTiming.phoneRingsKey) as? Bool, true)
        XCTAssertNil(WakeTiming.migrateOnce(buzzed: true, defaults: d))
        d.removePersistentDomain(forName: "WakeTimingTests")
        d.set(-1, forKey: "alarm.phoneDelayMinutes")
        XCTAssertNil(WakeTiming.migrateOnce(buzzed: true, defaults: d))
        XCTAssertEqual(d.object(forKey: WakeTiming.phoneRingsKey) as? Bool, false)
        d.removePersistentDomain(forName: "WakeTimingTests")
    }

    /// The first extra alarm saved on an install with no alarm must not move anything (it used to add 2 min).
    func testAlarmSavedInThisBuildIsNeverMoved() throws {
        let d = try XCTUnwrap(UserDefaults(suiteName: "WakeTimingMoveTests"))
        d.removePersistentDomain(forName: "WakeTimingMoveTests")
        defer { d.removePersistentDomain(forName: "WakeTimingMoveTests") }
        let atLaunch = WakeTiming.alarmStored(defaults: d)
        XCTAssertFalse(atLaunch)
        // The wearer saves an extra alarm before the paired devices are known.
        d.set(try JSONEncoder().encode([WakeSchedule(minutes: 7 * 60, weekdays: [])]), forKey: "alarm.extraSchedules")
        XCTAssertTrue(WakeTiming.alarmStored(defaults: d))
        XCTAssertNil(WakeTiming.moveOnce(alarmAtLaunch: atLaunch, buzzed: nil, defaults: d))
        XCTAssertNil(WakeTiming.moveOnce(alarmAtLaunch: atLaunch, buzzed: true, defaults: d))
        XCTAssertNil(d.object(forKey: WakeTiming.strapOffsetKey))
    }

    func testOlderAlarmMovesOnceTheDevicesAreKnown() throws {
        let d = try XCTUnwrap(UserDefaults(suiteName: "WakeTimingMoveTests"))
        d.removePersistentDomain(forName: "WakeTimingMoveTests")
        defer { d.removePersistentDomain(forName: "WakeTimingMoveTests") }
        d.set(7 * 60, forKey: "behavior.smartAlarmMinutes")
        let atLaunch = WakeTiming.alarmStored(defaults: d)
        XCTAssertTrue(atLaunch)
        XCTAssertNil(WakeTiming.moveOnce(alarmAtLaunch: atLaunch, buzzed: nil, defaults: d))   // waits
        XCTAssertEqual(WakeTiming.moveOnce(alarmAtLaunch: atLaunch, buzzed: true, defaults: d), 2)
        XCTAssertNil(WakeTiming.moveOnce(alarmAtLaunch: atLaunch, buzzed: true, defaults: d))  // once
    }
}
