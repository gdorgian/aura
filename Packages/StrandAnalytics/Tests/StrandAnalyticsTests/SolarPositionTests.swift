import XCTest
@testable import StrandAnalytics

/// Reference times are published sun tables (local times converted to UTC), rounded to the minute.
final class SolarPositionTests: XCTestCase {

    private func assertSun(_ day: TimeInterval, lat: Double, lon: Double, rise: TimeInterval, set: TimeInterval,
                           file: StaticString = #filePath, line: UInt = #line) {
        guard let s = SolarPosition.sunTimes(utcDay: day, latitude: lat, longitude: lon) else {
            return XCTFail("expected a sunrise and a sunset", file: file, line: line)
        }
        XCTAssertEqual(s.sunrise, rise, accuracy: 180, "sunrise", file: file, line: line)
        XCTAssertEqual(s.sunset, set, accuracy: 180, "sunset", file: file, line: line)
    }

    func testLondonMidsummer() {
        // 21 Jun 2026: 04:43 and 21:21 BST.
        assertSun(1_782_043_200, lat: 51.5074, lon: -0.1278, rise: 1_782_013_380, set: 1_782_073_260)
    }

    func testAthensDecember() {
        // 12 Dec 2026: 07:31 and 17:05 EET.
        assertSun(1_797_076_800, lat: 37.9838, lon: 23.7275, rise: 1_797_053_460, set: 1_797_087_900)
    }

    func testTokyoEquinoxSunriseFallsOnThePreviousUTCDay() {
        // 20 Mar 2026: 05:45 and 17:52 JST, so sunrise is 20:45 UTC on 19 Mar.
        assertSun(1_774_008_000, lat: 35.6762, lon: 139.6503, rise: 1_773_953_100, set: 1_773_996_720)
    }

    func testPolarDayAndNightHaveNoSunTimes() {
        // Tromso: midnight sun on 21 Jun, polar night on 21 Dec.
        XCTAssertNil(SolarPosition.sunTimes(utcDay: 1_782_043_200, latitude: 69.6492, longitude: 18.9553))
        XCTAssertNil(SolarPosition.sunTimes(utcDay: 1_797_854_400, latitude: 69.6492, longitude: 18.9553))
        XCTAssertTrue(SolarPosition.isDaylight(utc: 1_782_043_200 - 12 * 3600, latitude: 69.6492, longitude: 18.9553))
        XCTAssertFalse(SolarPosition.isDaylight(utc: 1_797_854_400, latitude: 69.6492, longitude: 18.9553))
    }

    func testDaylightAgreesWithSunTimes() {
        let s = SolarPosition.sunTimes(utcDay: 1_797_076_800, latitude: 37.9838, longitude: 23.7275)!
        XCTAssertFalse(SolarPosition.isDaylight(utc: s.sunrise - 300, latitude: 37.9838, longitude: 23.7275))
        XCTAssertTrue(SolarPosition.isDaylight(utc: s.sunrise + 300, latitude: 37.9838, longitude: 23.7275))
        XCTAssertTrue(SolarPosition.isDaylight(utc: s.sunset - 300, latitude: 37.9838, longitude: 23.7275))
        XCTAssertFalse(SolarPosition.isDaylight(utc: s.sunset + 300, latitude: 37.9838, longitude: 23.7275))
    }

    func testDayOfYear() {
        XCTAssertEqual(SolarPosition.yearAndDay(daysSince1970: 1_735_646_400 / 86_400).day, 366)   // 31 Dec 2024
        XCTAssertEqual(SolarPosition.yearAndDay(daysSince1970: 1_772_323_200 / 86_400).day, 60)    // 1 Mar 2026
        XCTAssertEqual(SolarPosition.yearAndDay(daysSince1970: 0).year, 1970)
    }
}
