import CoreGraphics
import Foundation
import simd

// MARK: - Neon's ring
//
// A smooth dark dial with a darker outer band, a track, and on it a thick arc that runs from pale to deep within its own
// length. The colours are hand-set stops, mixed in OKLCH: lightness, strength and hue each move evenly, so no stretch
// turns grey or dull. The light round the arc is the arc itself, blurred on a small canvas, so it has the colour of the
// stretch beside it. Everything follows the ring's side. No paper grain: half a step of noise, so dark light never bands.

struct NeonRing: Hashable {
    /// 0…1. Nil when not measured: the dial in a breath of its hue, and a dim bead.
    var fill: Double?
    /// Pale to deep.
    var hues: [UInt32]
    /// The day's target, as a lighter stretch of the track.
    var target: ClosedRange<Double>?

    /// The light runs this far past the ring's frame.
    static func margin(_ side: CGFloat) -> CGFloat { (side * 0.22).rounded() }

    /// The arc's colour at `t`, 0…1 of its length, as sRGB. The stops are evenly spaced.
    static func color(_ stops: [SIMD3<Float>], _ t: Float) -> SIMD3<Float> {
        let at = min(1, max(0, t)) * Float(stops.count - 1), k = min(stops.count - 2, Int(at)), u = at - Float(k), a = stops[k], b = stops[k + 1]
        let ca = hypot(a.y, a.z), cb = hypot(b.y, b.z), ha = atan2(a.z, a.y)
        var turn = atan2(b.z, b.y) - ha
        if turn > .pi { turn -= 2 * .pi } else if turn < -.pi { turn += 2 * .pi }
        let c = ca + (cb - ca) * u, hue = ha + turn * u
        return NeonColor.shown(SIMD3(a.x + (b.x - a.x) * u, c * cos(hue), c * sin(hue)))
    }

    func picture(_ side: CGFloat, pixels: CGFloat = 3) -> CGImage? {
        let margin = Self.margin(side), n = Int((side + 2 * margin) * pixels), mid = Float(n) / 2, s = Float(side * pixels)
        let half = s * 0.0525, r = s * 0.395, stops = hues.map { NeonColor($0).v }, start = Self.color(stops, 0)
        let table = (0..<1024).map { Self.color(stops, Float($0) / 1023) }
        func ease(_ x: Float) -> Float { let u = min(1, max(0, x)); return u * u * (3 - 2 * u) }
        // The round ends are centred on twelve o'clock and on the score, and the colours run from edge to edge of them.
        // Under a sixth of a turn the ends move together, so the smallest score is one round bead in its last colours.
        let scored = Float(min(1, max(0, fill ?? 0))), opening = ease(scored / 0.17), open = opening * opening, full = scored * open, cap = half / (2 * .pi * r), tip = full * 2 * .pi, tx = sin(tip) * r, ty = -cos(tip) * r
        /// The share of a turn, from twelve o'clock.
        func share(_ x: Float, _ y: Float) -> Float { let a = atan2(x, -y) / (2 * .pi); return a < 0 ? a + 1 : a }
        func hue(_ share: Float) -> SIMD3<Float> { let t = min(1, max(0, (share + cap) / (full + 2 * cap))), from = 0.85 * (1 - open); return table[Int((from + (1 - from) * t) * 1023)] }
        func cover(_ away: Float, _ soft: Float) -> Float { min(1, max(0, 0.5 + (half - away) / soft)) }
        /// Colour and cover of the arc at a point. The tip lies on top, so a full ring closes under its round end.
        func arc(_ x: Float, _ y: Float, soft: Float) -> SIMD4<Float> {
            let reach = hypot(x, y)
            guard abs(reach - r) < half + soft else { return .zero }
            let a = share(x, y), ahead = a - full - (a - full).rounded()
            var out = SIMD4<Float>.zero
            if a <= full { let on = cover(abs(reach - r), soft); out = SIMD4(hue(a) * on, on) }
            else {
                let on = cover(hypot(x, y + r), soft)
                if on > 0 { out = SIMD4(hue(a - 1) * on, on) }
            }
            if ahead >= 0, full > 0.5 || a > full {
                let away = hypot(x - tx, y - ty), on = cover(away, soft)
                // A soft shade in front of the tip, only where it lies on the arc's own start.
                if out.w > 0, full > 0.5 { let d = max(0, away - half) / half; out *= SIMD4(SIMD3(repeating: 1 - 0.15 * exp(-d * d * 2)), 1) }
                if on > 0 { out = out * (1 - on) + SIMD4(hue(full + ahead) * on, on) }
            }
            return out
        }

        // The light, at a quarter of the size: a close one and a wide one.
        let q = 4, m = n / q + 1
        var light = [[Float]](repeating: .init(repeating: 0, count: m * m), count: 4)
        if fill != nil {
            for y in 0..<m { for x in 0..<m {
                let c = arc((Float(x) + 0.5) * Float(q) - mid, (Float(y) + 0.5) * Float(q) - mid, soft: Float(q))
                if c.w > 0 { for k in 0..<4 { light[k][y * m + x] = c[k] } }
            } }
        }
        func blurred(_ part: Float) -> [[Float]] { light.map { var l = $0; NeonCanvas.soften(&l, m, m, sigma: s * part / Float(q)); return l } }
        let near = blurred(0.044), far = blurred(0.095)
        let lights = (0..<m * m).map { i in
            SIMD4(near[0][i], near[1][i], near[2][i], near[3][i]) * 0.30 + SIMD4(far[0][i], far[1][i], far[2][i], far[3][i]) * 0.26
        }

        // An empty dial leans towards its own hue.
        let lean: Float = fill == nil ? 0.10 : 0.02
        func tinted(_ c: SIMD3<Float>) -> SIMD3<Float> { c + (start * 0.6 - c) * lean }
        let bright = tinted(SIMD3(0.106, 0.138, 0.146)), dark = tinted(SIMD3(0.060, 0.086, 0.094)), band = tinted(SIMD3(0.080, 0.114, 0.120)), track = tinted(SIMD3(0.149, 0.180, 0.196))
        let grain = NeonGrain.side
        var out = [UInt8](repeating: 0, count: n * n * 4)
        out.withUnsafeMutableBufferPointer { out in
            NeonGrain.tile.withUnsafeBufferPointer { noise in
                for y in 0..<n { for x in 0..<n {
                    let dx = Float(x) + 0.5 - mid, dy = Float(y) + 0.5 - mid, reach = (dx * dx + dy * dy).squareRoot()
                    var c = SIMD4<Float>.zero
                    func over(_ hex: SIMD3<Float>, _ a: Float) { c = c * (1 - a) + SIMD4(hex * a, a) }
                    let disc = min(1, max(0, 0.5 + s / 2 - reach)), on = cover(abs(reach - r), 1)
                    if disc > 0 {
                        over(band, disc)
                        over(bright + (dark - bright) * ease(hypot(dx, dy + s * 0.10) / (s * 0.46)), min(1, max(0, 0.5 + r - reach)))
                        over(track, on)
                    }
                    if let target, on > 0 {
                        // The target: a lighter stretch of the track itself, soft at both ends.
                        let a = share(dx, dy)
                        over(SIMD3(0.80, 0.86, 0.94), 0.30 * on * ease((a - Float(target.lowerBound)) / 0.035 + 0.5) * ease((Float(target.upperBound) - a) / 0.035 + 0.5))
                    }
                    var arcs: Float = 0
                    if fill != nil {
                        let fx = max(0, (Float(x) + 0.5) / Float(q) - 0.5), fy = max(0, (Float(y) + 0.5) / Float(q) - 0.5)
                        let x0 = min(m - 2, Int(fx)), y0 = min(m - 2, Int(fy)), i = y0 * m + x0
                        let top = lights[i] + (lights[i + 1] - lights[i]) * (fx - Float(x0)), low = lights[i + m] + (lights[i + m + 1] - lights[i + m]) * (fx - Float(x0))
                        let l = top + (low - top) * (fy - Float(y0))
                        c = c * (1 - l.w) + l
                        let own = arc(dx, dy, soft: 1)
                        arcs = own.w
                        c = c * (1 - arcs) + own
                    } else {
                        // Where the arc would start.
                        let d = hypot(dx, dy + r) / half
                        over(start, 0.45 * min(1, max(0, (0.62 - d) * half / 2)) + 0.12 * exp(-d * d * 0.9))
                    }
                    guard c.w > 0.002 else { continue }
                    let g = noise[(y % grain) * grain + x % grain] * (0.0016 + 0.0020 * arcs) * c.w
                    c = simd_clamp(c + SIMD4(g, g, g, 0), .zero, SIMD4(repeating: min(1, c.w)))
                    let p = (y * n + x) * 4
                    out[p] = UInt8(c.z * 255 + 0.5); out[p + 1] = UInt8(c.y * 255 + 0.5); out[p + 2] = UInt8(c.x * 255 + 0.5); out[p + 3] = UInt8(c.w * 255 + 0.5)
                } }
            }
        }
        return NeonCanvas.image(out, n, n, .premultipliedFirst)
    }

    // MARK: Aura's three

    /// Lilac to violet to blue, whatever the score.
    static func sleep(_ fill: Double?) -> NeonRing { NeonRing(fill: fill, hues: [0xDCC0FF, 0xBC97FF, 0x9C74FA, 0x7F63FA, 0x6569FF, 0x5487FF, 0x4AAEFF]) }

    /// The score's own colour, as one family from pale to deep.
    enum Recovery { case low, middle, high }
    static func recovery(_ fill: Double?, _ score: Recovery = .middle) -> NeonRing {
        let hues: [UInt32] = switch score {
        case .high: [0xDDFFC2, 0xAAFD9C, 0x74F88B, 0x47F07F, 0x20E67C]
        case .middle: [0xFFF2B0, 0xFFE070, 0xFFC94A, 0xFFAE36, 0xFF922C]
        case .low: [0xFFC2A0, 0xFF9A7A, 0xFF7460, 0xFF5150, 0xFA3348]
        }
        return NeonRing(fill: fill, hues: hues)
    }

    /// Ice blue to blue to violet, whatever the strain.
    static func strain(_ fill: Double?, target: ClosedRange<Double>? = nil) -> NeonRing {
        NeonRing(fill: fill, hues: [0xC6F6FF, 0x8BE0FF, 0x55C0FF, 0x4598FF, 0x5673FF, 0x7A5CFF, 0x9E50FC], target: target)
    }
}
