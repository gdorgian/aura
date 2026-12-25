import XCTest
@testable import NOOP_Staging

/// A rainbow only where nature would put one: a shower with the sun out behind the wearer, never hours of
/// steady winter rain.
final class DaySkyRainbowTests: XCTestCase {
    private func utc(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
        var c = DateComponents(); c.year = y; c.month = m; c.day = d; c.hour = h; c.minute = min
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        return cal.date(from: c)!
    }

    private func sun(_ date: Date) -> Double { DaySky.sunPosition(at: date, lat: 37.98, lon: 23.73).altitude }

    private func bow(_ condition: DaySky.Condition, sun: Double, low: Double, mid: Double, high: Double = 0.2,
                     tempC: Double, precip: Double?, showers: Double?) -> Bool {
        DaySky.rainbowWeather(condition: condition, sunAltitude: sun, clouds: DaySky.Clouds(low: low, mid: mid, high: high),
                              tempC: tempC, precipMm: precip, showersMm: showers)
    }

    /// Athens, a rainy December midday (sun about 28° up) under broken cloud: steady rain from a front, no
    /// showers. The old rule drew a bow here for hours.
    func testSteadyDecemberRainInAthensGivesNoRainbow() {
        let s = sun(utc(2026, 12, 10, 11, 0))
        XCTAssertEqual(s, 28, accuracy: 2)
        XCTAssertFalse(bow(.rain, sun: s, low: 0.5, mid: 0.7, tempC: 12, precip: 0.3, showers: 0))
        XCTAssertFalse(bow(.drizzle, sun: s, low: 0.3, mid: 0.4, tempC: 12, precip: 0.05, showers: 0.05))
        // The same open sky as the December shower below, but steady rain: showers alone decide it.
        XCTAssertFalse(bow(.rain, sun: s, low: 0.45, mid: 0.2, tempC: 13, precip: 0.15, showers: 0))
    }

    /// A summer evening shower in Athens, the sky open toward the low western sun: a bow.
    func testSummerEveningShowerGivesRainbow() {
        let s = sun(utc(2026, 6, 20, 16, 30))
        XCTAssertEqual(s, 15, accuracy: 4)
        XCTAssertTrue(bow(.rain, sun: s, low: 0.4, mid: 0.1, tempC: 24, precip: 0.2, showers: 0.2))
    }

    /// Winter rainbows are real: a sunny December afternoon shower gives one too. The fault was steady rain.
    func testDecemberShowerInSunshineGivesRainbow() {
        let s = sun(utc(2026, 12, 10, 13, 0))
        XCTAssertTrue(bow(.rain, sun: s, low: 0.45, mid: 0.2, tempC: 13, precip: 0.15, showers: 0.15))
    }

    func testWhatHidesTheBow() {
        // Sleet weather, a high sun, a heavy downpour overhead, a closed deck, an older reading without showers.
        XCTAssertFalse(bow(.rain, sun: 15, low: 0.4, mid: 0.1, tempC: 2, precip: 0.2, showers: 0.2))
        XCTAssertFalse(bow(.rain, sun: 45, low: 0.4, mid: 0.1, tempC: 24, precip: 0.2, showers: 0.2))
        XCTAssertFalse(bow(.rain, sun: 15, low: 0.4, mid: 0.1, tempC: 24, precip: 3, showers: 3))
        XCTAssertFalse(bow(.downpour, sun: 15, low: 0.4, mid: 0.1, tempC: 24, precip: 3, showers: 3))
        XCTAssertFalse(bow(.rain, sun: 15, low: 0.9, mid: 0.6, tempC: 24, precip: 0.2, showers: 0.2))
        XCTAssertFalse(bow(.rain, sun: 15, low: 0.4, mid: 0.1, tempC: 24, precip: 0.2, showers: nil))
        // Mostly steady rain with a little convective in it.
        XCTAssertFalse(bow(.rain, sun: 15, low: 0.4, mid: 0.1, tempC: 24, precip: 0.4, showers: 0.1))
        // Night.
        XCTAssertFalse(bow(.rain, sun: -5, low: 0.4, mid: 0.1, tempC: 24, precip: 0.2, showers: 0.2))
    }

    func testABowLastsMinutesNotTheHalfHourToTheNextReading() {
        XCTAssertLessThanOrEqual(DaySky.rainbowSpan, 15 * 60)
    }
}
