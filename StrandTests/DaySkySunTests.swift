import XCTest
@testable import NOOP_Staging

/// The sun Today's sky is lit by: where it really is, and the light it puts on cloud.
final class DaySkySunTests: XCTestCase {
    private func utc(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
        var c = DateComponents(); c.year = y; c.month = m; c.day = d; c.hour = h; c.minute = min
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        return cal.date(from: c)!
    }

    func testAthensAtMidsummerNoonIsHighInTheSouth() {
        // Solar noon in Athens on 21 June is about 10:24 UTC; the sun stands 90 - 37.98 + 23.44 = 75.5° up.
        let s = DaySky.sunPosition(at: utc(2026, 6, 21, 10, 24), lat: 37.98, lon: 23.73)
        XCTAssertEqual(s.altitude, 75.5, accuracy: 0.5)
        XCTAssertEqual(s.azimuth, 180, accuracy: 4)
    }

    func testAthensInDecemberIsLowAndSetsInTheSouthWest() {
        // Midwinter noon: 90 - 37.98 - 23.44 = 28.6° up.
        XCTAssertEqual(DaySky.sunPosition(at: utc(2026, 12, 21, 10, 31), lat: 37.98, lon: 23.73).altitude, 28.6, accuracy: 0.5)
        // Sunset is about 15:08 UTC, at a bearing of about 240°.
        let set = DaySky.sunPosition(at: utc(2026, 12, 21, 15, 8), lat: 37.98, lon: 23.73)
        XCTAssertEqual(set.altitude, 0, accuracy: 1.2)
        XCTAssertEqual(set.azimuth, 240, accuracy: 3)
        XCTAssertLessThan(DaySky.sunPosition(at: utc(2026, 12, 21, 22, 0), lat: 37.98, lon: 23.73).altitude, -40)
    }

    func testCloudLightGoesFromWhiteToGoldToPinkToNight() {
        XCTAssertEqual(NoopSkyLook.sunLight(altitude: 40).color, 0xFFF4E6)
        XCTAssertEqual(NoopSkyLook.sunLight(altitude: -2).color, 0xE89A80, "just after sunset, clouds stand dark with only their undersides warm (6 Dec 2026)")
        XCTAssertLessThan(NoopSkyLook.sunLight(altitude: -20).lit, 0.4)
        // Through a window facing south: east on the left, west on the right; under the horizon below it.
        let win = NoopSkyWindow(facing: 180, spread: 45, zenith: 0.1, horizon: 0.7)
        XCTAssertLessThan(win.point(altitude: 5, azimuth: 150).x, 0.5)
        XCTAssertGreaterThan(win.point(altitude: -3, azimuth: 200).y, win.horizon)
        XCTAssertEqual(win.point(altitude: 90, azimuth: 0).y, win.zenith, accuracy: 1e-9)
        XCTAssertFalse((0...1).contains(win.point(altitude: 20, azimuth: 0).x), "behind the wearer: off the picture")
        // Due east and due west both on the screen, near its edges.
        XCTAssertGreaterThan(win.point(altitude: 10, azimuth: 90).x, 0.0)
        XCTAssertLessThan(win.point(altitude: 10, azimuth: 270).x, 1.0)
        // True to shape in the middle: a degree across is as long as a degree up.
        let across = win.point(altitude: 30, azimuth: 181).x - win.point(altitude: 30, azimuth: 180).x
        XCTAssertEqual(across * 2 * 45, 1 * (180 / .pi) / 57.29578, accuracy: 0.01)
    }

    func testTheMoonsPhaseMatchesTheAlmanac() {
        // USNO: full moon 3 Jan 2026 10:03 UTC, new moon 18 Jan 2026 19:52 UTC.
        let full = DaySky.moon(at: utc(2026, 1, 3, 10, 3), lat: 37.98, lon: 23.73)
        XCTAssertGreaterThan(full.illumination, 0.98)
        let new = DaySky.moon(at: utc(2026, 1, 18, 19, 52), lat: 37.98, lon: 23.73)
        XCTAssertLessThan(new.illumination, 0.02)
        XCTAssertFalse(DaySky.moon(at: utc(2026, 1, 10, 12, 0), lat: 37.98, lon: 23.73).waxing, "between full and new it wanes")
        XCTAssertTrue(DaySky.moon(at: utc(2026, 1, 25, 12, 0), lat: 37.98, lon: 23.73).waxing)
    }

    func testAFullMoonRisesAsTheSunSets() {
        // The full moon stands opposite the sun: low in the east at dusk on 3 Jan, high around midnight.
        let dusk = DaySky.moon(at: utc(2026, 1, 3, 15, 30), lat: 37.98, lon: 23.73)
        XCTAssertEqual(dusk.altitude, 0, accuracy: 8)
        XCTAssertLessThan(dusk.azimuth, 90)
        XCTAssertGreaterThan(DaySky.moon(at: utc(2026, 1, 3, 22, 0), lat: 37.98, lon: 23.73).altitude, 55)
    }

    func testRealStarsStandWhereTheyShould() {
        let polaris = try! XCTUnwrap(DaySkyStars.all.first { abs($0.dec - 89.26) < 0.1 })
        for hour in [0, 6, 12, 18] {
            let h = DaySky.horizontal(ra: polaris.ra, dec: polaris.dec, at: utc(2026, 12, 3, hour, 0), lat: 37.98, lon: 23.73)
            XCTAssertEqual(h.altitude, 37.98, accuracy: 1.2, "the pole star stands at the latitude")
        }
        // Sirius crosses the south around midnight on New Year: 90 - 37.98 - 16.72 = 35.3 degrees up.
        let sirius = try! XCTUnwrap(DaySkyStars.all.first { $0.mag < -1.4 })
        let h = DaySky.horizontal(ra: sirius.ra, dec: sirius.dec, at: utc(2025, 12, 31, 22, 0), lat: 37.98, lon: 23.73)
        XCTAssertEqual(h.altitude, 35.3, accuracy: 2.5)
        XCTAssertEqual(h.azimuth, 180, accuracy: 12)
        XCTAssertEqual(DaySkyStars.all.count, 904)
    }

    func testTheGalaxysCentreIsInSagittarius() {
        let c = DaySky.equatorial(galacticL: 0, b: 0)
        XCTAssertEqual(c.ra, 266.4, accuracy: 0.2)
        XCTAssertEqual(c.dec, -28.94, accuracy: 0.2)
    }

    func testShowersCountOnTheirPeakNightOnly() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(DaySky.shower(on: utc(2026, 12, 13, 22, 0), calendar: cal)?.name, "Geminids")
        XCTAssertEqual(DaySky.shower(on: utc(2026, 12, 15, 3, 0), calendar: cal)?.name, "Geminids", "small hours belong to the night before")
        XCTAssertNil(DaySky.shower(on: utc(2026, 12, 3, 22, 0), calendar: cal))
    }

    func testTheAuroraReachesFarNorthOftenAndAthensAlmostNever() {
        XCTAssertEqual(DaySky.magneticLatitude(lat: 37.98, lon: 23.73), 36.4, accuracy: 1.5)
        XCTAssertEqual(DaySky.magneticLatitude(lat: 69.6, lon: 18.9), 66.7, accuracy: 1.5)
        XCTAssertGreaterThan(DaySky.auroraReach(kp: 2, lat: 69.6, lon: 18.9), 0, "Tromsø sees it on a quiet night")
        XCTAssertLessThan(DaySky.auroraReach(kp: 5, lat: 37.98, lon: 23.73), 0, "Athens does not, short of a great storm")
        XCTAssertLessThan(DaySky.auroraReach(kp: 9, lat: 37.98, lon: 23.73), 0)
        XCTAssertGreaterThan(DaySky.auroraReach(kp: 9, lat: 41.0, lon: 23.0), -1.5, "May 2024: northern Greece, at the edge")
    }

    func testCloudsKeepDriftingAndTurnSoftly() {
        // Starts in the middle, fully shown.
        let start = NoopSkyClouds.slide(drift: 0, reach: 100, speed: 2)
        XCTAssertEqual(start.offset, 0, accuracy: 1e-9)
        XCTAssertEqual(start.fade, 1, accuracy: 1e-9)
        // Never leaves its spare width, however long it drifts, either way.
        for d in stride(from: -5_000.0, through: 5_000, by: 37) {
            let s = NoopSkyClouds.slide(drift: d, reach: 100, speed: 2)
            XCTAssertTrue((-100...100).contains(s.offset))
            XCTAssertTrue((0...1).contains(s.fade))
        }
        // Faded out right at the turn.
        XCTAssertLessThan(NoopSkyClouds.slide(drift: 99.9, reach: 100, speed: 2).fade, 0.05)
    }
}
