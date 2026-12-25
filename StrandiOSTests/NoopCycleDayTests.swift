#if os(iOS)
import SwiftUI
import XCTest
import StrandAnalytics
import WhoopStore
@testable import NOOP_Staging

/// Today is the present sleep cycle: after midnight and before the next sleep it is still the day that
/// began with the last night, and the day pagers never show that day twice.
@MainActor
final class NoopCycleDayTests: XCTestCase {
    private let parse: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd HH:mm"; return f
    }()

    override func setUp() {
        UserDefaults.standard.removeObject(forKey: DayCycleMode.storageKey)
    }

    /// A night ending `end`, `asleepHours` long, filed under `day`.
    private func night(day: String, end: String, asleepHours: Double) -> NoopRestRecord.Night {
        NoopRestRecord.Night(dayKey: day, weekdayLetter: "F", longDate: "", shortDate: "",
                             endDate: parse.date(from: end)!, asleepMin: asleepHours * 60, window: "",
                             stages: .init(deep: 0, rem: 0, light: asleepHours * 60, awake: 0),
                             slices: nil, axis: nil)
    }

    func testAfterMidnightTodayIsStillLastNightsDay() {
        // Slept 04:08–11:32 on 6 Nov; it is 02:40 on 7 Nov and no new night yet.
        let last = night(day: "2026-11-06", end: "2026-11-06 11:32", asleepHours: 7.4)
        let now = parse.date(from: "2026-11-07 02:40")!
        XCTAssertEqual(NoopCycleDay.key(latest: last, now: now), "2026-11-06")
        XCTAssertEqual(NoopCycleDay.shift(key: "2026-11-06", now: now), 1)
    }

    func testNightWorkerKeepsTheirDayAcrossMidnight() {
        // Slept 08:00–15:00 on 6 Nov, works through the night; 05:00 on 7 Nov is still that day.
        let last = night(day: "2026-11-06", end: "2026-11-06 15:00", asleepHours: 7)
        XCTAssertEqual(NoopCycleDay.key(latest: last, now: parse.date(from: "2026-11-07 05:00")!), "2026-11-06")
    }

    /// The widget's turnover: the first minute the day rule gives another day, asked ahead of time.
    func testTheTurnIsTheMinuteTheDayRuleChanges() {
        func session(_ from: String, _ to: String) -> CachedSleepSession {
            CachedSleepSession(startTs: Int(parse.date(from: from)!.timeIntervalSince1970), endTs: Int(parse.date(from: to)!.timeIntervalSince1970),
                               efficiency: nil, restingHr: nil, avgHrv: nil, stagesJSON: nil)
        }
        let nights = NoopCycleDay.Nights([session("2026-11-04 23:30", "2026-11-05 07:00"), session("2026-11-05 23:30", "2026-11-06 07:00"),
                                          session("2026-11-06 23:30", "2026-11-07 07:00")])
        for now in ["2026-11-07 18:00", "2026-11-08 00:20"] {
            let turn = nights.turn(after: parse.date(from: now)!)
            XCTAssertEqual(nights.day(for: turn.addingTimeInterval(-60)), "2026-11-07", now)
            XCTAssertEqual(nights.day(for: turn), "2026-11-08", now)
            XCTAssertEqual(turn, parse.date(from: "2026-11-08 07:00")!, now)
        }
        XCTAssertEqual(NoopCycleDay.Nights([]).turn(after: parse.date(from: "2026-11-07 18:00")!), parse.date(from: "2026-11-08 00:00")!)
    }

    func testAfterTheNextNightTodayIsTheCalendarDay() {
        let last = night(day: "2026-11-07", end: "2026-11-07 09:00", asleepHours: 7)
        XCTAssertEqual(NoopCycleDay.key(latest: last, now: parse.date(from: "2026-11-07 10:00")!), "2026-11-07")
    }

    func testAMissedNightFallsBackAfterFortyHours() {
        // Last night on record began 04:00 on 5 Nov; at 23:00 on 6 Nov it is 43 h old.
        let last = night(day: "2026-11-05", end: "2026-11-05 11:00", asleepHours: 7)
        XCTAssertEqual(NoopCycleDay.key(latest: last, now: parse.date(from: "2026-11-06 23:00")!), "2026-11-06")
    }

    func testMidnightModeKeepsTheCalendarDay() {
        UserDefaults.standard.set(DayCycleMode.midnight.rawValue, forKey: DayCycleMode.storageKey)
        defer { UserDefaults.standard.removeObject(forKey: DayCycleMode.storageKey) }
        let last = night(day: "2026-11-06", end: "2026-11-06 11:32", asleepHours: 7.4)
        XCTAssertEqual(NoopCycleDay.key(latest: last, now: parse.date(from: "2026-11-07 02:40")!), "2026-11-07")
    }

    // MARK: - Any moment, from the stored sessions

    private func session(_ start: String, _ end: String) -> CachedSleepSession {
        CachedSleepSession(startTs: Int(parse.date(from: start)!.timeIntervalSince1970),
                           endTs: Int(parse.date(from: end)!.timeIntervalSince1970),
                           efficiency: nil, restingHr: nil, avgHrv: nil, stagesJSON: nil)
    }

    private func at(_ s: String) -> Date { parse.date(from: s)! }

    func testALateWorkoutOrCoffeeGoesOnTheDayStillOpen() {
        let nights = NoopCycleDay.Nights([session("2026-11-05 03:00", "2026-11-05 11:00"),
                                          session("2026-11-06 04:08", "2026-11-06 11:32")])
        XCTAssertEqual(nights.day(for: at("2026-11-07 01:15")), "2026-11-06")
        XCTAssertEqual(nights.day(for: at("2026-11-06 20:00")), "2026-11-06")
        // Earlier days follow the same rule: 01:00 on 6 Nov, before that night, was still 5 Nov.
        XCTAssertEqual(nights.day(for: at("2026-11-06 01:00")), "2026-11-05")
        XCTAssertEqual(nights.dayStart(for: at("2026-11-07 01:15")), at("2026-11-06 00:00"))
    }

    func testWaterAfterMidnightCountsAsTheLateHoursOfTheDayStillOpen() {
        // A late day: up 11:36, bed near 04:00. A glass at 00:30 is hour 24.5 of 14 Nov.
        NoopCycleDay.hold([session("2026-11-14 03:52", "2026-11-14 11:36")])
        defer { NoopCycleDay.hold([]) }
        XCTAssertEqual(NoopCycleDay.day(for: at("2026-11-15 00:30")), "2026-11-14")
        XCTAssertEqual(HydrationDay.hour(at("2026-11-15 00:30")), 24.5, accuracy: 1e-9)
        XCTAssertEqual(HydrationDay.hour(at("2026-11-14 12:00")), 12, accuracy: 1e-9)
    }

    func testWithNoNightOnRecordTheDayIsTheCalendarDay() {
        NoopCycleDay.hold([])
        XCTAssertEqual(NoopCycleDay.day(for: at("2026-11-15 00:30")), "2026-11-15")
        XCTAssertEqual(HydrationDay.hour(at("2026-11-15 00:30")), 0.5, accuracy: 1e-9)
    }

    func testPastTheUsualWakeTheNewDayBeginsBeforeTheNightSyncs() {
        // Up near 11:36 three days running; the 15 Nov night has not landed yet.
        let nights = NoopCycleDay.Nights([session("2026-11-12 03:50", "2026-11-12 11:30"),
                                          session("2026-11-13 04:00", "2026-11-13 11:40"),
                                          session("2026-11-14 03:52", "2026-11-14 11:36")])
        XCTAssertEqual(nights.day(for: at("2026-11-15 02:00")), "2026-11-14", "still up: the day stays open")
        XCTAssertEqual(nights.day(for: at("2026-11-15 11:20")), "2026-11-14", "before the usual wake")
        XCTAssertEqual(nights.day(for: at("2026-11-15 11:45")), "2026-11-15", "past the usual wake")
    }

    func testANightWorkersUsualWakeIsTheAfternoon() {
        let nights = NoopCycleDay.Nights([session("2026-11-12 08:00", "2026-11-12 15:00"),
                                          session("2026-11-13 08:10", "2026-11-13 15:05"),
                                          session("2026-11-14 07:55", "2026-11-14 14:55")])
        XCTAssertEqual(nights.day(for: at("2026-11-15 05:00")), "2026-11-14", "working through the night")
        XCTAssertEqual(nights.day(for: at("2026-11-15 15:30")), "2026-11-15")
    }

    func testWhatHappenedInTheNightIsKeptWithThatNight() {
        NoopCycleDay.hold([session("2026-11-12 23:30", "2026-11-13 07:00"), session("2026-11-13 23:30", "2026-11-14 07:05"),
                           session("2026-11-14 23:40", "2026-11-15 07:00")])
        defer { NoopCycleDay.hold([]) }
        // Told in the morning: the night that began on the 14th, with no time of its own.
        let told = NoopCycleDay.filing("nightNoise", at: at("2026-11-15 08:30"))
        XCTAssertEqual(told.day, "2026-11-14")
        XCTAssertNil(told.start)
        // Tapped at 03:00 in the next night: that night, at its time.
        let tapped = NoopCycleDay.filing("nightNoise", at: at("2026-11-16 03:00"))
        XCTAssertEqual(tapped.day, "2026-11-15")
        XCTAssertEqual(tapped.start, Int(at("2026-11-16 03:00").timeIntervalSince1970))
        // Everything else keeps the day it is tapped on.
        XCTAssertEqual(NoopCycleDay.filing("magnesium", at: at("2026-11-15 08:30")).day, "2026-11-15")
    }

    func testTooFewNightsMakeNoGuess() {
        let nights = NoopCycleDay.Nights([session("2026-11-14 03:52", "2026-11-14 11:36")])
        XCTAssertNil(nights.usualWake)
        XCTAssertEqual(nights.day(for: at("2026-11-15 12:00")), "2026-11-14")
    }

    func testTheOnboardingAnswerStandsInForTheFirstNights() {
        // One night on record; the onboarding answer put the awake band's start at 11:00.
        let nights = NoopCycleDay.Nights([session("2026-11-14 03:52", "2026-11-14 10:30")], seedWake: 11 * 60)
        XCTAssertEqual(nights.usualWake, 11 * 60)
        XCTAssertEqual(nights.day(for: at("2026-11-15 10:50")), "2026-11-14")
        XCTAssertEqual(nights.day(for: at("2026-11-15 11:05")), "2026-11-15")
    }

    func testANightShiftDayRunsFromSleepToSleep() {
        let nights = NoopCycleDay.Nights([session("2026-11-06 08:00", "2026-11-06 15:00")])
        XCTAssertEqual(nights.day(for: at("2026-11-07 05:00")), "2026-11-06")
    }

    func testTheNextNightStartsTheNextDay() {
        let nights = NoopCycleDay.Nights([session("2026-11-06 04:00", "2026-11-06 11:00"),
                                          session("2026-11-07 04:21", "2026-11-07 11:01")])
        XCTAssertEqual(nights.day(for: at("2026-11-07 12:00")), "2026-11-07")
    }

    func testFragmentsOfOneNightCountOnce() {
        // A night in two pieces: the day's start is the first piece, not the second.
        let nights = NoopCycleDay.Nights([session("2026-11-05 03:00", "2026-11-05 05:00"),
                                          session("2026-11-05 05:20", "2026-11-05 11:00")])
        XCTAssertEqual(nights.day(for: at("2026-11-06 18:00")), "2026-11-05")    // 39 h after 03:00
        XCTAssertEqual(nights.day(for: at("2026-11-06 19:30")), "2026-11-06")    // past 40 h
    }

    // MARK: - A nap on a shift opens no day (S42)

    /// Three day sleeps of a night worker, 08:00 to 15:00, and `more`.
    private func shiftSleeps(_ more: [CachedSleepSession]) -> [CachedSleepSession] {
        ["2026-11-12", "2026-11-13", "2026-11-14"].map { session("\($0) 08:00", "\($0) 15:00") } + more
    }

    func testANapOnAShiftKeepsTheShiftsDay() {
        let nap = session("2026-11-15 02:30", "2026-11-15 03:45")
        let onShift = NoopCycleDay.Nights(shiftSleeps([nap]))
        XCTAssertEqual(onShift.napDates, ["2026-11-15"])
        XCTAssertEqual(onShift.day(for: at("2026-11-15 05:00")), "2026-11-14")
        let after = NoopCycleDay.Nights(shiftSleeps([nap, session("2026-11-15 08:30", "2026-11-15 15:00")]))
        XCTAssertEqual(after.napDates, [])
        XCTAssertEqual(after.day(for: at("2026-11-15 15:30")), "2026-11-15")
    }

    /// Known limit: two hours or more in bed counts as a sleep of its own.
    func testANapOverTwoHoursOpensTheDay() {
        let nights = NoopCycleDay.Nights(shiftSleeps([session("2026-11-15 02:30", "2026-11-15 04:35")]))
        XCTAssertEqual(nights.day(for: at("2026-11-15 05:00")), "2026-11-15")
    }

    /// After a missed night a short sleep is all there is: 90 minutes ending 45 hours after the last night.
    func testAShortSleepAfterAMissedNightOpensItsDay() {
        let nights = NoopCycleDay.Nights([session("2026-11-13 08:00", "2026-11-13 15:00"),
                                          session("2026-11-15 10:30", "2026-11-15 12:00")])
        XCTAssertEqual(nights.napDates, [])
        XCTAssertEqual(nights.day(for: at("2026-11-15 13:00")), "2026-11-15")
    }

    /// A night broken into pieces under two hours each is still a night: short wakes between them join it.
    func testABrokenNightStillOpensTheDay() {
        let nights = NoopCycleDay.Nights([session("2026-11-13 23:00", "2026-11-14 07:00"),
                                          session("2026-11-15 00:00", "2026-11-15 01:40"),
                                          session("2026-11-15 02:10", "2026-11-15 03:50"),
                                          session("2026-11-15 04:20", "2026-11-15 06:00")])
        XCTAssertEqual(nights.napDates, [])
        XCTAssertEqual(nights.day(for: at("2026-11-15 08:00")), "2026-11-15")
    }

    /// An ordinary sleeper's one night under two hours: a nap until the usual wake, then the night, whose day
    /// lasts past midnight like any other.
    func testAShortNightHoldsItsDayUntilTheNextUsualWake() {
        let nights = NoopCycleDay.Nights([session("2026-11-11 23:00", "2026-11-12 07:00"), session("2026-11-12 23:00", "2026-11-13 07:00"),
                                          session("2026-11-13 23:00", "2026-11-14 07:00"), session("2026-11-15 01:00", "2026-11-15 02:45")])
        XCTAssertEqual(nights.day(for: at("2026-11-15 04:00")), "2026-11-14")
        XCTAssertEqual(nights.day(for: at("2026-11-15 10:00")), "2026-11-15")
        XCTAssertEqual(nights.day(for: at("2026-11-16 00:30")), "2026-11-15")
        XCTAssertEqual(nights.day(for: at("2026-11-16 07:30")), "2026-11-16")
        XCTAssertEqual(nights.turn(after: at("2026-11-15 10:00")), at("2026-11-16 07:00"))
    }

    /// The scoring pass hands the same night in twice, held and just scored: still the night the pages see.
    func testANightHandedInTwiceIsReadTheSame() {
        let broken = [session("2026-11-15 01:00", "2026-11-15 01:40"), session("2026-11-15 02:00", "2026-11-15 02:40"),
                      session("2026-11-15 03:00", "2026-11-15 03:40")]
        XCTAssertEqual(NoopCycleDay.Nights(shiftSleeps(broken)).napDates, [])
        XCTAssertEqual(NoopCycleDay.Nights(shiftSleeps(broken + broken)).napDates, [])
        let nap = session("2026-11-15 02:30", "2026-11-15 03:45")
        XCTAssertEqual(NoopCycleDay.Nights(shiftSleeps([nap, nap])).napDates, ["2026-11-15"])
    }

    /// A sleep the wearer removed or shortened counts for the plan as they left it.
    func testTheScoringPassLeavesOutWhatTheWearerRemovedOrEdited() {
        let found = session("2026-11-15 02:00", "2026-11-15 04:30")
        XCTAssertEqual(IntelligenceEngine.keptSleep([found], edited: [], dismissed: []), [found])
        XCTAssertEqual(IntelligenceEngine.keptSleep([found], edited: [], dismissed: [(found.startTs, found.endTs)]), [])
        XCTAssertEqual(IntelligenceEngine.keptSleep([found], edited: [session("2026-11-15 02:30", "2026-11-15 03:30")],
                                                    dismissed: []), [])
    }

    // MARK: - The night the bedtime plan is for (S42)

    private func rows(_ minutes: [String: Double]) -> [(day: String, totalSleepMin: Double?)] {
        minutes.sorted { $0.key < $1.key }.map { (day: $0.key, totalSleepMin: $0.value) }
    }

    func testThePlanStaysOnTheSleepAheadAllShift() {
        let slept = ["2026-11-12": 400.0, "2026-11-13": 400, "2026-11-14": 400]
        let shift = NoopCycleDay.Nights(shiftSleeps([]))
        XCTAssertEqual(shift.comingNight(after: rows(slept), now: at("2026-11-15 05:00")), "2026-11-15")
        let nap = session("2026-11-15 02:30", "2026-11-15 03:45")
        let napped = NoopCycleDay.Nights(shiftSleeps([nap]))
        XCTAssertEqual(napped.comingNight(after: rows(slept.merging(["2026-11-15": 70]) { $1 }), now: at("2026-11-15 05:00")),
                       "2026-11-15")
        let landed = NoopCycleDay.Nights(shiftSleeps([nap, session("2026-11-15 08:30", "2026-11-15 15:00")]))
        XCTAssertEqual(landed.comingNight(after: rows(slept.merging(["2026-11-15": 380]) { $1 }), now: at("2026-11-15 15:30")),
                       "2026-11-16")
    }

    func testMidnightModePlansTheSameNightAsBefore() {
        UserDefaults.standard.set(DayCycleMode.midnight.rawValue, forKey: DayCycleMode.storageKey)
        defer { UserDefaults.standard.removeObject(forKey: DayCycleMode.storageKey) }
        let nights = NoopCycleDay.Nights([session("2026-11-13 23:00", "2026-11-14 07:00")])
        XCTAssertEqual(nights.comingNight(after: rows(["2026-11-14": 450]), now: at("2026-11-15 00:30")), "2026-11-15")
    }

    func testNoNightsMeansTheCalendar() {
        XCTAssertEqual(NoopCycleDay.Nights([]).day(for: at("2026-11-07 01:00")), "2026-11-07")
    }

    func testMidnightModeFilesByTheCalendar() {
        UserDefaults.standard.set(DayCycleMode.midnight.rawValue, forKey: DayCycleMode.storageKey)
        defer { UserDefaults.standard.removeObject(forKey: DayCycleMode.storageKey) }
        let nights = NoopCycleDay.Nights([session("2026-11-06 04:08", "2026-11-06 11:32")])
        XCTAssertEqual(nights.day(for: at("2026-11-07 01:15")), "2026-11-07")
    }

    func testPagerNeverShowsTodaysDayTwice() {
        var stored = 0
        let raw = Binding(get: { stored }, set: { stored = $0 })
        let step = NoopCycleDay.stepping(raw, shift: 1)
        step.wrappedValue = 1          // back from Today
        XCTAssertEqual(stored, 2)      // lands on the day before Today's day
        step.wrappedValue = 3          // back again
        XCTAssertEqual(stored, 3)
        step.wrappedValue = 2          // forward
        XCTAssertEqual(stored, 2)
        step.wrappedValue = 1          // forward onto Today's own day
        XCTAssertEqual(stored, 0)      // is Today
    }

    func testPagerUnchangedWhenTheCycleMatchesTheCalendar() {
        var stored = 0
        let raw = Binding(get: { stored }, set: { stored = $0 })
        let step = NoopCycleDay.stepping(raw, shift: 0)
        step.wrappedValue = 1
        XCTAssertEqual(stored, 1)
        step.wrappedValue = 0
        XCTAssertEqual(stored, 0)
    }

    /// The calendar sheet marks the day Today shows: at 01:00 on the 10th, with the cycle still on the 9th,
    /// offset 0 is the 9th, a tap on the 9th or the 10th opens Today, and a tap on the 8th opens the 8th.
    func testCalendarSheetMarksTheCycleDay() {
        let now = at("2026-12-10 01:00")
        let day = { (key: String) in NoopCycleDay.date(key)! }
        XCTAssertEqual(NoopCycleDay.pagerDate(offset: 0, shift: 1, now: now), day("2026-12-09"))
        XCTAssertEqual(NoopCycleDay.pagerDate(offset: 2, shift: 1, now: now), day("2026-12-08"))
        XCTAssertEqual(NoopCycleDay.pagerOffset(for: day("2026-12-10"), shift: 1, now: now), 0)
        XCTAssertEqual(NoopCycleDay.pagerOffset(for: day("2026-12-09"), shift: 1, now: now), 0)
        XCTAssertEqual(NoopCycleDay.pagerOffset(for: day("2026-12-08"), shift: 1, now: now), 2)
    }

    /// With the cycle on the calendar day, offsets count from the calendar date as before.
    func testCalendarSheetUnchangedWhenTheCycleMatchesTheCalendar() {
        let now = at("2026-12-10 12:00")
        let day = { (key: String) in NoopCycleDay.date(key)! }
        XCTAssertEqual(NoopCycleDay.pagerDate(offset: 0, shift: 0, now: now), day("2026-12-10"))
        XCTAssertEqual(NoopCycleDay.pagerDate(offset: 1, shift: 0, now: now), day("2026-12-09"))
        XCTAssertEqual(NoopCycleDay.pagerOffset(for: day("2026-12-10"), shift: 0, now: now), 0)
        XCTAssertEqual(NoopCycleDay.pagerOffset(for: day("2026-12-09"), shift: 0, now: now), 1)
    }

    /// Sleep's sheet marks the night the page shows: at 14:00 on the 11th with no night yet for the 11th,
    /// Sleep's day 0 is the 10th's night, so the sheet marks the 10th and a tap on it opens day 0.
    func testSleepCalendarMarksTheNightTheSleepPageShows() {
        let now = at("2026-12-11 14:00")
        let day = { (key: String) in NoopCycleDay.date(key)! }
        func record(_ slots: [NoopRestRecord.Night?]) -> NoopRestRecord {
            var r = NoopRestRecord(phase: .ready, slots: slots, latest: slots.compactMap { $0 }.last, needMin: 480, needNights: 0)
            r.current = NoopRestRecord.current(r.latest, now: now)
            return r
        }
        let tenth = night(day: "2026-12-10", end: "2026-12-10 07:00", asleepHours: 7)
        let eleventh = night(day: "2026-12-11", end: "2026-12-11 07:00", asleepHours: 7)
        let lagging = record([nil, nil, nil, nil, nil, tenth, nil])
        XCTAssertEqual(lagging.todayLag, 1)
        XCTAssertEqual(NoopCycleDay.pagerDate(offset: 0, shift: lagging.todayLag, now: now), day("2026-12-10"))
        XCTAssertEqual(NoopCycleDay.pagerOffset(for: day("2026-12-10"), shift: lagging.todayLag, now: now), 0)
        XCTAssertEqual(NoopCycleDay.pagerOffset(for: day("2026-12-09"), shift: lagging.todayLag, now: now), 2)
        // Today holds a night, or the week holds none: the sheet counts from the calendar date.
        XCTAssertEqual(record([nil, nil, nil, nil, nil, tenth, eleventh]).todayLag, 0)
        XCTAssertEqual(record(Array(repeating: nil, count: 7)).todayLag, 0)
        // A night past the 40-hour cap is not today's: day 0 stays on the calendar date.
        let eighth = night(day: "2026-12-08", end: "2026-12-08 07:00", asleepHours: 7)
        XCTAssertEqual(record([nil, nil, nil, eighth, nil, nil, nil]).todayLag, 0)
    }

    /// A record read at 23:50 on the 9th and shown at 00:10 on the 10th still holds the 9th: its lag counts
    /// from its own day, so the date over it says the 9th, not the 10th.
    func testARecordReadBeforeMidnightKeepsItsDateAfterIt() {
        var record = NoopDayRecord()
        record.cycleDay = NoopCycleDay.date("2026-12-09")
        XCTAssertEqual(record.cycleShift(at: parse.date(from: "2026-12-09 23:50")!), 0)
        let after = parse.date(from: "2026-12-10 00:10")!
        XCTAssertEqual(record.cycleShift(at: after), 1)
        XCTAssertEqual(NoopCycleDay.pagerDate(offset: 0, shift: record.cycleShift(at: after), now: after), NoopCycleDay.date("2026-12-09"))
        // A past day's record has no present cycle.
        XCTAssertEqual(NoopDayRecord().cycleShift(at: after), 0)
    }

    /// A key reads as that day's local midnight; anything not a real yyyy-MM-dd day reads as nil.
    func testDateReadsAKeyAsLocalMidnight() {
        let date = NoopCycleDay.date("2026-11-29")
        XCTAssertEqual(date, Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 29)))
        XCTAssertEqual(date.map(Repository.localDayKey), "2026-11-29")
        XCTAssertNil(NoopCycleDay.date("2026-02-30"))
        XCTAssertNil(NoopCycleDay.date("2026-11-2"))
        XCTAssertNil(NoopCycleDay.date("yesterday"))
    }
}
#endif
