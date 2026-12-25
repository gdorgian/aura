import CoreGraphics
import Foundation

// MARK: - Neon's drawings
//
// One plain subject per topic in a few airbrushed lines, too large for its card and cut by the edge. Every topic has
// two hues of its own: a deep one at the left, where the words stand, and a second that bleeds in from one side.
//
// A subject is drawn in the space of the 195 x 180 pt square and placed for each format; the lines keep their width.

enum NeonTopic: String, CaseIterable {
    case sleep, vitals, stress, workout, journal, water, food, heart, steps, energy, weight, alarm, supplements, sober
    /// The busy cards' own, and the squares of the score pages.
    case day, hrv, breathing, temperature, debt, bedtime
    /// Weights, in Fitness: green, where cardio is blue.
    case strength
}

/// Where a card's words stand, from its left edge and top, in points. The picture is made for these.
struct NeonWords: Hashable {
    var areas: [CGRect] = []
    /// The areas that hold a large figure, which needs less.
    var figures: [CGRect] = []
    /// Chart marks: the drawing's lines pass behind them at a lower light.
    var marks: [CGRect] = []
    /// `gentle` lets the lines behind the words keep more of their light.
    func quiet(gentle: Bool, small: Float) -> [NeonCanvas.Quiet] {
        areas.map { .init(area: $0, below: gentle ? small : 0.131) } + figures.map { .init(area: $0, below: gentle ? 0.27 : 0.215) }
            + marks.map { .init(area: $0, below: 0.115, ownHue: true) }
    }
}

struct NeonPicture: Hashable {
    var topic: NeonTopic
    var size: CGSize
    var words = NeonWords()
    /// The darker fill for cards full of lines and figures.
    var calm = false
    /// The brightest the fill gets, for a card whose own small grey words may stand anywhere on it.
    var ceiling: Float?
    static let anywhere: Float = 0.028

    /// `lit` 0 is the card before its lines light up (and a day without data), 1 the finished one.
    func image(lit: Float = 1, pixels: CGFloat = 3) -> CGImage? {
        let gentle = topic == .sleep || topic == .vitals
        let canvas = NeonCanvas(size, quiet: words.quiet(gentle: gentle, small: topic == .vitals ? 0.157 : 0.140), gentle: gentle, lit: calm ? lit * 0.3 : lit)
        NeonPen(canvas, topic).draw(topic)
        if calm { canvas.sink(topic.deep, 0.66) }
        if let ceiling { canvas.dim(below: ceiling) }
        return canvas.picture(pixels: pixels)
    }
    func hash(into h: inout Hasher) { h.combine(topic); h.combine(size.width); h.combine(size.height); h.combine(words); h.combine(calm); h.combine(ceiling) }
}

extension NeonTopic {
    /// The colour a busy card sinks into.
    var deep: UInt32 {
        switch self {
        case .sleep, .debt, .bedtime: 0x120E3A
        case .workout, .hrv, .water, .breathing: 0x0A1638
        case .heart, .stress, .journal: 0x2A0A1C
        case .day: 0x16122E
        case .strength: 0x14200C
        default: 0x141414
        }
    }
}

/// Draws one topic on one canvas.
struct NeonPen {
    let c: NeonCanvas
    private let w: CGFloat, h: CGFloat
    /// The square's point that lands on `to`, and how much larger the subject is there.
    private let from: CGPoint, to: CGPoint, k: CGFloat
    private let isRow: Bool, isWide: Bool

    init(_ canvas: NeonCanvas, _ topic: NeonTopic) {
        c = canvas; w = canvas.size.width; h = canvas.size.height
        isRow = h < 130 && w > 300; isWide = !isRow && w > 300
        if isRow {
            // The most telling part of each subject, across the short card.
            let look: (CGFloat, CGFloat, CGFloat) = switch topic {
            case .stress: (150, 66, 0.72)
            case .workout: (146, 92, 0.66)
            case .steps: (140, 92, 0.70)
            case .water: (146, 104, 0.70)
            case .heart: (142, 84, 0.72)
            case .alarm: (142, 92, 0.70)
            case .sober: (142, 96, 0.64)
            case .journal: (128, 116, 0.80)
            case .energy: (148, 90, 0.66)
            case .supplements: (142, 92, 0.78)
            case .strength: (138, 104, 0.64)
            default: (142, 92, 0.70)
            }
            from = CGPoint(x: look.0, y: look.1); k = look.2; to = CGPoint(x: w - 74, y: h / 2)
        } else if isWide {
            from = CGPoint(x: 140, y: 92); k = h / 175; to = CGPoint(x: w - 92, y: h * 0.52)
        } else {
            from = CGPoint(x: 97.5, y: 90); k = max(w / 195, h / 180); to = CGPoint(x: w / 2, y: h / 2)
        }
    }

    // MARK: Tools

    private func q(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    /// From the square to the card.
    private func p(_ a: CGPoint) -> CGPoint { CGPoint(x: to.x + (a.x - from.x) * k, y: to.y + (a.y - from.y) * k) }
    private func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { p(q(x, y)) }
    /// A point as parts of the card.
    private func f(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: w * x, y: h * y) }

    /// The card's colours: `deep` under the words, `main` where the drawing stands, `foot` at the lower left, and the
    /// second hue round `at`.
    private func ground(_ deep: UInt32, _ main: UInt32, foot: UInt32, second: UInt32, at: CGPoint = CGPoint(x: 1.0, y: 0.05), reach: CGFloat = 1, _ strength: Float = 0.9) {
        c.field(NeonTint(.linear(f(0.02, 0.1), f(1, 0.7)), [(0, deep), (isRow || isWide ? 0.78 : 0.7, main), (1, main)]))
        c.bleed(foot, at: f(0.18, 1.12), w * 0.75, h * 0.46, 0.9)
        c.grounded()
        let r = (isRow ? 100 : isWide ? 150 : 96) * reach
        c.bleed(second, at: f(at.x, at.y), r * 1.05, r * 0.92, strength)
    }

    private func tint(_ a: UInt32, _ b: UInt32) -> NeonTint { NeonTint(.linear(p(80, 165), p(188, 20)), [(0, a), (1, b)]) }

    private func glow(_ curve: NeonCurve, _ a: UInt32, _ b: UInt32, core: UInt32, width: CGFloat = 11.5,
                      _ light: NeonAlong = [(0, 1), (1, 1)], _ focus: NeonAlong = [(0, 0.25), (1, 0.25)]) -> NeonLine {
        let s: CGFloat = isRow ? 0.82 : 1
        return NeonLine(curve: curve.map(p).even(), tint: tint(a, b), core: .flat(core), width: width * s, soft: min(4.3, width * 0.38) * s,
                        halo: 13 * s, light: light, focus: focus)
    }
    private func fill(_ curve: NeonCurve, _ a: UInt32, _ b: UInt32, soft: CGFloat = 4, _ strength: Float = 0.94) {
        c.shape(NeonCurve(points: curve.points.map(p), closed: true).path, tint(a, b), soft: soft, strength)
    }
    private func pool(_ hex: UInt32, _ at: CGPoint, _ rx: CGFloat, _ ry: CGFloat, turn: Double = 0, _ strength: Float, in shape: NeonCurve? = nil) {
        c.bleed(hex, at: p(at), rx * k, ry * k, turn: turn, strength, within: shape.map { NeonCurve(points: $0.points.map(p), closed: true).path })
    }
    /// The halo first, then the dark inside, then the line on the inside's edge.
    private func outlined(_ line: NeonLine, _ inside: () -> Void) { c.halo(line); inside(); c.body(line) }

    func draw(_ topic: NeonTopic) {
        switch topic {
        case .sleep: sleep()
        case .vitals: vitals()
        case .stress: stress()
        case .workout: workout()
        case .journal: journal()
        case .water: water()
        case .food: food()
        case .heart: heart()
        case .steps: steps()
        case .energy: energy()
        case .weight: weight()
        case .alarm: alarm()
        case .supplements: supplements()
        case .sober: sober()
        case .day: day()
        case .hrv: hrv()
        case .breathing: breathing()
        case .temperature: temperature()
        case .debt: debt()
        case .bedtime: bedtime()
        case .strength: strength()
        }
    }

    // MARK: Sleep: a crescent leaning back over the clouds

    private func sleep() {
        c.field(NeonTint(.linear(f(0, 0.1), f(1, 0.35)), [(0, 0x4A31BA), (0.55, 0x5A38C6), (1, 0x7442D6)]))
        c.bleed(0x24308E, at: f(0.42, 1.15), w * 0.80, h * 0.50, 0.9)
        c.grounded()
        let m: CGPoint, r: CGFloat
        if isRow { (m, r) = (q(w - 80, h * 0.45), 34) }
        else if isWide { (m, r) = (q(w - 104, h * 0.32), h * 0.275) }
        else { (m, r) = (p(147, 66), 52 * k) }
        let turn = -30.0, z = r / 62
        /// From the moon's own space (its radius 1, open to the right) to the card.
        func on(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let a = turn * .pi / 180
            return q(m.x + (x * cos(a) - y * sin(a)) * r, m.y + (x * sin(a) + y * cos(a)) * r)
        }
        // The sky glows on the open side.
        c.bleed(0x9A50EE, at: on(0.75, -0.25), r * 1.7, r * 1.45, 0.72)

        // The outer circle less a smaller one, half the radius further on.
        let off = 0.50, cut = 0.79, tip = acos((off * off + 1 - cut * cut) / (2 * off)), inner = atan2(sin(tip), cos(tip) - off)
        let outer = NeonCurve.function { t in let a = tip + (2 * .pi - 2 * tip) * t; return on(cos(a), sin(a)) }
        let hollow = NeonCurve.function { t in let a = -inner - (2 * .pi - 2 * inner) * t; return on(off + cut * cos(a), cut * sin(a)) }
        let whole = NeonCurve(points: outer.points + hollow.points, closed: true)
        let thin = isRow ? 0.72 : 1.0
        let pale = NeonTint(.linear(on(-0.6, 0.9), on(0.4, -1)), [(0, 0xCBB0FF), (0.5, 0xC4A4FF), (1, 0xC09CFF)])
        let rim = NeonLine(curve: outer, tint: pale, core: .flat(0xF3EAFF), width: 11 * thin, soft: 4.4 * thin, halo: 15 * thin, haloStrength: 0.40,
                           light: [(0, 0.2), (0.14, 0.88), (0.45, 1), (0.78, 0.95), (1, 0.62)], focus: [(0.1, 0), (0.34, 0.62), (0.55, 0.62), (0.85, 0)])
        let edge = NeonLine(curve: hollow, tint: .flat(0xAE86FA), core: .flat(0xF3EAFF), width: 8 * thin, soft: 4 * thin, halo: 9 * thin, haloStrength: 0.12,
                            light: [(0, 0.62), (0.3, 0.42), (0.7, 0.42), (1, 0.6)], focus: [(0, 0), (1, 0)])
        c.halo(rim)
        c.shape(whole.path, NeonTint(.linear(on(-1, 0.2), on(0.1, 0)), [(0, 0x4E35B4), (0.5, 0x35259A), (1, 0x3A2AA2)]), soft: 3 * thin)
        c.body(edge)
        c.body(rim)

        // Clouds, in the wide card's points from the moon's middle.
        func cloud(_ at: [CGPoint], _ top: UInt32, _ foot: UInt32, _ rim: UInt32, _ core: UInt32, light: NeonAlong, focus: NeonAlong, halo: Float) {
            let points = at.map { q(m.x + $0.x * z, m.y + $0.y * z) }, high = points.map(\.y).min() ?? 0
            let curve = NeonCurve.spline(points)
            let line = NeonLine(curve: curve, tint: .flat(rim), core: .flat(core), width: 12 * thin, soft: 5 * thin, halo: 15 * thin, haloStrength: halo, light: light, focus: focus)
            c.halo(line)
            c.shape(NeonCurve(points: curve.points + [q(points[points.count - 1].x, h + 90), q(points[0].x, h + 90)], closed: true).path,
                    NeonTint(.linear(q(0, high), q(0, h * 1.02)), [(0, top), (1, foot)]), soft: 4.5 * thin, 0.96)
            c.body(line)
        }
        if !isRow {
            cloud([q(-350, 126), q(-306, 104), q(-262, 100), q(-232, 116), q(-206, 108), q(-172, 112), q(-150, 138), q(-142, 176)],
                  0x1C3F9C, 0x10225F, 0x3C74E4, 0x9CC8FF, light: [(0, 0.5), (0.5, 0.62), (1, 0.4)], focus: [(0, 0), (1, 0)], halo: 0.22)
        }
        cloud([q(-99, 176), q(-92, 124), q(-71, 96), q(-43, 88), q(-31, 67), q(-7, 45), q(18, 42), q(37, 37), q(52, 18), q(74, 7), q(103, 8), q(136, 19), q(174, 41)],
              0x2560CE, 0x142E7E, 0x4E9CFF, 0xC4E6FF, light: [(0, 0.35), (0.3, 0.75), (0.52, 1), (0.8, 0.9), (1, 0.6)], focus: [(0.3, 0), (0.5, 0.42), (0.62, 0.1), (0.78, 0.30), (0.95, 0)], halo: 0.34)
    }

    // MARK: Vitals: an open blossom, four broad petals

    private func vitals() {
        // The words' own ground is a deep rust; past them the card rises to a warm orange. What a line gives up behind
        // the words goes back to the rust, so it never turns olive.
        let words = isRow ? 0.58 : 0.24
        c.field(NeonTint(.linear(f(0, 0.25), f(1, 0.6)), [(0, 0xBC4C0D), (1, 0xC04F0D)]))
        c.grounded()
        c.field(NeonTint(.linear(f(0, 0.25), f(1, 0.6)), [(0, 0xBE4D0E), (words, 0xC4540F), (words + 0.32, 0xE58228), (1, 0xEE902E)]))
        c.bleed(0xAE3E10, at: f(0.12, 1.14), w * 0.7, h * 0.46, 0.7)
        c.bleed(0xFAA438, at: f(0.98, 0.08), isRow ? 90 : 118, 92, 0.75)
        let o = q(137, 93)
        let half = [q(6, -3), q(24, -15), q(50, -33), q(76, -36), q(93, -20), q(98, 0)]
        let one = NeonCurve.spline(half) + NeonCurve.spline(half.reversed().map { q($0.x, -$0.y) })
        let petals = (0..<4).map { one.set(o, turn: 23 + Double($0) * 90) }
        // Without its lines (no data yet) the blossom still shows, as four deeper petals.
        let inside = NeonTint(.linear(p(50, 126), p(168, 56)), c.lit < 0.5 ? [(0, 0xAC400D), (1, 0xCC661A)] : [(0, 0xB94E0E), (0.45, 0xD66C15), (1, 0xF2962E)])
        let lines = petals.map { petal -> NeonLine in
            var line = glow(petal, 0, 0, core: 0xFFF4D8, width: 11, [(0, 0.8), (0.25, 0.92), (0.5, 1), (0.75, 0.92), (1, 0.8)], [(0, 0), (0.5, 0.32), (1, 0)])
            line.tint = NeonTint(.linear(p(44, 120), p(140, 74)), [(0, 0xEE9A44), (1, 0xFFD592)])
            return line
        }
        for line in lines { c.halo(line) }
        for (petal, line) in zip(petals, lines) {
            c.shape(NeonCurve(points: petal.points.map(p), closed: true).path, inside, soft: 3.5, 0.95)
            c.body(line)
        }
        let heart = NeonCurve.arc(o, 9, 0, 360, closed: true)
        fill(heart, 0xD8641A, 0xE8801E, soft: 2.5)
        c.body(glow(heart, 0xFFDC98, 0xFFE6B0, core: 0xFFFBEA, width: 7, [(0, 1), (1, 1)], [(0, 0.5), (1, 0.5)]))
    }

    // MARK: Stress: a whirlwind in one unbroken line

    private func stress() {
        ground(0xB42C38, 0xD23A44, foot: 0x6A1C66, second: 0xFF7A4C, at: q(1.02, 0.0), reach: 0.95, 0.9)
        c.bleed(0x7A2A9C, at: f(0.95, 1.08), 120, 70, 0.9)
        let turns = 3.45
        func at(_ t: Double, _ a: Double) -> CGPoint {
            let r = 88 * pow(1 - t, 1.25) + 9
            return q(163 - 36 * t + r * cos(a), 28 + 142 * t + r * 0.30 * sin(a) - 0.14 * r * cos(a))
        }
        // The body of the wind, from the widest turn to the ground.
        let wall = NeonCurve(points: stride(from: 0.02, through: 1, by: 0.05).map { at($0, .pi) } + stride(from: 1.0, through: 0.02, by: -0.05).map { at($0, 0) }, closed: true)
        // The front of each turn is bright and its far side dim. The light is set by the share of the line's length.
        func around(_ t: Double) -> Double { -1.0 - t * turns * 2 * .pi }
        let points = (0...600).map { at(Double($0) / 600, around(Double($0) / 600)) }
        var light: [(Double, Double)] = [], length = 0.0
        for i in 1..<points.count {
            length += hypot(points[i].x - points[i - 1].x, points[i].y - points[i - 1].y)
            guard i % 5 == 0 else { continue }
            let t = Double(i) / 600, u = min(1, max(0, (sin(around(t)) + 0.55) / 1.2))
            light.append((length, (0.34 + 0.66 * u * u * (3 - 2 * u)) * min(1, t / 0.05)))
        }
        light = light.map { ($0.0 / length, $0.1) }
        let line = glow(NeonCurve(points: points), 0xD070C8, 0xFFB090, core: 0xFFE9DC, width: 10.5, NeonAlong(list: light),
                        NeonAlong(list: light.map { ($0.0, max(0, $0.1 - 0.7) * 2 * (0.4 + 0.6 * sin($0.0 * 9 + 0.4))) }))
        c.halo(line)
        fill(wall, 0x5E1A66, 0xA6264E, soft: 7, 0.86)
        pool(0xE84A3C, q(168, 46), 60, 20, turn: -8, 0.55, in: wall)
        c.body(line)
    }

    // MARK: Workout: a kettlebell

    private func workout() {
        ground(0x1650B4, 0x2468DA, foot: 0x232E9E, second: 0x38C4F4, at: q(1.02, 0.02), 0.85)
        c.bleed(0x7A48E8, at: f(1.04, 0.98), 84, 74, 0.85)
        let at = q(147, 124), turn = 13.0
        let ball = NeonCurve.arc(.zero, 63, -52, 232).points
        let handle = NeonCurve.spline([q(-39, -50), q(-43, -66), q(-50, -86), q(-44, -108), q(-22, -118), q(22, -118), q(44, -108), q(50, -86), q(43, -66), q(39, -50)]).points
        let edge = NeonCurve(points: ball + handle, closed: true).even().set(at, turn: turn)
        let hole = NeonCurve.spline([q(-18, -65), q(-28, -80), q(-19, -94), q(0, -97), q(19, -94), q(28, -80), q(18, -65), q(0, -62)], closed: true).set(at, turn: turn)
        // Starts at the right shoulder, goes under the ball, up the left side and over the handle.
        let line = glow(edge, 0x5C96FA, 0x9CE4FF, core: 0xEAFBFF,
                        [(0, 0.35), (0.12, 0.2), (0.28, 0.35), (0.42, 0.7), (0.54, 1), (0.64, 0.75), (0.74, 1), (0.86, 0.7), (0.95, 0.4), (1, 0.35)],
                        [(0, 0), (0.42, 0.1), (0.54, 0.9), (0.62, 0.15), (0.74, 0.85), (0.86, 0.1), (1, 0)])
        outlined(line) {
            fill(edge, 0x1C2C96, 0x1F44B8)
            pool(0x5A38D8, q(176, 150), 56, 44, 0.75, in: edge)
            fill(hole, 0x2468DA, 0x34A8EC, soft: 3.4, 0.9)
        }
        c.body(glow(hole, 0x4C8CF4, 0x7CCCFA, core: 0xD8F4FF, width: 7, [(0, 0.35), (0.4, 0.7), (0.7, 0.35), (1, 0.35)], [(0, 0), (1, 0)]))
        // Where the ball's light catches it, well inside the edge.
        c.body(glow(NeonCurve.arc(.zero, 42, 188, 262).set(at, turn: turn), 0x4C84F0, 0x7CC0FA, core: 0xD8F4FF, width: 8, [(0, 0), (0.5, 0.5), (1, 0)], [(0, 0), (1, 0)]))
    }

    // MARK: Strength: a dumbbell, its far end past the edge

    private func strength() {
        ground(0x3A6A14, 0x55921C, foot: 0x124A38, second: 0xC4EC48, at: q(1.02, 0.0), 0.62)
        c.bleed(0x0E7064, at: f(1.02, 1.06), 110, 72, 0.8)
        let at = q(122, 112), turn = -28.0
        func block(_ left: CGFloat, _ right: CGFloat, _ half: CGFloat, _ round: CGFloat) -> NeonCurve {
            NeonCurve.polygon([q(right, half), q(left, half), q(left, -half), q(right, -half)], round: round).set(at, turn: turn)
        }
        let grip = block(10, 70, 12, 10)
        outlined(glow(grip, 0x9CD850, 0xD8F488, core: 0xFBFFDC, width: 8, [(0, 0.5), (0.5, 0.75), (1, 0.75)], [(0, 0), (1, 0)])) { fill(grip, 0x1E5A24, 0x4C8A20) }
        // From the back to the front, so each weight overlaps the one behind it.
        for (disc, power) in [(block(44, 84, 62, 19), 0.85), (block(-54, -8, 38, 17), 0.85), (block(-24, 16, 62, 19), 1.0)] {
            let line = glow(disc, 0x94DC4C, 0xE6FA8C, core: 0xFDFFE0, width: 10,
                            [(0, 0.3 * power), (0.14, 0.35 * power), (0.32, 0.6 * power), (0.46, power), (0.58, 0.75 * power), (0.66, power), (0.8, 0.45 * power), (1, 0.3 * power)],
                            [(0, 0), (0.3, 0), (0.45, 0.85 * power), (0.55, 0.1), (0.65, 0.7 * power), (0.76, 0), (1, 0)])
            outlined(line) {
                fill(disc, 0x12482C, 0x2E7422)
                pool(0x0C7468, q(158, 158), 50, 40, 0.7, in: disc)
            }
        }
    }

    // MARK: Journal: a pen's nib, its ink still wet

    private func journal() {
        ground(0xA83A72, 0xCB5C97, foot: 0x5C2468, second: 0xFF9C94, at: q(1.0, 0.0), 0.8)
        c.bleed(0x6E2C8C, at: f(0.9, 1.12), 110, 66, 0.85)
        let at = q(149, 82), turn = 36.0
        let half = [q(-28, -190), q(-28, -120), q(-26, -66), q(-37, -36), q(-36, -4), q(-20, 40), q(0, 84)]
        let left = NeonCurve.spline(half), right = NeonCurve.spline(half.reversed().map { q(-$0.x, $0.y) })
        let edge = (left + right).set(at, turn: turn)
        c.line(glow(.spline([q(99, 150), q(110, 163), q(128, 156), q(139, 168), q(156, 158), q(170, 168), q(192, 157), q(220, 164)]), 0xF0A0CC, 0xF8C0D0, core: 0xFFF0F4, width: 8,
                    [(0, 0.9), (0.3, 0.75), (0.7, 0.45), (1, 0.15)], [(0, 0.6), (0.4, 0)]))
        let line = glow(edge, 0xF4A8CE, 0xFFD0D2, core: 0xFFF4F4,
                        [(0, 0.5), (0.2, 0.6), (0.3, 1), (0.42, 0.8), (0.5, 1), (0.6, 0.5), (0.72, 0.62), (0.85, 0.35), (1, 0.3)],
                        [(0, 0), (0.24, 0.2), (0.33, 0.85), (0.42, 0.1), (0.5, 0.8), (0.56, 0), (1, 0)])
        outlined(line) {
            fill(edge, 0x7A2868, 0xB2447C)
            pool(0xE8627C, q(184, 20), 44, 44, 0.6, in: edge)
        }
        c.body(glow(NeonCurve(points: [q(0, 74), q(0, 8)]).even().set(at, turn: turn), 0xF4A8CE, 0xFFD0D2, core: 0xFFF4F4, width: 5.5, [(0, 0.9), (1, 0.6)], [(0, 0.2), (1, 0)]))
        c.body(glow(.arc(q(0, -2), 9, 90, 450, closed: true).set(at, turn: turn), 0xF4A8CE, 0xFFD0D2, core: 0xFFF4F4, width: 5.5, [(0, 0.8), (1, 0.8)], [(0, 0.2), (1, 0.2)]))
        c.body(glow(NeonCurve.spline([q(-26, -66), q(0, -60), q(26, -66)]).set(at, turn: turn), 0xF4A8CE, 0xFFD0D2, core: 0xFFF4F4, width: 6.5, [(0, 0.6), (1, 0.4)], [(0, 0), (1, 0)]))
    }

    // MARK: Water: a drop, half full

    private func water() {
        ground(0x066C86, 0x0C93AE, foot: 0x0A3F86, second: 0x58E6D2, at: q(1.02, 0.0), 0.8)
        c.bleed(0x1C54D0, at: f(1.0, 1.08), 110, 78, 0.85)
        let at = q(145, 106), turn = 9.0
        let half = [q(0, -122), q(-15, -88), q(-42, -42), q(-62, 2), q(-55, 40), q(-29, 62), q(0, 68)]
        let edge = (NeonCurve.spline(half) + NeonCurve.spline(half.reversed().map { q(-$0.x, $0.y) })).set(at, turn: turn)
        let wave = [q(-58, 8), q(-38, -2), q(-14, 6), q(10, 18), q(36, 14), q(60, 2)]
        let level = NeonCurve.spline(wave).set(at, turn: turn)
        let pool = NeonCurve(points: level.points + NeonCurve.spline([q(60, 2), q(55, 40), q(29, 62), q(0, 68), q(-29, 62), q(-55, 40), q(-58, 8)]).set(at, turn: turn).points, closed: true)
        let line = glow(edge, 0x4CC8EE, 0x96F4E8, core: 0xEAFFFC,
                        [(0, 0.7), (0.16, 1), (0.3, 0.75), (0.42, 0.9), (0.5, 0.55), (0.62, 0.25), (0.78, 0.5), (0.9, 0.85), (1, 0.7)],
                        [(0, 0.2), (0.17, 0.85), (0.28, 0.1), (0.42, 0.45), (0.5, 0), (0.88, 0.3), (1, 0.2)])
        outlined(line) {
            fill(edge, 0x0A4E92, 0x0A7C9C)
            fill(pool, 0x1348B0, 0x1C74D8, soft: 3.6, 0.92)
            self.pool(0x3CC4F0, q(158, 122), 44, 14, turn: 10, 0.55, in: pool)
        }
        c.body(glow(level, 0x58C0F6, 0x8CE4F8, core: 0xE6FBFF, width: 8, [(0, 0.45), (0.35, 0.9), (0.7, 0.8), (1, 0.4)], [(0, 0), (0.45, 0.4), (1, 0)]))
    }

    // MARK: Food: half an avocado

    private func food() {
        ground(0x1F6B34, 0x3C9636, foot: 0x0E4A44, second: 0xD8E64A, at: q(1.03, 0.04), 0.72)
        c.bleed(0x0F6E62, at: f(1.0, 1.1), 100, 60, 0.7)
        c.grounded()
        let at = q(144, 92), turn = 24.0
        let skin = [q(0, -94), q(25, -83), q(38, -50), q(53, -10), q(62, 30), q(46, 72), q(0, 90), q(-46, 72), q(-62, 30), q(-53, -10), q(-38, -50), q(-25, -83)]
        let edge = NeonCurve.spline(skin, closed: true).set(at, turn: turn, scale: 1.12)
        let flesh = NeonCurve.spline(skin.map { q($0.x * 0.74, $0.y * 0.80 + 2) }, closed: true).set(at, turn: turn, scale: 1.12)
        let pit = NeonCurve.arc(q(0, 32), 27, 40, 400, closed: true).set(at, turn: turn, scale: 1.12)
        let line = glow(edge, 0x9CD84C, 0xE6F27C, core: 0xFCFFDC,
                        [(0, 0.8), (0.12, 0.5), (0.3, 0.25), (0.45, 0.45), (0.58, 0.75), (0.72, 1), (0.86, 0.75), (0.94, 1), (1, 0.8)],
                        [(0, 0.3), (0.2, 0), (0.6, 0.1), (0.74, 0.85), (0.84, 0.1), (0.95, 0.7), (1, 0.3)])
        outlined(line) {
            fill(edge, 0x12502A, 0x226E2E)
            fill(flesh, 0x5C9C2E, 0xA8C840, soft: 6, 0.88)
        }
        let stone = glow(pit, 0xC8DC5C, 0xF0EE96, core: 0xFFFDE0, width: 7.5, [(0, 0.25), (0.35, 0.9), (0.6, 0.8), (1, 0.25)], [(0, 0), (0.45, 0.4), (0.7, 0), (1, 0)])
        outlined(stone) {
            fill(pit, 0x4A3A12, 0x6E4C18)
            pool(0xB07A2C, q(128, 114), 16, 14, 0.7, in: pit)
        }
    }

    // MARK: Heart: one line, nearly gone in places

    private func heart() {
        ground(0xA81848, 0xD62A62, foot: 0x641050, second: 0xFF6C9E, at: q(1.02, 0.0), 0.85)
        c.bleed(0xFF6A3C, at: f(1.04, 0.92), 80, 60, 0.7)
        let at = q(143, 84), turn = 8.0, scale: CGFloat = 1.14
        let left = NeonCurve.spline([q(-3, 84), q(-39, 48), q(-71, 6), q(-76, -34), q(-48, -60), q(-16, -50), q(1, -20)])
        let right = NeonCurve.spline([q(1, -20), q(17, -52), q(48, -62), q(78, -34), q(74, 8), q(41, 50), q(-3, 84)])
        let edge = (left + right).set(at, turn: turn, scale: scale)
        let line = glow(edge, 0xF890B4, 0xFFC4D2, core: 0xFFF2F4,
                        [(0, 0.55), (0.10, 0.28), (0.22, 0.6), (0.36, 1), (0.47, 0.55), (0.55, 0.9), (0.66, 1), (0.78, 0.35), (0.88, 0.12), (1, 0.55)],
                        [(0, 0.1), (0.2, 0), (0.34, 0.95), (0.44, 0.1), (0.58, 0.15), (0.65, 0.7), (0.74, 0), (1, 0.1)])
        outlined(line) {
            fill(edge, 0x8C1244, 0xB81E50, 0.92)
            pool(0xFF5A54, q(178, 118), 52, 46, 0.6, in: edge)
        }
    }

    // MARK: Steps: two soles, one after the other

    private func steps() {
        ground(0x0A6B50, 0x149468, foot: 0x0B4A58, second: 0x7CF0A0, at: q(1.02, 0.0), 0.72)
        c.bleed(0x1287A8, at: f(1.02, 1.05), 96, 72, 0.8)
        let toe = [q(-12, 2), q(-31, -18), q(-37, -52), q(-27, -88), q(-2, -103), q(24, -90), q(36, -56), q(33, -20), q(20, 0), q(4, 5)]
        let heel = [q(-22, 26), q(-2, 22), q(18, 24), q(25, 46), q(17, 72), q(-2, 80), q(-20, 70), q(-27, 46)]
        func sole(_ at: CGPoint, _ turn: Double, _ scale: CGFloat, _ power: Double) {
            for (i, part) in [toe, heel].enumerated() {
                let edge = NeonCurve.spline(part, closed: true).set(at, turn: turn, scale: scale)
                let line = glow(edge, 0x5CE0A8, 0xB4FFC4, core: 0xF0FFF2, width: 10,
                                i == 0 ? [(0, 0.45 * power), (0.2, 0.8 * power), (0.38, power), (0.55, 0.65 * power), (0.75, 0.3 * power), (1, 0.45 * power)]
                                    : [(0, 0.5 * power), (0.3, 0.35 * power), (0.6, 0.6 * power), (0.85, power), (1, 0.5 * power)],
                                [(0, 0), (0.25, 0.1), (0.38, 0.8 * power), (0.5, 0.05), (1, 0)])
                outlined(line) { fill(edge, 0x0A4A4A, 0x0C6A52, 0.92) }
            }
            // The tread.
            for y in [-66.0, -44, -22] as [CGFloat] {
                c.body(glow(NeonCurve.spline([q(-19, y + 4), q(0, y - 3), q(20, y + 3)]).set(at, turn: turn, scale: scale), 0x3CB88C, 0x7CE4AC, core: 0xD8FFE4, width: 6,
                            [(0, 0.25 * power), (0.5, 0.6 * power), (1, 0.2 * power)], [(0, 0), (1, 0)]))
            }
        }
        sole(q(192, 70), 18, 0.94, 0.7)
        sole(q(114, 126), 18, 0.94, 1)
    }

    // MARK: Energy: a bolt

    private func energy() {
        ground(0x80520A, 0xBC8410, foot: 0x6E2E14, second: 0xFFE04A, at: q(1.0, 0.0), 0.75)
        c.bleed(0xE2503A, at: f(1.04, 1.04), 92, 70, 0.75)
        let edge = NeonCurve.polygon([q(170, -26), q(92, 100), q(138, 100), q(108, 206), q(211, 74), q(163, 74), q(194, -26)], round: 9)
        // Starts on the top edge, off the card, and runs down the right side first or the left: read off in the pictures.
        let line = glow(edge, 0xF6B43C, 0xFFE884, core: 0xFFFBE0,
                        [(0, 0.8), (0.12, 1), (0.24, 0.85), (0.34, 0.5), (0.48, 0.7), (0.62, 0.35), (0.76, 0.75), (0.88, 0.45), (1, 0.8)],
                        [(0, 0.1), (0.13, 0.9), (0.24, 0.3), (0.36, 0), (0.7, 0), (0.77, 0.5), (0.86, 0), (1, 0.1)])
        outlined(line) {
            fill(edge, 0x9C4A12, 0xB8760C, 0.92)
            pool(0xF08A2C, q(154, 92), 44, 22, turn: -30, 0.7, in: edge)
        }
    }

    // MARK: Weight: a scale from above

    private func weight() {
        ground(0x4A4F86, 0x6D72AE, foot: 0x2E3260, second: 0xE8B49C, at: q(1.02, 0.0), 0.72)
        c.bleed(0x8E6CC0, at: f(1.0, 1.05), 100, 70, 0.6)
        let at = q(150, 112), turn = -13.0
        let edge = NeonCurve.polygon([q(-84, -84), q(84, -84), q(84, 84), q(-84, 84)], round: 34).set(at, turn: turn)
        let window = (NeonCurve.arc(q(0, -8), 54, 188, 352) + NeonCurve.spline([q(53, -15), q(48, 2), q(30, 7), q(0, 8), q(-30, 7), q(-48, 2), q(-53, -15)])).set(at, turn: turn)
        let line = glow(edge, 0xAAB2F0, 0xF2D6D0, core: 0xFFF8F6,
                        [(0, 0.9), (0.12, 0.6), (0.25, 0.4), (0.5, 0.25), (0.68, 0.45), (0.8, 0.85), (0.92, 1), (1, 0.9)],
                        [(0, 0.4), (0.1, 0), (0.75, 0), (0.9, 0.85), (1, 0.4)])
        outlined(line) {
            fill(edge, 0x34386E, 0x5A5C98)
            pool(0x9A6CB0, q(186, 150), 60, 50, 0.5, in: edge)
            fill(window, 0x23264E, 0x3A3A72, soft: 3.2, 0.92)
        }
        c.body(glow(NeonCurve(points: window.points, closed: true), 0xA0A8E8, 0xE6CCD0, core: 0xFFF8F6, width: 7.5, [(0, 0.5), (0.25, 0.95), (0.5, 0.6), (0.75, 0.3), (1, 0.5)], [(0, 0), (0.25, 0.4), (0.5, 0), (1, 0)]))
        func hand(_ a: Double, _ from: CGFloat, _ to: CGFloat) -> NeonCurve {
            let r = a * .pi / 180
            return NeonCurve(points: [q(cos(r) * from, sin(r) * from), q(cos(r) * to, sin(r) * to)]).even().set(q(at.x, at.y), turn: turn)
                .map { q($0.x + 8 * sin(turn * .pi / 180), $0.y - 8 * cos(turn * .pi / 180)) }
        }
        for a in stride(from: 207.0, through: 333, by: 21) {
            c.body(glow(hand(a, 34, 42), 0xB4BCF4, 0xF0D8DA, core: 0xFFFFFF, width: 4.4, [(0, 0.75), (1, 0.75)], [(0, 0), (1, 0)]))
        }
        c.line(glow(hand(296, 0, 34), 0xFFB48C, 0xFFD0B0, core: 0xFFFFFF, width: 6, [(0, 0.8), (1, 1)], [(0, 0.4), (1, 0.8)]))
    }

    // MARK: Alarm: a clock with two bells, at first light

    private func alarm() {
        ground(0x252C74, 0x4A3F96, foot: 0x171C54, second: 0xFF9A78, at: q(1.02, 1.0), reach: 1.05, 0.95)
        c.bleed(0xF06A9A, at: f(1.04, 0.42), 80, 56, 0.75)
        c.grounded()
        let at = q(144, 108), turn = 10.0
        for (a, power) in [(-126.0, 1.0), (-54.0, 0.8)] {
            let r = a * .pi / 180, o = q(cos(r) * 73, sin(r) * 73)
            let dome = (NeonCurve.arc(o, 27, a - 92, a + 92) + NeonCurve(points: [q(o.x + 27 * cos(r + 1.6), o.y + 27 * sin(r + 1.6)), q(o.x + 27 * cos(r - 1.6), o.y + 27 * sin(r - 1.6))])).set(at, turn: turn)
            let line = glow(NeonCurve(points: dome.points, closed: true), 0xE8A0D8, 0xFFC4B4, core: 0xFFF4EC, width: 10,
                            [(0, 0.5 * power), (0.3, power), (0.6, 0.6 * power), (1, 0.5 * power)], [(0, 0), (0.3, 0.7 * power), (0.55, 0), (1, 0)])
            outlined(line) { fill(dome, 0x3A2C80, 0x70418E) }
        }
        for (a, power) in [(128.0, 0.7), (52.0, 0.6)] {
            let r = a * .pi / 180
            c.line(glow(NeonCurve(points: [q(cos(r) * 62, sin(r) * 62), q(cos(r) * 82, sin(r) * 82)]).even().set(at, turn: turn), 0xD890D8, 0xFFB8A4, core: 0xFFF4EC, width: 10, [(0, power), (1, power)]))
        }
        let rim = NeonCurve.arc(.zero, 60, 90, 450, closed: true).set(at, turn: turn)
        let line = glow(rim, 0xD890E0, 0xFFC8B0, core: 0xFFF6EE,
                        [(0, 0.55), (0.18, 0.8), (0.34, 1), (0.5, 0.7), (0.7, 0.5), (0.85, 0.9), (1, 0.55)], [(0, 0), (0.2, 0.2), (0.34, 0.9), (0.46, 0), (0.75, 0), (0.86, 0.5), (1, 0)])
        outlined(line) {
            fill(rim, 0x222466, 0x4A3084)
            pool(0xE86A80, q(182, 142), 46, 40, 0.65, in: rim)
        }
        c.line(glow(NeonCurve(points: [q(0, 0), q(0, -38)]).even().set(at, turn: turn), 0xFFC4B0, 0xFFE0CC, core: 0xFFFFFF, width: 7.5, [(0, 0.9), (1, 0.9)], [(0, 0.5), (1, 0.5)]))
        c.line(glow(NeonCurve(points: [q(0, 0), q(25, 13)]).even().set(at, turn: turn), 0xFFC4B0, 0xFFE0CC, core: 0xFFFFFF, width: 7.5, [(0, 0.9), (1, 0.8)], [(0, 0.5), (1, 0.4)]))
    }

    // MARK: Supplements: a capsule and a tablet

    private func supplements() {
        ground(0x7A2C98, 0xA244BC, foot: 0x3F2080, second: 0xFFC05C, at: q(1.0, 0.0), 0.8)
        c.bleed(0x4C3CC8, at: f(0.98, 1.08), 100, 66, 0.8)
        let at = q(141, 84), turn = -44.0, r: CGFloat = 43, l: CGFloat = 66
        let right = NeonCurve.arc(q(l, 0), r, -90, 90), left = NeonCurve.arc(q(-l, 0), r, 90, 270)
        let edge = NeonCurve(points: left.points + right.points + [left.points[0]], closed: true).even().set(at, turn: turn)
        let seam = [q(2, -r), q(9, -r * 0.4), q(9, r * 0.4), q(2, r)]
        let half = NeonCurve(points: (NeonCurve.spline(seam) + NeonCurve(points: right.points.reversed())).points, closed: true).set(at, turn: turn)
        let line = glow(edge, 0xD89AF4, 0xFFDC9C, core: 0xFFF8EA,
                        [(0, 0.35), (0.14, 0.7), (0.30, 1), (0.42, 0.75), (0.56, 1), (0.66, 0.8), (0.76, 0.35), (0.9, 0.2), (1, 0.35)],
                        [(0, 0), (0.15, 0.1), (0.29, 0.85), (0.4, 0.1), (0.55, 0.6), (0.65, 0), (1, 0)])
        outlined(line) {
            fill(edge, 0x4E1E80, 0x7A2C9A)
            fill(half, 0xC85A6C, 0xE8963C, soft: 3.4, 0.85)
        }
        c.body(glow(NeonCurve.spline(seam).set(at, turn: turn), 0xF0B0D8, 0xFFDCA0, core: 0xFFF8EA, width: 7.5, [(0, 0.8), (0.5, 0.7), (1, 0.4)], [(0, 0), (1, 0)]))
        let pill = NeonCurve.arc(q(180, 160), 25, 100, 460, closed: true)
        let round = glow(pill, 0xB48CFF, 0xDCB4FF, core: 0xFAF0FF, width: 9.5, [(0, 0.4), (0.3, 0.9), (0.6, 0.7), (1, 0.4)], [(0, 0), (0.32, 0.6), (0.5, 0), (1, 0)])
        outlined(round) { fill(pill, 0x3C2488, 0x5E34A8) }
        c.body(glow(NeonCurve(points: [q(168, 172), q(192, 148)]).even(), 0xA884F4, 0xCCA8FC, core: 0xFAF0FF, width: 5.5, [(0, 0.6), (1, 0.5)], [(0, 0), (1, 0)]))
    }

    // MARK: Sober: a small boat on calm water

    private func sober() {
        ground(0x15605E, 0x2C8C86, foot: 0x0E3C5A, second: 0xFFC890, at: q(1.02, 0.02), 0.85)
        let sea: CGFloat = 146
        let at = q(144, 86), turn = -5.0
        let main = NeonCurve.spline([q(8, -96), q(34, -62), q(56, -22), q(66, 18)]) + NeonCurve.spline([q(66, 18), q(36, 22), q(8, 20)]) + NeonCurve(points: [q(8, 20), q(8, -96)]).even()
        let jib = NeonCurve.spline([q(-6, -78), q(-26, -40), q(-52, 16)]) + NeonCurve.spline([q(-52, 16), q(-28, 21), q(-6, 20)]) + NeonCurve(points: [q(-6, 20), q(-6, -78)]).even()
        for (sail, power) in [(jib, 0.8), (main, 1.0)] {
            let edge = NeonCurve(points: sail.points, closed: true).set(at, turn: turn, scale: 1.08)
            let line = glow(edge, 0x8CE0CC, 0xFFE4BC, core: 0xFFFDF4, width: 9.5,
                            [(0, 0.9 * power), (0.2, power), (0.42, 0.7 * power), (0.6, 0.4 * power), (0.8, 0.5 * power), (1, 0.9 * power)],
                            [(0, 0.3), (0.17, 0.8 * power), (0.34, 0), (1, 0.2)])
            outlined(line) {
                fill(edge, 0x14545C, 0x3C8A84, 0.92)
                pool(0xF0A878, q(178, 66), 44, 44, 0.45, in: edge)
            }
        }
        let hull = NeonCurve.spline([q(-66, 34), q(0, 39), q(72, 33), q(56, 60), q(20, 68), q(-26, 67), q(-52, 56)], closed: true).set(at, turn: turn, scale: 1.08)
        let line = glow(hull, 0x7CD8D0, 0xF8DCB8, core: 0xFFFDF4, width: 9.5, [(0, 0.8), (0.3, 0.7), (0.42, 0.9), (0.6, 0.3), (0.85, 0.5), (1, 0.8)], [(0, 0.1), (0.4, 0.5), (0.5, 0), (1, 0.1)])
        outlined(line) { fill(hull, 0x0C3A50, 0x1A5A66) }
        // The water in front of the hull.
        let top = NeonCurve.spline([q(-800, sea + 6), q(-60, sea + 5), q(40, sea + 7), q(96, sea + 4), q(150, sea + 9), q(204, sea + 4), q(500, sea + 8)])
        let water = NeonCurve(points: top.points + [q(500, 300), q(-800, 300)], closed: true)
        let edge = glow(top, 0x3CB4B0, 0x9CE8D8, core: 0xF0FFFA, width: 8.5, [(0, 0.1), (0.62, 0.2), (0.70, 0.7), (0.735, 0.95), (0.78, 0.5), (1, 0.3)], [(0, 0), (0.7, 0.1), (0.735, 0.6), (0.77, 0)])
        outlined(edge) {
            fill(water, 0x0C3E5E, 0x145C70, soft: 5, 0.9)
            pool(0x5CC4B4, q(152, sea + 22), 46, 9, 0.45, in: water)
        }
    }

    // MARK: Your day: a low sun over the evening

    private func day() {
        ground(0x3A2C74, 0x7A3C80, foot: 0x1C2360, second: 0xFF9A5C, at: q(1.0, 0.5), 0.9)
        let m = isWide ? q(w - 96, h * 0.66) : p(140, 116), r: CGFloat = isWide ? 78 : 58 * k
        let sun = NeonLine(curve: .arc(m, r, 150, 390), tint: .flat(0xFFB884), core: .flat(0xFFF0DC), light: [(0, 0.1), (0.3, 0.8), (0.55, 1), (0.8, 0.6), (1, 0.1)], focus: [(0, 0), (0.5, 0.6), (1, 0)])
        c.halo(sun)
        c.shape(NeonCurve.arc(m, r, 0, 360, closed: true).path, NeonTint(.linear(q(m.x, m.y - r), q(m.x, m.y + r)), [(0, 0xE0705C), (1, 0x7A3474)]), 0.9)
        c.body(sun)
        let ridge = NeonCurve.spline([q(-30, h * 0.80), q(w * 0.3, h * 0.74), q(w * 0.62, h * 0.80), q(w * 0.85, h * 0.70), q(w + 40, h * 0.74)])
        c.shape(NeonCurve(points: ridge.points + [q(w + 40, h + 60), q(-30, h + 60)], closed: true).path, .flat(0x1E1E58), soft: 6, 0.95)
    }

    // MARK: Heart rate variability: beats that do not come evenly

    private func hrv() {
        ground(0x1C5C78, 0x2A84A0, foot: 0x223A7C, second: 0x7CE8D0, at: q(1.02, 0.0), 0.75)
        let line = NeonCurve.spline([q(-800, 112), q(60, 112), q(88, 112), q(99, 104), q(108, 113), q(120, 44), q(136, 148), q(148, 108), q(162, 110),
                                     q(178, 62), q(194, 138), q(206, 110), q(240, 110), q(500, 110)])
        let below = NeonCurve(points: line.points + [q(500, 320), q(-800, 320)], closed: true)
        let beat = glow(line, 0x7CC4F4, 0xB0FAE4, core: 0xF0FFFA, [(0, 0.2), (0.52, 0.35), (0.57, 0.85), (0.63, 1), (0.70, 0.75), (0.76, 0.85), (0.84, 0.4), (1, 0.3)],
                        [(0, 0), (0.56, 0), (0.60, 0.8), (0.66, 0.4), (0.71, 0), (1, 0)])
        // Its lower half is part of the ground, so a held beat fades into the right one of the two.
        fill(below, 0x20387E, 0x2A5C9C, soft: 4.5, 0.9)
        c.grounded()
        outlined(beat) {
            fill(below, 0x20387E, 0x2A5C9C, soft: 4.5, 0.9)
            pool(0x5A44B4, q(186, 178), 90, 40, 0.7, in: below)
        }
    }

    // MARK: Breathing: two lungs

    private func breathing() {
        ground(0x2A5AA8, 0x4C86D0, foot: 0x243A86, second: 0xB8D8FF, at: q(1.02, 0.0), 0.7)
        c.bleed(0x8C6CE0, at: f(1.04, 1.0), 92, 72, 0.7)
        let at = q(148, 92), scale: CGFloat = 0.86
        let lobe = [q(-9, -14), q(-14, -48), q(-30, -64), q(-49, -44), q(-63, -2), q(-68, 44), q(-56, 64), q(-32, 54), q(-12, 38), q(-8, 14)]
        for side in [1.0, -1.0] as [CGFloat] {
            let edge = NeonCurve.spline(lobe.map { q($0.x * side, $0.y) }, closed: true).set(at, turn: 5, scale: scale)
            let power = side > 0 ? 1.0 : 0.85
            let line = glow(edge, 0x9CB8F8, 0xD4ECFF, core: 0xF8FCFF, [(0, 0.4 * power), (0.2, 0.85 * power), (0.4, power), (0.62, 0.7 * power), (0.8, 0.35 * power), (1, 0.4 * power)],
                            [(0, 0), (0.22, 0.3), (0.38, 0.8 * power), (0.55, 0), (1, 0)])
            outlined(line) {
                fill(edge, 0x22307E, 0x2F58AC)
                pool(0x7C5CD8, q(at.x - side * 28, 122), 30, 28, 0.6, in: edge)
            }
        }
        for side in [1.0, -1.0] as [CGFloat] {
            c.line(glow(NeonCurve.spline([q(0, -112), q(0, -60), q(-3 * side, -38), q(-26 * side, -12)]).set(at, turn: 5, scale: scale), 0x9CB8F8, 0xD4ECFF, core: 0xF8FCFF, width: 9,
                        [(0, 0.8), (0.5, 0.9), (1, 0.15)], [(0, 0.1), (0.5, 0.3), (1, 0)]))
        }
    }

    // MARK: Skin temperature: a thermometer

    private func temperature() {
        ground(0xA8431C, 0xD0602A, foot: 0x6E2348, second: 0xFFC060, at: q(1.0, 0.0), 0.8)
        c.bleed(0xC03C80, at: f(1.02, 1.05), 90, 66, 0.75)
        let at = q(140, 88), turn = 30.0, scale: CGFloat = 1.12
        let edge = NeonCurve(points: NeonCurve.arc(q(0, 58), 34, -58, 238).points + NeonCurve.arc(q(0, -120), 18, 180, 360).points, closed: true).even().set(at, turn: turn, scale: scale)
        let line = glow(edge, 0xFFB07C, 0xFFDC9C, core: 0xFFF8E8, [(0, 0.4), (0.12, 0.35), (0.25, 0.7), (0.38, 1), (0.52, 0.8), (0.7, 0.8), (0.82, 0.5), (1, 0.4)],
                        [(0, 0), (0.25, 0), (0.36, 0.85), (0.46, 0.1), (0.62, 0.2), (1, 0)])
        outlined(line) { fill(edge, 0x7A2448, 0xA83E30) }
        c.line(glow(NeonCurve(points: [q(0, 58), q(0, -42)]).even().set(at, turn: turn, scale: scale), 0xFF7A5C, 0xFFB45C, core: 0xFFF0D8, width: 12, [(0, 0.9), (1, 0.9)], [(0, 0.5), (0.6, 0.1), (1, 0.4)]))
        c.bleed(0xFF9468, at: p(NeonCurve(points: [q(0, 58)]).set(at, turn: turn, scale: scale).points[0]), 17 * k, 17 * k, 0.85)
        for y in [-84.0, -60, -36, -12] as [CGFloat] {
            c.body(glow(NeonCurve(points: [q(32, y), q(46, y)]).even().set(at, turn: turn, scale: scale), 0xFFB07C, 0xFFDC9C, core: 0xFFF8E8, width: 5.5, [(0, 0.65), (1, 0.5)], [(0, 0), (1, 0)]))
        }
    }

    // MARK: Sleep debt: a candle burnt low

    private func debt() {
        ground(0x4A2C8C, 0x7040B0, foot: 0x2A2068, second: 0xE0569C, at: q(1.04, 0.04), 0.7)
        let at = q(163, 92), scale: CGFloat = 1.0
        c.bleed(0xE8708C, at: p(at.x, at.y - 34), 56 * k, 54 * k, 0.45)
        c.grounded()
        // The body with its melted rim; one run of wax hangs over the left side.
        let body = NeonCurve.spline([q(-34, 120), q(-34, 62), q(-36, 24), q(-30, 8), q(-14, 11), q(2, 15), q(18, 9), q(31, 4), q(37, 22), q(35, 70), q(35, 120)]).set(at, scale: scale)
        let line = glow(body, 0xD88CE0, 0xFFC4DC, core: 0xFFF2FA, [(0, 0.2), (0.2, 0.55), (0.4, 1), (0.55, 0.85), (0.68, 1), (0.85, 0.6), (1, 0.3)], [(0, 0), (0.33, 0.1), (0.42, 0.8), (0.52, 0.2), (0.66, 0.6), (0.8, 0), (1, 0)])
        c.halo(line)
        fill(body, 0x3A2278, 0x8A4696)
        pool(0xF08C9C, q(at.x + 2, at.y + 22), 30, 22, 0.6, in: body)
        c.body(glow(NeonCurve.spline([q(-16, 16), q(-19, 36), q(-17, 56), q(-9, 57), q(-7, 38), q(-4, 20)]).set(at, scale: scale), 0xD88CE0, 0xFFC4DC, core: 0xFFF2FA, width: 6.5,
                    [(0, 0), (0.2, 0.6), (0.5, 0.9), (0.8, 0.5), (1, 0)], [(0, 0), (1, 0)]))
        c.body(line)
        c.body(glow(NeonCurve(points: [q(1, 13), q(1, -8)]).even().set(at, scale: scale), 0x5A2C70, 0x6A3470, core: 0x8A4A80, width: 4, [(0, 0.9), (1, 0.9)], [(0, 0), (1, 0)]))
        let flame = NeonCurve.spline([q(1, -2), q(-14, -14), q(-13, -32), q(0, -50), q(5, -66), q(14, -44), q(17, -24), q(12, -8)], closed: true).set(at, scale: scale)
        outlined(glow(flame, 0xFFA86C, 0xFFDC9C, core: 0xFFFBEE, width: 9.5, [(0, 0.7), (0.3, 0.9), (0.55, 1), (0.8, 0.8), (1, 0.7)], [(0, 0), (0.35, 0.5), (0.55, 0.9), (0.75, 0.2), (1, 0)])) {
            fill(flame, 0xB83A6C, 0xF07850, soft: 3.4)
        }
    }

    // MARK: Bedtime: a lamp by the bed

    private func bedtime() {
        ground(0x1C3A84, 0x2C4AA0, foot: 0x141F5C, second: 0x6C4CD0, at: q(1.02, 0.0), 0.7)
        c.bleed(0xE0708C, at: q(168, 104), 66, 52, 0.6)
        c.grounded()
        let at = q(160, 88), scale: CGFloat = 1.0
        let foot = NeonCurve.spline([q(-7, -12), q(-9, 8), q(-25, 26), q(-30, 50), q(-20, 70), q(0, 74), q(20, 70), q(30, 50), q(25, 26), q(9, 8), q(7, -12)]).set(at, scale: scale)
        outlined(glow(foot, 0xF0A0A0, 0xFFD4B0, core: 0xFFF8E8, width: 9.5, [(0, 0.8), (0.2, 0.9), (0.4, 0.5), (0.6, 0.3), (0.8, 0.6), (1, 0.8)], [(0, 0.3), (0.2, 0.6), (0.4, 0), (1, 0.2)])) { fill(foot, 0x24246C, 0x5A3C94) }
        let shade = NeonCurve.polygon([q(-27, -80), q(27, -80), q(56, -14), q(-56, -14)], round: 9).set(at, scale: scale)
        outlined(glow(shade, 0xFFB078, 0xFFE0AC, core: 0xFFFBEE, [(0, 0.6), (0.25, 0.6), (0.45, 1), (0.6, 1), (0.8, 0.9), (1, 0.6)], [(0, 0), (0.4, 0.4), (0.52, 0.9), (0.64, 0.5), (0.8, 0.2), (1, 0)])) {
            fill(shade, 0xE07850, 0x8C3C88, 0.97)
        }
    }
}
