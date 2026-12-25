import SwiftUI

// MARK: - Glow's headers on the other pages
//
// Food, Fasting, Energy, Stress and Breathe share one dial: a ring of ticks lit to the page's figure, the figure in dots
// inside it, and what it says in words. Heart has a ruler, as Strain does.

struct NoopGlowPageDial: View {
    let topic: NoopGlowTopic
    /// "—" when there is none.
    let figure: String
    let caption: String
    var line = ""
    /// 0…1; nil lights nothing.
    let fill: Double?
    var over = 0.0
    var color: Color? = nil
    /// Where it stands: lime while that is now.
    var mark: Color? = nil
    /// The two ends of an open dial.
    var ends: (String, String)? = nil
    /// Figures under the dial.
    var parts: [(title: String, figure: String)] = []
    /// A sentence at the foot of the card.
    var note: String? = nil
    /// False inside a card that is already lit.
    var card = true
    /// What VoiceOver says for all of it, where the page has words of its own.
    var spoken: String? = nil
    static let side: CGFloat = 236

    var body: some View {
        VStack(spacing: NoopSpace.l) {
            dial
            if !parts.isEmpty {
                HStack(alignment: .top, spacing: NoopSpace.xs) {
                    ForEach(parts, id: \.title) { part in
                        VStack(spacing: NoopSpace.xs) {
                            Text(verbatim: part.title).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft)
                                .lineLimit(1).minimumScaleFactor(0.7)
                            NoopDotFigure(text: part.figure, pitch: 2.7, unit: NoopType.eyebrow).foregroundStyle(NoopHTMLColor.ink)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            if let note {
                Text(verbatim: note).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, card ? NoopSpace.m : 0)
        .padding(.vertical, card ? 22 : 0)
        .frame(maxWidth: .infinity)
        .background { if card { NoopGlowSurface(topic: topic, strong: true) } }
        .environment(\.noopOutline, false).environment(\.noopNeon, nil)
    }

    private var dial: some View {
        ZStack {
            NoopGlowTicks(fill: fill ?? 0, color: color ?? topic.bright, over: over, mark: fill == nil ? nil : mark, open: ends != nil)
            VStack(spacing: NoopSpace.s) {
                Text(verbatim: caption).font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium))
                    .lineLimit(2).minimumScaleFactor(0.7).frame(maxWidth: 130)
                NoopDotFigure(text: figure, pitch: 6.4, unit: NoopType.footnote)
                    .foregroundStyle(figure == "—" ? NoopHTMLColor.copy : NoopHTMLColor.ink)
                    .frame(maxWidth: 166)
                Text(verbatim: line.isEmpty ? " " : line).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).monospacedDigit()
                    .lineLimit(2).minimumScaleFactor(0.7).frame(maxWidth: 140)
            }
            .foregroundStyle(NoopHTMLColor.inkSoft).multilineTextAlignment(.center)
            if let ends {
                HStack {
                    Text(verbatim: ends.0)
                    Spacer()
                    Text(verbatim: ends.1)
                }
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).monospacedDigit()
                .foregroundStyle(NoopHTMLColor.inkSoft)
                .frame(width: Self.side * 0.56).frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        // The dial keeps its size, so its words stop growing before they reach the ticks.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(width: Self.side, height: Self.side)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spoken ?? caption))
        .accessibilityValue(Text(verbatim: spoken == nil ? [figure, line].filter { !$0.isEmpty }.joined(separator: ", ") : ""))
    }
}

/// One of the figures under Nutrition's dial: grams in dots over a dotted line in the nutrient's colour.
struct NoopGlowMacro: View {
    let figure: String
    let name: String
    let line: String
    let fill: Double
    let color: Color

    var body: some View {
        VStack(spacing: NoopSpace.xs) {
            Text(verbatim: name).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
            NoopDotFigure(text: figure, pitch: 3.2).foregroundStyle(NoopHTMLColor.ink)
            NoopGlowDotLine(fill: fill, color: color)
            Text(verbatim: line).font(NoopHTMLFont.sans(NoopType.caption)).monospacedDigit().lineLimit(2).minimumScaleFactor(0.7)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(NoopHTMLColor.inkSoft)
        .padding(.horizontal, NoopSpace.xs)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// Heart's header: beats a minute over a ruler of the pulse, with a lime mark while it is live.
struct NoopGlowHeartHero: View {
    let bpm: Int?
    let caption: String
    let live: Bool

    var body: some View {
        VStack(spacing: NoopSpace.l) {
            VStack(spacing: NoopSpace.s) {
                NoopDotText(text: bpm.map { "\($0)" } ?? "—", pitch: 8).foregroundStyle(bpm == nil ? NoopHTMLColor.copy : NoopHTMLColor.ink)
                Text(verbatim: caption).font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft)
                    .multilineTextAlignment(.center)
            }
            VStack(spacing: NoopSpace.xs) {
                NoopGlowRuler(value: bpm.map { Double($0 - 40) / 160 }, color: NoopGlowTopic.heart.bright, whole: 15,
                              mark: live ? NoopGlowColor.now : .white)
                NoopGlowRulerEnds(start: "40", middle: "120", end: "200")
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .background { NoopGlowSurface(topic: .heart, strong: true) }
        .environment(\.noopOutline, false).environment(\.noopNeon, nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Heart rate"))
        .accessibilityValue(Text(verbatim: "\(bpm.map { "\($0)" } ?? "—") \(caption)"))
    }
}

/// The figure at the head of a Fitness detail page, with what it covers and what it is set against.
struct NoopGlowFigureHero: View {
    let value: String
    let unit: String?
    let caption: String
    let comparison: String?
    let status: (text: String, color: Color)?
    let trailing: String?
    @Environment(\.noopGlow) private var topic

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            HStack(alignment: .top, spacing: NoopSpace.s) {
                if value == "—" || value.contains(where: \.isNumber) {
                    NoopDotFigure(text: [value.noopLocalized, unit?.noopLocalized].compactMap { $0 }.joined(separator: " "), pitch: 6, unit: NoopType.footnote)
                        .foregroundStyle(value == "—" ? NoopHTMLColor.copy : NoopHTMLColor.ink)
                } else {
                    Text(value.noopLocalized).font(NoopHTMLFont.outfit(NoopType.title3)).foregroundStyle(NoopHTMLColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if let status {
                HStack(spacing: NoopSpace.xxs) {
                    Circle().fill(status.color).frame(width: 8, height: 8)
                    Text(status.text.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                }
            }
            Text(caption.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote))
            if let comparison { Text(comparison.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)) }
            if let trailing { Text(trailing.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)) }
        }
        .foregroundStyle(NoopHTMLColor.inkSoft)
        .fixedSize(horizontal: false, vertical: true)
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { NoopGlowSurface(topic: topic ?? .neutral, strong: true) }
        .accessibilityElement(children: .combine)
    }
}

/// A training load on the open ring: how full it is in its state's colour, the best band standing out in white.
struct NoopGlowLoadRing: View {
    let figure: String
    let fill: Double
    let band: ClosedRange<Double>?
    let color: Color

    var body: some View {
        ZStack {
            Canvas { context, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2), outer = min(size.width, size.height) / 2 - 2, count = 41
                for i in 0..<count {
                    let at = Double(i) / Double(count - 1), a = (135 + 270 * at) * .pi / 180
                    let best = band?.contains(at) ?? false, lit = fill > 0 && at <= fill
                    let inner = outer - (best ? 13 : 8)
                    var p = Path()
                    p.move(to: CGPoint(x: c.x + cos(a) * outer, y: c.y + sin(a) * outer))
                    p.addLine(to: CGPoint(x: c.x + cos(a) * inner, y: c.y + sin(a) * inner))
                    context.stroke(p, with: .color(lit ? color : best ? .white.opacity(0.75) : NoopGlowColor.unlit),
                                   style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                }
            }
            NoopDotFigure(text: figure, pitch: 3.6).foregroundStyle(figure == "—" ? NoopHTMLColor.copy : NoopHTMLColor.ink)
                .frame(maxWidth: 74).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
    }
}
