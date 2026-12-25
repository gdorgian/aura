import Foundation

/// Seeded, local scheduling. Random choices happen at event boundaries, never every frame.
/// No timers, background tasks, network access or stored user data are required.
public struct BiscuitBehaviorScheduler: Sendable {
    public struct Sample: Equatable, Sendable {
        public var eyeX = 0.0, eyeY = 0.0, lid = 1.0
        public var bodyX = 0.0, bodyY = 0.0, tilt = 0.0
        public var floatSeconds = 0.0, floatStrength = 1.0
        public var isQuiet = false
        public var blinkID: UInt64 = 0, gazeID: UInt64 = 0
        /// A clip Biscuit plays of its own accord, set on the one frame it starts.
        public var act: BiscuitAnimation?
    }
    struct Profile: Sendable {
        var blink: ClosedRange<Double> = 3.2...7.4
        var gaze: ClosedRange<Double> = 6.0...12.8
        var hold: ClosedRange<Double> = 0.55...1.25
        var attention: ClosedRange<Double> = 11...24
        var doubleChance = 0.12, gazeSize = 9.0, attitude = 0.7
        var close = 0.065, reopen = 0.19, downBias = 0.0
        var period = 6.4, amplitude = 0.9
        /// Gaps between breaths when the body only moves in breaths.
        var breath: ClosedRange<Double> = 14...22
        /// Gaps between the clips it plays unprompted, and the clips that suit the mood.
        var actGap: ClosedRange<Double> = 50...100
        var acts: [BiscuitAnimation] = [.lookAround, .think, .doubleBlink]
        var sleeping = false
        static func forMood(_ mood: BiscuitMood) -> Profile {
            var p = Profile()
            switch mood {
            case .curious, .playful, .listening, .surprised:
                p.gaze = 3.5...7.6; p.hold = 0.7...1.5; p.gazeSize = 11
                p.attitude = 1; p.doubleChance = 0.17; p.attention = 8...17; p.period = 5.8
                p.actGap = 40...80; p.acts = [.lookAround, .think, .bounce, .peek]
                // Svea's listening face keeps still for the wearer.
                if mood == .listening { p.acts = [] }
            case .happy, .delighted, .radiant, .affectionate:
                p.blink = 3.1...6.9; p.gaze = 5.8...11.4; p.doubleChance = 0.16
                p.attitude = 0.85; p.amplitude = 1; p.period = 6.0
                p.actGap = 45...90; p.acts = mood == .radiant ? [.celebrate, .bounce, .wink] : [.wink, .bounce, .wave]
            case .skeptical, .opinionated, .confident, .proud:
                p.blink = 4.2...8.8; p.gaze = 7...14; p.hold = 1.2...2.25
                p.attitude = 1.2; p.gazeSize = 8.5; p.doubleChance = 0.06; p.period = 7.0
                p.acts = mood == .skeptical || mood == .opinionated ? [.eyeRoll, .shrug, .peek] : [.nod, .wave, .lookAround]
            case .angry, .annoyed, .focused:
                p.blink = 4.5...9.2; p.gaze = 8...15; p.hold = 1.3...2.2
                p.gazeSize = 7; p.attitude = 0.8; p.amplitude = 0.65; p.period = 7.4
                // A temper or a crouch is the app's to play out.
                p.acts = []
            case .calm:
                p.blink = 6...11.5; p.gaze = 15...24; p.hold = 0.9...1.6
                p.gazeSize = 5; p.attitude = 0.35; p.doubleChance = 0.04
                p.attention = 20...35; p.amplitude = 0.5; p.period = 8.3; p.breath = 14...22
                p.actGap = 60...120; p.acts = [.lookAround, .stretch]
            case .sleepy:
                p.blink = 7...13; p.gaze = 19...30; p.hold = 0.9...1.7
                p.gazeSize = 3.5; p.attitude = 0.2; p.close = 0.13; p.reopen = 0.36
                p.doubleChance = 0.03; p.downBias = 3; p.amplitude = 0.35
                p.period = 9.0; p.attention = 30...45; p.breath = 10...16
                p.actGap = 35...70; p.acts = [.yawn, .stretch, .yawn]
            case .asleep:
                p.sleeping = true; p.amplitude = 0.22; p.period = 9.8; p.breath = 6...10
                p.acts = []
            case .sad, .worried, .embarrassed:
                p.blink = 4.5...9; p.gaze = 9...17; p.hold = 0.9...1.9
                p.downBias = 3; p.gazeSize = 6; p.attitude = 0.45; p.reopen = 0.25
                p.amplitude = 0.55; p.period = 7.8; p.attention = 16...29
                p.acts = mood == .embarrassed ? [.lookDown, .lookAround] : [.sigh, .lookDown]
            case .scared, .overwhelmed:
                p.blink = 2.8...6.3; p.gaze = 4.2...8.6; p.hold = 0.5...1.1
                p.gazeSize = 8; p.doubleChance = 0.22; p.attitude = 0.55
                p.amplitude = 0.55; p.period = 6.2
                p.acts = []
            case .neutral: break
            }
            return p
        }
    }
    struct Random: Sendable {
        var state: UInt64
        mutating func unit() -> Double {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return Double((z ^ (z >> 31)) >> 11) / 9007199254740992
        }
        mutating func value(_ r: ClosedRange<Double>) -> Double { r.lowerBound + unit() * (r.upperBound-r.lowerBound) }
    }
    struct Blink: Sendable {
        var start: Double, close: Double, open: Double, second: Double
        var id: UInt64
        var duration: Double { second + close + 0.025 + open }
    }
    struct Gaze: Sendable {
        var start: Double, hold: Double, x: Double, y: Double, attitude: Double
        var id: UInt64
        var duration: Double { 0.22 + hold + 0.46 + 0.14 }
    }
    /// The body moves only in breaths, with stillness between, instead of hovering without pause:
    /// what lets a Biscuit that never leaves the screen draw nothing most of the time.
    public var breathsOnly = false
    /// Plays a clip that suits the mood now and then, unprompted: a yawn when sleepy, a wink when happy.
    /// Each one left unanswered stretches the wait for the next, so an ignored Biscuit settles down.
    public var acts = false { didSet { if acts != oldValue { needsArming = true } } }
    /// Stretches (above 1) or shortens (below 1) the waits between those clips: the wearer's liveliness.
    public var actPace = 1.0 { didSet { if actPace != oldValue { needsArming = true } } }
    private var blinkRandom: Random, gazeRandom: Random, attentionRandom: Random, breathRandom: Random
    private var actRandom: Random
    private var nextAct = Double.infinity, unanswered = 0
    private var nextBreath: Double?, breathStart = -Double.infinity
    private let breathLength = 2.8
    private var blink: Blink?, gaze: Gaze?
    private var nextBlink = 0.0, nextGaze = 0.0, nextAttention = 0.0
    private var attentionStart = -Double.infinity, attentionSign = 1.0
    private var blinkCount: UInt64 = 0, gazeCount: UInt64 = 0
    private var profile = Profile(), lastMood: BiscuitMood?
    private var lastTime = -Double.infinity, needsArming = true
    private var wasEnabled: Bool?
    private var quietUntil = 0.0, interruptionAt = -Double.infinity
    private var interrupted = Sample(), lastSample = Sample()
    private var floatAnchorTime = 0.0, floatAnchorPhase = 0.0
    private var oldFrequency = 1.0/6.4, frequency = 1.0/6.4
    private var oldAmplitude = 0.9, amplitude = 0.9
    private let phaseOffset: Double

    public init(seed: UInt64) {
        blinkRandom = Random(state: seed ^ 0xA0761D6478BD642F)
        gazeRandom = Random(state: seed ^ 0xE7037ED1A0B428DB)
        attentionRandom = Random(state: seed ^ 0x8EBC6AF09C88C6E3)
        breathRandom = Random(state: seed ^ 0x589965CC75374CC3)
        actRandom = Random(state: seed ^ 0x1D8E4E27C47D124F)
        phaseOffset = Double(seed % 10007) / 10007 * 2 * .pi
    }
    /// A frugal Biscuit glances less often; it still blinks at the usual rate, which carries the life.
    private var gazeSpacing: Double { breathsOnly ? 1.8 : 1 }
    private func smooth(_ t: Double) -> Double { let x = min(1,max(0,t)); return x*x*(3-2*x) }
    private func floatPhase(at t: Double) -> Double {
        let d = max(0,t-floatAnchorTime), ramp = 1.2, u = min(d,ramp)
        let integral = oldFrequency*u + (frequency-oldFrequency)*(u*u*u/(ramp*ramp)-0.5*u*u*u*u/(ramp*ramp*ramp))
        let slowVariation = 0.045*(sin(t/13+phaseOffset)-sin(floatAnchorTime/13+phaseOffset))
        return floatAnchorPhase + integral + max(0,d-ramp)*frequency + slowVariation
    }
    private func floatAmplitude(at t: Double) -> Double {
        oldAmplitude + (amplitude-oldAmplitude)*smooth((t-floatAnchorTime)/1.2)
    }
    /// Delays autonomous behavior after a gesture. Times use the same elapsed clock as sample().
    public mutating func noteInteraction(at time: Double, until end: Double) {
        guard time.isFinite, end.isFinite else { return }
        if time >= quietUntil {
            interrupted = lastSample; interruptionAt = time
        }
        quietUntil = max(quietUntil,max(time,end))
        blink = nil; gaze = nil; attentionStart = -.infinity; needsArming = true
        unanswered = 0
    }
    /// Holds the eyes still while a clip Biscuit chose itself plays, without counting as attention.
    public mutating func noteAct(at time: Double, until end: Double) {
        let count = unanswered
        noteInteraction(at: time, until: end)
        unanswered = count
    }
    private mutating func arm(at t: Double) {
        nextBlink = t + blinkRandom.value(profile.blink) * 0.7
        nextGaze = t + gazeRandom.value(profile.gaze) * gazeSpacing
        // Tilts of attention are left to the full-time Biscuit; glances carry the frugal one.
        nextAttention = breathsOnly ? .infinity : t + attentionRandom.value(profile.attention)
        nextAct = acts && !profile.acts.isEmpty
            ? t + actRandom.value(profile.actGap) * actPace * min(3, 1 + 0.5 * Double(unanswered)) : .infinity
        needsArming = false
    }
    /// Supply elapsed seconds, the current mood, and whether autonomous eyes may move.
    /// Calls are synchronous and deterministic for a seed and the same input history.
    public mutating func sample(at requestedTime: Double, mood: BiscuitMood, enabled: Bool = true) -> Sample {
        guard requestedTime.isFinite else { return lastSample }
        let t = max(0,max(requestedTime,lastTime.isFinite ? lastTime : 0))
        let gap = lastTime.isFinite ? t-lastTime : 0
        if lastMood != mood {
            let initial = lastMood == nil
            let phase = floatPhase(at:t), amp = floatAmplitude(at:t)
            let blend = smooth((t-floatAnchorTime)/1.2)
            oldFrequency += (frequency-oldFrequency)*blend
            profile = .forMood(mood); frequency = 1/profile.period
            oldAmplitude = initial ? profile.amplitude : amp; amplitude = profile.amplitude
            if initial {oldFrequency = frequency}
            floatAnchorPhase = phase; floatAnchorTime = t
            lastMood = mood; noteInteraction(at:t,until:t+0.6)
        }
        if gap > 2.5, !breathsOnly {
            // Returning to the foreground never replays a backlog of missed gestures.
            noteInteraction(at:t,until:t+0.8)
        }
        if wasEnabled == false && enabled { noteInteraction(at:t,until:t+0.6) }
        wasEnabled = enabled
        lastTime = t
        var out = Sample()
        out.floatSeconds = floatPhase(at:t)*6.1
        out.floatStrength = floatAmplitude(at:t)*(0.90+0.10*sin(t/19+phaseOffset))
        if breathsOnly {
            if nextBreath == nil { nextBreath = t + breathRandom.value(2...5) }
            while let next = nextBreath, t >= next {
                breathStart = next
                nextBreath = next + breathLength + breathRandom.value(profile.breath)
            }
            let age = t - breathStart
            let rise = age >= 0 && age < breathLength ? sin(.pi * age / breathLength) : 0
            out.floatStrength *= rise * rise
        }
        let quiet = !enabled || profile.sleeping || t < quietUntil
        if quiet {
            out.isQuiet = true
            let fade = enabled && !profile.sleeping ? 1-smooth((t-interruptionAt)/0.14) : 0
            out.eyeX = interrupted.eyeX*fade; out.eyeY = interrupted.eyeY*fade
            out.bodyX = interrupted.bodyX*fade; out.bodyY = interrupted.bodyY*fade
            out.tilt = interrupted.tilt*fade
            out.floatStrength *= t < quietUntil && !profile.sleeping ? 0.42+0.58*(1-smooth((t-interruptionAt)/0.28)) : 1
            blink = nil; gaze = nil; attentionStart = -.infinity; needsArming = true
            lastSample = out; return out
        }
        if needsArming { arm(at:quietUntil) }
        // Each lane owns its PRNG; frame cadence cannot reorder random choices.
        while t >= nextBlink {
            blinkCount &+= 1
            let doubleBlink = blinkRandom.unit() < profile.doubleChance
            let b = Blink(start:nextBlink,close:profile.close*blinkRandom.value(0.88...1.12),open:profile.reopen*blinkRandom.value(0.88...1.15),second:doubleBlink ? blinkRandom.value(0.31...0.43) : 0,id:blinkCount)
            blink = b
            let quietMultiplier = blinkRandom.unit() < 0.12 ? 1.5 : 1
            nextBlink = b.start+b.duration+blinkRandom.value(profile.blink)*quietMultiplier
        }
        while t >= nextGaze {
            gazeCount &+= 1
            let direction = gazeRandom.unit() < 0.5 ? -1.0 : 1.0
            let x = direction*profile.gazeSize*gazeRandom.value(0.65...1)
            let y = profile.downBias+gazeRandom.value(-3...2.5)
            let g = Gaze(start:nextGaze,hold:gazeRandom.value(profile.hold),x:x,y:y,attitude:profile.attitude,id:gazeCount)
            gaze = g
            let multiplier = gazeRandom.unit() < 0.18 ? 1.45 : 1
            nextGaze = g.start+g.duration+gazeRandom.value(profile.gaze)*multiplier*gazeSpacing
        }
        while t >= nextAttention {
            attentionStart = nextAttention
            attentionSign = attentionRandom.unit() < 0.5 ? -1 : 1
            nextAttention += 1.8+attentionRandom.value(profile.attention)
        }
        if let b = blink, t <= b.start+b.duration {
            func pulse(_ age: Double) -> Double {
                if age < 0 || age > b.close+0.025+b.open { return 0 }
                if age < b.close { return smooth(age/b.close) }
                if age < b.close+0.025 { return 1 }
                return 1-smooth((age-b.close-0.025)/b.open)
            }
            let age = t-b.start
            out.lid = max(0.055,1-max(pulse(age),b.second>0 ? pulse(age-b.second) : 0))
            out.blinkID = b.id
        }
        if let g = gaze, t <= g.start+g.duration {
            let age = t-g.start
            let eye = smooth(age/0.20)*(1-smooth((age-0.22-g.hold)/0.35))
            let follow = smooth((age-0.11)/0.25)*(1-smooth((age-0.22-g.hold)/0.46))
            out.eyeX = g.x*eye; out.eyeY = g.y*eye
            out.bodyX = g.x*0.14*follow*g.attitude
            out.bodyY = -0.6*follow*g.attitude
            out.tilt = g.x*0.0042*follow*g.attitude
            out.gazeID = g.id
        }
        if t >= nextAct {
            // Twice ignored, it gets restless: a stretch or a shrug instead.
            let restless: [BiscuitAnimation] = profile.acts.contains(.yawn) ? [.stretch] : [.stretch, .shrug]
            let pool = unanswered >= 2 && unanswered % 2 == 0 ? restless : profile.acts
            out.act = pool[min(pool.count - 1, Int(actRandom.unit() * Double(pool.count)))]
            unanswered += 1
            nextAct = t + actRandom.value(profile.actGap) * actPace * min(3, 1 + 0.5 * Double(unanswered))
        }
        let a = t-attentionStart
        if a >= 0 && a < 1.8 {
            let e = smooth(a/0.38)*(1-smooth((a-0.95)/0.7))*(out.gazeID == 0 ? 1 : 0.25)
            out.tilt += attentionSign*0.020*e*profile.attitude
        }
        // Smoothly restore floating amplitude after the post-interaction quiet interval.
        out.floatStrength *= 0.42+0.58*smooth((t-quietUntil)/1.4)
        lastSample = out
        return out
    }
    /// Whether anything this scheduler drives is mid-motion at `t`: a blink, a glance, a tilt of
    /// attention, a breath, or the settling after a gesture.
    public func isMoving(at t: Double) -> Bool {
        isMovingQuickly(at: t) || (breathsOnly && (nextBreath == nil || t - breathStart < breathLength))
    }
    /// Motion that needs full frame rate: everything but a breath, which is slow enough for half.
    public func isMovingQuickly(at t: Double) -> Bool {
        if breathsOnly {
            // The frugal Biscuit holds still through the quiet after a clip or a touch once the eyes have
            // settled (0.3 s): nothing else moves then, and the clip itself is the controller's to report.
            if t < interruptionAt + 0.3 { return true }
            if t < quietUntil { return false }
        } else if t < quietUntil + 0.3 { return true }
        if needsArming, !profile.sleeping { return true }
        if let b = blink, t <= b.start + b.duration { return true }
        if let g = gaze, t <= g.start + g.duration { return true }
        if t - attentionStart >= 0, t - attentionStart < 1.8 { return true }
        return false
    }
    /// When the next autonomous motion begins, on the same elapsed clock as sample().
    public func nextEvent(after t: Double) -> Double {
        var next = breathsOnly ? (nextBreath ?? t) : Double.infinity
        if !profile.sleeping {
            // Lanes waiting to be armed are stale: the next beat is the end of the quiet, which arms them.
            next = needsArming ? min(next, max(t, quietUntil)) : min(next, nextBlink, nextGaze, nextAttention, nextAct)
        }
        return max(t, next)
    }
}
