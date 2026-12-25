import SwiftUI

// MARK: - Glow on the app's other pages
//
// Trends, Vitals, Heart, Fitness, Nutrition, Energy, Stress and Breathe keep their cards and their order in every theme.
// In Glow a page gets its topic's light behind its title, its title in dots, and the drawings here in place of some of
// its own (`noopInGlow`). A drawing that is a page's header draws in once; all others are drawn once.

extension EnvironmentValues {
    /// The cards here are Glow's: lit by a topic, and not Outline's or Neon's.
    var noopGlows: Bool { noopGlow != nil && !noopOutline && noopNeon == nil }
}

extension View {
    /// Glow's own drawing in this view's place, on a card that Glow lights.
    func noopInGlow<Drawing: View>(@ViewBuilder _ drawing: @escaping () -> Drawing) -> some View {
        modifier(NoopInGlow(drawing: drawing))
    }

    /// A figure as the app words it, in dots on a card that Glow lights.
    func noopGlowFigure(_ text: String, pitch: CGFloat = 3.6, unit: CGFloat = NoopType.caption, color: Color = NoopHTMLColor.ink) -> some View {
        noopInGlow { NoopDotFigure(text: text, pitch: pitch, unit: unit).foregroundStyle(text == "—" ? NoopHTMLColor.copy : color) }
    }

    /// The page itself: its title knows the theme, and in Glow its topic's light stands behind the top. A sheet has a
    /// ground of its own.
    func noopGlowPage(_ theme: NoopHeroFamily, _ topic: NoopGlowTopic) -> some View { modifier(NoopGlowPage(theme: theme, topic: topic)) }
}

private struct NoopInGlow<Drawing: View>: ViewModifier {
    @ViewBuilder let drawing: () -> Drawing
    @Environment(\.noopGlows) private var glows
    func body(content: Content) -> some View {
        if glows { drawing() } else { content }
    }
}

private struct NoopGlowPage: ViewModifier {
    let theme: NoopHeroFamily
    let topic: NoopGlowTopic
    @Environment(\.noopInSheet) private var inSheet
    func body(content: Content) -> some View {
        content.transformEnvironment(\.noopPageFamily) { if theme == .glow { $0 = .glow } }
            .background(alignment: .top) {
                if theme == .glow, !inSheet {
                    NoopGlowBackdrop(topic: topic).noopPageWideBackdrop().offset(y: -140).allowsHitTesting(false)
                }
            }
    }
}

/// A page all of whose cards are about one thing: the light behind its title takes their topic.
struct NoopGlowCardPage: ViewModifier {
    @Environment(\.noopGlow) private var topic
    @Environment(\.noopGlows) private var glows
    func body(content: Content) -> some View {
        content.noopGlowPage(glows ? .glow : .noop, topic ?? .neutral)
    }
}

/// A page's name beside its back button, or at the head of a tab.
struct NoopGlowPageTitle: View {
    let text: String

    var body: some View {
        NoopDotTitle(text: text, pitch: 2.6).foregroundStyle(NoopHTMLColor.ink).accessibilityAddTraits(.isHeader)
    }
}

// MARK: Drawings

/// A ring of ticks lit up to `fill`. `open` is the 270 degree dial from low left to low right that the app's timed pages
/// use. The mark is where it stands: lime while that is now.
struct NoopGlowTicks: View {
    var fill: Double
    var color: Color
    /// A second lap over the first, past a goal, in white.
    var over = 0.0
    var mark: Color? = nil
    var open = false
    var ticks = 72
    /// From the frame's edge to the ticks, for words that stand outside them.
    var inset: CGFloat = 2

    var body: some View {
        NoopSlotClock(continuous: false) { _, reveal in
            Canvas { context, size in draw(&context, size, reveal: reveal) }
        }
        .accessibilityHidden(true)
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, reveal: Double) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2), outer = min(size.width, size.height) / 2 - inset
        func angle(_ at: Double) -> Double { ((open ? -135 + 270 * at : 360 * at) - 90) * .pi / 180 }
        func tick(_ at: Double, _ from: CGFloat, _ to: CGFloat, _ width: CGFloat, _ color: Color) {
            let a = angle(at)
            var p = Path()
            p.move(to: CGPoint(x: c.x + cos(a) * from, y: c.y + sin(a) * from))
            p.addLine(to: CGPoint(x: c.x + cos(a) * to, y: c.y + sin(a) * to))
            context.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
        let part = min(1, max(0, fill)) * reveal, lap = min(1, max(0, over)) * reveal
        for i in 0..<ticks {
            let at = Double(i) / Double(open ? ticks - 1 : ticks)
            let lit = part > 0 && at <= part
            tick(at, outer, outer - 15, 3, lap > 0 && at <= lap ? .white : lit ? color : NoopGlowColor.unlit)
        }
        if let mark { tick(part, outer + 2, outer - 20, 4, mark) }
    }
}

/// A ruler of ticks, lit from `from` up to `value`; both are parts of its length. The aim stands taller.
struct NoopGlowRuler: View {
    /// Nil when there is no reading: an unlit ruler.
    var value: Double?
    var from = 0.0
    var color: Color
    var aim: ClosedRange<Double>? = nil
    /// Every so many ticks one stands taller.
    var whole: Int? = nil
    var ticks = 61
    /// The mark at the value.
    var mark: Color = .white
    var height: CGFloat = 58
    /// Only a page's header draws in.
    var drawsIn = true

    var body: some View {
        Group {
            if drawsIn {
                NoopSlotClock(continuous: false) { _, reveal in Canvas { context, size in draw(&context, size, reveal: reveal) } }
            } else {
                Canvas { context, size in draw(&context, size, reveal: 1) }
            }
        }
        .frame(height: height)
        .flipsForRightToLeftLayoutDirection(true)
        .accessibilityHidden(true)
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, reveal: Double) {
        let inset: CGFloat = 3, middle = size.height / 2, scale = size.height / 58
        func x(_ part: Double) -> CGFloat { inset + CGFloat(part) * (size.width - 2 * inset) }
        let reached = value.map { from + (min(1, max(0, $0)) - from) * reveal }
        for i in 0..<ticks {
            let at = Double(i) / Double(ticks - 1)
            let inAim = aim?.contains(at) ?? false, tall = whole.map { i % $0 == 0 } ?? false
            let half: CGFloat = (inAim || tall ? 15 : 9) * scale
            let lit = reached.map { $0 != from && at >= min(from, $0) && at <= max(from, $0) } ?? false
            var p = Path()
            p.move(to: CGPoint(x: x(at), y: middle - half)); p.addLine(to: CGPoint(x: x(at), y: middle + half))
            context.stroke(p, with: .color(lit ? color : inAim ? .white.opacity(0.75) : tall ? .white.opacity(0.42) : NoopGlowColor.unlit),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
        if let reached {
            context.fill(Path(roundedRect: CGRect(x: x(reached) - 2, y: 2, width: 4, height: size.height - 4), cornerRadius: 2), with: .color(mark))
        }
    }
}

/// The small words at the ends of a ruler, and one in its middle.
struct NoopGlowRulerEnds: View {
    let start: String
    var middle: String? = nil
    let end: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(verbatim: start)
            Spacer(minLength: NoopSpace.xs)
            if let middle {
                Text(verbatim: middle)
                Spacer(minLength: NoopSpace.xs)
            }
            Text(verbatim: end)
        }
        .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).monospacedDigit()
        .foregroundStyle(NoopHTMLColor.inkSoft)
        .lineLimit(1).minimumScaleFactor(0.7)
        .accessibilityHidden(true)
    }
}

/// A line of values, straight from reading to reading, ending in a white dot. The one before it stays grey behind.
struct NoopGlowLine: View {
    let values: [Double]
    var before: [Double] = []
    /// Nil takes the card's own topic.
    var color: Color? = nil
    /// Totals start at nothing; levels at their lowest.
    var floor: Double? = nil
    @Environment(\.noopGlow) private var topic

    var body: some View {
        let color = color ?? (topic ?? .neutral).bright
        Canvas { context, size in
            let all = values + before
            guard values.count > 1, let hi = all.max() else { return }
            let lo = floor ?? all.min() ?? 0, span = max(hi - lo, 0.0001), inset: CGFloat = 4
            func path(_ line: [Double]) -> Path {
                Path { p in
                    for (i, v) in line.enumerated() {
                        let at = CGPoint(x: inset + (size.width - 2 * inset) * CGFloat(i) / CGFloat(max(1, line.count - 1)),
                                         y: inset + (size.height - 2 * inset) * CGFloat(1 - (v - lo) / span))
                        if i == 0 { p.move(to: at) } else { p.addLine(to: at) }
                    }
                }
            }
            if before.count > 1 {
                context.stroke(path(before), with: .color(.white.opacity(0.4)), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.1, 5]))
            }
            context.stroke(path(values), with: .color(color), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            let y = inset + (size.height - 2 * inset) * CGFloat(1 - ((values.last ?? lo) - lo) / span)
            context.fill(Path(ellipseIn: CGRect(x: size.width - inset - 4, y: y - 4, width: 8, height: 8)), with: .color(.white))
        }
        .accessibilityHidden(true)
    }
}
