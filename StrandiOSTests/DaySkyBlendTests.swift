#if os(iOS)
import XCTest
@testable import NOOP_Staging

/// The sky's weather reads several models and blends them, so one model's clear sky no longer hides the
/// cloud and drizzle the others see.
final class DaySkyBlendTests: XCTestCase {
    private func m(_ code: Int, _ total: Double, low: Double = 0, precip: Double = 0, leading: Bool = false) -> DaySky.ModelRead {
        DaySky.ModelRead(code: code, total: total, low: low, mid: 0, high: 0, precipitation: precip, leading: leading)
    }

    /// An evening as it was read: the best match said clear, the street was wet.
    func testAthensEveningShowsDrizzleAndCloud() throws {
        let models = [m(51, 0.23, low: 0.19, precip: 0.01, leading: true), m(0, 0), m(0, 0.06, low: 0.05),
                      m(1, 0.21, low: 0.21), m(3, 0.88, low: 0.82)]
        let b = try XCTUnwrap(DaySky.blend(best: .clear, bestPrecipitation: 0, models: models))
        XCTAssertEqual(b.condition, .drizzle)
        XCTAssertEqual(b.low, 0.254, accuracy: 0.001)
    }

    func testOneMinorModelAloneDoesNotMakeRain() throws {
        let models = [m(0, 0.3, leading: true), m(61, 0.5, precip: 0.4), m(0, 0.2), m(2, 0.4), m(3, 0.5)]
        let b = try XCTUnwrap(DaySky.blend(best: .clear, bestPrecipitation: 0, models: models))
        XCTAssertEqual(b.condition, .partly)
    }

    func testTwoModelsAgreeingOnRainMakeRain() throws {
        let models = [m(0, 0.6, leading: true), m(61, 0.9, precip: 0.6), m(63, 0.95, precip: 1.2), m(3, 0.8), m(3, 0.9)]
        let b = try XCTUnwrap(DaySky.blend(best: .cloudy, bestPrecipitation: 0, models: models))
        XCTAssertEqual(b.condition, .rain)
        XCTAssertEqual(b.precipitation ?? 0, 0.9, accuracy: 0.001)
    }

    func testFogStaysAsTheBestMatchReadsIt() throws {
        let b = try XCTUnwrap(DaySky.blend(best: .fog, bestPrecipitation: 0, models: [m(51, 0.9, precip: 0.1, leading: true)]))
        XCTAssertEqual(b.condition, .fog)
    }

    func testSnowTheBestMatchMissedShows() throws {
        let models = [m(73, 0.9, precip: 0.3, leading: true), m(71, 0.8, precip: 0.1), m(3, 0.9), m(3, 0.8), m(0, 0.4)]
        let b = try XCTUnwrap(DaySky.blend(best: .cloudy, bestPrecipitation: 0, models: models))
        XCTAssertEqual(b.condition, .snow)
    }

    func testFogTwoModelsSeeShows() throws {
        let models = [m(45, 1, leading: true), m(3, 0.9), m(0, 0.1), m(48, 1), m(1, 0.3)]
        let b = try XCTUnwrap(DaySky.blend(best: .partly, bestPrecipitation: 0, models: models))
        XCTAssertEqual(b.condition, .fog)
    }

    /// A night: a fog code with 36.9 km visibility under thin low and broken high cloud.
    func testFogTheVisibilityContradictsShowsTheSkyItsCloudGives() {
        var kept = DaySky.Now(condition: .fog, tempC: 9, isDay: false, at: Date(), place: "Athens")
        kept.cloudLow = 0.09; kept.cloudMid = 0.004; kept.cloudHigh = 0.60; kept.visibilityM = 36_900
        XCTAssertEqual(DaySky.fogChecked(kept).condition, .partly)
        kept.visibilityM = 500
        XCTAssertEqual(DaySky.fogChecked(kept).condition, .fog)
        kept.visibilityM = nil
        XCTAssertEqual(DaySky.fogChecked(kept).condition, .fog)
    }

    func testFogVotesNeedTheVisibility() throws {
        let models = [m(45, 0.5, leading: true), m(3, 0.6), m(0, 0.4), m(48, 0.5), m(1, 0.5)]
        let b = try XCTUnwrap(DaySky.blend(best: .partly, bestPrecipitation: 0, models: models, visibilityM: 36_900))
        XCTAssertEqual(b.condition, .partly)
        let near = try XCTUnwrap(DaySky.blend(best: .partly, bestPrecipitation: 0, models: models, visibilityM: 400))
        XCTAssertEqual(near.condition, .fog)
    }

    func testFogTheVisibilityContradictsNoLongerHidesRain() throws {
        let models = [m(0, 0.6, leading: true), m(61, 0.9, precip: 0.6), m(63, 0.95, precip: 1.2), m(3, 0.8), m(3, 0.9)]
        let b = try XCTUnwrap(DaySky.blend(best: .fog, bestPrecipitation: 0, models: models, visibilityM: 20_000))
        XCTAssertEqual(b.condition, .rain)
    }

    func testNoModelsLeavesTheBestMatch() {
        XCTAssertNil(DaySky.blend(best: .clear, bestPrecipitation: 0, models: []))
    }
}
#endif
