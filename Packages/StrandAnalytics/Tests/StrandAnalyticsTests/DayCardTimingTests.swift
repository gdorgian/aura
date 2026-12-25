import XCTest
@testable import StrandAnalytics

/// Today's time-of-day cards for made-up people, day by day: when each card first shows, or why not.
final class DayCardTimingTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Athens")!
        return c
    }()
    /// Midnight of day `n`; day 0 is Monday 5 Jan 2026.
    private func day(_ n: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 1, day: 5 + n))! }
    private func at(_ n: Int, _ hour: Int, _ minute: Int = 0) -> Date { day(n).addingTimeInterval(TimeInterval(hour * 3600 + minute * 60)) }
    private func clock(_ date: Date) -> String {
        let c = cal.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour!, c.minute!)
    }

    // MARK: Made-up people

    private struct Human {
        /// Hours from midnight of day `n`: the wake that starts it and the bedtime that ends it.
        var wake: (Int) -> Double
        var bed: (Int) -> Double
        /// Minutes after the wake the morning supplements are taken; nil: never.
        var takesAfter: ((Int) -> Int?)? = nil
        var hasStack = true
        var swipesStack = false
        var coffee = false
        var logsEvenings = false
        var scale = false
        /// Minutes after the wake a weigh-in is made.
        var weighsAfter: ((Int) -> Int?)? = nil
    }

    /// Lives `days` days, looking at Today every ten minutes while awake; the first time each card shows, per day.
    private func live(_ h: Human, days: Int) -> [[String: Date]] {
        var shown: [[String: Date]] = []
        var taken: [Date] = [], evenings: [Date] = [], weights: [Date] = [], coffees: [Date] = []
        var putAway = 0, lastPutAway: Date?
        // Day 0 starts with the first night Aura saw.
        var nights: [(start: Date, wake: Date)] = [(at(0, 0).addingTimeInterval(h.bed(-1) * 3600 - 86_400), at(0, 0).addingTimeInterval(h.wake(0) * 3600))]
        func minute(_ d: Date) -> Int { let c = cal.dateComponents([.hour, .minute], from: d); return c.hour! * 60 + c.minute! }
        func middle(_ m: [Int]) -> Int {
            let a = m.map { Double($0) / 720 * .pi }
            return (Int((atan2(a.map(sin).reduce(0, +), a.map(cos).reduce(0, +)) / .pi * 720).rounded()) + 1440) % 1440
        }
        for n in 0..<days {
            let wake = day(n).addingTimeInterval(h.wake(n) * 3600), bed = day(n).addingTimeInterval(h.bed(n) * 3600)
            if n > 0 { nights.append((day(n - 1).addingTimeInterval(h.bed(n - 1) * 3600), wake)) }
            let bedtime = middle(nights.map { minute($0.start) }), usualWake = middle(nights.map { minute($0.wake) })
            var first: [String: Date] = [:]
            var gone = false
            for now in stride(from: wake, to: bed, by: 600) {
                let p = DayCardTiming.Person(now: now, nights: nights, bedtime: bedtime, wake: usualWake, calendar: cal)
                func see(_ card: String, _ w: DayCardTiming.Window?) { if let w, w.isOpen(now), first[card] == nil { first[card] = now } }
                let done = taken.contains { $0 >= wake }
                if h.hasStack, !done, !gone, let s = HabitClock.shift(putAway: putAway, last: lastPutAway, today: p.day, calendar: cal) {
                    let w = DayCardTiming.supplements(.morning, taken: taken, set: nil, person: p, shift: s)
                    see("stack", w)
                    if h.swipesStack, w.isOpen(now) { gone = true; putAway += 1; lastPutAway = p.day }
                }
                see("weigh-in", DayCardTiming.weighIn(timed: weights, all: weights, hasScale: h.scale, person: p))
                see("alarm", DayCardTiming.alarm(nights: nights.map(\.start), person: p).window)
                see("evening", DayCardTiming.evening(answered: evenings, person: p))
                see("caffeine", DayCardTiming.caffeine(logged: !coffees.isEmpty, lead: 480, person: p))
                let since = Int(now.timeIntervalSince(wake) / 60)
                if let t = h.takesAfter?(n), since >= t, !done {
                    taken.append(now)
                    if first["stack"] == nil { first["taken before"] = now }
                }
                if let t = h.weighsAfter?(n), since >= t, !weights.contains(where: { $0 >= wake }) { weights.append(now) }
                if h.coffee, since == 60 { coffees.append(now) }
                if h.logsEvenings, bed.timeIntervalSince(now) == 1200 { evenings.append(now) }
            }
            shown.append(first)
        }
        return shown
    }

    private func table(_ name: String, _ days: [[String: Date]]) {
        for card in ["stack", "weigh-in", "caffeine", "evening", "alarm"] {
            print(name.padding(toLength: 16, withPad: " ", startingAt: 0), card.padding(toLength: 9, withPad: " ", startingAt: 0),
                  days.map { $0[card].map(clock) ?? "  -  " }.joined(separator: " "))
        }
    }

    func testANewWearerGetsUsefulCardsOnDayOne() {
        let days = live(Human(wake: { _ in 7.5 }, bed: { _ in 23.5 }, coffee: true, scale: true), days: 3)
        table("new", days)
        XCTAssertEqual(days[0]["stack"].map(clock), "07:30", "at the wake, with no habit")
        XCTAssertEqual(days[0]["weigh-in"].map(clock), "07:30")
        XCTAssertEqual(days[0]["caffeine"].map(clock), "14:30")
        XCTAssertEqual(days[0]["alarm"].map(clock), "22:00", "an hour and a half before the night Aura saw")
        XCTAssertNil(days[0]["evening"], "nothing was ever logged in an evening")
    }

    func testARegularWearerIsLearned() {
        let days = live(Human(wake: { $0 % 7 > 4 ? 9 : 7 }, bed: { [4, 5].contains($0 % 7) ? 24.5 : 23 }, takesAfter: { _ in 60 },
                              logsEvenings: true, weighsAfter: { _ in 20 }), days: 14)
        table("regular", days)
        XCTAssertTrue(days.allSatisfy { $0["stack"] != nil && $0["alarm"] != nil }, "every day, weekends too")
        XCTAssertEqual(days[10]["stack"].map(clock), "07:50", "the habit moved it towards an hour after waking")
        XCTAssertEqual(days[12]["stack"].map(clock), "09:50", "a late Saturday moves it with the wake")
        XCTAssertTrue(days.dropFirst().allSatisfy { $0["evening"] != nil }, "from the second evening on")
    }

    func testANightWorkerIsServedByTheirOwnDay() {
        // Asleep 9:00 to 16:30; the day runs past midnight into the morning.
        let days = live(Human(wake: { _ in 16.5 }, bed: { _ in 33 }, coffee: true, logsEvenings: true, scale: true), days: 7)
        table("night shift", days)
        for d in days {
            XCTAssertEqual(d["stack"].map(clock), "16:30")
            XCTAssertEqual(d["alarm"].map { cal.component(.hour, from: $0) }, 7, "before bed at 9 in the morning")
            XCTAssertEqual(d["caffeine"].map(clock), "00:00")
        }
    }

    func testShiftsThatChangeStillGetACardEveryDay() {
        // A week of days, a week of nights.
        let days = live(Human(wake: { $0 < 7 ? 7 : 16 }, bed: { $0 < 6 ? 23 : 32.5 }, takesAfter: { $0 % 2 == 0 ? 170 : 260 }), days: 14)
        table("rotating", days)
        XCTAssertTrue(days.allSatisfy { $0["stack"] != nil || $0["taken before"] != nil }, "a loose habit never means no card")
        XCTAssertTrue(days.allSatisfy { $0["alarm"] != nil })
    }

    func testSomeoneWithNoStackNoScaleAndNoLogsIsLeftAlone() {
        let days = live(Human(wake: { _ in 7 }, bed: { _ in 23 }, hasStack: false), days: 7)
        table("no supplements", days)
        XCTAssertTrue(days.allSatisfy { Set($0.keys) == ["alarm"] })
    }

    func testSwipedAwayComesBackEveryOtherDayThenWeekly() {
        let days = live(Human(wake: { _ in 7 }, bed: { _ in 23 }, swipesStack: true), days: 28)
        table("swipes away", days)
        XCTAssertEqual(days.indices.filter { days[$0]["stack"] != nil }, [0, 1, 2, 4, 6, 13, 20, 27])
        XCTAssertEqual(days[2]["stack"].map(clock), "07:30", "half an hour later after two")
    }

    // MARK: Single rules

    private func person(_ now: Date, nights: [(start: Date, wake: Date)], bed: Int = 1380, wake: Int = 420) -> DayCardTiming.Person {
        .init(now: now, nights: nights, bedtime: bed, wake: wake, calendar: cal)
    }

    func testAnEveningPastMidnightStaysOnItsDay() {
        // To bed at 4:15, up at noon: 4:10 is still yesterday, and so is the card put away then.
        let p = person(at(1, 4, 10), nights: [(at(0, 4), at(0, 12))], bed: 255, wake: 720)
        XCTAssertEqual(p.day, day(0))
        XCTAssertEqual(p.bed, at(1, 4, 15))
        XCTAssertEqual(DayCardTiming.alarm(nights: [], person: p).bed, at(1, 4, 15))
    }

    func testAHabitMissedTodayKeepsItsCard() {
        // Ten mornings up at 7:00, weighed at 7:10 and the stack taken at 7:20. Today neither, and Aura opens at 9:45.
        let nights = (0...10).map { (start: at(-$0 - 1, 23), wake: at(-$0, 7)) }
        let p = person(at(0, 9, 45), nights: nights)
        let stack = DayCardTiming.supplements(.morning, taken: (1...10).map { at(-$0, 7, 20) }, set: nil, person: p)
        let weighIn = DayCardTiming.weighIn(timed: (1...10).map { at(-$0, 7, 10) }, all: (1...10).map { at(-$0, 7, 10) },
                                            hasScale: false, person: p)
        XCTAssertEqual(stack.from, at(0, 7, 5), "it comes at the wearer's own time")
        XCTAssertTrue(stack.isOpen(p.now))
        XCTAssertFalse(stack.isUsual(p.now), "and no longer says \"about now\"")
        XCTAssertEqual(weighIn?.isOpen(p.now), true)
    }

    func testAnEveningAnsweredIsDone() {
        let p = person(at(0, 22), nights: [(at(-1, 23), at(0, 7))])
        XCTAssertTrue(DayCardTiming.isLogged([at(0, 21)], person: p))
        XCTAssertFalse(DayCardTiming.isLogged([at(0, 9), at(-1, 21)], person: p), "this morning, and last evening")
    }

    func testAWakeNotSyncedYetUsesTheUsualOne() {
        let p = person(at(1, 8), nights: [(at(-1, 23), at(0, 7))])
        XCTAssertNil(p.woke)
        XCTAssertTrue(DayCardTiming.supplements(.morning, taken: [], set: nil, person: p).isOpen(p.now))
    }

    func testATimeFromSettingsHoldsUnlessTheWearerSleptThroughIt() {
        let p = person(at(0, 9), nights: [(at(-1, 23), at(0, 7))])
        XCTAssertEqual(DayCardTiming.supplements(.morning, taken: [], set: 10 * 60, person: p).at, at(0, 10))
        let late = person(at(0, 12, 10), nights: [(at(0, 4), at(0, 12))], bed: 240, wake: 720)
        let w = DayCardTiming.supplements(.morning, taken: [], set: 7 * 60, person: late)
        XCTAssertEqual(w.at, at(0, 12, 15))
        XCTAssertTrue(w.isOpen(late.now))
        XCTAssertEqual(DayCardTiming.supplements(.evening, taken: [], set: nil, person: late).at, at(1, 2))
    }

    func testTheWeighInLeavesOnceWeighedFromAnywhere() {
        let p = person(at(0, 8), nights: [(at(-1, 23), at(0, 7))])
        func card(_ all: [Date], scale: Bool = false) -> DayCardTiming.Window? {
            DayCardTiming.weighIn(timed: [], all: all, hasScale: scale, person: p)
        }
        XCTAssertNil(card([]), "never weighed, no scale")
        XCTAssertNotNil(card([], scale: true))
        XCTAssertNotNil(card([at(-3, 12)]))
        XCTAssertNil(card([at(-3, 12), at(0, 12)], scale: true), "Apple Health's weight of today, filed at noon")
        XCTAssertNil(card([at(-1, 8), at(-3, 8), at(-5, 8)], scale: true), "three this week")
    }

    func testAUsualTrainingDay() {
        // Mondays and Thursdays at 18:00, two weeks of them.
        let starts = [-14, -11, -7, -4].map { at($0, 18) }
        XCTAssertEqual(DayCardTiming.training(starts, person: person(at(0, 12), nights: [])), at(0, 18))
        XCTAssertNil(DayCardTiming.training(starts, person: person(at(1, 12), nights: [])), "not on a Tuesday")
        XCTAssertNil(DayCardTiming.training([at(-14, 7), at(-7, 21)], person: person(at(0, 12), nights: [])), "no time to name")
        XCTAssertNil(DayCardTiming.training(starts + [at(0, 9)], person: person(at(0, 12), nights: [])), "trained already")
    }

    func testThreeAtMostTheSoonestToCloseFirst() {
        let now = at(0, 21)
        func w(_ at: Date, _ to: Date) -> DayCardTiming.Window { .init(at: at, from: day(0), to: to) }
        let due = [(id: "water", window: w(at(0, 21), at(0, 23, 30))), (id: "alarm", window: w(at(0, 22), at(0, 23))),
                   (id: "evening", window: w(at(0, 21, 30), at(0, 23))), (id: "stack", window: w(at(0, 21), at(0, 22)))]
        XCTAssertEqual(DayCardTiming.shown(due, putAway: [], now: now), ["stack", "evening", "alarm"])
        XCTAssertEqual(DayCardTiming.shown(due, putAway: ["evening"], now: now), ["stack", "evening", "alarm", "water"])
    }
}
