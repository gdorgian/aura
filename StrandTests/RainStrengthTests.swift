import XCTest
@testable import NOOP_Staging

/// The sky's rain follows the rain measured now, as Apple Weather tells light from heavy rain.
final class RainStrengthTests: XCTestCase {
    func testLightRainDrawsFewerSlowerDropsThanHeavy() {
        let light = NoopWeatherSky.rainStrength(perHour: 0.3, fine: false, heavy: false)
        let heavy = NoopWeatherSky.rainStrength(perHour: 10, fine: false, heavy: false)
        XCTAssertLessThan(light.count, 0.9)
        XCTAssertEqual(heavy.count, 2, accuracy: 0.001)
        XCTAssertLessThan(light.speed, heavy.speed)
    }

    func testWithoutAMeasurementTheKindDecides() {
        XCTAssertEqual(NoopWeatherSky.rainStrength(perHour: nil, fine: true, heavy: false).count, 0.5)
        XCTAssertEqual(NoopWeatherSky.rainStrength(perHour: 0, fine: false, heavy: true).count, 1.5)
    }

    /// Between two moments of the schedule the lightning never changes, so a storm needs no clock for it.
    func testLightningChangesOnlyAtItsMoments() {
        let start = Date(timeIntervalSinceReferenceDate: 788_000_123)
        let moments = Array(NoopWeatherSky.Strikes().entries(from: start, mode: .normal).prefix(400))
        XCTAssertLessThanOrEqual(moments[0], start)
        var flashes = 0
        for (from, to) in zip(moments, moments.dropFirst()) {
            XCTAssertLessThan(from, to)
            let a = from.timeIntervalSinceReferenceDate, b = to.timeIntervalSinceReferenceDate
            let shown = NoopWeatherSky.flashStrength(a + 0.004)
            for part in [0.25, 0.5, 0.9] { XCTAssertEqual(NoopWeatherSky.flashStrength(a + (b - a) * part), shown) }
            if shown > 0 { flashes += 1 }
        }
        XCTAssertGreaterThan(flashes, 20)
    }
}
