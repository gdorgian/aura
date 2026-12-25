import Observation
import SwiftUI

@MainActor
@Observable
public final class BiscuitController {
    /// The mood the app sets. A poked Biscuit shows its own grumpiness over it for a while.
    public var mood: BiscuitMood { didSet { if mood != oldValue { stirred(); moodArrived() } } }
    public var outfits: Set<BiscuitOutfit> { didSet { previousOutfits = oldValue; outfitStart = now; if outfits != oldValue { stirred() } } }
    public var bodyColor: BiscuitColor { didSet { previousColor = oldValue; colorStart = now; if bodyColor != oldValue { stirred() } } }
    public var isGhost = false { didSet { ghostStart = now; if isGhost != oldValue { stirred() } } }
    public var eyeStyle: BiscuitEyeStyle = .biscuit { didSet { if eyeStyle != oldValue { stirred() } } }
    public var cloudMotion = true
    public var floats = true
    public var looksAround = true
    /// Biscuit plays clips of its own: one that suits the mood every minute or so while left alone, and
    /// one as a new mood arrives (a yawn going sleepy, a nod going proud). Off where the app scripts it.
    public var actsOnItsOwn: Bool {
        get { scheduler.acts }
        set { scheduler.acts = newValue }
    }
    /// How easily pokes make it cross.
    public var temper: BiscuitTemper {
        get { touch.temper }
        set { touch.temper = newValue }
    }
    /// How often it acts on its own.
    public var liveliness: BiscuitLiveliness {
        get { BiscuitLiveliness(pace: scheduler.actPace) }
        set { scheduler.actPace = newValue.pace }
    }
    /// What it keeps on between moments; the app sets it. Drawn still.
    public var look: BiscuitLook? { didSet { if look != oldValue { stirred() } } }
    /// Its water is behind: a paler, drier coat.
    public var parched = false { didSet { if parched != oldValue { stirred() } } }
    public var visible = true { didSet { visibilityStart = now; if visible != oldValue { stirred() } } }
    /// Draws only while something moves (a blink, a glance, a breath, a reaction) and holds the
    /// last pose between, for a Biscuit that stays on screen all day, such as the tab bar's.
    public let frugal: Bool
    /// The whole pebble, or a close-up on the face for small placements.
    public let framing: BiscuitFraming
    /// Bumped by anything that starts motion, so a view that has gone still (frugal, Low Power Mode,
    /// Reduce Motion) draws again.
    public private(set) var stir = 0
    public var isPaused = false {
        didSet {
            if isPaused && !oldValue { pausedAt = clock() }
            if !isPaused && oldValue, let pausedAt {
                let delta = clock().timeIntervalSince(pausedAt)
                origin = origin.addingTimeInterval(delta)
                ghostStart = ghostStart.addingTimeInterval(delta)
                shownStart = shownStart.addingTimeInterval(delta)
                outfitStart = outfitStart.addingTimeInterval(delta)
                colorStart = colorStart.addingTimeInterval(delta)
                visibilityStart = visibilityStart.addingTimeInterval(delta)
                if let now = playing { playing = (now.moment, now.started.addingTimeInterval(delta), now.ends?.addingTimeInterval(delta)) }
                if var active = request { active.started = active.started.addingTimeInterval(delta); request = active }
                self.pausedAt = nil
            }
        }
    }
    public private(set) var lastAnimation: BiscuitAnimation = .idle
    @ObservationIgnored private var ghostStart = Date.distantPast
    /// The mood on screen and the one it is blending from.
    @ObservationIgnored private var shownMood: BiscuitMood
    @ObservationIgnored private var shownPrevious: BiscuitMood
    @ObservationIgnored private var shownStart = Date.distantPast
    /// Each mood's still pose, built the first time it is shown.
    @ObservationIgnored private var moodPoses: [BiscuitMood: [VectorObject]] = [:]
    @ObservationIgnored private var previousOutfits: Set<BiscuitOutfit>
    @ObservationIgnored private var previousColor: BiscuitColor
    @ObservationIgnored private var outfitStart = Date.distantPast
    @ObservationIgnored private var colorStart = Date.distantPast
    @ObservationIgnored private var visibilityStart = Date()
    @ObservationIgnored private var origin = Date()
    @ObservationIgnored private var pausedAt: Date?
    @ObservationIgnored private var request: Request?
    /// The clip a newer one interrupted, faded out under it instead of cut.
    @ObservationIgnored private var interrupted: (request: Request, at: Date)?
    /// The moment under way: when it began, and when it is over (never, for one that is held).
    @ObservationIgnored private var playing: (moment: BiscuitMoment, started: Date, ends: Date?)?
    /// What that moment puts around Biscuit in the pose just worked out.
    @ObservationIgnored private(set) var props: BiscuitProps?
    @ObservationIgnored private var touch = BiscuitTouchLayer()
    /// Called with each reaction to a finger, for the app's haptics.
    @ObservationIgnored public var onReaction: ((BiscuitReaction) -> Void)?
    @ObservationIgnored private var scheduler: BiscuitBehaviorScheduler
    private let clock: () -> Date
    /// Scroll travel since the last reaction, the direction that reaction went, and when scrolling last moved.
    @ObservationIgnored private var scrollTravel = 0.0
    @ObservationIgnored private var scrollDirection = 0.0
    @ObservationIgnored private var lastScrollAt = Date.distantPast
    /// When a touch last made the haze bloom.
    @ObservationIgnored private var bloomStart = Date.distantPast
    /// How many scroll reactions have played, for tests.
    @ObservationIgnored private(set) var debugScrollReactions = 0
    private var now: Date { pausedAt ?? clock() }
    private struct Request {
        let name: String
        var started: Date
        func age(at date: Date) -> Double { max(0,date.timeIntervalSince(started)) }
    }

    public init(mood: BiscuitMood = .neutral, outfits: Set<BiscuitOutfit> = [], bodyColor: BiscuitColor = .resting,
                appearsOnStart: Bool = true, frugal: Bool = false, framing: BiscuitFraming = .body,
                behaviorSeed: UInt64? = nil, clock: @escaping () -> Date = Date.init) {
        self.clock = clock
        self.frugal = frugal
        self.framing = framing
        scheduler = BiscuitBehaviorScheduler(seed: behaviorSeed ?? UInt64.random(in: .min ... .max))
        scheduler.breathsOnly = frugal
        origin = clock(); visibilityStart = origin
        self.mood = mood; shownMood = mood; shownPrevious = mood
        self.outfits = outfits; previousOutfits = outfits
        self.bodyColor = bodyColor; previousColor = bodyColor
        if !appearsOnStart { visibilityStart = .distantPast }
        // A drifting cloud never rests, so a frugal Biscuit holds it where it is.
        if frugal { cloudMotion = false }
    }
    public func play(_ animation: BiscuitAnimation) {
        defer { stirred() }
        let date = now
        lastAnimation = animation
        let duration = (try? BiscuitScene.result.get()).flatMap { $0.seconds(of: animation.rawValue) } ?? 0.8
        scheduler.noteInteraction(at:max(0,date.timeIntervalSince(origin)), until:max(0,date.timeIntervalSince(origin))+duration+0.8)
        switch animation {
        case .appear: visible = true; visibilityStart = date
        case .hide: visible = false; visibilityStart = date
        case .idle: request = nil; floats = true
        default:
            if let active = request { interrupted = (active, date) }
            request = Request(name:animation.rawValue,started:date)
        }
    }
    // MARK: Moments

    /// The moment under way or held.
    public var moment: BiscuitMoment? { playing?.moment }

    /// Plays a moment in place of any other. One that `holds` stays until `endMoment()`.
    public func perform(_ moment: BiscuitMoment) {
        let date = now
        playing = (moment, date, moment.holds ? nil : date.addingTimeInterval(moment.seconds))
        let t = max(0, date.timeIntervalSince(origin))
        scheduler.noteAct(at: t, until: t + moment.seconds + 0.3)
        stirred()
    }

    /// Lets go of the moment: what it wears fades and the body eases back.
    public func endMoment() {
        guard let current = playing else { return }
        let end = now.addingTimeInterval(Self.letGo)
        playing = (current.moment, current.started, min(end, current.ends ?? end))
        stirred()
    }

    private static let letGo = 0.35

    /// How far into its moment Biscuit is at `date`, and how much of it is left to show.
    private func moment(at date: Date, reducedMotion: Bool) -> (moment: BiscuitMoment, t: Double, mix: Double)? {
        guard let playing, playing.ends.map({ date < $0 }) ?? true else { return nil }
        if reducedMotion { return (playing.moment, playing.moment.still, 1) }
        let age = max(0, date.timeIntervalSince(playing.started))
        let t = playing.moment.holds ? min(age, playing.moment.seconds) : age
        // What it goes on wearing does not fade out only to come back.
        if let look, playing.moment.leaves == look { return (playing.moment, t, 1) }
        return (playing.moment, t, playing.ends.map { min(1, max(0, $0.timeIntervalSince(date) / Self.letGo)) } ?? 1)
    }

    // MARK: Touch

    /// A finger landed at `point` in a view of `size`. The eyes go to it first; the body dents and leans away.
    public func touchBegan(at point: CGPoint, in size: CGSize) {
        bloomStart = now
        guard let (u, v) = bodyOffset(point, in: size) else { return }
        touch.began(u: u, v: v, at: now)
        noteInteraction(seconds: 1.2)
        stirred()
    }

    public func touchMoved(to point: CGPoint, in size: CGSize) {
        guard touch.isActive, let (u, v) = bodyOffset(point, in: size) else { return }
        guard touch.moved(u: u, v: v, at: now) else { return }
        // Stroked: hearts for as long as it goes on, and a little after.
        let until = now.addingTimeInterval(1.1)
        if let playing, playing.moment == .purr { self.playing = (.purr, playing.started, until) }
        else if playing?.moment != .tucked { playing = (.purr, now, until) }
        onReaction?(.purr)
        stirred()
    }

    /// The finger lifted. A short tap gets a reaction for where it landed and how many came before it;
    /// a touch the system `cancelled` only lets go.
    public func touchEnded(cancelled: Bool = false) {
        let (reaction, clip) = touch.ended(at: now, tapped: !cancelled)
        if let clip { play(clip) }
        if let reaction { onReaction?(reaction) }
        noteInteraction(seconds: 1.6)
        stirred()
    }

    /// A poke with no finger position, for VoiceOver: a tickle on the side.
    public func poke() {
        touchBegan(at: CGPoint(x: 1, y: 0.55), in: CGSize(width: 1, height: 1))
        touchEnded()
    }

    /// The finger's offset from Biscuit's centre, about −1…1 across the body.
    private func bodyOffset(_ point: CGPoint, in size: CGSize) -> (Double, Double)? {
        let scale = min(size.width, size.height) / 320 * framing.zoom
        guard scale > 0 else { return nil }
        let x = (point.x - size.width / 2) / scale
        let y = (point.y - size.height / 2) / scale - 8
        return (Double(x) / 90, Double(y) / 80)
    }

    /// A coat gone dry: half its colour, no lighter than it was, so the cream eyes keep their contrast.
    private static func pale(_ argb: Double) -> Double {
        let bits = UInt32(argb)
        let rgb = [16, 8, 0].map { Double((bits >> UInt32($0)) & 255) }
        let grey = 0.3 * rgb[0] + 0.59 * rgb[1] + 0.11 * rgb[2]
        let c = rgb.map { UInt32((grey + ($0 - grey) * 0.45).rounded()) }
        return Double(0xFF000000 | c[0] << 16 | c[1] << 8 | c[2])
    }

    private func stirred() { stir &+= 1 }

    /// Waits for the mood a poke left behind to run out, then has the view draw again. For a view that
    /// is otherwise still (Low Power Mode, Reduce Motion): without it the face stays cross.
    public func redrawWhenMoodLapses() async {
        guard let lapse = [touch.nextChange(after: now), playing?.ends].compactMap({ $0 }).filter({ $0 > now }).min() else { return }
        try? await Task.sleep(for: .seconds(max(0, lapse.timeIntervalSince(now)) + 0.05))
        guard !Task.isCancelled else { return }
        stir &+= 1
    }

    /// The clip playing now, for tests.
    var debugClip: String? { request?.name }

    /// The clip that greets a mood the app has just set. Moods the app plays out itself (a temper,
    /// a crouch, a surprise) have none.
    private static func arrival(of mood: BiscuitMood) -> BiscuitAnimation? {
        switch mood {
        case .sleepy, .asleep: .yawn
        case .worried, .sad: .sigh
        case .proud, .confident: .nod
        case .radiant: .celebrate
        case .happy, .delighted, .playful: .bounce
        case .curious: .think
        case .skeptical: .eyeRoll
        default: nil
        }
    }

    /// Plays the new mood's clip once the face has turned, unless a finger or another clip has Biscuit.
    private func moodArrived() {
        let date = now
        guard actsOnItsOwn, visible, date.timeIntervalSince(visibilityStart) > 1.5,
              request == nil, playing == nil, touch.isSettled, touch.moodOverride(at: date) == nil,
              let clip = Self.arrival(of: mood),
              let seconds = (try? BiscuitScene.result.get())?.artboard.animation(named: clip.rawValue)?.seconds else { return }
        let start = date.addingTimeInterval(0.28)
        request = Request(name: clip.rawValue, started: start)
        let t = max(0, date.timeIntervalSince(origin))
        scheduler.noteAct(at: t, until: t + 0.28 + seconds + 0.8)
    }

    // MARK: Frugal drawing

    /// Whether anything is mid-motion at `date`: a clip, a touch spring, a blend between moods,
    /// outfits or coats, an entrance, or the scheduler's blinks, glances and breaths.
    public func isMoving(at date: Date) -> Bool {
        isMovingQuickly(at: date) || scheduler.isMoving(at: max(0, (pausedAt ?? date).timeIntervalSince(origin)))
    }

    /// Motion that needs the full frame rate; a breath alone runs at half.
    public func isMovingQuickly(at date: Date) -> Bool {
        let date = pausedAt ?? date
        if request != nil || interrupted != nil || !touch.isSettled { return true }
        if let playing, playing.ends != nil || date.timeIntervalSince(playing.started) < playing.moment.seconds { return true }
        if shouldShow(at: date) != shownMood { return true }
        let scene = try? BiscuitScene.result.get()
        func length(_ clip: String, _ fallback: Double) -> Double { scene?.artboard.animation(named: clip)?.seconds ?? fallback }
        let blends: [(Date, Double)] = [(shownStart, 0.3), (outfitStart, 0.2), (colorStart, 0.45),
                                        (ghostStart, length(isGhost ? "aura_veil_on" : "aura_veil_off", 1.2)),
                                        (visibilityStart, length(visible ? "aura_arrive" : "aura_depart", 1.2))]
        if blends.contains(where: { date.timeIntervalSince($0.0) < $0.1 }) { return true }
        return scheduler.isMovingQuickly(at: max(0, date.timeIntervalSince(origin)))
    }

    /// When the next motion starts if nothing touches Biscuit before then.
    public func nextBeat(after date: Date) -> Date {
        let date = pausedAt ?? date
        var next = origin.addingTimeInterval(scheduler.nextEvent(after: max(0, date.timeIntervalSince(origin))))
        if let change = touch.nextChange(after: date), change < next { next = change }
        return next
    }

    /// The mood for the face at `date`: a poke's grumpiness, then the moment's, then the app's.
    private func shouldShow(at date: Date, reducedMotion: Bool = false) -> BiscuitMood {
        if let poked = touch.moodOverride(at: date) { return poked }
        return moment(at: date, reducedMotion: reducedMotion).flatMap { $0.moment.mood(at: $0.t) } ?? mood
    }

    private func noteInteraction(seconds: Double) {
        let t = max(0, now.timeIntervalSince(origin))
        scheduler.noteInteraction(at: t, until: t + seconds)
    }

    /// Scroll offset difference in points: positive looks down, negative looks up.
    /// Repeated events hold the glance; releasing the scroll lets the reaction settle.
    /// Reacts once each time scrolling turns: after 20 pt of travel in a new direction, Biscuit plays that
    /// direction's clip once and stays quiet until the scroll turns again. A pause of 2 s starts afresh.
    public func reactToScroll(delta: Double) {
        guard delta.isFinite, delta != 0 else {return}
        let date = now
        if date.timeIntervalSince(lastScrollAt) > 2 { scrollTravel = 0; scrollDirection = 0 }
        lastScrollAt = date
        scrollTravel += delta
        guard abs(scrollTravel) >= 20 else {return}
        let direction: Double = scrollTravel > 0 ? 1 : -1
        scrollTravel = 0
        guard direction != scrollDirection else {return}
        scrollDirection = direction
        debugScrollReactions += 1
        play(direction > 0 ? .scrollDown : .scrollUp)
    }
    func pose(at date: Date, reducedMotion: Bool) -> [VectorObject] {
        guard let scene = try? BiscuitScene.result.get() else { return [] }
        let date = pausedAt ?? date
        let elapsed = max(0, date.timeIntervalSince(origin))
        if let active = request, let seconds = scene.seconds(of: active.name), active.age(at:date) > seconds { request = nil }
        if let faded = interrupted, date.timeIntervalSince(faded.at) > 0.18 { interrupted = nil }
        if let ends = playing?.ends, date >= ends { playing = nil }
        let current = moment(at: date, reducedMotion: reducedMotion)
        let effective = shouldShow(at: date, reducedMotion: reducedMotion)
        if effective != shownMood {
            shownPrevious = shownMood; shownMood = effective; shownStart = date
        }
        func progress(_ start: Date, _ seconds: Double) -> Double {
            if reducedMotion { return 1 }
            let t = min(1, max(0, date.timeIntervalSince(start) / seconds))
            return t * t * (3 - 2 * t)
        }
        // A mood's pose is fixed art: built once, then only copied each frame.
        func moodPose(_ mood: BiscuitMood) -> [VectorObject] {
            if let cached = moodPoses[mood] { return cached }
            var objects = scene.artboard.objects
            scene.apply("aura_eye_base", to: &objects)
            scene.applyMood(mood, to: &objects)
            moodPoses[mood] = objects
            return objects
        }
        var objects = moodPose(shownMood)
        let blend = progress(shownStart, 0.24)
        if blend < 1 {
            let old = moodPose(shownPrevious)
            for i in objects.indices {
                for (key, value) in objects[i].values {
                    let previous = old[i].values[key] ?? value
                    objects[i].values[key] = key == "colorValue"
                        ? PersonalityTimeline.colorLerp(previous, value, blend)
                        : previous + (value - previous) * blend
                }
            }
        }
        scene.apply(isGhost ? "aura_veil_on" : "aura_veil_off",
                    seconds: reducedMotion ? .greatestFiniteMagnitude : max(0, date.timeIntervalSince(ghostStart)), to: &objects)
        let thinkAge = request.flatMap { $0.name == BiscuitAnimation.think.rawValue ? $0.age(at: date) : nil }
        scene.applyEyes(eyeStyle, mood: shownMood, thinkAge: reducedMotion ? nil : thinkAge, objects: &objects)
        let outfitMix = progress(outfitStart, 0.16)
        for outfit in BiscuitOutfit.allCases {
            scene.apply("aura_outfit_" + outfit.rawValue + (previousOutfits.contains(outfit) ? "_on" : "_off"), to: &objects)
            scene.apply("aura_outfit_" + outfit.rawValue + (outfits.contains(outfit) ? "_on" : "_off"), mix: outfitMix, to: &objects)
        }
        let motion = current.map { BiscuitMotion($0.moment, at: $0.t) }
        let kept = look.flatMap { look in current.map { look.yields(to: $0.moment) } ?? false ? nil : look }
        var dry = PersonalityTimeline.colorLerp(previousColor.argb, bodyColor.argb, progress(colorStart, 0.4))
        if parched { dry = Self.pale(dry) }
        let coat = PersonalityTimeline.colorLerp(dry, 0xFF0E2A3C, 0.3 * (motion?.wet ?? 0) * (current?.mix ?? 0))
        scene.tint(coat, objects: &objects)
        // The big Biscuits breathe their rim and bloom on a touch; the tab bar's rim stays still to save battery.
        let bloomAge = date.timeIntervalSince(bloomStart)
        let bloom = frugal || reducedMotion || bloomAge < 0 || bloomAge > 1.8 ? 0
            : bloomAge < 0.5 ? sin(.pi / 2 * bloomAge / 0.5) : 0.5 + 0.5 * cos(.pi * (bloomAge - 0.5) / 1.3)
        let breath = frugal || reducedMotion ? 0.5 : 0.5 + 0.5 * sin(2 * .pi * elapsed / 7)
        scene.frame(framing, objects: &objects)
        if !reducedMotion {
            if cloudMotion { scene.apply("aura_cloud_drift", seconds: elapsed, loop: true, to: &objects) }
            // The living edge is for the big Biscuits; the tab bar's outline stays still to save battery.
            if !frugal { scene.breatheOutline(at: elapsed, objects: &objects) }
            let behavior = scheduler.sample(at:elapsed,mood:shownMood,enabled:looksAround && visible && !touch.isActive)
            // A clip of its own, only into a quiet moment. Set directly: this runs while the view draws.
            if let act = behavior.act, request == nil, interrupted == nil, playing == nil,
               let seconds = scene.seconds(of: act.rawValue) {
                request = Request(name: act.rawValue, started: date)
                scheduler.noteAct(at: elapsed, until: elapsed + seconds + 0.8)
            }
            if let announced = touch.step(to: date) { onReaction?(announced) }
            if floats {scene.apply("aura_hover",seconds:behavior.floatSeconds,loop:true,mix:behavior.floatStrength,to:&objects)}
            if let names = scene.bindings.nameToObject["Noop Aura"] {
                func add(_ node:String,_ property:String,_ value:Double) {
                    if let id = names[node] {objects[id].values[property,default:0] += value}
                }
                func multiply(_ node:String,_ property:String,_ value:Double) {
                    if let id = names[node] {objects[id].values[property,default:1] *= value}
                }
                add("Aura gaze","x",behavior.eyeX); add("Aura gaze","y",behavior.eyeY)
                multiply("Aura lids","scaleY",behavior.lid)
                add("Reaction","x",behavior.bodyX); add("Reaction","y",behavior.bodyY)
                add("Reaction","rotation",behavior.tilt)
                // The living layer: the springs touch has set moving. Squash keeps the base planted.
                add("Aura gaze","x",touch.gazeX.value); add("Aura gaze","y",touch.gazeY.value)
                multiply("Aura lids","scaleY",max(0.05,touch.lids.value))
                add("Reaction","x",touch.leanX.value)
                add("Reaction","y",touch.leanY.value + 75 * (1 - touch.squashY.value))
                add("Reaction","rotation",touch.tilt.value)
                multiply("Reaction","scaleX",touch.squashX.value)
                multiply("Reaction","scaleY",touch.squashY.value)
            }
            func envelope(_ request: Request, _ seconds: Double) -> Double {
                let age = request.age(at:date)
                guard age <= seconds else { return 0 }
                return min(1, age / 0.12) * min(1, max(0, (seconds - age) / 0.18))
            }
            func perform(_ request: Request, mix: Double) {
                if request.name == BiscuitAnimation.peek.rawValue {
                    BiscuitPeek.apply(at: request.age(at: date), mix: mix, glasses: outfits.contains(.glasses), scene: scene, to: &objects)
                } else {
                    scene.apply(request.name, seconds: request.age(at:date), mix: mix, to: &objects)
                }
            }
            if let faded = interrupted, let seconds = scene.seconds(of: faded.request.name) {
                perform(faded.request, mix: envelope(faded.request, seconds) * (1 - progress(faded.at, 0.18)))
            }
            if let request, let seconds = scene.seconds(of: request.name) {
                perform(request, mix: envelope(request, seconds))
            }
            if ![request?.name, interrupted?.request.name].compactMap({ $0 }).contains(where: BiscuitScene.unevenClips.contains) {
                scene.levelEyes(&objects)
            }
        }
        // A picked eye style keeps its eyes open in every mood; under the blanket they close all the same.
        if let current, current.moment == .tucked, eyeStyle != .biscuit, shownMood == .asleep,
           let lids = scene.bindings.nameToObject["Noop Aura"]?["Aura lids"] {
            objects[lids].values["scaleY", default: 1] *= 1 - 0.88 * current.mix
        }
        if let motion, let current { motion.apply(mix: current.mix, scene: scene, to: &objects) }
        if kept == .glass, let names = scene.bindings.nameToObject["Noop Aura"], let gaze = names["Aura gaze"] {
            // Eyes on the empty glass.
            objects[gaze].values["x", default: 0] += 6; objects[gaze].values["y", default: 0] += 6
        }
        props = visible && (current != nil || kept != nil)
            ? BiscuitProps(moment: current?.moment, t: current?.t ?? 0, mix: current?.mix ?? 1, look: kept, coat: coat,
                           eyeScale: framing.eyeScale, hatted: !outfits.isDisjoint(with: BiscuitOutfit.hats)) : nil
        // Last, so the rim follows every change to the body's outline this frame.
        scene.light(coat: coat, breath: breath, bloom: bloom, objects: &objects)
        scene.applyVisibility(visible: visible,
                              age: reducedMotion ? .greatestFiniteMagnitude : max(0, date.timeIntervalSince(visibilityStart)),
                              to: &objects)
        return objects
    }
}

/// How often Biscuit plays clips on its own, a setting the wearer picks.
public enum BiscuitLiveliness: String, CaseIterable, Sendable {
    case calm, usual, lively
    var pace: Double { switch self { case .calm: 2; case .usual: 1; case .lively: 0.55 } }
    init(pace: Double) { self = pace > 1.5 ? .calm : pace < 0.8 ? .lively : .usual }
}
