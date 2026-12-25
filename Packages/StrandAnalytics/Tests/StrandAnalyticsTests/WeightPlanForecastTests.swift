import XCTest
@testable import StrandAnalytics

/// The diet plan's forecast.
final class WeightPlanForecastTests: XCTestCase {

    func testAPaceIsAShareOfTheDaysWeight() {
        XCTAssertEqual(WeightPlanForecast.dailyShift(fractionPerWeek: 0.005, weightKg: 84), 0.005 * 84 * 7700 / 7, accuracy: 1e-9)
        XCTAssertEqual(WeightPlanForecast.dailyShift(fractionPerWeek: 0.005, weightKg: 84), 462, accuracy: 0.5)
        XCTAssertEqual(WeightPlanForecast.dailyShift(fractionPerWeek: .nan, weightKg: 84), 0)
    }

    /// 84 → 78 kg at 0.5 % a week: about 0.42 kg a week at first, slower near the goal, so a little over the
    /// 14.3 weeks a straight line would take; the band brackets it.
    func testLosingFlattensAndTheBandBracketsIt() throws {
        let f = try XCTUnwrap(WeightPlanForecast.forecast(startKg: 84, goalKg: 78, fractionPerWeek: 0.005, maintenanceKcal: 2600))
        let days = try XCTUnwrap(f.days)
        XCTAssertGreaterThan(days, 100); XCTAssertLessThan(days, 110)
        XCTAssertLessThan(try XCTUnwrap(f.fastestDays), days)
        XCTAssertGreaterThan(try XCTUnwrap(f.slowestDays), days)
        XCTAssertEqual(f.holdKcal, 2600 - 25 * 6, "the lighter body burns less")
        XCTAssertFalse(f.floorLimited)
        XCTAssertEqual(f.path.first?.kg, 84); XCTAssertEqual(f.path.last?.kg, 78)
        let weekly = zip(f.path, f.path.dropFirst()).map { $0.kg - $1.kg }.dropLast()
        XCTAssertGreaterThan(try XCTUnwrap(weekly.first), try XCTUnwrap(weekly.last), "each week loses a little less")
    }

    func testTheFloorSlowsAPaceThatWouldStarve() throws {
        let f = try XCTUnwrap(WeightPlanForecast.forecast(startKg: 60, goalKg: 55, fractionPerWeek: 0.01, maintenanceKcal: 1700))
        XCTAssertTrue(f.floorLimited, "1 % of 60 kg is 660 kcal; 1,700 − 660 is under 1,200")
        let free = try XCTUnwrap(WeightPlanForecast.forecast(startKg: 60, goalKg: 55, fractionPerWeek: 0.01, maintenanceKcal: 3000))
        XCTAssertLessThan(try XCTUnwrap(free.days), try XCTUnwrap(f.days))
    }

    func testGainingHasNoFloorAndHoldsHigher() throws {
        let f = try XCTUnwrap(WeightPlanForecast.forecast(startKg: 70, goalKg: 73, fractionPerWeek: 0.0025, maintenanceKcal: 2500))
        XCTAssertNotNil(f.days)
        XCTAssertEqual(f.holdKcal, 2580, "2,575, to the nearest 10")
        XCTAssertFalse(f.floorLimited)
    }

    func testNothingToForecast() {
        XCTAssertNil(WeightPlanForecast.forecast(startKg: 80, goalKg: 80, fractionPerWeek: 0.005, maintenanceKcal: 2500))
        XCTAssertNil(WeightPlanForecast.forecast(startKg: 80, goalKg: 75, fractionPerWeek: 0, maintenanceKcal: 2500))
        let stuck = WeightPlanForecast.forecast(startKg: 50, goalKg: 45, fractionPerWeek: 0.01, maintenanceKcal: 1200)
        XCTAssertNil(stuck?.days, "at the floor already, the plan cannot get there")
    }

    func testNoDeficitUnderEighteenOrWhenUnderweight() {
        XCTAssertTrue(WeightPlanForecast.allowsDeficit(weightKg: 84, heightCm: 180, ageYears: 30))
        XCTAssertFalse(WeightPlanForecast.allowsDeficit(weightKg: 84, heightCm: 180, ageYears: 17))
        XCTAssertFalse(WeightPlanForecast.allowsDeficit(weightKg: 55, heightCm: 180, ageYears: 30), "BMI 17")
        XCTAssertTrue(WeightPlanForecast.allowsDeficit(weightKg: 60, heightCm: 180, ageYears: nil), "BMI 18.5")
    }
}

extension WeightPlanForecastTests {
    /// Break weeks hold the weight, so the goal comes later, and a plan already into its pattern counts on from there.
    func testBreaksPushTheGoalOut() throws {
        let straight = try XCTUnwrap(WeightPlanForecast.forecast(startKg: 84, goalKg: 78, fractionPerWeek: 0.005,
                                                                 maintenanceKcal: 2600)?.days)
        let threeOne = try XCTUnwrap(WeightPlanForecast.forecast(startKg: 84, goalKg: 78, fractionPerWeek: 0.005,
                                                                 maintenanceKcal: 2600, breaks: (21, 7))?.days)
        let twoTwo = try XCTUnwrap(WeightPlanForecast.forecast(startKg: 84, goalKg: 78, fractionPerWeek: 0.005,
                                                               maintenanceKcal: 2600, breaks: (14, 14))?.days)
        XCTAssertGreaterThan(threeOne, straight)
        XCTAssertGreaterThan(twoTwo, threeOne)
        XCTAssertTrue(WeightPlanForecast.isBreak(day: 21, on: 21, off: 7))
        XCTAssertFalse(WeightPlanForecast.isBreak(day: 20, on: 21, off: 7))
        XCTAssertFalse(WeightPlanForecast.isBreak(day: -1, on: 21, off: 7))
    }
}
