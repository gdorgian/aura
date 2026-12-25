import Foundation

// EnergyLevel.swift — Energy: a 0–100 battery for the waking day.
//
// Each day starts again at wake from that morning's Charge (the recovery score). The evening level does not
// carry into the next morning. Tested on one wearer's strap data (64 nights, Aug–Dec 2026): a model of the next
// Charge from the night alone missed by 7.8 on held-out nights, and adding the evening level did not help
// (7.9; difference −0.04, 90 % interval −0.13 to 0.06). Two earlier tests found the same. Charge already
// carries the night, so sleep pressure starts every day at the level a usual night leaves.
//
// Awake, five-minute steps from wake to now:
//   - Time awake drains along sleep pressure (process S of the two-process model; Daan, Beersma & Borbély
//     1984): S rises toward 1 with a time constant of 18.2 h awake and falls with 4.2 h asleep. The drain of a
//     step is K × the rise of S in it, so it is steepest after waking and eases through the day. A 16 h day
//     costs about 23, about 1.4 an hour: between SAFTE's waking depletion (Hursh et al. 2004, about 1 % an
//     hour) and the linear slope of the three-process model's S (Åkerstedt, Folkard & Portin 2004, about 1.8).
//   - Exertion drains by heart-rate reserve (Karvonen 1957) weighted as Banister's training impulse
//     (Banister 1991: r × 0.64·e^(1.92 r) for men, 0.86·e^(1.67 r) for women).
//   - Still minutes are split into stress and rest from the app's own daytime stress (0–3, scored only while
//     not moving), as Firstbeat's method splits the day (Firstbeat 2014: recovery is individually low heart
//     rate; stress is heart rate up from the individual's resting level). A still hour at the wearer's calm
//     reference scores 1.5. At or under it, the level refills. From the High band (2.0) it drains, faster the
//     higher the score. Between the two, time awake already pays for the hour.
//   - Naps refill: sleep pressure falls with 4.2 h, plus a sleep refill per minute.
//   - Strap off: the level holds and the line breaks. Nothing is guessed.
//   - Drains ease near zero, so the level approaches it without hitting it.
// From now to bedtime the projection keeps the sleep-pressure drain and today's stress-and-rest pace so far,
// with no exertion: "at this pace". A pace that refilled counts as 0: on real days, made at 15:00, the
// uncapped pace put bedtime above the 15:00 level on 24 % of days and missed the real bedtime level by a median
// 9.1; capped, 0 % and 3.9.
//
// The exertion, stress, rest and nap rates are product choices: no published source gives points per unit, and
// the morning reset leaves no outcome that could fit them. One hard training hour costs about 30 to 45, an hour
// at a stress score of 2.5 about 3.6, a calm still hour gives 3.
public enum EnergyLevel {

    public struct HeartPoint: Equatable, Sendable {
        public let time: Date
        public let bpm: Double
        public init(time: Date, bpm: Double) { self.time = time; self.bpm = bpm }
    }

    /// One half-hour of the daytime stress timeline, at its middle. `level` nil: not scored; `masked`: moving.
    public struct StressPoint: Equatable, Sendable {
        public let time: Date
        public let level: Double?
        public let masked: Bool
        public init(time: Date, level: Double?, masked: Bool) { self.time = time; self.level = level; self.masked = masked }
    }

    public struct Session: Equatable, Sendable {
        public let start: Date
        public let end: Date
        public let sport: String
        public init(start: Date, end: Date, sport: String) { self.start = start; self.end = end; self.sport = sport }
    }

    public struct Span: Equatable, Sendable {
        public let start: Date
        public let end: Date
        public init(start: Date, end: Date) { self.start = start; self.end = end }
    }

    public struct Input: Equatable, Sendable {
        public var wake: Date
        public var now: Date
        /// Tonight's bedtime; nil: no projection, cut-off or wind-down.
        public var bedtime: Date?
        /// This morning's Charge, 0–100.
        public var morningCharge: Double
        public var restingHR: Double
        public var maxHR: Double
        public var female: Bool
        /// Five-minute heart-rate means by bucket start. A missing bucket is strap off.
        public var heart: [HeartPoint]
        public var stress: [StressPoint]
        public var sessions: [Session]
        public var naps: [Span]
        /// How long before bedtime caffeine counts as late (the app's one rule).
        public var caffeineLead: TimeInterval

        public init(wake: Date, now: Date, bedtime: Date?, morningCharge: Double,
                    restingHR: Double, maxHR: Double, female: Bool, heart: [HeartPoint], stress: [StressPoint],
                    sessions: [Session], naps: [Span], caffeineLead: TimeInterval) {
            self.wake = wake; self.now = now; self.bedtime = bedtime; self.morningCharge = morningCharge
            self.restingHR = restingHR; self.maxHR = maxHR; self.female = female
            self.heart = heart; self.stress = stress; self.sessions = sessions; self.naps = naps
            self.caffeineLead = caffeineLead
        }
    }

    public enum Cause: String, Equatable, Sendable { case awake, session, moving, stress, rest, nap }

    public struct Point: Equatable, Sendable {
        public let time: Date
        public let level: Double
    }

    /// One cause's share of the day. Sessions and naps each have their own; the rest are day totals.
    public struct Change: Equatable, Sendable {
        public let cause: Cause
        public let start: Date
        public let end: Date
        public let amount: Double
        /// The session's sport.
        public let sport: String?
    }

    public struct Day: Equatable, Sendable {
        public let start: Double
        /// The measured line, one run per stretch the strap was on.
        public let runs: [[Point]]
        /// From now to bedtime at today's pace; empty without a bedtime ahead.
        public let projection: [Point]
        public let changes: [Change]
        public let now: Double
        /// When `now` was last supported by a reading, once that is over `staleAfter` ago: the level is held
        /// through the gap, and the screens show this time rather than calling the held value current.
        public let asOf: Date?
        public let atBedtime: Double?
        public let wake: Date
        public let bedtime: Date?
        public let caffeineCutoff: Date?
        public let windDown: Date?
    }

    // Sleep pressure (Daan, Beersma & Borbély 1984).
    static let riseHours = 18.2
    static let fallHours = 4.2
    /// S at wake: a usual bedtime level of 0.7 after a 7.5 h night, 0.7 × e^(−7.5 / 4.2).
    static let wakePressure = 0.7 * exp(-7.5 / 4.2)
    /// Points per unit of S: a 7.5 h night then a 16 h day drains about 23, the prototype's awake total.
    static let pressureScale = 45.0
    static let step: TimeInterval = 300
    /// A level last supported longer ago than this is shown with its time (six five-minute steps).
    static let staleAfter: TimeInterval = 30 * 60
    /// Points per Banister impulse unit (one minute at r = 1 is ~4.4 for men).
    static let exertionScale = 0.3
    /// Heart-rate reserve above which a minute outside a session counts as moving.
    static let movingReserve = 0.25
    /// A still hour at the wearer's own calm reference scores this on the 0–3 stress scale (DaytimeStress).
    static let calmReference = 1.5
    /// Still stress drains from the High band.
    static let stressFrom = DaytimeStress.highBandFloor
    /// Points per minute per stress unit above the calm reference, once in the High band.
    static let stressRate = 0.06
    /// Points per minute of a still minute at or under the calm reference.
    static let restRate = 0.05
    static let napRate = 0.06

    public static func day(_ input: Input) -> Day {
        let start = min(100, max(0, input.morningCharge))
        var level = start
        var pressure = wakePressure
        let reserve = max(1, input.maxHR - input.restingHR)
        let (a, b) = input.female ? (0.86, 1.67) : (0.64, 1.92)
        let heart = Dictionary(input.heart.map { (Int($0.time.timeIntervalSince1970 / step), $0.bpm) }, uniquingKeysWith: { x, _ in x })

        var runs: [[Point]] = [], run: [Point] = [Point(time: input.wake, level: level)]
        var totals: [Cause: Double] = [:]
        var bySession = [Double](repeating: 0, count: input.sessions.count)
        var byNap = [Double](repeating: 0, count: input.naps.count)
        var paceMinutes = 0.0, paceSum = 0.0

        var t = input.wake
        while t.addingTimeInterval(step) <= input.now {
            let mid = t.addingTimeInterval(step / 2)
            let minutes = step / 60
            let nap = input.naps.firstIndex { mid >= $0.start && mid < $0.end }
            let bpm = heart[Int(mid.timeIntervalSince1970 / step)]
            if nap == nil, bpm == nil {
                // Strap off: hold, and break the line.
                if run.count > 1 { runs.append(run) }
                run = []
                t = t.addingTimeInterval(step)
                continue
            }
            if run.isEmpty { run = [Point(time: t, level: level)] }
            var delta: [(Cause, Double, Int?)] = []
            if let nap {
                let fall = pressure * (1 - exp(-step / 3600 / fallHours))
                pressure -= fall
                delta.append((.nap, pressureScale * fall + napRate * minutes, nap))
            } else if let bpm {
                let rise = (1 - pressure) * (1 - exp(-step / 3600 / riseHours))
                pressure += rise
                delta.append((.awake, -pressureScale * rise, nil))
                let r = min(1, max(0, (bpm - input.restingHR) / reserve))
                let session = input.sessions.firstIndex { mid >= $0.start && mid < $0.end }
                if session != nil || r > movingReserve {
                    let impulse = minutes * r * a * exp(b * r)
                    delta.append((session == nil ? .moving : .session, -exertionScale * impulse, session))
                } else if let s = input.stress.first(where: { abs($0.time.timeIntervalSince(mid)) <= 900 }),
                          !s.masked, let l = s.level {
                    let still = l >= stressFrom ? -stressRate * (l - calmReference) * minutes : l <= calmReference ? restRate * minutes : 0
                    if still != 0 { delta.append((still < 0 ? .stress : .rest, still, nil)) }
                    paceSum += still
                    paceMinutes += minutes
                }
            }
            for (cause, d, index) in delta {
                let applied = d < 0 ? d * ease(level) : d
                let next = min(100, max(0, level + applied))
                let change = next - level
                level = next
                totals[cause, default: 0] += change
                if cause == .session, let index { bySession[index] += change }
                if cause == .nap, let index { byNap[index] += change }
            }
            t = t.addingTimeInterval(step)
            run.append(Point(time: t, level: level))
        }
        if run.count > 1 { runs.append(run) }

        var changes: [Change] = []
        for (i, s) in input.sessions.enumerated() where abs(bySession[i]) >= 0.5 {
            changes.append(Change(cause: .session, start: s.start, end: s.end, amount: bySession[i], sport: s.sport))
        }
        for (i, n) in input.naps.enumerated() where byNap[i] >= 0.5 {
            changes.append(Change(cause: .nap, start: n.start, end: n.end, amount: byNap[i], sport: nil))
        }
        for cause in [Cause.awake, .moving, .stress, .rest] {
            if let v = totals[cause], abs(v) >= 0.5 {
                changes.append(Change(cause: cause, start: input.wake, end: t, amount: v, sport: nil))
            }
        }
        changes.sort { abs($0.amount) > abs($1.amount) }

        // Ahead: sleep pressure plus today's still pace, from the last measured moment to bedtime.
        var projection: [Point] = []
        var atBedtime: Double?
        let bed = input.bedtime
        if let bed, bed > input.now, !runs.isEmpty {
            let pace = paceMinutes >= 60 ? min(0, paceSum / paceMinutes) : 0
            var p = level, s = pressure, u = t
            projection.append(Point(time: u, level: p))
            while u < bed {
                let dt = min(step, bed.timeIntervalSince(u))
                let rise = (1 - s) * (1 - exp(-dt / 3600 / riseHours))
                s += rise
                let d = -pressureScale * rise + pace * dt / 60
                p = min(100, max(0, p + (d < 0 ? d * ease(p) : d)))
                u = u.addingTimeInterval(dt)
                projection.append(Point(time: u, level: p))
            }
            atBedtime = p
        }

        let measured = runs.last?.last?.time ?? input.wake
        return Day(start: start, runs: runs, projection: projection, changes: changes, now: level,
                   asOf: input.now.timeIntervalSince(measured) > staleAfter ? measured : nil, atBedtime: atBedtime, wake: input.wake, bedtime: bed,
                   caffeineCutoff: bed.map { $0.addingTimeInterval(-input.caffeineLead) },
                   windDown: bed.map { $0.addingTimeInterval(-JetLagCoach.windDownLead) })
    }

    /// Drains ease below 25 and fade toward zero, so the level nears it without reaching it.
    static func ease(_ level: Double) -> Double { min(1, 1.4 * level / (level + 10)) }
}
