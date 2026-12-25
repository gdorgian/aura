import Foundation
import WhoopProtocol

// NightTimesMix.swift — a night's four times, each from the reading that measured it closer.
//
// Two readings exist for a night: the detected session (`SleepStager.detectSleep`) and the night model
// (`NightEvents`). Nine nights (3–11 Nov 2026) carried both side by side, against a second wearable and the
// wearer's own answers. Lying down and the final waking were closer from the night model: the session opened
// about an hour early on four of the nine, and its waking missed by 15 minutes on average against 3. Falling
// asleep and getting up were closer from the session: the night model waits for the first walk, 42–133 minutes
// late on four mornings.
//
// So lying down and the final waking come from the night model, falling asleep and getting up stay the
// session's. Stages inside the night are not touched. One wearer, one WHOOP 5.0: an approximation from wrist
// signals, not polysomnography, and not medical advice.

public enum NightTimesMix {

    /// Shorter sessions (naps) keep their own times.
    static let minSessionS = 2 * 3600
    /// The night model reads this far before and after the session, as its side-by-side run did.
    static let leadS = 2 * 3600
    static let tailS = 3 * 3600
    /// The two readings describe the same sleep when their asleep spans share this part of the session's.
    static let minSharedSleep = 0.5
    /// The part of an unlock that reads as wake on the phone alone: the night model's own read of an unlock
    /// (`PhoneUse.openCapSeconds`, 10 min). An unlock lasts on through playback or a phone left idle.
    static let unlockWakeS = 10 * 60

    /// `session` with its start and final waking taken from the night model, and the night model's awakenings
    /// and the alarm pass's moving wake (`AlarmWake.wakeSpan`, from `alarmRings`) kept awake inside it: the
    /// night model cannot see that motion, so its later waking turned it into light sleep (audit 2026-12-19).
    /// Unchanged for a nap, an HR-only night, a night without the strap's own sleep state (the night model's
    /// waking was measured with it), or when the night model found a different sleep. `phone` holds the
    /// intervals the phone was unlocked.
    ///
    /// Unchanged for a WHOOP 4.0 (`family`, the strap that owns the night). The night model was measured on a
    /// 5.0 with all four strap states and reads skin as hundredths of a degree; a 4.0 banks only asleep and
    /// wake (v24 @84) and skin in tenths. On a 4.0 bicep night it moved the start back over an earlier
    /// session, two overlapping sessions (gdorgian/aura#6 replay, 16 Dec 2026).
    public static func apply(_ session: SleepSession, hr: [HRSample], rr: [RRInterval], gravity: [GravitySample],
                             band: [(ts: Int, state: Int)], steps: [StepSample], skinTemp: [SkinTempSample],
                             family: DeviceFamily = .whoop5,
                             phone: [(start: Int, end: Int)], alarmRings: [Int] = [],
                             keepTimes: Bool = false) -> SleepSession {
        guard family != .whoop4, !session.hrOnly, session.end - session.start >= minSessionS,
              band.contains(where: { $0.ts >= session.start && $0.ts <= session.end }) else { return session }
        let from = session.start - leadS
        let minutes = NightEvents.minutes(from: from, to: session.end + tailS, hr: hr, gravity: gravity, band: band,
                                          steps: steps, skinTemp: skinTemp, rr: rr, phone: phone, family: family)
        guard minutes.count >= 120 else { return session }
        let night = NightEvents.decode(minutes)
        guard night.wake > night.onset else { return session }
        return mixed(session, layDown: from + 60 * night.layDown, onset: from + 60 * night.onset,
                     woke: from + 60 * night.wake, hr: hr, rr: rr,
                     awakenings: night.awakenings.map { (from + 60 * $0.lowerBound, from + 60 * $0.upperBound) }
                        + [AlarmWake.wakeSpan(session.stages, start: session.start, end: session.end, grav: gravity,
                                              rings: alarmRings)].compactMap { $0.map { ($0.start, $0.end) } },
                     keepTimes: keepTimes)
    }

    /// `session` with phone use inside it scored awake. `phone` holds every unlock-to-lock span at full length
    /// (`PhoneUse.lockedUse`); the night model sees only its first 10 minutes. An unlock is
    /// brief evidence of wake (audit 2026-12-19): its first `unlockWakeS` are wake, and the rest of the span only
    /// in minutes the strap agrees (`NightEvents.strapAwake`: a moving wrist, pulse 8 over sleeping, skin cooling
    /// or steps). Scrolling in bed keeps the wrist nearly still and the pulse near sleep, so the stager alone read
    /// it as sleep (one morning, 50 minutes of it). A phone left unlocked through the
    /// night adds only its first minutes, so one second more unlocked cannot move the
    /// night by hours. A return to sleep after the lock stays sleep (30 Nov 2026). Start and end stay. Skin is read
    /// for the strap `family`. Unchanged for a nap or an HR-only night.
    public static func phoneWake(_ s: SleepSession, phone: [(start: Int, end: Int)], hr: [HRSample] = [],
                                 gravity: [GravitySample] = [], steps: [StepSample] = [],
                                 skinTemp: [SkinTempSample] = [], rr: [RRInterval] = [],
                                 family: DeviceFamily = .whoop5) -> SleepSession {
        guard !s.hrOnly, s.end - s.start >= minSessionS else { return s }
        let used = phone.filter { $0.end > s.start && $0.start < s.end }
        guard !used.isEmpty else { return s }
        // Phone use left out of the table, so the phone does not vouch for itself.
        let strap = NightEvents.strapAwake(NightEvents.minutes(from: s.start, to: s.end, hr: hr, gravity: gravity,
                                                               band: [], steps: steps, skinTemp: skinTemp, rr: rr,
                                                               family: family))
        var spans: [(Int, Int)] = []
        for (u, l) in used {
            let brief = min(l, u + unlockWakeS)
            spans.append((u, brief))
            for (i, awake) in strap.enumerated() where awake {
                let a = s.start + 60 * i
                if a + 60 > brief && a < l { spans.append((max(a, brief), min(a + 60, l))) }
            }
        }
        spans = spans.map { (max($0.0, s.start), min($0.1, s.end)) }.filter { $0.0 < $0.1 }
        guard !spans.isEmpty else { return s }
        var stages: [StageSegment] = []
        func add(_ a: Int, _ b: Int, _ stage: String) {
            guard b > a else { return }
            if let last = stages.last, last.stage == stage, last.end == a {
                stages[stages.count - 1].end = b
            } else {
                stages.append(StageSegment(start: a, end: b, stage: stage))
            }
        }
        for seg in s.stages.sorted(by: { $0.start < $1.start }) {
            if SleepStageVocabulary.isWake(seg.stage) { add(seg.start, seg.end, seg.stage); continue }
            var a = seg.start
            for (u, l) in spans.sorted(by: { $0.0 < $1.0 }) where l > a && u < seg.end {
                add(a, max(a, u), seg.stage)
                add(max(a, u), min(l, seg.end), "wake")
                a = min(l, seg.end)
            }
            add(a, seg.end, seg.stage)
        }
        guard stages != s.stages else { return s }
        return SleepSession(start: s.start, end: s.end,
                            efficiency: SleepStager.efficiency(start: s.start, end: s.end, stages: stages),
                            stages: stages, restingHR: s.restingHR, avgHRV: s.avgHRV, hrOnly: s.hrOnly)
    }

    /// A re-staged window (an edit, the post-sync re-stage of an edited night) through the same merge the nightly
    /// scan runs (`AnalyticsEngine.analyzeDay` with `mixNightTimes`): `apply`, then `phoneWake`. So the night
    /// model's awakenings, long phone use (`phoneLong`) and the alarm pass's moving wake stay awake there too. The
    /// window's start and end are the wearer's or the stored night's and never move: wake the merge puts before
    /// `start` is dropped.
    public static func restaged(_ stages: [StageSegment], start: Int, end: Int, hr: [HRSample], rr: [RRInterval],
                                gravity: [GravitySample], band: [(ts: Int, state: Int)], steps: [StepSample],
                                skinTemp: [SkinTempSample], family: DeviceFamily = .whoop5,
                                phone: [(start: Int, end: Int)], phoneLong: [(start: Int, end: Int)],
                                alarmRings: [Int] = []) -> [StageSegment] {
        let session = SleepSession(start: start, end: end,
                                   efficiency: SleepStager.efficiency(start: start, end: end, stages: stages),
                                   stages: stages, restingHR: nil, avgHRV: nil)
        let mixed = apply(session, hr: hr, rr: rr, gravity: gravity, band: band, steps: steps, skinTemp: skinTemp,
                          family: family, phone: phone, alarmRings: alarmRings, keepTimes: true)
        let woke = phoneWake(mixed, phone: phoneLong, hr: hr, gravity: gravity, steps: steps, skinTemp: skinTemp,
                             rr: rr, family: family)
        return woke.stages.compactMap { seg in
            let a = max(seg.start, start), b = min(seg.end, end)
            return b > a ? StageSegment(start: a, end: b, stage: seg.stage) : nil
        }
    }

    /// `keepTimes` (a re-staged window, `restaged`) keeps the session's own start, and its waking unless the
    /// night model wakes later: the window is the wearer's, so a later wake-time edit is not scored awake from
    /// the night model's earlier waking on (review 20 Dec 2026).
    ///
    /// The retiling itself, given the night model's three times (unix seconds). The session's first sleep and
    /// its end stay where they are; `layDown` becomes the start (never after the first sleep) and everything
    /// from `woke` on is awake. Where the night model wakes later than the session did, the wake between is
    /// light sleep: the night model says asleep and has no stage to give. The night model's `awakenings` (unix
    /// seconds) inside the night are awake too: they need two signal families to agree, and the session's stages
    /// alone lost them (audit 2026-12-19: an 8-minute unlock with the pulse up 15 read as sleep).
    static func mixed(_ s: SleepSession, layDown: Int, onset: Int, woke: Int,
                      hr: [HRSample], rr: [RRInterval], awakenings: [(Int, Int)] = [],
                      keepTimes: Bool = false) -> SleepSession {
        let asleepSegments = s.stages.filter { !SleepStageVocabulary.isWake($0.stage) }
        guard let asleep = asleepSegments.map(\.start).min(),
              let sessionWoke = asleepSegments.map(\.end).max() else { return s }
        let shared = min(woke, sessionWoke) - max(onset, asleep)
        guard Double(shared) >= minSharedSleep * Double(sessionWoke - asleep) else { return s }

        // On the stager's 30-second grid, so stage boundaries stay where its epochs are.
        let start = keepTimes ? s.start : min(layDown / 30 * 30, asleep)
        let wake = keepTimes ? max(sessionWoke, min(woke / 30 * 30, s.end)) : min(woke / 30 * 30, s.end)
        guard wake > asleep else { return s }

        var stages: [StageSegment] = []
        func add(_ a: Int, _ b: Int, _ stage: String) {
            guard b > a else { return }
            if let last = stages.last, last.stage == stage, last.end == a {
                stages[stages.count - 1].end = b
            } else {
                stages.append(StageSegment(start: a, end: b, stage: stage))
            }
        }
        add(start, s.start, "wake")
        for seg in s.stages.sorted(by: { $0.start < $1.start }) {
            let a = max(seg.start, start)
            let trailingWake = SleepStageVocabulary.isWake(seg.stage) && a >= sessionWoke
            add(a, min(seg.end, wake), trailingWake ? "light" : seg.stage)
            add(max(a, wake), seg.end, "wake")
        }
        for (a, b) in awakenings where b > asleep && a < wake {
            stages = AlarmWake.relabelSleepAsWake(stages, from: max(a, asleep), to: min(b, wake))
        }
        guard start != s.start || stages != s.stages else { return s }

        // Resting pulse and HRV are read over the session's span, so a moved start reads them again.
        let moved = start != s.start
        let resting = moved ? SleepStager.sessionRestingHR(start: start, end: s.end, hr: hr) ?? s.restingHR : s.restingHR
        let hrv = moved ? SleepStager.sessionAvgHRV(start: start, end: s.end, rr: rr.sortedByTsStable()) ?? s.avgHRV
                        : s.avgHRV
        return SleepSession(start: start, end: s.end,
                            efficiency: SleepStager.efficiency(start: start, end: s.end, stages: stages),
                            stages: stages, restingHR: resting, avgHRV: hrv, hrOnly: s.hrOnly)
    }
}
