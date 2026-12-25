import XCTest
@testable import StrandTraining

final class StartOfferTests: XCTestCase {
    private let today = 1_000

    private func choose(_ build: (inout StartOffer.Inputs) -> Void) -> StartOffer.Offer? {
        var input = StartOffer.Inputs(today: today)
        build(&input)
        return StartOffer.choose(input)
    }

    // MARK: Comeback

    func testComebackStartsAtSevenDays() {
        XCTAssertNil(choose { $0.sessionDays = [today - 6] })
        let offer = choose { $0.sessionDays = [today - 7] }
        XCTAssertEqual(offer?.kind, .comeback(share: 0.10, pauseDays: 7, sessionsBack: 0))
        XCTAssertEqual(offer?.key, "comeback-\(today - 7)")
    }

    func testComebackShareGrowsWithThePause() {
        func share(_ days: Int) -> Double? {
            if case .comeback(let share, _, _)? = choose({ $0.sessionDays = [today - days] })?.kind { return share }
            return nil
        }
        XCTAssertEqual(share(13), 0.10)
        XCTAssertEqual(share(14), 0.20)
        XCTAssertEqual(share(27), 0.20)
        XCTAssertEqual(share(28), 0.30)
        XCTAssertEqual(share(55), 0.30)
        XCTAssertEqual(share(56), 0.40)
        XCTAssertEqual(share(400), 0.40)
    }

    func testComebackStepsBackOneSessionAtATime() {
        // Three weeks off, then one session: 20 % became 10 %; after two, the routine's own weights.
        let gap = [today - 30, today - 5]
        XCTAssertEqual(choose { $0.sessionDays = gap }?.kind, .comeback(share: 0.10, pauseDays: 25, sessionsBack: 1))
        XCTAssertNil(choose { $0.sessionDays = gap + [today - 3] })
        // The same pause keeps one key, so an answer ends the whole way back.
        XCTAssertEqual(choose { $0.sessionDays = gap }?.key, "comeback-\(today - 30)")
        XCTAssertNil(choose { $0.sessionDays = gap; $0.answered = ["comeback-\(today - 30)"] })
    }

    func testNoComebackWithoutHistory() {
        XCTAssertNil(choose { _ in })
        XCTAssertNil(choose { $0.sessionDays = [today - 2, today - 4, today - 6] })
    }

    // MARK: Rest

    func testIllnessOffersRestAndNothingLighter() {
        let offer = choose {
            $0.illnessUp = true
            $0.sessionDays = [today - 20]
            $0.strap = .init(lowCharge: true)
        }
        XCTAssertEqual(offer?.kind, .rest)
        XCTAssertNil(offer?.kind.ease)
        // Declined: nothing lighter stands in for it.
        XCTAssertNil(choose {
            $0.illnessUp = true
            $0.sessionDays = [today - 20]
            $0.strap = .init(lowCharge: true)
            $0.answered = ["rest-\(today)"]
        })
    }

    func testRestWithNoLiftingHistory() {
        XCTAssertEqual(choose { $0.illnessUp = true }?.kind, .rest)
    }

    // MARK: Priority

    func testPriorityComebackThenWeekThenToday() {
        let strap = StartOffer.Strap(lowCharge: true)
        let all = choose { $0.sessionDays = [today - 10]; $0.lighterWeekStart = today - 1; $0.strap = strap }
        if case .comeback? = all?.kind {} else { XCTFail("comeback first, got \(String(describing: all))") }
        XCTAssertEqual(choose { $0.lighterWeekStart = today - 1; $0.strap = strap }?.kind, .lighterWeek(day: 2))
        XCTAssertEqual(choose { $0.strap = strap }?.kind, .lighterToday([.lowCharge]))
    }

    func testAnsweredOfferGivesWayToTheNext() {
        let offer = choose {
            $0.sessionDays = [today - 10]; $0.strap = .init(lowCharge: true)
            $0.answered = ["comeback-\(today - 10)"]
        }
        XCTAssertEqual(offer?.kind, .lighterToday([.lowCharge]))
    }

    // MARK: Lighter week

    /// Eight usual sessions of 100 ± 2 kg for two lifts, then the tested ones.
    private func history(tested: [Double], other: [Double]? = nil) -> [StartOffer.StrengthSession] {
        var sessions: [StartOffer.StrengthSession] = []
        let usual: [Double] = [98, 102, 100, 99, 101, 100, 98, 102]
        for (i, kg) in usual.enumerated() {
            sessions.append(.init(id: "u\(i)", day: today - 40 + i * 4, bestOneRepMaxKg: ["Squat": kg, "Bench": kg * 0.7]))
        }
        for (i, kg) in tested.enumerated() {
            let bench = (other?[i] ?? kg) * 0.7
            sessions.append(.init(id: "t\(i)", day: today - 6 + i * 2, bestOneRepMaxKg: ["Squat": kg, "Bench": bench]))
        }
        return sessions
    }

    func testLighterWeekWhenThreeSessionsFall() {
        let offer = choose { $0.strength = history(tested: [96, 95, 96]) }
        XCTAssertEqual(offer?.kind, .lighterWeek(day: 1))
        XCTAssertEqual(offer?.key, "week-t2")
        XCTAssertEqual(offer?.kind.ease, .init(weightShare: 0.10, oneSetFewer: true))
    }

    func testLighterWeekNeedsThreeInARow() {
        XCTAssertNil(choose { $0.strength = history(tested: [96, 99, 96]) }, "the middle session is inside the usual")
        XCTAssertNil(choose { $0.strength = history(tested: [96, 96]) }, "two are not three")
    }

    func testLighterWeekNeedsEveryMainLiftDown() {
        XCTAssertNil(choose { $0.strength = history(tested: [96, 95, 96], other: [96, 101, 96]) })
    }

    func testLighterWeekNeedsTwoPercent() {
        // Mean 100, SD about 1.3: 98.1 is under mean − SD but only 1.9 % under the mean.
        let tight: [StartOffer.StrengthSession] = [100, 101.5, 98.5, 100, 101.5, 98.5].enumerated().map {
            .init(id: "u\($0.offset)", day: today - 30 + $0.offset * 3, bestOneRepMaxKg: ["Squat": $0.element])
        }
        func tested(_ kg: Double) -> [StartOffer.StrengthSession] {
            (0..<3).map { .init(id: "t\($0)", day: today - 6 + $0 * 2, bestOneRepMaxKg: ["Squat": kg]) }
        }
        XCTAssertNil(choose { $0.strength = tight + tested(98.1) })
        XCTAssertNotNil(choose { $0.strength = tight + tested(97.9) })
    }

    func testLighterWeekNeedsAUsual() {
        let few = Array(history(tested: [90, 90, 90]).suffix(6))
        XCTAssertNil(choose { $0.strength = few }, "three usual sessions are not enough")
        XCTAssertNil(choose { _ in })
    }

    func testNoLighterWeekWhileLosingWeight() {
        XCTAssertNil(choose { $0.strength = history(tested: [96, 95, 96]); $0.weightLossGoal = true })
    }

    func testLighterWeekAskedOncePerSession() {
        XCTAssertNil(choose { $0.strength = history(tested: [96, 95, 96]); $0.answered = ["week-t2"] })
        // A new low session is a new question.
        XCTAssertEqual(choose { $0.strength = history(tested: [96, 95, 96, 95]); $0.answered = ["week-t2"] }?.key, "week-t3")
    }

    func testAcceptedWeekRunsSevenDays() {
        XCTAssertEqual(choose { $0.lighterWeekStart = today }?.kind, .lighterWeek(day: 1))
        XCTAssertEqual(choose { $0.lighterWeekStart = today - 6 }?.kind, .lighterWeek(day: 7))
        XCTAssertNil(choose { $0.lighterWeekStart = today - 7 })
        XCTAssertNil(choose { $0.lighterWeekStart = today - 2; $0.answered = ["week-day-\(today)"] })
    }

    // MARK: Lighter today

    func testLighterTodayTriggers() {
        XCTAssertNil(choose { _ in })
        XCTAssertEqual(choose { $0.strap.alcoholLastNight = true }?.kind, .lighterToday([.alcohol]))
        XCTAssertEqual(choose { $0.strap.stressLogged = true }?.kind, .lighterToday([.stress]))
        XCTAssertEqual(choose { $0.strap.lowCharge = true; $0.strap.stressLogged = true }?.kind,
                       .lighterToday([.lowCharge, .stress]))
        XCTAssertEqual(choose { $0.strap.lowCharge = true }?.key, "today-\(today)")
        XCTAssertNil(choose { $0.strap.lowCharge = true; $0.answered = ["today-\(today)"] })
    }

    func testSleepDebtNeedsThreeNightsInARow() {
        XCTAssertEqual(choose { $0.strap.debtMinutes = [10, 40, 25] }?.kind, .lighterToday([.sleepDebt]))
        XCTAssertNil(choose { $0.strap.debtMinutes = [9.9, 40, 25] }, "under the floor")
        XCTAssertNil(choose { $0.strap.debtMinutes = [30, nil, 25] }, "a missing night breaks the row")
        XCTAssertNil(choose { $0.strap.debtMinutes = [40, 25] }, "two nights")
        XCTAssertEqual(choose { $0.strap.debtMinutes = [0, 30, 30, 30] }?.kind, .lighterToday([.sleepDebt]))
    }

    // MARK: Making it lighter

    func testEasedWeight() {
        XCTAssertEqual(StartOffer.easedWeight(100, share: 0.2, stepKg: 2.5), 80)
        XCTAssertEqual(StartOffer.easedWeight(62.5, share: 0.1, stepKg: 2.5), 57.5)
        XCTAssertEqual(StartOffer.easedWeight(10, share: 0.1, stepKg: 2.5), 7.5, "always under the old weight")
        XCTAssertEqual(StartOffer.easedWeight(2.5, share: 0.1, stepKg: 2.5), 2.5, "too small to step down")
        XCTAssertEqual(StartOffer.easedWeight(100, share: 0, stepKg: 2.5), 100)
    }

    func testEasedSetCountNeverBelowTwo() {
        XCTAssertEqual(StartOffer.easedSetCount(4, oneSetFewer: true), 3)
        XCTAssertEqual(StartOffer.easedSetCount(3, oneSetFewer: true), 2)
        XCTAssertEqual(StartOffer.easedSetCount(2, oneSetFewer: true), 2)
        XCTAssertEqual(StartOffer.easedSetCount(1, oneSetFewer: true), 1)
        XCTAssertEqual(StartOffer.easedSetCount(4, oneSetFewer: false), 4)
    }

    func testEasedRoutineLineKeepsWarmups() {
        let line = RoutineExercise(exerciseId: "squat", sets: [
            .init(phase: .warmup, targetWeightKg: 40, repsMin: 8),
            .init(targetWeightKg: 100, repsMin: 5), .init(targetWeightKg: 100, repsMin: 5),
            .init(targetWeightKg: 100, repsMin: 5),
        ])
        let week = StartOffer.eased(line, targetSets: 4, ease: .init(weightShare: 0.1, oneSetFewer: true), stepKg: 2.5)
        XCTAssertEqual(week.targetSets, 3)
        XCTAssertEqual(week.routine.sets.map(\.phase), [.warmup, .work, .work])
        XCTAssertEqual(week.routine.sets.map(\.targetWeightKg), [40, 90, 90])

        let two = RoutineExercise(exerciseId: "row", sets: [.init(targetWeightKg: 50), .init(targetWeightKg: 50)])
        let today = StartOffer.eased(two, targetSets: 2, ease: .init(weightShare: 0, oneSetFewer: true), stepKg: 2.5)
        XCTAssertEqual(today.targetSets, 2)
        XCTAssertEqual(today.routine, two)
    }
}
