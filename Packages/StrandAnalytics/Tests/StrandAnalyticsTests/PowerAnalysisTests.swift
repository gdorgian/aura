import XCTest
@testable import StrandAnalytics

final class PowerAnalysisTests: XCTestCase {
    private let t0 = 1_761_600_000

    private func steady(_ watts: Double, seconds: Int, every: Int = 1, from start: Int = 0) -> [PowerAnalysis.Reading] {
        stride(from: 0, to: seconds, by: every).map { PowerAnalysis.Reading(ts: t0 + start + $0, watts: watts) }
    }

    func testSteadyPowerHasEqualAverageAndWeightedAverage() throws {
        let s = try XCTUnwrap(PowerAnalysis.summary(steady(200, seconds: 600, every: 3)))
        XCTAssertEqual(s.average, 200, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(s.weightedAverage), 200, accuracy: 0.001)
        XCTAssertEqual(s.max, 200)
        XCTAssertEqual(s.seconds, 598)   // the last reading holds only its own second
    }

    func testSurgesRaiseWeightedAboveAverage() throws {
        // A minute at 100 W, a minute at 300 W, five times.
        let readings = (0..<600).map { PowerAnalysis.Reading(ts: t0 + $0, watts: ($0 / 60) % 2 == 0 ? 100 : 300) }
        let s = try XCTUnwrap(PowerAnalysis.summary(readings))
        XCTAssertEqual(s.average, 200, accuracy: 0.001)
        let weighted = try XCTUnwrap(s.weightedAverage)
        XCTAssertGreaterThan(weighted, 220)
        XCTAssertLessThan(weighted, 300)
    }

    func testNothingCountsAcrossAGap() {
        let readings = steady(250, seconds: 100) + steady(250, seconds: 100, from: 200)
        XCTAssertEqual(PowerAnalysis.meanMax(readings, seconds: 100) ?? 0, 250, accuracy: 0.001)
        XCTAssertNil(PowerAnalysis.meanMax(readings, seconds: 150))
    }

    func testSparseReadingsAreAllGaps() throws {
        let s = try XCTUnwrap(PowerAnalysis.summary(steady(200, seconds: 600, every: 10)))
        XCTAssertNil(s.weightedAverage)
        XCTAssertEqual(s.seconds, 60)
    }

    func testMeanMaxFindsTheHardestStretch() {
        let readings = steady(150, seconds: 300) + steady(320, seconds: 180, from: 300) + steady(150, seconds: 300, from: 480)
        XCTAssertEqual(PowerAnalysis.meanMax(readings, seconds: 180) ?? 0, 320, accuracy: 0.001)
        XCTAssertEqual(PowerAnalysis.meanMax(readings, seconds: 360) ?? 0, (320 * 180 + 150 * 180) / 360, accuracy: 0.001)
    }

    func testCriticalPowerRecoversDifferentAthletes() throws {
        // Efforts that sit exactly on P(t) = CP + W′/t must give back CP and W′, for more than one athlete.
        for (cp, wPrime) in [(250.0, 20_000.0), (310.0, 12_000.0), (180.0, 9_000.0)] {
            let efforts = PowerAnalysis.criticalDurations.map {
                PowerAnalysis.Effort(seconds: $0, watts: cp + wPrime / Double($0))
            }
            let fit = try XCTUnwrap(PowerAnalysis.criticalPower(efforts))
            XCTAssertEqual(fit.watts, cp, accuracy: 0.01)
            XCTAssertEqual(fit.wPrime, wPrime, accuracy: 1)
            XCTAssertFalse(fit.isEstimate)
        }
    }

    func testCriticalPowerFromAFewShortEffortsIsAnEstimate() throws {
        let efforts = [PowerAnalysis.Effort(seconds: 180, watts: 330), PowerAnalysis.Effort(seconds: 300, watts: 300)]
        XCTAssertTrue(try XCTUnwrap(PowerAnalysis.criticalPower(efforts)).isEstimate)
        XCTAssertNil(PowerAnalysis.criticalPower([PowerAnalysis.Effort(seconds: 180, watts: 330)]))
        // Longer efforts at higher power is not physical.
        XCTAssertNil(PowerAnalysis.criticalPower([PowerAnalysis.Effort(seconds: 180, watts: 200),
                                                  PowerAnalysis.Effort(seconds: 720, watts: 300)]))
    }

    func testBestEffortsReadTheReadings() {
        let efforts = PowerAnalysis.bestEfforts(steady(240, seconds: 800))
        XCTAssertEqual(efforts.map(\.seconds), [180, 300, 480, 720])
        XCTAssertTrue(efforts.allSatisfy { abs($0.watts - 240) < 0.001 })
    }

    func testDistributionCountsSecondsPerBandIncludingEmptyOnes() {
        let readings = steady(210, seconds: 60) + steady(260, seconds: 31, from: 60)
        let bands = PowerAnalysis.distribution(readings)
        XCTAssertEqual(bands.map(\.low), [200, 225, 250])
        XCTAssertEqual(bands.map(\.seconds), [60, 0, 31])
    }
}
