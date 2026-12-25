import CoreHaptics
import SwiftUI

// MARK: - Surface wave
//
// Dropping a section, or saving a page, moves the page itself like water taking a drop. Nothing is
// drawn: the section that landed squashes and rebounds, and a wave runs out from its edges through
// the sections around it, each nudged away and springing back as the wave reaches it, the nearest
// first and hardest, the farthest last and faintest. The phone feels the drop, then the rings.

extension Notification.Name {
    /// Posted once, as first-run onboarding dissolves into the app: the page in view answers with a
    /// wave from its middle, as it does when a section lands.
    static let noopWelcomeWave = Notification.Name("noop.welcomeWave")
}

struct NoopSurfaceWave: Equatable {
    /// Where the drop landed, in the page's own coordinates; a zero-height rect for a point.
    var origin: CGRect
    /// Seconds to wait before the wave starts, so a dropped section settles into its place first.
    var delay: TimeInterval = 0
    /// The section that landed, which squashes rather than moving away.
    var source: String?

    static let duration: TimeInterval = 2.0
    /// Points a second the wave front travels, and how far the nearest section is pushed.
    private static let speed: Double = 900
    private static let push: Double = 18

    /// Where a section is `elapsed` seconds after the wave was sent.
    func motion(of id: String, frame: CGRect?, elapsed: TimeInterval) -> (dy: CGFloat, scale: CGFloat) {
        let t = elapsed - delay
        guard t > 0, t < Self.duration else { return (0, 1) }
        if id == source {
            return (0, 1 - 0.05 * sin(12 * t) * exp(-3.8 * t))
        }
        guard let frame else { return (0, 1) }
        let gap = Double(max(0, max(frame.minY - origin.maxY, origin.minY - frame.maxY)))
        let arrived = t - gap / Self.speed
        guard arrived > 0 else { return (0, 1) }
        let swing = sin(11 * arrived) * exp(-3.4 * arrived) / (1 + gap / 700)
        let away: Double = frame.midY >= origin.midY ? 1 : -1
        return (CGFloat(away * Self.push * swing), CGFloat(1 + 0.02 * swing))
    }
}

/// Noop's haptic language: one engine, one pattern per action, designed as a set. Each pattern has
/// a shape the hand can tell apart: a lift rises then catches, a pass is a crisp detent, a landing is
/// a soft thud whose aftershocks follow the wave through the page, a save is a drop into water with
/// ripples spreading and thinning, a removal is a small pop, an addition settles in.
@MainActor
enum NoopHaptics {
    enum Kind {
        case enterEdit, lift, pass, land, save, remove, add, cancel, edge, tick, grab, settle, anticipate, countdown, welcome, hello, milestone
        case morningGreen, morningYellow, morningRed, streakCheck, goalReached, ahead, newBest
        case setDone, lastSet, restSoon, restDone, split, zoneUp, zoneDown, pause, resume, sessionDone, offRoute, backOnRoute
        case plop, hydrated, paired, syncDone, syncBig, pageTurn
        case giggle, grumble, squish, crouch
        case chipDay, chipStruck, chipYear
        case barLocked
    }

    /// When the hit lands in `.milestone`.
    static let milestoneHitAt: TimeInterval = 1.08
    /// When a Sober chip lands in `.chipDay`, `.chipStruck` and `.chipYear`, and when the year's ring closes.
    static let chipDayHitAt: TimeInterval = 0.70
    static let chipStruckHitAt: TimeInterval = 1.42
    static let chipYearHitAt: TimeInterval = 2.60
    static let chipRingAt: TimeInterval = 2.85
    /// The cuts of `.chipStruck`: fourteen, closing in. The picture cuts its lines at these times.
    static let chipCuts: [TimeInterval] = {
        var t = 0.12
        return (0..<14).map { i in defer { t += 0.10 - 0.0042 * Double(i) }; return t }
    }()

    private static let supportsHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics
    private static var engine: CHHapticEngine?
    private static var players: [Kind: CHHapticPatternPlayer] = [:]
    /// True once the engine has started. Until then a tap gets the plain UIKit feedback.
    private static var ready = false
    private static var starting = false

    /// Starts the engine ahead of a burst of feedback (entering edit mode), so the first one is on time.
    /// It never waits: the synchronous `start()` on every tap held the main thread while iOS woke the
    /// haptic server after auto-shutdown, which froze taps on the phone (gdorgian/aura#8, 7 Dec 2026).
    /// With auto-shutdown on, a player's own start wakes a stopped engine.
    static func prepare() {
        guard supportsHaptics else { return }
        if engine == nil {
            guard let made = try? CHHapticEngine() else { return }
            made.isAutoShutdownEnabled = true
            made.playsHapticsOnly = true
            made.resetHandler = { [weak made] in
                Task { @MainActor in ready = false; players = [:]; humPlayer = nil }
                made?.start { error in Task { @MainActor in ready = error == nil } }
            }
            // An idle stop is auto-shutdown: the next player start wakes it, so it stays ready.
            made.stoppedHandler = { reason in
                Task { @MainActor in
                    if reason != .idleTimeout { ready = false }
                    players = [:]
                    humPlayer = nil
                }
            }
            engine = made
        }
        guard !ready, !starting, let engine else { return }
        starting = true
        #if DEBUG
        let asked = Date()
        #endif
        engine.start { error in
            Task { @MainActor in
                starting = false
                ready = error == nil
                #if DEBUG
                AppModel.shared?.live.append(log: "Haptics engine start: \(Int(Date().timeIntervalSince(asked) * 1000)) ms\(error.map { ", \($0.localizedDescription)" } ?? "")")
                #endif
            }
        }
    }

    /// `after` schedules it on the haptic engine's own clock, so it lands on a frame drawn that far ahead.
    private static var lastTick: CFTimeInterval = 0

    /// True at most twenty times a second, for the ticks of a scrub: a fast drag over a long range asked for
    /// one at every point, hundreds a second, which the hand reads as one buzz.
    static func tickDue() -> Bool {
        let now = CACurrentMediaTime()
        guard now - lastTick >= 0.05 else { return false }
        lastTick = now
        return true
    }

    static func play(_ kind: Kind, after delay: TimeInterval = 0) {
        if kind == .tick, !tickDue() { return }
        NoopTouchSound.play(kind, after: delay)
        guard !UIAccessibility.isReduceMotionEnabled || kind == .tick || kind == .pass else {
            // Reduce Motion keeps feedback, plainer.
            later(delay) { UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.7) }
            return
        }
        prepare()
        guard ready, let engine else {
            later(delay) { UIImpactFeedbackGenerator(style: kind == .pass || kind == .tick ? .light : .medium).impactOccurred() }
            return
        }
        do {
            let player = try players[kind] ?? engine.makePlayer(with: pattern(kind))
            players[kind] = player
            try player.start(atTime: delay > 0 ? engine.currentTime + delay : CHHapticTimeImmediate)
        } catch {
            players[kind] = nil
            ready = false
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
    }

    private static func later(_ delay: TimeInterval, _ work: @escaping () -> Void) {
        if delay > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work) } else { work() }
    }

    /// Cuts a long pattern short, such as the countdown when ENTER is pressed before it runs out.
    static func stop(_ kind: Kind) {
        try? players[kind]?.stop(atTime: CHHapticTimeImmediate)
    }

    /// One step of a dial, firmer and brighter the further up it sits (`strength` 0…1), so a hard
    /// rating feels harder than an easy one.
    static func tick(strength: Float) {
        let s = min(max(strength, 0), 1)
        playOnce(try? CHHapticPattern(events: [hum(0, 0.03, 0.25 + 0.6 * s, 0.45 + 0.45 * s)], parameters: []))
    }

    /// A dial detent: one short, sharp click, a little firmer as `strength` (0…1) rises. `latched` is the
    /// last one, the switch clicking into place (Today's pull to sync crossing its line).
    static func detent(strength: Float, latched: Bool = false) {
        let s = min(max(strength, 0), 1)
        NoopTouchSound.play(latched ? NoopTouchSound.Sound.save : .tick)
        playOnce(try? CHHapticPattern(events: [latched ? tap(0, 0.9, 1) : tap(0, 0.3 + 0.25 * s, 0.8)], parameters: []))
    }

    /// A Tally set logged: three quick clicks, like a hand counter, each a little firmer.
    static func tally() {
        guard !UIAccessibility.isReduceMotionEnabled else { detent(strength: 0.6); return }
        NoopTouchSound.play(NoopTouchSound.Sound.add)
        playOnce(try? CHHapticPattern(events: [tap(0, 0.45, 0.85), tap(0.05, 0.55, 0.85), tap(0.1, 0.7, 0.9)], parameters: []))
    }

    private static var breathPlayer: CHHapticPatternPlayer?

    /// Breathe: one slow swell under a whole inhale, rising as the orb fills, or under an exhale,
    /// sinking as it empties; `seconds` is the stage's length. Low and soft, so it can be followed with
    /// the eyes closed. Replaces the stage before it.
    static func breath(inhale: Bool, seconds: Double) {
        stopBreath()
        // A dial turning in the hand is felt alone.
        guard seconds > 0.2, CACurrentMediaTime() - wheelAt > 0.5, !UIAccessibility.isReduceMotionEnabled else { return }
        // The pacer's own easing (half a cosine), sampled at 12 points.
        let points: [(TimeInterval, Float)] = (0...11).map { i in
            let p = Double(i) / 11
            let eased = Float(0.5 - 0.5 * cos(.pi * p))
            return (seconds * p, 0.04 + 0.24 * (inhale ? eased : 1 - eased))
        }
        breathPlayer = playOnce(try? CHHapticPattern(events: [hum(0, seconds, 1, inhale ? 0.12 : 0.04)],
                                                    parameterCurves: [curve(.hapticIntensityControl, at: 0, points)]))
    }

    static func stopBreath() {
        try? breathPlayer?.stop(atTime: CHHapticTimeImmediate)
        breathPlayer = nil
    }

    /// A pattern built for one moment, not kept.
    @discardableResult
    private static func playOnce(_ pattern: CHHapticPattern?, after delay: TimeInterval = 0) -> CHHapticPatternPlayer? {
        prepare()
        guard ready, let engine, let pattern, let player = try? engine.makePlayer(with: pattern) else { return nil }
        do { try player.start(atTime: delay > 0 ? engine.currentTime + delay : CHHapticTimeImmediate) } catch { ready = false; return nil }
        return player
    }

    private static func tap(_ t: TimeInterval, _ i: Float, _ s: Float) -> CHHapticEvent {
        CHHapticEvent(eventType: .hapticTransient, parameters: [
            .init(parameterID: .hapticIntensity, value: i), .init(parameterID: .hapticSharpness, value: s)
        ], relativeTime: t)
    }

    private static func hum(_ t: TimeInterval, _ d: TimeInterval, _ i: Float, _ s: Float) -> CHHapticEvent {
        CHHapticEvent(eventType: .hapticContinuous, parameters: [
            .init(parameterID: .hapticIntensity, value: i), .init(parameterID: .hapticSharpness, value: s)
        ], relativeTime: t, duration: d)
    }

    /// A hum whose strength and edge move in steps too small to feel. An intensity curve would shape every other event of
    /// the pattern with it and hold its last value over what follows.
    private static func swell(_ t: TimeInterval, _ d: TimeInterval, _ i: (Float, Float), _ s: (Float, Float), steps n: Int) -> [CHHapticEvent] {
        (0..<n).map { k in
            let u = Float(k) / Float(max(1, n - 1))
            return hum(t + d * Double(k) / Double(n), d / Double(n), i.0 + (i.1 - i.0) * u, s.0 + (s.1 - s.0) * u)
        }
    }

    /// A coin rocking to rest: `n` taps from `t`, each gap 0.8 of the last, thinning by `fall`, its edge moving through `s`.
    private static func rocking(_ t: TimeInterval, gap: TimeInterval, _ n: Int, _ i: Float, fall: Float, _ s: (Float, Float)) -> [CHHapticEvent] {
        var at = t, gap = gap
        return (0..<n).map { k in
            defer { at += gap; gap *= 0.8 }
            return tap(at, i * pow(fall, Float(k)), s.0 + (s.1 - s.0) * Float(k) / Float(max(1, n - 1)))
        }
    }

    /// A medal or a Sober chip turning in the hand: a click as it stands on its edge, a softer one as a face comes round.
    static func turned(edge: Bool) {
        playOnce(try? CHHapticPattern(events: [edge ? tap(0, 0.45, 0.70) : tap(0, 0.65, 0.35)], parameters: []))
    }

    /// When the Sober dial was last felt.
    private static var wheelAt: CFTimeInterval = 0
    private static var humPlayer: CHHapticAdvancedPatternPlayer?
    private static var humSent: CFTimeInterval = 0

    private static func wheelFelt() {
        wheelAt = CACurrentMediaTime()
        if breathPlayer != nil { stopBreath() }
    }

    /// One line of the Sober dial passing under the finger.
    static func line(_ strength: Float, _ edge: Float) {
        wheelFelt()
        playOnce(try? CHHapticPattern(events: [tap(0, strength, edge)], parameters: []))
    }

    /// The Sober dial at speed: one long hum whose strength and edge follow the wheel. Nil ends it.
    static func hum(_ feel: (strength: Double, edge: Double)?) {
        guard let feel else {
            try? humPlayer?.stop(atTime: CHHapticTimeImmediate)
            humPlayer = nil
            return
        }
        wheelFelt()
        guard wheelAt - humSent >= 0.03 || humPlayer == nil else { return }
        humSent = wheelAt
        let now: [CHHapticDynamicParameter] = [
            .init(parameterID: .hapticIntensityControl, value: Float(feel.strength), relativeTime: 0),
            .init(parameterID: .hapticSharpnessControl, value: Float(feel.edge), relativeTime: 0)
        ]
        do {
            if let humPlayer { try humPlayer.sendParameters(now, atTime: CHHapticTimeImmediate); return }
            prepare()
            guard ready, let engine else { return }
            let player = try engine.makeAdvancedPlayer(with: CHHapticPattern(events: [hum(0, 30, 1, 0)], parameters: now))
            player.loopEnabled = true
            try player.start(atTime: CHHapticTimeImmediate)
            humPlayer = player
        } catch { humPlayer = nil }
    }

    /// A chip put back into its well.
    static func chipPut() {
        guard !UIAccessibility.isReduceMotionEnabled else { detent(strength: 0.6); return }
        playOnce(try? CHHapticPattern(events: [tap(0, 0.85, 0.60), hum(0, 0.08, 0.50, 0.05)], parameters: []))
    }

    private static func curve(_ id: CHHapticDynamicParameter.ID, at t: TimeInterval, _ points: [(TimeInterval, Float)]) -> CHHapticParameterCurve {
        CHHapticParameterCurve(parameterID: id, controlPoints: points.map { .init(relativeTime: $0.0, value: $0.1) }, relativeTime: t)
    }

    private static func pattern(_ kind: Kind) throws -> CHHapticPattern {
        switch kind {
        case .enterEdit:
            // Two light knocks: the page unlatching.
            return try CHHapticPattern(events: [tap(0, 0.42, 0.55), tap(0.075, 0.6, 0.7)], parameters: [])
        case .lift:
            // A short swell that rises, then catches as the section leaves the surface.
            return try CHHapticPattern(events: [hum(0, 0.11, 0.6, 0.25), tap(0.11, 0.75, 0.65)],
                                       parameterCurves: [curve(.hapticIntensityControl, at: 0, [(0, 0.25), (0.11, 1)])])
        case .pass:
            // A crisp detent each time the carried section takes a new place.
            return try CHHapticPattern(events: [tap(0, 0.5, 0.9)], parameters: [])
        case .tick:
            return try CHHapticPattern(events: [tap(0, 0.38, 0.8)], parameters: [])
        case .grab:
            // A chart taking hold under the finger: a soft swell that firms into a catch.
            return try CHHapticPattern(events: [hum(0, 0.06, 0.35, 0.3), tap(0.06, 0.55, 0.6)],
                                       parameterCurves: [curve(.hapticIntensityControl, at: 0, [(0, 0.3), (0.06, 1)])])
        case .settle:
            // A zoomed chart easing home: one low, rounded knock.
            return try CHHapticPattern(events: [tap(0, 0.5, 0.25), tap(0.07, 0.18, 0.3)], parameters: [])
        case .anticipate:
            // Squeezing the way in, like a hand gripper at its limit: once the orb has come to the
            // centre, a strained rumble that tightens over the squeeze (OnboardingFinaleScene), with a
            // fine, uneven tremble of light taps that comes faster and firmer, then one soft settle as
            // ENTER appears.
            var tremble: [CHHapticEvent] = []
            var t: TimeInterval = 1.0, step = 0.13
            while t < 3.3 {
                let strain = Float((t - 0.9) / 2.4)
                tremble.append(tap(t, 0.15 + 0.35 * strain, 0.85))
                // Uneven, like a shaking grip: alternate long and short gaps, both shrinking.
                step = max(0.035, step * 0.93)
                t += step * (tremble.count % 2 == 0 ? 1.3 : 0.7)
            }
            return try CHHapticPattern(events:
                [hum(0.9, 2.4, 0.7, 0.55)] + tremble + [tap(3.3, 0.5, 0.3)],
                parameterCurves: [
                    curve(.hapticIntensityControl, at: 0, [(0.9, 0.1), (3.3, 1)]),
                    curve(.hapticSharpnessControl, at: 0, [(0.9, -0.3), (3.3, 0.3)])
                ])
        case .countdown:
            // ENTER counting down like a box about to open: a pulse on every flash, each a quick rise
            // and fall, firmer and brighter as the flashes come faster, so the wind-up is felt.
            let peaks = OnboardingFinaleScene.flashPeaks
            var events: [CHHapticEvent] = []
            var curves: [CHHapticParameterCurve] = []
            for (i, t) in peaks.enumerated() {
                let u = Float(i + 1) / Float(peaks.count)
                let gap = i + 1 < peaks.count ? peaks[i + 1] - t : 0.12
                let d = min(0.16, gap * 0.5)
                let peak = 0.3 + 0.45 * u
                events.append(hum(t - 0.02, d, 1, 0.15 + 0.75 * u))
                curves.append(curve(.hapticIntensityControl, at: t - 0.02,
                                    [(0, 0.05), (0.02, peak), (d * 0.5, peak * 0.8), (d, 0)]))
            }
            return try CHHapticPattern(events: events, parameterCurves: curves)
        case .welcome:
            // ENTER pressed, the box opened: the lid pops at once, heavy with a bright edge, and its glow
            // trails off over a second and a half, bright at first and dulling as it fades. The
            // countdown before it was the wind-up.
            return try CHHapticPattern(events: [hum(0, 1.6, 1, 0), hum(0, 0.05, 0.8, 0.9)], parameterCurves: [
                curve(.hapticIntensityControl, at: 0, [(0, 1), (0.08, 0.85), (0.25, 0.6), (0.5, 0.38), (0.75, 0.24),
                                                       (1.0, 0.14), (1.3, 0.07), (1.6, 0)]),
                curve(.hapticSharpnessControl, at: 0, [(0, 0.85), (0.6, 0.75), (1.1, 0.55), (1.4, 0.25), (1.6, 0)])
            ])
        case .hello:
            // The first time the app opens, as the orb blooms out of its blur: a low swell rising from
            // nothing with it, a heartbeat as it lands (lub, then a fuller dub), and a faint shimmer
            // that thins away under the words. Nothing starts at full force; everything fades out.
            return try CHHapticPattern(events: [
                hum(0, 0.6, 1, 0),
                hum(0.62, 0.11, 1, 0.1), hum(0.82, 0.16, 1, 0.15),
                hum(1.0, 0.7, 1, 0.5)
            ], parameterCurves: [
                curve(.hapticIntensityControl, at: 0, [(0, 0.02), (0.3, 0.16), (0.6, 0.3), (0.62, 0.02), (0.66, 0.5),
                                                       (0.73, 0.02), (0.82, 0.02), (0.87, 0.72), (0.98, 0.02),
                                                       (1.0, 0.02), (1.15, 0.22), (1.4, 0.12), (1.7, 0)]),
                curve(.hapticSharpnessControl, at: 0, [(0, -0.2), (0.6, 0), (1.0, 0), (1.2, 0.35), (1.7, 0)])
            ])
        case .milestone:
            // A streak rung or a top medal (NoopProgressMomentView): the flame catches in a low swell, the count
            // rolls its last seven days with a tick each, eased like the numbers, firmer as they climb,
            // then lands in one hit: a heavy body with a bright edge, and a long tail fading out.
            let ticks = (1...7).map { i -> CHHapticEvent in
                let u = Double(i) / 7
                let eased = u < 0.5 ? 2 * u * u : 1 - pow(-2 * u + 2, 2) / 2
                return hum(0.15 + 0.9 * eased - 0.03, 0.025, 0.3 + 0.05 * Float(i), 0.6)
            }
            return try CHHapticPattern(events: [hum(0, 0.3, 0.8, 0)] + ticks + [
                hum(milestoneHitAt, 0.7, 1, 0), hum(milestoneHitAt, 0.06, 0.75, 0.85)
            ], parameterCurves: [
                // One curve shapes the whole pattern, so it only rises until the hit: the swell fades
                // in and the ticks under it grow with it.
                curve(.hapticIntensityControl, at: 0, [(0, 0.05), (0.25, 0.8), (0.5, 1)]),
                curve(.hapticIntensityControl, at: milestoneHitAt, [(0, 1), (0.12, 0.7), (0.4, 0.22), (0.7, 0)])
            ])
        case .barLocked:
            // The year's bar held to the end (NoopYearBarSheet): the breath under the hold has just stopped, so the hit
            // comes at once, whole, with a bright edge, and rings out while the sun comes up.
            return try CHHapticPattern(events: [hum(0, 0.7, 1, 0.05), hum(0, 0.06, 0.85, 0.85)], parameterCurves: [
                curve(.hapticIntensityControl, at: 0, [(0, 1), (0.1, 0.75), (0.35, 0.3), (0.7, 0)])
            ])
        case .morningGreen, .morningYellow, .morningRed:
            // The morning's recovery, felt before it is read, timed to Today's count-up landing about
            // 0.85 s in. All three rise under the counting; green lands on a bright pop that lifts
            // again, yellow on one steady, rounded thud, red on a slow, low swell with no edge at all.
            let rise = curve(.hapticIntensityControl, at: 0, [(0, 0.02), (0.5, 0.12), (0.8, 0.22)])
            switch kind {
            case .morningGreen:
                return try CHHapticPattern(events: [
                    hum(0, 0.8, 1, 0.2),
                    hum(0.85, 0.05, 0.9, 0.85), hum(0.85, 0.32, 1, 0.35), hum(1.02, 0.04, 0.55, 0.95)
                ], parameterCurves: [rise, curve(.hapticIntensityControl, at: 0.85, [(0, 1), (0.1, 0.6), (0.32, 0)])])
            case .morningYellow:
                return try CHHapticPattern(events: [hum(0, 0.8, 1, 0.15), hum(0.85, 0.26, 1, 0.12)],
                                           parameterCurves: [rise, curve(.hapticIntensityControl, at: 0.85, [(0, 0.8), (0.08, 0.6), (0.26, 0)])])
            default:
                return try CHHapticPattern(events: [hum(0, 0.8, 1, 0.05), hum(0.8, 1.0, 1, 0)], parameterCurves: [
                    curve(.hapticIntensityControl, at: 0, [(0, 0.02), (0.8, 0.12), (1.25, 0.32), (1.8, 0)]),
                    curve(.hapticSharpnessControl, at: 0, [(0, -0.2), (1.8, -0.2)])
                ])
            }
        case .streakCheck:
            // Today stamped onto the week.
            return try CHHapticPattern(events: [hum(0, 0.04, 0.8, 0.45)], parameterCurves: [])
        case .goalReached:
            // A goal filled: a sweep rising along the bar, brighter as it climbs, then a pop with a tail.
            return try CHHapticPattern(events: [
                hum(0, 0.5, 1, 0.1), hum(0.52, 0.05, 0.9, 0.9), hum(0.52, 0.42, 1, 0.25)
            ], parameterCurves: [
                curve(.hapticIntensityControl, at: 0, [(0, 0.08), (0.5, 0.55)]),
                curve(.hapticSharpnessControl, at: 0, [(0, 0), (0.5, 0.5), (0.52, 0)]),
                curve(.hapticIntensityControl, at: 0.52, [(0, 1), (0.12, 0.55), (0.42, 0)])
            ])
        case .ahead:
            // A goal pulling ahead of its pace: one small, bright tick.
            return try CHHapticPattern(events: [hum(0, 0.035, 0.55, 0.75)], parameterCurves: [
                curve(.hapticSharpnessControl, at: 0, [(0, -0.2), (0.035, 0.15)])
            ])
        case .newBest:
            // A personal record: a proud double pop, ta-da, the second the bigger, ringing out.
            return try CHHapticPattern(events: [
                hum(0, 0.05, 0.9, 0.9), hum(0, 0.18, 1, 0.3),
                hum(0.16, 0.06, 1, 1), hum(0.16, 0.7, 1, 0.45)
            ], parameterCurves: [
                curve(.hapticIntensityControl, at: 0, [(0, 0.85), (0.15, 0.3)]),
                curve(.hapticIntensityControl, at: 0.16, [(0, 1), (0.12, 0.65), (0.35, 0.3), (0.7, 0)]),
                curve(.hapticSharpnessControl, at: 0.16, [(0, 0.2), (0.7, -0.25)])
            ])
        case .setDone:
            // A Lift set ticked off: a firm click that settles.
            return try CHHapticPattern(events: [hum(0, 0.04, 0.85, 0.55), hum(0.04, 0.08, 0.3, 0.2)], parameters: [])
        case .lastSet:
            // The last set: a bigger thud with a short tail, and a bright tick on top.
            return try CHHapticPattern(events: [hum(0, 0.05, 1, 0.6), hum(0, 0.35, 1, 0.1), hum(0.12, 0.03, 0.6, 0.9)],
                                       parameterCurves: [curve(.hapticIntensityControl, at: 0, [(0, 1), (0.1, 0.6), (0.35, 0)])])
        case .restSoon:
            // Ten seconds of rest left: one gentle knock, felt without looking.
            return try CHHapticPattern(events: [hum(0, 0.03, 0.5, 0.35)], parameters: [])
        case .restDone:
            // Rest over: a double knock, the second firmer.
            return try CHHapticPattern(events: [hum(0, 0.035, 0.8, 0.5), hum(0.16, 0.035, 0.95, 0.55)], parameters: [])
        case .split:
            // Another kilometre or mile: one rounded pulse.
            return try CHHapticPattern(events: [hum(0, 0.12, 1, 0.3)], parameterCurves: [
                curve(.hapticIntensityControl, at: 0, [(0, 0.2), (0.04, 0.7), (0.12, 0)])
            ])
        case .zoneUp:
            // Into a higher heart-rate zone: two taps rising.
            return try CHHapticPattern(events: [hum(0, 0.04, 0.5, 0.4), hum(0.11, 0.04, 0.8, 0.75)], parameters: [])
        case .zoneDown:
            // Into a lower zone: two taps falling.
            return try CHHapticPattern(events: [hum(0, 0.04, 0.8, 0.75), hum(0.11, 0.04, 0.45, 0.3)], parameters: [])
        case .offRoute:
            // Off the planned route: three firm, even knocks, felt through a pocket.
            return try CHHapticPattern(events: [hum(0, 0.05, 1, 0.6), hum(0.16, 0.05, 1, 0.6), hum(0.32, 0.05, 1, 0.6)], parameters: [])
        case .backOnRoute:
            // Back on it: one soft knock that settles.
            return try CHHapticPattern(events: [hum(0, 0.06, 0.7, 0.3), hum(0.1, 0.04, 0.35, 0.2)], parameters: [])
        case .pause:
            // A session paused: a soft swell that sinks to stillness.
            return try CHHapticPattern(events: [hum(0, 0.22, 1, 0.1)], parameterCurves: [
                curve(.hapticIntensityControl, at: 0, [(0, 0.6), (0.22, 0)])
            ])
        case .resume:
            // Going again: a rise that catches.
            return try CHHapticPattern(events: [hum(0, 0.15, 1, 0.3), hum(0.15, 0.03, 0.7, 0.7)], parameterCurves: [
                curve(.hapticIntensityControl, at: 0, [(0, 0.1), (0.15, 0.7), (0.16, 1)])
            ])
        case .chipDay:
            // Day 1, 3, 7 and 14: a breath in, the chip set down on felt, two or three light rocks.
            let rise = swell(0.10, 0.30, (0, 0.25), (0.45, 0.45), steps: 10)
            let hit = chipDayHitAt
            return try CHHapticPattern(events: rise + [
                tap(hit, 0.70, 0.40), hum(hit, 0.12, 0.45, 0.05),
                tap(0.86, 0.32, 0.50), tap(0.97, 0.22, 0.50), tap(1.05, 0.14, 0.50)
            ], parameters: [])
        case .chipStruck:
            // 30, 60, 90 and 180 days: the lines cut in one by one, a silence, the chip lands with weight, rocks faster and
            // fainter like a coin on a table, then stands.
            let hit = chipStruckHitAt
            let cuts = chipCuts.enumerated().map { tap($1, 0.18 + 0.29 * Float($0) / 13, 0.55 + 0.26 * Float($0) / 13) }
            return try CHHapticPattern(events: cuts + [tap(hit, 1, 0.35)] + swell(hit, 0.22, (0.75, 0), (0.05, 0.05), steps: 8)
                                       + rocking(1.62, gap: 0.13, 9, 0.62, fall: 0.8, (0.45, 0.69)) + [hum(2.30, 0.16, 0.38, 0.05)],
                                       parameters: [])
        case .chipYear:
            // A year, and each one after: 365 lines sweep in under a rising hum, silence, one deep strike, the ring clicks
            // shut, a long rocking, a last breath out.
            let hit = chipYearHitAt
            let ticks = (0..<24).map { k -> CHHapticEvent in
                let u = Double(k) / 23
                return tap(0.12 + 2.13 * u, 0.15 + 0.40 * Float(u), 0.70)
            }
            return try CHHapticPattern(events: swell(0.12, 2.10, (0.05, 0.60), (0.10, 0.60), steps: 30) + ticks
                                       + [tap(hit, 1, 0.25)] + swell(hit, 0.40, (0.95, 0), (0, 0), steps: 12)
                                       + [tap(chipRingAt, 0.80, 0.95)] + rocking(2.98, gap: 0.16, 10, 0.60, fall: 0.82, (0.45, 0.45))
                                       + swell(3.60, 0.30, (0.03, 0.30), (0, 0), steps: 8) + swell(3.90, 0.30, (0.30, 0), (0, 0), steps: 8),
                                       parameters: [])
        case .sessionDone:
            // A session saved, under its ring (NoopCelebrationRing): a sweep rising as the ring closes,
            // a pop as it meets, then sparks that fly off and thin out.
            let sparks: [(TimeInterval, Float)] = [(1.08, 0.45), (1.18, 0.35), (1.3, 0.25), (1.44, 0.15)]
            return try CHHapticPattern(events: [hum(0.15, 0.84, 1, 0.1), hum(1.0, 0.05, 0.9, 0.85), hum(1.0, 0.25, 1, 0.2)]
                                       + sparks.map { hum($0.0, 0.02, $0.1, 0.95) },
                                       parameterCurves: [
                                           curve(.hapticIntensityControl, at: 0.15, [(0, 0.05), (0.84, 0.4)]),
                                           curve(.hapticSharpnessControl, at: 0.15, [(0, 0), (0.84, 0.5), (0.85, 0)]),
                                           // Back to full once the pop has faded, so the sparks keep their own strength.
                                           curve(.hapticIntensityControl, at: 1.0, [(0, 1), (0.1, 0.6), (0.24, 0.05), (0.25, 1)])
                                       ])
        case .plop:
            // A glass of water logged: a little drop, a soft hit with a quick, rounded fall.
            return try CHHapticPattern(events: [hum(0, 0.09, 1, 0.5)], parameterCurves: [
                curve(.hapticIntensityControl, at: 0, [(0, 0.75), (0.02, 0.5), (0.09, 0)]),
                curve(.hapticSharpnessControl, at: 0, [(0, 0.2), (0.09, -0.3)])
            ])
        case .hydrated:
            // The day's water goal met: the drop, then a fuller swell settling, like a glass topped up.
            return try CHHapticPattern(events: [hum(0, 0.09, 1, 0.5), hum(0.14, 0.45, 1, 0.15)], parameterCurves: [
                curve(.hapticIntensityControl, at: 0, [(0, 0.75), (0.09, 0)]),
                curve(.hapticIntensityControl, at: 0.14, [(0, 0.1), (0.15, 0.6), (0.45, 0)])
            ])
        case .paired:
            // A strap paired: a confident lock-in, a short slide and a firm double catch.
            return try CHHapticPattern(events: [hum(0, 0.12, 1, 0.3), hum(0.12, 0.04, 0.9, 0.7), hum(0.2, 0.05, 1, 0.5)],
                                       parameterCurves: [curve(.hapticIntensityControl, at: 0, [(0, 0.1), (0.12, 0.5), (0.121, 1)])])
        case .syncDone:
            // The strap's history in: one quiet settle.
            return try CHHapticPattern(events: [hum(0, 0.25, 1, 0.1)], parameterCurves: [
                curve(.hapticIntensityControl, at: 0, [(0, 0.05), (0.08, 0.35), (0.25, 0)])
            ])
        case .syncBig:
            // A long backlog in: the settle, fuller, landing on a soft knock.
            return try CHHapticPattern(events: [hum(0, 0.45, 1, 0.1), hum(0.45, 0.04, 0.6, 0.3)], parameterCurves: [
                curve(.hapticIntensityControl, at: 0, [(0, 0.05), (0.25, 0.55), (0.44, 0.1), (0.45, 1)])
            ])
        case .pageTurn:
            // A story card turning: a soft brush, brightening as it passes.
            return try CHHapticPattern(events: [hum(0, 0.07, 1, 0.3)], parameterCurves: [
                curve(.hapticIntensityControl, at: 0, [(0, 0.15), (0.03, 0.45), (0.07, 0)]),
                curve(.hapticSharpnessControl, at: 0, [(0, 0), (0.07, 0.5)])
            ])
        case .giggle:
            // Biscuit poked: three round little bumps, each softer and a touch brighter, "he-he-he".
            return try CHHapticPattern(events: [
                hum(0, 0.045, 0.55, 0.3), hum(0.1, 0.04, 0.42, 0.38), hum(0.19, 0.035, 0.3, 0.46)
            ], parameterCurves: [
                curve(.hapticIntensityControl, at: 0, [(0, 0.4), (0.02, 1), (0.045, 0.2)]),
                curve(.hapticIntensityControl, at: 0.1, [(0, 0.4), (0.02, 1), (0.04, 0.2)]),
                curve(.hapticIntensityControl, at: 0.19, [(0, 0.4), (0.02, 1), (0.035, 0.2)])
            ])
        case .grumble:
            // Biscuit cross: a low double thud, the second heavier, like a stamped foot.
            return try CHHapticPattern(events: [hum(0, 0.07, 0.6, 0.08), hum(0.11, 0.12, 0.9, 0.04)], parameterCurves: [
                curve(.hapticIntensityControl, at: 0, [(0, 1), (0.07, 0.2)]),
                curve(.hapticIntensityControl, at: 0.11, [(0, 1), (0.12, 0)])
            ])
        case .squish:
            // Biscuit pressed and held: a soft swell that gives under the finger.
            return try CHHapticPattern(events: [hum(0, 0.3, 0.55, 0.12)], parameterCurves: [
                curve(.hapticIntensityControl, at: 0, [(0, 0.2), (0.18, 1), (0.3, 0.4)])
            ])
        case .crouch:
            // Biscuit winding up to jump: a strain that tightens through the 0.34 s squash, with taps
            // coming closer together, and nothing after it, so `.lift` takes over on the frame it leaves.
            return try CHHapticPattern(events: [
                hum(0, 0.34, 0.55, 0.2),
                tap(0.1, 0.25, 0.6), tap(0.18, 0.32, 0.65), tap(0.24, 0.4, 0.7), tap(0.29, 0.48, 0.75), tap(0.32, 0.55, 0.8)
            ], parameterCurves: [curve(.hapticIntensityControl, at: 0, [(0, 0.2), (0.34, 1)])])
        case .edge:
            // The page starting to carry along: a soft, low push.
            return try CHHapticPattern(events: [hum(0, 0.14, 0.45, 0.1)],
                                       parameterCurves: [curve(.hapticIntensityControl, at: 0, [(0, 1), (0.14, 0)])])
        case .land:
            // A soft thud, then two aftershocks as the wave reaches the sections around it.
            return try CHHapticPattern(events: [
                tap(0, 0.95, 0.22), hum(0.005, 0.12, 0.55, 0.05),
                tap(0.12, 0.34, 0.35), tap(0.22, 0.18, 0.35)
            ], parameterCurves: [curve(.hapticIntensityControl, at: 0.005, [(0, 1), (0.12, 0)])])
        case .save:
            // A drop into water: the plop, a low swell beneath it, then ripples that spread further
            // apart and thinner as they go.
            let ripples: [(TimeInterval, Float, Float)] = [(0.13, 0.55, 0.45), (0.27, 0.4, 0.4), (0.44, 0.28, 0.35),
                                                          (0.64, 0.18, 0.3), (0.88, 0.1, 0.25)]
            return try CHHapticPattern(events: [tap(0, 1, 0.55), hum(0.01, 0.4, 0.65, 0.04)]
                                       + ripples.map { tap($0.0, $0.1, $0.2) },
                                       parameterCurves: [curve(.hapticIntensityControl, at: 0.01, [(0, 1), (0.1, 0.55), (0.4, 0)])])
        case .remove:
            // A small pop: sharp, then a lighter echo.
            return try CHHapticPattern(events: [tap(0, 0.72, 0.95), tap(0.045, 0.28, 0.6)], parameters: [])
        case .add:
            // Settling in: a brief rise that lands.
            return try CHHapticPattern(events: [hum(0, 0.09, 0.45, 0.3), tap(0.09, 0.65, 0.45)],
                                       parameterCurves: [curve(.hapticIntensityControl, at: 0, [(0, 0.2), (0.09, 1)])])
        case .cancel:
            return try CHHapticPattern(events: [tap(0, 0.45, 0.2)], parameters: [])
        }
    }
}
