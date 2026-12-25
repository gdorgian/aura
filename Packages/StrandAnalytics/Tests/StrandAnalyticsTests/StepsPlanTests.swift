import XCTest
import WhoopProtocol
@testable import StrandAnalytics

final class StepsPlanTests: XCTestCase {
    /// The strap's own counter over real footfalls: nothing until six steps came without a 3 s pause, then all six
    /// at once in a second it still calls still, then step by step.
    private func strap(_ footfalls: [Double], from start: Int = 1_000, tail: Int = 10) -> [StepSample] {
        var perSecond: [Int: Int] = [:], waiting = 0, walking = false, last = -100.0
        for t in footfalls {
            if t - last > 3 { waiting = 0; walking = false }
            last = t
            if walking { perSecond[Int(t), default: 0] += 1; continue }
            waiting += 1
            if waiting == 6 { perSecond[Int(t), default: 0] += 6; walking = true }
        }
        var counter = 65_500  // wraps during the test
        return (0...(Int(footfalls.last ?? 0) + tail)).map { second in
            let ticks = perSecond[second] ?? 0
            counter = (counter + ticks) & 0xFFFF
            return StepSample(ts: start + second, counter: counter, activityClass: ticks > 0 && ticks < 5 ? 1 : 0)
        }
    }

    private func walk(steps: Int, perMinute: Double, from: Double = 0) -> [Double] {
        (0..<steps).map { from + Double($0) * 60 / perMinute }
    }

    private func counted(_ samples: [StepSample], _ rule: StepRule = .walks) -> Int {
        StepsCounter.stepsInWindow(samples, rule: rule) ?? 0
    }

    // MARK: The wrist rule

    func testWalksOfEveryPaceKeepAllTheirSteps() {
        // Older people and slow walks included: 30 a minute is one step every 2 s.
        for pace in [30.0, 40, 60, 80, 100, 120, 170] {
            XCTAssertEqual(counted(strap(walk(steps: 200, perMinute: pace))), 200, "\(pace) steps a minute")
        }
    }

    func testHouseholdArmMovementIsNotCounted() {
        // Twelve short groups of eight, half a minute apart: washing up, dressing, cooking.
        let arms = (0..<12).flatMap { walk(steps: 8, perMinute: 110, from: Double($0) * 35) }
        XCTAssertEqual(counted(strap(arms)), 0)
        XCTAssertGreaterThan(counted(strap(arms), .counter), 0)
    }

    func testASlowBrokenWalkStays() {
        // A pram or a walking frame: seven steps, a few seconds nothing, seven more, for ten minutes.
        let pram = (0..<60).flatMap { walk(steps: 7, perMinute: 60, from: Double($0) * 14) }
        XCTAssertEqual(counted(strap(pram)), 420)
    }

    func testTheStrapsOwnCatchUpIsPartOfAWalk() {
        // The counter rule loses the six steps the strap adds at once.
        let s = strap(walk(steps: 60, perMinute: 100))
        XCTAssertEqual(counted(s), 60)
        XCTAssertLessThan(counted(s, .counter), 60)
    }

    func testATotalNeverDropsWhileTheDayGoesOn() {
        var day = walk(steps: 90, perMinute: 100)
        day += (0..<20).flatMap { walk(steps: 7, perMinute: 60, from: 200 + Double($0) * 14) }
        day += walk(steps: 40, perMinute: 110, from: 700)
        let samples = strap(day)
        var last = 0
        for end in stride(from: 2, through: samples.count, by: 7) {
            let now = counted(Array(samples.prefix(end)))
            XCTAssertGreaterThanOrEqual(now, last)
            last = now
        }
        XCTAssertGreaterThan(last, 0)
    }

    func testUnclassedHistoryKeepsTheOldCount() {
        let old = [0, 50, 120].enumerated().map { StepSample(ts: $0.offset * 60, counter: $0.element) }
        XCTAssertEqual(counted(old), 120)
    }

    func testPagesDoNotSplitAWalk() {
        let samples = strap(walk(steps: 25, perMinute: 60))
        for size in [1, 3, 11, 500] {
            let counter = SleepAwareStepCounter.Accumulator(sleepSessions: [], hasActivityClasses: true, rule: .walks)
            for start in stride(from: 0, to: samples.count, by: size) {
                counter.acceptPage(Array(samples[start..<min(start + size, samples.count)]))
            }
            XCTAssertEqual(counter.finish().totalTicks, 25)
        }
    }

    func testANightCountsOnlyARun() {
        let night = SleepSession(start: 0, end: 10_000, efficiency: 1, stages: [], restingHR: nil, avgHRV: nil)
        func asleep(_ footfalls: [Double]) -> SleepAwareStepCounter.Count {
            SleepAwareStepCounter.Accumulator(sleepSessions: [night], hasActivityClasses: true, rule: .walks)
                .acceptPage(strap(footfalls)).finish()
        }
        let turning = asleep((0..<60).flatMap { walk(steps: 7, perMinute: 60, from: Double($0) * 14) })
        XCTAssertEqual(turning.totalTicks, 0)
        XCTAssertEqual(turning.rejectedIsolatedSleepTicks, 420)
        XCTAssertEqual(asleep(walk(steps: 30, perMinute: 100)).acceptedSleepBoutTicks, 30)
    }

    func testAnalyzeDayCountsByTheRecipe() {
        let samples = strap(walk(steps: 200, perMinute: 100))
        let day = AnalyticsEngine.dayString(1_000, offsetSec: 0)
        func steps(_ recipe: StepRecipe?) -> Int? {
            AnalyticsEngine.analyzeDay(day: day, steps: samples, stepRecipe: recipe,
                                       profile: UserProfile(stepTicksPerStep: 2)).daily.steps
        }
        XCTAssertEqual(steps(StepRecipe(rule: .walks, ticksPerStep: 0.5)), 400)
        // The counter rule misses the catch-up of six; the profile's own value still divides without a recipe.
        XCTAssertEqual(steps(nil), 97)
        XCTAssertEqual(steps(StepRecipe(rule: .counter, ticksPerStep: 2)), 97)
    }

    // MARK: The plan

    private let old = StepRecipe(rule: .counter, ticksPerStep: 0.8)
    private let new = StepRecipe(rule: .walks)

    func testAnUpdateKeepsTodayAndThePastAndStartsTomorrow() {
        var plan = StepPlan()
        plan.settle(new, today: "2026-12-22", tomorrow: "2026-12-23", before: old)
        XCTAssertEqual(plan.recipe(for: "2026-11-03")?.key, old.key)
        XCTAssertEqual(plan.recipe(for: "2026-12-22")?.key, old.key)
        XCTAssertEqual(plan.recipe(for: "2026-12-23")?.key, new.key)
        let settled = plan
        plan.settle(new, today: "2026-12-24", tomorrow: "2026-12-25", before: old)
        XCTAssertEqual(plan, settled)
    }

    func testANewStrapStartsWithTheNewRule() {
        var plan = StepPlan()
        plan.settle(new, today: "2026-12-22", tomorrow: "2026-12-23", before: nil)
        XCTAssertEqual(plan.recipe(for: "2026-12-22")?.key, new.key)
    }

    func testAChangedMindTheSameDayLeavesNoTrace() {
        var plan = StepPlan()
        plan.settle(new, today: "2026-12-22", tomorrow: "2026-12-23", before: nil)
        let start = plan
        plan.settle(old, today: "2026-12-23", tomorrow: "2026-12-24", before: nil)
        XCTAssertEqual(plan.recipe(for: "2026-12-24")?.key, old.key)
        plan.settle(new, today: "2026-12-23", tomorrow: "2026-12-24", before: nil)
        XCTAssertEqual(plan, start)
    }

    func testRecountMovesPastDaysOneByOneAndNeverToday() {
        var plan = StepPlan()
        plan.settle(new, today: "2026-12-22", tomorrow: "2026-12-23", before: old)
        plan.recount("2026-12-21", next: "2026-12-22", today: "2026-12-22", by: new)
        // Stopped here: the day before is still the old count.
        XCTAssertEqual(plan.recipe(for: "2026-12-20")?.key, old.key)
        XCTAssertEqual(plan.recipe(for: "2026-12-21")?.key, new.key)
        XCTAssertEqual(plan.recipe(for: "2026-12-22")?.key, old.key)
        XCTAssertEqual(plan.recipe(for: "2026-12-23")?.key, new.key)
        // The 20th is left out: its recordings are no longer complete.
        plan.recount("2026-12-19", next: "2026-12-20", today: "2026-12-22", by: new)
        XCTAssertEqual(plan.recipe(for: "2026-12-18")?.key, old.key)
        XCTAssertEqual(plan.recipe(for: "2026-12-19")?.key, new.key)
        XCTAssertEqual(plan.recipe(for: "2026-12-20")?.key, old.key)
        plan.recount("2026-12-20", next: "2026-12-21", today: "2026-12-22", by: new)
        XCTAssertEqual(plan.entries.count, 4, "neighbouring days with one recipe share an entry")
        XCTAssertEqual(plan.recipe(for: "2026-12-22")?.key, old.key)
    }

    // MARK: Calibration

    private func hours(_ ratio: Double, count: Int = 12, phone: Int = 1_000) -> [StepHour] {
        (0..<count).map { i in
            // Real hours scatter around the true ratio.
            StepHour(day: "2026-12-\(10 + i / 2)", counter: Int(Double(phone) * ratio * (1 + 0.04 * Double(i % 5 - 2))), walks: Int(Double(phone) * ratio * (1 + 0.04 * Double(i % 5 - 2))), phone: phone)
        }
    }

    func testItFindsWhateverRatioIsThere() {
        for injected in [0.35, 0.48, 0.6, 0.75, 0.85] {
            var strap = StrapStepSettings()
            strap.place(.arm, now: 0)
            strap.take(hours(injected))
            XCTAssertEqual(strap.applied ?? 0, injected, accuracy: 0.03)
        }
    }

    func testItNeedsEnoughHoursOverEnoughDays() {
        XCTAssertFalse(StepCalibration.fit(hours(0.5, count: 7), by: .counter).enough)
        let oneDay = (0..<10).map { _ in StepHour(day: "2026-12-10", counter: 500, walks: 500, phone: 1_000) }
        XCTAssertFalse(StepCalibration.fit(oneDay, by: .counter).enough)
        // A phone left on the table, and a strap left on the charger, are not evidence.
        XCTAssertEqual(StepCalibration.fit([StepHour(day: "a", counter: 900, walks: 900, phone: 40), StepHour(day: "b", counter: 0, walks: 0, phone: 4_000)], by: .counter).hours, 0)
    }

    func testAGoodOrHighCountIsLeftAlone() {
        for ratio in [0.93, 1, 1.5] {
            var strap = StrapStepSettings()
            strap.place(.wrist, now: 0)
            strap.take(hours(ratio))
            XCTAssertNil(strap.applied)
        }
    }

    func testScatteredHoursCorrectNothing() {
        let mixed = (0..<12).map { StepHour(day: "2026-12-\(10 + $0)", counter: $0 % 2 == 0 ? 200 : 900, walks: $0 % 2 == 0 ? 200 : 900, phone: 1_000) }
        XCTAssertTrue(StepCalibration.fit(mixed, by: .counter).uneven)
        var strap = StrapStepSettings()
        strap.place(.arm, now: 0)
        strap.take(mixed)
        XCTAssertNil(strap.applied)
    }

    func testTheCorrectionHoldsStillForSmallChanges() {
        var strap = StrapStepSettings()
        strap.place(.arm, now: 0)
        strap.take(hours(0.50))
        let first = strap.applied
        XCTAssertNotNil(first)
        for ratio in [0.51, 0.49] {
            strap.take(hours(ratio))
            XCTAssertEqual(strap.applied, first)
        }
        strap.take(hours(0.62))
        XCTAssertEqual(strap.applied ?? 0, 0.62, accuracy: 0.03)
    }

    func testThreeWalksThatAgreeAreEnough() {
        var strap = StrapStepSettings()
        strap.place(.arm, now: 0)
        strap.add(walk: 47); strap.add(walk: 50)
        XCTAssertNil(strap.applied)
        strap.add(walk: 52)
        XCTAssertEqual(strap.applied, 0.5)
        var uneven = StrapStepSettings()
        uneven.place(.arm, now: 0)
        for counted in [20, 50, 90] { uneven.add(walk: counted) }
        XCTAssertNil(uneven.applied)
    }

    func testTheWearersOwnValueWinsUntilItIsOff() {
        var strap = StrapStepSettings()
        strap.place(.arm, now: 0)
        strap.take(hours(0.5))
        XCTAssertEqual(strap.wanted(manual: 0.8), StepRecipe(rule: .counter, ticksPerStep: 0.8))
        XCTAssertEqual(strap.wanted(manual: 1), StepRecipe(rule: .counter, ticksPerStep: strap.applied ?? 0))
        strap.corrects = false
        XCTAssertEqual(strap.wanted(manual: 1), StepRecipe(rule: .counter, ticksPerStep: 1))
    }

    func testMovingTheStrapStartsMeasuringAgain() {
        var strap = StrapStepSettings()
        strap.place(.arm, now: 5)
        XCTAssertNil(strap.movedAt)  // the first answer says where it has been
        strap.take(hours(0.5))
        strap.place(.wrist, now: 9)
        XCTAssertEqual(strap.movedAt, 9)
        XCTAssertNil(strap.found)
        XCTAssertEqual(strap.wanted(manual: 1), StepRecipe(rule: .walks))
    }

    // MARK: No placement chosen

    /// Hours in which the counter gives `counter` of the phone's steps and the wrist rule `walks`.
    private func both(_ counter: Double, _ walks: Double, count: Int = 12) -> [StepHour] {
        (0..<count).map { i in
            let scatter = 1 + 0.04 * Double(i % 5 - 2)
            return StepHour(day: "2026-12-\(10 + i / 2)", counter: Int(1_000 * counter * scatter),
                            walks: Int(1_000 * walks * scatter), phone: 1_000)
        }
    }

    func testNoPhoneDataKeepsTodaysCounting() {
        var strap = StrapStepSettings()
        XCTAssertEqual(strap.wanted(manual: 1), StepRecipe(rule: .counter))
        strap.take([])
        XCTAssertEqual(strap.countingRule, .counter)
        strap.take(both(1.1, 0.97, count: 7))
        XCTAssertEqual(strap.countingRule, .counter, "seven hours are not enough")
    }

    func testAStrapThatCountsTooFewKeepsTodaysCounting() {
        for (counter, walks) in [(0.5, 0.4), (0.85, 0.8), (0.5, 0.02), (1.0, 0.7)] {
            var strap = StrapStepSettings()
            strap.take(both(counter, walks))
            XCTAssertEqual(strap.wanted(manual: 1), StepRecipe(rule: .counter), "\(counter) \(walks)")
        }
    }

    func testAStrapThatCountsNormallyOrTooManyGetsTheWristRule() {
        for (counter, walks) in [(1.05, 0.97), (1.6, 1.2)] {
            var strap = StrapStepSettings()
            strap.take(both(counter, walks))
            XCTAssertEqual(strap.wanted(manual: 1), StepRecipe(rule: .walks), "\(counter) \(walks)")
        }
    }

    func testTheRuleDoesNotFlipFromDayToDay() {
        var strap = StrapStepSettings()
        strap.take(both(1, 0.89)); XCTAssertEqual(strap.countingRule, .counter)
        strap.take(both(1, 0.92)); XCTAssertEqual(strap.countingRule, .walks)
        for walks in [0.88, 0.91, 0.84] {
            strap.take(both(1, walks)); XCTAssertEqual(strap.countingRule, .walks)
        }
        strap.take([]); XCTAssertEqual(strap.countingRule, .walks, "no new hours are no evidence against it")
        strap.take(both(0.6, 0.5)); XCTAssertEqual(strap.countingRule, .counter)
        strap.take(both(1, 0.85)); XCTAssertEqual(strap.countingRule, .counter)
    }

    func testChoosingAPlaceSettlesTheRule() {
        var wrist = StrapStepSettings()
        wrist.take(both(0.6, 0.5))
        wrist.place(.wrist, now: 1)
        XCTAssertEqual(wrist.countingRule, .walks)
        XCTAssertEqual(wrist.applied ?? 0, 0.5, accuracy: 0.03)
        var arm = StrapStepSettings()
        arm.take(both(0.6, 0.5))
        arm.place(.arm, now: 1)
        XCTAssertEqual(arm.countingRule, .counter)
        XCTAssertEqual(arm.applied ?? 0, 0.6, accuracy: 0.03, "what was measured there already counts")
    }

    func testTheHintIsRareAndStopsForGood() {
        var strap = StrapStepSettings()
        XCTAssertFalse(strap.hints(manual: 1))
        strap.take(hours(0.9)); XCTAssertFalse(strap.hints(manual: 1))
        strap.take(hours(0.5)); XCTAssertTrue(strap.hints(manual: 1))
        XCTAssertNil(strap.applied)  // nothing changes before the wearer has answered
        XCTAssertFalse(strap.hints(manual: 0.8))
        strap.hintClosed = true
        XCTAssertFalse(strap.hints(manual: 1))
    }

    func testARecordSurvivesARoundTrip() throws {
        var strap = StrapStepSettings()
        strap.place(.leg, now: 3)
        strap.add(walk: 70)
        strap.plan.settle(new, today: "2026-12-22", tomorrow: "2026-12-23", before: old)
        XCTAssertEqual(try JSONDecoder().decode(StrapStepSettings.self, from: JSONEncoder().encode(strap)), strap)
    }
}
