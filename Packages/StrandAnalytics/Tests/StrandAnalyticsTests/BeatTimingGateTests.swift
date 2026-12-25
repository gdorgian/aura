import XCTest
import WhoopProtocol
@testable import StrandAnalytics

final class BeatTimingGateTests: XCTestCase {

    /// Deterministic normal noise, so every run sees the same beats.
    private struct Noise {
        var s: UInt64
        mutating func uniform() -> Double {
            s = s &* 6364136223846793005 &+ 1442695040888963407
            return Double(s >> 11) / Double(1 << 53)
        }
        mutating func gauss() -> Double {
            var u = uniform(); while u == 0 { u = uniform() }
            return sqrt(-2 * log(u)) * cos(2 * .pi * uniform())
        }
    }

    /// A 5-minute tile of beats from `intervals`, stamped on the second each beat ends in.
    private func tile(_ intervals: [Double], from t0: Int = 1_765_000_000) -> [RRInterval] {
        var acc = 0.0
        return intervals.map { rr in
            acc += rr
            return RRInterval(ts: t0 + Int(acc / 1000), rrMs: Int(rr.rounded()))
        }
    }

    private func sinus(_ n: Int, base: Double = 1000, breath: Double = 40, noise: inout Noise) -> [Double] {
        var t = 0.0
        return (0..<n).map { _ in
            let rr = base + breath * sin(2 * .pi * t / 4000) + 10 * noise.gauss()
            t += rr
            return rr
        }
    }

    /// The same numbers OpenHoop's `beatTiming.ts` (v0.5.2) gives for these two fixed sequences.
    func testMatchesTheOriginalOnFixedSequences() throws {
        let a = (0..<400).map { i -> Double in
            let wave: Double = 40 * sin(Double(i) * 0.7)
            let steps: Double = 8 * Double((i * 7919) % 13 - 6)
            let spike: Double = i % 50 == 0 ? 400 : 0
            return 1000 + wave + steps + spike
        }
        let b = (0..<400).map { i -> Double in
            let now: Double = 6 * Double((i * 104729) % 17 - 8)
            let next: Double = 6 * Double(((i + 1) * 104729) % 17 - 8)
            return 900 + now - next
        }
        let aStep = try XCTUnwrap(BeatTimingGate.judge(BeatTimingGate.stepRuns(a)))
        let aRel = try XCTUnwrap(BeatTimingGate.judge(BeatTimingGate.relativeRuns(a)))
        XCTAssertEqual(aStep.acf1, 0.015088016612727672, accuracy: 1e-9)
        XCTAssertEqual(aStep.peakRatio, 40.59101802519556, accuracy: 1e-6)
        XCTAssertEqual(aRel.acf1, -0.2849461404498986, accuracy: 1e-9)
        XCTAssertEqual(aRel.peakRatio, 9.533148451801338, accuracy: 1e-6)
        let bStep = try XCTUnwrap(BeatTimingGate.judge(BeatTimingGate.stepRuns(b)))
        XCTAssertEqual(bStep.acf1, -0.9361702127659575, accuracy: 1e-9)
        XCTAssertEqual(bStep.peakRatio, 135.93397402570005, accuracy: 1e-6)
        XCTAssertFalse(bStep.noisy, "a strong rhythm with alternating differences is a line, not noise")
    }

    /// White error in the intervals drives the lag-1 autocorrelation of their differences to -1/2, white
    /// error in the beat times to -2/3. Two injected kinds, two recovered values.
    func testRecoversTheTwoNoiseSignatures() throws {
        var n = Noise(s: 7)
        let intervalNoise = (0..<4000).map { _ in 1000 + 40 * n.gauss() }
        var times: [Double] = [0]
        for _ in 0..<4000 { times.append(times.last! + 1000) }
        let jittered = times.map { $0 + 30 * n.gauss() }
        let beatNoise = zip(jittered.dropFirst(), jittered).map { $0 - $1 }

        let i = try XCTUnwrap(BeatTimingGate.judge(BeatTimingGate.stepRuns(intervalNoise)))
        let b = try XCTUnwrap(BeatTimingGate.judge(BeatTimingGate.stepRuns(beatNoise)))
        XCTAssertEqual(i.acf1, -0.5, accuracy: 0.05)
        XCTAssertEqual(b.acf1, -2.0 / 3.0, accuracy: 0.05)
        XCTAssertTrue(i.noisy)
        XCTAssertTrue(b.noisy)
    }

    /// Breathing at 0.4 cycles a beat makes the differences alternate (cos 2pi*0.4 = -0.81), but it is one
    /// line in the spectrum, so it is heart rhythm, not timing error.
    func testSlowBreathingAtALowHeartRateIsNotNoise() throws {
        let rr = (0..<600).map { 1200 + 50 * sin(2 * .pi * 0.4 * Double($0)) }
        let v = try XCTUnwrap(BeatTimingGate.judge(BeatTimingGate.stepRuns(rr)))
        XCTAssertLessThan(v.acf1, BeatTimingGate.maxAcf1)
        XCTAssertGreaterThan(v.peakRatio, BeatTimingGate.minPeakRatio)
        XCTAssertFalse(v.noisy)
    }

    func testNightRule() {
        var n = Noise(s: 11)
        let clean = (0..<8).map { k in tile(sinus(300, noise: &n), from: 1_765_000_000 + k * 300) }
        var times: [Double] = [0]
        for _ in 0..<300 { times.append(times.last! + 1000) }
        let jitteredTiles = (0..<8).map { k -> [RRInterval] in
            let j = times.map { $0 + 30 * n.gauss() }
            return tile(zip(j.dropFirst(), j).map { $0 - $1 }, from: 1_765_000_000 + k * 300)
        }
        XCTAssertFalse(clean.contains(where: BeatTimingGate.tileIsNoisy))
        // Beat-time error has a spectrum that rises toward the top bin, so a short tile now and then shows a
        // peak above 4x the median and is let through (here 1 of 8).
        let noisy = jitteredTiles.filter(BeatTimingGate.tileIsNoisy)
        XCTAssertGreaterThanOrEqual(noisy.count, 6)

        XCTAssertFalse(BeatTimingGate.nightIsNoisy(tiles: clean))
        XCTAssertTrue(BeatTimingGate.nightIsNoisy(tiles: Array(noisy.prefix(6))))
        XCTAssertFalse(BeatTimingGate.nightIsNoisy(tiles: Array(noisy.prefix(5))), "fewer than 6 tiles: not judged")
        XCTAssertTrue(BeatTimingGate.nightIsNoisy(tiles: Array(noisy.prefix(4)) + Array(clean.prefix(3))))
        XCTAssertFalse(BeatTimingGate.nightIsNoisy(tiles: Array(noisy.prefix(3)) + Array(clean.prefix(3))), "half is not more than half")
    }

    /// Tiles are the 5-minute windows that give `sessionHrvWindows` a value.
    func testSessionTilesFollowTheHrvWindows() {
        var n = Noise(s: 3)
        let t0 = 1_765_000_000
        let full = tile(sinus(300, noise: &n), from: t0)
        let thin = Array(tile(sinus(300, noise: &n), from: t0 + 300).prefix(10))
        let third = tile(sinus(300, noise: &n), from: t0 + 600)
        let rr = (full + thin + third).sorted { $0.ts < $1.ts }
        let end = t0 + 900
        let tiles = BeatTimingGate.sessionTiles(start: t0, end: end, rr: rr)
        let windows = SleepStager.sessionHrvWindows(start: t0, end: end, rr: rr, stages: [])
        XCTAssertEqual(tiles.count, windows.filter { $0.rmssd != nil }.count)
        XCTAssertEqual(tiles.count, 2, "the 10-beat window gives no value and is not a tile")
        XCTAssertEqual(tiles.first?.first?.ts, rr.first?.ts)
    }
    /// The verdict rides the HRV trace and never changes the night's HRV.
    func testTheVerdictIsLoggedAndTheHrvIsUnchanged() throws {
        let day = "2026-12-09"
        let dayStart = AnalyticsEngine.dayStartUtcSeconds(day)
        let t0 = dayStart - 16 * 3600
        var hr: [HRSample] = [], grav: [GravitySample] = [], rr: [RRInterval] = []
        for i in 0..<(16 * 3600) {
            hr.append(HRSample(ts: t0 + i, bpm: 74 + Int(sin(Double(i) / 500.0) * 11)))
            let a = Double(i) / 40.0
            grav.append(GravitySample(ts: t0 + i, x: sin(a) * 0.7, y: cos(a) * 0.7, z: 0.1))
        }
        var n = Noise(s: 5)
        for j in 0..<(10 * 3600) {
            hr.append(HRSample(ts: dayStart + j, bpm: 58 + Int(sin(Double(j) / 900.0) * 3)))
            grav.append(GravitySample(ts: dayStart + j, x: 0.02, y: 0.03, z: 0.99))
            rr.append(RRInterval(ts: dayStart + j, rrMs: Int(1030 + 40 * sin(Double(j) / 4) + 8 * n.gauss())))
        }
        let profile = UserProfile(weightKg: 75, heightCm: 178, age: 30, sex: "male")
        var lines: [String] = []
        let traced = AnalyticsEngine.analyzeDay(day: day, hr: hr, rr: rr, gravity: grav, profile: profile,
                                                hrvTraceSink: { lines.append($0) })
        let plain = AnalyticsEngine.analyzeDay(day: day, hr: hr, rr: rr, gravity: grav, profile: profile)
        let session = try XCTUnwrap(traced.sleepSessions.first)
        XCTAssertNotNil(session.avgHRV)
        XCTAssertEqual(session.avgHRV, plain.sleepSessions.first?.avgHRV)
        let line = try XCTUnwrap(lines.first { $0.hasPrefix("hrv beatTiming") })
        XCTAssertTrue(line.contains("wouldHold=false"), line)
    }

    /// The Lab "Shadow checks" line: its text, and `wouldHold` follows the night rule on the same counts.
    func testShadowLineText() {
        XCTAssertEqual(BeatTimingGate.shadowLine(day: "2026-12-16", start: 10, end: 20, tiles: 92, noisy: 5),
                       "hrvGate(shadow): day=2026-12-16 start=10 end=20 tiles=92 noisyTiles=5 noisyShare=5% wouldHold=false")
        XCTAssertTrue(BeatTimingGate.shadowLine(day: "d", start: 0, end: 1, tiles: 6, noisy: 4).hasSuffix("noisyShare=67% wouldHold=true"))
        XCTAssertTrue(BeatTimingGate.shadowLine(day: "d", start: 0, end: 1, tiles: 5, noisy: 5).hasSuffix("wouldHold=false"),
                      "fewer than 6 tiles is never held")
    }

    /// Only the longest recent night of an hour or more gets a line, and an unsorted beat stream is sorted.
    func testShadowLineForANight() throws {
        var n = Noise(s: 13)
        let t0 = 1_765_000_000
        let rr = (0..<14).flatMap { k in tile(sinus(300, noise: &n), from: t0 + k * 300) }
        let night = SleepSession(start: t0, end: t0 + 14 * 300, efficiency: 0.9, stages: [], restingHR: 50, avgHRV: 60)
        let nap = SleepSession(start: t0 - 900, end: t0 - 600, efficiency: 0.9, stages: [], restingHR: 50, avgHRV: 60)
        let line = try XCTUnwrap(BeatTimingGate.shadowLine(day: "d", sessions: [nap, night], rr: rr.reversed(),
                                                           now: night.end + 3600))
        let tiles = BeatTimingGate.sessionTiles(start: night.start, end: night.end, rr: rr)
        XCTAssertEqual(line, BeatTimingGate.shadowLine(day: "d", start: night.start, end: night.end, tiles: tiles.count,
                                                       noisy: tiles.filter(BeatTimingGate.tileIsNoisy).count))
        XCTAssertTrue(line.contains("start=\(t0) "), line)
        XCTAssertEqual(BeatTimingGate.shadowLine(day: "d", sessions: [nap, night], rr: rr, now: night.end + 3600), line,
                       "the same night gives the same line")
        XCTAssertNil(BeatTimingGate.shadowLine(day: "d", sessions: [night], rr: rr, now: night.end + 4 * 86_400), "old night")
        XCTAssertNil(BeatTimingGate.shadowLine(day: "d", sessions: [nap], rr: rr, now: nap.end), "under an hour")
        XCTAssertNil(BeatTimingGate.shadowLine(day: "d", sessions: [night], rr: [], now: night.end), "no beats, no tile")
        XCTAssertNil(BeatTimingGate.shadowLine(day: "d", sessions: [], rr: rr, now: night.end))
    }
}
