import CoreGraphics
import Foundation

// MARK: - Sand
//
// Bars, bands and charts made of single grains, for a recipe with `sand`. A picture is described by plain rounded
// values (`NoopSandPicture`) and drawn once from a fixed seed, so the same description always gives the same grains.
// Nothing here knows SwiftUI or the app: `NoopSandImage` draws the pictures off the main thread and keeps them.

/// Numbers that are the same on every launch and device (splitmix64).
struct NoopSandSeed: RandomNumberGenerator {
    private var state: UInt64
    init(_ n: Int) { state = UInt64(truncatingIfNeeded: n) &* 0x9E37_79B9_7F4A_7C15 &+ 0x123_4567 }

    mutating func next() -> UInt64 {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// 0…1.
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    /// Around 0, most of it within 1.
    mutating func bell() -> Double {
        let a = max(1e-9, unit()), b = unit()
        return (-2 * log(a)).squareRoot() * cos(2 * .pi * b)
    }
}

/// The steps of colour along a bar.
struct NoopSandRamp: Hashable, Sendable {
    var from: NoopKitColor
    var to: NoopKitColor

    init(_ from: NoopKitColor, _ to: NoopKitColor? = nil) { self.from = from; self.to = to ?? from }

    /// 0…1 along the bar, in five steps.
    func color(_ at: Double) -> NoopKitColor {
        guard from != to else { return from }
        let t = Double(min(4, max(0, Int(at * 5)))) / 4
        func part(_ shift: UInt32) -> UInt32 {
            let a = Double((from >> shift) & 255), b = Double((to >> shift) & 255)
            return UInt32((a + (b - a) * t).rounded()) << shift
        }
        return part(16) | part(8) | part(0)
    }
}

/// A part of a scale or a strip: where it ends (thousandths), its colour, and how much light or sand it has (percent).
struct NoopSandPart: Hashable, Sendable {
    var from = 0
    let to: Int
    let color: NoopKitColor
    var amount = 100
}

/// One picture of sand. Lengths are whole points; places and shares are thousandths.
enum NoopSandPicture: Hashable, Sendable {
    /// `fill` in 200ths; nil is an empty track. `lit`: on a light panel the empty part is pale.
    case bar(width: Int, height: Int, fill: Int?, ramp: NoopSandRamp, zone: ClosedRange<Int>?, lit: Bool, seed: Int)
    /// A standing bar poured to `height`, loose at the top.
    case column(width: Int, height: Int, ramp: NoopSandRamp, strength: Int, seed: Int)
    /// The curved band; each place has the colour of its part.
    case band(width: Int, parts: [NoopSandPart], seed: Int)
    /// A night as a stream that sinks as sleep deepens. `stages` has the lane (0 awake … 3 deep) at even steps.
    case stream(width: Int, height: Int, stages: [UInt8], tints: [NoopKitColor])
    /// Sand between moments of a strip; `ground` strews a little where there is none.
    case lane(width: Int, height: Int, parts: [NoopSandPart], ground: Bool, seed: Int)
    /// A cloud over a zone, thickest at `middle`; even across the zone without one.
    case cloud(width: Int, zone: ClosedRange<Int>, middle: Int?, seed: Int)
    /// A line that comes apart from left to right, in three colours; `lit` is the third you are in, the others are dim.
    case cone(width: Int, low: NoopKitColor, medium: NoopKitColor, high: NoopKitColor, lit: Int?)
    /// Sand under a line of `heights` (thousandths of the height, nil for a gap), in the colour of its part.
    case curve(width: Int, height: Int, heights: [Int?], parts: [NoopSandPart], thin: Bool)
    /// Sand that moves from one place to another, loose at the start and dense at the end.
    case drift(width: Int, from: Int, to: Int, color: NoopKitColor, seed: Int)
    /// Sand that thickens from left to right.
    case ruler(width: Int, color: NoopKitColor)
    /// A heap of `count` grains; `most` is the largest heap beside it.
    case heap(width: Int, count: Int, most: Int, color: NoopKitColor, seed: Int)
    /// Lines on a map in points, each as often as it was walked.
    case routes(width: Int, height: Int, lines: [[NoopSandPoint]], color: NoopKitColor)
    /// The woven ring: a strand for each colour.
    case weave(side: Int, strands: [NoopKitColor])

    /// The frame of the picture in points.
    var size: CGSize {
        switch self {
        case let .bar(width, height, _, _, _, _, _), let .column(width, height, _, _, _), let .stream(width, height, _, _),
             let .lane(width, height, _, _, _), let .curve(width, height, _, _, _), let .routes(width, height, _, _):
            CGSize(width: width, height: height)
        case let .band(width, _, _): CGSize(width: width, height: Int(NoopSandBand.height))
        case let .cloud(width, _, _, _): CGSize(width: width, height: 52)
        case let .cone(width, _, _, _, _): CGSize(width: width, height: 150)
        case let .drift(width, _, _, _, _): CGSize(width: width, height: 20)
        case let .ruler(width, _): CGSize(width: width, height: 40)
        case let .heap(width, _, _, _, _): CGSize(width: width, height: 92)
        case let .weave(side, _): CGSize(width: side + 24, height: side + 24)
        }
    }
}

struct NoopSandPoint: Hashable, Sendable {
    let x: Int
    let y: Int
}

/// The curve of the band: a wide circle seen from above.
enum NoopSandBand {
    static let height: CGFloat = 190
    static let thick: CGFloat = 74
    private static let bottom: CGFloat = 116
    private static let radius: CGFloat = 540

    /// The middle of the band at `x`, on a band `width` wide.
    static func middle(_ x: CGFloat, _ width: CGFloat) -> CGFloat {
        let d = x - width / 2
        return bottom - (radius - (radius * radius - d * d).squareRoot())
    }
    static func slope(_ x: CGFloat, _ width: CGFloat) -> CGFloat { (x - width / 2) / radius }
}

/// The stress scale's cone: half its height at a level of 0…3.
enum NoopSandCone {
    static let middle: CGFloat = 76
    static let inset: CGFloat = 18
    static func half(_ level: Double) -> Double { 2 + 50 * pow(max(0, level) / 3, 1.25) }
    static func x(_ level: Double, _ width: CGFloat) -> CGFloat { inset + (width - 2 * inset) * CGFloat(level / 3) }
}

// MARK: The grid of grains

private struct NoopSandGrid {
    let w: Int, h: Int
    let scale: Double
    var px: [UInt8]
    var seed: NoopSandSeed

    init(_ size: CGSize, scale: Double, seed: Int) {
        w = max(1, Int((size.width * scale).rounded()))
        h = max(1, Int((size.height * scale).rounded()))
        self.scale = scale
        px = .init(repeating: 0, count: w * h * 4)
        self.seed = NoopSandSeed(seed)
    }

    /// One cell; a brighter grain stays on top of a fainter one.
    mutating func set(_ x: Int, _ y: Int, _ color: NoopKitColor, _ light: Double, _ alpha: Double = 1) {
        guard x >= 0, y >= 0, x < w, y < h else { return }
        let i = (y * w + x) * 4
        guard alpha * 255 >= Double(px[i + 3]) else { return }
        px[i] = UInt8(min(255, Double((color >> 16) & 255) * light) * alpha)
        px[i + 1] = UInt8(min(255, Double((color >> 8) & 255) * light) * alpha)
        px[i + 2] = UInt8(min(255, Double(color & 255) * light) * alpha)
        px[i + 3] = UInt8(alpha * 255)
    }

    /// A loose grain at a point in points, in one of four strengths; a `soft` one is larger, with softer edges.
    mutating func grain(_ x: Double, _ y: Double, _ color: NoopKitColor, _ alpha: Double? = nil, soft: Bool = false) {
        let a = min(1, alpha ?? [0.95, 0.68, 0.45, 0.28][min(3, Int(seed.unit() * 4))])
        let left = Int((x * scale).rounded(.down)), top = Int((y * scale).rounded(.down))
        for (i, j) in [(0, 0), (1, 0), (0, 1), (1, 1)] { set(left + i, top + j, color, 1, a) }
        guard soft else { return }
        for (i, j) in [(2, 0), (2, 1), (0, 2), (1, 2)] { set(left + i, top + j, color, 1, a * 0.55) }
    }

    /// Three steps of brightness in packed sand.
    static func light(_ draw: Double) -> Double { draw < 0.3 ? 0.7 : draw < 0.62 ? 0.84 : 1 }

    var image: CGImage? {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let data = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: data, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)
    }
}

// MARK: The drawings

extension NoopSandPicture {
    /// Cells to a point in packed sand: two pixels of a 3x screen.
    private static let packed = 1.5
    /// Loose grains lie on the pixels of a 3x screen.
    private static let loose = 3.0

    /// The part of the cells at `x` that are filled: all of them, then fewer and fewer up to the value.
    static func share(_ x: Double, _ fill: Double) -> Double {
        let end = min(0.2, fill * 0.5), t = (x - (fill - end)) / max(end, 0.001)
        return t <= 0 ? 1 : t >= 1 ? 0 : pow(1 - t, 1.25)
    }

    /// Off the main thread: a wide one is some ten thousand grains.
    func draw() -> CGImage? {
        switch self {
        case let .bar(_, _, fill, ramp, zone, lit, seed): bar(fill.map { Double($0) / 200 }, ramp, zone, lit, seed)
        case let .column(_, _, ramp, strength, seed): column(ramp, Double(strength) / 100, seed)
        case let .band(_, parts, seed): band(parts, seed)
        case let .stream(_, _, stages, tints): stream(stages, tints)
        case let .lane(_, _, parts, ground, seed): lane(parts, ground, seed)
        case let .cloud(_, zone, middle, seed): cloud(zone, middle, seed)
        case let .cone(_, low, medium, high, lit): cone([low, medium, high], lit)
        case let .curve(_, _, heights, parts, thin): curve(heights, parts, thin)
        case let .drift(_, from, to, color, seed): drift(Double(from) / 1000, Double(to) / 1000, color, seed)
        case let .ruler(_, color): ruler(color)
        case let .heap(_, count, most, color, seed): heap(count, most, color, seed)
        case let .routes(_, _, lines, color): routes(lines, color)
        case let .weave(side, strands): weave(CGFloat(side), strands)
        }
    }

    private func bar(_ fill: Double?, _ ramp: NoopSandRamp, _ zone: ClosedRange<Int>?, _ lit: Bool, _ seed: Int) -> CGImage? {
        var s = NoopSandGrid(size, scale: Self.packed, seed: seed)
        for x in 0..<s.w {
            let at = (Double(x) + 0.5) / Double(s.w), p = fill.map { Self.share(at, $0) } ?? 0
            let color = ramp.color(at / max(fill ?? 1, 0.01))
            var empty: NoopKitColor = lit ? 0xFFFFFF : 0x2B2B2B, pale = lit ? 0.24 : 1
            if let zone, zone.contains(Int(at * 1000)) {
                let off = abs(at * 1000 - Double(zone.lowerBound + zone.upperBound) / 2) / max(1, Double(zone.upperBound - zone.lowerBound)) * 2
                empty = off < 0.36 ? 0x8C8C8C : off < 0.68 ? 0x6E6E6E : 0x565656
                pale = 1
            }
            for y in 0..<s.h {
                let r = s.seed.unit(), l = s.seed.unit(), g = s.seed.unit()
                if r < p { s.set(x, y, color, NoopSandGrid.light(l)) } else if g < 0.74 * (1 - p * 0.75) { s.set(x, y, empty, 1, pale) }
            }
        }
        return s.image
    }

    private func column(_ ramp: NoopSandRamp, _ strength: Double, _ seed: Int) -> CGImage? {
        var s = NoopSandGrid(size, scale: Self.packed, seed: seed)
        for y in 0..<s.h {
            let up = 1 - (Double(y) + 0.5) / Double(s.h), p = Self.share(up, 1), color = ramp.color(1 - up)
            for x in 0..<s.w {
                let l = s.seed.unit()
                if s.seed.unit() < p { s.set(x, y, color, NoopSandGrid.light(l) * strength) }
            }
        }
        return s.image
    }

    private func band(_ parts: [NoopSandPart], _ seed: Int) -> CGImage? {
        var s = NoopSandGrid(size, scale: Self.loose, seed: seed)
        let width = Double(size.width), half = Double(NoopSandBand.thick) / 2
        for _ in 0..<Int(14500 * width / 440) {
            let x = s.seed.unit() * width, u = s.seed.unit(), stray = s.seed.unit() < 0.09
            let off = stray ? s.seed.bell() * half * 0.9 : (u * 2 - 1) * half + s.seed.bell() * 5
            let slope = Double(NoopSandBand.slope(CGFloat(x), size.width))
            let y = Double(NoopSandBand.middle(CGFloat(x), size.width)) + off * (1 + slope * slope / 2)
            let base = [0.86, 0.62, 0.43, 0.28][min(3, Int(s.seed.unit() * 4))]
            guard let part = parts.first(where: { x / width * 1000 < Double($0.to) }) ?? parts.last else { continue }
            s.grain(x, y, part.color, (stray ? base * 0.5 : base) * Double(part.amount) / 100, soft: true)
        }
        return s.image
    }

    private func stream(_ stages: [UInt8], _ tints: [NoopKitColor]) -> CGImage? {
        guard stages.count > 1, tints.count == 4 else { return nil }
        var s = NoopSandGrid(size, scale: Self.loose, seed: 5)
        let width = Double(size.width), height = Double(size.height), lane = height / 4, last = stages.count - 1
        // Softened, so one stage flows into the next.
        let soft = stages.indices.map { i -> Double in
            let a = max(0, i - 2), b = min(last, i + 2)
            return stages[a...b].reduce(0) { $0 + Double(min(3, $1)) } / Double(b - a + 1)
        }
        for _ in 0..<Int(width * height * 0.45) {
            let t = s.seed.unit(), depth = soft[min(last, Int(t * Double(last)))], stage = min(3, Int(depth.rounded()))
            guard s.seed.unit() < [0.30, 0.62, 0.72, 1][stage] else { continue }
            let stray = s.seed.unit() < 0.05
            let y = lane * (depth + 0.5) + (stray ? s.seed.bell() * lane * 0.9 : (s.seed.unit() * 2 - 1) * lane * 0.40 + s.seed.bell() * 1.6)
            s.grain(t * width, min(height - 2, max(0, y)), tints[stage], stray ? 0.3 : nil)
        }
        return s.image
    }

    private func lane(_ parts: [NoopSandPart], _ ground: Bool, _ seed: Int) -> CGImage? {
        var s = NoopSandGrid(size, scale: Self.packed, seed: seed)
        for x in 0..<s.w {
            let at = (Double(x) + 0.5) / Double(s.w) * 1000
            let part = parts.first { at >= Double($0.from) && at < Double($0.to) }
            for y in 0..<s.h {
                let r = s.seed.unit(), l = s.seed.unit()
                if let part {
                    if r < Double(part.amount) / 100 { s.set(x, y, part.color, NoopSandGrid.light(l)) }
                } else if ground, r < 0.34 {
                    s.set(x, y, 0x262626, 1)
                }
            }
        }
        return s.image
    }

    private func cloud(_ zone: ClosedRange<Int>, _ middle: Int?, _ seed: Int) -> CGImage? {
        var s = NoopSandGrid(size, scale: Self.loose, seed: seed)
        let width = Double(size.width), from = Double(zone.lowerBound), to = Double(zone.upperBound), span = max(1, to - from)
        for _ in 0..<Int(7600 * width / 404) {
            let q = middle.map { Double($0) + s.seed.bell() * span * 0.27 } ?? (from + s.seed.unit() * span + s.seed.bell() * span * 0.03)
            let thick = middle.map { 5 + 14 * exp(-pow((q - Double($0)) / (span * 0.36), 2)) } ?? 10
            let y = 27 + s.seed.bell() * thick * 0.55
            s.grain(q / 1000 * width, y, 0xFFFFFF, q >= from && q <= to ? nil : s.seed.unit() < 0.45 ? 0.3 : 0.16)
        }
        return s.image
    }

    private func cone(_ colors: [NoopKitColor], _ lit: Int?) -> CGImage? {
        var s = NoopSandGrid(size, scale: Self.loose, seed: 41)
        for _ in 0..<Int(19000 * size.width / 440) {
            let level = s.seed.unit() * 3, step = min(2, Int(level)), spread = NoopSandCone.half(level)
            guard s.seed.unit() < 0.30 + 0.7 * level / 3 else { continue }
            let y = Double(NoopSandCone.middle) + (s.seed.unit() * 2 - 1) * spread * 0.8 + s.seed.bell() * spread * 0.17
            s.grain(Double(NoopSandCone.x(level, size.width)), y, colors[step],
                    [0.95, 0.66, 0.44, 0.27][min(3, Int(s.seed.unit() * 4))] * (step == lit ? 1 : 0.42))
        }
        return s.image
    }

    private func curve(_ heights: [Int?], _ parts: [NoopSandPart], _ thin: Bool) -> CGImage? {
        guard heights.count > 1 else { return nil }
        var s = NoopSandGrid(size, scale: Self.loose, seed: 9)
        let width = Double(size.width), height = Double(size.height), last = heights.count - 1
        // `thin` leaves only the line itself.
        for _ in 0..<Int(width * (thin ? 17 : 40)) {
            let t = s.seed.unit(), at = t * Double(last), i = min(last - 1, Int(at)), u = s.seed.unit(), pick = s.seed.unit()
            guard let a = heights[i], let b = heights[i + 1] else { continue }
            let up = (Double(a) + Double(b - a) * (at - Double(i))) / 1000 * height, top = height - up
            let part = parts.first { t * 1000 >= Double($0.from) && t * 1000 < Double($0.to) }
            let color = part?.color ?? 0xFFFFFF, onLine = thin || u < 0.36
            let down = onLine ? s.seed.bell() * 1.1 : pow(s.seed.unit(), 2.1) * up
            guard onLine || pick < 0.35 + up / 120 else { continue }
            s.grain(t * width, min(height - 1, top + (thin ? down : abs(down))), color,
                    thin ? nil : onLine ? 0.95 : max(0.14, 0.62 * (1 - down / max(up, 1))))
        }
        return s.image
    }

    private func drift(_ from: Double, _ to: Double, _ color: NoopKitColor, _ seed: Int) -> CGImage? {
        var s = NoopSandGrid(size, scale: Self.loose, seed: seed)
        let width = Double(size.width)
        for _ in 0..<900 { s.grain(s.seed.unit() * width, 10 + s.seed.bell() * 0.8, 0xFFFFFF, 0.2) }
        for _ in 0..<Int(900 + abs(to - from) * 6500) {
            let t = 1 - pow(s.seed.unit(), 1.7), x = from + (to - from) * t
            s.grain(x * width + s.seed.bell() * 3, 10 + s.seed.bell() * (1.2 + 2.2 * t), color, 0.3 + 0.65 * t * s.seed.unit())
        }
        return s.image
    }

    private func ruler(_ color: NoopKitColor) -> CGImage? {
        var s = NoopSandGrid(size, scale: Self.loose, seed: 31)
        for _ in 0..<Int(7000 * size.width / 404) {
            let t = s.seed.unit()
            guard s.seed.unit() < 0.12 + 0.88 * t else { continue }
            s.grain(t * Double(size.width), 28 + s.seed.bell() * (1.6 + 2.6 * t), color)
        }
        return s.image
    }

    private func heap(_ count: Int, _ most: Int, _ color: NoopKitColor, _ seed: Int) -> CGImage? {
        guard count > 0, most > 0 else { return nil }
        var s = NoopSandGrid(size, scale: Self.loose, seed: seed)
        let width = Double(size.width), part = min(1, Double(count) / Double(most))
        let wide = (13 + 17 * part.squareRoot()) * width / 128, top = 78 * pow(part, 0.62)
        var left = min(count, 9000)
        while left > 0 {
            let x = s.seed.bell() * wide, roof = top * exp(-x * x / (2 * wide * wide * 0.8))
            guard abs(x) < width / 2 - 3 else { continue }
            s.grain(width / 2 + x, 90 - s.seed.unit() * roof, color)
            left -= 1
        }
        return s.image
    }

    private func routes(_ lines: [[NoopSandPoint]], _ color: NoopKitColor) -> CGImage? {
        var s = NoopSandGrid(size, scale: Self.loose, seed: 160)
        // At most this many grains, however long the record is.
        let long = lines.reduce(0.0) { sum, line in sum + zip(line, line.dropFirst()).reduce(0) { $0 + Self.length($1.0, $1.1) } }
        let each = min(1.9, 60_000 / max(1, long))
        for line in lines {
            for (a, b) in zip(line, line.dropFirst()) {
                let wanted = Self.length(a, b) * each
                for _ in 0..<(Int(wanted) + (s.seed.unit() < wanted - wanted.rounded(.down) ? 1 : 0)) {
                    let t = s.seed.unit()
                    s.grain(Double(a.x) + Double(b.x - a.x) * t + s.seed.bell() * 1.15, Double(a.y) + Double(b.y - a.y) * t + s.seed.bell() * 1.15, color)
                }
            }
        }
        return s.image
    }

    private static func length(_ a: NoopSandPoint, _ b: NoopSandPoint) -> Double { hypot(Double(b.x - a.x), Double(b.y - a.y)) }

    /// Each strand is a circle that touches the outer edge once and the inner edge once, bright on one side and dim on
    /// the other.
    private func weave(_ side: CGFloat, _ strands: [NoopKitColor]) -> CGImage? {
        let scale = 3.0, across = (side + 24) * scale, space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil, width: Int(across), height: Int(across), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: across)
        context.scaleBy(x: scale, y: -scale)
        let c = (side + 24) / 2, out = side / 2 - 1, hole = out * 0.53, ring = (out + hole) / 2, shift = (out - hole) / 2
        func color(_ hex: NoopKitColor, _ alpha: CGFloat) -> CGColor {
            CGColor(colorSpace: space, components: [CGFloat((hex >> 16) & 255) / 255, CGFloat((hex >> 8) & 255) / 255, CGFloat(hex & 255) / 255, alpha]) ?? CGColor(gray: 1, alpha: alpha)
        }
        // A little lower than wide, as if seen from the front.
        context.translateBy(x: 0, y: c * 0.055)
        context.scaleBy(x: 1, y: 0.945)
        if let first = strands.first {
            let far = out + 12, light = color(first, 0.13), none = color(first, 0)
            if let glow = CGGradient(colorsSpace: space, colors: [none, light, light, none] as CFArray, locations: [hole / far - 0.12, hole / far, out / far, 1]) {
                context.drawRadialGradient(glow, startCenter: CGPoint(x: c, y: c), startRadius: 0, endCenter: CGPoint(x: c, y: c), endRadius: far, options: [])
            }
        }
        context.setLineWidth(side > 180 ? 1.25 : 1.1)
        context.setLineCap(.round)
        for bright in [false, true] {
            for (i, hex) in strands.enumerated() {
                let a = (Double(i) / Double(strands.count) * 360 + 100) * .pi / 180
                context.addArc(center: CGPoint(x: c + shift * cos(a), y: c + shift * sin(a)), radius: ring,
                               startAngle: a + (bright ? 0 : 175) * .pi / 180, endAngle: a + (bright ? 178 : 362) * .pi / 180, clockwise: false)
                context.setStrokeColor(color(hex, bright ? 0.58 : 0.24))
                context.strokePath()
            }
        }
        return context.makeImage()
    }
}
