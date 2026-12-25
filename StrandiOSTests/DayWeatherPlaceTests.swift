#if os(iOS)
import XCTest
import CoreLocation
@testable import NOOP_Staging

/// "Near me" weather reads the neighbourhood: a position rounded to 0.01°, read again only
/// after a real move, never named.
final class DayWeatherPlaceTests: XCTestCase {
    private typealias Place = DayWeather.Place

    func testRoundsToAHundredthOfADegree() {
        let p = DayWeather.rounded(CLLocationCoordinate2D(latitude: 51.50736, longitude: -0.12776))
        XCTAssertEqual(p.lat, 51.51, accuracy: 1e-9)
        XCTAssertEqual(p.lon, -0.13, accuracy: 1e-9)
        XCTAssertEqual(p.name, "", "Near me is never named")
        let south = DayWeather.rounded(CLLocationCoordinate2D(latitude: -33.86882, longitude: 151.20929))
        XCTAssertEqual(south.lat, -33.87, accuracy: 1e-9)
        XCTAssertEqual(south.lon, 151.21, accuracy: 1e-9)
    }

    func testNoKeptPlaceTakesTheReading() {
        XCTAssertTrue(DayWeather.replaces(nil, with: Place(name: "", lat: 51.51, lon: -0.13)))
    }

    func testASmallMoveKeepsThePlace() {
        // One cell to its neighbour: 0.01° of latitude is about 1.1 km.
        let kept = Place(name: "", lat: 51.51, lon: -0.13)
        XCTAssertFalse(DayWeather.replaces(kept, with: Place(name: "", lat: 51.52, lon: -0.13)))
        XCTAssertFalse(DayWeather.replaces(kept, with: Place(name: "", lat: 51.51, lon: -0.13)))
    }

    func testARealMoveTakesTheNewPlace() {
        // Across town: about 5 km.
        let kept = Place(name: "", lat: 51.51, lon: -0.13)
        XCTAssertTrue(DayWeather.replaces(kept, with: Place(name: "", lat: 51.47, lon: -0.15)))
        // Just past the 1.5 km line.
        XCTAssertTrue(DayWeather.replaces(kept, with: Place(name: "", lat: 51.525, lon: -0.13)))
    }

    func testAPlaceKeptAtTheOldTenKilometreRoundingIsReplacedAtOnce() {
        // Before 20 Dec 2026 "Near me" kept 51.5, -0.1 with no name; the first finer reading replaces it even
        // when it lies within 1.5 km.
        let old = Place(name: "", lat: 51.5, lon: -0.1)
        XCTAssertTrue(DayWeather.replaces(old, with: Place(name: "", lat: 51.51, lon: -0.11)))
        XCTAssertFalse(DayWeather.replaces(old, with: Place(name: "", lat: 51.5, lon: -0.1)), "same cell, nothing to change")
    }

    func testANamedPlaceIsReplacedByTheReading() {
        // A neighbourhood name an earlier build kept goes at the first reading, even in the same cell.
        XCTAssertTrue(DayWeather.replaces(Place(name: "Westminster", lat: 51.51, lon: -0.13),
                                          with: Place(name: "", lat: 51.51, lon: -0.13)))
    }

    /// A new place clears the day's stamp, so today's weather is read again for it.
    func testANewPlaceClearsTheDaysStamp() {
        let d = UserDefaults.standard
        let keys = ["noop.water.heat.place", "noop.water.heat.fetched"]
        let saved = keys.map { d.object(forKey: $0) }
        defer { for (k, v) in zip(keys, saved) { d.set(v, forKey: k) } }

        d.set("2|2026-12-20|51.5|-0.1", forKey: "noop.water.heat.fetched")
        DayWeather.place = Place(name: "", lat: 51.51, lon: -0.13)
        XCTAssertNil(d.string(forKey: "noop.water.heat.fetched"))
        XCTAssertEqual(DayWeather.place, Place(name: "", lat: 51.51, lon: -0.13))
    }

    /// The day's hours, in the place's own clock, for Biscuit's umbrella and scarf.
    func testHoursOfTheDay() {
        let hours = DayWeather.hours([
            "utc_offset_seconds": 7200,
            "hourly": ["time": ["2026-12-25T00:00", "2026-12-25T01:00", "2026-12-25T02:00"], "weather_code": [3, 61, NSNull()] as [Any],
                       "temperature_2m": [6.5, 5, 4], "wind_speed_10m": [12, 30, 30], "is_day": [0, 1, 1]] as [String: Any]
        ])
        XCTAssertEqual(hours, [
            .init(at: Date(timeIntervalSince1970: 1_798_149_600), code: 3, tempC: 6.5, windKmh: 12, isDay: false),
            .init(at: Date(timeIntervalSince1970: 1_798_153_200), code: 61, tempC: 5, windKmh: 30, isDay: true)
        ])
        XCTAssertTrue(DayWeather.hours([:]).isEmpty)
    }
}
#endif
