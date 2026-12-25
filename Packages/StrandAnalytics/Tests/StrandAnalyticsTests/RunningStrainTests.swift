import XCTest
@testable import StrandAnalytics
import WhoopProtocol

/// The live workout's strain, added to one reading at a time, against `StrainScorer.strain` over the whole session.
final class RunningStrainTests: XCTestCase {

    private let recipes: [(StrainScorer.Method, String)] = [
        (.curve, "male"), (.curve, "female"), (.edwards, "male"), (.banister, "male"), (.banister, "female"),
    ]

    /// A session with a wandering heart rate and the gaps `steps` gives, in turn.
    private func session(_ n: Int, from start: Int = 1_766_000_000, steps: [Int]) -> [HRSample] {
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        var ts = start
        return (0..<n).map { i in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let bpm = 50 + Int(state >> 33) % 150
            defer { ts += steps[i % steps.count] }
            return HRSample(ts: ts, bpm: bpm)
        }
    }

    /// After every reading, the running score is the full score to the last bit.
    private func check(_ samples: [HRSample], line: UInt = #line) {
        for (method, sex) in recipes {
            var running = RunningStrain()
            for n in 0...samples.count {
                let prefix = Array(samples.prefix(n))
                let whole = StrainScorer.strain(prefix, maxHR: 187, method: method, sex: sex)
                let live = running.strain(prefix, maxHR: 187, method: method, sex: sex)
                guard whole?.bitPattern == live?.bitPattern else {
                    return XCTFail("\(method) \(sex) after \(n): \(String(describing: whole)) != \(String(describing: live))", line: line)
                }
            }
        }
    }

    func testEmptyAndOneReading() { check([]); check(session(1, steps: [1])) }

    func testOneReadingASecond() { check(session(900, steps: [1])) }

    /// The sparse rule: 20 readings and ten minutes.
    func testAReadingEveryHalfMinute() { check(session(60, steps: [30])) }

    /// Dropouts beyond the two-minute cap, repeats of one second, and a clock set back an hour.
    func testGapsRepeatsAndAClockSetBack() {
        check(session(500, steps: [1, 1, 7, 0, 300, 1, 119, 120, 121, 2]))
        check(session(300, steps: [5]) + session(300, from: 1_766_000_000 - 3600, steps: [3]))
    }

    /// Several readings at once, as when a killed session is picked up again.
    func testAPickedUpSessionScoresTheSame() {
        let samples = session(1200, steps: [1, 2])
        var running = RunningStrain()
        for n in [700, 701, 1200] {
            let prefix = Array(samples.prefix(n))
            XCTAssertEqual(running.strain(prefix, maxHR: 187, method: .curve, sex: "male")?.bitPattern,
                           StrainScorer.strain(prefix, maxHR: 187, method: .curve, sex: "male")?.bitPattern)
        }
    }

    /// Another session, a changed maximum and another method each start over.
    func testAnotherSessionOrRecipeStartsOver() {
        let first = session(800, steps: [1]), second = session(900, from: 1_766_100_000, steps: [2])
        var running = RunningStrain()
        for (samples, maxHR, method, sex) in [(first, 187.0, StrainScorer.Method.curve, "male"), (second, 187, .curve, "male"),
                                              (second, 201, .curve, "male"), (second, 201, .banister, "male"),
                                              (second, 201, .banister, "female"), (first, 201, .banister, "female"),
                                              (first, 60, .curve, "male")] {
            XCTAssertEqual(running.strain(samples, maxHR: maxHR, method: method, sex: sex)?.bitPattern,
                           StrainScorer.strain(samples, maxHR: maxHR, method: method, sex: sex)?.bitPattern)
        }
    }
}
