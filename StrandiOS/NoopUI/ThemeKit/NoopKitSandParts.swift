import Charts
import SwiftUI

// MARK: - Sand on the pages in Trends, Stress, Nutrition and Fitness

/// The sentence of a page inside a tab, on the top panel.
struct NoopKitPageSay: View {
    let say: NoopSay
    var body: some View { NoopSayText(say: say).padding(.bottom, NoopSpace.l).noopKitTopEnd().padding(.bottom, NoopSpace.m) }
}

/// Your normal zone as a cloud between two thin lines, thickest at your normal; the pointer is the night.
struct NoopKitCloud: View {
    let recipe: NoopThemeRecipe
    let vital: Act2Vital

    var body: some View {
        let known = NoopKitVitalRow.word(vital) != nil
        let zone = Self.thousandth(vital.bandStart)...max(Self.thousandth(vital.bandStart) + 1, Self.thousandth(vital.bandStart + vital.bandWidth))
        let middle = vital.baseline >= 0 ? Self.thousandth(vital.baseline) : nil
        let color = Color(hex: vital.outside ? recipe.scores.medium : recipe.scores.high)
        NoopSandWide(height: 76) { width in
            let wide = CGFloat(width), x = { (part: Int) in CGFloat(part) / 1000 * wide }
            ZStack(alignment: .topLeading) {
                if known {
                    NoopSandImage(picture: .cloud(width: width, zone: zone, middle: middle, seed: 60 + vital.key.count))
                    ForEach([zone.lowerBound, zone.upperBound], id: \.self) { at in
                        Rectangle().fill(.white.opacity(0.35)).frame(width: 1, height: 20).position(x: x(at), y: 27)
                    }
                    if let middle { Rectangle().fill(.white).frame(width: 2, height: 30).position(x: x(middle), y: 27) }
                    NoopSandPointer(color: color).position(x: min(wide - 8, max(8, wide * vital.position)), y: 10)
                }
                label(vital.lowLabel, x(zone.lowerBound), wide)
                label(vital.highLabel, x(zone.upperBound), wide)
                if let middle, abs(x(middle) - x(zone.lowerBound)) > 70, abs(x(zone.upperBound) - x(middle)) > 70 { label(vital.baselineLabel, x(middle), wide) }
            }
        }
        .accessibilityHidden(true)
    }

    private func label(_ text: String, _ x: CGFloat, _ wide: CGFloat) -> some View {
        Text(text.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).monospacedDigit().foregroundStyle(NoopHTMLColor.copy).fixedSize()
            .position(x: min(wide - 20, max(20, x)), y: 64)
    }

    private static func thousandth(_ part: CGFloat) -> Int { Int((min(1, max(0, part)) * 1000).rounded()) }
}

/// Stress from 0 to 3 as a line that comes apart, and the figure under it.
struct NoopKitCone: View {
    let recipe: NoopThemeRecipe
    let stress: NoopThemeRecipe.Stress
    /// 0…3; nil without a score.
    let level: Double?
    let line: String

    var body: some View {
        let lit = level.map { min(2, max(0, Int($0))) }
        VStack(spacing: NoopSpace.xs) {
            NoopSandWide(height: 150) { width in
                NoopSandImage(picture: .cone(width: width, low: stress.low, medium: stress.medium, high: stress.high, lit: lit))
                    .overlay(alignment: .topLeading) {
                        if let level {
                            NoopSandPointer(color: NoopStressPalette.color(level))
                                .position(x: NoopSandCone.x(min(3, max(0, level)), CGFloat(width)), y: CGFloat(NoopSandCone.middle) - CGFloat(NoopSandCone.half(level)) - 12)
                        }
                    }
            }
            HStack(spacing: 0) {
                ForEach(Array(["Low", "Medium", "High"].enumerated()), id: \.offset) { i, name in
                    Text(verbatim: "\(i)")
                    Text(verbatim: name.noopLocalized).frame(maxWidth: .infinity).foregroundStyle(i == lit ? NoopHTMLColor.ink : NoopHTMLColor.copy)
                }
                Text(verbatim: "3")
            }
            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                Text(verbatim: level.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "—").font(recipe.font(46)).monospacedDigit()
                    .foregroundStyle(level == nil ? recipe.quiet : NoopHTMLColor.ink)
                if let level {
                    Text(NoopStressPalette.name(level).noopLocalized).font(recipe.sectionTitle).foregroundStyle(NoopStressPalette.word(level))
                }
            }
            Text(line).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Parts of a whole on one strip of sand.
struct NoopKitStrip: View {
    /// Amount and colour, left to right.
    let parts: [(Int, NoopKitColor)]
    var height: CGFloat = 14
    var strength = 100

    var body: some View {
        let total = parts.reduce(0) { $0 + $1.0 }
        var at = 0
        let laid = parts.compactMap { amount, color -> NoopSandPart? in
            guard amount > 0, total > 0 else { return nil }
            let from = at * 1000 / total
            at += amount
            return NoopSandPart(from: from, to: at * 1000 / total, color: color, amount: strength)
        }
        return NoopSandWide(height: height) { NoopSandImage(picture: .lane(width: $0, height: Int(height), parts: laid, ground: true, seed: 47)) }
            .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A standing bar of sand, poured to `height`.
struct NoopKitColumn: View {
    let ramp: NoopSandRamp
    let width: Int
    let height: CGFloat
    var strength = 100
    var seed = 21

    var body: some View {
        if height >= 1 { NoopSandImage(picture: .column(width: width, height: Int(height.rounded(.up)), ramp: ramp, strength: strength, seed: seed)) }
    }
}

/// An amount against its goal: a jar with that much sand in it.
struct NoopKitJar: View {
    let recipe: NoopThemeRecipe
    let value: String
    let word: String
    let label: String
    let fraction: Double
    let ramp: NoopSandRamp

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous), fill = CGFloat((min(1, max(0, fraction)) * 50).rounded() / 50)
        VStack(spacing: 3) {
            shape.fill(Color(hex: recipe.card.fill))
                .overlay(alignment: .bottom) { NoopKitColumn(ramp: ramp, width: 46, height: 108 * fill, seed: 26 + label.count) }
                .clipShape(shape)
                .overlay { shape.strokeBorder(.white.opacity(0.24), lineWidth: 1) }
                .frame(width: 46, height: 108)
                .padding(.bottom, 5)
            Text(verbatim: value.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .bold)).foregroundStyle(NoopHTMLColor.ink)
            Text(verbatim: word.noopLocalized).font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy)
            Text(verbatim: label.noopLocalized).font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.inkSoft)
        }
        .monospacedDigit().lineLimit(1).fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: label.noopLocalized))
        .accessibilityValue(Text(verbatim: "\(value.noopLocalized) \(word.noopLocalized)"))
    }
}

/// Sand under a line of readings: what a chart draws behind its marks.
struct NoopKitSandLine: View {
    /// Along the plot and up it, 0…1; a break where nothing was read.
    let points: [(x: Double, y: Double, starts: Bool)]
    /// Where a stretch has a colour of its own, 0…1.
    let parts: [(from: Double, to: Double, color: NoopKitColor)]
    var thin = false

    var body: some View {
        GeometryReader { proxy in
            let width = Int(proxy.size.width), height = Int(proxy.size.height)
            if width > 0, height > 0 {
                NoopSandImage(picture: .curve(width: width, height: height, heights: Self.heights(points, count: max(2, width / 2)),
                                              parts: parts.map { NoopSandPart(from: Self.thousandth($0.from), to: Self.thousandth($0.to), color: $0.color, amount: 100) }, thin: thin))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private static func thousandth(_ x: Double) -> Int { Int((min(1, max(0, x)) * 1000).rounded()) }

    /// `count` even steps read off the line between the points; nil before the first, after the last and in a break.
    static func heights(_ points: [(x: Double, y: Double, starts: Bool)], count: Int) -> [Int?] {
        var next = 0
        return (0..<count).map { step in
            let x = Double(step) / Double(count - 1)
            while next < points.count, points[next].x < x { next += 1 }
            guard next < points.count else { return nil }
            let b = points[next]
            if b.x == x { return thousandth(b.y) }
            guard next > 0, !b.starts else { return nil }
            let a = points[next - 1]
            return thousandth(a.y + (b.y - a.y) * (x - a.x) / (b.x - a.x))
        }
    }
}

/// Blood age in a ring woven of one strand for each result, in the colour of where it stands.
struct NoopKitWeave: View {
    let recipe: NoopThemeRecipe
    let strands: [NoopKitColor]
    let figure: String
    let caption: String

    /// Few results are still a whole ring.
    static func full(_ strands: [NoopKitColor]) -> [NoopKitColor] {
        guard !strands.isEmpty else { return [] }
        return (0..<max(48, strands.count)).map { strands[$0 * strands.count / max(48, strands.count)] }
    }

    var body: some View {
        ZStack {
            NoopSandImage(picture: .weave(side: 276, strands: Self.full(strands)))
            VStack(spacing: 2) {
                Text(verbatim: figure).font(recipe.font(50)).monospacedDigit().foregroundStyle(NoopHTMLColor.ink)
                Text(verbatim: caption).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
            }
            .lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: 130)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Lays a drawing over a chart's plot.
struct NoopKitPlot<Content: View>: View {
    let proxy: ChartProxy
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { geo in
            if let plot = proxy.plotFrame {
                let frame = geo[plot]
                content.frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
            }
        }
    }
}

/// How far a reading moved from then, the white line, to now.
struct NoopKitDrift: View {
    /// -1…1 of the way to an edge.
    let travel: Double
    let color: NoopKitColor

    var body: some View {
        NoopSandWide(height: 20) { width in
            ZStack {
                NoopSandImage(picture: .drift(width: width, from: 500, to: 500 + Int(min(1, max(-1, travel)) * 490), color: color, seed: 33))
                Rectangle().fill(.white).frame(width: 2, height: 18)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: A lit section

/// The ground of the one section on an open page that stands out: lit from the left, with a hairline over and under it.
struct NoopKitLitSection: View {
    var body: some View {
        LinearGradient(stops: [.init(color: Color(hex: 0x191919), location: 0), .init(color: Color(hex: 0x0A0A0A), location: 0.38), .init(color: .black, location: 0.8)],
                       startPoint: .leading, endPoint: .trailing)
            .overlay(alignment: .top) { line.frame(width: 264) }
            .overlay(alignment: .bottom) { line }
            .accessibilityHidden(true)
    }

    private var line: some View { Rectangle().fill(.white.opacity(0.16)).frame(height: 1) }
}

// MARK: A measure in a list

/// A measure in one line: its name over where it stands, its zones with you as a lit dot, and the reading.
struct NoopKitMarker: View {
    let recipe: NoopThemeRecipe
    let name: String
    let word: String
    var tint: Color? = nil
    var zones: [NoopMetric.Zone] = []
    let value: Double?
    let figure: String
    let unit: String

    var body: some View {
        HStack(spacing: NoopSpace.s) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: name).font(recipe.cardTitle).foregroundStyle(NoopHTMLColor.ink)
                Text(verbatim: word).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(tint.map { shade($0) } ?? recipe.quiet)
            }
            .lineLimit(2).minimumScaleFactor(0.75).multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let value, let place = Self.place(value, zones.map(\.range)) { scale(place).frame(width: 100, height: 14) }
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                NoopOutlineFigure(text: figure, size: 20, unitColor: recipe.quiet).foregroundStyle(value == nil ? recipe.quiet : NoopHTMLColor.ink)
                if value != nil, !unit.isEmpty {
                    Text(verbatim: unit).font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(recipe.quiet).lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            .frame(minWidth: 84, alignment: .trailing)
            NoopFixedChevron(direction: .right, color: recipe.quiet)
        }
        .frame(minHeight: 62)
        .padding(.vertical, NoopSpace.xxs)
        .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.16)).frame(height: 1).accessibilityHidden(true) }
        .contentShape(Rectangle())
    }

    /// The zone a reading is in and how far through it, 0…1. The middle of a zone that has no end.
    static func place(_ value: Double, _ zones: [Range<Double>]) -> (zone: Int, part: Double)? {
        guard let i = zones.firstIndex(where: { $0.contains(value) }) else { return nil }
        let zone = zones[i], wide = zone.upperBound - zone.lowerBound
        return (i, wide.isFinite && wide < 1e6 ? (value - zone.lowerBound) / wide : 0.5)
    }

    /// Aura's steps from poor to best on the recipe's scale, which has no colour a score or strain wears for something else.
    /// A `short` scale, a printed range, has only low, in range and high.
    static func step(_ color: Color, _ recipe: NoopThemeRecipe, short: Bool) -> NoopKitColor? {
        switch color {
        case NoopHTMLColor.red, NoopHTMLColor.amber: recipe.scores.low
        case NoopHTMLColor.warm: short ? recipe.scores.medium : 0xE59A4C
        case NoopHTMLColor.inkSoft: 0xDCE67C
        case Color(hex: 0x8FEFC0): 0x86D39A
        case NoopHTMLColor.green, NoopHTMLColor.gold: short ? recipe.sand?.fresh.from ?? recipe.scores.high : 0x55C9BE
        default: nil
        }
    }
    private func shade(_ color: Color) -> Color { Self.step(color, recipe, short: zones.count < 4).map { Color(hex: $0) } ?? color }

    /// Every zone as wide as the next; yours is lit.
    private func scale(_ place: (zone: Int, part: Double)) -> some View {
        Canvas { context, size in
            let gap: CGFloat = 2, wide = (size.width - gap * CGFloat(zones.count - 1)) / CGFloat(max(1, zones.count))
            for (i, zone) in zones.enumerated() {
                context.fill(Path(CGRect(x: CGFloat(i) * (wide + gap), y: size.height / 2 - 2.5, width: wide, height: 5)),
                             with: .color(shade(zone.color).opacity(i == place.zone ? 1 : 0.4)))
            }
            let x = min(size.width - 6, max(6, (CGFloat(place.zone) + CGFloat(place.part)) * (wide + gap)))
            context.fill(Path(ellipseIn: CGRect(x: x - 7, y: size.height / 2 - 7, width: 14, height: 14)), with: .color(.black))
            context.fill(Path(ellipseIn: CGRect(x: x - 5, y: size.height / 2 - 5, width: 10, height: 10)), with: .color(shade(zones[place.zone].color)))
        }
        .accessibilityHidden(true)
    }
}
