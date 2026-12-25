import XCTest
@testable import StrandAnalytics

/// One line or none: the fact must clear its threshold, and a session with nothing to compare gets nothing.
final class WorkoutPerspectiveTests: XCTestCase {
    typealias P = WorkoutPerspective
    private let day = 86_400

    private func set(_ exercise: String, _ kg: Double?, _ reps: Int, rest: Int? = 90) -> P.LiftSet {
        P.LiftSet(exercise: exercise, weightKg: kg, reps: reps, restSec: rest)
    }

    // MARK: Strength

    func testNoEarlierSessionGivesNoLine() {
        let now = P.LiftSession(startTs: 10 * day, sets: [set("Bench", 80, 8)])
        XCTAssertNil(P.lift(now, earlier: []))
        XCTAssertNil(P.lift(P.LiftSession(startTs: 10 * day, sets: []), earlier: [now]))
    }

    func testSameWorkWithLessRestIsCalled() {
        let then = P.LiftSession(startTs: 1 * day, sets: [set("Bench", 80, 8, rest: 120), set("Bench", 80, 8, rest: 120),
                                                         set("Row", 60, 10, rest: 120)])
        let now = P.LiftSession(startTs: 5 * day, sets: [set("Row", 60, 10, rest: 90), set("Bench", 80, 8, rest: 96),
                                                        set("Bench", 80, 8, rest: 95)])
        XCTAssertEqual(P.lift(now, earlier: [then]), .sameWorkLessRest(percent: 22))
    }

    func testSameWorkWithSimilarOrMoreRestSaysNothing() {
        let then = P.LiftSession(startTs: 1 * day, sets: [set("Bench", 80, 8, rest: 100), set("Bench", 80, 8, rest: 100)])
        let close = P.LiftSession(startTs: 5 * day, sets: [set("Bench", 80, 8, rest: 95), set("Bench", 80, 8, rest: 95)])
        let longer = P.LiftSession(startTs: 5 * day, sets: [set("Bench", 80, 8, rest: 150), set("Bench", 80, 8, rest: 150)])
        XCTAssertNil(P.lift(close, earlier: [then]))
        XCTAssertNil(P.lift(longer, earlier: [then]))
    }

    func testMissingRestTimesNeverReadAsLessRest() {
        let then = P.LiftSession(startTs: 1 * day, sets: [set("Bench", 80, 8, rest: 120), set("Bench", 80, 8, rest: 120)])
        let imported = P.LiftSession(startTs: 5 * day, sets: [set("Bench", 80, 8, rest: nil), set("Bench", 80, 8, rest: nil)])
        XCTAssertNil(P.lift(imported, earlier: [then]))
    }

    func testMoreWeightAgainstTheNewestSessionOfTheSameExercises() {
        let old = P.LiftSession(startTs: 1 * day, sets: [set("Squat", 60, 5)])
        let last = P.LiftSession(startTs: 3 * day, sets: [set("Squat", 100, 5)])
        let other = P.LiftSession(startTs: 4 * day, sets: [set("Squat", 50, 5), set("Curl", 10, 10)])
        let now = P.LiftSession(startTs: 6 * day, sets: [set("Squat", 110, 5)])
        // 550 against 500: 10 % more, measured against day 3, not the lighter day 1 or the other workout.
        XCTAssertEqual(P.lift(now, earlier: [old, other, last]), .moreWork(percent: 10, reps: false))
    }

    func testSmallGainOrLessWorkSaysNothing() {
        let last = P.LiftSession(startTs: 1 * day, sets: [set("Squat", 100, 5)])
        XCTAssertNil(P.lift(P.LiftSession(startTs: 2 * day, sets: [set("Squat", 102, 5)]), earlier: [last]))
        XCTAssertNil(P.lift(P.LiftSession(startTs: 2 * day, sets: [set("Squat", 90, 5)]), earlier: [last]))
    }

    func testBodyWeightCountsReps() {
        let last = P.LiftSession(startTs: 1 * day, sets: [set("Pull-up", nil, 8), set("Pull-up", nil, 8)])
        let now = P.LiftSession(startTs: 2 * day, sets: [set("Pull-up", nil, 10), set("Pull-up", nil, 9)])
        XCTAssertEqual(P.lift(now, earlier: [last]), .moreWork(percent: 19, reps: true))
    }

    // MARK: Cardio

    private func outing(_ d: Int, _ km: Double) -> P.Outing { P.Outing(startTs: d * day, meters: km * 1000) }

    func testFirstRunGivesNoLine() {
        XCTAssertNil(P.cardio(startTs: 100 * day, meters: 5000, outings: [], efforts: []))
    }

    func testFarthestEverNeedsHistory() {
        XCTAssertNil(P.cardio(startTs: 100 * day, meters: 12_000, outings: [outing(10, 5)], efforts: []))
        XCTAssertEqual(P.cardio(startTs: 100 * day, meters: 12_000, outings: [outing(10, 5), outing(20, 8)], efforts: []),
                       .farthest(sinceTs: nil))
    }

    func testFastestSinceNamesTheLastFasterSession() {
        let fives: [P.Effort] = [
            .init(sessionStart: 10 * day, seconds: 1500),  // faster, long ago
            .init(sessionStart: 60 * day, seconds: 1700),
            .init(sessionStart: 80 * day, seconds: 1650),
            .init(sessionStart: 120 * day, seconds: 1580), // this one
        ]
        let fact = P.cardio(startTs: 120 * day, meters: 6000,
                            outings: [outing(10, 9), outing(60, 7), outing(80, 7)],
                            efforts: [("5 km", fives)])
        XCTAssertEqual(fact, .fastestSince(distance: "5 km", sinceTs: 10 * day))
    }

    func testFastestSinceNeedsAGapAndSomethingBetween() {
        // Only the run before was faster: nothing lies between, so "since" would name the last run.
        let back = [P.Effort(sessionStart: 10 * day, seconds: 1500), P.Effort(sessionStart: 120 * day, seconds: 1580)]
        XCTAssertNil(P.cardio(startTs: 120 * day, meters: 5000, outings: [outing(10, 9)], efforts: [("5 km", back)]))
        // The faster run was three weeks ago: too recent to be worth a line.
        let recent = [P.Effort(sessionStart: 100 * day, seconds: 1500), P.Effort(sessionStart: 110 * day, seconds: 1700),
                      P.Effort(sessionStart: 120 * day, seconds: 1580)]
        XCTAssertNil(P.cardio(startTs: 120 * day, meters: 5000, outings: [outing(100, 9), outing(110, 9)],
                              efforts: [("5 km", recent)]))
    }

    func testTheLongestWhileWinsAcrossDistances() {
        let ones = [P.Effort(sessionStart: 50 * day, seconds: 250), P.Effort(sessionStart: 70 * day, seconds: 290),
                    P.Effort(sessionStart: 120 * day, seconds: 270)]
        let fives = [P.Effort(sessionStart: 10 * day, seconds: 1500), P.Effort(sessionStart: 70 * day, seconds: 1700),
                     P.Effort(sessionStart: 120 * day, seconds: 1580)]
        let fact = P.cardio(startTs: 120 * day, meters: 6000, outings: [outing(10, 9), outing(50, 9), outing(70, 9)],
                            efforts: [("1 km", ones), ("5 km", fives)])
        XCTAssertEqual(fact, .fastestSince(distance: "5 km", sinceTs: 10 * day))
    }

    func testFarthestSince() {
        let fact = P.cardio(startTs: 200 * day, meters: 15_000,
                            outings: [outing(10, 21), outing(100, 10), outing(150, 12)], efforts: [])
        XCTAssertEqual(fact, .farthest(sinceTs: 10 * day))
    }
}
