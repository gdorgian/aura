import SwiftUI

// MARK: - Outline's parts
//
// Charcoal cards with a thin line around them in their topic's colour, bold coloured figures and flat bars. It shares
// Glow's hooks: a page puts the topic into `noopGlow`, and `noopOutline` says which of the two
// draws it. The line only names the topic. Good or bad is said by a ring, a figure or a mark, never by the line.
// Everything here is drawn once: no blur, no glass, no clock at rest.

extension EnvironmentValues {
    /// The cards lit through `noopGlow` are drawn as Outline's instead of Glow's.
    @Entry var noopOutline = false
    /// In Outline, the cards here set their figures bold and their quietest grey a step lighter: the pages whose cards
    /// are shared with every theme, line for line.
    @Entry var noopOutlineFigures = false
}

extension View {
    /// The card light of a section about `topic`, on a page in `theme`; the themes with plain cards have none. `neon` is
    /// what Neon draws on it.
    func noopThemeCards(_ theme: NoopHeroFamily, _ topic: NoopGlowTopic, neon: NeonTopic) -> some View {
        environment(\.noopGlow, theme.lightsCards ? topic : nil).environment(\.noopOutline, theme.outlines)
            .environment(\.noopRecipe, theme.recipe?.about(food: neon == .food))
            .environment(\.noopNeon, theme == .neon ? neon : nil)
    }

    /// A header the wearer put on a Neon page keeps its own letters and greys.
    func noopOwnLook(_ section: String) -> some View {
        transformEnvironment(\.noopNeon) { if NeonTopic.isHeader(section) { $0 = nil } }.modifier(NoopKitOwnLook(section: section))
    }

    /// Another drawing for one card of a section, where two of its cards are about different things. Only in Neon.
    func noopNeonTopic(_ topic: NeonTopic) -> some View {
        transformEnvironment(\.noopNeon) { if $0 != nil { $0 = topic } }
    }
}

/// A figure's colour on the pages whose cards every theme shares: Outline sets it in its topic's colour, or in `own`.
struct NoopOutlineInk: ShapeStyle {
    let color: Color
    let own: Color?
    init(_ color: Color, _ own: Color? = nil) { self.color = color; self.own = own }

    func resolve(in environment: EnvironmentValues) -> Color {
        guard environment.noopOutline, environment.noopOutlineFigures, let topic = environment.noopGlow else { return color }
        return own ?? environment.noopKit?.figure(topic) ?? topic.bright
    }
}

/// A bar's fill: flat with hardly rounded ends in Outline, in `flat` where the other themes shade it; else a capsule.
struct NoopBarFill<Fill: ShapeStyle>: View {
    let fill: Fill
    let flat: Color?
    @Environment(\.noopOutline) private var outline
    init(_ fill: Fill, flat: Color? = nil) { self.fill = fill; self.flat = flat }

    var body: some View {
        if outline {
            RoundedRectangle(cornerRadius: 2.5).fill(flat.map { AnyShapeStyle($0) } ?? AnyShapeStyle(fill))
        } else {
            Capsule().fill(fill)
        }
    }
}

/// The card: charcoal with a breath of its topic's colour, and the thin line.
struct NoopOutlineSurface: View {
    let topic: NoopGlowTopic
    static let radius: CGFloat = 26
    @Environment(\.noopKit) private var kit

    var body: some View {
        if let kit { NoopKitSurface(recipe: kit) } else { charcoal }
    }

    @ViewBuilder private var charcoal: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        shape.fill(Color(hex: 0x111314))
            .overlay(shape.fill(LinearGradient(colors: [topic.hues.edge.opacity(0.09), topic.hues.edge.opacity(0.015)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing)))
            .overlay(shape.strokeBorder(LinearGradient(colors: [topic.bright.opacity(0.46), topic.bright.opacity(0.22)],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 1))
    }
}

/// A figure as the app words it ("7h 12m", "62 bpm"): its digits big and bold in the colour around it, its units small.
struct NoopOutlineFigure: View {
    let text: String
    var size: CGFloat = 28
    var unitColor: Color = NoopHTMLColor.inkSoft
    @ScaledMetric(relativeTo: .title3) private var scale: CGFloat = 1
    @Environment(\.noopKit) private var kit

    private func face(_ size: CGFloat, unit: Bool = false) -> Font {
        kit?.font(size, unit: unit, scale: scale) ?? NoopHTMLFont.sans(size, weight: unit ? .semibold : .bold)
    }

    var body: some View {
        let parts = NoopDotFigure.parts(text)
        Group {
            if parts.contains(where: { if case .dots = $0 { true } else { false } }) {
                digits(line(parts)).lineLimit(1).minimumScaleFactor(0.55)
                    // Only a narrow tile may shrink it, never a tight height.
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(verbatim: text).font(text == "—" ? face(size, unit: kit?.figures == .serif) : NoopHTMLFont.sans(NoopType.subhead, weight: .bold))
                    .lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.leading)
            }
        }
        .accessibilityLabel(Text(verbatim: text))
    }

    private var small: CGFloat {
        let part: CGFloat = switch kit?.figures { case .condensed: 0.68; case .rounded: 0.6; case .thin: 0.42; default: 0.5 }
        return max(NoopType.eyebrow, size * part)
    }
    private var unitInk: Color { kit?.figures == .condensed ? NoopHTMLColor.ink : unitColor }
    /// Equal widths would give the thin "1" a foot.
    private func digits(_ text: Text) -> Text { kit?.figures == .thin ? text : text.monospacedDigit() }

    private func line(_ parts: [NoopDotFigure.Part]) -> Text {
        parts.enumerated().reduce(Text(verbatim: "")) { line, part in
            switch part.element {
            case .dots(let run):
                // What a score is out of ("/ 21") is a unit, not a second figure.
                if part.offset > 0, parts[part.offset - 1] == .words("/") {
                    return line + Text(verbatim: " " + run).font(face(small, unit: true)).foregroundStyle(unitInk)
                }
                return line + Text(verbatim: (part.offset > 0 ? " " : "") + run).font(face(size))
            case .words(let run):
                // A serif sets the "h" of "7h" as large as its figure.
                if kit?.figures == .serif, run.count == 1, run != "/", run != "%", run != "×" { return line + Text(verbatim: run).font(face(size)) }
                // "7h" stands together, "62 bpm" apart.
                return line + Text(verbatim: (part.offset > 0 && (run.count > 1 || run == "/") ? " " : "") + run)
                    .font(face(small, unit: true)).foregroundStyle(unitInk)
            }
        }
    }
}

/// A flat bar filled to `fill`; a target or a usual range is the lighter stretch between two ticks.
struct NoopOutlineBar: View {
    var fill: Double
    var color: Color
    var aim: ClosedRange<Double>? = nil
    static let height: CGFloat = 14
    @Environment(\.noopKit) private var kit

    var body: some View {
        if let kit { NoopKitBar(recipe: kit, fill: fill, color: color, range: aim) } else { flat }
    }

    private var flat: some View {
        Canvas { context, size in
            let bar = CGRect(x: 0, y: (size.height - 7) / 2, width: size.width, height: 7)
            context.fill(Path(roundedRect: bar, cornerRadius: 2.5), with: .color(.white.opacity(0.12)))
            func x(_ part: Double) -> CGFloat { size.width * CGFloat(min(1, max(0, part))) }
            if let aim {
                context.fill(Path(CGRect(x: x(aim.lowerBound), y: bar.minY, width: x(aim.upperBound) - x(aim.lowerBound), height: bar.height)),
                             with: .color(color.opacity(0.34)))
            }
            if fill > 0 {
                context.fill(Path(roundedRect: CGRect(x: 0, y: bar.minY, width: max(4, x(fill)), height: bar.height), cornerRadius: 2.5),
                             with: .color(color))
            }
            if let aim {
                for edge in [aim.lowerBound, aim.upperBound] {
                    let tick = CGRect(x: min(size.width - 2, max(0, x(edge) - 1)), y: 0, width: 2, height: size.height)
                    // A dark seam on both sides keeps the tick apart from a bright bar under it.
                    context.fill(Path(tick.insetBy(dx: -1, dy: 0)), with: .color(Color(hex: 0x111314)))
                    context.fill(Path(roundedRect: tick, cornerRadius: 1), with: .color(.white.opacity(0.92)))
                }
            }
        }
        .frame(height: Self.height)
        .flipsForRightToLeftLayoutDirection(true)
        .accessibilityHidden(true)
    }
}

/// A square tile: what it is, its figure in the score's colour or else the topic's, a word under it and how far along
/// it is.
struct NoopOutlineTile<Accessory: View>: View {
    let label: String
    /// The figure as the app words it; "—" when there is none.
    let figure: String
    let topic: NoopGlowTopic
    var symbol: String? = nil
    var note: String? = nil
    var noteColor: Color = NoopHTMLColor.inkSoft
    var bar: NoopOutlineReach? = nil
    /// The colour of the score, where the figure is one.
    var score: Color? = nil
    @ViewBuilder var accessory: Accessory
    @Environment(\.noopKit) private var kit

    var body: some View {
        if let kit {
            NoopKitTile(recipe: kit, label: label, figure: figure, topic: topic, symbol: symbol, note: note, noteColor: noteColor, bar: bar, score: score) { accessory }
        } else {
            tile
        }
    }

    private var tile: some View {
        let color = score ?? topic.bright
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 12, weight: .bold)).foregroundStyle(topic.bright)
                        .accessibilityHidden(true)
                }
                Text(verbatim: label)
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.inkSoft)
                    .lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                accessory
            }
            Spacer(minLength: 0)
            NoopOutlineFigure(text: figure, unitColor: color.opacity(0.72))
                .foregroundStyle(figure == "—" ? NoopHTMLColor.faint : color)
            if let note {
                Text(verbatim: note)
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(noteColor)
                    .lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
            }
            if let bar { NoopOutlineBar(fill: bar.fill, color: color, aim: bar.aim) }
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, minHeight: NoopSlotPill.outlineHeight, maxHeight: .infinity, alignment: .leading)
        .background { NoopOutlineSurface(topic: topic) }
        .noopKitOpen()
        .contentShape(Rectangle())
    }
}

extension NoopOutlineTile where Accessory == EmptyView {
    init(label: String, figure: String, topic: NoopGlowTopic, symbol: String? = nil, note: String? = nil,
         noteColor: Color = NoopHTMLColor.inkSoft, bar: NoopOutlineReach? = nil) {
        self.init(label: label, figure: figure, topic: topic, symbol: symbol, note: note, noteColor: noteColor, bar: bar) { EmptyView() }
    }
}

/// How far along a tile's bar is, and the target or usual range on it.
struct NoopOutlineReach: Equatable {
    var fill: Double
    var aim: ClosedRange<Double>? = nil
    /// The aim is the wearer's usual range, and the numbers at the ends its low and high.
    var usual = false
    var ends: Ends? = nil

    /// The numbers at a bar's two ends, for a recipe that writes them beside it.
    struct Ends: Equatable {
        var low = "0"
        let high: String
    }
}

extension NoopOutlineReach {
    /// A reading on a line around its usual range, with the range as the two ticks. Nil without a range: then there is
    /// nothing to measure it against.
    init?(_ value: Double?, usual: ClosedRange<Double>?, format: ((Double) -> String)? = nil) {
        guard let value, let usual, usual.upperBound > usual.lowerBound else { return nil }
        let width = usual.upperBound - usual.lowerBound
        let from = min(usual.lowerBound - width * 0.8, value - width * 0.2), to = max(usual.upperBound + width * 0.8, value + width * 0.2)
        func part(_ v: Double) -> Double { (v - from) / (to - from) }
        self.init(fill: part(value), aim: part(usual.lowerBound)...part(usual.upperBound), usual: true,
                  ends: format.map { Ends(low: $0(usual.lowerBound), high: $0(usual.upperBound)) })
    }
}

/// A thick flat ring: dim where it starts and bright at its tip, a soft light in the score's colour behind the figure.
/// Strain's target is a striped arc with flat ends on the track, and stays visible once the ring has passed over it.
struct NoopOutlineRing: View {
    /// 0…1.
    let fill: Double
    /// Nil when not measured: the track alone.
    let color: Color?
    var target: ClosedRange<Double>? = nil
    /// The line's width as a part of the ring's.
    var line: CGFloat = 0.1

    static let aim = Color(hex: 0xF0923A)
    @Environment(\.noopKit) private var kit

    var body: some View {
        if let kit { NoopKitRing(recipe: kit, fill: fill, color: color, target: target, large: line < 0.1) } else { thick }
    }

    private var thick: some View {
        NoopSlotClock(continuous: false) { _, reveal in
            Canvas { context, size in draw(&context, size, reveal: reveal) }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, reveal: Double) {
        let side = min(size.width, size.height), width = side * line
        let c = CGPoint(x: size.width / 2, y: size.height / 2), r = (side - width) / 2
        func arc(_ from: Double, _ to: Double, _ radius: CGFloat) -> Path {
            var p = Path()
            p.addArc(center: c, radius: radius, startAngle: .radians(-.pi / 2 + from * 2 * .pi), endAngle: .radians(-.pi / 2 + to * 2 * .pi), clockwise: false)
            return p
        }
        if let color {
            let light = r - width / 2
            context.fill(Path(ellipseIn: CGRect(x: c.x - light, y: c.y - light, width: 2 * light, height: 2 * light)),
                         with: .radialGradient(Gradient(stops: [.init(color: color.opacity(0.30), location: 0), .init(color: color.opacity(0.16), location: 0.5),
                                                                .init(color: color.opacity(0), location: 0.96)]),
                                               center: c, startRadius: 0, endRadius: light))
        }
        context.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(Color(hex: 0x2B2E30)), lineWidth: width)
        let reached = min(1, max(0, fill)) * reveal
        if let target {
            context.stroke(arc(target.lowerBound, target.upperBound, r), with: .color(Color(hex: 0x5A3A1C)), lineWidth: width)
            stripes(&context, c, r, width, target, Self.aim)
        }
        guard let color, reached > 0.002 else { return }
        context.stroke(arc(0, reached, r), with: .color(Color(hex: 0x17191A)), style: StrokeStyle(lineWidth: width, lineCap: .round))
        context.stroke(arc(0, reached, r), with: noopArcShading(color.opacity(0.5), color, center: c, fill: reached, radius: r, lineWidth: width),
                       style: StrokeStyle(lineWidth: width, lineCap: .round))
        // Near a full round the shading wraps under the tip: its last stretch is drawn once more in its own colour.
        if reached > 0.9 {
            context.stroke(arc(reached - 0.04, reached, r), with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
        // The part of the target the ring has passed.
        if let target, reached > target.lowerBound {
            stripes(&context, c, r, width, target.lowerBound...min(target.upperBound, reached), .black.opacity(0.34))
        }
    }

    /// Short lines across the track, pointing at the middle.
    private func stripes(_ context: inout GraphicsContext, _ c: CGPoint, _ r: CGFloat, _ width: CGFloat, _ part: ClosedRange<Double>, _ color: Color) {
        let from = part.lowerBound * 2 * .pi - .pi / 2, length = (part.upperBound - part.lowerBound) * 2 * .pi
        let step = Double(max(4.5, width * 0.5) / r)
        let count = max(1, Int(length / step))
        var lines = Path()
        for i in 0..<count {
            let a = from + (Double(i) + 0.5) * length / Double(count)
            lines.move(to: CGPoint(x: c.x + cos(a) * (r - width / 2), y: c.y + sin(a) * (r - width / 2)))
            lines.addLine(to: CGPoint(x: c.x + cos(a) * (r + width / 2), y: c.y + sin(a) * (r + width / 2)))
        }
        context.stroke(lines, with: .color(color), lineWidth: CGFloat(length / Double(count)) * r * 0.52)
    }
}
