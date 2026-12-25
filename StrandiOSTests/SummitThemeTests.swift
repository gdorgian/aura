import StrandAnalytics
import SwiftUI
import WhoopStore
import XCTest
@testable import NOOP_Staging

/// The choices Summit brought to the kit, its scenes by the hour, and the days on its two cards.
@MainActor
final class SummitThemeTests: XCTestCase {
    private let summit = NoopThemeRecipe.summit

    private func calendar(_ zone: String = "Europe/Athens", first: Int = 2) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        calendar.firstWeekday = first
        return calendar
    }

    private func date(_ calendar: Calendar, _ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    // MARK: The recipe

    func testTheOtherThemesKeepTheirLook() {
        for recipe in NoopThemeRecipe.all + [.aura] where recipe.id != "summit" {
            XCTAssertEqual(recipe.tile, NoopThemeRecipe.aura.tile, recipe.id)
            XCTAssertNotEqual(recipe.ages, .contours, recipe.id)
            XCTAssertEqual(recipe.vitals, .line, recipe.id)
            XCTAssertNotEqual(recipe.style.controls, .colored, recipe.id)
            XCTAssertNotEqual(recipe.page.scene, .mountains, recipe.id)
            XCTAssertNotEqual(recipe.figures, .serif, recipe.id)
            XCTAssertNil(recipe.card.ink, recipe.id)
            XCTAssertFalse(recipe.ring.glass, recipe.id)
            XCTAssertNotEqual(recipe.tab, .light, recipe.id)
            XCTAssertNil(recipe.action, recipe.id)
            XCTAssertNil(recipe.page.red, recipe.id)
            XCTAssertNil(recipe.page.blue, recipe.id)
            XCTAssertEqual(recipe.about(food: true, weight: true), recipe, recipe.id)
        }
    }

    func testFoodAndWeightHaveTheirOwnColours() {
        XCTAssertEqual(summit.about(section: "tile-food").tones.move, summit.tones.food)
        XCTAssertEqual(summit.about(section: "tile-weight").tones.body, summit.tones.weight)
        XCTAssertEqual(summit.about(section: "tile-effort"), summit)
    }

    /// The figure stands on the liquid, and the liquid of a colour no one chose by eye is worked out.
    func testAPaleFigureReadsOnEveryLiquid() {
        for hex: UInt32 in [0x43D08F, 0xF2C75C, 0xFF8078, 0xB5A6FA, 0x74A7FF, 0x62CBEA, 0xF5AD62, 0xD9CBB0, 0xC4F25C, 0xFFFFFF, 0x204060] {
            let liquid = NoopKitLiquid(NoopKitLiquid.Tone(hex)), ink = NoopKitLiquid.Tone(0xF7F1E6)
            for tone in [liquid.top, liquid.foot] {
                XCTAssertGreaterThanOrEqual((ink.light + 0.05) / (tone.light + 0.05), 3, String(hex, radix: 16))
            }
        }
    }

    // MARK: The scene

    private func scene(_ hour: Int, _ minute: Int = 0, sun: (altitude: Double, azimuth: Double)? = nil) -> NoopKitScene {
        let c = calendar()
        return NoopKitScene.at(date(c, 2026, 12, 25, hour, minute), sun: sun, calendar: c)
    }

    func testTheSceneFollowsTheSun() {
        XCTAssertEqual(scene(12, sun: (-7, 100)), .night)
        XCTAssertEqual(scene(12, sun: (-6, 110)), .dawn)
        XCTAssertEqual(scene(12, sun: (8, 120)), .dawn)
        XCTAssertEqual(scene(12, sun: (9, 120)), .day)
        XCTAssertEqual(scene(12, sun: (5, 235)), .evening)
        XCTAssertEqual(scene(12, sun: (-20, 300)), .night)
    }

    func testWithoutAPlaceTheClockDecides() {
        XCTAssertEqual(scene(5, 59), .night)
        XCTAssertEqual(scene(6), .dawn)
        XCTAssertEqual(scene(8), .day)
        XCTAssertEqual(scene(18), .evening)
        XCTAssertEqual(scene(21), .night)
        XCTAssertEqual(scene(0), .night)
    }

    /// A header the wearer kept gets the theme's glass behind it; one with its own ground does not.
    func testAHeaderWithoutAGroundGetsTheThemesGlass() {
        for theme in [summit, .flare] {
            for section in ["rings-donuts", "rings-neon", "breathe", "heart-zones", "rings-halo", "rings-grain"] {
                XCTAssertTrue(NoopKitHeaderGround.needed(section, in: theme), section)
            }
            for section in [theme.headerID, "rings-outline", "rings-forest", "rings-flare", "rings-summit"] {
                XCTAssertFalse(NoopKitHeaderGround.needed(section, in: theme), section)
            }
        }
    }

    // MARK: The days

    func testTwentyWeeksEndWithTheShownDay() {
        let grid = NoopDayGrid(weeks: 20, to: date(calendar(), 2026, 12, 24), calendar: calendar())
        XCTAssertEqual(grid.days.count, 137)
        XCTAssertEqual(grid.days.first, "2026-08-10")
        XCTAssertEqual(grid.days.last, "2026-12-24")
        XCTAssertEqual(grid.months.map(\.column), [0, 3, 7, 11, 16])
    }

    func testAYearsEndIsADayLikeAnyOther() {
        let grid = NoopDayGrid(weeks: 12, to: date(calendar(), 2027, 1, 3, 23, 59), calendar: calendar())
        XCTAssertEqual(grid.days.count, 84)
        XCTAssertEqual(Array(grid.days.suffix(4)), ["2026-12-31", "2027-01-01", "2027-01-02", "2027-01-03"])
    }

    func testAChangeOfTheClocksNeitherDropsNorRepeatsADay() {
        // In Beirut, Cairo and Santiago the clocks change at midnight.
        for zone in ["Europe/Athens", "America/New_York", "Asia/Beirut", "Africa/Cairo", "America/Santiago"] {
            for (month, first) in [(4, 1), (5, 2), (11, 7)] {
                let c = calendar(zone, first: first), grid = NoopDayGrid(weeks: 20, to: c.startOfDay(for: date(c, 2026, month, 28)), calendar: c)
                XCTAssertEqual(grid.days.last, String(format: "2026-%02d-28", month), zone)
                XCTAssertEqual(Set(grid.days).count, grid.days.count, zone)
                XCTAssertTrue(zip(grid.days, grid.days.dropFirst()).allSatisfy { $0 < $1 }, zone)
                XCTAssertTrue((134...140).contains(grid.days.count), zone)
            }
        }
    }

    private func day(_ key: String, asleep: Double? = nil, recovery: Double? = nil, strain: Double? = nil, workouts: Int? = nil) -> DailyMetric {
        DailyMetric(day: key, totalSleepMin: asleep, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil, disturbances: nil, restingHr: nil, avgHrv: nil,
                    recovery: recovery, strain: strain, exerciseCount: workouts)
    }

    func testTheCalendarCountsEachColourAndTakesTheRingsScoreForTheShownDay() throws {
        let c = calendar(), last = date(c, 2027, 1, 1)
        let loaded = NoopScoreCalendarCard.build(
            days: [day("2026-12-30", recovery: 33.9, strain: 70), day("2026-12-31", recovery: 34), day("2027-01-01", recovery: 10)],
            sleep: [("2026-12-31", 85), ("2027-01-01", 40)], today: [.sleep: nil, .recovery: 67, .strain: nil], last: last, calendar: c)
        XCTAssertEqual(loaded.scores[.recovery]?.counts, [1, 1, 1])
        XCTAssertEqual(loaded.scores[.sleep]?.counts, [1, 0, 1])
        XCTAssertEqual(loaded.scores[.strain]?.counts, [0, 0, 1])
        XCTAssertEqual(loaded.scores[.recovery]?.values.last ?? nil, 67)
        XCTAssertEqual(try XCTUnwrap(loaded.scores[.recovery]).share(2), 1.0 / 3, accuracy: 0.001)
        let empty = NoopScoreCalendarCard.build(days: [], sleep: [], today: [:], last: last, calendar: c)
        XCTAssertEqual(empty.scores[.recovery]?.scored, 0)
        XCTAssertEqual(empty.scores[.recovery]?.share(2), 0)
    }

    func testAHiddenSessionLeavesARestDay() {
        let c = calendar(), last = date(c, 2027, 1, 1)
        // The day still has its stored count and strain; only the list of activities says what the wearer kept.
        let days = [day("2026-12-31", strain: 80, workouts: 1), day("2027-01-01", asleep: 600, strain: 80, workouts: 1)]
        let hidden = NoopTrainingGridCard.build(days: days, sessions: [], strain: nil, last: last, calendar: c)
        XCTAssertEqual(hidden.days.trained, 0)
        let shown = NoopTrainingGridCard.build(days: days, sessions: [Int(date(c, 2026, 12, 31, 23, 30).timeIntervalSince1970)], strain: nil, last: last, calendar: c)
        XCTAssertEqual(shown.days.trained, 1)
        XCTAssertEqual(shown.days.levels.suffix(2), [.hard, .rest])
        XCTAssertEqual(shown.days.span, 2)
        XCTAssertNil(shown.days.perWeek)
    }

    func testTrainingDaysAWeekCountFromTheFirstRecord() {
        let keys = NoopDayGrid(weeks: 12, to: date(calendar(), 2026, 12, 27), calendar: calendar()).days
        let week = Array(keys.suffix(14))
        let days = NoopTrainingDays(days: keys, asleep: [week[0]: 480, week[1]: 479], strain: [week[2]: 66.6, week[3]: 66.7], workouts: [week[2], week[3], week[5]], need: 480)
        XCTAssertEqual(days.span, 14)
        XCTAssertEqual(days.perWeek, 1.5)
        XCTAssertEqual(days.onTarget, 1)
        XCTAssertEqual(days.levels.suffix(12).prefix(2), [.trained, .hard])
        XCTAssertEqual(NoopTrainingDays(days: keys, asleep: [:], strain: [:], workouts: [], need: 480).span, 0)
    }

    // MARK: Every state draws

    func testTheCardsDrawEmptyWithOneDayAndFull() {
        let c = Calendar.current, last = Date(), keys = NoopDayGrid(weeks: 20, to: last, calendar: c).days
        func draws(_ view: some View, _ name: String) {
            XCTAssertNotNil(ImageRenderer(content: view.noopKit(summit, .neutral).frame(width: 360)).uiImage, name)
        }
        for (name, kept) in [("empty", 0), ("one", 1), ("full", keys.count)] {
            let days = keys.suffix(kept).enumerated().map { day($1, asleep: 480, recovery: Double($0 * 7 % 100), strain: Double($0 * 11 % 100)) }
            let calendar = NoopScoreCalendarCard.build(days: days, sleep: days.map { ($0.day, 80) }, today: [:], last: last)
            for score in NoopScoreCalendarCard.Score.allCases {
                draws(NoopScoreCalendarFace(recipe: summit, loaded: calendar, score: .constant(score)), "\(name) \(score)")
            }
            let sessions = kept == 0 ? [] : [Int(last.timeIntervalSince1970)]
            draws(NoopTrainingGridFace(recipe: summit, loaded: NoopTrainingGridCard.build(days: days, sessions: sessions, strain: nil, last: last)), name)
        }
        draws(NoopScoreCalendarFace(recipe: summit, loaded: nil, score: .constant(.sleep)), "loading")
        draws(NoopTrainingGridFace(recipe: summit, loaded: nil), "loading")
    }

    // MARK: A vital's nights

    func testTheNightsKeepTheirGapsAcrossTheYear() throws {
        let vital = try XCTUnwrap(NoopVital(reading: BodyVitalReading(
            key: "rhr", label: "rhr", unit: "bpm", value: 54, format: { "\($0)" }, banding: VitalBands.Result(band: .inRange, basis: .personal, nights: 20),
            metricColor: .clear, day: "2027-01-02", source: nil, missingCaption: "",
            personal: BaselineState(baseline: 55, spread: 2, nValid: 20, nightsSinceUpdate: 0, status: .trusted))))
        var rows = [day("2026-12-31"), day("2027-01-01")]
        rows[0] = DailyMetric(day: "2026-12-31", totalSleepMin: nil, efficiency: nil, deepMin: nil, remMin: nil, lightMin: nil, disturbances: nil, restingHr: 60, avgHrv: nil,
                              recovery: nil, strain: nil, exerciseCount: nil)
        let nights = NoopKitNights.of(vital, in: rows, to: "2027-01-02", fahrenheit: false)
        XCTAssertEqual(nights.count, NoopKitNights.count)
        XCTAssertEqual(nights.suffix(3), [60, nil, 54])
    }
}
