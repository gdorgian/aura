import XCTest
import WhoopProtocol
@testable import StrandAnalytics

/// Synthetic inputs for the sleep-detection replays of the 19 Dec 2026 accuracy audit.
enum SleepReplay {
    static let day = "2026-03-15"
    static var t: Int { AnalyticsEngine.dayStartUtcSeconds(day) }

    /// Pulse every 5 s from minute `a` to minute `b` of `day`, `bpm` ± 1.
    static func pulse(_ a: Int, _ b: Int, _ bpm: Int) -> [HRSample] {
        stride(from: a * 60, to: b * 60, by: 5).map { HRSample(ts: t + $0, bpm: bpm + abs(($0 / 60) % 3) - 1) }
    }

    /// One light-sleep block from minute `a` to minute `b`.
    static func block(_ a: Int, _ b: Int) -> SleepSession {
        let start = t + a * 60, end = t + b * 60
        return SleepSession(start: start, end: end, efficiency: 1,
                            stages: [StageSegment(start: start, end: end, stage: "light")],
                            restingHR: 55, avgHRV: 45)
    }

    static func wake(_ stages: [StageSegment]) -> Int {
        stages.filter { SleepStageVocabulary.isWake($0.stage) }.reduce(0) { $0 + $1.end - $1.start }
    }

    /// An eight-hour night from `t`: strap asleep, a still wrist, pulse 50; awake and up for two hours before
    /// and three after at 85.
    struct Night {
        let start: Int, end: Int, mid: Int
        let band: [(ts: Int, state: Int)]
        let grav: [GravitySample]
        let hr: [HRSample]
    }

    static func night() -> Night {
        let start = t, end = start + 8 * 3600
        let band = stride(from: start - 7200, to: end + 10800, by: 30).map { (ts: $0, state: $0 < start || $0 >= end ? 3 : 2) }
        let grav = (start..<end).map { GravitySample(ts: $0, x: 0, y: 0, z: 1, dynAccel: 0.005) }
        let hr = stride(from: start - 7200, to: end + 10800, by: 10).map {
            HRSample(ts: $0, bpm: $0 < start || $0 >= end ? 85 : 50)
        }
        return Night(start: start, end: end, mid: start + 4 * 3600, band: band, grav: grav, hr: hr)
    }

    /// Final wake seconds of `night()` with one unlock of `seconds` at its middle and the pulse up `rise` while
    /// unlocked. `phone` is the night model's capped read of the unlock (`PhoneUse.intervals`), `long` the spans
    /// `phoneWake` gets (`PhoneUse.lockedUse`).
    static func unlockWake(_ seconds: Int, rise: Int, long: [(start: Int, end: Int)]) -> Int {
        let n = night()
        let phone = [(start: n.mid, end: n.mid + min(600, seconds))]
        let beat = n.hr.map { HRSample(ts: $0.ts, bpm: $0.bpm + ((n.mid..<n.mid + seconds).contains($0.ts) ? rise : 0)) }
        let s = NightTimesMix.apply(block(0, 480), hr: beat, rr: [], gravity: n.grav, band: n.band,
                                    steps: [], skinTemp: [], family: .whoop5, phone: phone)
        return wake(NightTimesMix.phoneWake(s, phone: long, hr: beat, gravity: n.grav).stages)
    }
}
