import CoreGraphics
import Foundation
import simd

// MARK: - Neon's drawing engine
//
// One card's art as one still picture: a colour field, soft shapes, airbrushed lines and paper grain. It uses
// CoreGraphics for the shapes and plain Swift for blur and mixing, so it runs on any thread and on iOS 17. Everything
// soft is worked out at 1.5 pixels a point and enlarged; the grain goes on at screen scale.
//
// Coordinates are points from the card's top left. Drawings may run past the card; `margin` keeps their blur whole.
//
// The drawings are code, so they stay sharp at every size.

/// A colour in OKLab, where a mix of two strong hues stays strong.
struct NeonColor {
    var v: SIMD3<Float>
    init(_ v: SIMD3<Float>) { self.v = v }

    init(_ hex: UInt32) {
        func lin(_ s: UInt32) -> Float {
            let c = Float(s & 0xff) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let r = lin(hex >> 16), g = lin(hex >> 8), b = lin(hex)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        v = SIMD3(0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                  1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                  0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    @inline(__always) static func linear(_ c: SIMD3<Float>) -> SIMD3<Float> {
        let l = c.x + 0.3963377774 * c.y + 0.2158037573 * c.z
        let m = c.x - 0.1055613458 * c.y - 0.0638541728 * c.z
        let s = c.x - 0.0894841775 * c.y - 1.2914855480 * c.z
        let l3 = l * l * l, m3 = m * m * m, s3 = s * s * s
        return SIMD3(4.0767416621 * l3 - 3.3077115913 * m3 + 0.2309699292 * s3,
                     -1.2684380046 * l3 + 2.6097574011 * m3 - 0.3413193965 * s3,
                     -0.0041960863 * l3 - 0.7034186147 * m3 + 1.7076147010 * s3)
    }

    /// Linear 0…1 to the sRGB curve, from a table.
    static let curve: [Float] = (0...4096).map { i in
        let c = Float(i) / 4096
        return c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055
    }
    @inline(__always) static func shown(_ c: SIMD3<Float>) -> SIMD3<Float> {
        let i = simd_clamp(linear(c), .zero, SIMD3(repeating: 1)) * 4096
        return SIMD3(curve[Int(i.x)], curve[Int(i.y)], curve[Int(i.z)])
    }
}

/// A colour for every point: flat, along a line, or out from a point.
struct NeonTint {
    enum Kind { case linear(CGPoint, CGPoint), radial(CGPoint, CGFloat) }
    let kind: Kind
    let table: [SIMD3<Float>]

    init(_ kind: Kind, _ stops: [(Double, UInt32)]) {
        self.kind = kind
        let colors = stops.map { (Float($0.0), NeonColor($0.1).v) }
        table = (0..<256).map { i in
            let t = Float(i) / 255
            guard let hi = colors.firstIndex(where: { $0.0 >= t }) else { return colors.last?.1 ?? .zero }
            guard hi > 0 else { return colors[0].1 }
            let (a, b) = (colors[hi - 1], colors[hi]), u = (t - a.0) / max(b.0 - a.0, 1e-5)
            return simd_mix(a.1, b.1, SIMD3(repeating: u * u * (3 - 2 * u)))
        }
    }
    static func flat(_ hex: UInt32) -> NeonTint { NeonTint(.linear(.zero, CGPoint(x: 1, y: 0)), [(0, hex), (1, hex)]) }

    /// As `base + x * dx + y * dy`, or for a radial tint the squared distance.
    @inline(__always) func at(_ x: Float, _ y: Float) -> SIMD3<Float> {
        var t: Float
        switch kind {
        case let .linear(a, b):
            let dx = Float(b.x - a.x), dy = Float(b.y - a.y)
            t = ((x - Float(a.x)) * dx + (y - Float(a.y)) * dy) / (dx * dx + dy * dy)
        case let .radial(c, radius):
            let dx = x - Float(c.x), dy = y - Float(c.y)
            t = (dx * dx + dy * dy).squareRoot() / Float(radius)
        }
        t = min(1, max(0, t))
        return table[Int(t * 255)]
    }
}

/// Points along a smooth curve, evenly spaced.
struct NeonCurve {
    var points: [CGPoint]
    var closed = false

    /// Through `through`, rounded at every point (centripetal, so close points never make a loop).
    static func spline(_ through: [CGPoint], closed: Bool = false) -> NeonCurve {
        let n = through.count
        func at(_ i: Int) -> CGPoint {
            if closed { return through[(i + n) % n] }
            if i < 0 { return CGPoint(x: 2 * through[0].x - through[1].x, y: 2 * through[0].y - through[1].y) }
            if i >= n { return CGPoint(x: 2 * through[n - 1].x - through[n - 2].x, y: 2 * through[n - 1].y - through[n - 2].y) }
            return through[i]
        }
        var out: [CGPoint] = []
        for i in 0..<(closed ? n : n - 1) {
            let p = [at(i - 1), at(i), at(i + 1), at(i + 2)]
            var t: [Double] = [0]
            for j in 1..<4 { t.append(t[j - 1] + max(1e-4, hypot(p[j].x - p[j - 1].x, p[j].y - p[j - 1].y).squareRoot())) }
            func mix(_ a: CGPoint, _ b: CGPoint, _ ta: Double, _ tb: Double, _ x: Double) -> CGPoint {
                let k = (x - ta) / (tb - ta)
                return CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)
            }
            for s in 0..<24 {
                let x = t[1] + (t[2] - t[1]) * Double(s) / 24
                let a1 = mix(p[0], p[1], t[0], t[1], x), a2 = mix(p[1], p[2], t[1], t[2], x), a3 = mix(p[2], p[3], t[2], t[3], x)
                out.append(mix(mix(a1, a2, t[0], t[2], x), mix(a2, a3, t[1], t[3], x), t[1], t[2], x))
            }
        }
        out.append(closed ? out[0] : through[n - 1])
        return NeonCurve(points: out, closed: closed).even()
    }

    /// Straight sides with rounded corners.
    static func polygon(_ corners: [CGPoint], round: CGFloat) -> NeonCurve {
        let path = CGMutablePath(), n = corners.count
        func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        var out: [CGPoint] = []
        path.move(to: mid(corners[n - 1], corners[0]))
        for i in 0..<n { path.addArc(tangent1End: corners[i], tangent2End: mid(corners[i], corners[(i + 1) % n]), radius: round) }
        path.closeSubpath()
        var last = CGPoint.zero
        path.applyWithBlock { e in
            let q = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint, .addLineToPoint: out.append(q[0]); last = q[0]
            case .addCurveToPoint:
                let a = last, b = q[0], c = q[1], d = q[2]
                for k in 1...12 {
                    let t = CGFloat(k) / 12, u = 1 - t
                    let (wa, wb, wc, wd) = (u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t)
                    out.append(CGPoint(x: wa * a.x + wb * b.x + wc * c.x + wd * d.x, y: wa * a.y + wb * b.y + wc * c.y + wd * d.y))
                }
                last = d
            case .addQuadCurveToPoint: out.append(q[1]); last = q[1]
            default: break
            }
        }
        out.append(out[0])
        return NeonCurve(points: out, closed: true).even()
    }

    static func function(_ steps: Int = 300, closed: Bool = false, _ f: (Double) -> CGPoint) -> NeonCurve {
        NeonCurve(points: (0...steps).map { f(Double($0) / Double(steps)) }, closed: closed).even()
    }
    /// Degrees from three o'clock, clockwise.
    static func arc(_ c: CGPoint, _ r: CGFloat, _ from: Double, _ to: Double, closed: Bool = false) -> NeonCurve {
        function(closed: closed) { t in
            let a = (from + (to - from) * t) * .pi / 180
            return CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))
        }
    }

    func even(_ step: CGFloat = 1.6) -> NeonCurve {
        guard points.count > 1 else { return self }
        var out = [points[0]], left = step
        for i in 1..<points.count {
            var a = points[i - 1]
            let b = points[i]
            var d = hypot(b.x - a.x, b.y - a.y)
            while d >= left {
                let u = left / d
                a = CGPoint(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u)
                out.append(a); d -= left; left = step
            }
            left -= d
        }
        out.append(points[points.count - 1])
        return NeonCurve(points: out, closed: closed)
    }

    func map(_ f: (CGPoint) -> CGPoint) -> NeonCurve { NeonCurve(points: points.map(f), closed: closed) }
    /// Turned by `turn` degrees and scaled about the origin, then moved to `to`.
    func set(_ to: CGPoint, turn: Double = 0, scale: CGFloat = 1) -> NeonCurve {
        let a = turn * .pi / 180, co = cos(a) * scale, si = sin(a) * scale
        return map { CGPoint(x: to.x + $0.x * co - $0.y * si, y: to.y + $0.x * si + $0.y * co) }
    }
    static func + (a: NeonCurve, b: NeonCurve) -> NeonCurve { NeonCurve(points: a.points + b.points) }

    var path: CGPath {
        let p = CGMutablePath()
        p.addLines(between: points)
        if closed { p.closeSubpath() }
        return p
    }
}

/// Values along a curve, eased between the stops.
struct NeonAlong: ExpressibleByArrayLiteral {
    let stops: [(Double, Double)]
    init(arrayLiteral stops: (Double, Double)...) { self.stops = stops }
    init(list: [(Double, Double)]) { stops = list }
    func at(_ t: Double) -> Double {
        guard let hi = stops.firstIndex(where: { $0.0 >= t }) else { return stops.last?.1 ?? 1 }
        guard hi > 0 else { return stops[0].1 }
        let (a, b) = (stops[hi - 1], stops[hi]), u = (t - a.0) / max(b.0 - a.0, 1e-6)
        return a.1 + (b.1 - a.1) * u * u * (3 - 2 * u)
    }
}

/// An airbrushed line: a wide halo, a milky body and a paler core, each uneven along its length.
struct NeonLine {
    var curve: NeonCurve
    var tint: NeonTint
    var core: NeonTint
    var width: CGFloat = 11.5
    var soft: CGFloat = 4.3
    var halo: CGFloat = 13
    var haloStrength: Float = 0.34
    /// How much light there is along the line (it is also thinner where it is dim), and how much gathers in the core.
    var light: NeonAlong = [(0, 1), (1, 1)]
    var focus: NeonAlong = [(0, 0.3), (1, 0.3)]
}

final class NeonCanvas {
    /// A place where words stand. A line that runs through it loses its pale core and most of its light, and at the
    /// end the light there is held under `below` (white at 4.5:1 needs 0.183).
    struct Quiet: Hashable {
        let area: CGRect, below: Float
        /// Chart marks: the drawing behind them keeps its own hue.
        var ownHue = false
    }

    let size: CGSize, margin: CGFloat, scale: CGFloat
    let w: Int, h: Int
    /// 0 paints the card before its lines light up, 1 the finished one.
    let lit: Float
    private var px: [SIMD3<Float>]
    private let quiet: [Quiet]
    /// Lines that run behind words stay in sight there, as a glow, where the others nearly go out.
    private let gentle: Bool
    private var calm: [Float]
    /// The colours a held place goes back to: the card's own, before the drawing.
    private var base: [SIMD3<Float>] = []

    init(_ size: CGSize, quiet: [Quiet] = [], gentle: Bool = false, lit: Float = 1, margin: CGFloat = 24, scale: CGFloat = 1.5) {
        self.size = size; self.margin = margin; self.scale = scale; self.quiet = quiet; self.gentle = gentle; self.lit = lit
        w = Int(((size.width + 2 * margin) * scale).rounded(.up)); h = Int(((size.height + 2 * margin) * scale).rounded(.up))
        px = .init(repeating: .zero, count: w * h)
        calm = .init(repeating: 0, count: w * h)
        for place in quiet {
            let m = hushed(place.area)
            for i in calm.indices { calm[i] = max(calm[i], m[i]) }
        }
    }

    // MARK: Masks

    private func hushed(_ area: CGRect) -> [Float] {
        mask(blur: 10) { $0.addPath(CGPath(roundedRect: area.insetBy(dx: -12, dy: -9), cornerWidth: 12, cornerHeight: 12, transform: nil)); $0.fillPath() }
    }

    private func mask(blur: CGFloat, _ draw: (CGContext) -> Void) -> [Float] {
        var bytes = [UInt8](repeating: 0, count: w * h)
        bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            context.translateBy(x: 0, y: CGFloat(h)); context.scaleBy(x: scale, y: -scale)
            context.translateBy(x: margin, y: margin)
            context.setLineCap(.round); context.setLineJoin(.round)
            context.setFillColor(gray: 1, alpha: 1); context.setStrokeColor(gray: 1, alpha: 1)
            draw(context)
        }
        var out = bytes.map { Float($0) / 255 }
        if blur > 0 { Self.soften(&out, w, h, sigma: Float(blur * scale)) }
        return out
    }

    /// Three box blurs each way, close to a Gaussian, at the same cost for any radius.
    static func soften(_ m: inout [Float], _ w: Int, _ h: Int, sigma: Float) {
        guard sigma > 0.3 else { return }
        var low = Int((4 * sigma * sigma + 1).squareRoot()); if low % 2 == 0 { low -= 1 }
        low = max(1, low)
        let l = Float(low), few = Int(((12 * sigma * sigma - 3 * l * l - 12 * l - 9) / (-4 * l - 4)).rounded())
        var other = m
        m.withUnsafeMutableBufferPointer { p in
            other.withUnsafeMutableBufferPointer { q in
                guard let a = p.baseAddress, let b = q.baseAddress else { return }
                for pass in 0..<3 {
                    let r = ((pass < few ? low : low + 2) - 1) / 2
                    guard r > 0 else { continue }
                    box(a, b, w, h, r); box(b, a, h, w, r)
                }
            }
        }
    }

    /// Rows averaged over 2r+1 and written turned by 90°, so two calls do both directions. Edges repeat.
    private static func box(_ s: UnsafeMutablePointer<Float>, _ d: UnsafeMutablePointer<Float>, _ w: Int, _ h: Int, _ r: Int) {
        let k = 1 / Float(2 * r + 1)
        for y in 0..<h {
            let row = s + y * w
            var sum = row[0] * Float(r + 1)
            for i in 1...r { sum += row[min(i, w - 1)] }
            for x in 0..<w {
                d[x * h + y] = sum * k
                sum += row[min(x + r + 1, w - 1)] - row[max(x - r, 0)]
            }
        }
    }

    // MARK: Paint

    private func lay(_ mask: [Float], _ tint: NeonTint, _ strength: Float) {
        let inv = 1 / Float(scale), m = Float(margin)
        px.withUnsafeMutableBufferPointer { px in
            mask.withUnsafeBufferPointer { mask in
                for y in 0..<h {
                    let py = (Float(y) + 0.5) * inv - m
                    for x in 0..<w {
                        let i = y * w + x, cover = min(1, mask[i] * strength)
                        guard cover > 0.002 else { continue }
                        px[i] += (tint.at((Float(x) + 0.5) * inv - m, py) - px[i]) * cover
                    }
                }
            }
        }
    }

    /// The colour of the whole card.
    func field(_ tint: NeonTint) { lay([Float](repeating: 1, count: w * h), tint, 1) }

    /// A second colour bleeding in around a point, strongest there. `within` keeps it inside a shape.
    func bleed(_ hex: UInt32, at c: CGPoint, _ rx: CGFloat, _ ry: CGFloat, turn: Double = 0, _ strength: Float, within: CGPath? = nil) {
        let inv = 1 / Float(scale), m = Float(margin), color = NeonColor(hex).v, a = turn * .pi / 180
        let co = Float(cos(a)), si = Float(sin(a)), ox = Float(c.x), oy = Float(c.y), ix = 1 / Float(rx), iy = 1 / Float(ry)
        let inside = within.map { path in mask(blur: 3) { $0.addPath(path); $0.fillPath() } }
        for y in 0..<h {
            let dy = (Float(y) + 0.5) * inv - m - oy
            for x in 0..<w {
                let dx = (Float(x) + 0.5) * inv - m - ox
                let u = (dx * co + dy * si) * ix, v = (dy * co - dx * si) * iy, d = u * u + v * v
                guard d < 6 else { continue }
                let i = y * w + x
                px[i] += (color - px[i]) * (exp(-d) * strength * (inside?[i] ?? 1))
            }
        }
    }

    /// The inside of a shape, soft at its edge.
    func shape(_ path: CGPath, _ tint: NeonTint, soft: CGFloat = 4, _ strength: Float = 1) {
        lay(mask(blur: soft) { $0.addPath(path); $0.fillPath() }, tint, strength)
    }

    private func stroke(_ line: NeonLine, width: CGFloat, blur: CGFloat, _ level: (Double) -> Double) -> [Float] {
        mask(blur: blur) { context in
            // The brighter piece wins where two meet, so the joints never show as beads.
            context.setBlendMode(.lighten)
            let points = line.curve.points, n = points.count
            for i in 1..<n {
                let t = Double(i) / Double(n - 1)
                context.setLineWidth(width * (0.72 + 0.28 * min(1, line.light.at(t))))
                context.setStrokeColor(gray: CGFloat(min(1, max(0, level(t)))), alpha: 1)
                context.move(to: points[i - 1]); context.addLine(to: points[i]); context.strokePath()
            }
        }
    }

    /// The light round a line. Laid before the shape the line outlines, so it stays outside it.
    func halo(_ line: NeonLine) {
        var light = stroke(line, width: line.width * 1.4, blur: line.halo) { line.light.at($0) }
        for i in light.indices { light[i] *= 1 - (gentle ? 0.25 : 0.6) * calm[i] }
        lay(light, line.tint, line.haloStrength * 1.7 * lit)
    }

    func body(_ line: NeonLine) {
        // A blurred stroke loses height; this brings its middle back to about one.
        let lift = Float(min(2, 1 + 2 * line.soft * line.soft / (line.width * line.width)))
        var body = stroke(line, width: line.width, blur: line.soft) { line.light.at($0) }
        var core = stroke(line, width: line.width * 0.5, blur: line.soft * 0.75) { line.light.at($0) * line.focus.at($0) }
        let on = 0.13 + 0.87 * lit
        for i in body.indices { body[i] *= 1 - (gentle ? 0.25 : 0.66) * calm[i]; core[i] *= 1 - calm[i] }
        lay(body, line.tint, 0.9 * lift * on)
        lay(core, line.core, 1.0 * lit)
    }

    func line(_ line: NeonLine) { halo(line); body(line) }

    /// A small point of light.
    func spark(_ at: CGPoint, _ radius: CGFloat, _ hex: UInt32, _ strength: Float = 1) {
        func dot(_ r: CGFloat, _ blur: CGFloat) -> [Float] {
            mask(blur: blur) { $0.fillEllipse(in: CGRect(x: at.x - r, y: at.y - r, width: 2 * r, height: 2 * r)) }
        }
        lay(dot(radius * 2.4, radius * 2.2), .flat(hex), 0.5 * strength * lit)
        lay(dot(radius, radius * 0.5), .flat(0xFFFFFF), 0.95 * strength * lit)
    }

    /// The calm fill for busy cards: the whole picture sinks towards one deep colour.
    func sink(_ hex: UInt32, _ amount: Float) {
        let deep = NeonColor(hex).v
        for i in px.indices { px[i] += (deep - px[i]) * amount }
    }

    /// Bends everything brighter than `below` under it, the way `settle` does behind words: a busy card has words anywhere.
    func dim(below top: Float) {
        for i in px.indices {
            let y = simd_dot(NeonColor.linear(px[i]), SIMD3(0.2126, 0.7152, 0.0722)), knee = top * 0.5
            guard y > top - knee else { continue }
            let k = cbrt((top - knee * exp(-(y - (top - knee)) / knee)) / y)
            px[i] *= SIMD3(k, sqrt(k), sqrt(k))
        }
    }

    /// The colours so far are the card's own.
    func grounded() { if !quiet.isEmpty { base = px } }

    /// Holds the light down where words stand. What is darker than the limit stays as it is.
    private func settle() {
        if gentle { press(); return }
        for place in quiet {
            let mask = hushed(place.area), top = place.below
            for i in px.indices where mask[i] > 0.01 {
                func light() -> Float { simd_dot(NeonColor.linear(px[i]), SIMD3(0.2126, 0.7152, 0.0722)) }
                var y = light()
                guard y > top * 0.75 else { continue }
                // First back towards the card's own colour, so a pale line fades into it and never turns grey.
                if !base.isEmpty {
                    // How much paler it is than that colour decides how far its hue goes back.
                    let full = simd_length(SIMD2(base[i].y, base[i].z)), pale = max(0, 1 - simd_length(SIMD2(px[i].y, px[i].z)) / max(full, 0.01))
                    let away = base[i] - px[i], back = mask[i] * min(1, (y / top - 0.75) * 1.6), hue = max(back, mask[i] * min(1, pale * 2) * min(1, (y / top - 0.75) * 4))
                    px[i] += SIMD3(away.x * back, away.y * hue, away.z * hue)
                    y = light()
                    guard y > top * 0.75 else { continue }
                }
                // Then bent towards the limit, from 75 % of it on. OKLab scales as the cube root of light.
                let knee = top * 0.25, held = top - knee * exp(-(y - (top - knee)) / knee), k = 1 + (cbrt(held / y) - 1) * mask[i]
                px[i] *= SIMD3(k, sqrt(k), sqrt(k))
            }
        }
    }

    /// The gentle way: what is brighter than the card's own colour is pressed into the room between that colour and
    /// the limit, and takes back its hue, less behind a large figure. So a line still shows behind a figure, and never turns grey.
    private func press() {
        guard !base.isEmpty else { return }
        func light(_ c: SIMD3<Float>) -> Float { simd_dot(NeonColor.linear(c), SIMD3(0.2126, 0.7152, 0.0722)) }
        for place in quiet {
            let mask = hushed(place.area), top = place.below
            for i in px.indices where mask[i] > 0.01 {
                let y = light(px[i]), floor = min(light(base[i]), top * 0.86)
                guard y > floor else { continue }
                let room = top - floor, held = floor + room * (1 - exp(-(y - floor) / room)), hue = place.ownHue ? 0 : mask[i] * min(1, (y - floor) / room * (top > 0.18 ? 1.4 : 3)) * (top > 0.18 ? 0.6 : 1)
                px[i].y += (base[i].y - px[i].y) * hue; px[i].z += (base[i].z - px[i].z) * hue
                let k = 1 + (cbrt(held / max(light(px[i]), 1e-4)) - 1) * mask[i]
                px[i] *= SIMD3(k, sqrt(k), sqrt(k))
            }
        }
    }

    // MARK: The picture

    /// `pixels` per point of the finished picture.
    func picture(pixels: CGFloat = 3, grain: Float = 0.025) -> CGImage? {
        settle()
        let pw = Int((size.width * pixels).rounded()), ph = Int((size.height * pixels).rounded())
        let ratio = Float(scale / pixels), o = Float(margin * scale)
        let rgb = px.map(NeonColor.shown)
        var out = [UInt8](repeating: 255, count: pw * ph * 4)
        let side = NeonGrain.side
        out.withUnsafeMutableBufferPointer { out in
            rgb.withUnsafeBufferPointer { src in
                NeonGrain.tile.withUnsafeBufferPointer { noise in
                    for y in 0..<ph {
                        let sy = (Float(y) + 0.5) * ratio + o - 0.5, y0 = Int(sy), fy = sy - Float(y0)
                        for x in 0..<pw {
                            let sx = (Float(x) + 0.5) * ratio + o - 0.5, x0 = Int(sx), fx = sx - Float(x0), i = y0 * w + x0
                            let top = src[i] + (src[i + 1] - src[i]) * fx, low = src[i + w] + (src[i + w + 1] - src[i + w]) * fx
                            var c = top + (low - top) * fy
                            // Paper grain lifts and lowers the colour itself, a little stronger where there is light.
                            let n = noise[(y % side) * side + x % side] * grain * (0.55 + 0.75 * c.max())
                            c = simd_clamp(c + n * (0.47 + 0.65 * c), .zero, SIMD3(repeating: 1)) * 255
                            let p = (y * pw + x) * 4
                            out[p] = UInt8(c.z + 0.5); out[p + 1] = UInt8(c.y + 0.5); out[p + 2] = UInt8(c.x + 0.5)
                        }
                    }
                }
            }
        }
        return Self.image(out, pw, ph, .noneSkipFirst)
    }

    /// Blue first, the order the screen takes without a copy.
    static func image(_ bytes: [UInt8], _ w: Int, _ h: Int, _ alpha: CGImageAlphaInfo) -> CGImage? {
        guard let data = CGDataProvider(data: Data(bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: alpha.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// One tile of paper grain for every card, the same each time: fine specks over slightly larger, softer ones.
enum NeonGrain {
    static let side = 384
    static let tile: [Float] = {
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next() -> Float {
            seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
            return Float(seed >> 40) / Float(1 << 24)
        }
        let fine = (0..<side * side).map { _ in (next() + next() + next() + next() - 2) * 1.73 }
        let rough = (0..<side * side).map { _ in (next() + next() + next() + next() - 2) * 1.73 }
        /// Softened both ways, joined at the edges.
        func blurred(_ m: [Float], _ reach: Int) -> [Float] {
            let taps = (-reach...reach).map { exp(-Float($0 * $0) / Float(reach * reach) * 1.4) }
            let norm = taps.reduce(0) { $0 + $1 * $1 }
            var out = m
            for _ in 0..<2 {
                let src = out
                for y in 0..<side { for x in 0..<side {
                    var sum: Float = 0
                    for d in -reach...reach { sum += src[y * side + (x + d + side) % side] * taps[d + reach] }
                    out[x * side + y] = sum
                } }
            }
            return out.map { $0 / norm }
        }
        let a = blurred(fine, 1), b = blurred(rough, 3)
        return (0..<side * side).map { fine[$0] * 0.45 + a[$0] * 0.80 + b[$0] * 0.22 }
    }()
}
