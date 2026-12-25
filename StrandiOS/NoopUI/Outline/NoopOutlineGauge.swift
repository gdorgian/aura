import SwiftUI

// MARK: - Outline's dials and lines, for the pages past the four score pages

extension View {
    /// A page's own top (a dial, a figure) on a card of its own in Outline. Every other theme leaves it as it stands.
    func noopOutlineTop() -> some View { modifier(NoopOutlineTop()) }
}

private struct NoopOutlineTop: ViewModifier {
    @Environment(\.noopOutline) private var outline
    @Environment(\.noopGlow) private var topic

    func body(content: Content) -> some View {
        content.padding(.vertical, outline ? NoopSpace.l : 0).padding(.horizontal, outline ? NoopSpace.m : 0)
            .background { if outline, let topic { NoopOutlineSurface(topic: topic) } }
    }
}

/// Flat arcs on a dark track, as `NoopOutlineRing` draws them, on a dial that is open at the bottom.
enum NoopOutlineDial {
    static let track = Color(hex: 0x2B2E30)
    static func track(_ kit: NoopThemeRecipe?) -> Color { kit.map { Color(hex: $0.ring.track) } ?? track }
    /// The dark seam that keeps two colours apart.
    static let seam = Color(hex: 0x17191A)

    /// Where a share of the dial stands, in degrees clockwise from twelve o'clock.
    static func degrees(_ x: Double, sweep: Double) -> Double { (min(1, max(0, x)) - 0.5) * sweep }

    static func point(_ c: CGPoint, _ r: CGFloat, _ x: Double, sweep: Double) -> CGPoint {
        let a = degrees(x, sweep: sweep) * .pi / 180
        return CGPoint(x: c.x + r * sin(a), y: c.y - r * cos(a))
    }

    static func arc(_ c: CGPoint, _ r: CGFloat, _ from: Double, _ to: Double, sweep: Double) -> Path {
        var p = Path()
        p.addArc(center: c, radius: r, startAngle: .degrees(degrees(from, sweep: sweep) - 90), endAngle: .degrees(degrees(to, sweep: sweep) - 90), clockwise: false)
        return p
    }

    static func track(_ context: GraphicsContext, _ c: CGPoint, _ r: CGFloat, width: CGFloat, sweep: Double, kit: NoopThemeRecipe? = nil) {
        if kit?.dotted == true { return dots(context, c, r, sweep: sweep, to: 1) { _ in (NoopKitDots.unlit, 1) } }
        context.stroke(arc(c, r, 0, 1, sweep: sweep), with: .color(track(kit)), style: StrokeStyle(lineWidth: width, lineCap: .round))
    }

    /// Dim where it starts, bright at its tip. A recipe's is one colour.
    static func fill(_ context: GraphicsContext, _ c: CGPoint, _ r: CGFloat, width: CGFloat, sweep: Double, to: Double, _ color: Color, kit: NoopThemeRecipe? = nil) {
        guard to > 0.002 else { return }
        if kit?.dotted == true { return dots(context, c, r, sweep: sweep, to: to) { (color, 0.45 + 0.55 * $0 / to) } }
        if kit != nil {
            context.stroke(arc(c, r, 0, to, sweep: sweep), with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
            return
        }
        // The gradient turns back to dim across the opening at the bottom, so neither cap takes the other's colour.
        let tip = min(1, to) * sweep / 360, back = (tip + 1) / 2
        let shade = Gradient(stops: [.init(color: color.opacity(0.5), location: 0), .init(color: color, location: tip),
                                     .init(color: color, location: back), .init(color: color.opacity(0.5), location: back)])
        let line = arc(c, r, 0, to, sweep: sweep), style = StrokeStyle(lineWidth: width, lineCap: .round)
        context.stroke(line, with: .color(seam), style: style)
        context.stroke(line, with: .conicGradient(shade, center: c, angle: .degrees(degrees(0, sweep: sweep) - 90)), style: style)
    }

    /// Four rows of dots along the dial, up to `to`.
    private static func dots(_ context: GraphicsContext, _ c: CGPoint, _ r: CGFloat, sweep: Double, to: Double, _ look: (Double) -> (Color, Double)) {
        let count = max(1, Int(Double(r) * sweep * .pi / 180 / Double(NoopKitDots.pitch)))
        var dots = NoopKitDots()
        for i in 0..<count {
            let at = (Double(i) + 0.5) / Double(count)
            guard at <= to else { break }
            let (color, light) = look(at)
            for row in 0..<4 {
                let p = point(c, r + (CGFloat(row) - 1.5) * NoopKitDots.pitch, at, sweep: sweep)
                dots.add(p.x - NoopKitDots.dot / 2, p.y - NoopKitDots.dot / 2, NoopKitDots.dot, color, light)
            }
        }
        dots.fill(context)
    }

    /// The soft light behind the figure.
    static func light(_ context: GraphicsContext, _ c: CGPoint, _ r: CGFloat, _ color: Color) {
        context.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)),
                     with: .radialGradient(Gradient(stops: [.init(color: color.opacity(0.26), location: 0), .init(color: color.opacity(0.14), location: 0.5),
                                                            .init(color: color.opacity(0), location: 0.96)]), center: c, startRadius: 0, endRadius: r))
    }
}

/// A flat line around a mark in the middle (your own age, real time): the stretch from the mark to the value is
/// coloured, and the value is a dot. For a figure that is not a share of anything.
struct NoopOutlineScale: View {
    /// 0…1, with the mark at a half; nil when there is no value yet.
    let value: Double?
    let color: Color
    @Environment(\.noopKit) private var kit

    var body: some View {
        let edge = Color(hex: kit?.card.fill ?? 0x111314)
        Canvas { context, size in
            let bar = CGRect(x: 0, y: (size.height - 7) / 2, width: size.width, height: 7), middle = size.width / 2
            context.fill(Path(roundedRect: bar, cornerRadius: 2.5), with: .color(kit.map { Color(hex: $0.ring.track) } ?? .white.opacity(0.12)))
            let at = value.map { 8 + (size.width - 16) * CGFloat(min(1, max(0, $0))) }
            if let at {
                context.fill(Path(CGRect(x: min(at, middle), y: bar.minY, width: abs(at - middle), height: bar.height)), with: .color(color.opacity(0.55)))
            }
            context.fill(Path(CGRect(x: middle - 2, y: 1, width: 4, height: size.height - 2)), with: .color(edge))
            context.fill(Path(roundedRect: CGRect(x: middle - 1, y: 1, width: 2, height: size.height - 2), cornerRadius: 1), with: .color(.white.opacity(0.92)))
            if let at {
                context.fill(Path(ellipseIn: CGRect(x: at - 8, y: size.height / 2 - 8, width: 16, height: 16)), with: .color(edge))
                context.fill(Path(ellipseIn: CGRect(x: at - 6, y: size.height / 2 - 6, width: 12, height: 12)), with: .color(color))
            }
        }
        .frame(height: 18)
        .flipsForRightToLeftLayoutDirection(true)
        .accessibilityHidden(true)
    }
}

/// The head of a measure's own page: the figure big in the topic's colour, what it covers, and how it stands as a mark
/// beside its words.
struct NoopOutlineMeasure: View {
    let value: String
    var unit: String? = nil
    let caption: String
    var comparison: String? = nil
    var status: (text: String, color: Color)? = nil
    var trailing: String? = nil
    let topic: NoopGlowTopic
    @Environment(\.noopKit) private var kit
    /// A finger on the chart may drop a line: the head keeps its height, so the chart stays where it is.
    @ScaledMetric(relativeTo: .footnote) private var height: CGFloat = 122

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            NoopOutlineFigure(text: [value.noopLocalized, unit?.noopLocalized].compactMap { $0 }.joined(separator: " "), size: 44)
                .foregroundStyle(kit?.figure(topic) ?? topic.bright)
            Text(caption.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.inkSoft)
            if let comparison {
                Text(comparison.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
            if let status {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Circle().fill(status.color).frame(width: 8, height: 8)
                    Text(verbatim: [status.text.noopLocalized, trailing?.noopLocalized].compactMap { $0 }.joined(separator: " · "))
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                }
                .padding(.top, NoopSpace.xxs)
            } else if let trailing {
                Text(trailing.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
        .padding(NoopSpace.l)
        .background { NoopOutlineSurface(topic: topic) }
        .noopKitOpen()
        .accessibilityElement(children: .combine)
        .noopAnimation(NoopMotion.fadeShort, value: value)
    }
}
