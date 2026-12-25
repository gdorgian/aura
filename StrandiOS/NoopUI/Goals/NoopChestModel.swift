import Foundation
import Metal
import simd

// The chest every reward comes in, built from code: mouldings swept around one rounded plan, so every corner is one
// clean curve. `Tools/aura-chest` draws the small stills from this same file, so no two boxes in Aura differ.
// Units: the box is 2.4 wide and its rim lies at y = 0; the front faces -z.

struct NoopChestModel {
    /// What a surface is made of. Must match the materials in AuraChestShader.metal.
    enum Stuff: Int { case fluted, polished, brushed, velvet, sunray, cushion }
    /// What a part moves with.
    enum Joint: Int { case box, lid, clasp }

    struct Vertex {
        /// The point; w is the joint times 8 plus the material.
        var at: SIMD4<Float>
        /// The way it faces; w runs once around for the flutes.
        var out: SIMD4<Float>
    }

    private(set) var vertices: [Vertex] = []
    private(set) var indices: [UInt32] = []

    private typealias Way = (Float) -> SIMD2<Float>

    init() {
        let pi = Float.pi
        // Base: a plinth, an ogee and a bead.
        sweep(.polished, .box, [Self.line([-0.10, -0.86], [0.035, -0.86]), Self.arc([0.035, -0.84], 0.02, -pi / 2, 0)], 5)
        sweep(.brushed, .box, [Self.swell([0.055, -0.84], [0.055, -0.775], 0.004)], 5)
        sweep(.polished, .box, [Self.arc([0.043, -0.775], 0.012, 0, pi / 2), Self.line([0.043, -0.763], [0.036, -0.763]),
                                Self.arc([0.036, -0.733], 0.030, -pi / 2, -pi), Self.arc([-0.012, -0.733], 0.018, 0, pi / 2),
                                Self.arc([0.000, -0.697], 0.016, -pi / 2, pi / 2)], 6)
        sweep(.fluted, .box, [Self.line([-0.012, -0.681], [-0.012, -0.176])], 2)
        // The box's rim.
        sweep(.polished, .box, [Self.arc([0.000, -0.160], 0.016, -pi / 2, pi / 2), Self.arc([0.034, -0.144], 0.030, pi, pi / 2),
                                Self.line([0.034, -0.114], [0.040, -0.114]), Self.arc([0.040, -0.104], 0.010, -pi / 2, 0)], 6)
        sweep(.brushed, .box, [Self.swell([0.050, -0.104], [0.050, -0.022], 0.005)], 5)
        sweep(.polished, .box, [Self.arc([0.034, -0.022], 0.016, 0, pi / 2), Self.swell([0.034, -0.006], [-0.075, -0.006], 0.005),
                                Self.arc([-0.075, -0.018], 0.012, pi / 2, pi), Self.line([-0.087, -0.018], [-0.087, -0.050])], 5)
        sweep(.velvet, .box, [Self.line([-0.090, -0.045], [-0.100, -0.52]), Self.arc([-0.20, -0.52], 0.10, 0, -pi / 2)], 14)
        cap(.velvet, .box, offset: -0.20, foot: -0.62, rise: 0.05, up: true)

        // The lid: its own rim, then one long curve up to the top.
        sweep(.polished, .lid, [Self.line([-0.087, 0.040], [-0.087, 0.018]), Self.arc([-0.075, 0.018], 0.012, pi, pi * 1.5),
                                Self.swell([-0.075, 0.006], [0.034, 0.006], 0.005), Self.arc([0.034, 0.022], 0.016, -pi / 2, 0)], 5)
        sweep(.brushed, .lid, [Self.swell([0.050, 0.022], [0.050, 0.082], 0.004)], 5)
        sweep(.polished, .lid, [Self.arc([0.040, 0.082], 0.010, 0, pi / 2), Self.line([0.040, 0.092], [0.030, 0.092]),
                                Self.arc([0.030, 0.118], 0.026, -pi / 2, -pi), Self.arc([-0.006, 0.124], 0.013, -pi / 2, pi / 2)], 6)
        dome()
        sweep(.velvet, .lid, [Self.arc([-0.16, 0.13], 0.06, pi / 2, 0), Self.line([-0.100, 0.13], [-0.090, 0.034])], 10)
        cap(.velvet, .lid, offset: -0.16, foot: 0.19, rise: 0.035, up: false)
        // A thin gold frame around the lid's lining.
        sweep(.polished, .lid, [Self.arc([-0.180, 0.190], 0.018, -pi * 1.1, pi * 0.1)], 10)

        // The ring on the lid.
        ring(.polished, .lid, r: 0.40, tube: 0.021) { x, z in Self.top(x, z) + 0.004 }
        ring(.polished, .lid, r: 0.335, tube: 0.007) { x, z in Self.top(x, z) + 0.002 }

        // The clasp: a coin that hangs from the lid's rim, and the stud it closes on.
        let face = -(Self.half.y + 0.050)
        turned(.polished, .clasp, at: [0, -0.012, face], [[0, 0.0], [0.200, 0.0], [0.206, 0.006], [0.206, 0.030], [0.198, 0.042], [0.186, 0.046], [0.170, 0.044],
                                                          [0.158, 0.036], [0.154, 0.030]])
        turned(.cushion, .clasp, at: [0, -0.012, face], [[0.154, 0.030], [0.110, 0.036], [0.092, 0.037]])
        turned(.polished, .clasp, at: [0, -0.012, face], [[0.092, 0.036], [0.088, 0.046], [0.078, 0.052], [0.068, 0.046], [0.064, 0.036]])
        turned(.cushion, .clasp, at: [0, -0.012, face], [[0.064, 0.036], [0.040, 0.043], [0, 0.046]])
        turned(.polished, .box, at: [0, -0.066, face + 0.004], [[0.050, 0], [0.050, 0.012], [0.040, 0.022], [0, 0.026]])

        for x: Float in [-1, 1] { for z: Float in [-1, 1] { foot([x * 0.98, -0.895, z * 0.58]) } }
    }

    // MARK: Shapes

    /// Half the plan, to the enamel.
    static let half = SIMD2<Float>(1.16, 0.74)
    private static let corner: Float = 0.30

    /// The plan, `t` once around: straight sides and corners whose bend begins and ends at nothing.
    private static func plan(_ t: Float) -> (at: SIMD2<Float>, out: SIMD2<Float>) {
        let a = half.x - corner, b = half.y - corner, bend = corner * 1.66
        let whole = 4 * (a + b + bend)
        var s = (t - t.rounded(.down)) * whole
        // Starts at the middle of the front.
        let sides: [(Float, SIMD2<Float>, SIMD2<Float>)] = [(a, [1, 0], [0, -1]), (b, [0, 1], [1, 0]), (a, [-1, 0], [0, 1]), (b, [0, -1], [-1, 0])]
        if s < a { return ([s, -half.y], [0, -1]) }
        s -= a
        for i in 0..<4 {
            let from = sides[i].2, to = sides[(i + 1) % 4].2
            if s < bend {
                let q = s / bend * .pi / 2, n: Float = 2 / 2.5
                func at(_ q: Float) -> SIMD2<Float> { from * pow(max(cos(q), 0), n) + to * pow(max(sin(q), 0), n) }
                let e: Float = 0.004, d = at(min(q + e, .pi / 2)) - at(max(q - e, 0))
                let sign = from + to
                return (SIMD2(a, b) * sign + corner * at(q), normalize(SIMD2(d.y, -d.x)))
            }
            s -= bend
            let next = sides[(i + 1) % 4], long = i == 3 ? a : 2 * next.0
            if s < long {
                let start = next.2 * half - next.1 * (next.0)
                return (start + next.1 * s, next.2)
            }
            s -= long
        }
        return ([0, -half.y], [0, -1])
    }

    private static func round(_ n: Int) -> [Float] { (0...n).map { Float($0) / Float(n) } }
    /// Once around the plan: many steps through the corners, few along the sides.
    private static let steps: [Float] = {
        let a = half.x - corner, b = half.y - corner, bend = corner * 1.66, whole = 4 * (a + b + bend)
        var at: Float = 0, all: [Float] = []
        for (long, n) in [(a, 5), (bend, 14), (2 * b, 6), (bend, 14), (2 * a, 10), (bend, 14), (2 * b, 6), (bend, 14), (a, 5)] {
            all += (0..<n).map { (at + long * Float($0) / Float(n)) / whole }
            at += long
        }
        return all + [1]
    }()

    private static func line(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Way { { a + (b - a) * $0 } }
    /// A run that swells a little, so light rolls over it.
    private static func swell(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ by: Float) -> Way {
        let d = normalize(b - a)
        return { a + (b - a) * $0 + SIMD2(d.y, -d.x) * by * pow(sin($0 * .pi), 2) }
    }
    private static func arc(_ c: SIMD2<Float>, _ r: Float, _ a: Float, _ b: Float) -> Way {
        { let q = a + (b - a) * $0; return c + r * SIMD2(cos(q), sin(q)) }
    }

    /// A surface over (u, v). It faces the right hand of `v` when `u` runs to the right.
    /// `around` lists the steps of `u`.
    private mutating func patch(_ stuff: Stuff, _ joint: Joint, _ around: [Float], _ nv: Int, flipped: Bool = false,
                                _ point: (Float, Float) -> SIMD3<Float>) {
        let nu = around.count - 1
        let base = UInt32(vertices.count), tag = Float(joint.rawValue * 8 + stuff.rawValue)
        for j in 0...nv {
            for i in 0...nu {
                let u = around[i], v = Float(j) / Float(nv)
                // Just inside its ends, where a point can be the whole row.
                let w = min(max(v, 0.004), 0.996)
                var n = cross(point(u, w + 0.003) - point(u, w - 0.003), point(u + 0.0008, w) - point(u - 0.0008, w))
                n = normalize(n) * (flipped ? -1 : 1)
                vertices.append(Vertex(at: SIMD4(point(u, v), tag), out: SIMD4(n, u)))
            }
        }
        let w = UInt32(nu + 1)
        for j in 0..<UInt32(nv) { for i in 0..<UInt32(nu) {
            let a = base + j * w + i
            indices += [a, a + 1, a + w, a + 1, a + w + 1, a + w]
        } }
    }

    /// Profiles (how far out, how high) carried once around the plan, each with its open side on the right of its run.
    private mutating func sweep(_ stuff: Stuff, _ joint: Joint, _ ways: [Way], _ steps: Int) {
        for way in ways {
            patch(stuff, joint, Self.steps, steps) { u, v in
                let p = Self.plan(u), q = way(v), at = p.at + p.out * q.x
                return SIMD3(at.x, q.y, at.y)
            }
        }
    }

    /// Closes a sweep with a soft pillow.
    private mutating func cap(_ stuff: Stuff, _ joint: Joint, offset: Float, foot: Float, rise: Float, up: Bool) {
        let way: Float = up ? 1 : -1
        patch(stuff, joint, Self.steps, 10, flipped: !up) { u, v in
            let p = Self.plan(u), at = (p.at + p.out * offset) * (1 - v)
            return SIMD3(at.x, foot + way * rise * sin(min(v * 2.2, 1) * .pi / 2), at.y)
        }
    }

    /// The height of the lid's enamel over a point.
    private static func top(_ x: Float, _ z: Float) -> Float { 0.365 - 0.030 * (x * x / 1.35 + z * z / 0.55) }

    private mutating func dome() {
        // A long shoulder that runs into the crown without a break.
        patch(.sunray, .lid, Self.steps, 36) { u, v in
            let p = Self.plan(u), n: Float = 2 / 2.35
            let q = min(v * 2, 1) * Float.pi / 2, k = 1 - max(v - 0.5, 0) * 2
            let at = (p.at + p.out * (-0.20 + 0.188 * pow(max(cos(q), 0), n))) * k
            return SIMD3(at.x, 0.137 + (Self.top(at.x, at.y) - 0.137) * pow(max(sin(q), 0), n), at.y)
        }
    }

    private mutating func ring(_ stuff: Stuff, _ joint: Joint, r: Float, tube: Float, lie: (Float, Float) -> Float) {
        patch(stuff, joint, Self.round(80), 8) { u, v in
            let a = u * 2 * .pi, b = v * .pi, wide = r + tube * cos(b), x = cos(a) * wide, z = sin(a) * wide
            return SIMD3(x, lie(cos(a) * r, sin(a) * r) + tube * 0.8 * sin(b), z)
        }
    }

    /// A round turned part that faces the front: (radius, how far it stands out), from its back edge to its middle.
    private mutating func turned(_ stuff: Stuff, _ joint: Joint, at c: SIMD3<Float>, _ way: [SIMD2<Float>]) {
        patch(stuff, joint, Self.round(56), (way.count - 1) * 2) { u, v in
            let t = min(max(v, 0), 1) * Float(way.count - 1), i = min(Int(t), way.count - 2), k = t - Float(i)
            // Through the points in one smooth run.
            let a = way[max(i - 1, 0)], b = way[i], d = way[i + 1], e = way[min(i + 2, way.count - 1)]
            let q = b + 0.5 * k * ((d - a) + k * ((2 * a - 5 * b + 4 * d - e) + k * (3 * (b - d) + e - a))), w = u * 2 * .pi
            return c + SIMD3(cos(w) * q.x, sin(w) * q.x, -q.y)
        }
    }

    private mutating func foot(_ c: SIMD3<Float>) {
        patch(.polished, .box, Self.round(24), 8) { u, v in
            let a = u * 2 * .pi, b = (v - 0.5) * .pi, r = 0.088 * cos(b)
            return c + SIMD3(cos(a) * r, 0.055 * sin(b), sin(a) * r)
        }
    }
}
