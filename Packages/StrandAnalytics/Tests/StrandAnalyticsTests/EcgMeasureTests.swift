import XCTest
@testable import StrandAnalytics

/// Synthetic strips with known beats. The real accuracy check runs on annotated public ECG data
/// (`Tools/EcgCheck`); these pin the behaviour: beats found, HRV recovered across different inputs.
final class EcgMeasureTests: XCTestCase {
    /// A beat built from Gaussian P, Q, R, S, T waves, microvolts, at 100 Hz.
    private func strip(rrMs: [Double], amplitude: Double = 1000, noise: Double = 0, wander: Double = 0,
                       sign: Double = 1) -> (samples: [Double], beats: [Int]) {
        let fs = 100.0
        let total = Int(rrMs.reduce(0, +) / 1000 * fs) + 100
        var x = [Double](repeating: 0, count: total)
        var t = 0.5
        var beats: [Int] = []
        var rng = SystemRandomNumberGenerator()
        for rr in rrMs {
            beats.append(Int((t * fs).rounded()))
            for (offset, width, height) in [(-0.16, 0.025, 0.12), (-0.03, 0.01, -0.12), (0.0, 0.012, 1.0),
                                             (0.03, 0.01, -0.25), (0.26, 0.045, 0.3)] {
                for i in x.indices {
                    let dt = Double(i) / fs - (t + offset)
                    x[i] += sign * amplitude * height * exp(-dt * dt / (2 * width * width))
                }
            }
            t += rr / 1000
        }
        for i in x.indices {
            x[i] += wander * sin(2 * .pi * 0.3 * Double(i) / fs)
            if noise > 0 { x[i] += Double.random(in: -noise...noise, using: &rng) }
        }
        return (x, beats)
    }

    func testFindsEveryBeatOnACleanStrip() {
        let rr = Array(repeating: 900.0, count: 32)
        let s = strip(rrMs: rr)
        let m = EcgMeasure.measure(segments: [s.samples])
        XCTAssertEqual(m.beatIndices.count, s.beats.count)
        for (found, truth) in zip(m.beatIndices, s.beats) { XCTAssertLessThanOrEqual(abs(found - truth), 2) }
        XCTAssertEqual(m.heartRate ?? 0, 66.7, accuracy: 1)
        XCTAssertFalse(m.inverted)
    }

    func testRecoversDifferentHrvLevels() {
        // Alternating RR gives a known RMSSD: |a - b|. Two different inputs, both recovered.
        for (a, b) in [(800.0, 860.0), (700.0, 790.0)] {
            let rr = (0..<34).map { $0 % 2 == 0 ? a : b }
            let m = EcgMeasure.measure(segments: [strip(rrMs: rr, noise: 20, wander: 150).samples])
            XCTAssertEqual(m.rmssdMs ?? 0, b - a, accuracy: 12, "RR \(a)/\(b)")
        }
    }

    func testAReversedLeadStillMeasures() {
        let s = strip(rrMs: Array(repeating: 1000.0, count: 28), sign: -1)
        let m = EcgMeasure.measure(segments: [s.samples])
        XCTAssertTrue(m.inverted)
        XCTAssertEqual(m.beatIndices.count, s.beats.count)
    }

    func testAnEarlyBeatIsMarkedIrregularAndKeptOutOfHrv() {
        var rr = Array(repeating: 900.0, count: 30)
        rr[14] = 560; rr[15] = 1240
        let m = EcgMeasure.measure(segments: [strip(rrMs: rr).samples])
        XCTAssertGreaterThanOrEqual(m.irregularBeats, 2)
        XCTAssertLessThan(m.rmssdMs ?? 999, 10)
    }

    func testRRNeverSpansAGap() {
        let a = strip(rrMs: Array(repeating: 900.0, count: 12)).samples
        let m = EcgMeasure.measure(segments: [a, a])
        XCTAssertEqual(m.rrMs.count, m.beatIndices.count - 2)
        XCTAssertTrue(m.rrMs.allSatisfy { abs($0 - 900) < 30 })
    }

    func testMedianBeatAndIntervalsLandNearTheBuiltWaves() throws {
        let m = EcgMeasure.measure(segments: [strip(rrMs: Array(repeating: 1000.0, count: 30)).samples])
        let beat = try XCTUnwrap(m.medianBeat)
        XCTAssertGreaterThanOrEqual(beat.beatsAveraged, 20)
        let iv = try XCTUnwrap(m.intervals)
        // Built: QRS roughly 80-100 ms wide, P 160 ms before R, T peak 260 ms after R.
        XCTAssertEqual(iv.qrsMs ?? 0, 90, accuracy: 40)
        XCTAssertEqual(iv.prMs ?? 0, 150, accuracy: 60)
        XCTAssertEqual(iv.qtMs ?? 0, 380, accuracy: 80)
    }

    func testTooShortGivesNoRhythm() {
        let m = EcgMeasure.measure(segments: [strip(rrMs: [900, 900, 900]).samples])
        XCTAssertNil(m.heartRate)
        XCTAssertNil(m.medianBeat)
    }
}
