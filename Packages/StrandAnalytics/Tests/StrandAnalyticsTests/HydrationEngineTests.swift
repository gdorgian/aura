import XCTest
@testable import StrandAnalytics

/// Locks the hydration engine: window, need, food water, pace and freshness.
final class HydrationEngineTests: XCTestCase {
    typealias H = HydrationEngine

    // MARK: Window

    func testWindowFallsBackToDefaults() {
        XCTAssertEqual(H.window(todayWake: nil, recentWakes: [], recentBeds: []), .init(start: 7, end: 21))
    }

    func testWindowUsesTodaysWakeAndMedianBedtime() {
        let w = H.window(todayWake: 6.5, recentWakes: [8, 8, 8], recentBeds: [23, 24.5, 24])
        XCTAssertEqual(w, .init(start: 6.5, end: 22))
    }

    func testWindowUsesMedianWakeWhenTodayIsUnknown() {
        XCTAssertEqual(H.window(todayWake: nil, recentWakes: [7, 9, 8], recentBeds: []).start, 8)
    }

    func testShortWindowIsStretched() {
        let w = H.window(todayWake: 14, recentWakes: [], recentBeds: [22])
        XCTAssertEqual(w.end, 22, accuracy: 1e-9)
    }

    // MARK: Need

    func testTurnoverMatchesThePapersWorkedExamples() {
        // Yamada et al. 2022: 20 y, PAL 1.75, 10 °C, 50% humidity, sea level → man 70 kg 3.2 L, woman 60 kg 2.7 L.
        let mild = H.Weather(meanC: 10, humidity: 50, altitudeM: 0)
        XCTAssertEqual(H.turnoverML(body: .init(age: 20, sex: "male", weightKg: 70), pal: 1.75, weather: mild), 3184, accuracy: 1)
        XCTAssertEqual(H.turnoverML(body: .init(age: 20, sex: "female", weightKg: 60), pal: 1.75, weather: mild), 2666, accuracy: 1)
    }

    func testFatFreeMassUsesEquationTwo() {
        let w = H.Weather(meanC: 10, humidity: 50, altitudeM: 0)
        // 861.9·1.75 + 37.34·60 + 4.288·50 − 0.3625·400 + 29.42·20 + 1.937·100 − 23.15·10 − 984.8
        XCTAssertEqual(H.turnoverML(body: .init(age: 20, sex: "male", weightKg: 70, fatFreeKg: 60), pal: 1.75, weather: w),
                       3383.9, accuracy: 1)
    }

    func testNeedSplitsIntoBodyActivityAndWeather() {
        let body = H.Body(age: 30, sex: "male", weightKg: 80)
        let n = H.need(body: body, pal: 1.75, weather: .init(meanC: 25, humidity: 60, altitudeM: 0))
        let ref = H.turnoverML(body: body, pal: 1.5, weather: H.referenceWeather) * 0.85
        XCTAssertEqual(Double(n.baseML), ref, accuracy: 1)
        XCTAssertEqual(n.activityML, 229)   // 1076 · 0.25 · 0.85
        XCTAssertEqual(n.weatherML, 467)    // (1.865·(625−225) − 19.66·10) · 0.85
        // A light day in mild weather is the base alone.
        let quiet = H.need(body: body, pal: nil, weather: nil)
        XCTAssertEqual(quiet.activityML, 0)
        XCTAssertEqual(quiet.weatherML, 0)
    }

    func testAManLikeTheOwnerDrinksFarLessThanThreePointSeven() {
        // 30 y, 80 kg, PAL 1.6, Athens November (16 °C, 70%), no food logged: about 2.4 L to drink.
        let n = H.need(body: .init(age: 30, sex: "male", weightKg: 80), pal: 1.6,
                       weather: .init(meanC: 16, humidity: 70, altitudeM: 100), foodLogged: false)
        XCTAssertEqual(n.totalML, 2450)
    }

    func testOwnBaseReplacesTheBaseAndTakesNoFoodCredit() {
        let body = H.Body(age: 30, sex: "male", weightKg: 80)
        let n = H.need(body: body, pal: 1.75, weather: nil, ownBaseML: 3000, foodLogged: false)
        XCTAssertEqual(n.baseML, 3000)
        XCTAssertEqual(n.foodCreditML, 0)
        XCTAssertTrue(n.ownBase)
        XCTAssertEqual(n.totalML, 3250)     // 3000 + 229, to the nearest 50
        XCTAssertGreaterThan(n.workedBaseML, 0)
        XCTAssertEqual(H.need(body: body, pal: nil, weather: nil, ownBaseML: 200).baseML, 1000)
    }

    func testOutOfRangePALIsClamped() {
        let body = H.Body(age: 30, sex: "male", weightKg: 80)
        XCTAssertEqual(H.need(body: body, pal: 9, weather: nil).activityML, H.need(body: body, pal: 2.5, weather: nil).activityML)
    }

    // MARK: Water after a hard workout

    private let runner = H.Body(age: 30, sex: "male", weightKg: 80)
    private func need(_ workouts: [Double], pal: Double? = nil, own: Int? = nil) -> H.Need {
        H.need(body: runner, pal: pal, weather: nil, ownBaseML: own, workoutKcal: H.creditedWorkoutKcal(workouts))
    }

    func testARestDayAndALightWalkAddNothing() {
        XCTAssertEqual(need([]), H.need(body: runner, pal: nil, weather: nil))
        XCTAssertEqual(need([150]).workoutML, 0)
        XCTAssertEqual(need([200]).workoutML, 0)
    }

    func testAHardWorkoutAddsWaterThatDay() {
        XCTAssertEqual(need([650]).workoutML, 450)
        XCTAssertEqual(need([650]).totalML, need([]).totalML + 450)
        XCTAssertEqual(need([400, 250]).workoutML, 450, "two sessions count as one day's work")
    }

    func testTheExtraStopsAtTheCeiling() {
        XCTAssertEqual(need([1200]).workoutML, 1000)
        XCTAssertEqual(need([4000]).workoutML, 1000)
    }

    func testACorrectedOrDeletedWorkoutCorrectsTheGoal() {
        XCTAssertEqual(need([500]).workoutML, 300)
        XCTAssertEqual(need([]).workoutML, 0)
        XCTAssertEqual(need([.nan, -300]).workoutML, 0)
    }

    func testAGoalSetByHandStays() {
        XCTAssertEqual(need([900], own: 3000).totalML, need([], own: 3000).totalML)
    }

    func testAWorkoutNeverCountsTwiceInTheWeekAfter() {
        let bmr = 1700.0, ordinary = 2550.0
        let rest = H.averagePAL(days: Array(repeating: (ordinary, 0), count: 7), bmr: bmr)!
        for kcal in [650.0, 1000, 1800] {
            let credited = H.creditedWorkoutKcal([kcal])
            // Each of the seven days after has the workout's day once in its week.
            for place in 0..<7 {
                var week = Array(repeating: (totalKcal: ordinary, creditedKcal: 0.0), count: 7)
                week[place] = (ordinary + kcal, credited)
                let after = H.averagePAL(days: week, bmr: bmr)!
                // Only the part that was not given back that day is left in the average.
                XCTAssertEqual(after - rest, (kcal - credited) / bmr / 7, accuracy: 1e-9)
                XCTAssertLessThan(need([], pal: after).activityML - need([], pal: rest).activityML, 70)
            }
        }
        XCTAssertEqual(rest, 1.5, accuracy: 1e-9)
    }

    func testTheAverageNeedsThreeDaysAndNeverReadsUnderRest() {
        XCTAssertNil(H.averagePAL(days: [(2500, 0), (2500, 0)], bmr: 1700))
        XCTAssertNil(H.averagePAL(days: Array(repeating: (2500, 0), count: 5), bmr: 0))
        XCTAssertEqual(H.averagePAL(days: Array(repeating: (1900, 900), count: 3), bmr: 1700), 1)
    }

    func testMeasuredSweatRate() {
        // 0.8 kg lost + 250 ml drunk − 0.2 g/kcal · 600 = 930 ml over 600 kcal.
        XCTAssertEqual(H.measuredSweatRate(kgBefore: 70, kgAfter: 69.2, drankML: 250, kcal: 600)!, 1.55, accuracy: 1e-9)
        XCTAssertNil(H.measuredSweatRate(kgBefore: 70, kgAfter: 70.5, drankML: 0, kcal: 600))
        XCTAssertNil(H.measuredSweatRate(kgBefore: 70, kgAfter: 69, drankML: 0, kcal: 20))
    }

    func testLearnSweatRateMovesAQuarter() {
        XCTAssertEqual(H.learnSweatRate(previous: nil, measured: 1.4), 1.4)
        XCTAssertEqual(H.learnSweatRate(previous: 1.0, measured: 2.0), 1.25)
    }

    // MARK: Food water

    func testMeasuredWaterWins() {
        XCTAssertEqual(H.foodWaterML(.init(grams: 200, waterG: 171, isDrink: false)), 171)
    }

    func testMassBalanceMatchesUsdaForJuiceMilkAndApple() {
        // USDA per 100 g, water in brackets: orange juice (88.3), whole milk (88.1), apple (85.6).
        let juice = H.foodWaterML(.init(grams: 100, proteinG: 0.7, carbsG: 10.4, fatG: 0.2, fiberG: 0.2, isDrink: true, carbsIncludeFiber: true))!
        let milk = H.foodWaterML(.init(grams: 100, proteinG: 3.15, carbsG: 4.8, fatG: 3.25, isDrink: true))!
        let apple = H.foodWaterML(.init(grams: 100, proteinG: 0.26, carbsG: 13.8, fatG: 0.17, fiberG: 2.4, isDrink: false, carbsIncludeFiber: true))!
        XCTAssertEqual(juice, 88.3, accuracy: 1.5)
        XCTAssertEqual(milk, 88.1, accuracy: 1.5)
        XCTAssertEqual(apple, 85.6, accuracy: 2)
    }

    func testEuLabelSubtractsFibreSeparately() {
        let p = H.Portion(grams: 100, proteinG: 1, carbsG: 10, fatG: 0, fiberG: 3, isDrink: false)
        XCTAssertEqual(H.foodWaterML(p)!, 100 - 1 - 10 - 3 - 1.5, accuracy: 1e-9)
    }

    func testAlcoholCountsHalfThenNothing() {
        // Beer about 3.9% alcohol by weight, wine about 10%.
        let beer = H.foodWaterML(.init(grams: 330, waterG: 305, alcoholG: 13, isDrink: true))!
        let wine = H.foodWaterML(.init(grams: 150, waterG: 129, alcoholG: 15.6, isDrink: true))!
        XCTAssertEqual(beer, 152.5)
        XCTAssertEqual(wine, 0)
    }

    func testDrinkFactorsFollowThePublishedFigures() {
        // As much stays as from still water (Maughan 2016); juice is about 90% water.
        for full in ["water", "sparkling", "electrolyte", "tea", "coffee", "milk"] { XCTAssertEqual(H.drinkFactors[full], 1, full) }
        XCTAssertEqual(H.drinkFactors["juice"], 0.9)
        // 10 ml of urine per gram of alcohol (Eggleton 1942), rounded to the nearest half.
        for (drink, waterMl, alcoholG) in [("beer", 95.0, 4.0), ("wine", 88.0, 9.5)] {
            let kept = max(0, waterMl - 10 * alcoholG) / 100
            XCTAssertEqual(H.drinkFactors[drink]!, (kept * 2).rounded() / 2, drink)
        }
        XCTAssertEqual(H.drinkFactors.count, 9)
    }

    func testABeerCountsTheSameAsADrinkAndAsAFood() {
        let asFood = H.foodWaterML(.init(grams: 500, waterG: 460, alcoholG: 20, isDrink: true))!
        XCTAssertEqual(asFood / 460, H.drinkFactors["beer"])
        XCTAssertEqual(H.alcoholFactor(share: 0.004), 1, "alcohol-free beer counts in full")
    }

    func testNoCreditWithoutEnoughData() {
        XCTAssertNil(H.foodWaterML(.init(grams: 100, proteinG: 5, isDrink: false)))
        XCTAssertNil(H.foodWaterML(.init(grams: 0, waterG: 10, isDrink: true)))
    }

    func testDryFoodNeverGoesNegative() {
        XCTAssertEqual(H.foodWaterML(.init(grams: 30, proteinG: 8, carbsG: 15, fatG: 9, isDrink: false)), 0)
    }

    // MARK: Pace

    func testDefaultShapeSumsToOneAndFrontLoads() {
        XCTAssertEqual(H.defaultShape.reduce(0, +), 1, accuracy: 1e-9)
        let w = H.Window(start: 7, end: 21)
        XCTAssertEqual(H.paceShare(hour: 6, window: w), 0)
        XCTAssertEqual(H.paceShare(hour: 21, window: w), 1)
        XCTAssertEqual(H.paceShare(hour: 14, window: w), 0.57, accuracy: 1e-9)
    }

    func testPaceIsMonotonic() {
        let w = H.Window(start: 7, end: 21)
        var last = -1.0
        for i in 0...140 {
            let s = H.paceShare(hour: 7 + Double(i) / 10, window: w)
            XCTAssertGreaterThanOrEqual(s, last)
            last = s
        }
    }

    func testLearnedShapeBlendsTowardHabit() {
        // Fourteen days of drinking only in the first slice: half default, half habit.
        let days = Array(repeating: [0.01, 0.02, 0.05], count: 14)
        let s = H.learnedShape(days: days)
        XCTAssertEqual(s.reduce(0, +), 1, accuracy: 1e-9)
        XCTAssertEqual(s[0], H.defaultShape[0] / 2 + 0.5, accuracy: 1e-9)
        XCTAssertEqual(s[9], H.defaultShape[9] / 2, accuracy: 1e-9)
    }

    func testThinDaysAreIgnored() {
        XCTAssertEqual(H.learnedShape(days: [[0.1, 0.2]]), H.defaultShape)
    }

    // MARK: Status

    func testFreshnessSteps() {
        let w = H.Window(start: 7, end: 21)
        // At 14:00 the default curve asks for 0.57 · 3200 = 1824 ml.
        XCTAssertEqual(H.status(totalML: 1800, needML: 3200, hour: 14, window: w).freshness, .fresh)
        XCTAssertEqual(H.status(totalML: 1600, needML: 3200, hour: 14, window: w).freshness, .dull)
        XCTAssertEqual(H.status(totalML: 1400, needML: 3200, hour: 14, window: w).freshness, .murky)
        let met = H.status(totalML: 3300, needML: 3200, hour: 20, window: w)
        XCTAssertTrue(met.goalMet)
        XCTAssertEqual(met.freshness, .fresh)
    }

    func testDeficitIsPaceMinusTotal() {
        let s = H.status(totalML: 1000, needML: 3200, hour: 14, window: .init(start: 7, end: 21))
        XCTAssertEqual(s.paceML, 1824, accuracy: 1e-6)
        XCTAssertEqual(s.deficitML, 824, accuracy: 1e-6)
    }

    // MARK: Reminders

    func testFirstReminderIsWhenAGlassBehind() {
        let w = H.Window(start: 7, end: 21)
        // 1000 ml drunk: at 14:00 pace asks 1824, 824 behind, so not yet a 1000 ml glass behind.
        let hours = H.reminderHours(totalML: 1000, needML: 3200, hour: 14, window: w, glassML: 1000)
        XCTAssertEqual(hours.count, 3)
        let first = hours[0]
        XCTAssertGreaterThan(first, 14)
        XCTAssertGreaterThan(3200 * H.paceShare(hour: first, window: w) - 1000, 1000)
        XCTAssertLessThanOrEqual(3200 * H.paceShare(hour: first - 1.0 / 12, window: w) - 1000, 1000)
        XCTAssertEqual(hours[1] - hours[0], H.reminderGapHours, accuracy: 1e-9)
    }

    func testAlreadyBehindFiresNow() {
        let hours = H.reminderHours(totalML: 0, needML: 3200, hour: 12, window: .init(start: 7, end: 21), glassML: 250)
        XCTAssertEqual(hours.first ?? 0, 12, accuracy: 1e-9)
    }

    func testNoneWhenMetOrUsedUp() {
        let w = H.Window(start: 7, end: 21)
        XCTAssertTrue(H.reminderHours(totalML: 3200, needML: 3200, hour: 12, window: w).isEmpty)
        XCTAssertTrue(H.reminderHours(totalML: 0, needML: 3200, hour: 12, window: w, sentHours: [8, 10, 11]).isEmpty)
    }

    func testRespectsGapAndWindowEnd() {
        let w = H.Window(start: 7, end: 21)
        let hours = H.reminderHours(totalML: 0, needML: 3200, hour: 17, window: w, glassML: 250, sentHours: [16.5])
        XCTAssertEqual(hours, [18.5, 20.5], accuracy: 1e-9)
        XCTAssertTrue(hours.allSatisfy { $0 <= w.end - 0.5 })
    }

    func testOnPaceDrinkerGetsNothingEarly() {
        let w = H.Window(start: 7, end: 21)
        // Exactly on pace at noon with a 250 ml glass: the first reminder waits until the curve pulls ahead.
        let total = 3200 * H.paceShare(hour: 12, window: w)
        let hours = H.reminderHours(totalML: total, needML: 3200, hour: 12, window: w, glassML: 250)
        XCTAssertGreaterThan(hours.first ?? 99, 12.5)
    }
}

extension HydrationEngineTests {
    func testFoodWaterDiscountsAlcohol() {
        // A 150 ml glass of wine (USDA: 86.6 g water, 10.6 g alcohol per 100 g): nothing.
        XCTAssertEqual(H.creditedFoodWaterML(waterG: 130, alcoholG: 16, solidsG: 4), 0)
        // A 330 ml beer (92 g water, 3.9 g alcohol per 100 g): half.
        XCTAssertEqual(H.creditedFoodWaterML(waterG: 304, alcoholG: 13, solidsG: 12), 152)
        // An orange: all of it.
        XCTAssertEqual(H.creditedFoodWaterML(waterG: 112, alcoholG: 0, solidsG: 16), 112)
    }

    func testDayHitAtEightyPercent() {
        XCTAssertTrue(H.dayHit(totalML: 2160, needML: 2700))
        XCTAssertFalse(H.dayHit(totalML: 2150, needML: 2700))
        XCTAssertFalse(H.dayHit(totalML: 100, needML: 0))
    }

    func testPerfectDayNeedsPaceAllDay() {
        let w = H.Window(start: 7, end: 21)
        // A glass every hour and a half from 7 to 20: never behind, goal met.
        let steady = stride(from: 7.0, through: 20, by: 1.5).map { (hour: $0, ml: 300.0) }
        XCTAssertTrue(H.perfectDay(drinks: steady, baseML: 0, needML: 2700, window: w, glassML: 250, untilHour: 21))
        // The same total, all in the evening: behind by midday.
        let late = (0..<10).map { (hour: 19.0 + Double($0) * 0.1, ml: 300.0) }
        XCTAssertFalse(H.perfectDay(drinks: late, baseML: 0, needML: 2700, window: w, glassML: 250, untilHour: 21))
        // On pace but short of the goal: not perfect.
        XCTAssertFalse(H.perfectDay(drinks: steady.prefix(3).map { $0 }, baseML: 0, needML: 2700, window: w, glassML: 2000, untilHour: 21))
    }
}

private func XCTAssertEqual(_ a: [Double], _ b: [Double], accuracy: Double, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.count, b.count, file: file, line: line)
    for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, file: file, line: line) }
}
