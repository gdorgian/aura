import XCTest
@testable import NOOP_Staging

/// Pins what the Tally cards on Fitness add up and say.
final class TallyStatsTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    private let push = Tally.exercises.first { $0.key == "pushups" }!

    private func day(_ offset: Int) -> Date {
        cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: Date(timeIntervalSince1970: 1_795_000_000)))!
    }
    private var today: Date { day(0) }
    private func rep(_ offset: Int, _ amount: Int, workout: Bool = false) -> Tally.Rep {
        Tally.Rep(key: "pushups", day: day(offset), ts: Int(day(offset).timeIntervalSince1970) + 9 * 3600, amount: amount, fromWorkout: workout)
    }

    func testSummaryAddsQuickSetsAndWorkouts() {
        let s = Tally.summary([rep(-2, 20), rep(-2, 15), rep(-1, 40, workout: true)], calendar: cal)
        XCTAssertEqual(s.total, 75)
        XCTAssertEqual(s.quick, 35)
        XCTAssertEqual(s.workouts, 40)
        XCTAssertEqual(s.bestDay, day(-1))
        XCTAssertEqual(s.bestDayAmount, 40)
        XCTAssertEqual(s.bestSet, 40)
        XCTAssertEqual(s.firstDay, day(-2))
        XCTAssertEqual(s.hours[9], 75)
    }

    func testARecordDayLeads() {
        let s = Tally.summary([rep(-3, 30), rep(0, 50)], calendar: cal)
        XCTAssertTrue(Tally.headline(s, of: push, today: today, calendar: cal).contains("Best day ever"))
    }

    func testAMilestoneCloseByComesNext() {
        let s = Tally.summary([rep(-5, 500), rep(-4, 420)], calendar: cal)
        XCTAssertTrue(Tally.headline(s, of: push, today: today, calendar: cal).contains("to go to"))
    }

    func testAStreakOfThreeDays() {
        let s = Tally.summary([rep(-2, 10), rep(-1, 10), rep(0, 10)], calendar: cal)
        XCTAssertEqual(Tally.streak(s, today: today, calendar: cal), 3)
        XCTAssertTrue(Tally.headline(s, of: push, today: today, calendar: cal).contains("days in a row"))
    }

    func testAStreakStillStandsBeforeTodaysFirstSet() {
        let s = Tally.summary([rep(-3, 10), rep(-2, 10), rep(-1, 10)], calendar: cal)
        XCTAssertEqual(Tally.streak(s, today: today, calendar: cal), 3)
    }

    func testAChangeOnLastWeek() {
        let s = Tally.summary([rep(-10, 100), rep(-2, 60)], calendar: cal)
        XCTAssertTrue(Tally.headline(s, of: push, today: today, calendar: cal).contains("Down 40%"))
    }

    func testShortLinesForTheTiles() {
        XCTAssertEqual(Tally.shortHeadline(.empty("pushups"), of: push, today: today, calendar: cal), "No sets yet")
        XCTAssertEqual(Tally.shortHeadline(Tally.summary([rep(-3, 30), rep(0, 50)], calendar: cal), of: push, today: today, calendar: cal), "Record day")
        XCTAssertEqual(Tally.shortHeadline(Tally.summary([rep(-2, 10), rep(-1, 10), rep(0, 10)], calendar: cal), of: push, today: today, calendar: cal), "3-day streak")
    }

    func testMilestones() {
        XCTAssertEqual(Tally.milestone(crossedFrom: 990, to: 1_010), 1_000)
        XCTAssertNil(Tally.milestone(crossedFrom: 1_000, to: 1_200))
        XCTAssertEqual(Tally.milestone(crossedFrom: 50, to: 600), 500)
        XCTAssertEqual(Tally.nextMilestone(after: 1_000), 2_500)
    }

    func testWhichLiftExercisesCount() {
        XCTAssertEqual(Tally.exercise(forLiftName: "Push-Up", weightKg: nil)?.key, "pushups")
        XCTAssertEqual(Tally.exercise(forLiftName: "Weighted Pull-Up", weightKg: 10)?.key, "pullups")
        XCTAssertEqual(Tally.exercise(forLiftName: "Chest Dip", weightKg: nil)?.key, "dips")
        XCTAssertNil(Tally.exercise(forLiftName: "Barbell Back Squat", weightKg: 100))
        XCTAssertNil(Tally.exercise(forLiftName: "Goblet Squat", weightKg: nil))
        XCTAssertEqual(Tally.exercise(forLiftName: "Squats", weightKg: nil)?.key, "squats")
        XCTAssertNil(Tally.exercise(forLiftName: "Lat Pulldown", weightKg: 50))
    }

    /// Today's count: Tally sets by the day they were filed under, Lift sets by the day their own time falls in.
    @MainActor func testTodayCountsBothAndNothingFromAnotherDay() throws {
        let day = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_700_000_000))
        let yesterday = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: day))
        let noon = Int(day.timeIntervalSince1970) + 12 * 3_600
        let reps = [
            Tally.Rep(key: "pushups", day: day, ts: noon, amount: 10, fromWorkout: false),
            // Logged after midnight, filed under the evening it belongs to.
            Tally.Rep(key: "pushups", day: day, ts: noon + 13 * 3_600, amount: 5, fromWorkout: false),
            Tally.Rep(key: "pushups", day: day, ts: noon, amount: 8, fromWorkout: true),
            Tally.Rep(key: "pullups", day: day, ts: noon, amount: 4, fromWorkout: false),
            Tally.Rep(key: "pushups", day: yesterday, ts: noon - 86_400, amount: 50, fromWorkout: false),
        ]
        XCTAssertEqual(NoopTallyData.byDay(reps), ["pushups": [day: 23, yesterday: 50], "pullups": [day: 4]])
    }
}
