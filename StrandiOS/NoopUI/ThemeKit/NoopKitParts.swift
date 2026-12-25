import SwiftUI

// MARK: - The kit's parts
//
// What a recipe theme is drawn with. The parts take Outline's places on every page: `noopThemeCards` puts the recipe
// into the environment beside the topic, and Outline's surface, figure, bar and tile hand over to these where there is
// one. So a page that knows Outline knows every recipe theme. All of it is drawn once: no blur, no clock at rest.

extension EnvironmentValues {
    /// The theme's recipe, on every page of the app while a recipe theme is on.
    @Entry var noopRecipe: NoopThemeRecipe? = nil
    /// The page is being arranged: its sections rock, and nothing may hang from one.
    @Entry var noopPageEditing = false
    /// A card here keeps its ground in a recipe whose cards are open: one that asks for something.
    @Entry var noopKitKeepsCard = false
    /// Where the cards were not set out for open cards, as on most sheets, one without a topic keeps its ground.
    @Entry var noopKitClosed = false
    /// Inside an open card, which has already begun at the page's margin.
    @Entry fileprivate var noopKitInside = false

    /// The recipe on a card the kit draws. Everything that turns `noopOutline` off turns this off with it.
    var noopKit: NoopThemeRecipe? { noopOutline ? noopRecipe : nil }
}

extension NoopGlowTopic {
    /// The topic's colour in the recipe, or its own.
    func bright(_ kit: NoopThemeRecipe?) -> Color { kit?.tone(self) ?? bright }
}

// MARK: The recipe's values as SwiftUI's

extension NoopThemeRecipe {
    var shownName: String { name.text(AppLanguage.activeLocale.language.languageCode?.identifier ?? "en") }

    func tone(_ topic: NoopGlowTopic) -> Color {
        let hex = switch topic {
        case .night: tones.night
        case .energy: tones.energy
        case .heart: tones.heart
        case .breath: tones.breath
        case .move: tones.move
        case .body: tones.body
        case .neutral: tones.neutral
        }
        return Color(hex: hex)
    }

    var quiet: Color { Color(hex: card.quiet) }

    /// The line of a page's large ring or dial.
    func dialWidth(_ side: CGFloat) -> CGFloat { max(3, side * ring.width * ring.large) }
    /// What a ring needs around its line, for its light and for strain's arc or the tick of the day before.
    func ringRoom(_ width: CGFloat, large: Bool) -> CGFloat { max(large ? 9 : 4, ring.glow > 0 ? width * ring.reach : 0) }

    /// A figure's colour on a card about `topic`.
    func figure(_ topic: NoopGlowTopic, row: Bool = false) -> Color { tones.figures == .all || row && tones.figures == .rows ? tone(topic) : letters }

    func score(_ kind: NoopHeroScore.Kind, _ value: Double) -> Color {
        let hex = switch kind {
        case .recovery: value >= 67 ? scores.high : value >= 34 ? scores.medium : scores.low
        case .strain: scores.strain
        case .sleep: scores.sleep
        }
        return Color(hex: hex)
    }

    static func band(_ recovery: Double) -> String {
        recovery >= 67 ? String(localized: "High") : recovery >= 34 ? String(localized: "Medium") : String(localized: "Low")
    }

    // `Titles.page` in the system's round letters, at the wearer's text size.
    var cardTitle: Font { .system(.subheadline, design: .rounded, weight: .semibold) }
    var sectionTitle: Font {
        figures == .serif ? NoopKitSerif.title(28) : titles == .signed ? .system(.title3, weight: .bold) : .system(card.open ? .title3 : .headline, design: .rounded, weight: .semibold)
    }
    /// The name of a page; nil keeps Aura's.
    var pageTitle: Font? {
        if figures == .serif { return NoopKitSerif.title(36) }
        return switch titles {
        case .page: .system(.title, design: .rounded, weight: header == .sentence ? .bold : .semibold)
        case .signed: .system(.title, weight: .bold)
        default: nil
        }
    }

    /// The same letters for a sheet's name, between its buttons; nil keeps Aura's.
    var sheetTitle: Font? {
        if figures == .serif { return NoopKitSerif.title(24) }
        return switch titles {
        case .page: .system(.title3, design: .rounded, weight: .semibold)
        case .signed: .system(.title3, weight: .bold)
        default: nil
        }
    }

    /// Awake, light, REM, deep.
    var stageColors: [Color] { [stages.awake, stages.light, stages.rem, stages.deep].map { Color(hex: $0) } }

    /// `scale` is the wearer's text size, for the system's letters below 34 pt; Aura's scale by themselves.
    func font(_ size: CGFloat, unit: Bool = false, scale: CGFloat = 1) -> Font {
        switch figures {
        case .aura: unit ? NoopHTMLFont.sans(size) : NoopHTMLFont.outfit(size)
        case .bold: NoopHTMLFont.sans(size, weight: .semibold)
        case .serif: unit ? .system(size: size * scale) : NoopKitSerif.font(size < 34 ? (size * scale).rounded() : size)
        case .thin: unit ? NoopHTMLFont.sans(size) : NoopHTMLFont.outfit(size, weight: size < 26 ? .regular : .light)
        // A page's one large figure in round letters, as the scores in the rings.
        case .plain: size < 44 ? .system(size: size < 34 ? size * scale : size, weight: unit ? .regular : .medium) : .system(size: size, weight: .bold, design: .rounded)
        case .condensed: .system(size: size < 34 ? size * scale : size, weight: unit ? .bold : .heavy).width(.condensed)
        case .narrow: .system(size: size < 34 ? size * scale : size, weight: unit ? .medium : .bold).width(Font.Width(-0.27))
        case .rounded: .system(size: size < 34 ? size * scale : size, weight: unit ? .regular : size < 34 ? .medium : .semibold, design: .rounded)
        }
    }

    /// The rim of a control in the recipe's own colour, lighter at the top and foot.
    static let controlRim = LinearGradient(colors: [Color(hex: 0x4C4C4C), Color(hex: 0x303030), Color(hex: 0x505050)], startPoint: .top, endPoint: .bottom)

    /// The sand for a bar in `color`: the scores and topics have their own, any other says nothing about you.
    func ramp(_ color: Color) -> NoopSandRamp {
        guard let sand else { return NoopSandRamp(ring.range) }
        let known: [(NoopKitColor, Shade)] = [(scores.sleep, sand.sleep), (tones.night, sand.sleep), (sand.food.from, sand.food), (scores.strain, sand.strain), (tones.move, sand.strain),
                                              (scores.high, sand.high), (scores.medium, sand.medium), (scores.low, sand.low), (sand.fresh.from, sand.fresh)]
        let shade = known.first { Color(hex: $0.0) == color }?.1 ?? sand.plain
        return NoopSandRamp(shade.from, shade.to)
    }

    /// The same recipe on a page about food, where moving is what you ate.
    var forFood: NoopThemeRecipe {
        guard let sand else { return self }
        var made = self
        made.tones.move = sand.food.from
        return made
    }
}

// MARK: Surface and words

struct NoopKitSurface: View {
    let recipe: NoopThemeRecipe
    /// Washes the card and draws its line, for the coach's note.
    var tint: NoopKitColor? = nil
    @Environment(\.noopKitHeaded) private var headed
    @Environment(\.noopKitKeepsCard) private var keeps
    @Environment(\.noopKitClosed) private var closed
    @Environment(\.noopGlow) private var topic

    /// A card whose title stands above it draws its surface itself (`noopKitHeaded`); an open one has none.
    var body: some View { if !headed, !recipe.card.open || keeps || closed && topic == nil { surface } }

    @ViewBuilder private var surface: some View {
        let shape = RoundedRectangle(cornerRadius: recipe.card.corner, style: .continuous)
        shape.fill(Color(hex: recipe.card.fill))
            .overlay { if let tint { shape.fill(Color(hex: tint).opacity(0.1)) } }
            .overlay(shape.strokeBorder(tint.map { Color(hex: $0).opacity(0.62) } ?? .white.opacity(recipe.card.rim), lineWidth: 1))
    }
}

/// What a card is, as the recipe writes titles.
struct NoopKitTitle: View {
    let recipe: NoopThemeRecipe
    let text: String
    let topic: NoopGlowTopic
    var symbol: String? = nil
    /// A square tile's title is smaller.
    var small = false
    /// In place of the topic's colour.
    var tint: Color? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if recipe.spaced {
                NoopKitWords(text: text)
            } else if recipe.titles == .page {
                Text(verbatim: text).font(small ? recipe.cardTitle : recipe.sectionTitle).foregroundStyle(NoopHTMLColor.ink)
            } else if recipe.titles == .signed {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(tint ?? recipe.tone(topic))
                        .frame(width: 26, height: 26).background((tint ?? recipe.tone(topic)).opacity(0.22), in: Circle())
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }.accessibilityHidden(true)
                }
                Text(verbatim: text).font(NoopHTMLFont.sans(small ? NoopType.footnote : NoopType.subhead, weight: .medium)).foregroundStyle(recipe.quiet)
            } else if recipe.titles == .sentence {
                Text(verbatim: text).font(NoopHTMLFont.sans(small ? NoopType.caption : NoopType.subhead, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
            } else {
                let color = recipe.titles == .toned ? tint ?? recipe.tone(topic) : recipe.titles == .white ? NoopHTMLColor.ink : recipe.quiet
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(recipe.tone(topic)).accessibilityHidden(true)
                }
                Text(verbatim: text.noopCaps).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(small ? 0.6 : 1.2)
                    .foregroundStyle(color)
            }
        }
        .lineLimit(small ? 2 : 1).minimumScaleFactor(0.75).multilineTextAlignment(.leading)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct NoopKitOpen: ViewModifier {
    let inset: CGFloat
    @Environment(\.noopRecipe) private var recipe
    @Environment(\.noopKitKeepsCard) private var keeps
    @Environment(\.noopKitClosed) private var closed
    @Environment(\.noopGlow) private var topic
    @Environment(\.noopKitInside) private var inside

    func body(content: Content) -> some View {
        let open = recipe?.card.open == true && !keeps && !(closed && topic == nil)
        // The card's own side padding, back out to the page's margin.
        content.environment(\.noopKitInside, open || inside).padding(.horizontal, open && !inside ? -inset : 0)
    }
}

extension View {
    /// After a card's ground: an open card's words begin at the page's margin. `inset` is the card's side padding.
    func noopKitOpen(inset: CGFloat = NoopSpace.cardPadding) -> some View { modifier(NoopKitOpen(inset: inset)) }
}

// MARK: A title above its card

extension EnvironmentValues {
    @Entry fileprivate var noopKitHeaded = false
}

private struct NoopKitHeadKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

private struct NoopKitHead: ViewModifier {
    let inset: CGFloat
    @Environment(\.noopKit) private var kit

    func body(content: Content) -> some View {
        let out = kit?.titles == .page && kit?.card.open == false
        content.padding(.horizontal, out ? NoopSpace.xxs - inset : 0)
            .anchorPreference(key: NoopKitHeadKey.self, value: .bounds) { out ? $0 : nil }
            .padding(.bottom, out ? NoopSpace.s : 0)
    }
}

private struct NoopKitHeaded: ViewModifier {
    @Environment(\.noopKit) private var kit

    func body(content: Content) -> some View {
        let out = kit?.titles == .page && kit?.card.open == false
        content.environment(\.noopKitHeaded, out)
            .backgroundPreferenceValue(NoopKitHeadKey.self) { head in
                if out, let kit {
                    GeometryReader { proxy in
                        NoopKitSurface(recipe: kit).padding(.top, head.map { proxy[$0].maxY + NoopSpace.xs } ?? 0)
                    }
                }
            }
    }
}

extension View {
    /// A card's title row. Where the recipe says so, the card begins under it. `inset` is the card's side padding.
    func noopKitHead(inset: CGFloat) -> some View { modifier(NoopKitHead(inset: inset)) }
    /// The card with that row, after its ground.
    func noopKitHeaded() -> some View { modifier(NoopKitHeaded()) }
}

// MARK: Rings and bars

/// A ring filled to a score. `before` is the day before: a white tick across the line. Strain's target is a lighter
/// stretch of the track, or on a page's large ring a thin arc of its own outside it. A ring's light falls past its
/// frame, so a lit ring is as large as one without.
struct NoopKitRing: View {
    let recipe: NoopThemeRecipe
    /// 0…1.
    let fill: Double
    /// Nil when not measured: the track alone.
    let color: Color?
    var target: ClosedRange<Double>? = nil
    var before: Double? = nil
    var large = false
    /// The shape of a ring of threads, which has no place for a target or the day before.
    var seed = NoopThreadSeed.other

    var body: some View {
        if recipe.ring.glass { NoopKitVessel(recipe: recipe, fill: fill, color: color, target: target) } else if recipe.ring.style == .threads { NoopThreadRing(life: color == nil ? nil : fill, color: color ?? recipe.quiet, seed: seed) } else { line }
    }

    private var line: some View {
        NoopSlotClock(continuous: false) { _, reveal in
            if recipe.ring.glow > 0 {
                GeometryReader { proxy in
                    let spill = recipe.ringRoom(width(min(proxy.size.width, proxy.size.height)), large: large)
                    Canvas { context, size in draw(&context, size, reveal: reveal, spill: spill) }.padding(-spill)
                }
            } else {
                Canvas { context, size in draw(&context, size, reveal: reveal) }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func width(_ side: CGFloat) -> CGFloat { large ? recipe.dialWidth(side) : max(3, side * recipe.ring.width) }

    /// `spill` is what the canvas reaches past the ring's frame on every side.
    private func draw(_ context: inout GraphicsContext, _ size: CGSize, reveal: Double, spill: CGFloat = 0) {
        if recipe.dotted { return dots(context, size, reveal: reveal) }
        let side = min(size.width, size.height) - 2 * spill, width = width(side)
        let room = spill > 0 ? 0 : recipe.ringRoom(width, large: large)
        let c = CGPoint(x: size.width / 2, y: size.height / 2), r = (side - width) / 2 - room
        func arc(_ from: Double, _ to: Double, _ radius: CGFloat) -> Path {
            var p = Path()
            p.addArc(center: c, radius: radius, startAngle: .radians(-.pi / 2 + from * 2 * .pi), endAngle: .radians(-.pi / 2 + to * 2 * .pi), clockwise: false)
            return p
        }
        context.stroke(arc(0, 1, r), with: .color(Color(hex: recipe.ring.track)), lineWidth: width)
        if let target {
            if large, recipe.ring.outer, !recipe.ring.label, let color {
                context.stroke(arc(target.lowerBound, target.upperBound, r + width / 2 + 5), with: .color(color.opacity(0.65)),
                               style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            } else {
                context.stroke(arc(target.lowerBound, target.upperBound, r), with: .color(Color(hex: recipe.ring.range)), lineWidth: width)
            }
        }
        let reached = min(1, max(0, fill)) * reveal
        if let color, reached > 0.002 {
            if recipe.ring.glow > 0 {
                context.kitLight(c, r, width: width, reach: width * recipe.ring.reach, from: -.pi / 2, to: -.pi / 2 + reached * 2 * .pi,
                                 color: color, strength: recipe.ring.glow)
            }
            context.stroke(arc(0, reached, r), with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
        if let before {
            let a = -.pi / 2 + min(1, max(0, before)) * 2 * .pi, half = width / 2 + 3
            var tick = Path()
            tick.move(to: CGPoint(x: c.x + cos(a) * (r - half), y: c.y + sin(a) * (r - half)))
            tick.addLine(to: CGPoint(x: c.x + cos(a) * (r + half), y: c.y + sin(a) * (r + half)))
            // Its dark edge keeps it apart from a bright line under it.
            context.stroke(tick, with: .color(Color(hex: recipe.page.foot)), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            context.stroke(tick, with: .color(.white), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
    }
}

/// Strain's target in a small box at the foot of its ring.
struct NoopKitTargetLabel: View {
    let recipe: NoopThemeRecipe
    let aim: String
    var large = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: large ? 9 : 7, style: .continuous)
        Text("Target \(aim)").font(NoopHTMLFont.sans(large ? NoopType.footnote : NoopType.eyebrow, weight: .semibold)).monospacedDigit()
            .foregroundStyle(NoopHTMLColor.ink).lineLimit(1).minimumScaleFactor(0.75)
            .padding(.horizontal, large ? 10 : 6).frame(minHeight: large ? 28 : 22)
            .background(Color(hex: recipe.page.foot), in: shape)
            .overlay(shape.strokeBorder(Color(hex: recipe.ring.range), lineWidth: 1))
    }
}

extension NoopKitRing {
    /// The ring as rows of dots one inside the other, lit from the top.
    private func dots(_ context: GraphicsContext, _ size: CGSize, reveal: Double) {
        let side = min(size.width, size.height), rows = side < 60 ? 2 : side < 140 ? 3 : 4, reached = min(1, max(0, fill)) * reveal
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        var dots = NoopKitDots()
        for row in 0..<rows {
            let r = side / 2 - NoopKitDots.dot - CGFloat(row) * NoopKitDots.pitch
            // As many round every row, so they stand in lines to the middle.
            let count = max(1, Int(2 * .pi * (side / 2 - NoopKitDots.dot) / NoopKitDots.pitch))
            for i in 0..<count {
                let at = (Double(i) + 0.5) / Double(count), a = at * 2 * .pi - .pi / 2, on = color != nil && at < reached
                dots.add(c.x + cos(a) * r - NoopKitDots.dot / 2, c.y + sin(a) * r - NoopKitDots.dot / 2, NoopKitDots.dot,
                         on ? color ?? .white : target?.contains(at) == true ? NoopKitDots.aim : NoopKitDots.unlit, on ? 0.45 + 0.55 * at / max(0.01, reached) : 1)
            }
        }
        dots.fill(context)
    }
}

/// How far along something is; with a usual range or a target, that range on the track and a round mark at the reading.
struct NoopKitBar: View {
    let recipe: NoopThemeRecipe
    let fill: Double
    let color: Color
    var range: ClosedRange<Double>? = nil
    /// The range is the wearer's usual one, not a target.
    var usual = false
    var ends: NoopOutlineReach.Ends? = nil

    var body: some View {
        if recipe.dotted {
            if usual, let range {
                NoopKitDotRange(range: range, value: fill, color: color, ground: Color(hex: recipe.card.fill))
            } else {
                NoopKitDotAmount(fill: fill, color: color, aim: range)
            }
        } else if recipe.sand != nil {
            sand
        } else {
            solid
        }
    }

    /// Where the reading stands from your low to your high, for a bar that runs between the two. Past them it is below 0 or
    /// above 1.
    static func within(_ fill: Double, _ range: ClosedRange<Double>) -> Double {
        (fill - range.lowerBound) / max(range.upperBound - range.lowerBound, 1e-6)
    }

    @ViewBuilder private var solid: some View {
        if recipe.bars.inline, let ends {
            let part = usual ? range.map { Self.within(fill, $0) } : nil
            HStack(spacing: 7) {
                number(ends.low)
                bar(part ?? fill, range: usual ? nil : range, color: part.map { tone($0) } ?? color, marked: part != nil)
                number(ends.high)
            }
        } else {
            bar(fill, range: range, color: color, marked: range != nil)
        }
    }

    /// A usual range is a scale in three parts; everything else is poured, with a target as the grey stretch.
    @ViewBuilder private var sand: some View {
        if let range, usual {
            let place = NoopSandRange.place(fill, range), off = Color(hex: recipe.scores.medium)
            NoopSandRange(colors: [off, Color(hex: recipe.scores.high), off], at: place.at, inside: place.inside)
        } else {
            NoopSandBar(fill: fill > 0 ? fill : nil, ramp: recipe.ramp(color), height: 10, zone: range,
                        mark: range.map { ($0.lowerBound + $0.upperBound) / 2 })
        }
    }

    private func tone(_ part: Double) -> Color {
        (0...1).contains(part) ? recipe.bars.normal.map { Color(hex: $0) } ?? color : Color(hex: recipe.scores.medium)
    }

    private func number(_ text: String) -> some View {
        Text(verbatim: text).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium)).monospacedDigit().foregroundStyle(NoopHTMLColor.inkSoft)
            .lineLimit(1).fixedSize().accessibilityHidden(true)
    }

    private func bar(_ fill: Double, range: ClosedRange<Double>?, color: Color, marked: Bool) -> some View {
        let style = recipe.bars, high = CGFloat(style.height), r = CGFloat(style.marker) / 2, halo = CGFloat(style.halo) / 2
        return Canvas { context, size in
            let bar = CGRect(x: 0, y: (size.height - high) / 2, width: size.width, height: high)
            func part(_ from: Double, _ to: Double, _ color: Color) {
                let a = CGFloat(min(1, max(0, from))) * size.width, b = CGFloat(min(1, max(0, to))) * size.width
                context.fill(Path(roundedRect: CGRect(x: a, y: bar.minY, width: max(high, b - a), height: high), cornerRadius: high / 2), with: .color(color))
            }
            part(0, 1, style.filled ? color.opacity(0.3) : Color(hex: recipe.ring.track))
            if let range, r == 0 {
                part(range.lowerBound, range.upperBound, color.opacity(0.48))
                if fill > 0 { part(0, fill, color) }
            } else if r > 0, marked || style.filled && fill > 0 {
                let at = CGPoint(x: min(size.width - max(r, halo - 3), max(max(r, halo - 3), CGFloat(fill) * size.width)), y: size.height / 2)
                if style.filled { part(0, Double(at.x / size.width), color) } else if let range { part(range.lowerBound, range.upperBound, Color(hex: recipe.ring.range)) }
                context.kitMark(at, recipe, color)
            } else if fill > 0 {
                part(0, fill, color)
            }
        }
        .frame(height: max(NoopOutlineBar.height, 2 * r + 4, 2 * halo))
        .flipsForRightToLeftLayoutDirection(true)
        .accessibilityHidden(true)
    }
}

extension GraphicsContext {
    /// The mark on a bar, as the recipe draws it.
    func kitMark(_ at: CGPoint, _ recipe: NoopThemeRecipe, _ color: Color) {
        let r = CGFloat(recipe.bars.marker) / 2, halo = CGFloat(recipe.bars.halo) / 2, card = Color(hex: recipe.card.fill)
        if halo > r {
            // Opaque first: the bar must not shine through the disc.
            dot(self, at, halo - 2, color.opacity(0.24), edge: card)
            fill(Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: 2 * r, height: 2 * r)), with: .color(color))
        } else {
            dot(self, at, r, recipe.bars.ringed ? color : .white, edge: card)
        }
        if recipe.bars.ringed { dot(self, at, r * 0.29, .white, edge: card, seam: r * 0.42) }
    }
}

private func dot(_ context: GraphicsContext, _ at: CGPoint, _ r: CGFloat, _ color: Color, edge: Color, seam: CGFloat = 2) {
    context.fill(Path(ellipseIn: CGRect(x: at.x - r - seam, y: at.y - r - seam, width: 2 * (r + seam), height: 2 * (r + seam))), with: .color(edge))
    context.fill(Path(ellipseIn: CGRect(x: at.x - r, y: at.y - r, width: 2 * r, height: 2 * r)), with: .color(color))
}

/// Low, medium and high in their colours, with a mark at the reading.
struct NoopKitBandBar: View {
    let recipe: NoopThemeRecipe
    let fill: Double

    var body: some View {
        if recipe.dotted {
            NoopKitDotShares(parts: [(0.34, Color(hex: recipe.scores.low)), (0.33, Color(hex: recipe.scores.medium)), (0.33, Color(hex: recipe.scores.high))], light: 0.7)
                .frame(height: 18)
                .overlay { Canvas { context, size in dot(context, CGPoint(x: min(size.width - 6.3, max(6.3, CGFloat(fill) * size.width)), y: size.height / 2), 6.3, .white, edge: Color(hex: recipe.card.fill)) } }
                .accessibilityHidden(true)
        } else {
            bands
        }
    }

    private var bands: some View {
        Canvas { context, size in
            let high = CGFloat(recipe.bars.height), y = (size.height - high) / 2
            for (from, to, hex) in [(0, 0.34, recipe.scores.low), (0.34, 0.67, recipe.scores.medium), (0.67, 1, recipe.scores.high)] {
                let rect = CGRect(x: from * size.width + (from > 0 ? 1.5 : 0), y: y, width: (to - from) * size.width - (from > 0 ? 1.5 : 0) - (to < 1 ? 1.5 : 0), height: high)
                context.fill(Path(roundedRect: rect, cornerRadius: high / 2), with: .color(Color(hex: hex)))
            }
            dot(context, CGPoint(x: min(size.width - 6, max(6, CGFloat(fill) * size.width)), y: size.height / 2), 6, .white, edge: Color(hex: recipe.page.foot))
        }
        .frame(height: NoopOutlineBar.height)
        .accessibilityHidden(true)
    }
}

/// Numbers under a bar, each at its place; one that would touch the last is left out.
struct NoopKitScale: View {
    let marks: [(at: Double, text: String)]
    @ScaledMetric(relativeTo: .caption) private var height: CGFloat = 16

    var body: some View {
        Canvas { context, size in
            func words(_ text: String) -> GraphicsContext.ResolvedText {
                context.resolve(Text(verbatim: text).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).monospacedDigit().foregroundStyle(NoopHTMLColor.inkSoft))
            }
            guard let last = marks.last else { return }
            let end = size.width - words(last.text).measure(in: size).width
            var free: CGFloat = 0
            for (i, mark) in marks.enumerated() {
                let text = words(mark.text), wide = text.measure(in: size).width
                let x = min(size.width - wide, max(0, CGFloat(mark.at) * size.width - wide / 2)), isLast = i == marks.count - 1
                guard x >= free, isLast || x + wide + 6 <= end else { continue }
                context.draw(text, at: CGPoint(x: x, y: 0), anchor: .topLeading)
                free = x + wide + 6
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Several readings against one band, which is each one's own usual range: a dot inside it, a larger white one above
/// or below it, a dash where there is no reading or no range yet.
struct NoopKitBand: View {
    let recipe: NoopThemeRecipe
    let marks: [NoopOutlineHealthCard.Mark]
    static let height: CGFloat = 104

    var body: some View {
        Canvas { context, size in
            let zone = CGRect(x: 0, y: 32, width: size.width, height: size.height - 64), edge = Color(hex: recipe.card.fill)
            context.fill(Path(roundedRect: zone, cornerRadius: 10, style: .continuous), with: .color(Color(hex: recipe.ring.track)))
            for (i, mark) in marks.enumerated() {
                let x = (CGFloat(i) + 0.5) * size.width / CGFloat(max(1, marks.count))
                switch mark {
                case .missing, .noBaseline:
                    context.fill(Path(roundedRect: CGRect(x: x - 5, y: zone.midY - 1, width: 10, height: 2), cornerRadius: 1), with: .color(recipe.quiet))
                case .inside(let part):
                    dot(context, CGPoint(x: x, y: zone.maxY - CGFloat(part) * zone.height), 4, NoopHTMLColor.inkSoft, edge: edge)
                case .outside(let part):
                    dot(context, CGPoint(x: x, y: part >= 0.5 ? zone.minY - 16 : zone.maxY + 16), 8, .white, edge: edge)
                }
            }
        }
        .frame(height: Self.height)
        .accessibilityHidden(true)
    }
}

// MARK: Cards

/// A square tile: what it is, its figure, a word under it and how far along it is.
struct NoopKitTile<Accessory: View>: View {
    let recipe: NoopThemeRecipe
    let label: String
    let figure: String
    let topic: NoopGlowTopic
    var symbol: String?
    var note: String?
    var noteColor: Color
    var bar: NoopOutlineReach?
    var score: Color?
    @ViewBuilder var accessory: Accessory

    var body: some View {
        let color = score ?? recipe.figure(topic), open = recipe.card.open
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                NoopKitTitle(recipe: recipe, text: label, topic: topic, symbol: symbol, small: true)
                Spacer(minLength: 0)
                accessory
            }
            Spacer(minLength: 0)
            NoopOutlineFigure(text: figure, size: open ? 24 : 30, unitColor: recipe.quiet).foregroundStyle(figure == "—" ? recipe.quiet : color)
            if let note {
                Text(verbatim: note).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(noteColor)
                    .lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
            }
            // On the open page a reading needs no bar of its own.
            if let bar, !open { NoopKitBar(recipe: recipe, fill: bar.fill, color: score ?? recipe.tone(topic), range: bar.aim, usual: bar.usual, ends: bar.ends) }
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, minHeight: open ? nil : NoopSlotPill.outlineHeight, maxHeight: .infinity, alignment: .leading)
        .background { if recipe.tile == .lit { NoopKitLitSurface(recipe: recipe, color: recipe.tone(topic)) } else { NoopKitSurface(recipe: recipe) } }
        .noopKitOpen()
        .contentShape(Rectangle())
    }
}

/// A measure across the page: what it is and its usual range at the left, its figure at the right, where it stands below.
struct NoopKitTrendRow: View {
    let recipe: NoopThemeRecipe
    let title: String
    let symbol: String
    let figure: String
    let topic: NoopGlowTopic
    let word: String
    let wordColor: Color
    let usual: String?
    let reach: NoopOutlineReach?

    var body: some View { if recipe.card.open { open } else { card } }

    /// One line: the measure and its word, where it stands, its figure.
    private var open: some View {
        VStack(spacing: NoopSpace.s) {
            HStack(spacing: NoopSpace.xs) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: title).font(recipe.cardTitle).foregroundStyle(NoopHTMLColor.ink).lineLimit(2)
                    Text(verbatim: word).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(wordColor).lineLimit(1)
                }
                .minimumScaleFactor(0.75).frame(maxWidth: .infinity, alignment: .leading)
                Group { if let reach { NoopKitBar(recipe: recipe, fill: reach.fill, color: recipe.tone(topic), range: reach.aim, usual: reach.usual, ends: reach.ends) } }
                    .frame(width: 92)
                NoopOutlineFigure(text: figure, size: 21, unitColor: recipe.quiet)
                    .foregroundStyle(figure == "—" ? recipe.quiet : NoopHTMLColor.ink).frame(width: 112, alignment: .trailing)
                NoopFixedChevron(direction: .right, color: recipe.quiet)
            }
            // To the page's edge, past the margin.
            Rectangle().fill(.white.opacity(0.17)).frame(height: 1).padding(.trailing, -NoopSpace.gutter).accessibilityHidden(true)
        }
        .padding(.top, NoopSpace.xxs)
        .contentShape(Rectangle())
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                NoopKitTitle(recipe: recipe, text: title, topic: topic, symbol: symbol)
                Spacer(minLength: NoopSpace.xs)
                NoopOutlineFigure(text: figure, size: 24, unitColor: recipe.quiet)
                    .foregroundStyle(figure == "—" ? recipe.quiet : recipe.figure(topic, row: true)).layoutPriority(1)
                NoopFixedChevron(direction: .right, color: recipe.quiet)
            }
            HStack(spacing: NoopSpace.xs) {
                Text(verbatim: word).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(wordColor)
                    .padding(.horizontal, 10).padding(.vertical, 3)
                    .background(Color(hex: recipe.card.raised), in: Capsule())
                Spacer(minLength: 0)
                if let usual {
                    Text(verbatim: usual).font(NoopHTMLFont.sans(NoopType.caption)).monospacedDigit().foregroundStyle(recipe.quiet)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.75)
            if let reach { NoopKitBar(recipe: recipe, fill: reach.fill, color: recipe.tone(topic), range: reach.aim, usual: reach.usual, ends: reach.ends) }
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { NoopKitSurface(recipe: recipe) }
        .noopKitOpen()
        .contentShape(Rectangle())
    }
}

/// Last night: how long, its stages, and when it began and ended.
struct NoopKitNightCard: View {
    let recipe: NoopThemeRecipe
    let title: String
    let figure: String
    let need: String?
    let fellAsleep: String?
    let woke: String?
    let runs: [NoopRestRecord.StageRun]

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(alignment: .firstTextBaseline) {
                NoopKitTitle(recipe: recipe, text: title, topic: .night, symbol: "moon.fill")
                Spacer(minLength: NoopSpace.xs)
                NoopFixedChevron(direction: .right, color: recipe.quiet)
            }
            .noopKitHead(inset: NoopSpace.m)
            HStack(alignment: .firstTextBaseline) {
                NoopOutlineFigure(text: figure, size: recipe.card.open ? 24 : 40, unitColor: recipe.quiet).foregroundStyle(recipe.figure(.night))
                Spacer(minLength: NoopSpace.xs)
                if recipe.card.open, let need { needText(need).multilineTextAlignment(.trailing) }
            }
            if !recipe.card.open, let need { needText(need) }
            if runs.count > 1 { NoopKitStages(recipe: recipe, runs: runs).padding(.top, NoopSpace.xxs) }
            if let fellAsleep, let woke {
                HStack {
                    Text(verbatim: fellAsleep)
                    Spacer()
                    Text(verbatim: woke)
                }
                .font(NoopHTMLFont.sans(NoopType.eyebrow)).monospacedDigit().foregroundStyle(recipe.quiet)
            }
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { NoopKitSurface(recipe: recipe) }
        .noopKitOpen()
        .noopKitHeaded()
        .contentShape(Rectangle())
    }

    private func needText(_ need: String) -> some View {
        Text(verbatim: need).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
    }
}

/// The night from left to right in its stages: one strip, or a row for awake, REM, light and deep.
struct NoopKitStages: View {
    let recipe: NoopThemeRecipe
    let runs: [NoopRestRecord.StageRun]
    /// A stream on the night's own page: taller, across the page, with its names on it.
    var large = false

    var body: some View {
        if large { stream.overlay(alignment: .leading) { names.fixedSize() }.accessibilityHidden(true) } else { row }
    }

    private var names: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(["Awake", "REM", "Light", "Deep"], id: \.self) { name in
                Text(verbatim: name.noopLocalized).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(1).frame(height: laneHeight)
            }
        }
    }

    private var row: some View {
        HStack(spacing: NoopSpace.xs) {
            if recipe.night != .strip {
                VStack(alignment: .trailing, spacing: 0) {
                    ForEach(["Awake", "REM", "Light", "Deep"], id: \.self) { name in
                        Text(verbatim: name.noopLocalized).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium)).foregroundStyle(recipe.quiet)
                            .lineLimit(1).minimumScaleFactor(0.7).frame(height: laneHeight)
                    }
                }
                .frame(maxWidth: 72, alignment: .trailing).fixedSize(horizontal: true, vertical: false)
            }
            if recipe.night == .stream { stream } else { night }
        }
        .accessibilityHidden(true)
    }

    private static let lane: CGFloat = 18
    private var laneHeight: CGFloat { recipe.dotted ? NoopKitDotStages.lane : large ? 37 : recipe.night == .stream ? 22 : Self.lane }

    /// The lane of each stage from the top: awake, REM, light, deep.
    static let lanes = [0, 2, 1, 3]

    /// The night at 160 even steps, each as the lane its stage has.
    static func steps(_ runs: [NoopRestRecord.StageRun]) -> [UInt8] {
        var made: [UInt8] = [], run = 0
        for i in 0..<160 {
            let at = (Double(i) + 0.5) / 160
            while run < runs.count - 1, Double(runs[run].to) <= at { run += 1 }
            made.append(UInt8(lanes[min(3, max(0, runs[run].stage))]))
        }
        return made
    }

    private var stream: some View {
        let tints = [recipe.stages.awake, recipe.stages.rem, recipe.stages.light, recipe.stages.deep], steps = Self.steps(runs), height = Int(laneHeight) * 4
        return NoopSandWide(height: CGFloat(height), bleeds: large) { NoopSandImage(picture: .stream(width: $0, height: height, stages: steps, tints: tints)) }
    }

    @ViewBuilder private var night: some View {
        if recipe.dotted {
            // Centred on the names, which stand a lane high each.
            NoopKitDotStages(runs: runs.map { .init(stage: $0.stage, from: $0.from, to: $0.to) }, lanes: [0, 2, 1, 3], colors: recipe.stageColors)
        } else {
            solid
        }
    }

    private var solid: some View {
        let colors = recipe.stageColors, lanes = recipe.night != .strip, tracks = recipe.night == .tracks, joined = recipe.night == .joined
        return Canvas { context, size in
            let row = size.height / 4
            if tracks {
                for lane in 0..<4 {
                    context.fill(Path(roundedRect: CGRect(x: 0, y: CGFloat(lane) * row + 2, width: size.width, height: row - 4), cornerRadius: (row - 4) / 2),
                                 with: .color(Color(hex: recipe.card.raised)))
                }
            }
            var last: Int?
            for run in runs {
                let stage = min(3, max(0, run.stage)), x = CGFloat(run.from) * size.width
                let lane = Self.lanes[stage]
                if joined, let last, last != lane {
                    let from = CGFloat(min(last, lane)), rows = CGFloat(abs(last - lane))
                    context.fill(Path(CGRect(x: x - 0.6, y: (from + 0.5) * row, width: 1.2, height: rows * row)), with: .color(Color(hex: 0x596A86)))
                }
                last = lane
                let inset = tracks ? 2 : 1.5, least: CGFloat = tracks ? 5 : 2, wide = max(least, CGFloat(run.to - run.from) * size.width)
                let rect = lanes ? CGRect(x: tracks ? min(x, size.width - wide) : x, y: CGFloat(lane) * row + inset, width: wide, height: row - 2 * inset)
                                 : CGRect(x: x, y: 0, width: CGFloat(run.to - run.from) * size.width + 0.5, height: size.height)
                context.fill(lanes ? Path(roundedRect: rect, cornerRadius: min(tracks ? 5 : joined ? 3 : 1, rect.width / 2)) : Path(rect), with: .color(colors[stage]))
            }
        }
        .frame(height: lanes ? Self.lane * 4 : 10)
        .clipShape(RoundedRectangle(cornerRadius: lanes ? 0 : 5, style: .continuous))
    }
}
