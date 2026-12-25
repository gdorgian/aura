import XCTest
@testable import StrandAnalytics

/// How a habit's time is learned (`HabitClock`), on made-up histories.
final class HabitClockTests: XCTestCase {
    private func calendar(_ zone: String = "Europe/Athens") -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }
    private lazy var cal = calendar()

    /// Wednesday 16 Dec 2026 at `hour:minute`, moved `days` days.
    private func at(_ days: Int, _ hour: Int, _ minute: Int = 0, in c: Calendar? = nil) -> Date {
        let c = c ?? cal
        let base = c.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: hour, minute: minute))!
        return c.date(byAdding: .day, value: days, to: base)!
    }
    private func day(_ days: Int) -> Date { cal.startOfDay(for: at(days, 12)) }
    private func today(_ days: Int = 0, workout: Bool = false) -> HabitClock.Day {
        .init(day: day(days), weekend: cal.isDateInWeekend(day(days)), workout: workout)
    }
    private func past(workouts: Set<Date> = []) -> [HabitClock.Day] {
        HabitClock.days(before: day(0), workouts: workouts, calendar: cal)
    }
    private func learn(_ samples: [HabitClock.Sample], days: [HabitClock.Day]? = nil, today d: HabitClock.Day? = nil) -> HabitClock.Window? {
        HabitClock.learn(samples, days: days ?? past(), today: d ?? today())
    }

    func testFourDaysMakeAHabitAndAnOldOneIsOver() {
        XCTAssertNil(learn((1...3).map { .init(day: day(-$0), minute: 420) }))
        XCTAssertEqual(learn((1...4).map { .init(day: day(-$0), minute: 420) })?.usual, 420)
        XCTAssertNil(learn((11...14).map { .init(day: day(-$0), minute: 420) }))
    }

    func testWeekendIsLearnedApartOnlyWhenItDiffers() {
        let samples = (1...14).map { HabitClock.Sample(day: day(-$0), minute: cal.isDateInWeekend(day(-$0)) ? 570 : 420) }
        XCTAssertEqual(learn(samples)?.usual, 420)
        XCTAssertEqual(learn(samples, today: today(3))?.usual, 570, "Saturday")
        let close = samples.map { HabitClock.Sample(day: $0.day, minute: $0.minute == 570 ? 440 : 420) }
        XCTAssertEqual(learn(close, today: today(3))?.usual, 420)
    }

    func testWorkoutDaysAreLearnedApart() {
        let gym = Set((1...14).filter { $0 % 2 == 0 }.map { day(-$0) })
        let samples = (1...14).map { HabitClock.Sample(day: day(-$0), minute: gym.contains(day(-$0)) ? 1080 : 480) }
        XCTAssertEqual(learn(samples, days: past(workouts: gym), today: today(workout: true))?.usual, 1080)
        XCTAssertEqual(learn(samples, days: past(workouts: gym))?.usual, 480)
    }

    func testDoneLaterThanTheCardMovesTheTime() {
        let base = (4...9).map { HabitClock.Sample(day: day(-$0), minute: 420) }
        XCTAssertEqual(learn(base + (1...3).map { .init(day: day(-$0), minute: 480) })?.usual, 420)
        XCTAssertEqual(learn(base + (1...3).map { .init(day: day(-$0), minute: 480, boost: 2) })?.usual, 480)
    }

    func testALooserHabitHasAWiderWindowNeverNone() throws {
        let w = try XCTUnwrap(learn((1...10).map { .init(day: day(-$0), minute: 420) }))
        XCTAssertEqual([w.from, w.to], [405, 450])
        XCTAssertFalse(w.loose)
        let loose = try XCTUnwrap(learn([360, 480, 600, 720, 420, 660, 540, 780, 390, 750].enumerated()
            .map { .init(day: day(-($0.offset + 1)), minute: $0.element) }))
        XCTAssertTrue(loose.loose)
        XCTAssertGreaterThan(loose.to - loose.from, 200)
    }

    func testATripMovesTheCardWithTheWake() throws {
        // At home up at 7:00 and weighing in at 7:15; now in Tokyo, 7 h ahead, up at 7:00 there.
        let tokyo = calendar("Asia/Tokyo")
        let nights = (1...8).map { (start: at(-$0 - 1, 23), wake: at(-$0, 7)) } + [(start: at(-1, 23, in: tokyo), wake: at(0, 7, in: tokyo))]
        func open(_ hour: Int, _ minute: Int, synced: Bool = true) -> Bool {
            let p = DayCardTiming.Person(now: at(0, hour, minute, in: tokyo), nights: synced ? nights : Array(nights.dropLast()),
                                         bedtime: 1380, wake: 420, calendar: tokyo)
            return DayCardTiming.weighIn(timed: (1...8).map { at(-$0, 7, 15) }, all: [at(-1, 7, 15)], hasScale: false, person: p)?.isOpen(p.now) == true
        }
        XCTAssertTrue(open(7, 20))
        XCTAssertFalse(open(14, 15), "7:15 at home")
        XCTAssertFalse(open(14, 15, synced: false), "before today's wake has synced")
    }

    func testTheRhythmAfterPutAways() {
        XCTAssertEqual(HabitClock.shift(putAway: 1, last: day(-1), today: day(0), calendar: cal), 0)
        XCTAssertEqual(HabitClock.shift(putAway: 2, last: day(-1), today: day(0), calendar: cal), 30)
        XCTAssertNil(HabitClock.shift(putAway: 3, last: day(-1), today: day(0), calendar: cal))
        XCTAssertEqual(HabitClock.shift(putAway: 3, last: day(-2), today: day(0), calendar: cal), 30)
        XCTAssertNil(HabitClock.shift(putAway: 5, last: day(-6), today: day(0), calendar: cal))
        XCTAssertEqual(HabitClock.shift(putAway: 5, last: day(-7), today: day(0), calendar: cal), 30)
    }

    func testTimesAcrossMidnightStayOnTheirEvening() {
        let p = HabitClock.place(at(0, 0, 30), dayStart: 720, calendar: cal)
        XCTAssertEqual(p.minute, 1470)
        XCTAssertEqual(p.day, day(-1))
        XCTAssertEqual(HabitClock.date(1470, on: day(-1), calendar: cal), at(0, 0, 30))
    }
}
