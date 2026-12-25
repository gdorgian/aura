import CoreGraphics
import Foundation

// MARK: - From a flat data picture to struck metal (25 Dec 2026)

/// What the medal shader needs to draw a picture as real relief: the slopes of its surface, the shade in its corners, how far
/// each point lies from an edge, and the walls that stand on its outlines. Worked out from the picture when a medal opens, so
/// a stamp, a year, a name or a date gets the same relief as the artwork. The same picture gives the same relief everywhere.
nonisolated struct MedalRelief: Sendable {
    /// A wall of the relief, as the shader reads it.
    struct Corner: Equatable, Sendable {
        /// On the dial, x to the right and y up, in shares of the medal's half side.
        var x, y: Float
        /// Out of the shape, along the dial.
        var nx, ny: Float
        /// How high this shape stands, and 0 at its foot or 1 at its top.
        var height, top: Float
    }

    /// How a part of the picture is struck.
    enum Level: Int, CaseIterable, Sendable {
        /// Fine lines and lettering: only their slopes.
        case line
        /// Small shapes: low walls.
        case low
        /// The symbol: full walls.
        case high

        /// In shares of the medal's half side.
        var height: Float { switch self { case .line: 0; case .low: 0.015; case .high: 0.032 } }
    }

    /// Dots on a side: all of the artwork's, or half for a small still, which takes a quarter of the time.
    static let full = 1024, half = 512
    /// Distances are kept this far on either side of an edge, in dots of the picture.
    static let reach: Float = 8
    /// The slopes of raised metal run on this far over the field, so its edge never takes the field's. The shader leaves them out there.
    static let skirt: Float = 3

    /// Red is metal without walls, green the tone, blue and alpha the distance to the edge of the high and of the low shapes.
    let surface: [UInt8]
    /// How the surface leans, right and up.
    let slopes: [Int16]
    /// The light left in the corners: of the raised metal, and of the field around it.
    let shade: [UInt8]
    /// The levels with walls, the lowest first.
    let levels: [Level]
    let corners: [Corner]
    let edges: [UInt32]
    let side: Int

    /// `engraved`: cut into plain metal, like a back, instead of standing on enamel.
    init?(_ picture: CGImage, side: Int = full, engraved: Bool = false) {
        guard let dots = Self.dots(of: picture, side: side) else { return nil }
        self.init(dots, side: side, step: Float(Self.full / side), engraved: engraved)
    }

    /// `dots`: four bytes each, rows from the top. `step`: how many dots of the artwork one of them stands for. All measures
    /// are in dots of the artwork.
    init(_ dots: [UInt8], side n: Int, step dot: Float = 1, engraved: Bool) {
        side = n
        let count = n * n
        var metal = Field(n), tone = Field(n), relief = Field(n)
        for i in 0..<count {
            metal[i] = Float(dots[i * 4]) / 255
            tone[i] = Float(dots[i * 4 + 1]) / 255
            relief[i] = Float(dots[i * 4 + 2]) / 255
        }
        metal = Self.whole(metal)
        let struck = engraved ? [UInt8](repeating: 0, count: count) : Self.levels(metal, step: dot)
        func part(_ level: Level) -> Field? {
            var some = false
            var f = Field(n)
            for i in 0..<count where metal[i] > 0 && struck[i] == level.rawValue { f[i] = metal[i]; some = true }
            return some ? f : nil
        }
        let high = part(.high), low = part(.low), line = part(.line) ?? Field(n)
        let toHigh = high.map(Self.outline), toLow = low.map(Self.outline)
        // An edge rounded off: how much metal lies around a dot rises across it without a trace of the dots.
        let roundHigh = high?.softened(1.9 / dot), roundLow = low?.softened(1.5 / dot)

        // The relief of the metal alone and of the enamel alone, so the step between them is only ever the wall.
        // A back has no relief but its engraving.
        let none = Field(n)
        let step = engraved ? (metal: none, enamel: none, broad: none) : Self.apart(relief, metal, step: dot)
        let height = engraved ? none : step.metal.smooth(), field = engraved ? none : step.enamel.smooth()
        let bead = line.softened(1 / dot)
        // How deep a point lies among what stands around it, near and far.
        var mass = Field(n)
        for i in 0..<count {
            let up = struck[i] == Level.high.rawValue ? Level.high.height : struck[i] == Level.low.rawValue ? Level.low.height : 0
            mass[i] = metal[i] * up / Level.high.height
        }
        let near = engraved ? none : mass.softened(2 / dot), wide = engraved ? none : mass.softened(9 / dot), far = engraved ? none : mass.softened(26 / dot)
        let dip = engraved ? none : height.softened(4 / dot)

        var surface = [UInt8](repeating: 0, count: count * 4)
        var slopes = [Int16](repeating: 0, count: count * 2)
        var shade = [UInt8](repeating: 255, count: count * 2)
        let reach = Self.reach
        func lean(_ f: Field, _ x: Int, _ y: Int) -> SIMD2<Float> {
            let l = max(0, x - 1), r = min(n - 1, x + 1), u = max(0, y - 1), d = min(n - 1, y + 1)
            return SIMD2(f[y * n + r] - f[y * n + l], f[u * n + x] - f[d * n + x]) * (0.5 / dot)
        }
        surface.withUnsafeMutableBufferPointer { surface in
        slopes.withUnsafeMutableBufferPointer { slopes in
        shade.withUnsafeMutableBufferPointer { shade in
            nonisolated(unsafe) let surface = surface, slopes = slopes, shade = shade
            DispatchQueue.concurrentPerform(iterations: n) { y in
                for x in 0..<n {
                    let i = y * n + x
                    let h = toHigh.map { $0[i] * dot } ?? -reach, l = toLow.map { $0[i] * dot } ?? -reach
                    let raised = max(h, l) > -Self.skirt
                    var slope = SIMD2<Float>()
                    var metal: Float = 1
                    if raised, let edge = h > l ? roundHigh : roundLow {
                        // On the metal: its own steps, and its round edge.
                        slope -= lean(height, x, y) * 7 * min(1, max(0, step.broad[i] * 2.5 - 0.85)) + lean(edge, x, y) * (h > l ? 3.6 : 2.8)
                        metal -= min(0.6, max(0, dip[i] - height[i]) * 2.2)
                    } else {
                        slope -= lean(field, x, y) * 3 + lean(bead, x, y) * (engraved ? -1.9 : 1.9)
                    }
                    let light = 1 - min(0.68, near[i] * 1.45) - 0.34 * min(1, wide[i] * 1.5) - 0.26 * min(1, far[i] * 1.4)
                    surface[i * 4] = UInt8(line[i] * 255)
                    surface[i * 4 + 1] = UInt8(tone[i] * 255)
                    surface[i * 4 + 2] = UInt8(min(1, max(0, 0.5 + h / reach / 2)) * 255)
                    surface[i * 4 + 3] = UInt8(min(1, max(0, 0.5 + l / reach / 2)) * 255)
                    slopes[i * 2] = Int16(min(1, max(-1, slope.x / 4)) * 32_767)
                    slopes[i * 2 + 1] = Int16(min(1, max(-1, slope.y / 4)) * 32_767)
                    shade[i * 2] = UInt8(min(1, max(0, metal)) * 255)
                    shade[i * 2 + 1] = UInt8(min(1, max(0, light)) * 255)
                }
            }
        }}}
        self.surface = surface
        self.slopes = slopes
        self.shade = shade
        var corners: [Corner] = [], edges: [UInt32] = []
        if let toHigh { Self.walls(toHigh, .high, &corners, &edges) }
        if let toLow { Self.walls(toLow, .low, &corners, &edges) }
        self.levels = [low == nil ? nil : Level.low, high == nil ? nil : .high].compactMap { $0 }
        self.corners = corners
        self.edges = edges
    }

    private static func dots(of picture: CGImage, side n: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: n * n * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            // Data, not colours: the picture's own space, so no value changes on the way.
            guard let space = picture.colorSpace?.model == .rgb ? picture.colorSpace : CGColorSpace(name: CGColorSpace.sRGB),
                  let g = CGContext(data: buffer.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: space,
                                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            g.interpolationQuality = picture.width == n ? .none : .high
            g.draw(picture, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        return drawn ? bytes : nil
    }
}

// MARK: - The maths

nonisolated extension MedalRelief {
    /// One number for each dot of a square picture.
    struct Field: Sendable {
        let side: Int
        var values: [Float]
        init(_ side: Int, _ value: Float = 0) { self.side = side; values = .init(repeating: value, count: side * side) }
        subscript(i: Int) -> Float {
            get { values[i] }
            set { values[i] = newValue }
        }

        /// Soft slopes without the steps of an 8-bit picture. Dots of another part, brighter or darker, do not mix in,
        /// so the edge between two parts stays.
        func smooth() -> Field {
            let reach = 6, near = (0...reach).map { exp(-Float($0 * $0) / 24.5) }
            let level = turned { from, to, n in
                Self.padded(from, n, by: reach) { row in
                    let sum = UnsafeMutablePointer<Float>.allocate(capacity: n * 2), all = sum + n
                    defer { sum.deallocate() }
                    for x in 0..<n { sum[x] = row[x]; all[x] = 1 }
                    for k in 1...reach {
                        let near = near[k], after = row + k, before = row - k
                        for x in 0..<n {
                            let a = (after[x] - row[x]) * 40, b = (before[x] - row[x]) * 40, aa = a * a, bb = b * b
                            let v = near / (1 + aa * aa), w = near / (1 + bb * bb)
                            sum[x] += after[x] * v + before[x] * w
                            all[x] += v + w
                        }
                    }
                    for x in 0..<n { to[x] = sum[x] / all[x] }
                }
            }
            return level.softened(0.9)
        }

        /// Blurred with a bell of this width: three boxes along the rows, then three along the columns.
        func softened(_ sigma: Float) -> Field {
            sigma < 2 ? bell(sigma) : boxed(sigma)
        }

        private func bell(_ sigma: Float) -> Field {
            let reach = max(1, Int((sigma * 3).rounded(.up)))
            let bell = (-reach...reach).map { exp(-Float($0 * $0) / (2 * sigma * sigma)) }, sum = bell.reduce(0, +)
            let weights = bell.map { $0 / sum }
            return turned { from, to, n in
                Self.padded(from, n, by: reach) { row in
                    for x in 0..<n { to[x] = row[x] * weights[reach] }
                    for k in 1...reach {
                        let w = weights[reach + k], after = row + k, before = row - k
                        for x in 0..<n { to[x] += (after[x] + before[x]) * w }
                    }
                }
            }
        }

        /// The row with its first and last value carried on past its ends, so a pass needs no edge cases.
        private static func padded(_ from: UnsafePointer<Float>, _ n: Int, by reach: Int, _ body: (UnsafePointer<Float>) -> Void) {
            let row = UnsafeMutablePointer<Float>.allocate(capacity: n + 2 * reach)
            defer { row.deallocate() }
            for k in 0..<reach { row[k] = from[0]; row[n + reach + k] = from[n - 1] }
            (row + reach).update(from: from, count: n)
            body(row + reach)
        }

        private func boxed(_ sigma: Float) -> Field {
            // Three boxes whose spread adds up to the bell's.
            let wide = (4 * sigma * sigma + 1).squareRoot(), r = max(1, Int(((wide - 1) / 2).rounded()))
            return turned { from, to, n in
                let line = UnsafeMutablePointer<Float>.allocate(capacity: n)
                defer { line.deallocate() }
                for x in 0..<n { line[x] = from[x] }
                for _ in 0..<3 {
                    var sum = line[0] * Float(r)
                    for x in 0..<r { sum += line[min(n - 1, x)] }
                    for x in 0..<n {
                        sum += line[min(n - 1, x + r)]
                        to[x] = sum / Float(2 * r + 1)
                        sum -= line[max(0, x - r)]
                    }
                    for x in 0..<n { line[x] = to[x] }
                }
            }
        }

        /// `pass` over every row, then over every column.
        func turned(_ pass: @Sendable (_ from: UnsafePointer<Float>, _ to: UnsafeMutablePointer<Float>, _ n: Int) -> Void) -> Field {
            let n = side
            var rows = Field(n), out = Field(n)
            values.withUnsafeBufferPointer { from in
                rows.values.withUnsafeMutableBufferPointer { to in
                    nonisolated(unsafe) let from = from.baseAddress!, to = to.baseAddress!
                    DispatchQueue.concurrentPerform(iterations: n) { y in pass(from + y * n, to + y * n, n) }
                }
            }
            rows.values.withUnsafeBufferPointer { from in
                out.values.withUnsafeMutableBufferPointer { to in
                    nonisolated(unsafe) let from = from.baseAddress!, to = to.baseAddress!
                    // Sixteen columns at a time, so the memory is read in order.
                    DispatchQueue.concurrentPerform(iterations: (n + 15) / 16) { block in
                        let first = block * 16, wide = min(16, n - first)
                        let a = UnsafeMutablePointer<Float>.allocate(capacity: n * 32), b = a + n * 16
                        defer { a.deallocate() }
                        for y in 0..<n { for k in 0..<wide { a[k * n + y] = from[y * n + first + k] } }
                        for k in 0..<wide { pass(a + k * n, b + k * n, n) }
                        for y in 0..<n { for k in 0..<wide { to[y * n + first + k] = b[k * n + y] } }
                    }
                }
            }
            return out
        }
    }

    /// The relief of the metal and of the enamel, each carried on over the other so that neither feels the edge between them,
    /// and how much metal lies around a dot: at an edge and on a thin bar there is no room for steps.
    static func apart(_ relief: Field, _ metal: Field, step dot: Float = 1) -> (metal: Field, enamel: Field, broad: Field) {
        let n = relief.side
        var on = relief, off = relief, inside = metal, outside = metal
        for y in 0..<n { for x in 0..<n {
            // A dot at an edge is a mix of both, so it belongs to neither.
            var least: Float = 1, most: Float = 0
            for v in max(0, y - 1)...min(n - 1, y + 1) { for u in max(0, x - 1)...min(n - 1, x + 1) {
                least = min(least, metal[v * n + u])
                most = max(most, metal[v * n + u])
            }}
            let i = y * n + x
            inside[i] = least > 0.6 ? 1 : 0
            outside[i] = most < 0.01 ? 1 : 0
            on[i] = relief[i] * inside[i]
            off[i] = relief[i] * outside[i]
        }}
        func filled(_ f: Field, _ weight: Field) -> Field {
            let sum = f.softened(1.4 / dot), w = weight.softened(1.4 / dot), wide = f.softened(5 / dot), all = weight.softened(5 / dot)
            var out = f
            for i in 0..<n * n where weight[i] == 0 { out[i] = (20 * sum[i] + wide[i]) / (20 * w[i] + all[i] + 1e-4) }
            return out
        }
        return (filled(on, inside), filled(off, outside), inside.softened(2.5 / dot))
    }

    /// Quiet metal is metal too: a dot is less than full only where an edge runs through it.
    static func whole(_ metal: Field) -> Field {
        let most = metal.turned { from, to, n in
            for x in 0..<n { to[x] = max(from[max(0, x - 2)], from[max(0, x - 1)], from[x], from[min(n - 1, x + 1)], from[min(n - 1, x + 2)]) }
        }
        var out = metal
        for i in metal.values.indices { out[i] = min(1, metal[i] / max(0.35, most[i] * 0.92)) }
        return out
    }

    /// The distance to a shape's edge, with an edge that is smooth between the dots: close by it is read from how much of
    /// a soft disc the shape covers.
    static func outline(_ shape: Field) -> Field {
        var out = distance(shape)
        let soft = shape.softened(1)
        for i in out.values.indices where abs(out[i]) < 3 {
            // The way from a straight edge at which a bell of width 1 is covered this much.
            let b = min(0.9995, max(0.0005, soft[i])), t = (-2 * log(min(b, 1 - b))).squareRoot()
            let far = t - (2.30753 + 0.27061 * t) / (1 + 0.99229 * t + 0.04481 * t * t), near = b > 0.5 ? far : -far
            let mix = min(1, max(0, (abs(out[i]) - 1.2) / 1.5))
            out[i] = near + (out[i] - near) * mix
        }
        return out
    }

    /// How far each dot lies from the edge of a shape: more than 0 inside. The edge runs through the dots it half covers.
    static func distance(_ shape: Field) -> Field {
        var out = shape, into = shape
        for i in shape.values.indices {
            let a = shape[i], d = 0.5 - a
            out[i] = a <= 0 ? .greatestFiniteMagnitude : a >= 1 ? 0 : max(0, d) * max(0, d)
            into[i] = a >= 1 ? .greatestFiniteMagnitude : a <= 0 ? 0 : max(0, -d) * max(0, -d)
        }
        out = nearest(out)
        into = nearest(into)
        for i in out.values.indices { out[i] = into[i].squareRoot() - out[i].squareRoot() }
        return out
    }

    /// The square of the way to the nearest dot, each dot starting with its own (Felzenszwalb and Huttenlocher).
    private static func nearest(_ start: Field) -> Field {
        let none = Float(1e9)
        var from = start
        for i in from.values.indices where from[i] > none { from[i] = none }
        return from.turned { f, d, n in
            let v = UnsafeMutablePointer<Int>.allocate(capacity: n), z = UnsafeMutablePointer<Float>.allocate(capacity: n + 1)
            defer { v.deallocate(); z.deallocate() }
            var k = 0
            v[0] = 0
            z[0] = -.infinity
            z[1] = .infinity
            for q in 1..<n {
                func meet(_ r: Int) -> Float { (f[q] - f[r] + Float(q * q - r * r)) / Float(2 * (q - r)) }
                var s = meet(v[k])
                while s <= z[k] { k -= 1; s = meet(v[k]) }
                k += 1
                v[k] = q
                z[k] = s
                z[k + 1] = .infinity
            }
            k = 0
            for q in 0..<n {
                while z[k + 1] < Float(q) { k += 1 }
                let r = v[k]
                d[q] = min(none, Float((q - r) * (q - r)) + f[r])
            }
        }
    }

    /// The level each dot is struck at. A shape stands high when a disc of some width fits in it. What is thinner is a line,
    /// also where it runs into a shape; a short thin end, like the tip of a wing, stays with its shape.
    static func levels(_ metal: Field, step dot: Float = 1) -> [UInt8] {
        let n = metal.side, count = n * n
        let core = 4 / dot, tip = 48 / dot, thin: Float = 2.3 / dot, thick = 8 / dot
        let deep = distance(metal)
        var kernel = Field(n)
        for i in 0..<count { kernel[i] = deep[i] >= core ? 1 : 0 }
        let away = distance(kernel)
        // 0 is nothing, 1 thin, 2 thick.
        var kind = [UInt8](repeating: 0, count: count)
        for i in 0..<count where metal[i] > 0 { kind[i] = -away[i] <= core + 1.2 ? 2 : 1 }
        var out = [UInt8](repeating: 0, count: count)
        for piece in pieces(kind, of: 1, side: n) {
            var reach: Float = 0, deepest: Float = 0
            for i in piece { reach = max(reach, -away[i]); deepest = max(deepest, deep[i]) }
            if reach <= core + tip { for i in piece { kind[i] = 2 } }
            else if deepest >= thin { for i in piece { out[i] = UInt8(Level.low.rawValue) } }
        }
        for piece in pieces(kind, of: 2, side: n) {
            var deepest: Float = 0
            for i in piece { deepest = max(deepest, deep[i]) }
            let level: Level = deepest >= thick ? .high : deepest >= thin ? .low : .line
            for i in piece { out[i] = UInt8(level.rawValue) }
        }
        return out
    }

    /// The dots of one kind, in pieces that hang together.
    static func pieces(_ kind: [UInt8], of wanted: UInt8, side n: Int) -> [[Int]] {
        var seen = [Bool](repeating: false, count: kind.count), out: [[Int]] = []
        for start in kind.indices where kind[start] == wanted && !seen[start] {
            var piece = [start], at = 0
            seen[start] = true
            while at < piece.count {
                let i = piece[at], x = i % n, y = i / n
                at += 1
                for dy in -1...1 { for dx in -1...1 where x + dx >= 0 && x + dx < n && y + dy >= 0 && y + dy < n {
                    let j = i + dy * n + dx
                    if kind[j] == wanted, !seen[j] { seen[j] = true; piece.append(j) }
                }}
            }
            out.append(piece)
        }
        return out
    }

    /// Walls along the line where `field` is 0, by marching squares, each corner facing straight out of the shape.
    static func walls(_ field: Field, _ level: Level, _ corners: inout [Corner], _ edges: inout [UInt32]) {
        let n = field.side, half = Float(n) / 2
        // The way out is read from a softer field, so light runs along a wall without streaks.
        let soft = field.softened(2.2)
        // Where the line crosses the side to the right of a dot, and the side under it.
        var right = [Int32](repeating: -1, count: n * n), under = right
        func corner(_ a: Int, _ b: Int) -> UInt32 {
            let t = field[a] / (field[a] - field[b])
            func lean(_ i: Int) -> SIMD2<Float> {
                let x = i % n, y = i / n
                return SIMD2(soft[y * n + min(n - 1, x + 1)] - soft[y * n + max(0, x - 1)], soft[max(0, y - 1) * n + x] - soft[min(n - 1, y + 1) * n + x])
            }
            let ga = lean(a), gb = lean(b), g = ga + (gb - ga) * t
            let long = max(1e-6, (g.x * g.x + g.y * g.y).squareRoot()), out = -g / long
            let x = Float(a % n) + (b == a + 1 ? t : 0) + 0.5, y = Float(a / n) + (b == a + 1 ? 0 : t) + 0.5
            let foot = Corner(x: x / half - 1, y: 1 - y / half, nx: out.x, ny: out.y, height: level.height, top: 0)
            var top = foot
            top.top = 1
            corners.append(foot)
            corners.append(top)
            return UInt32(corners.count - 2)
        }
        func on(_ a: Int, _ b: Int) -> UInt32 {
            if b == a + 1 {
                if right[a] < 0 { right[a] = Int32(corner(a, b)) }
                return UInt32(right[a])
            }
            if under[a] < 0 { under[a] = Int32(corner(a, b)) }
            return UInt32(under[a])
        }
        for y in 0..<n - 1 {
            for x in 0..<n - 1 {
                let i = y * n + x
                let a = field[i] > 0, b = field[i + 1] > 0, c = field[i + n + 1] > 0, d = field[i + n] > 0
                if a == b, b == c, c == d { continue }
                func up() -> UInt32 { on(i, i + 1) }
                func down() -> UInt32 { on(i + n, i + n + 1) }
                func left() -> UInt32 { on(i, i + n) }
                func far() -> UInt32 { on(i + 1, i + n + 1) }
                // The shape lies to the left of the way from p to q, seen from the front.
                func wall(_ p: UInt32, _ q: UInt32) { edges += [p, q, q + 1, p, q + 1, p + 1] }
                switch (a, b, c, d) {
                case (true, false, false, false): wall(left(), up())
                case (false, true, false, false): wall(up(), far())
                case (false, false, true, false): wall(far(), down())
                case (false, false, false, true): wall(down(), left())
                case (true, true, false, false): wall(left(), far())
                case (false, true, true, false): wall(up(), down())
                case (false, false, true, true): wall(far(), left())
                case (true, false, false, true): wall(down(), up())
                case (true, true, true, false): wall(left(), down())
                case (true, true, false, true): wall(down(), far())
                case (true, false, true, true): wall(far(), up())
                case (false, true, true, true): wall(up(), left())
                case (true, false, true, false): wall(left(), up()); wall(far(), down())
                default: wall(up(), far()); wall(down(), left())
                }
            }
        }
    }
}
