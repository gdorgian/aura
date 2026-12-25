import Foundation
import simd

// MARK: - The body of a medal (25 Dec 2026)

/// A medal's case, turned from an outline and one simple profile: a round edge, a smooth frame, and a field that is a low dome.
nonisolated enum MedalBody: String, CaseIterable, Sendable {
    case coin, token, chip, seal, narrowSeal, hex, oct, crystal

    /// Which light a surface takes in the shader.
    enum Part: Float { case metal, field, back }

    /// As the shader reads it.
    struct Vertex: Equatable, Sendable {
        var x, y, z, nx, ny, nz: Float
        var part: Float
        /// How far in: from the frame's wall on a field, from the outline on the frame.
        var inside: Float
    }

    static let around = 384, rings = 14

    /// How wide the frame is.
    var frame: Float {
        switch self { case .chip: 0.137; case .crystal: 0.135; case .coin, .token: 0.107; case .seal, .narrowSeal: 0.105; case .hex, .oct: 0.1 }
    }
    /// A token is a thinner coin.
    var thick: Float { self == .token ? 0.73 : 1 }

    /// The height of the front field, `r` from its middle. The shader works out its slope from the same numbers.
    static func dome(_ r: Float) -> Float { 0.098 - 0.05 * r * r }

    /// The outline at a share of a turn, clockwise from the top, and the way out of it.
    func edge(_ turn: Float) -> (at: SIMD2<Float>, out: SIMD2<Float>) {
        let a = turn * 2 * .pi, way = SIMD2(sin(a), cos(a))
        switch self {
        case .coin, .token, .chip: return (way, way)
        case .seal, .narrowSeal:
            // A square with full sides: x⁴ + y⁴ = 0.956⁴.
            let r = 0.956 / pow(pow(way.x, 4) + pow(way.y, 4), 0.25), p = way * r
            return (p, simd_normalize(SIMD2(p.x * p.x * p.x, p.y * p.y * p.y)))
        case .hex: return Self.polygon(6, flat: 0.8660, round: 0.1415, first: 0, a)
        case .oct: return Self.polygon(8, flat: 0.9239, round: 0.19, first: .pi / 8, a)
        case .crystal: return Self.polygon(12, flat: 0.9659, round: 0.289, first: .pi / 12, a)
        }
    }

    /// Whether a point lies on the field, or under the inner half of the frame. Some pictures run out over the edge.
    func holds(_ x: Float, _ y: Float) -> Bool {
        let p = SIMD2(x, y), rim = frame / 2
        func sides(_ count: Int, _ flat: Float, _ first: Float) -> Bool {
            (0..<count).allSatisfy {
                let a = first + Float.pi * (2 * Float($0) + 1) / Float(count)
                return simd_dot(p, SIMD2(sin(a), cos(a))) < flat - rim
            }
        }
        switch self {
        case .coin, .token, .chip: return simd_length(p) < 1 - rim
        case .seal, .narrowSeal: return pow(x, 4) + pow(y, 4) < pow(0.956 - rim, 4)
        case .hex: return sides(6, 0.8660, 0)
        case .oct: return sides(8, 0.9239, .pi / 8)
        case .crystal: return sides(12, 0.9659, .pi / 12)
        }
    }

    /// A polygon whose corners are parts of a circle, walked at an even pace so that the corners get their share of the points.
    /// `first`: where its first corner stands, from the top.
    private static func polygon(_ sides: Int, flat: Float, round: Float, first: Float, _ a: Float) -> (at: SIMD2<Float>, out: SIMD2<Float>) {
        let part = 2 * Float.pi / Float(sides), corner = ((a - first) / part).rounded(), rest = a - first - corner * part
        let far = (flat - round) / cos(part / 2), side = far * sin(part / 2), bend = round * part / 2
        // The way from the middle of the corner, first round it and then along the side.
        let way = abs(rest) / (part / 2) * (bend + side), angle = min(way, bend) / round
        var out = SIMD2(sin(angle), cos(angle))
        var p = SIMD2(0, far) + out * round + SIMD2(cos(angle), -sin(angle)) * max(0, way - bend)
        if rest < 0 { p.x = -p.x; out.x = -out.x }
        let s = sin(corner * part + first), c = cos(corner * part + first)
        return (SIMD2(p.x * c + p.y * s, p.y * c - p.x * s), SIMD2(out.x * c + out.y * s, out.y * c - out.x * s))
    }

    /// The cut through the case, as lines that are each smooth in themselves: how far in from the outline, and how high.
    private var profile: [SIMD2<Float>] {
        let f = frame, lip: Float = 0.007, brim: Float = 0.020, top: Float = 0.090, foot: Float = -0.085, ledge: Float = 0.006
        var line: [SIMD2<Float>] = []
        func round(_ inset: Float, _ z: Float, _ r: Float, from: Float, to: Float, _ count: Int) {
            for i in 0...count {
                let a = (from + (to - from) * Float(i) / Float(count)) * .pi / 180
                line.append(SIMD2(inset - r * cos(a), z + r * sin(a)))
            }
        }
        // The wall down to the field and its round lip, the face with a low swell, the round edge.
        line += [SIMD2(f, 0.030), SIMD2(f, 0.055), SIMD2(f, 0.074)]
        round(f - lip, top - lip, lip, from: 180, to: 93, 8)
        for i in 1..<12 {
            let t = Float(i) / 12
            line.append(SIMD2(f - lip + (brim - f + lip) * t, top + 0.0015 * sin(t * .pi)))
        }
        round(brim, top - brim, brim, from: 87, to: 0, 12)
        line.append(SIMD2(0, 0))
        // The back: the same edge, a flat frame and a small ledge down to its field.
        round(brim, foot + brim, brim, from: 0, to: -90, 12)
        line += [SIMD2(0.055, foot), SIMD2(Self.backFrame - ledge * 2, foot)]
        round(Self.backFrame - ledge, foot + ledge, ledge, from: -90, to: -180, 6)
        line.append(SIMD2(Self.backFrame, -0.066))
        return line
    }

    private static let backFrame: Float = 0.1

    /// The case, the front field and the back, as triangles.
    func build() -> (vertices: [Vertex], edges: [UInt32], field: Range<Int>) {
        let around = Self.around, rings = Self.rings
        let outline = (0..<around).map { edge(Float($0) / Float(around)) }
        var vertices: [Vertex] = [], edges: [UInt32] = []

        /// Joins the ring of points just made with the one before it.
        func join(_ last: Int, _ next: Int) {
            for i in 0..<around {
                let j = (i + 1) % around
                let a = UInt32(last + i), b = UInt32(last + j), c = UInt32(next + i), d = UInt32(next + j)
                edges += [a, c, b, b, c, d]
            }
        }
        let line = profile
        for (i, p) in line.enumerated() {
            let along = line[min(line.count - 1, i + 1)] - line[max(0, i - 1)], way = simd_normalize(along)
            // Across the line, away from the metal.
            let out = way.y, up = -way.x
            let first = vertices.count
            for o in outline {
                let at = o.at - o.out * p.x
                vertices.append(Vertex(x: at.x, y: at.y, z: p.y * thick, nx: o.out.x * -out, ny: o.out.y * -out, nz: up,
                                       part: Part.metal.rawValue, inside: p.x))
            }
            if i > 0 { join(first - around, first) }
        }
        /// A field from its rim to its middle.
        func disc(_ inset: Float, _ part: Part, _ height: (Float) -> Float, _ up: Float) -> Range<Int> {
            let start = edges.count
            for ring in 0...rings {
                let t = 1 - Float(ring) / Float(rings), first = vertices.count
                for o in outline {
                    let wall = o.at - o.out * inset, at = wall * t
                    vertices.append(Vertex(x: at.x, y: at.y, z: height(simd_length(at)) * thick, nx: 0, ny: 0, nz: up,
                                           part: part.rawValue, inside: (1 - t) * simd_dot(wall, o.out)))
                }
                if ring > 0 { join(first - around, first) }
            }
            return start..<edges.count
        }
        let front = disc(frame, .field, Self.dome, 1)
        _ = disc(Self.backFrame, .back, Self.hollow, -1)
        return (vertices, edges, front)
    }

    /// The height of the back's field: a very low dome too.
    static func hollow(_ r: Float) -> Float { -0.078 + 0.008 * r * r }
}
