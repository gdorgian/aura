import CoreGraphics
import Foundation
import simd

// MARK: - Things a finger turns (25 Dec 2026)
//
// Medals, Sober chips and the Sober dial move by these rules, so they feel alike: who a touch belongs to, how far a drag
// turns, how a flick runs out, and where it comes to rest. Angles are radians, times seconds. Nothing here draws or waits.

/// Whom a touch belongs to. Once one has it, the other never joins in.
nonisolated enum NoopTurnHold: Equatable {
    /// A medal or a chip: every drag that starts on it turns it.
    case whole
    /// The dial: a drag that starts on its ring of lines and goes along the ring turns it. Any other scrolls the page, and so
    /// does every swipe up or down while it rests.
    case rim
    /// Reduce Motion: a drag scrolls, a tap turns it over.
    case still

    enum Winner { case turns, page }

    /// The ring of lines, in shares of the radius. The words in the middle belong to the page.
    static let ring = 0.60...1.0

    /// The object is round: the corners beside it belong to the page.
    func holds(_ p: CGPoint, in size: CGSize) -> Bool {
        let far = hypot(p.x - size.width / 2, p.y - size.height / 2) / (min(size.width, size.height) / 2)
        return self == .rim ? Self.ring.contains(far) : far <= 1
    }

    /// Nil while the finger has not gone far enough to tell. `free`: a swipe up or down is not a scroll, because nothing under
    /// it scrolls or because the wheel was running when the finger came down.
    func winner(from start: CGPoint, to p: CGPoint, in size: CGSize, free: Bool = false) -> Winner? {
        let way = CGVector(dx: p.x - start.x, dy: p.y - start.y), far = hypot(way.dx, way.dy)
        switch self {
        case .whole: return far < 4 ? nil : .turns
        case .still: return far < 4 ? nil : .page
        case .rim:
            guard far >= 8 else { return nil }
            let r = CGVector(dx: start.x - size.width / 2, dy: start.y - size.height / 2)
            // 1 along the ring where the finger came down, 0 straight in or out.
            let along = abs(r.dx * way.dy - r.dy * way.dx) / max(1, hypot(r.dx, r.dy) * far)
            // A thumb that scrolls passes the sides of the ring, so within 30 degrees of straight up or down the page has it.
            let upright = abs(way.dy) >= 1.73 * abs(way.dx)
            return along >= 0.82 && (free || !upright) ? .turns : .page
        }
    }

    /// The finger's speed as it lifts, in points a second, from its last tenth of a second. A finger that rested first has none.
    static func speed(_ path: [(at: CGPoint, time: TimeInterval)], lifted: TimeInterval) -> CGVector {
        let late = path.filter { lifted - $0.time <= 0.1 }
        guard let first = late.first, let last = late.last, last.time > first.time, lifted - last.time <= 0.06 else { return .zero }
        let took = max(0.008, last.time - first.time)
        return CGVector(dx: (last.at.x - first.at.x) / took, dy: (last.at.y - first.at.y) / took)
    }
}

/// What the hand feels as it turns: the coin on its edge, a face coming round, a line of the dial, the dial home again.
nonisolated enum NoopTurnClick: Equatable { case edge, face, home, notch(strength: Double, edge: Double) }

nonisolated protocol NoopTurning {
    /// It turns by itself, so it needs the next frame.
    var moving: Bool { get }
    /// The click passed since the last call, if any.
    mutating func click() -> NoopTurnClick?
    /// A finger came down: it stops under it, where it stands.
    mutating func grab()
    mutating func drag(from a: CGPoint, to b: CGPoint, in size: CGSize, over time: TimeInterval)
    /// The finger left at `p` with this speed.
    mutating func letGo(at p: CGPoint, speed: CGVector, in size: CGSize)
    mutating func tap(at p: CGPoint, in size: CGSize)
    mutating func advance(by time: TimeInterval)
    /// What is felt between the clicks, if anything.
    var hum: (strength: Double, edge: Double)? { get }
    /// It still runs from a flick, so a finger on it means it, whichever way it goes.
    var runs: Bool { get }
}

extension NoopTurning {
    nonisolated var runs: Bool { false }
    nonisolated var hum: (strength: Double, edge: Double)? { nil }
}

nonisolated private enum NoopTurnPhase { case still, held, coasting, settling }

nonisolated private extension TimeInterval {
    /// The same motion at any frame rate, and no leap after a late frame.
    func steps(_ step: (Double) -> Bool) {
        var left = Swift.min(self, 0.05)
        while left > 0, step(Swift.min(left, 1 / 240)) { left -= 1 / 240 }
    }
}

/// A medal or chip: a heavy coin that turns every way under the finger, runs on after a flick and comes to rest on a face,
/// upright and leaning a little.
nonisolated struct NoopCoinTurn: NoopTurning {
    private var phase = NoopTurnPhase.still
    private(set) var attitude: simd_quatd
    /// How fast it turns, about the axes of the screen.
    private(set) var spin = SIMD3<Double>.zero
    /// The face it lies on, or is coming to rest on.
    private(set) var backUp: Bool
    /// The finger stopped it in full spin, so lifting it again does not turn it over.
    private var caught = false
    private var side: Double
    private var clicked = true

    init(backUp: Bool = false) {
        self.backUp = backUp
        attitude = Self.standing(backUp)
        side = Self.facing(attitude)
    }

    static func attitude(yaw: Double, pitch: Double) -> simd_quatd {
        simd_quatd(angle: yaw, axis: [0, 1, 0]) * simd_quatd(angle: pitch, axis: [1, 0, 0])
    }

    /// At rest it leans a little, so its edge and its thickness show.
    static func standing(_ back: Bool) -> simd_quatd { attitude(yaw: (back ? .pi : 0) - 0.17, pitch: -0.055) }

    /// 1 with the front to the eye, 0 on edge, -1 with the back.
    private static func facing(_ q: simd_quatd) -> Double { q.act([0, 0, 1]).z }

    var moving: Bool { phase == .coasting || phase == .settling }
    /// It is on its way to the other face.
    var turnsOver: Bool { moving && backUp != (Self.facing(attitude) < 0) }

    mutating func click() -> NoopTurnClick? {
        let now = Self.facing(attitude)
        defer { side = now }
        if side.sign != now.sign { clicked = false; return .edge }
        guard !clicked, abs(now) > 0.95 else { return nil }
        clicked = true
        return .face
    }

    mutating func grab() {
        caught = phase == .coasting
        phase = .held
        spin = .zero
    }

    /// A finger from one side of it to the other turns it half round, as on a ball.
    private static func turn(_ v: CGVector, in size: CGSize) -> SIMD3<Double> {
        SIMD3(v.dy, v.dx, 0) * (.pi / max(1, min(size.width, size.height)))
    }

    mutating func drag(from a: CGPoint, to b: CGPoint, in size: CGSize, over time: TimeInterval) {
        rotate(Self.turn(CGVector(dx: b.x - a.x, dy: b.y - a.y), in: size))
    }

    mutating func letGo(at p: CGPoint, speed: CGVector, in size: CGSize) {
        spin = Self.turn(speed, in: size)
        let fast = length(spin)
        if fast > Self.fastest { spin *= Self.fastest / fast }
        phase = .coasting
        settleIfSlow()
    }

    /// The side that was touched goes down, as a coin would.
    mutating func tap(at p: CGPoint, in size: CGSize) {
        guard !caught else { letGo(at: p, speed: .zero, in: size); return }
        turnOver(to: !backUp, push: p.x < size.width / 2 ? -5 : 5)
    }

    /// Turns onto a face by itself.
    mutating func turnOver(to back: Bool, push: Double = 5) {
        backUp = back
        spin = [0, push, 0]
        phase = .settling
    }

    /// Lies on a face at once.
    mutating func lie(on back: Bool? = nil) {
        self = NoopCoinTurn(backUp: back ?? (phase == .settling ? backUp : Self.facing(attitude) < 0))
    }

    mutating func advance(by time: TimeInterval) { time.steps { step($0); return moving } }

    // MARK: Motion

    private static let fastest = 26.0
    /// Slower than this it goes for a face.
    private static let slow = 4.0

    private mutating func step(_ dt: Double) {
        guard phase == .settling else {
            spin *= exp(-dt / 0.55)
            rotate(spin * dt)
            settleIfSlow()
            return
        }
        let way = Self.way(from: attitude, to: Self.standing(backUp), with: spin)
        guard length(way) > 0.002 || length(spin) > 0.03 else {
            attitude = Self.standing(backUp)
            spin = .zero
            phase = .still
            return
        }
        spin += (way * 100 - spin * 14.8) * dt
        rotate(spin * dt)
    }

    /// The face that is the shortest way from where it is heading, so neither ever comes to rest upside down.
    private mutating func settleIfSlow() {
        guard length(spin) < Self.slow else { return }
        let ahead = Self.quaternion(spin * 0.3) * attitude
        backUp = length(Self.way(from: ahead, to: Self.standing(true))) < length(Self.way(from: ahead, to: Self.standing(false)))
        phase = .settling
    }

    private mutating func rotate(_ v: SIMD3<Double>) { attitude = (Self.quaternion(v) * attitude).normalized }

    private static func quaternion(_ v: SIMD3<Double>) -> simd_quatd {
        let angle = length(v)
        return angle < 1e-9 ? simd_quatd(ix: 0, iy: 0, iz: 0, r: 1) : simd_quatd(angle: angle, axis: v / angle)
    }

    /// The turn from one attitude to another, the short way round; near a half turn, on the way it spins already.
    private static func way(from a: simd_quatd, to b: simd_quatd, with spin: SIMD3<Double> = .zero) -> SIMD3<Double> {
        var q = b * a.inverse
        if q.real < 0 { q = simd_quatd(vector: -q.vector) }
        let part = length(q.imag)
        guard part > 1e-9 else { return .zero }
        let axis = q.imag / part, angle = 2 * atan2(part, q.real)
        return axis * (angle > 2.2 && dot(axis, spin) < 0 ? angle - 2 * .pi : angle)
    }
}

/// The Sober dial: a wheel on a good bearing. It goes with the finger round its middle, coasts long after a flick, and lands
/// with today's line in its place.
nonisolated struct NoopWheelTurn: NoopTurning {
    private enum Phase {
        case still, held, coasting
        /// The last turn: it slows evenly and stops with every line in its place.
        case landing
        /// Let go too slowly to run there: it swims home like a wheel with a heavy side.
        case settling
    }

    private var phase = Phase.still
    /// Clockwise.
    private(set) var angle = 0.0
    /// Radians a second. Under a finger, how fast the finger turns it.
    private(set) var spin = 0.0
    /// Clicks a round.
    var notches = 60
    /// Reduce Motion: no coast and no hum; let go, it goes home.
    var calm = false
    /// The finger has turned it, more than stopped it.
    private var gripped = false
    /// What is left of the spin the finger came down on. A quick flick adds to it; a finger that stays uses it up.
    private var carry = 0.0
    private var home = 0.0
    private var braking = 0.0
    private var notch = 0
    private var away = false
    private var landed = false

    // The bearing: it loses a sixth of its speed a second and 0.9 rad/s more, so 25 rad/s runs for ten seconds and fifteen turns.
    static let drag = 6.0, rub = 0.9
    /// 6.4 turns a second.
    static let fastest = 40.0
    private static let slow = 4.0

    var moving: Bool {
        switch phase {
        case .still: false
        case .held: abs(spin) > 0.05 || abs(carry) > 0.05
        case .coasting, .landing, .settling: true
        }
    }

    /// Not on its last slow way home: there a swipe is a scroll again.
    var runs: Bool { (phase == .coasting || phase == .landing) && abs(spin) > 1 }

    // MARK: What it is to the hand and the eye

    /// Lines passing a second.
    var rate: Double { abs(spin) * Double(notches) / (2 * .pi) }

    /// 0 while single lines are felt and seen, 1 when they run into one: from 14 to 30 a second.
    static func melt(_ rate: Double) -> Double { rise(rate, from: 14, to: 30) }
    private static func rise(_ x: Double, from a: Double, to b: Double) -> Double {
        let u = min(1, max(0, (x - a) / (b - a)))
        return u * u * (3 - 2 * u)
    }
    var melt: Double { calm ? 0 : Self.melt(rate) }
    /// 1 when the light is the same all round, from 1 to 2.5 turns a second: a bright part going round faster would flicker.
    var even: Double { Self.rise(abs(spin) / (2 * .pi), from: 1, to: 2.5) }
    /// How strongly it glows, 0…1.
    var light: Double { calm ? 0 : min(1, abs(spin) / 30) }

    /// The even purr the ticks melt into: strength and edge, 0…1. Nil below 14 lines a second.
    var hum: (strength: Double, edge: Double)? {
        guard melt > 0 else { return nil }
        return (melt * (0.16 + 0.24 * light), 0.12 + 0.28 * light)
    }

    mutating func click() -> NoopTurnClick? {
        if landed { landed = false; return .home }
        let now = Int((angle / (2 * .pi) * Double(notches)).rounded())
        defer { notch = now }
        guard now != notch else { return nil }
        away = true
        guard melt < 0.95 else { return nil }
        return .notch(strength: (0.3 + 0.15 * min(1, rate / 14)) * (1 - melt), edge: 0.75 - 0.3 * melt)
    }

    // MARK: The finger

    /// It brakes under the finger and has stopped within a fifth of a second.
    mutating func grab() {
        carry = moving ? spin : 0
        phase = .held
        gripped = false
    }

    /// The angle about the middle from `a` to `b`. Close to the middle it fades out, so the wheel never leaps.
    private static func turn(from a: CGPoint, to b: CGPoint, in size: CGSize) -> Double {
        let u = SIMD2(a.x - size.width / 2, a.y - size.height / 2), v = SIMD2(b.x - size.width / 2, b.y - size.height / 2)
        let least = NoopTurnHold.ring.lowerBound * min(size.width, size.height) / 2
        return atan2(u.x * v.y - u.y * v.x, dot(u, v)) * min(1, length(u) * length(v) / max(1, least * least))
    }

    mutating func drag(from a: CGPoint, to b: CGPoint, in size: CGSize, over time: TimeInterval) {
        let way = Self.turn(from: a, to: b, in: size)
        if !gripped { gripped = true; spin = 0 }
        angle += way
        if time > 0 { spin += (way / time - spin) * 0.6 }
    }

    mutating func letGo(at p: CGPoint, speed: CGVector, in size: CGSize) {
        // A flick can lift before a single move was seen: its speed is all there is.
        if gripped || speed != .zero {
            // Over a 120th of a second, so the finger's straight way is the wheel's round one.
            let b = CGPoint(x: p.x + speed.dx / 120, y: p.y + speed.dy / 120)
            spin = Self.turn(from: p, to: b, in: size) * 120
            if spin * carry > 0, abs(spin) > 2 { spin += carry }
        }
        spin = calm ? 0 : max(-Self.fastest, min(Self.fastest, spin))
        carry = 0
        phase = .coasting
        if abs(spin) <= Self.slow { land() }
    }

    mutating func tap(at p: CGPoint, in size: CGSize) { letGo(at: p, speed: .zero, in: size) }

    /// Home at once.
    mutating func lie() {
        let was = self
        self = NoopWheelTurn()
        notches = was.notches
        calm = was.calm
    }

    // MARK: Motion

    mutating func advance(by time: TimeInterval) { time.steps { step($0); return moving } }

    private mutating func step(_ dt: Double) {
        switch phase {
        case .still: break
        case .held:
            if !gripped { angle += spin * dt }
            spin *= exp(-dt / 0.06)
            carry *= exp(-dt / 0.12)
        case .coasting:
            spin -= (spin / Self.drag + (spin < 0 ? -Self.rub : Self.rub)) * dt
            angle += spin * dt
            if abs(spin) <= Self.slow { land() }
        case .landing:
            let way = home - angle
            guard abs(way) > 0.002, way * spin > 0 else { rest(); return }
            spin = (way < 0 ? -1 : 1) * (2 * braking * abs(way)).squareRoot()
            angle += spin * dt
        case .settling:
            let way = home - angle
            guard abs(way) > 0.002 || abs(spin) > 0.02 else { rest(); return }
            spin += (way * 10 - spin * 5.4) * dt
            angle += spin * dt
        }
    }

    /// Where its own friction would leave it, moved to the nearest place where the lines stand true: the last turn is a little
    /// longer or shorter than it would have been, and nobody can tell.
    private mutating func land() {
        let speed = abs(spin), full = 2 * Double.pi
        let time = Self.drag * log(1 + speed / (Self.drag * Self.rub)), way = Self.drag * (speed - Self.rub * time)
        home = ((angle + (spin < 0 ? -way : way)) / full).rounded() * full
        let left = (home - angle) * (spin < 0 ? -1 : 1)
        if speed > 0.5, left > 0, 2 * left / speed <= 4.7, speed * speed / (2 * left) <= 4 {
            braking = speed * speed / (2 * left)
            phase = .landing
        } else {
            home = ((angle + spin * 0.4) / full).rounded() * full
            phase = .settling
        }
    }

    private mutating func rest() {
        let turned = away
        lie()
        landed = turned
    }
}
