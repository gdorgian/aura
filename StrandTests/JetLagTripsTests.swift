import XCTest
import StrandAnalytics
@testable import NOOP_Staging

/// The stored trip and the app's reading of its schedule: old records still load, when the plan is current, when the
/// two questions are due, quiet hours and the reminder cap.
final class JetLagTripsTests: XCTestCase {
    private let h = 3600.0

    private func record() -> JetLagTripRecord {
        let athens = TimeZone(identifier: "Europe/Athens")!
        var cal = Calendar(identifier: .gregorian); cal.timeZone = athens
        let last = cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 7))!
        let nights = (0..<14).map { back -> JetLagCoach.Night in
            let end = last.addingTimeInterval(-Double(back) * 86_400)
            return .init(start: end.addingTimeInterval(-8 * h), end: end, efficiency: 0.9)
        }
        let dep = cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 10))!
        let trip = JetLagCoach.Trip(homeZone: "Europe/Athens", destZone: "Asia/Tokyo", destName: "Tokyo, Japan",
                                    departure: dep, arrival: dep.addingTimeInterval(13 * h),
                                    destBedMinute: 23 * 60, destWakeMinute: 7 * 60, pace: .balanced, preDays: 0)
        return JetLagTripRecord(trip: trip, baseline: JetLagCoach.baseline(nights: nights, home: athens)!, created: dep)
    }

    func testARecordStoredBeforeTheScheduleStillLoads() throws {
        // The old record carried the ticked light tasks and no feedback.
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(record())) as! [String: Any]
        json["done"] = ["0.seekLight"]
        json.removeValue(forKey: "feedback")
        let defaults = UserDefaults(suiteName: "jetlag-trips-test")!
        defer { defaults.removePersistentDomain(forName: "jetlag-trips-test") }
        defaults.set(try JSONSerialization.data(withJSONObject: json), forKey: JetLagTrips.storageKey)
        let loaded = try XCTUnwrap(JetLagTrips.load(defaults: defaults))
        XCTAssertEqual(loaded.trip, record().trip)
        XCTAssertNil(loaded.feedback); XCTAssertNil(loaded.feedbackSkipped)
    }

    func testCurrentUntilTwoDaysAfterTheLastDayAndTheQuestionsOnceAfterIt() {
        var r = record()
        let s = JetLagCoach.schedule(trip: r.trip, baseline: r.baseline)
        let end = JetLagTrips.end(s)!
        XCTAssertTrue(JetLagTrips.isCurrent(s, now: end.addingTimeInterval(47 * h)))
        XCTAssertFalse(JetLagTrips.isCurrent(s, now: end.addingTimeInterval(49 * h)))
        XCTAssertFalse(JetLagTrips.asksFeedback(r, s, now: end.addingTimeInterval(-h)))
        XCTAssertTrue(JetLagTrips.asksFeedback(r, s, now: end))
        r.feedbackSkipped = true
        XCTAssertFalse(JetLagTrips.asksFeedback(r, s, now: end))
        r.feedbackSkipped = nil
        r.feedback = .init(felt: 3, followed: 4, answered: end)
        XCTAssertFalse(JetLagTrips.asksFeedback(r, s, now: end))
    }

    func testQuietHoursOnlyWhenTheSettingIsOn() {
        let d = UserDefaults(suiteName: "jetlag-quiet-test")!
        defer { d.removePersistentDomain(forName: "jetlag-quiet-test") }
        XCTAssertNil(JetLagTrips.quietHours(d))
        d.set(true, forKey: "notif.quietHoursEnabled")
        XCTAssertEqual(JetLagTrips.quietHours(d), .init(startMinute: 22 * 60, endMinute: 7 * 60))
        d.set(23 * 60, forKey: "notif.quietStartMinutes"); d.set(6 * 60, forKey: "notif.quietEndMinutes")
        XCTAssertEqual(JetLagTrips.quietHours(d), .init(startMinute: 23 * 60, endMinute: 6 * 60))
    }

    func testRemindersAreCappedAndSortedByTime() {
        let r = record()
        let s = JetLagCoach.schedule(trip: r.trip, baseline: r.baseline)
        let before = r.trip.departure.addingTimeInterval(-86_400)
        let all = JetLagCoach.reminders(s, now: before)
        let pending = JetLagTrips.pending(s, now: before, quiet: nil)
        XCTAssertEqual(pending, Array(all.prefix(JetLagTrips.maxReminders)))
        XCTAssertLessThanOrEqual(pending.count, JetLagTrips.maxReminders)
        XCTAssertEqual(pending.map(\.fire), pending.map(\.fire).sorted())
    }

    /// The reminders are worked out the first time, then again only when the schedule or the quiet hours moved or
    /// the first reminder of the list fired.
    func testRemindersAreWorkedOutAgainOnlyWhenTheirBasisMovesOrTheFirstFires() {
        let quiet = JetLagCoach.QuietHours(startMinute: 22 * 60, endMinute: 7 * 60)
        let basis = JetLagTrips.ReminderBasis(schedule: 3, quiet: quiet)
        let now = Date(timeIntervalSince1970: 1_000_000)
        let first = now.addingTimeInterval(h)
        XCTAssertTrue(JetLagTrips.remindersDue(basis, last: nil, firstFire: nil, now: now), "first time in a process")
        XCTAssertFalse(JetLagTrips.remindersDue(basis, last: basis, firstFire: first, now: now))
        XCTAssertTrue(JetLagTrips.remindersDue(basis, last: basis, firstFire: first, now: first), "the first one fired")
        XCTAssertTrue(JetLagTrips.remindersDue(.init(schedule: 4, quiet: quiet), last: basis, firstFire: first, now: now),
                      "a new schedule")
        XCTAssertTrue(JetLagTrips.remindersDue(.init(schedule: 3, quiet: nil), last: basis, firstFire: first, now: now),
                      "the quiet hours turned off")
        XCTAssertTrue(JetLagTrips.remindersDue(.init(schedule: nil, quiet: quiet), last: basis, firstFire: first, now: now),
                      "the plan is over")
        XCTAssertFalse(JetLagTrips.remindersDue(basis, last: basis, firstFire: nil, now: now.addingTimeInterval(86_400)),
                       "an empty list waits for a change")
    }

    /// The model decodes the stored bytes only when they changed; the bytes decode to what `load` returns.
    func testStoredBytesDecodeAsLoadReadsThem() throws {
        let defaults = UserDefaults(suiteName: "jetlag-trips-decode-test")!
        defer { defaults.removePersistentDomain(forName: "jetlag-trips-decode-test") }
        XCTAssertNil(JetLagTrips.decode(nil))
        XCTAssertNil(JetLagTrips.decode(Data("not a trip".utf8)))
        JetLagTrips.save(record(), defaults: defaults)
        XCTAssertEqual(JetLagTrips.decode(defaults.data(forKey: JetLagTrips.storageKey)), JetLagTrips.load(defaults: defaults))
        XCTAssertEqual(JetLagTrips.decode(defaults.data(forKey: JetLagTrips.storageKey)), record())
    }

    // MARK: Step C: the rest of Aura reads the plan

    private func athensCal() -> Calendar {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Athens")!
        return cal
    }

    /// The effect holds every plan day's sleep off the plane, oldest first, and the span the trip upsets.
    func testTheEffectHoldsTheGroundSleepsAndTheTripSpan() throws {
        let r = record()
        let s = JetLagCoach.schedule(trip: r.trip, baseline: r.baseline)
        let e = try XCTUnwrap(JetLagTrips.effect(s))
        XCTAssertFalse(e.sleeps.isEmpty)
        XCTAssertEqual(e.sleeps.map(\.start), e.sleeps.map(\.start).sorted())
        let flying = r.trip.departure...r.trip.arrival
        for sleep in e.sleeps {
            XCTAssertLessThan(sleep.start, sleep.end)
            XCTAssertFalse(flying.contains(sleep.end) && flying.contains(sleep.start), "a sleep on the plane is no alarm")
        }
        XCTAssertEqual(e.from, s.days[0].start)
        XCTAssertTrue(JetLagTrips.travelling(e, at: r.trip.arrival.addingTimeInterval(24 * h)))
        XCTAssertFalse(JetLagTrips.travelling(e, at: e.from.addingTimeInterval(-h)))
        XCTAssertFalse(JetLagTrips.travelling(e, at: e.until))
        XCTAssertFalse(JetLagTrips.travelling(nil, at: r.trip.arrival))
    }

    /// Bed and wake on the phone's clock come from the planned night still to end.
    func testTheRoutineIsThePlannedNightStillToEnd() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let e = JetLagEffect(sleeps: [.init(start: start, end: start.addingTimeInterval(8 * h)),
                                      .init(start: start.addingTimeInterval(23 * h), end: start.addingTimeInterval(31 * h))],
                             from: start, until: start.addingTimeInterval(4 * 86_400))
        var cal = Calendar(identifier: .gregorian); cal.timeZone = .gmt
        let first = try XCTUnwrap(JetLagTrips.routine(e, at: start.addingTimeInterval(-h), calendar: cal))
        func minute(_ d: Date) -> Int { cal.component(.hour, from: d) * 60 + cal.component(.minute, from: d) }
        XCTAssertEqual(first.bedtime, minute(start)); XCTAssertEqual(first.wake, minute(start.addingTimeInterval(8 * h)))
        let second = try XCTUnwrap(JetLagTrips.routine(e, at: start.addingTimeInterval(9 * h), calendar: cal))
        XCTAssertEqual(second.bedtime, minute(start.addingTimeInterval(23 * h)))
        XCTAssertNil(JetLagTrips.routine(e, at: start.addingTimeInterval(32 * h), calendar: cal))
    }

    /// The main alarm rings at the plan's wake of each night it reaches; other nights keep its own time.
    func testTheMainAlarmTakesThePlansWakeForTheNightsItReaches() throws {
        let cal = athensCal()
        func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
        }
        let main = (minutes: 7 * 60, weekdays: Set<Int>(), overrides: [Int: Int]())
        let plan = [at(10, 6), at(11, 5), at(12, 9)]
        func next(_ now: Date, skipped: Date? = nil) -> Date? {
            WakeSchedules.next(main: main, extras: [], oneOff: nil, skipped: skipped, planWakes: plan, from: now, calendar: cal)
        }
        XCTAssertEqual(next(at(9, 22)), at(10, 6), "earlier, from the plan")
        XCTAssertEqual(next(at(10, 6, 30)), at(11, 5), "the plan's wake passed: today's own 07:00 does not ring too")
        XCTAssertEqual(next(at(12, 7, 30)), at(12, 9), "a later plan wake still rings after the own time passed")
        XCTAssertEqual(next(at(12, 10)), at(13, 7), "past the plan: the alarm's own time")
        XCTAssertEqual(next(at(9, 22), skipped: at(10, 6)), at(11, 5), "a skipped plan wake stays skipped")
        let oneOff = at(10, 5)
        XCTAssertEqual(WakeSchedules.next(main: main, extras: [], oneOff: oneOff, skipped: nil, planWakes: plan,
                                          from: at(9, 22), calendar: cal), oneOff, "a one-off earlier still wins")
        XCTAssertEqual(WakeSchedules.next(main: main, extras: [], oneOff: nil, skipped: nil, from: at(9, 22), calendar: cal),
                       at(10, 7), "no plan: unchanged")
    }

    /// An alarm that does not ring on a day does not ring on it for the plan either.
    func testAWeekdayAlarmGetsNoWeekendWakeFromThePlan() {
        let cal = athensCal()
        func at(_ day: Int, _ hour: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))! }
        // 12 and 13 Dec 2026 are Saturday and Sunday; the alarm rings Monday to Friday.
        let main = (minutes: 7 * 60, weekdays: Set([2, 3, 4, 5, 6]), overrides: [Int: Int]())
        let plan = [at(12, 6), at(13, 6), at(14, 6)]
        XCTAssertEqual(WakeSchedules.next(main: main, extras: [], oneOff: nil, skipped: nil, planWakes: plan,
                                          from: at(11, 22), calendar: cal), at(14, 6))
    }

    /// "Jet lag, day N of about M" counts from the landing day and stops off the plan.
    func testTheTripDayCountsFromTheLandingDay() throws {
        let r = record()
        let s = JetLagCoach.schedule(trip: r.trip, baseline: r.baseline)
        XCTAssertNil(JetLagTrips.tripDay(s, trip: r.trip, at: r.trip.arrival.addingTimeInterval(-h)), "not before the landing")
        let first = try XCTUnwrap(JetLagTrips.tripDay(s, trip: r.trip, at: r.trip.arrival.addingTimeInterval(h)))
        XCTAssertEqual(first.day, 1)
        // 60 h after a 06:00 landing in Tokyo: the evening of the third day there.
        let third = try XCTUnwrap(JetLagTrips.tripDay(s, trip: r.trip, at: r.trip.arrival.addingTimeInterval(60 * h)))
        XCTAssertEqual(third.day, 3)
        XCTAssertGreaterThanOrEqual(third.about, 3)
        XCTAssertEqual(first.about, third.about, "the expected day does not move without new nights")
    }

    // MARK: Step D: the Live Activity's window

    func testTheLiveActivityRunsOnTheTravelDayAndTheFirstDays() {
        let r = record()
        let s = JetLagCoach.schedule(trip: r.trip, baseline: r.baseline)
        XCTAssertFalse(JetLagTrips.showsLive(s, trip: r.trip, at: r.trip.departure.addingTimeInterval(-7 * h)))
        XCTAssertTrue(JetLagTrips.showsLive(s, trip: r.trip, at: r.trip.departure.addingTimeInterval(-5 * h)))
        XCTAssertTrue(JetLagTrips.showsLive(s, trip: r.trip, at: r.trip.arrival.addingTimeInterval(71 * h)))
        XCTAssertFalse(JetLagTrips.showsLive(s, trip: r.trip, at: r.trip.arrival.addingTimeInterval(73 * h)))
    }
}
