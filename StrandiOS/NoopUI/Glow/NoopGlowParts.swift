import SwiftUI

// MARK: - Glow's charts and tiles
//
// Thick round bars with a dashed line across them, dotted progress lines, and tiles with one figure in dots. Lime is
// today or now and nothing else: a last reading from an earlier day stays the colour of the others. A value that was
// not measured is a small grey dot or a grey dash.

enum NoopGlowColor {
    /// Now, or today. Never "good".
    static let now = NoopHTMLColor.volt
    /// A bar or a tick that holds a reading, and one that does not.
    static let bar = Color.white.opacity(0.62)
    static let unlit = Color.white.opacity(0.17)
}

struct NoopGlowBar: Identifiable {
    let id: Int
    /// Nil when that day was not measured.
    let value: Double?
    var label = ""
    /// The figure over the bar.
    var figure = ""
    var isNow = false
    /// Brighter than the rest: the best night, or the one the page is on.
    var lifted = false
    /// What VoiceOver reads for a bar that can be tapped.
    var spoken = ""
    /// Its own colour, where the value is a score.
    var tint: Color? = nil
    /// Its own colour as a column of dots, which fades by itself.
    var dots: Color? = nil
}

/// Bars side by side, as high as their values from `floor` up to the highest.
struct NoopGlowBars: View {
    let bars: [NoopGlowBar]
    var height: CGFloat = 96
    /// A dashed line across the bars, at this value.
    var line: Double? = nil
    var floor: Double = 0
    var color: Color = NoopGlowColor.bar
    var maxBar: CGFloat = 26
    /// The bar that is now.
    var now: Color = NoopGlowColor.now
    var spacing: CGFloat = NoopSpace.xs
    /// Makes the bars buttons.
    var pick: ((Int) -> Void)? = nil
    @Environment(\.noopOutline) private var outline
    @Environment(\.noopKit) private var kit
    @Environment(\.noopNeon) private var neon

    private var top: Double { max(bars.compactMap(\.value).max() ?? 0, line ?? 0, floor + 0.0001) }
    private func part(_ value: Double) -> CGFloat { CGFloat(min(1, max(0, (value - floor) / (top - floor)))) }
    private var figures: Bool { bars.contains { !$0.figure.isEmpty } }
    private var labels: Bool { bars.contains { !$0.label.isEmpty } }

    var body: some View {
        VStack(spacing: 6) {
            // Above all bars, where the dashed line never runs through them.
            if figures {
                HStack(spacing: spacing) {
                    ForEach(bars) { bar in caption(bar.figure.isEmpty ? " " : bar.figure, bar).frame(maxWidth: .infinity) }
                }
            }
            HStack(alignment: .bottom, spacing: spacing) {
                if kit?.dotted == true {
                    // Today is said by its label. A score keeps its own colour on every day.
                    NoopKitDotBars(bars: bars.map { NoopKitDotBar(part: $0.value.map { Double(part($0)) }, color: $0.dots ?? now) }, height: height,
                                   line: line.flatMap { $0 > floor ? Double(part($0)) : nil })
                } else {
                    ForEach(bars) { bar in mark(bar).frame(maxWidth: .infinity) }
                }
            }
            .frame(height: height, alignment: .bottom)
            .overlay(alignment: .bottom) {
                if let line, line > floor, kit?.dotted != true {
                    Line().stroke(Color.white.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                        .frame(height: 1)
                        .offset(y: -height * part(line))
                }
            }
            if labels {
                HStack(spacing: spacing) {
                    ForEach(bars) { bar in caption(bar.label, bar).frame(maxWidth: .infinity) }
                }
            }
        }
        .accessibilityHidden(pick != nil)
        .overlay {
            if let pick {
                HStack(spacing: 0) {
                    ForEach(bars) { bar in
                        Button { pick(bar.id) } label: {
                            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(bar.value == nil)
                        .accessibilityLabel(Text(verbatim: bar.spoken))
                        .accessibilityAddTraits(bar.lifted ? .isSelected : [])
                    }
                }
            }
        }
    }

    @ViewBuilder private func mark(_ bar: NoopGlowBar) -> some View {
        if let value = bar.value {
            RoundedRectangle(cornerRadius: outline ? kit.map { CGFloat($0.ring.bar) } ?? 3 : min(9, maxBar / 3), style: .continuous)
                .fill(bar.tint ?? (neon != nil ? .white.opacity(bar.isNow || bar.lifted ? 1 : 0.45) : bar.isNow ? now : bar.lifted ? .white : color))
                .frame(maxWidth: maxBar)
                .frame(height: max(5, height * part(value)))
        } else {
            Circle().fill(NoopGlowColor.unlit).frame(width: 5, height: 5)
        }
    }

    private func caption(_ text: String, _ bar: NoopGlowBar) -> some View {
        Text(verbatim: text)
            .noopCardFont(.sans(NoopType.eyebrow, weight: bar.lifted || bar.isNow ? .semibold : .medium))
            .monospacedDigit()
            .foregroundStyle(bar.lifted || bar.isNow ? NoopHTMLColor.ink : NoopHTMLColor.inkSoft)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: rect.minX, y: rect.midY)); p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            return p
        }
    }
}

/// A row of dots lit from the left up to `fill`, with a white mark at the aim.
struct NoopGlowDotLine: View {
    var fill: Double
    var color: Color
    var aim: ClosedRange<Double>? = nil
    static let height: CGFloat = 10

    var body: some View {
        Canvas { context, size in
            let step: CGFloat = 7, dot: CGFloat = 4
            let count = max(2, Int(size.width / step))
            let gap = (size.width - dot) / CGFloat(count - 1)
            for i in 0..<count {
                let at = Double(i) / Double(count - 1)
                let lit = fill > 0 && at <= fill
                let inAim = aim?.contains(at) ?? false
                let rect = CGRect(x: CGFloat(i) * gap, y: (size.height - dot) / 2, width: dot, height: dot)
                context.fill(Path(ellipseIn: rect), with: .color(lit ? color : inAim ? .white.opacity(0.6) : NoopGlowColor.unlit))
            }
            if let aim {
                let x = CGFloat((aim.lowerBound + aim.upperBound) / 2) * (size.width - 2)
                context.fill(Path(roundedRect: CGRect(x: x, y: 0, width: 2, height: size.height), cornerRadius: 1), with: .color(.white))
            }
        }
        .frame(height: Self.height)
        .flipsForRightToLeftLayoutDirection(true)
        .accessibilityHidden(true)
    }
}

/// A small tile: what it is, and its figure in dots.
struct NoopGlowTile<Accessory: View>: View {
    let label: String
    /// The figure as the app words it; "—" when there is none.
    let figure: String
    let topic: NoopGlowTopic
    var symbol: String? = nil
    /// A line under the figure.
    var note: String? = nil
    @ViewBuilder var accessory: Accessory

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            HStack(spacing: 6) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(topic.bright)
                        .accessibilityHidden(true)
                }
                Text(verbatim: label)
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                    .foregroundStyle(NoopHTMLColor.inkSoft)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
            HStack(alignment: .lastTextBaseline, spacing: NoopSpace.xs) {
                NoopDotFigure(text: figure, pitch: 3.6)
                    .foregroundStyle(figure == "—" ? NoopHTMLColor.faint : NoopHTMLColor.ink)
                Spacer(minLength: 0)
                accessory
            }
            if let note {
                Text(verbatim: note)
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                    .lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
            }
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, minHeight: NoopSlotPill.glowHeight, maxHeight: .infinity, alignment: .leading)
        .background { NoopGlowSurface(topic: topic) }
        .contentShape(Rectangle())
    }
}

extension NoopGlowTile where Accessory == EmptyView {
    init(label: String, figure: String, topic: NoopGlowTopic, symbol: String? = nil, note: String? = nil) {
        self.init(label: label, figure: figure, topic: topic, symbol: symbol, note: note) { EmptyView() }
    }
}

/// The night against the week it ends: last night's sleep in dots, and a bar per night with the best one lifted.
struct NoopGlowNightCard: View {
    let title: String
    let window: String
    let figure: String
    let need: String?
    let bars: [NoopGlowBar]
    let needMin: Double
    /// "Best night: Sat"; nil until two nights are on record.
    let best: String?
    @Environment(\.noopOutline) private var outline
    @Environment(\.noopKit) private var kit

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                Text(verbatim: title)
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Spacer(minLength: NoopSpace.xs)
                Text(verbatim: window)
                    .font(NoopHTMLFont.sans(NoopType.caption)).monospacedDigit().foregroundStyle(NoopHTMLColor.inkSoft)
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            VStack(alignment: .leading, spacing: NoopSpace.xs) {
                NoopDotFigure(text: figure, pitch: 5, unit: NoopType.footnote).foregroundStyle(outline ? kit?.figure(.night) ?? NoopGlowTopic.night.bright : NoopHTMLColor.ink)
                if let need {
                    Text(verbatim: need).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                }
            }
            NoopGlowBars(bars: bars, line: needMin > 0 ? needMin : nil, color: NoopGlowTopic.night.bright(kit).opacity(outline ? 0.42 : 0.72),
                         now: outline ? NoopGlowTopic.night.bright(kit) : NoopGlowColor.now)
            if let best {
                Text(verbatim: best).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { NoopGlowSurface(topic: .night, strong: true) }
        .contentShape(Rectangle())
    }
}

/// One stage through the night as a dotted line, thick where the night was in it.
struct NoopGlowStageLine: View {
    /// The stage's runs, as fractions of the night.
    let runs: [ClosedRange<Double>]
    let color: Color

    var body: some View {
        Canvas { context, size in
            let step: CGFloat = 6
            let count = max(2, Int(size.width / step))
            var thin = Path(), thick = Path()
            for i in 0..<count {
                let from = Double(i) / Double(count), to = Double(i + 1) / Double(count)
                let x = (CGFloat(i) + 0.5) * size.width / CGFloat(count)
                // A dot stands for a few minutes: it is lit when the stage held at any moment of them.
                let held = runs.contains { $0.lowerBound < to && $0.upperBound > from }
                let r: CGFloat = held ? 2.6 : 1
                let dot = CGRect(x: x - r, y: size.height / 2 - r, width: 2 * r, height: 2 * r)
                if held { thick.addEllipse(in: dot) } else { thin.addEllipse(in: dot) }
            }
            context.fill(thin, with: .color(.white.opacity(0.28)))
            context.fill(thick, with: .color(color))
        }
        .accessibilityHidden(true)
    }
}
