import SwiftUI

// MARK: - Charts of fine dots
//
// What `NoopThemeRecipe.Marks.dots` draws. Dots of one colour and one brightness are one path, so a whole chart is a
// dozen fills at most, drawn once in a Canvas and again only when its readings change. No glow, no blur, no clock.
// Nothing here knows the app: a chart takes its readings as parts of its own height.

/// Dots gathered by colour and brightness: one path and one fill for each.
struct NoopKitDots {
    /// The large dots of an open chart, and the small ones of a row's chart or a meter: from one to the next, and across.
    static let pitch: CGFloat = 13 * px, dot: CGFloat = 2, finePitch: CGFloat = 10 * px, fine: CGFloat = 5 * px
    /// A pixel at three to a point. Places are rounded to it, else the rows look uneven.
    static let px: CGFloat = 1.0 / 3
    /// A dot that holds no reading, by what it says: a day without one, the unlit part of a meter, the unlit part of a
    /// night's lane, beside and beyond the usual range.
    static let missing = grey(0x4A), unlit = grey(0x33), asleep = grey(0x2A), beside = grey(0x6F), beyond = grey(0x38), aim = grey(0x7A)
    private static let steps = 12
    private static func grey(_ v: Double) -> Color { Color(.sRGB, white: v / 255) }

    private struct Ink: Hashable { let color: Color, step: Int }
    private var paths: [Ink: Path] = [:]

    var fills: Int { paths.count }

    mutating func add(_ x: CGFloat, _ y: CGFloat, _ side: CGFloat, _ color: Color, _ light: Double = 1) {
        let step = Int((min(1, max(0, light)) * Double(Self.steps)).rounded())
        guard step > 0 else { return }
        paths[Ink(color: color, step: step), default: Path()]
            .addEllipse(in: CGRect(x: (x / Self.px).rounded() * Self.px, y: (y / Self.px).rounded() * Self.px, width: side, height: side))
    }

    /// A bar of `rows` rows standing on `foot`, brightest in its own top row.
    mutating func bar(_ x: CGFloat, foot: CGFloat, columns: Int, rows: Int, _ color: Color, small: Bool = false, light: Double = 1) {
        let pitch = small ? Self.finePitch : Self.pitch, side = small ? Self.fine : Self.dot
        for r in 0..<rows {
            for c in 0..<columns {
                add(x + CGFloat(c) * pitch, foot - side - CGFloat(rows - 1 - r) * pitch, side, color, light * Self.fall(r, of: rows))
            }
        }
    }

    /// Light falls evenly from a bar's own top row to a fifth at its foot.
    static func fall(_ row: Int, of rows: Int) -> Double { rows < 2 ? 1 : 1 - 0.8 * Double(row) / Double(rows - 1) }
    /// How many dots fit in `width`.
    static func count(_ width: CGFloat, small: Bool = false) -> Int {
        let pitch = small ? finePitch : pitch, side = small ? fine : dot
        return max(1, Int((width + pitch - side) / pitch))
    }

    func fill(_ context: GraphicsContext) {
        for (ink, path) in paths { context.fill(path, with: .color(ink.color.opacity(Double(ink.step) / Double(Self.steps)))) }
    }
}

// MARK: Bars

struct NoopKitDotBar: Equatable {
    /// 0…1 of the chart's height; nil without a reading.
    let part: Double?
    let color: Color
}

/// Bars side by side, one for each reading; a missing one is a single dark row.
struct NoopKitDotBars: View {
    let bars: [NoopKitDotBar]
    var height: CGFloat
    /// Between two bars, in points; less than a dot's pitch for bars that nearly touch.
    var gap: CGFloat = 3.5
    /// A thin line across at this part of the height.
    var line: Double? = nil

    var body: some View {
        Canvas { context, size in
            let step = size.width / CGFloat(max(1, bars.count)), rows = max(1, Int(size.height / NoopKitDots.pitch))
            let columns = NoopKitDots.count(step - gap), wide = CGFloat(columns - 1) * NoopKitDots.pitch + NoopKitDots.dot
            var dots = NoopKitDots()
            for (i, bar) in bars.enumerated() {
                let x = CGFloat(i) * step + (step - wide) / 2
                if let part = bar.part {
                    dots.bar(x, foot: size.height, columns: columns, rows: max(1, Int((min(1, max(0, part)) * Double(rows)).rounded())), bar.color)
                } else {
                    dots.bar(x, foot: size.height, columns: columns, rows: 1, NoopKitDots.missing)
                }
            }
            dots.fill(context)
            if let line {
                context.fill(Path(CGRect(x: 0, y: size.height * (1 - line), width: size.width, height: 2 * NoopKitDots.px)), with: .color(.white.opacity(0.8)))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// A row's small chart: seven bars three dots wide.
struct NoopKitDotWeek: View {
    /// 0…1; nil for a day without a reading.
    let parts: [Double?]
    var color = Color.white
    static let rows = 9
    private static let gap = 7 * NoopKitDots.px
    static func width(_ bars: Int) -> CGFloat { CGFloat(bars * 3) * NoopKitDots.finePitch + CGFloat(max(0, bars - 1)) * gap }

    var body: some View {
        Canvas { context, size in
            var dots = NoopKitDots()
            for (i, part) in parts.enumerated() {
                let x = CGFloat(i * 3) * NoopKitDots.finePitch + CGFloat(i) * Self.gap
                dots.bar(x, foot: size.height, columns: 3, rows: part.map { max(1, Int(($0 * Double(Self.rows)).rounded())) } ?? 1,
                         part == nil ? NoopKitDots.missing : color, small: true)
            }
            dots.fill(context)
        }
        .frame(width: Self.width(parts.count), height: CGFloat(Self.rows) * NoopKitDots.finePitch)
        .accessibilityHidden(true)
    }
}

/// Readings along a time, a column of dots for each step of it: a day's heart rate, or what is left of a coffee.
struct NoopKitDotColumns: View {
    /// 0…1 of the height at a place 0…1 along the width; nil where nothing was recorded.
    let columns: [NoopKitDotBar]

    var body: some View {
        Canvas { context, size in
            let rows = max(1, Int(size.height / NoopKitDots.pitch))
            var dots = NoopKitDots()
            for (i, column) in columns.enumerated() {
                guard let part = column.part else { continue }
                dots.bar(CGFloat(i) * size.width / CGFloat(columns.count), foot: size.height, columns: 1,
                         rows: max(1, Int((min(1, max(0, part)) * Double(rows)).rounded())), column.color)
            }
            dots.fill(context)
        }
        .accessibilityHidden(true)
    }
}

// MARK: Lines

/// How much of something: rows of dots lit from the left. A target is a lighter stretch between two marks.
struct NoopKitDotAmount: View {
    /// Where the lit stretch begins, for one that starts later than the bar.
    var from = 0.0
    let fill: Double
    var color = Color.white
    var aim: ClosedRange<Double>? = nil
    var aimColor = NoopKitDots.aim
    var rows = 3
    private var height: CGFloat { CGFloat(rows - 1) * NoopKitDots.finePitch + NoopKitDots.fine }

    var body: some View {
        Canvas { context, size in
            let columns = NoopKitDots.count(size.width, small: true)
            let first = (Double(columns) * min(1, max(0, from))).rounded(.down), lit = Double(columns) * min(1, max(0, fill))
            var dots = NoopKitDots()
            for c in 0..<columns {
                let on = Double(c) >= first && Double(c) < lit, inAim = aim?.contains((Double(c) + 0.5) / Double(columns)) == true
                for r in 0..<rows {
                    dots.add(CGFloat(c) * NoopKitDots.finePitch, 3 + CGFloat(r) * NoopKitDots.finePitch, NoopKitDots.fine,
                             on ? color : inAim ? aimColor : NoopKitDots.unlit, on ? 0.45 + 0.55 * (Double(c) - first) / max(1, lit - first) : 1)
                }
            }
            dots.fill(context)
            for mark in aim.map({ [$0.lowerBound, $0.upperBound] }) ?? [] {
                let x = min(size.width - 1.5, max(0, size.width * CGFloat(mark) - 0.75))
                context.fill(Path(roundedRect: CGRect(x: x, y: 0, width: 1.5, height: size.height), cornerRadius: 0.75), with: .color(.white.opacity(0.85)))
            }
        }
        .frame(height: height + 6)
        .flipsForRightToLeftLayoutDirection(true)
        .accessibilityHidden(true)
    }
}

/// Where a reading stands: dots bright in the usual range, grey beside it, dark beyond, a gap where two of them meet,
/// and one solid mark at the reading. With `lit`, only the stretch between two places is bright, in that colour.
struct NoopKitDotRange: View {
    let range: ClosedRange<Double>
    let value: Double
    let color: Color
    /// The card under it, so the mark stands clear of the dots.
    let ground: Color
    /// An upright line at the wearer's own normal; left out where the mark covers it.
    var normal: Double? = nil
    /// An open ring, where the reading was before.
    var before: Double? = nil
    var lit: Color? = nil
    /// How far the grey reaches on either side of the range.
    private static let near = 0.13

    var body: some View {
        Canvas { context, size in
            let columns = NoopKitDots.count(size.width), top = (size.height - 2 * NoopKitDots.pitch - NoopKitDots.dot) / 2
            func zone(_ c: Int) -> Int {
                let at = (Double(c) + 0.5) / Double(columns)
                if range.contains(at) { return 2 }
                return lit == nil && at >= range.lowerBound - Self.near && at <= range.upperBound + Self.near ? 1 : 0
            }
            var dots = NoopKitDots()
            for c in 0..<columns where c == 0 || lit != nil || zone(c) == zone(c - 1) {
                let color = [NoopKitDots.beyond, NoopKitDots.beside, lit ?? .white][zone(c)]
                for r in 0..<3 { dots.add(CGFloat(c) * NoopKitDots.pitch, top + CGFloat(r) * NoopKitDots.pitch, NoopKitDots.dot, color) }
            }
            dots.fill(context)
            func at(_ part: Double) -> CGPoint { CGPoint(x: min(size.width - 6.3, max(6.3, size.width * CGFloat(part))), y: size.height / 2) }
            func disc(_ p: CGPoint, _ r: CGFloat, _ color: Color) {
                context.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(color))
            }
            if let normal, abs(at(normal).x - at(value).x) > 9 {
                let x = at(normal).x
                context.fill(Path(CGRect(x: x - 2.75, y: 0, width: 5.5, height: size.height)), with: .color(ground))
                context.fill(Path(roundedRect: CGRect(x: x - 0.75, y: 0, width: 1.5, height: size.height), cornerRadius: 0.75), with: .color(.white.opacity(0.93)))
            }
            if let before {
                let p = at(before)
                disc(p, 8.3, ground)
                context.stroke(Path(ellipseIn: CGRect(x: p.x - 5.3, y: p.y - 5.3, width: 10.6, height: 10.6)), with: .color(NoopHTMLColor.copy), lineWidth: 1.8)
            }
            disc(at(value), 8.3, ground)
            disc(at(value), 6.3, color)
        }
        .frame(height: 18)
        .flipsForRightToLeftLayoutDirection(true)
        .accessibilityHidden(true)
    }
}

/// A stretch of time in its parts, one after the other along a line of dots, a gap between two of them.
struct NoopKitDotShares: View {
    let parts: [(share: Double, color: Color)]
    var rows = 3
    var light = 1.0

    var body: some View {
        Canvas { context, size in
            let columns = NoopKitDots.count(size.width), total = parts.reduce(0) { $0 + $1.share }
            func part(_ c: Int) -> Int? {
                let at = (Double(c) + 0.5) / Double(columns) * total
                var end = 0.0
                return parts.firstIndex { end += $0.share; return at < end }
            }
            var dots = NoopKitDots()
            for c in 0..<columns {
                let i = part(c)
                if c > 0, i != part(c - 1) { continue }
                for r in 0..<rows {
                    dots.add(CGFloat(c) * NoopKitDots.pitch, CGFloat(r) * NoopKitDots.pitch, NoopKitDots.dot,
                             total > 0 ? i.map { parts[$0].color } ?? NoopKitDots.unlit : NoopKitDots.unlit, light)
                }
            }
            dots.fill(context)
        }
        .frame(height: CGFloat(rows - 1) * NoopKitDots.pitch + NoopKitDots.dot)
        .accessibilityHidden(true)
    }
}

// MARK: The night

/// The night as a field of dots, a lane for each stage, lit where the night was in it.
struct NoopKitDotStages: View {
    struct Run { let stage: Int; let from: Double, to: Double }
    let runs: [Run]
    /// Which stages, top to bottom, and the colour of each stage by its number.
    let lanes: [Int]
    let colors: [Color]
    /// One stage picked out; the others are dim.
    var picked: Int? = nil
    static let lane: CGFloat = 23, line: CGFloat = 11

    /// Whether a stage holds the slice of the night from `a` to `b`: most of it, or for a waking any of it.
    static func holds(_ stage: Int, _ a: Double, _ b: Double, in runs: [Run]) -> Bool {
        let held = runs.reduce(0) { $1.stage == stage ? $0 + max(0, min(b, $1.to) - max(a, $1.from)) : $0 }
        return stage == 0 ? held > 0 : held >= (b - a) * 0.5
    }

    var body: some View {
        Canvas { context, size in
            let columns = NoopKitDots.count(size.width)
            var dots = NoopKitDots()
            for (l, stage) in lanes.enumerated() {
                for c in 0..<columns {
                    let on = Self.holds(stage, Double(c) / Double(columns), Double(c + 1) / Double(columns), in: runs)
                    for r in 0..<3 {
                        dots.add(CGFloat(c) * NoopKitDots.pitch, CGFloat(l) * Self.lane + CGFloat(r) * NoopKitDots.pitch, NoopKitDots.dot,
                                 on ? colors[stage] : NoopKitDots.asleep, on && picked != nil && picked != stage ? 0.35 : 1)
                    }
                }
            }
            dots.fill(context)
        }
        .frame(height: CGFloat(lanes.count - 1) * Self.lane + Self.line)
        .accessibilityHidden(true)
    }
}

// MARK: The picker's picture

/// Glance in small: its ball and meters over three rows, for the theme picker.
struct NoopKitDotMiniature: View {
    private static let green = Color(hex: 0x5BF0A6)
    private let recipe = NoopThemeRecipe.glance

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 7) {
                Canvas { context, size in
                    let c = CGPoint(x: size.width / 2, y: size.height / 2), r = size.width / 2 - 2
                    for row in -5...5 {
                        for column in -5...5 {
                            let x = CGFloat(column) / 5, y = CGFloat(row) / 5, d = (x * x + y * y).squareRoot()
                            guard d <= 1.02 else { continue }
                            let dot = 0.5 + 0.9 * (1 - d * 0.7)
                            context.fill(Path(ellipseIn: CGRect(x: c.x + x * r - dot, y: c.y + y * r - dot, width: 2 * dot, height: 2 * dot)),
                                         with: .color(Self.green.opacity(0.35 + 0.65 * (1 - d))))
                        }
                    }
                }
                .frame(width: 42, height: 42)
                VStack(spacing: 5) {
                    NoopKitDotAmount(fill: 0.6, color: Color(hex: recipe.scores.strain))
                    NoopKitDotAmount(fill: 0.85, color: Color(hex: recipe.scores.sleep))
                }
            }
            row { Circle().fill(Self.green).frame(width: 4, height: 4) }
            row { RoundedRectangle(cornerRadius: 3).fill(Color(hex: recipe.style.pill ?? 0)).frame(width: 24, height: 10) }
            row { NoopKitDotWeek(parts: [0.3, 0.6, 0.2, 0.45]).scaleEffect(0.42).frame(width: 24, height: 12) }
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .background(Color.black)
        .accessibilityHidden(true)
    }

    private func row(@ViewBuilder _ end: () -> some View) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return HStack {
            Capsule().fill(NoopHTMLColor.ink).frame(width: 24, height: 3)
            Spacer()
            end()
        }
        .padding(.horizontal, 7)
        .frame(height: 22)
        .background(shape.fill(Color(hex: recipe.card.fill)).overlay(shape.strokeBorder(.white.opacity(0.1), lineWidth: 0.5)))
    }
}
