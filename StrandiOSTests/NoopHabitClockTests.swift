#if os(iOS)
import XCTest
import StrandAnalytics
@testable import NOOP_Staging

/// What Today's time-of-day cards remember (`NoopHabitClock`), and their order in the stack. When each card shows is
/// tested in StrandAnalytics (`DayCardTimingTests`, `HabitClockTests`).
final class NoopHabitClockTests: XCTestCase {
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
    private func card() -> String { "test-\(UUID().uuidString)" }

    func testPutAwayCountsOnceADayAndDoingItStartsAgain() {
        let card = card()
        NoopHabitClock.putAway(card)
        NoopHabitClock.putAway(card)
        XCTAssertEqual(NoopHabitClock.putAways(card).count, 1)
        NoopHabitClock.putAway(card, now: Date().addingTimeInterval(86_400))
        XCTAssertEqual(NoopHabitClock.putAways(card).count, 2)
        NoopHabitClock.acted(card)
        XCTAssertEqual(NoopHabitClock.putAways(card).count, 0)
        XCTAssertEqual(NoopHabitClock.shift(card), 0)
        XCTAssertEqual(NoopHabitClock.outcomes(card)[NoopHabitClock.dayKey()], "p", "put away, then done later")
        let fresh = self.card()
        NoopHabitClock.acted(fresh)
        XCTAssertEqual(NoopHabitClock.outcomes(fresh)[NoopHabitClock.dayKey()], "a")
    }

    func testUndoTakesThePutAwayBack() {
        let card = card()
        NoopHabitClock.putAway(card)
        NoopHabitClock.undoPutAway(card)
        XCTAssertEqual(NoopHabitClock.putAways(card).count, 0)
        XCTAssertTrue(NoopHabitClock.outcomes(card).isEmpty)
    }

    func testAnOfferComesOnOneDayOnly() {
        let card = card(), tomorrow = Date().addingTimeInterval(86_400)
        XCTAssertTrue(NoopHabitClock.offerIsDue(card))
        NoopHabitClock.offerSeen(card)
        XCTAssertTrue(NoopHabitClock.offerIsDue(card), "all of its first day")
        XCTAssertFalse(NoopHabitClock.offerIsDue(card, now: tomorrow))
    }

    func testAPutAwayDayWeighsMostInTheHabit() {
        let card = card()
        NoopHabitClock.putAway(card)
        let samples = [HabitClock.Sample(day: NoopHabitClock.day(), minute: 420), HabitClock.Sample(day: day(-300), minute: 420)]
        XCTAssertEqual(NoopHabitClock.boost(card)(samples).map(\.boost), [2, 1])
    }

    func testAlarmCardTrainsOnAlarmNightsWhenThereAreEnough() throws {
        // Alarm nights (Mon to Thu) to bed at 23:00; the other nights at 01:30.
        let samples = (1...14).map { d -> HabitClock.Sample in
            let wd = cal.component(.weekday, from: day(-d))
            return .init(day: day(-d), minute: (2...5).contains(wd) ? 1380 : 1530)
        }
        let alarm = Set((1...14).map { day(-$0) }.filter { (2...5).contains(cal.component(.weekday, from: $0)) }
            .map { Repository.localDayKey($0) })
        let kept = NoopHabitClock.onAlarmNights(samples, nights: alarm)
        XCTAssertTrue(kept.allSatisfy { $0.minute == 1380 })
        XCTAssertEqual(NoopHabitClock.onAlarmNights(samples, nights: Set(alarm.sorted().prefix(3))).count, 14,
                       "three alarm nights are too few: every night")
    }

    func testAlarmSetForTomorrowIsAnAlarmNight() {
        let now = Date()
        let wake = Calendar.current.date(byAdding: .hour, value: 10, to: now)!
        NoopHabitClock.noteAlarm(wake: wake, now: now)
        let evening = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: wake))!
        XCTAssertTrue(NoopHabitClock.alarmNights.contains(Repository.localDayKey(evening)))
    }

    func testStackRanksTheOpenWindowFirst() {
        let now = at(0, 22)
        typealias R = NoopTodayStack.Ranked
        let cards = [R(id: "backup", closes: nil, dueToday: false), R(id: "bug", closes: nil, dueToday: false),
                     R(id: "weigh-in", closes: at(0, 11), dueToday: true), R(id: "full-day", closes: nil, dueToday: true),
                     R(id: "stacks", closes: at(0, 23, 30), dueToday: false), R(id: "alarm", closes: at(0, 23), dueToday: false)]
        // Arrival times: the backup came last, the alarm first. The weigh-in window has closed: a task for today.
        let arrivals: [String: Double] = ["backup": 900, "bug": 800, "weigh-in": 700, "full-day": 600, "stacks": 500,
                                          "alarm": 400]
        XCTAssertEqual(NoopTodayStack.rank(cards, arrivals: arrivals, now: now),
                       ["alarm", "stacks", "weigh-in", "full-day", "backup", "bug"])
    }

    /// The day's moments keep their order: water always gives way.
    func testTheDaysMomentsPutWaterLast() {
        var cards = NoopDayCards()
        XCTAssertTrue(cards.due.isEmpty)
        let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        cards.water = .init(behindMl: 400, drankMl: 500, needMl: 2500, glassMl: 250, closes: noon)
        cards.caffeine = noon.addingTimeInterval(3 * 3600)
        cards.before = .init(name: nil, at: noon.addingTimeInterval(2 * 3600))
        XCTAssertEqual(cards.due.sorted { $0.window.to < $1.window.to }.map(\.id), ["workout.before", "caffeine", "water"])
    }

    @MainActor func testACardIsSwitchedOffAndOn() {
        let cards = NoopTimedCards.shared, was = cards.isOn(.water)
        cards.toggle(.water)
        XCTAssertEqual(cards.isOn(.water), !was)
        XCTAssertEqual(UserDefaults.standard.stringArray(forKey: NoopTimedCards.offKey)?.contains("water"), was)
        cards.toggle(.water)
        XCTAssertEqual(cards.isOn(.water), was)
    }
}
#endif
