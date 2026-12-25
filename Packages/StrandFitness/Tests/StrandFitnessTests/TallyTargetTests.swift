import XCTest
@testable import StrandFitness

final class TallyTargetTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Athens")!
        c.firstWeekday = 2
        return c
    }()

    private func day(_ d: Int, _ month: Int = 12) -> Date { cal.date(from: DateComponents(year: 2026, month: month, day: d))! }

    /// Monday 7 to Sunday 13 December 2026 with `amounts`.
    private func week(_ amounts: [Int], from first: Int = 7) -> [Date: Int] {
        Dictionary(uniqueKeysWithValues: amounts.enumerated().map { (day(first + $0.offset), $0.element) })
    }

    private func target(_ amount: Int, stepsUp: Bool = true, set on: Int = 7) -> TallyTarget {
        TallyTarget(amount: amount, stepsUp: stepsUp, now: day(on), calendar: cal)
    }

    func testMostDaysMetRaisesByFivePercentOnce() {
        let good = week([50, 60, 0, 50, 0, 52, 10])
        let raised = target(50).settled(byDay: good, now: day(14), calendar: cal)
        XCTAssertEqual(raised.amount, 53)
        XCTAssertEqual(raised.raisedFrom, 50)
        // Opened again the same week: not judged again.
        XCTAssertEqual(raised.settled(byDay: good, now: day(17), calendar: cal), raised)
    }

    func testThreeDaysIsAMissedWeekAndChangesNothing() {
        let missed = target(50).settled(byDay: week([50, 50, 50, 49, 0, 0, 0]), now: day(14), calendar: cal)
        XCTAssertEqual(missed.amount, 50)
        XCTAssertNil(missed.raisedFrom)
    }

    /// A good week, then a missed one with the app closed: the good week is not paid out after the missed one.
    func testAGoodWeekBehindAMissedOneRaisesNothing() {
        XCTAssertEqual(target(50).settled(byDay: week([60, 60, 60, 60, 60, 60, 60]), now: day(21), calendar: cal).amount, 50)
    }

    func testAWeekTheTargetWasNotThereForIsNotJudged() {
        let t = target(50, set: 9).settled(byDay: week([60, 60, 60, 60, 60, 60, 60]), now: day(14), calendar: cal)
        XCTAssertEqual(t.amount, 50)
        let next = t.settled(byDay: week([60, 60, 60, 60, 0, 0, 0], from: 14), now: day(21), calendar: cal)
        XCTAssertEqual(next.amount, 53)
    }

    func testASmallTargetStillRisesByOneAndTheSwitchHoldsIt() {
        let good = week([8, 8, 8, 8, 8, 8, 8])
        XCTAssertEqual(target(8).settled(byDay: good, now: day(14), calendar: cal).amount, 9)
        XCTAssertEqual(target(8, stepsUp: false).settled(byDay: good, now: day(14), calendar: cal).amount, 8)
    }

    /// Turned on in the middle of a week already judged: the next week is the first that counts.
    func testTurningTheStepOnLaterPaysNothingBack() {
        let good = week([50, 50, 50, 50, 50, 50, 50])
        var t = target(50, stepsUp: false).settled(byDay: good, now: day(14), calendar: cal)
        t.stepsUp = true
        XCTAssertEqual(t.settled(byDay: good, now: day(15), calendar: cal).amount, 50)
    }

    func testTheOfferStartsWhereTheWearerIs() {
        XCTAssertEqual(TallyTarget.suggested(byDay: week([42, 0, 38, 47, 0, 0, 0]), step: 5, now: day(14), calendar: cal), 40)
        XCTAssertEqual(TallyTarget.suggested(byDay: [:], step: 5, now: day(14), calendar: cal), 5)
    }

    // MARK: Push and pull

    private func sets(_ n: Int, _ muscle: String, on date: Date) -> [FitnessStrengthSet] {
        (0..<n).map { _ in FitnessStrengthSet(date: date, exerciseId: muscle, primaryMuscleId: muscle) }
    }

    func testBalanceNeedsBothSides() {
        XCTAssertNil(PushPullBalance.read(sets(30, "chest", on: day(10)) + sets(7, "lats", on: day(10)), now: day(20), calendar: cal))
        let b = PushPullBalance.read(sets(12, "chest", on: day(10)) + sets(8, "lats", on: day(10)) + sets(20, "quads", on: day(10)),
                                     now: day(20), calendar: cal)
        XCTAssertEqual(b?.push, 12)
        XCTAssertEqual(b?.pull, 8)
        XCTAssertNil(b?.lean, "no usual yet")
    }

    func testBalanceIsReadAgainstTheWearersOwnUsual() {
        let usual = sets(20, "chest", on: day(10, 10)) + sets(20, "upperBack", on: day(10, 10))
        func lean(_ push: Int, _ pull: Int) -> PushPullBalance.Lean? {
            PushPullBalance.read(usual + sets(push, "triceps", on: day(10)) + sets(pull, "biceps", on: day(10)), now: day(20), calendar: cal)?.lean
        }
        XCTAssertEqual(lean(20, 19), .usual)
        XCTAssertEqual(lean(30, 10), .morePush)
        XCTAssertEqual(lean(10, 30), .morePull)
    }
}
