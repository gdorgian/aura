import StrandAnalytics
import SwiftUI

// MARK: - Outline on Energy, Stress and Breathe

/// The Energy sheet's top: the level as a ring, out of 100.
struct NoopOutlineEnergyRing: View {
    /// Nil before the night is read.
    let day: EnergyLevel.Day?
    @Environment(\.noopKit) private var kit

    var body: some View {
        let color = day.map { NoopEnergyLevel.color($0.now) }
        if let kit, kit.ring.glass { glass(kit, color) } else { dial(color) }
    }

    /// Only the figure stands on the liquid; the small words are under the glass.
    private func glass(_ kit: NoopThemeRecipe, _ color: Color?) -> some View {
        VStack(spacing: NoopSpace.s) {
            NoopKitVessel(recipe: kit, fill: (day?.now ?? 0) / 100, color: color)
                .overlay { NoopOutlineFigure(text: day.map { NoopEnergyLevel.shown($0.now) } ?? "—", size: 62).noopKitOnGlass(kit).padding(.horizontal, NoopSpace.l) }
                .frame(width: 190, height: 190)
            HStack(spacing: NoopSpace.xs) {
                Text("of 100").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.inkSoft)
                if let at = day?.asOf {
                    Text("as of \(NoopEnergyLevel.clock(at))").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                }
            }
        }
        .padding(.vertical, NoopSpace.s)
        .frame(maxWidth: .infinity)
    }

    private func dial(_ color: Color?) -> some View {
        ZStack {
            NoopOutlineRing(fill: (day?.now ?? 0) / 100, color: color, line: 0.095)
            VStack(spacing: 2) {
                Text(verbatim: day.map { NoopEnergyLevel.shown($0.now) } ?? "—").font(kit?.font(62) ?? NoopHTMLFont.sans(62, weight: .bold)).monospacedDigit()
                    .foregroundStyle(color ?? NoopHTMLColor.faint).lineLimit(1).minimumScaleFactor(0.6)
                Text("of 100").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.inkSoft)
                if let at = day?.asOf {
                    Text("as of \(NoopEnergyLevel.clock(at))").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth: 150)
        }
        .frame(width: 232, height: 232)
        // Larger words would run into the dial.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(maxWidth: .infinity)
        .padding(.bottom, NoopSpace.s)
    }

    /// The day's line in the colour of its level at every height, as on Today's Energy card.
    static let levels = LinearGradient(stops: [.init(color: NoopEnergyLevel.color(0), location: 0.28), .init(color: NoopEnergyLevel.color(50), location: 0.38),
                                               .init(color: NoopEnergyLevel.color(50), location: 0.62), .init(color: NoopEnergyLevel.color(100), location: 0.72)],
                                       startPoint: .bottom, endPoint: .top)
}

/// The Stress sheet's dial: 0 to 3 in its three bands, filled to the level.
struct NoopOutlineStress: View {
    let level: Double?
    let updated: Date?
    let comparison: String?
    /// Replaces the "Updated" line, as on an earlier day.
    let note: String?
    @Environment(\.noopKit) private var kit

    private var line: String {
        note ?? updated.map { String(localized: "Updated \(AppClock.hourMinuteFormatter().string(from: $0))") } ?? String(localized: "No scored hour yet today")
    }

    var body: some View {
        Group {
            if let kit, let stress = kit.stress, kit.sand != nil { NoopKitCone(recipe: kit, stress: stress, level: level, line: line) }
            else if let kit, kit.stress != nil { bar(kit) } else { dial }
        }
            .padding(NoopSpace.l)
            .frame(maxWidth: .infinity)
            .background {
                if let kit, kit.tile == .lit { NoopKitLitSurface(recipe: kit, color: level.map(NoopStressPalette.color) ?? kit.quiet) } else { NoopOutlineSurface(topic: .breath) }
            }
            .noopKitOpen()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(level.map { String(localized: "Stress \($0.formatted(.number.precision(.fractionLength(1)))) of 3, \(NoopStressPalette.name($0))") }
                                ?? String(localized: "No stress score yet"))
            .accessibilityValue(Text(verbatim: [line, comparison?.noopLocalized].compactMap { $0 }.joined(separator: ", ")))
    }

    /// In a recipe that colours stress itself: the figure, its word, and the three bands as a bar.
    private func bar(_ kit: NoopThemeRecipe) -> some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            HStack(alignment: .firstTextBaseline, spacing: NoopSpace.s) {
                Text(verbatim: level.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "—").font(kit.font(46)).monospacedDigit()
                    .foregroundStyle(level == nil ? kit.quiet : kit.letters)
                if let level {
                    Text(NoopStressPalette.name(level).noopLocalized).font(kit.figures == .serif ? NoopKitSerif.title(26) : NoopHTMLFont.sans(NoopType.body, weight: .semibold))
                        .foregroundStyle(NoopStressPalette.word(level))
                }
                Spacer(minLength: NoopSpace.xs)
                Text(line).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft).multilineTextAlignment(.trailing)
            }
            NoopKitStressBar(recipe: kit, level: level)
            if let comparison {
                Rectangle().fill(Color(hex: kit.card.raised)).frame(height: 1).padding(.vertical, NoopSpace.xxs)
                Text(comparison.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var dial: some View {
        let color = level.map(NoopStressPalette.color)
        return VStack(spacing: NoopSpace.s) {
            ZStack {
                Canvas { context, size in draw(context, size, color) }
                VStack(spacing: 2) {
                    Text(verbatim: level.map { $0.formatted(.number.precision(.fractionLength(1))) } ?? "—")
                        .font(kit?.font(62) ?? NoopHTMLFont.sans(62, weight: .bold)).monospacedDigit()
                        .foregroundStyle(color ?? NoopHTMLColor.faint)
                    if let level {
                        Text(NoopStressPalette.name(level).noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .bold))
                            .foregroundStyle(NoopHTMLColor.ink)
                    }
                    Text(line).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        .multilineTextAlignment(.center)
                }
                .lineLimit(2).minimumScaleFactor(0.7)
                .frame(maxWidth: 158)
                HStack {
                    Text(verbatim: "0")
                    Spacer()
                    Text(verbatim: "3")
                }
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy)
                .frame(width: 176)
                .offset(y: 92)
            }
            .frame(width: 232, height: 220)
            // Larger words would run into the dial.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            if let comparison {
                Text(comparison.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, _ color: Color?) {
        let width = kit?.dialWidth(size.width) ?? 21, edge = Color(hex: kit?.card.fill ?? 0x111314), c = CGPoint(x: size.width / 2, y: 116), r = 116 - width / 2, sweep = 240.0
        if let color, kit == nil { NoopOutlineDial.light(context, c, r - width / 2, color) }
        let bands = [NoopStressPalette.low, NoopStressPalette.medium, NoopStressPalette.high]
        func strokes(_ to: Double, _ opacity: Double) {
            for (i, band) in bands.enumerated() where to * 3 > Double(i) {
                let from = Double(i) / 3, end = min(to, Double(i + 1) / 3)
                context.stroke(NoopOutlineDial.arc(c, r, from, end, sweep: sweep), with: .color(band.opacity(opacity)), lineWidth: width)
            }
        }
        // The round ends of the dial, then the bands with flat joins over it.
        NoopOutlineDial.track(context, c, r, width: width, sweep: sweep, kit: kit)
        strokes(1, 0.3)
        if let level { strokes(level / 3, 1) }
        for join in [1.0 / 3, 2.0 / 3] {
            var seam = Path()
            seam.move(to: NoopOutlineDial.point(c, r - width / 2, join, sweep: sweep))
            seam.addLine(to: NoopOutlineDial.point(c, r + width / 2, join, sweep: sweep))
            context.stroke(seam, with: .color(edge), lineWidth: 3)
        }
        if let level {
            for (color, line) in [(edge, CGFloat(8)), (NoopHTMLColor.ink, 4)] {
                var tip = Path()
                tip.move(to: NoopOutlineDial.point(c, r - width / 2 - 1, level / 3, sweep: sweep))
                tip.addLine(to: NoopOutlineDial.point(c, r + width / 2 + 1, level / 3, sweep: sweep))
                context.stroke(tip, with: .color(color), lineWidth: line)
            }
        }
    }
}

/// Breathe's top: one minute as a ring, a part for every breath of your pace, each filling as it goes in and fading as
/// it goes out.
struct NoopOutlineBreath: View {
    let pace: Double
    /// False while it is only the pace Breathe starts at.
    let found: Bool
    @Environment(\.noopKit) private var kit

    var body: some View {
        let color = NoopGlowTopic.breath.bright(kit)
        ZStack {
            Canvas { context, size in draw(context, size, color) }.accessibilityHidden(true)
            VStack(spacing: 2) {
                Text(verbatim: NoopBreatheWords.rate(pace)).font(kit?.font(56) ?? NoopHTMLFont.sans(56, weight: .bold)).monospacedDigit()
                    .foregroundStyle(color).lineLimit(1)
                Text(found ? String(localized: "your pace") : String(localized: "starting pace"))
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.inkSoft)
                    .lineLimit(2).multilineTextAlignment(.center)
            }
            .minimumScaleFactor(0.6)
            .frame(maxWidth: 150)
        }
        .frame(width: 232, height: 232)
        // Larger words would run into the dial.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { NoopOutlineSurface(topic: .breath) }
        .noopKitOpen()
        // The page lets the words under it start in the orb's empty foot.
        .padding(.bottom, NoopSpace.s)
        .accessibilityElement(children: .combine)
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, _ color: Color) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2), width = kit?.dialWidth(size.width) ?? size.width * 0.095, r = (size.width - width) / 2
        if kit == nil { NoopOutlineDial.light(context, c, r - width / 2, color) }
        context.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(NoopOutlineDial.track(kit)), lineWidth: width)
        guard pace > 0 else { return }
        let gap = 2.2
        for i in 0..<Int(pace.rounded(.up)) {
            // A minute at 5.5 breaths ends on half a breath: its last part is half as long and only goes in.
            let from = Double(i) / pace * 360 - 90 + gap / 2, whole = 360 / pace - gap
            let to = min(from + whole, 270 - gap / 2)
            guard to > from else { continue }
            var part = Path()
            part.addArc(center: c, radius: r, startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false)
            let breath = Gradient(stops: [.init(color: color.opacity(0.22), location: 0), .init(color: color, location: whole / 360 / 2),
                                          .init(color: color.opacity(0.22), location: whole / 360)])
            context.stroke(part, with: .conicGradient(breath, center: c, angle: .degrees(from)), lineWidth: width)
        }
    }
}
