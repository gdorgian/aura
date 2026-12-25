import XCTest
@testable import StrandAnalytics

/// The ten rules of Sober's notices (design 7.2), their defaults, and the days that are not nine to five.
final class SoberNoticePlanTests: XCTestCase {
    private typealias Plan = SoberNoticePlan

    private func calendar(_ zone: String = "Europe/Athens") -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        c.firstWeekday = 2
        return c
    }

    /// Wednesday 16 December 2026 unless another day is given; an hour past 24 is the day after.
    private func at(_ hour: Int, _ minute: Int = 0, day: Int = 16, month: Int = 12, year: Int = 2026) -> Date {
        calendar().date(from: DateComponents(year: year, month: month, day: day + hour / 24, hour: hour % 24, minute: minute))!
    }

    private func counter(_ id: String = "a", since: Date? = nil, asks: Bool = true, hard: Int? = nil, moments: [Date] = [], slips: Set<String> = [],
                         lastSlip: Date? = nil, named: [Plan.Pool: [String]] = [:]) -> Plan.Counter {
        let from = Int((since ?? at(9, day: 1, month: 11)).timeIntervalSince1970)
        return .init(id: id, since: from, asks: asks, weekday: hard, weekend: hard, moments: moments, slipDays: slips,
                     chip: .init(id: id, since: from, lastSlip: lastSlip.map { Int($0.timeIntervalSince1970) }, knownUntil: from), named: named)
    }

    /// Everything on, plenty of lines, Aura opened today at noon.
    private func input(_ counters: [Plan.Counter], on: Set<Plan.Kind> = Set(Plan.Kind.allCases)) -> Plan.Input {
        var i = Plan.Input()
        i.counters = counters
        i.on = on
        i.opened = at(12)
        for pool in Plan.Pool.allCases { i.lines[pool] = (0..<14).map { "\(pool.rawValue).\($0)" } }
        return i
    }

    private func wakes(_ minute: Int) -> [Int: Int] { Dictionary(uniqueKeysWithValues: (1...7).map { ($0, minute) }) }

    private func plan(_ i: Plan.Input, _ now: Date, _ c: Calendar? = nil) -> [Plan.Sent] { Plan.plan(i, now: now, calendar: c ?? calendar()) }

    private func sent(_ kind: Plan.Kind, _ at: Date, line: String = "x", ref: String? = nil, until: Date? = nil, opened: Bool = false) -> Plan.Sent {
        .init(kind: kind, id: "a", ref: ref ?? "\(kind.rawValue)-\(at.timeIntervalSince1970)", line: line, at: at, until: until, opened: opened)
    }

    // MARK: When each goes

    func testTheTimesOfTheList() {
        let slip = counter(slips: ["2026-12-15"], lastSlip: at(20, day: 15))
        XCTAssertEqual(plan(input([slip], on: [.after]), at(7)).map(\.at), [at(10)])
        XCTAssertEqual(plan(input([counter(hard: 18)], on: [.hard]), at(12)).map(\.at), [at(17, 40), at(17, 40, day: 17)])
        XCTAssertEqual(plan(input([counter()], on: [.morning]), at(6)).map(\.at), [at(8), at(8, day: 17)])
        XCTAssertEqual(plan(input([counter()], on: [.evening]), at(12)).map(\.at), [at(21), at(21, day: 17)])
        var goal = input([], on: [.planned])
        goal.goals = [.init(id: "g", hours: ["2026-12-16": 20])]
        XCTAssertEqual(plan(goal, at(12)).map(\.at), [at(19)])
        var week = input([counter()], on: [.weekly])
        week.weekly = true
        week.opened = at(12, day: 19)
        XCTAssertEqual(plan(week, at(12, day: 19)).map(\.at), [at(18, day: 20)])
        week.weekly = false
        XCTAssertEqual(plan(week, at(12, day: 19)), [])
    }

    func testLearnedNightsAndSetTimes() {
        var i = input([counter()], on: [.morning, .evening])
        i.wakes = wakes(6 * 60)
        i.need = 465
        // Up at 06:00, in bed by 22:00: half an hour after the one, an hour before the other.
        XCTAssertEqual(plan(i, at(5)).prefix(2).map(\.at), [at(6, 30), at(21)])
        (i.morningAt, i.eveningAt) = (7 * 60, 20 * 60)
        XCTAssertEqual(plan(i, at(5)).prefix(2).map(\.at), [at(7), at(20)])
        // Set inside the quiet hours: at their edge.
        (i.morningAt, i.eveningAt) = (5 * 60, 23 * 60)
        XCTAssertEqual(plan(i, at(5)).prefix(2).map(\.at), [at(6), at(21, 20)])
    }

    func testNothingThatIsOffGoes() {
        for kind in Plan.Kind.allCases {
            var i = input([counter(hard: 18, slips: ["2026-12-15"])], on: Set(Plan.Kind.allCases).subtracting([kind]))
            i.weekly = true
            XCTAssertFalse(plan(i, at(7)).contains { $0.kind == kind }, kind.rawValue)
        }
    }

    // MARK: The rules

    func testAtMostTwoADayAcrossThreeCountersAndTheFirstOfTheListGoFirst() {
        var i = input([counter("a", hard: 13, slips: ["2026-12-15"], lastSlip: at(20, day: 15)), counter("b", hard: 17), counter("c", hard: 21)])
        i.goals = [.init(id: "g", hours: ["2026-12-16": 19, "2026-12-17": 19])]
        let all = plan(i, at(6))
        XCTAssertEqual(all.filter { $0.at < at(24) }.map(\.kind), [.after, .hard])
        XCTAssertEqual(all.filter { $0.at >= at(24) && $0.at < at(48) }.count, 2)
        // One that went today counts too.
        i.sent = [sent(.morning, at(8)), sent(.hard, at(12, 40))]
        XCTAssertTrue(plan(i, at(13)).allSatisfy { $0.at >= at(24) })
    }

    func testNeverForAJobAlreadyDone() {
        var i = input([counter()], on: [.morning, .evening])
        i.promised = ["2026-12-16"]
        i.answered = ["2026-12-16"]
        XCTAssertEqual(plan(i, at(7, 10)).map(\.at), [at(8, day: 17), at(21, day: 17)])
        // An urge logged just before the hours, or in them.
        XCTAssertEqual(plan(input([counter(hard: 18, moments: [at(17, 10)])], on: [.hard]), at(17, 15)).map(\.at), [at(17, 40, day: 17)])
        // The morning's card has said what the day after says.
        var after = input([counter(slips: ["2026-12-15"])], on: [.after])
        after.promised = ["2026-12-16"]
        XCTAssertEqual(plan(after, at(7, 10)), [])
    }

    func testAtLeastThreeHoursApart() {
        let i = input([counter(hard: 11)], on: [.hard, .morning])
        // The warning at 10:40 keeps the morning's away: 08:00 is too close, and later would be noon.
        XCTAssertEqual(plan(i, at(6)).map(\.kind), [.hard, .hard])
        var late = input([counter(hard: 20)], on: [.hard, .evening])
        late.eveningAt = 21 * 60
        let two = plan(late, at(12)).map(\.at)
        XCTAssertEqual(two.first, at(19, 40))
        for (a, b) in zip(two, two.dropFirst()) { XCTAssertGreaterThanOrEqual(b.timeIntervalSince(a), 3 * 3_600) }
    }

    func testAWindowAtNightWarnsBeforeTheQuietHours() {
        // Nights not learned: quiet from 22:00 to 07:00.
        XCTAssertEqual(plan(input([counter(hard: 23)], on: [.hard]), at(12)).first?.at, at(21, 50))
        XCTAssertEqual(plan(input([counter(hard: 1)], on: [.hard]), at(12)).first?.at, at(21, 50))
        // Waking into the hours: at waking, not the evening before.
        XCTAssertEqual(plan(input([counter(hard: 7)], on: [.hard]), at(12)).map(\.at), [at(7, day: 17)])
    }

    func testNothingComesInTheQuietHours() {
        for hour in 0..<24 {
            for wake in stride(from: 0, to: 1_440, by: 90) {
                var i = input([counter(hard: hour, slips: ["2026-12-15", "2026-12-16"])])
                i.wakes = wakes(wake)
                i.morningAt = 3 * 60
                for s in plan(i, at(12)) {
                    let inside = (-1...20).contains { back in
                        let start = calendar().date(byAdding: .day, value: back, to: at(0))!
                        let h = Plan.hours(on: start, wakes: i.wakes, need: i.need, calendar: calendar())
                        return s.at >= HabitClock.date(h.from, on: start, calendar: calendar()) && s.at < HabitClock.date(h.to, on: start, calendar: calendar())
                    }
                    XCTAssertTrue(inside, "\(s.kind) at \(s.at), awake from \(wake)")
                }
            }
        }
    }

    func testThreeDaysWithoutAnOpeningAreSilentButForOneChip() {
        // Thirty days on the 20th, sixty a month later.
        let c = counter(since: at(12, day: 20, month: 11), hard: 18)
        var i = input([c])
        i.opened = at(12, day: 16)
        let quiet = plan(i, at(12, day: 19))
        XCTAssertEqual(quiet.map(\.kind), [.chip])
        XCTAssertEqual(quiet.first?.at, at(12, day: 20))
        // It came, and nothing more does.
        i.sent = quiet
        XCTAssertEqual(plan(i, at(12, day: 25)), [])
        // Nor anything before the first opening is known.
        i.opened = nil
        XCTAssertEqual(plan(i, at(12, day: 19)), [])
        // A chip of fewer days stays silent.
        var young = input([counter(since: at(12, day: 13))])
        young.opened = at(13, day: 16)
        XCTAssertFalse(plan(young, at(13, day: 19)).contains { $0.at < at(0, day: 30) })
    }

    func testThreeWarningsUnopenedPauseIt() {
        let days = [13, 14, 15]
        var i = input([counter(hard: 18)], on: [.hard])
        i.sent = days.map { sent(.hard, at(17, 40, day: $0), line: "l\($0)", until: at(21, day: $0)) }
        XCTAssertTrue(Plan.isPaused(i.sent, now: at(12)))
        XCTAssertEqual(plan(i, at(12)), [])
        // Two unopened leave room for one, never two in advance.
        i.sent.removeFirst()
        XCTAssertFalse(Plan.isPaused(i.sent, now: at(12)))
        XCTAssertEqual(plan(i, at(12)).count, 1)
        // Opened in time: the row begins again. Afterwards is not in time.
        let last = [sent(.hard, at(17, 40), until: at(21))]
        XCTAssertTrue(Plan.opening(last, now: at(20))[0].opened)
        XCTAssertFalse(Plan.opening(last, now: at(22))[0].opened)
        XCTAssertFalse(Plan.opening(last, now: at(12))[0].opened)
        // A pause outlives the fortnight the rest is kept for.
        XCTAssertTrue(Plan.isPaused(Plan.kept(i.sent + [sent(.hard, at(17, 40), until: at(21))], now: at(12, day: 60), calendar: calendar()), now: at(12, day: 60)))
    }

    func testASickDayHasOnlyTheDayAfterASlip() {
        var i = input([counter(hard: 18, slips: ["2026-12-15"], lastSlip: at(20, day: 15))])
        i.sick = ["2026-12-16"]
        XCTAssertEqual(plan(i, at(6)).filter { $0.at < at(24) }.map(\.kind), [.after])
    }

    func testItGivesWayToAurasOwnNotices() {
        var i = input([counter()], on: [.evening])
        i.others = [at(20, 30)]
        XCTAssertEqual(plan(i, at(12)).first?.at, at(21, 30))
        // The bedtime nudge is half an hour after the evening's own time: the evening goes earlier.
        i.wakes = wakes(7 * 60)
        i.need = 465
        i.others = [at(22, 30)]
        XCTAssertEqual(plan(i, at(12)).first?.at, at(21, 30))
        // No room left: it is dropped.
        i.others = [18, 19, 20, 21, 22].map { at($0) }
        XCTAssertTrue(plan(i, at(12)).allSatisfy { $0.at >= at(24) })
    }

    func testALineDoesNotReturnWithinAFortnight() {
        var i = input([counter(named: [.morning: ["named.0", "named.1"]])], on: [.morning])
        var said: [String] = []
        for day in 1...40 {
            i.opened = at(12, day: day)
            i.sent = Plan.kept(i.sent, now: at(6, day: day), calendar: calendar())
            guard let next = plan(i, at(6, day: day)).first else { XCTFail("nothing on day \(day)"); return }
            // Planning again changes nothing.
            var again = i
            again.sent += plan(i, at(6, day: day))
            XCTAssertEqual(plan(again, at(6, 30, day: day)).first, next)
            XCTAssertFalse(said.suffix(13).contains(next.line), next.line)
            said.append(next.line)
            i.sent.append(next)
        }
        XCTAssertEqual(said.prefix(3), ["named.0", "named.1", "morning.0"])
        // With every line used, nothing goes.
        i = input([counter()], on: [.morning])
        i.lines[.morning] = ["one"]
        XCTAssertEqual(plan(i, at(6)).count, 1)
        // What Svea said today is not said again.
        i = input([counter()], on: [.morning])
        i.said = ["morning.0"]
        XCTAssertEqual(plan(i, at(6)).first?.line, "morning.1")
    }

    // MARK: What it is about

    func testACounterStillAheadGetsNothingBeforeItBegins() {
        let c = counter(since: at(15, day: 17), hard: 13)
        XCTAssertEqual(plan(input([c]), at(6)).filter { $0.kind != .chip }.map(\.at), [at(21, day: 17)])
        XCTAssertTrue(plan(input([c]), at(6)).allSatisfy { $0.at >= at(15, day: 17) })
    }

    func testNoCounterNoNotice() {
        XCTAssertEqual(plan(input([]), at(6)), [])
    }

    func testAChipAtNightWaitsUntilNine() {
        XCTAssertEqual(plan(input([counter(since: at(2, 30, day: 14))], on: [.chip]), at(12)).first?.at, at(9, day: 17))
        // By day it goes the minute it is reached, rounded up.
        let c = counter(since: at(14, 5, day: 13).addingTimeInterval(20))
        XCTAssertEqual(plan(input([c], on: [.chip]), at(12)).first?.at, at(14, 6))
        // Not within a day of a slip, and not a second time.
        let slipped = counter(since: at(14, day: 13), lastSlip: at(20, day: 15))
        XCTAssertFalse(plan(input([slipped], on: [.chip]), at(12)).contains { $0.at < at(20) })
        var again = input([c], on: [.chip])
        again.sent = [Plan.plan(again, now: at(12), calendar: calendar())[0]]
        XCTAssertTrue(plan(again, at(15)).allSatisfy { $0.ref != again.sent[0].ref })
    }

    func testNamedLinesSpeakOnlyForOneHabitWithoutASlip() {
        let named: [Plan.Pool: [String]] = [.evening: ["none today"], .first: ["day 1", "day 2"]]
        XCTAssertEqual(plan(input([counter(named: named)], on: [.evening]), at(12)).first?.line, "none today")
        XCTAssertEqual(plan(input([counter(slips: ["2026-12-16"], named: named)], on: [.evening]), at(12)).first?.line, "evening.0")
        XCTAssertEqual(plan(input([counter(named: named), counter("b")], on: [.evening]), at(12)).first?.line, "evening.0")
        // The first week's note, for its own day; from the eighth day the question again.
        XCTAssertEqual(plan(input([counter(since: at(9, day: 15), named: named)], on: [.evening]), at(12)).first?.line, "day 2")
        XCTAssertEqual(plan(input([counter(since: at(9, day: 13))], on: [.evening]), at(12)).first?.line, "first.0")
        XCTAssertEqual(plan(input([counter(since: at(9, day: 8))], on: [.evening]), at(12)).first?.line, "evening.0")
    }

    func testQuestionsOffAskNothing() {
        XCTAssertEqual(plan(input([counter(asks: false)], on: [.morning, .evening]), at(6)), [])
    }

    func testCheckOnMeAlwaysHasWords() {
        let used = [sent(.check, at(8), line: "a"), sent(.check, at(9), line: "b")]
        XCTAssertEqual(Plan.check(["a", "b", "c"], sent: used, at: at(12), calendar: calendar()), "c")
        XCTAssertEqual(Plan.check(["a", "b"], sent: used, at: at(12), calendar: calendar()), "a")
        // And it counts for nothing.
        var i = input([counter(hard: 18)], on: [.hard])
        i.sent = [sent(.check, at(16)), sent(.check, at(17))]
        XCTAssertEqual(plan(i, at(17, 5)).first?.at, at(17, 40))
    }

    // MARK: Days that are not nine to five

    func testANightWorkerWhoWakesAfterNoon() {
        var i = input([counter(hard: 2)], on: [.hard, .morning, .evening])
        i.wakes = wakes(15 * 60)
        i.need = 465
        // Up from 15:00 until bed at 07:00: hours at 02:00 are in the middle of the day.
        let all = plan(i, at(14)).filter { $0.at < at(15, day: 17) }
        XCTAssertEqual(all.map(\.kind), [.morning, .hard])
        XCTAssertEqual(all.map(\.at), [at(15, 30), at(25, 40)])
        // After midnight it is still the same day: no more than the two.
        i.sent = all
        XCTAssertTrue(plan(i, at(26)).allSatisfy { $0.at >= at(15, day: 17) })
        // An evening set for 05:00 is the morning after.
        i.on = [.evening]
        i.sent = []
        i.eveningAt = 5 * 60
        XCTAssertEqual(plan(i, at(16)).first?.at, at(29))
    }

    func testTheNightTheClocksChangeMovesNothing() {
        // Europe goes forward on Sunday 28 March 2027 and back on Sunday 31 October 2027.
        for (day, month) in [(27, 3), (30, 10)] {
            var i = input([counter(hard: 18)], on: [.morning, .hard])
            i.opened = at(12, day: day, month: month, year: 2027)
            let c = calendar()
            let clocks = plan(i, at(6, day: day, month: month, year: 2027)).map { c.dateComponents([.day, .hour, .minute], from: $0.at) }
            XCTAssertEqual(clocks.map { [$0.day, $0.hour, $0.minute] }, [[day, 8, 0], [day, 17, 40], [day + 1, 8, 0], [day + 1, 17, 40]])
        }
    }

    func testAnotherTimeZoneKeepsTheClock() {
        let athens = calendar(), tokyo = calendar("Asia/Tokyo")
        var i = input([counter(hard: 18)], on: [.hard])
        let now = at(3), here = plan(i, now, athens)
        XCTAssertEqual(here.first.map { athens.component(.hour, from: $0.at) }, 17)
        // The phone lands in Tokyo: the same hours by the new clock, and what was planned is planned anew.
        i.sent = here
        let there = plan(i, now, tokyo)
        XCTAssertEqual(there.first.map { [tokyo.component(.hour, from: $0.at), tokyo.component(.minute, from: $0.at)] }, [17, 40])
    }

    func testNeverMoreThanFivePending() {
        for hour in 6..<23 {
            var i = input([counter("a", since: at(13, day: 13), hard: hour), counter("b", since: at(20, day: 9), hard: (hour + 5) % 24), counter("c", hard: (hour + 11) % 24)])
            i.goals = [.init(id: "g", hours: ["2026-12-16": 20, "2026-12-17": 20])]
            i.weekly = true
            XCTAssertLessThanOrEqual(plan(i, at(hour)).count, 5)
        }
    }
}
