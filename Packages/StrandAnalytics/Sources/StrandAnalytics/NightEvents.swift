import Foundation
import WhoopProtocol

/// The night read from every signal the strap gives: when the wearer LAY DOWN, FELL ASLEEP, WOKE for good and GOT
/// UP, the awakenings inside, naps kept apart, and how much quiet rest in bed earned recovery.
///
/// Each signal family turns every minute into a capped vote "asleep vs awake": wrist movement, pulse against the
/// night's own sleeping pulse, skin temperature against its plateau, breathing regularity, the strap's own sleep
/// state, steps and phone use. The votes are summed, smoothed and squashed, and the night is read off the sum: the
/// sleep period is its maximum-sum stretch, awakenings are hysteresis dips inside it that at least two families
/// agree on, and lying down / getting up are the last and first walks around it. No family decides alone: the strap
/// calling "up" counts fully only where movement, pulse, temperature, steps or the phone back it up.
///
/// A line-for-line port of the prototype validated on 29 of one wearer's nights against Fitbit and the wearer's own
/// times, and on the DREAMT, sleep-accel and CAP lab sets (3 Nov 2026). On 11 nights from 23 Oct to 3 Nov it read
/// sleep onset to 2.4 min and the final wake to 2.4 min on average, against 3.4 and 12.9 for `InBedWake`.
/// Pure and deterministic; one night of ~1,000 minutes takes well under a millisecond.
public enum NightEvents {

    // MARK: - Minute table

    /// One minute of the night, every signal reduced the way the model reads it. `nan` = no data.
    public struct Minute: Equatable, Sendable {
        public var ts: Int
        /// Seconds of gravity the strap banked in this minute: zero is off the wrist or no data.
        public var nSec: Int = 0
        public var hrMean: Double = .nan
        /// The wrist's path, degrees: the sum of second-to-second orientation changes.
        public var gravPathDeg: Double = .nan
        /// Turn of the minute-mean orientation against the minute before, degrees.
        public var oriChangeDeg: Double = .nan
        public var skinTempC: Double = .nan
        /// Share of tachogram power in the dominant breathing peak (regular breathing in NREM).
        public var respPeakShare: Double = .nan
        /// RMSSD over the five minutes centred here, ms.
        public var rmssd5mMs: Double = .nan
        /// Shares of the strap's own states this minute: wake, still, asleep, up.
        public var stWake: Double = .nan
        public var stStill: Double = .nan
        public var stAsleep: Double = .nan
        public var stUp: Double = .nan
        public var steps: Double = .nan
        /// Seconds the strap classed as walking.
        public var walkSec: Double = .nan
        public var dynMeanG: Double = .nan
        /// The phone was unlocked in this minute.
        public var phone: Bool = false

        public init(ts: Int) { self.ts = ts }
    }

    // MARK: - Parameters

    /// One curve per family: `clip(a + b·x, lo, hi)`.
    public struct Curve: Equatable, Sendable {
        public var a, b, lo, hi: Double
        public init(_ a: Double, _ b: Double, _ lo: Double, _ hi: Double) { self.a = a; self.b = b; self.lo = lo; self.hi = hi }
        func callAsFunction(_ x: Double) -> Double {
            let y = min(max(a + b * x, lo), hi)
            return y.isFinite ? y : 0
        }
    }

    public struct Params: Equatable, Sendable {
        /// x = 11-minute moving share of the wrist (0…1).
        public var motion = Curve(2.5, -5.0, -2.0, 2.0)
        /// x = pulse minus tonight's sleeping pulse, bpm.
        public var heart = Curve(0.8, -0.2, -1.5, 1.0)
        /// x = skin-temperature plateau minus this minute, °C.
        public var temp = Curve(0.6, -0.6, -1.5, 0.75)
        /// x = breathing-peak share.
        public var breath = Curve(-1.0, 5.0, -0.75, 0.75)
        /// Log-odds of the strap's wake / still / asleep / up, fitted on labelled nights
        /// (5,550 asleep and 516 awake strap minutes).
        public var strapTable: [Double] = [-3.113316976534181, -1.9797279015464726, 1.3163760233776323, -1.782247785291656]
        public var strapCap = 1.5
        public var stepsK = 0.06, walkK = 0.06, stepsCap = 2.5
        public var phoneCap = 1.5, phoneCapLong = 3.0, phoneLongMin = 5
        public var smooth = 5, persist = 10, voteScale = 1.5
        public var cMin = -0.8, cMax = 0.1, hMin = 0.25, revokeHold = 20
        public var upCorrMotion = 0.5, upCorrHR = 8.0, upCorrTemp = 1.0, upUncorrScale = 0.4
        public var awIn = 0.45, awOut = 0.0, awMin = 5, awMerge = 2, awSmooth = 3, awMinFamilies = 2, awFamilyThreshold = -0.15
        public var upSteps = 8.0, upWalk = 8.0, upDyn = 0.06, upHR = 12.0, upMinBout = 2, gapOff = 10
        public var tripMax = 10, tripGap = 15
        public var napMin = 15, napGap = 30, napMaxCount = 2
        public var noMotionCMax = 0.0
        public var restHR = 5.0, restRMSSD = 0.85, restWeight = 0.5, restCap = 120
        public init() {}
    }

    // MARK: - Result

    public enum Family: String, CaseIterable, Sendable { case motion, strap, steps, phone, heart, temp, breath }

    public struct Rest: Equatable, Sendable {
        /// Awake minutes between lying down and getting up, walks excluded.
        public var awakeInBedMin = 0
        public var preMin = 0, postMin = 0, nightMin = 0
        /// Awake in bed, still, at a sleeping-level pulse, no phone.
        public var quietMin = 0
        /// Quiet minutes whose HRV also sat at the sleeping level: the ones that earn recovery.
        public var creditedMin = 0
        /// The recovery they earn, in minutes of sleep: half weight, HRV-scaled, capped at 120 credited minutes.
        public var sleepEquivalentMin = 0.0
    }

    public struct Night: Equatable, Sendable {
        /// Minute indices into the decoded table; `wake`/`up` are exclusive ends.
        public var layDown = 0, onset = 0, wake = 0, up = 0
        /// Lying down and getting up if the walks around them were trips from and back to bed.
        public var layDownBridged = 0, upBridged = 0
        public var awakenings: [Range<Int>] = []
        public var naps: [Range<Int>] = []
        public var rest = Rest()
        public var sleepingHR = Double.nan, tempPlateau = Double.nan, sleepingRMSSD = Double.nan
        /// One sentence per event for the wearer: fell asleep, woke, lay down, got up, each awakening and nap.
        public var why: [String: String] = [:]
        /// Per-minute fused vote after smoothing (−1 awake … +1 asleep), for the app to store and show.
        public var vote: [Double] = []
    }

    // MARK: - Decode

    public static func decode(_ m: [Minute], params P: Params = Params()) -> Night {
        let T = m.count
        guard T > 0 else { return Night() }
        let F = Features(m)
        let cMax = F.hasMotion ? P.cMax : P.noMotionCMax
        // Pass 1: motion, strap, steps and phone find a provisional sleep period for tonight's baselines.
        let E1 = evidence(m, F, P, base: nil)
        var V1 = votes(rmean(total(E1, T), P.smooth).map { $0.isFinite ? $0 : 0 }, P)
        let gaps = offWristGaps(F, P)
        for g in gaps { for i in g { V1[i] = -1 } }
        var (s1, e1, _, _, _) = segment(V1, P, cMax: cMax)
        if e1 - s1 < 60 { s1 = 0; e1 = T }
        let motionVote = F.hasMotion ? F.mot.map { P.motion($0) } : [Double](repeating: 1, count: T)
        let base = baselines(F, s1..<e1, motionVote)
        // Pass 2: every family.
        let E = evidence(m, F, P, base: base)
        let tot = total(E, T)
        var V = votes(rmean(tot, P.smooth).map { $0.isFinite ? $0 : 0 }, P)
        for g in gaps { for i in g { V[i] = -1 } }
        var (on, off, c, muIn, muOut) = segment(V, P, cMax: cMax)
        (on, off) = persist(V, on, off, c, P.persist)

        // Awakenings: hysteresis on the 3-minute vote, in units of tonight's half-range, then two families.
        let h = max(P.hMin, 0.5 * (muIn - muOut))
        let Vs = votes(rmean(tot, P.awSmooth).map { $0.isFinite ? $0 : 0 }, P)
        let z = Vs.map { ($0 - c) / h }
        var aw: [(Int, Int)] = [], cur: Int? = nil
        if on < off {
            for i in on..<off {
                if cur == nil, z[i] < -P.awIn {
                    var s = i
                    while s > on, z[s - 1] < -P.awOut { s -= 1 }
                    cur = s
                } else if let s = cur, z[i] > -P.awOut {
                    aw.append((s, i)); cur = nil
                }
            }
        }
        if let s = cur { aw.append((s, off)) }
        var merged: [(Int, Int)] = []
        for a in aw {
            if let last = merged.last, a.0 - last.1 <= P.awMerge { merged[merged.count - 1].1 = a.1 } else { merged.append(a) }
        }
        let awakenings = merged.filter { $0.1 - $0.0 >= P.awMin }.filter { a, b in
            let familiesAwake = E.filter { mean($0.value[a..<b]) <= P.awFamilyThreshold }.count
            let phoneSure = E[.phone].map { mean($0[a..<b]) <= -P.phoneCap } ?? false
            return familiesAwake >= P.awMinFamilies || phoneSure
        }
        let naps = findNaps(V, on, off, c, P)

        // Lying down and getting up: walks and off-wrist gaps around the sleep period.
        let bout = walkBouts(m, F, P, baseHR: base.hr)
        var lay = (0..<on).last(where: { bout[$0] }).map { $0 + 1 } ?? 0
        for g in gaps where g.upperBound <= on && g.upperBound > lay { lay = g.upperBound }
        var up = (off..<T).first(where: { bout[$0] }) ?? T
        for g in gaps where g.lowerBound >= off && g.lowerBound < up { up = g.lowerBound }
        lay = min(lay, on); up = max(up, off)

        // The same with short trips bridged, offered to the wearer as the alternative.
        let walks = runs(bout)
        var layB = lay
        var before = walks.filter { $0.upperBound <= on }
        while let w = before.popLast() {
            if w.upperBound > layB || w.count > P.tripMax
                || gaps.contains(where: { $0.upperBound > w.lowerBound && $0.lowerBound < layB }) { break }
            let prevEnd = before.last?.upperBound ?? 0
            if w.lowerBound - prevEnd < P.tripGap { break }
            layB = prevEnd
        }
        var upB = up
        let after = walks.filter { $0.lowerBound >= off }
        for (k, w) in after.enumerated() {
            if w.lowerBound > upB || w.count > P.tripMax
                || gaps.contains(where: { $0.lowerBound < w.upperBound && $0.upperBound > upB }) { break }
            let next = k + 1 < after.count ? after[k + 1].lowerBound : T
            if next - w.upperBound < P.tripGap { break }
            upB = next
        }

        var night = Night()
        night.layDown = lay; night.onset = on; night.wake = off; night.up = up
        night.layDownBridged = layB; night.upBridged = upB
        night.awakenings = awakenings.map { $0.0..<$0.1 }
        night.naps = naps
        night.sleepingHR = base.hr; night.tempPlateau = base.temp; night.sleepingRMSSD = base.rmssd
        night.vote = V
        night.rest = restCredit(F, P, night, bout: bout, motionVote: motionVote)
        night.why = explain(m, F, night, E, bout: bout)
        return night
    }

    // MARK: Features

    struct Features {
        let mov, mot, mv, hr5, t5, rsa5, rm5, steps, walk, dyn, hr: [Double]
        let hasMotion, hasSteps: Bool
        let onWrist, phone: [Bool]

        init(_ m: [Minute]) {
            let path = m.map(\.gravPathDeg)
            let floor = nanPercentile(path, 10)
            let lori = m.map { log1p(max($0.oriChangeDeg, 0) / 0.5) }
            mv = floor.isFinite ? path.map { log2(1 + $0 / max(floor, 0.5)) } : [Double](repeating: .nan, count: m.count)
            mov = zip(lori, mv).map { lo, p in
                let mOri = lo.isFinite ? min(lo, 2) / 2 : .nan
                guard p.isFinite else { return mOri }
                let mPath = min(max(p / 4, 0), 1)
                return mOri.isFinite ? min(mOri, mPath) : mPath
            }
            mot = rmean(mov, 11, minN: 4)
            hasMotion = mov.filter(\.isFinite).count >= 30
            hr = m.map(\.hrMean)
            hr5 = rmedian(hr, 5, minN: 2)
            t5 = rmedian(m.map(\.skinTempC), 5, minN: 2)
            rsa5 = rmedian(m.map(\.respPeakShare), 5, minN: 2)
            rm5 = m.map(\.rmssd5mMs)
            steps = m.map(\.steps)
            walk = m.map(\.walkSec)
            hasSteps = steps.contains(where: \.isFinite) || walk.contains(where: \.isFinite)
            dyn = m.map(\.dynMeanG)
            onWrist = hasMotion ? m.map { $0.nSec > 0 } : m.map { $0.hrMean.isFinite }
            phone = rmean(m.map { $0.phone ? 1 : 0 }, 3).map { $0 > 0 }
        }
    }

    struct Baselines { var hr = Double.nan, temp = Double.nan, rmssd = Double.nan }

    // MARK: Evidence

    static func evidence(_ m: [Minute], _ F: Features, _ P: Params, base: Baselines?) -> [Family: [Double]] {
        var E: [Family: [Double]] = [:]
        if F.hasMotion { E[.motion] = F.mot.map { P.motion($0) } }
        E[.strap] = strap(m, F, P, base: base)
        E[.steps] = zip(F.steps, F.walk).map { s, w in
            let s0 = s.isFinite ? s : 0, w0 = w.isFinite ? w : 0
            return -min(max(max(P.stepsK * max(s0 - 3, 0), P.walkK * w0), 0), P.stepsCap)
        }
        var ph = F.phone.map { $0 ? -P.phoneCap : 0 }
        for r in runs(F.phone) where r.count >= P.phoneLongMin { for i in r { ph[i] = -P.phoneCapLong } }
        E[.phone] = ph
        if let base {
            if base.hr.isFinite { E[.heart] = F.hr5.map { P.heart($0 - base.hr) } }
            if base.temp.isFinite { E[.temp] = F.t5.map { P.temp(base.temp - $0) } }
            E[.breath] = F.rsa5.map { P.breath($0) }
        }
        for k in E.keys { E[k] = zip(E[k]!, F.onWrist).map { $1 ? $0 : 0 } }
        return E
    }

    /// The families summed in the prototype's order, so the floating-point result is the same.
    static func total(_ E: [Family: [Double]], _ T: Int) -> [Double] {
        var t = [Double](repeating: 0, count: T)
        for f in Family.allCases { if let e = E[f] { for i in 0..<T { t[i] += e[i] } } }
        return t
    }

    static func strap(_ m: [Minute], _ F: Features, _ P: Params, base: Baselines?) -> [Double] {
        let T = m.count
        let shares = m.map { [$0.stWake, $0.stStill, $0.stAsleep, $0.stUp] }
        guard shares.contains(where: { $0.contains(where: \.isFinite) }) else { return [Double](repeating: 0, count: T) }
        var e = shares.map { sh in
            min(max(zip(sh, P.strapTable).reduce(0) { $0 + ($1.0.isFinite ? $1.0 * $1.1 : 0) }, -P.strapCap), P.strapCap)
        }
        let up = m.map { ($0.stUp.isFinite ? $0.stUp : 0) >= 0.5 }
        let corr = upCorroborated(F, P, base: base)
        for i in 0..<T where up[i] && !corr[i] && e[i] < 0 { e[i] *= P.upUncorrScale }
        let revoked = revokedUp(m, F, P)
        for i in 0..<T where revoked[i] { e[i] = 0 }
        for i in 0..<T where !shares[i].contains(where: \.isFinite) { e[i] = 0 }
        return e
    }

    /// Minutes where another family agrees the wearer is awake: a moving wrist, pulse ≥ sleeping + 8, skin ≥ 1 °C
    /// under its plateau, steps, or the phone. A corroborated minute vouches for its neighbours.
    static func upCorroborated(_ F: Features, _ P: Params, base: Baselines?) -> [Bool] {
        let T = F.mov.count
        var corr = (0..<T).map { i in
            (F.mov[i].isFinite ? F.mov[i] : 0) >= P.upCorrMotion || (F.steps[i].isFinite ? F.steps[i] : 0) >= 3 || F.phone[i]
        }
        if let base {
            if base.hr.isFinite { for i in 0..<T where (F.hr5[i].isFinite ? F.hr5[i] : -1e9) - base.hr >= P.upCorrHR { corr[i] = true } }
            if base.temp.isFinite { for i in 0..<T where base.temp - (F.t5[i].isFinite ? F.t5[i] : 1e9) >= P.upCorrTemp { corr[i] = true } }
        }
        return rmean(corr.map { $0 ? 1 : 0 }, 5).map { $0 > 0 }
    }

    /// Minutes the strap itself reads awake (`upCorroborated`), against baselines over the whole table. Build `m`
    /// without phone use, or the phone vouches for itself. For `NightTimesMix.phoneWake`.
    static func strapAwake(_ m: [Minute], params P: Params = Params()) -> [Bool] {
        guard !m.isEmpty else { return [] }
        let F = Features(m)
        let motionVote = F.hasMotion ? F.mot.map { P.motion($0) } : [Double](repeating: 1, count: m.count)
        return upCorroborated(F, P, base: baselines(F, 0..<m.count, motionVote))
    }

    /// Strap "up" runs the strap itself takes back: asleep again within 3 minutes for 20, with no walk in the run.
    static func revokedUp(_ m: [Minute], _ F: Features, _ P: Params) -> [Bool] {
        let T = m.count
        let up = m.map { ($0.stUp.isFinite ? $0.stUp : 0) >= 0.5 }
        let asleep = m.map { ($0.stAsleep.isFinite ? $0.stAsleep : 0) >= 0.5 }
        let walked = (0..<T).map { i in (F.steps[i].isFinite ? F.steps[i] : 0) >= 15 && (F.walk[i].isFinite ? F.walk[i] : 0) >= 10 }
        var out = [Bool](repeating: false, count: T)
        for r in runs(up) {
            var next = r.upperBound
            while next < min(T, r.upperBound + 3), !asleep[next] { next += 1 }
            guard next < T, asleep[next], next + P.revokeHold <= T, asleep[next..<(next + P.revokeHold)].allSatisfy({ $0 }),
                  !walked[max(0, r.lowerBound - 2)..<r.upperBound].contains(true) else { continue }
            for i in r { out[i] = true }
        }
        return out
    }

    static func baselines(_ F: Features, _ seg: Range<Int>, _ motionVote: [Double]) -> Baselines {
        let T = F.hr5.count
        let inSeg = (0..<T).map { seg.contains($0) }
        let still = (0..<T).map { inSeg[$0] && (F.hasMotion ? motionVote[$0] > 0 : true) }
        var b = Baselines()
        let hr = (0..<T).filter { still[$0] && F.hr5[$0].isFinite }.map { F.hr5[$0] }
        b.hr = hr.count >= 20 ? median(hr) : nanPercentile(F.hr5, 20)
        let t = (0..<T).filter { inSeg[$0] && F.t5[$0].isFinite }.map { F.t5[$0] }
        b.temp = t.count >= 20 ? percentile(t, 75) : nanPercentile(F.t5, 80)
        let rm = (0..<T).filter { still[$0] && F.rm5[$0].isFinite }.map { F.rm5[$0] }
        b.rmssd = rm.count >= 20 ? median(rm) : .nan
        return b
    }

    // MARK: Decoding pieces

    static func votes(_ L: [Double], _ P: Params) -> [Double] { L.map { tanh($0 / P.voteScale) } }

    static func offWristGaps(_ F: Features, _ P: Params) -> [Range<Int>] {
        runs(F.onWrist.map { !$0 }).filter { $0.count >= P.gapOff }
    }

    /// Kadane: the stretch with the largest sum.
    static func maxSegment(_ x: [Double]) -> (Int, Int, Double) {
        var best = -Double.infinity, cur = 0.0, s0 = 0, bs = 0, be = 0
        for (i, v) in x.enumerated() {
            if cur <= 0 { cur = v; s0 = i } else { cur += v }
            if cur > best { best = cur; bs = s0; be = i + 1 }
        }
        return (bs, be, best)
    }

    /// The sleep period with an adaptive threshold halfway between the vote inside and outside it.
    static func segment(_ V: [Double], _ P: Params, cMax: Double) -> (Int, Int, Double, Double, Double) {
        var c = 0.0, s = 0, e = V.count, muIn = 0.0, muOut = 0.0
        for _ in 0..<12 {
            (s, e, _) = maxSegment(V.map { $0 - c })
            let inside = V[s..<e], outside = Array(V[..<s]) + Array(V[e...])
            muIn = inside.isEmpty ? 0 : inside.reduce(0, +) / Double(inside.count)
            muOut = outside.count >= 10 ? outside.reduce(0, +) / Double(outside.count) : muIn - 1
            let cn = min(max(0.5 * (muIn + muOut), P.cMin), cMax)
            if abs(cn - c) < 1e-3 { break }
            c = cn
        }
        return (s, e, c, muIn, muOut)
    }

    /// Sleep must hold at both ends: 80 % of the first and last `k` minutes above the threshold.
    static func persist(_ V: [Double], _ on0: Int, _ off0: Int, _ c: Double, _ k: Int) -> (Int, Int) {
        var on = on0, off = off0
        func share(_ r: Range<Int>) -> Double { Double(V[r].filter { $0 > c }.count) / Double(max(r.count, 1)) }
        while on < off - k, share(on..<(on + k)) < 0.8 { on += 1 }
        while off > on + k, share((off - k)..<off) < 0.8 { off -= 1 }
        return (on, off)
    }

    static func findNaps(_ V: [Double], _ on: Int, _ off: Int, _ c: Double, _ P: Params) -> [Range<Int>] {
        let T = V.count
        var naps: [Range<Int>] = []
        var Vm = V
        for i in max(0, on - P.napGap)..<min(T, off + P.napGap) { Vm[i] = -1 }
        for _ in 0..<P.napMaxCount {
            let (s, e, best) = maxSegment(Vm.map { $0 - c })
            if best <= 0 || e - s < P.napMin { break }
            let (s2, e2) = persist(V, s, e, c, min(P.persist, e - s))
            if e2 - s2 >= P.napMin { naps.append(s2..<e2) }
            for i in max(0, s - P.napGap)..<min(T, e + P.napGap) { Vm[i] = -1 }
        }
        return naps.sorted { $0.lowerBound < $1.lowerBound }
    }

    /// Minutes that look like walking about: steps or the strap's walk class, and wrist acceleration or a pulse rise.
    static func walkBouts(_ m: [Minute], _ F: Features, _ P: Params, baseHR: Double) -> [Bool] {
        let T = m.count
        let famSteps = (0..<T).map { (F.steps[$0].isFinite ? F.steps[$0] : 0) >= P.upSteps || (F.walk[$0].isFinite ? F.walk[$0] : 0) >= P.upWalk }
        let famAcc: [Bool] = F.dyn.contains(where: \.isFinite)
            ? F.dyn.map { ($0.isFinite ? $0 : 0) >= P.upDyn }
            : F.mv.map { ($0.isFinite ? $0 : 0) >= 6 }
        let famHR: [Bool] = baseHR.isFinite ? F.hr.map { ($0.isFinite ? $0 : -1e9) - baseHR >= P.upHR } : [Bool](repeating: false, count: T)
        let walking = (0..<T).map { i in
            F.hasSteps ? famSteps[i] && (famAcc[i] || famHR[i])
                : [famSteps[i], famAcc[i], famHR[i]].filter { $0 }.count >= 2
        }
        return (0..<T).map { i in walking[i] && walking[max(0, i - 2)..<min(T, i + 3)].filter { $0 }.count >= P.upMinBout }
    }

    // MARK: Rest credit

    static func restCredit(_ F: Features, _ P: Params, _ n: Night, bout: [Bool], motionVote: [Double]) -> Rest {
        let T = F.hr5.count
        var asleep = [Bool](repeating: false, count: T), inBed = asleep, awakeNight = asleep, nap = asleep
        for i in n.layDown..<n.up { inBed[i] = true }
        for i in n.onset..<n.wake { asleep[i] = true }
        for r in n.awakenings { for i in r { awakeNight[i] = true } }
        for r in n.naps { for i in r { nap[i] = true } }
        let awakeInBed = (0..<T).map { i in
            !nap[i] && (awakeNight[i] || (inBed[i] && !asleep[i])) && !bout[i]
        }
        let quiet = (0..<T).map { i in
            awakeInBed[i] && (F.hasMotion ? motionVote[i] > 0 : true) && (F.steps[i].isFinite ? F.steps[i] : 0) < 3
                && n.sleepingHR.isFinite && F.hr5[i].isFinite && F.hr5[i] <= n.sleepingHR + P.restHR && !F.phone[i]
        }
        let ratio: [Double], vagal: [Bool]
        if n.sleepingRMSSD.isFinite, n.sleepingRMSSD > 0 {
            ratio = F.rm5.map { min(max(($0.isFinite ? $0 : 0) / n.sleepingRMSSD, 0), 1) }
            vagal = ratio.map { $0 >= P.restRMSSD }
        } else {
            ratio = quiet.map { $0 ? 1 : 0 }
            vagal = quiet
        }
        let credited = (0..<T).filter { quiet[$0] && vagal[$0] }.prefix(P.restCap)
        var r = Rest()
        r.awakeInBedMin = awakeInBed.filter { $0 }.count
        r.preMin = (n.layDown..<n.onset).filter { awakeInBed[$0] }.count
        r.postMin = (n.wake..<n.up).filter { awakeInBed[$0] }.count
        r.nightMin = r.awakeInBedMin - r.preMin - r.postMin
        r.quietMin = quiet.filter { $0 }.count
        r.creditedMin = credited.count
        r.sleepEquivalentMin = ((P.restWeight * credited.reduce(0) { $0 + ratio[$1] }) * 10).rounded() / 10
        return r
    }

    // MARK: Explanations

    static func explain(_ m: [Minute], _ F: Features, _ n: Night, _ E: [Family: [Double]], bout: [Bool]) -> [String: String] {
        let T = m.count
        var out: [String: String] = [:]
        func clock(_ i: Int) -> String {
            let f = DateFormatter(); f.dateFormat = "HH:mm"
            return f.string(from: Date(timeIntervalSince1970: TimeInterval(m[min(max(i, 0), T - 1)].ts + (i >= T ? 60 : 0))))
        }
        func shift(_ fam: Family, _ t: Int) -> Double {
            guard let e = E[fam] else { return 0 }
            return mean(e[t..<min(T, t + 20)]) - mean(e[max(0, t - 20)..<t])
        }
        for (key, t, sign) in [("fellAsleep", n.onset, 1.0), ("woke", n.wake, -1.0)] {
            guard t > 0, t < T else { continue }
            let top = Family.allCases.filter { E[$0] != nil && sign * shift($0, t) > 0.05 }
                .sorted { sign * shift($0, t) > sign * shift($1, t) }.prefix(3)
            let verb = key == "fellAsleep" ? "Fell asleep" : "Woke for good"
            out[key] = "\(verb) \(clock(t)): " + (top.isEmpty ? "the signals changed only slightly"
                : top.map { name($0) }.joined(separator: ", ")) + (key == "fellAsleep" ? " settled." : " turned awake.")
        }
        if n.layDown > 0, n.layDown < T {
            out["layDown"] = (0..<n.layDown).contains(where: { bout[$0] })
                ? "Lay down \(clock(n.layDown)): the last walk before sleep ended."
                : "Lay down \(clock(n.layDown)): the strap came back on the wrist."
        }
        if n.up < T {
            out["gotUp"] = bout[n.up] ? "Got up \(clock(n.up)): the first walk after waking." : "Got up \(clock(n.up)): the strap came off the wrist."
        }
        for (k, r) in n.awakenings.enumerated() {
            let fams = Family.allCases.filter { E[$0] != nil }.sorted { mean(E[$0]![r]) < mean(E[$1]![r]) }.prefix(2)
            out["awake\(k)"] = "Awake \(clock(r.lowerBound))–\(clock(r.upperBound)): " + fams.map { name($0) }.joined(separator: " and ") + " said awake."
        }
        for (k, r) in n.naps.enumerated() {
            out["nap\(k)"] = "Nap \(clock(r.lowerBound))–\(clock(r.upperBound)) (\(r.count) min), kept apart from the night."
        }
        return out
    }

    static func name(_ f: Family) -> String {
        switch f {
        case .motion: "wrist movement"
        case .heart: "pulse"
        case .temp: "skin temperature"
        case .breath: "breathing"
        case .strap: "the strap's own reading"
        case .steps: "steps"
        case .phone: "phone use"
        }
    }

    // MARK: - Numeric helpers (numpy semantics)

    static func runs(_ mask: [Bool]) -> [Range<Int>] {
        var out: [Range<Int>] = [], i = 0
        while i < mask.count {
            if mask[i] { var j = i; while j < mask.count, mask[j] { j += 1 }; out.append(i..<j); i = j } else { i += 1 }
        }
        return out
    }

    /// Centred mean over `w` minutes of the finite values, `nan` with fewer than `minN`.
    static func rmean(_ a: [Double], _ w: Int, minN: Int = 1) -> [Double] {
        let n = a.count, h = w / 2
        var cv = [Double](repeating: 0, count: n + 1), cc = cv
        for i in 0..<n { cv[i + 1] = cv[i] + (a[i].isFinite ? a[i] : 0); cc[i + 1] = cc[i] + (a[i].isFinite ? 1 : 0) }
        return (0..<n).map { i in
            let lo = max(0, i - h), hi = min(n, i + h + 1)
            let k = cc[hi] - cc[lo]
            return k >= Double(minN) ? (cv[hi] - cv[lo]) / max(k, 1) : .nan
        }
    }

    static func rmedian(_ a: [Double], _ w: Int, minN: Int = 1) -> [Double] {
        let h = w / 2
        return (0..<a.count).map { i in
            let x = a[max(0, i - h)..<min(a.count, i + h + 1)].filter(\.isFinite)
            return x.count >= minN ? median(x) : .nan
        }
    }

    static func median(_ x: [Double]) -> Double { percentile(x, 50) }

    /// Linear-interpolation percentile, numpy's default.
    static func percentile(_ x: [Double], _ q: Double) -> Double {
        guard !x.isEmpty else { return .nan }
        let s = x.sorted(), pos = q / 100 * Double(s.count - 1)
        let lo = Int(pos.rounded(.down)), hi = min(lo + 1, s.count - 1)
        return s[lo] + (s[hi] - s[lo]) * (pos - Double(lo))
    }

    static func nanPercentile(_ x: [Double], _ q: Double) -> Double { percentile(x.filter(\.isFinite), q) }

    static func mean(_ x: ArraySlice<Double>) -> Double { x.isEmpty ? 0 : x.reduce(0, +) / Double(x.count) }
}

// MARK: - Minute table from the strap's samples

extension NightEvents {

    /// The minute table for `[from, to)` from the strap's banked samples, the same reductions the prototype was
    /// validated on (SleepFix `scripts/minute_table.py`, rounded to the same digits so a decode reads the same
    /// numbers). `phone` holds the intervals the phone was unlocked. Skin temperature is read in °C for the strap
    /// `family` (`skinTempCelsius`). With no step stream in the window steps stay unknown, never zero.
    public static func minutes(from: Int, to: Int, hr: [HRSample], gravity: [GravitySample],
                               band: [(ts: Int, state: Int)], steps: [StepSample], skinTemp: [SkinTempSample],
                               rr: [RRInterval], phone: [(start: Int, end: Int)] = [],
                               family: DeviceFamily = .whoop5) -> [Minute] {
        let n = max(0, (to - from) / 60)
        guard n > 0 else { return [] }
        func idx(_ ts: Int) -> Int? { let i = (ts - from) / 60; return ts >= from && i < n ? i : nil }
        var out = (0..<n).map { Minute(ts: from + 60 * $0) }

        var hrB = [[Double]](repeating: [], count: n)
        for s in hr { if let i = idx(s.ts) { hrB[i].append(Double(s.bpm)) } }
        var stB = [[Int]](repeating: [], count: n)
        for b in band { if let i = idx(b.ts) { stB[i].append(b.state) } }
        var tB = [[Double]](repeating: [], count: n)
        for t in skinTemp { if let i = idx(t.ts), let c = skinTempCelsius(raw: t.raw, family: family) { tB[i].append(c) } }
        var stepB = [[Double]](repeating: [], count: n), actB = [[Int]](repeating: [], count: n)
        var prev: Int? = nil
        let stepRows = steps.filter({ $0.ts >= from && $0.ts < to })
        for s in stepRows.sorted(by: { $0.ts < $1.ts }) {
            if let p = prev, let i = idx(s.ts) {
                let d = ((s.counter - p) % 65536 + 65536) % 65536
                stepB[i].append(Double(d < 1000 ? d : 0))
            }
            prev = s.counter
            if let a = s.activityClass, let i = idx(s.ts) { actB[i].append(a) }
        }
        var gB = [[(Double, Double, Double)]](repeating: [], count: n), dynB = [[Double]](repeating: [], count: n)
        var dangB = [[Double]](repeating: [], count: n)
        var pv: (Double, Double, Double)? = nil, pts = 0
        for g in gravity.filter({ $0.ts >= from && $0.ts < to }).sorted(by: { $0.ts < $1.ts }) {
            guard let u = unit(g.x, g.y, g.z) else { continue }
            if let i = idx(g.ts) {
                gB[i].append((g.x, g.y, g.z))
                if let d = g.dynAccel { dynB[i].append(d) }
                if let p = pv, g.ts - pts == 1 { dangB[i].append(angle(p, u)) }
            }
            pv = u; pts = g.ts
        }

        // R-R: one channel per minute (WHOOP 5 history, then the live copies), cleaned, as successive differences.
        // Minutes are keyed by floor((ts - from) / 60) here, edges included, so beats just outside the window
        // still feed the breathing estimate of the first and last minutes.
        func key(_ ts: Int) -> Int { Int((Double(ts - from) / 60).rounded(.down)) }
        let rrIn = rr.filter { $0.ts >= from - 120 && $0.ts < to + 120 }
        var channels = [Int: Set<Int>]()
        for b in rrIn { channels[key(b.ts), default: []].insert(b.srcChannel?.rawValue ?? -1) }
        let order = [5, 7, 6, -1, 8, 10, 9, 1, 2, 3, 4]
        let pick = channels.mapValues { chs in order.first(where: chs.contains) ?? chs.min()! }
        let chosen = rrIn.filter { pick[key($0.ts)] == ($0.srcChannel?.rawValue ?? -1) }
            .sorted { ($0.ts, $0.rrMs) < ($1.ts, $1.rrMs) }
        var rawCount = [Int: Int]()
        for b in chosen { rawCount[key(b.ts), default: 0] += 1 }
        let doubled = Set(rawCount.compactMap { i, c in
            (0..<n).contains(i) && pick[i] == -1 && !hrB[i].isEmpty
                && Double(c) > 1.45 * hrB[i].reduce(0, +) / Double(hrB[i].count) ? i : nil
        })
        let beats = cleanBeats(chosen.filter { !doubled.contains(key($0.ts)) }.map { ($0.ts, Double($0.rrMs)) })
        var rrB = [[Double]](repeating: [], count: n), sdB = [[Double]](repeating: [], count: n)
        for b in beats { if let i = idx(Int(b.t)) { rrB[i].append(b.rr) } }
        for k in 1..<max(beats.count, 1) where beats[k].run == beats[k - 1].run && abs(beats[k].rr - beats[k - 1].rr) <= 250 {
            if let i = idx(Int(beats[k].t)) { sdB[i].append(beats[k].rr - beats[k - 1].rr) }
        }

        var phoneMin = [Bool](repeating: false, count: n)
        for p in phone { for i in 0..<n where p.start < from + 60 * (i + 1) && p.end > from + 60 * i { phoneMin[i] = true } }

        var prevV: (Double, Double, Double)? = nil
        for i in 0..<n {
            var m = out[i]
            m.nSec = gB[i].count
            if !hrB[i].isEmpty { m.hrMean = round(hrB[i].reduce(0, +) / Double(hrB[i].count), 1) }
            if !stB[i].isEmpty {
                let c = Double(stB[i].count)
                m.stWake = round(Double(stB[i].filter { $0 == 0 }.count) / c, 2)
                m.stStill = round(Double(stB[i].filter { $0 == 1 }.count) / c, 2)
                m.stAsleep = round(Double(stB[i].filter { $0 == 2 }.count) / c, 2)
                m.stUp = round(Double(stB[i].filter { $0 == 3 }.count) / c, 2)
            }
            if !tB[i].isEmpty { m.skinTempC = round(fsum(tB[i]) / Double(tB[i].count), 2) }
            if !stepB[i].isEmpty || (!stepRows.isEmpty && !gB[i].isEmpty) { m.steps = stepB[i].reduce(0, +) }
            if !actB[i].isEmpty { m.walkSec = Double(actB[i].filter { $0 == 1 }.count) }
            if !dynB[i].isEmpty { m.dynMeanG = round(fsum(dynB[i]) / Double(dynB[i].count), 4) }
            if !dangB[i].isEmpty { m.gravPathDeg = round(fsum(dangB[i]), 1) }
            let v: (Double, Double, Double)? = gB[i].count >= 20
                ? unit(gB[i].reduce(0) { $0 + $1.0 }, gB[i].reduce(0) { $0 + $1.1 }, gB[i].reduce(0) { $0 + $1.2 }) : nil
            if let v, let p = prevV { m.oriChangeDeg = round(angle(p, v), 2) }
            prevV = v
            let pool = (max(0, i - 2)...min(n - 1, i + 2)).flatMap { sdB[$0] }
            if pool.count >= 40 { m.rmssd5mMs = round((fsum(pool.map { $0 * $0 }) / Double(pool.count)).squareRoot(), 1) }
            if rrB[i].count >= 20, let share = rsaPeakShare(beats, Double(m.ts - 30), Double(m.ts + 90)) { m.respPeakShare = round(share, 2) }
            m.phone = phoneMin[i]
            out[i] = m
        }
        return out
    }

    /// Rounds the exact binary value to `digits` decimals, as Python's `round` does: the prototype's numbers
    /// were written that way, so a half-way 65.45 (stored as 65.4500000000000028…) becomes 65.5 here too.
    static func round(_ x: Double, _ digits: Int) -> Double {
        Double(String(format: "%.\(digits)f", x)) ?? x
    }

    /// Neumaier-compensated sum, Python 3.12+'s `sum` of floats, which the prototype's tables were built with.
    static func fsum(_ x: [Double]) -> Double {
        var s = 0.0, c = 0.0
        for v in x {
            let t = s + v
            c += abs(s) >= abs(v) ? (s - t) + v : (v - t) + s
            s = t
        }
        return s + c
    }

    static func unit(_ x: Double, _ y: Double, _ z: Double) -> (Double, Double, Double)? {
        let n = (x * x + y * y + z * z).squareRoot()
        return n > 1e-9 ? (x / n, y / n, z / n) : nil
    }

    static func angle(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        acos(max(-1, min(1, a.0 * b.0 + a.1 * b.1 + a.2 * b.2))) * 180 / .pi
    }

    struct Beat { var t: Double; var rr: Double; var run: Int }

    /// Range and local-median rejection; beat times rebuilt by cumulative R-R, a gap starting a new run.
    static func cleanBeats(_ input: [(ts: Int, rr: Double)]) -> [Beat] {
        let beats = input.filter { $0.rr >= 300 && $0.rr <= 2000 }
        var out: [Beat] = [], run = 0, tPrev: Double? = nil
        for (i, b) in beats.enumerated() {
            let window = beats[max(0, i - 5)..<min(beats.count, i + 6)].map(\.rr)
            let med = median(window)
            if abs(b.rr - med) > 0.2 * med { run += 1; tPrev = nil; continue }
            let pred = tPrev.map { $0 + b.rr / 1000 }
            let t: Double
            if let p = pred, abs(p - Double(b.ts)) <= 2 { t = p } else {
                if pred != nil { run += 1 }
                t = Double(b.ts)
            }
            out.append(Beat(t: t, rr: b.rr, run: run))
            tPrev = t
        }
        return out
    }

    /// The share of tachogram power in the dominant 0.13–0.45 Hz breathing peak over `[t0, t1)`; nil when beats
    /// cover under 70 % of it or the peak sits on the band floor.
    static func rsaPeakShare(_ beats: [Beat], _ t0: Double, _ t1: Double) -> Double? {
        let pts = beats.filter { $0.t >= t0 && $0.t < t1 }
        guard pts.count >= 40 else { return nil }
        let gaps = zip(pts, pts.dropFirst()).filter { $1.t - $0.t < 2 }.count
        let cover = Double(gaps) * (pts.map(\.rr).reduce(0, +) / Double(pts.count)) / 1000
        guard cover >= 0.7 * (t1 - t0) else { return nil }
        let fs = 2.0, n = Int((t1 - t0) * 2)
        var xs: [Double] = [], j = 0
        for k in 0..<n {
            let t = t0 + Double(k) / fs
            while j + 1 < pts.count, pts[j + 1].t <= t { j += 1 }
            if j + 1 < pts.count, pts[j].t <= t {
                let a = pts[j], b = pts[j + 1]
                xs.append(b.t > a.t ? a.rr + (b.rr - a.rr) * (t - a.t) / (b.t - a.t) : a.rr)
            } else {
                xs.append(pts[j].rr)
            }
        }
        let m = xs.reduce(0, +) / Double(n)
        let kbar = Double(n - 1) / 2
        let num = xs.enumerated().reduce(0) { $0 + (Double($1.offset) - kbar) * ($1.element - m) }
        let den = max((0..<n).reduce(0) { $0 + pow(Double($1) - kbar, 2) }, 1)
        let slope = num / den
        let ys = xs.enumerated().map { k, x in
            (x - m - slope * (Double(k) - kbar)) * (0.5 - 0.5 * cos(2 * .pi * Double(k) / Double(n - 1)))
        }
        var best = 0.0, bestF: Double? = nil, tot = 0.0
        for fi in 12..<46 {
            let w = 2 * Double.pi * (Double(fi) / 100) / fs
            var c = 0.0, s = 0.0
            for (k, y) in ys.enumerated() { c += y * cos(w * Double(k)); s += y * sin(w * Double(k)) }
            let p = c * c + s * s
            tot += p
            if p > best { best = p; bestF = Double(fi) / 100 }
        }
        guard tot > 0, let f = bestF, f > 0.12 else { return nil }
        return best / tot
    }
}
