import XCTest
@testable import StrandAnalytics
import WhoopProtocol

/// `SleepStagerNet` against the source's own parity fixture (a synthetic 4.4 h night with heart rate, motion and
/// beats; expected features, posterior and labels written by the source's training script), plus behaviour
/// checks and the CONTRIBUTING.md "tracks a varying input" check.
final class SleepStagerNetTests: XCTestCase {

    struct Fixture: Decodable {
        let hr: [Double?]
        let motion: [Double?]
        let beats: [[Int]]
        let featureEpochs: [Int]
        let features: [[Double?]]
        let posterior: [[Double]]
        let stages: [String?]
        let posteriorWithoutBeats: [[Double]]
    }

    static let t0 = 1_764_000_000
    static let tol = 1e-6

    static let fixture: Fixture = {
        let url = Bundle.module.url(forResource: "sleep-stage-net-parity", withExtension: "json")!
        return try! JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }()

    static func nightSamples(scaleMotion: Double = 1, beats: Bool = true) -> [SleepStagerNet.Sample] {
        var beatsAt = [Int: [Double]]()
        for b in fixture.beats { beatsAt[b[0], default: []].append(Double(b[1])) }
        return fixture.hr.indices.map { i in
            SleepStagerNet.Sample(t: t0 + i, hr: fixture.hr[i], rr: beats ? (beatsAt[i] ?? []) : [],
                                  motion: fixture.motion[i].map { $0 * scaleMotion })
        }
    }

    var epochs: Int { Self.fixture.hr.count / 30 }
    var span: SleepStagerNet.Span { .init(onset: Self.t0, offset: Self.t0 + Self.fixture.hr.count - 1) }

    func close(_ actual: [Double], _ expected: [Double?], _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.count, expected.count, what, file: file, line: line)
        for (i, e) in expected.enumerated() {
            let v = actual[i]
            if let e {
                XCTAssertLessThan(abs(v - e), Self.tol, "\(what) [\(i)]: \(v) vs \(e)", file: file, line: line)
            } else {
                XCTAssertTrue(v.isNaN, "\(what) [\(i)]: \(v) should be missing", file: file, line: line)
            }
        }
    }

    func model() throws -> SleepStagerNet.Model {
        try XCTUnwrap(SleepStagerNet.model, "the weights resource did not load")
    }

    // MARK: - Parity with the source

    func testModelShape() throws {
        let m = try model()
        XCTAssertEqual(m.classes, ["wake", "light", "deep", "rem"])
        XCTAssertEqual(m.night.features.count, 69)
        XCTAssertEqual(m.night.nets.count, 3)
        for net in m.night.nets {
            XCTAssertEqual(net.hidden.count, 16)
            XCTAssertTrue(net.hidden.allSatisfy { $0.count == 71 })
            XCTAssertEqual(net.output.count, 4)
        }
    }

    func testSameFeaturesPerEpoch() throws {
        let tr = try XCTUnwrap(SleepStagerNet.trace(Self.nightSamples(), onset: Self.t0, epochs: epochs, model: try model()))
        XCTAssertEqual(tr.features.count, epochs)
        for (i, k) in Self.fixture.featureEpochs.enumerated() {
            close(tr.features[k], Self.fixture.features[i], "features of epoch \(k)")
        }
    }

    func testSamePosterior() throws {
        let tr = try XCTUnwrap(SleepStagerNet.trace(Self.nightSamples(), onset: Self.t0, epochs: epochs, model: try model()))
        for (k, expected) in Self.fixture.posterior.enumerated() { close(tr.posterior[k], expected, "posterior \(k)") }
    }

    func testSamePosteriorWithoutBeats() throws {
        let tr = try XCTUnwrap(SleepStagerNet.trace(Self.nightSamples(beats: false), onset: Self.t0, epochs: epochs, model: try model()))
        for (i, k) in Self.fixture.featureEpochs.enumerated() {
            close(tr.posterior[k], Self.fixture.posteriorWithoutBeats[i], "bare posterior \(k)")
        }
    }

    func testSameLabels() throws {
        let night = try SleepStagerNet.classify(Self.nightSamples(), spans: [span]).get()
        let expected = Self.fixture.stages.enumerated().compactMap { k, s in s.map { SleepStagerNet.Night.Epoch(t: Self.t0 + k * 30, stage: $0) } }
        XCTAssertEqual(night.epochs, expected)
        XCTAssertEqual(night.coverage, Double(expected.count) / Double(epochs), accuracy: 1e-9)
        XCTAssertEqual(Set(expected.map(\.stage)), ["wake", "light", "deep", "rem"])
    }

    // MARK: - Behaviour

    func testMotionScaleDoesNotMatter() throws {
        let base = try SleepStagerNet.classify(Self.nightSamples(), spans: [span]).get()
        let scaled = try SleepStagerNet.classify(Self.nightSamples(scaleMotion: 4), spans: [span]).get()
        XCTAssertEqual(base.epochs, scaled.epochs)
    }

    func testFewBeatsFallsBackToHeartRateAndMotion() throws {
        let few = Self.nightSamples().enumerated().map { i, s in
            i < 1200 ? s : SleepStagerNet.Sample(t: s.t, hr: s.hr, rr: [], motion: s.motion)
        }
        XCTAssertEqual(try SleepStagerNet.classify(few, spans: [span]).get(),
                       try SleepStagerNet.classify(Self.nightSamples(beats: false), spans: [span]).get())
    }

    func testReasonsInsteadOfStages() {
        XCTAssertEqual(SleepStagerNet.classify(Self.nightSamples(), spans: []), .failure(.noSleep))
        let noHr = Self.nightSamples().map { SleepStagerNet.Sample(t: $0.t, hr: nil, rr: $0.rr, motion: $0.motion) }
        XCTAssertEqual(SleepStagerNet.classify(noHr, spans: [span]), .failure(.missingSignal))
        let noMotion = Self.nightSamples().map { SleepStagerNet.Sample(t: $0.t, hr: $0.hr, rr: $0.rr, motion: nil) }
        XCTAssertEqual(SleepStagerNet.classify(noMotion, spans: [span]), .failure(.missingSignal))
        let sparse = Self.nightSamples().enumerated().map { i, s in
            i % 30 < 25 && i > 3600 ? SleepStagerNet.Sample(t: s.t, hr: nil, rr: s.rr, motion: s.motion) : s
        }
        XCTAssertEqual(SleepStagerNet.classify(sparse, spans: [span]), .failure(.lowCoverage))
    }

    /// A WHOOP 4.0 night: gravity rows without `dynAccel` are not staged.
    func testNoDynamicAccelerationIsNotStaged() {
        let start = Self.t0, end = Self.t0 + 3600
        let grav = (start..<end).map { GravitySample(ts: $0, x: 0, y: 0, z: 1) }
        let hr = (start..<end).map { HRSample(ts: $0, bpm: 55) }
        XCTAssertEqual(SleepStagerNet.stageSession(start: start, end: end, grav: grav, hr: hr, rr: []), .failure(.missingSignal))
    }

    func testStageSessionMatchesClassify() throws {
        let s = Self.nightSamples()
        let grav = s.compactMap { x in x.motion.map { GravitySample(ts: x.t, x: 0, y: 0, z: 1, dynAccel: $0) } }
        let hr = s.compactMap { x in x.hr.map { HRSample(ts: x.t, bpm: Int($0)) } }
        let rr = s.flatMap { x in x.rr.map { RRInterval(ts: x.t, rrMs: Int($0)) } }
        let a = try SleepStagerNet.stageSession(start: span.onset, end: span.offset + 1, grav: grav, hr: hr, rr: rr).get()
        let b = try SleepStagerNet.classify(s, spans: [span]).get()
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.segments.reduce(0) { $0 + $1.end - $1.start }, a.epochs.count * 30)
    }

    func testShadowLine() {
        let s = Self.nightSamples()
        let grav = s.compactMap { x in x.motion.map { GravitySample(ts: x.t, x: 0, y: 0, z: 1, dynAccel: $0) } }
        let hr = s.compactMap { x in x.hr.map { HRSample(ts: x.t, bpm: Int($0)) } }
        let rr = s.flatMap { x in x.rr.map { RRInterval(ts: x.t, rrMs: Int($0)) } }
        let start = span.onset, end = span.offset + 1
        let line = SleepStagerNet.shadowLine(day: "d", start: start, end: end, grav: grav, hr: hr, rr: rr, now: end)
        XCTAssertNotNil(line)
        XCTAssertTrue(line?.hasPrefix("sleepNet(shadow): day=d") == true, line ?? "")
        XCTAssertTrue(line?.contains("net[wake=") == true && line?.contains("v2[wake=") == true, line ?? "")
        XCTAssertEqual(SleepStagerNet.shadowLine(day: "d", start: start, end: end, grav: grav, hr: hr, rr: rr, now: end), line)
        XCTAssertNil(SleepStagerNet.shadowLine(day: "d", start: start, end: end, grav: grav, hr: hr, rr: rr, now: end + 4 * 86_400),
                     "old nights are not staged")
        let noDyn = grav.map { GravitySample(ts: $0.ts, x: 0, y: 0, z: 1) }
        XCTAssertNil(SleepStagerNet.shadowLine(day: "d", start: start, end: end, grav: noDyn, hr: hr, rr: rr, now: end),
                     "a night without dynAccel (WHOOP 4.0) is skipped")
    }

    // MARK: - Tracks a varying input (CONTRIBUTING.md)

    /// Synthetic nights built the way the source builds its fixture (stage-dependent heart rate, motion and
    /// breathing-modulated beats). Three nights with 20 / 60 / 120 min of deep and three with 5 / 25 / 60 min of
    /// awake inside the night: the staged minutes must rise with the injected minutes, and land near them.
    func testTracksInjectedDeepAndWake() throws {
        var deep: [Int] = []
        for minutes in [20, 60, 120] {
            let n = try synthetic(plan: [(1, 40), (2, minutes * 2), (1, 60), (3, 40), (1, 120), (3, 60)], seed: 7)
            deep.append(n.seconds("deep") / 60)
        }
        XCTAssertLessThan(deep[0], deep[1], "deep \(deep)")
        XCTAssertLessThan(deep[1], deep[2], "deep \(deep)")
        for (got, want) in zip(deep, [20, 60, 120]) { XCTAssertEqual(Double(got), Double(want), accuracy: Double(want) * 0.5 + 10, "deep \(deep)") }

        var wake: [Int] = []
        for minutes in [5, 25, 60] {
            let n = try synthetic(plan: [(1, 60), (2, 60), (1, 40), (0, minutes * 2), (1, 60), (3, 60), (1, 60)], seed: 11)
            wake.append(n.seconds("wake") / 60)
        }
        XCTAssertLessThan(wake[0], wake[1], "wake \(wake)")
        XCTAssertLessThan(wake[1], wake[2], "wake \(wake)")
        for (got, want) in zip(wake, [5, 25, 60]) { XCTAssertEqual(Double(got), Double(want), accuracy: Double(want) * 0.5 + 10, "wake \(wake)") }
    }

    struct Rng {
        var s: UInt64
        mutating func next() -> Double {
            s &+= 0x9E37_79B9_7F4A_7C15
            var z = s
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
        }
        mutating func gauss(_ sd: Double) -> Double {
            sd * (-2 * log(max(next(), 1e-12))).squareRoot() * cos(2 * .pi * next())
        }
    }

    /// `plan`: (stage 0 wake / 1 light / 2 deep / 3 REM, epochs).
    func synthetic(plan: [(Int, Int)], seed: UInt64) throws -> SleepStagerNet.Night {
        let hrBase: [Double] = [66, 56, 51, 61], hrSd: [Double] = [4, 2, 1, 5]
        let motBase = [0.06, 0.008, 0.005, 0.006], breath = [0.3, 0.24, 0.22, 0.28], sway: [Double] = [20, 35, 50, 15]
        var rng = Rng(s: seed)
        var samples: [SleepStagerNet.Sample] = []
        var clock = 0.0, second = 0
        for (stage, epochs) in plan {
            for _ in 0..<(epochs * 30) {
                let hr = (hrBase[stage] + rng.gauss(hrSd[stage])).rounded()
                let moving = rng.next() < (stage == 0 ? 0.3 : 0.02)
                let motion = motBase[stage] * (moving ? 8 : 1) * (0.5 + rng.next())
                var beats: [Double] = []
                while clock < Double(second + 1) {
                    let v = (60000 / hrBase[stage] + sway[stage] * sin(2 * .pi * breath[stage] * clock)
                             + rng.gauss(stage == 0 || stage == 3 ? 12 : 5)).rounded()
                    clock += v / 1000
                    if clock < Double(second + 1) { beats.append(v) }
                }
                samples.append(.init(t: Self.t0 + second, hr: hr, rr: beats, motion: motion))
                second += 1
            }
        }
        return try SleepStagerNet.classify(samples, spans: [.init(onset: Self.t0, offset: Self.t0 + second - 1)]).get()
    }
}
