import SwiftUI

// MARK: - The kit on Trends and Vitals

/// Body age on a ring open at the foot: your own age stands at the top, ten years either way, and the stretch from it
/// to the body's age is green when younger and the scores' middle colour when older.
struct NoopKitAgeRing: View {
    let recipe: NoopThemeRecipe
    let hero: NoopTrendsHero
    /// 0…1 along the ring, with your own age at a half; nil without a body age.
    let place: Double?
    private static let sweep = 270.0

    /// Whether the stretch runs past your own age.
    static func isOlder(_ place: Double) -> Bool { place > 0.5 }
    static func color(_ recipe: NoopThemeRecipe, _ place: Double) -> Color { Color(hex: isOlder(place) ? recipe.scores.medium : recipe.scores.high) }

    private var color: Color { place.map { Self.color(recipe, $0) } ?? recipe.quiet }

    var body: some View {
        let threads = recipe.ring.style == .threads
        let side = CGFloat(recipe.ring.page) * (threads ? 1.32 : 1), width = recipe.dialWidth(side), spill = recipe.ringRoom(width, large: true)
        VStack(spacing: 0) {
            ZStack {
                if threads {
                    // How young the body is stands in the ring's colour and words; its threads only say there is an age.
                    NoopThreadRing(life: place == nil ? nil : 0.7, color: color, seed: NoopThreadSeed.age)
                } else {
                    Canvas { context, size in draw(&context, size, width: width, spill: spill) }.padding(-spill)
                }
                VStack(spacing: 3) {
                    if hero.chronoAge > 0, place != nil {
                        HStack(spacing: 4) {
                            Text("Your age")
                            Text(verbatim: AgesFormat.plain(hero.chronoAge)).monospacedDigit()
                        }
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft)
                    }
                    Text(verbatim: (hero.bodyAge ?? hero.provisionalAge).map { AgesFormat.plain($0) } ?? "—").font(recipe.font(60)).monospacedDigit()
                        .foregroundStyle(hero.bodyAge == nil ? recipe.quiet : NoopHTMLColor.ink)
                    Text(verbatim: String(localized: "Body age").noopCaps).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).noopCapsTracking(1.1)
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text(verbatim: hero.deltaLine.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(place == nil ? NoopHTMLColor.copy : color).lineLimit(2).multilineTextAlignment(.center)
                    if hero.bodyAge != nil, let change = hero.weekChange, abs(change) >= 0.05 {
                        HStack(spacing: 4) {
                            Image(systemName: change < 0 ? "arrow.down" : "arrow.up").font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Color(hex: change < 0 ? recipe.scores.high : recipe.scores.medium))
                            Text("\(abs(change).formatted(.number.precision(.fractionLength(1)))) this week").monospacedDigit()
                        }
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft)
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: 0.68 * side)
            }
            .frame(width: side, height: side)
            .padding(.vertical, threads ? 0.2 * side : 0)
            if !threads, hero.chronoAge > 0, place != nil {
                // The ring's two ends, ten years either side.
                HStack {
                    Text(verbatim: AgesFormat.plain(hero.chronoAge - 10))
                    Spacer()
                    Text(verbatim: AgesFormat.plain(hero.chronoAge + 10))
                }
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).monospacedDigit().foregroundStyle(NoopHTMLColor.inkSoft)
                .frame(width: 0.74 * side).padding(.top, -NoopSpace.xl)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, NoopSpace.xs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hero.spoken)
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, width: CGFloat, spill: CGFloat) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2), r = (min(size.width, size.height) - 2 * spill - width) / 2
        NoopOutlineDial.track(context, c, r, width: width, sweep: Self.sweep, kit: recipe)
        guard let place else { return }
        let from = min(0.5, max(0, place)), to = max(0.5, min(1, place)), color = Self.color(recipe, place)
        func radians(_ x: Double) -> Double { (NoopOutlineDial.degrees(x, sweep: Self.sweep) - 90) * .pi / 180 }
        if recipe.ring.glow > 0 {
            context.kitLight(c, r, width: width, reach: width * recipe.ring.reach, from: radians(from), to: radians(to), color: color, strength: recipe.ring.glow)
        }
        context.stroke(NoopOutlineDial.arc(c, r, from, to, sweep: Self.sweep), with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
        let at = NoopOutlineDial.point(c, r, place, sweep: Self.sweep)
        context.fill(Path(ellipseIn: CGRect(x: at.x - 6, y: at.y - 6, width: 12, height: 12)), with: .color(.white))
    }
}

/// Body age as one large white figure, and under it the pace of aging on a bar from −1× to 3×.
struct NoopKitAgeFigure: View {
    let recipe: NoopThemeRecipe
    let hero: NoopTrendsHero
    let pace: Double?

    private static func times(_ x: Double) -> String { x.formatted(.number.precision(.fractionLength(1))) + "\u{00D7}" }

    var body: some View {
        let known = hero.bodyAge != nil, older = known && (hero.bodyAge ?? 0) > hero.chronoAge && hero.chronoAge > 0
        VStack(spacing: NoopSpace.xs) {
            VStack(spacing: 4) {
                Text(verbatim: (hero.bodyAge ?? hero.provisionalAge).map { AgesFormat.plain($0) } ?? "—").font(recipe.font(88)).monospacedDigit()
                    .foregroundStyle(known ? NoopHTMLColor.ink : recipe.quiet).minimumScaleFactor(0.6)
                Text(verbatim: String(localized: "Body age").noopCaps).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).noopCapsTracking(1.8)
                    .foregroundStyle(NoopHTMLColor.ink)
                HStack(spacing: NoopSpace.s) {
                    Text(verbatim: hero.deltaLine.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(!known ? NoopHTMLColor.inkSoft : older ? Color(hex: recipe.scores.medium) : verdict)
                    if known, let change = hero.weekChange, abs(change) >= 0.05 {
                        HStack(spacing: 4) {
                            Image(systemName: change < 0 ? "arrow.down" : "arrow.up").font(.system(size: 11, weight: .bold))
                                .foregroundStyle(change < 0 ? verdict : Color(hex: recipe.scores.medium))
                            Text("\(abs(change).formatted(.number.precision(.fractionLength(1)))) this week").monospacedDigit()
                        }
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                    }
                }
                .minimumScaleFactor(0.7)
            }
            .lineLimit(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(hero.spoken)
            // Its own name: without it the bar reads as one of the age above it. The card under it says it in words.
            VStack(spacing: 2) {
                NoopKitBar(recipe: recipe, fill: pace.map { ($0 + 1) / 4 } ?? 0, color: pace.map { $0 > 1.05 ? Color(hex: recipe.scores.medium) : verdict } ?? recipe.quiet,
                           ends: .init(low: "\u{2212}" + Self.times(1), high: Self.times(3)))
                Text("Pace of aging").font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft)
            }
            .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, NoopSpace.xs)
    }

    private var verdict: Color { Color(hex: recipe.bars.normal ?? recipe.scores.high) }
}

/// A night's signal in one line: its figure, a bar from your own low to your own high, and where it stands in words.
struct NoopKitVitalRow: View {
    let recipe: NoopThemeRecipe
    let vital: Act2Vital

    /// Nil while there is no range of your own yet. Blood oxygen has one range for everyone.
    static func word(_ vital: Act2Vital) -> String? {
        if vital.outside { return vital.position > vital.bandStart + vital.bandWidth / 2 ? String(localized: "Above normal") : String(localized: "Below normal") }
        return vital.baseline >= 0 || vital.key == "spo2" ? String(localized: "Normal") : nil
    }

    var body: some View {
        let good = Color(hex: recipe.bars.normal ?? recipe.scores.high), from = Double(vital.bandStart), to = Double(vital.bandStart + vital.bandWidth)
        VStack(alignment: .leading, spacing: NoopSpace.xxs) {
            HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                Text(vital.name.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    .lineLimit(2).minimumScaleFactor(0.8)
                Spacer(minLength: NoopSpace.xs)
                NoopOutlineFigure(text: "\(vital.value.noopLocalized) \(vital.unit.noopLocalized)", size: 24).foregroundStyle(NoopHTMLColor.ink).layoutPriority(1)
            }
            // Without a range of your own the bar has nothing to say yet.
            if recipe.sand != nil {
                NoopKitCloud(recipe: recipe, vital: vital)
            } else {
                NoopKitBar(recipe: recipe, fill: Self.word(vital) == nil ? 0 : Double(vital.position), color: Self.word(vital) == nil ? recipe.quiet : good, range: from...max(from, to),
                           usual: Self.word(vital) != nil, ends: .init(low: vital.lowLabel.noopLocalized, high: vital.highLabel.noopLocalized))
            }
            HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                Text(verbatim: [vital.window, vital.baseline >= 0 && recipe.sand == nil ? vital.baselineLabel : ""].filter { !$0.isEmpty }.map(\.noopLocalized).joined(separator: " \u{00B7} "))
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft).monospacedDigit()
                Spacer(minLength: NoopSpace.xs)
                if let word = Self.word(vital) {
                    Text(verbatim: word).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(vital.outside ? Color(hex: recipe.scores.medium) : good).fixedSize()
                }
            }
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { NoopKitSurface(recipe: recipe) }
        .noopKitOpen()
        .accessibilityElement(children: .combine)
    }
}

/// Stress from 0 to 3 on a bar in its three parts: only the part the level is in is bright, up to the mark.
struct NoopKitStressBar: View {
    let recipe: NoopThemeRecipe
    /// 0…3; nil without a score.
    let level: Double?

    var body: some View {
        VStack(spacing: 2) {
            Canvas { context, size in
                let high = CGFloat(recipe.bars.height), y = (size.height - high) / 2, wide = (size.width - 8) / 3, keep = CGFloat(max(recipe.bars.marker, recipe.bars.halo - 6)) / 2
                let at = level.map { min(2, max(0, Int($0))) }
                for (i, color) in [NoopStressPalette.low, NoopStressPalette.medium, NoopStressPalette.high].enumerated() {
                    let left = CGFloat(i) * (wide + 4)
                    context.fill(Path(roundedRect: CGRect(x: left, y: y, width: wide, height: high), cornerRadius: high / 2),
                                 with: .color(level == nil ? Color(hex: recipe.ring.track) : color.opacity(0.3)))
                    guard let level, i == at else { continue }
                    let x = min(left + wide - keep, max(left + keep, left + wide * CGFloat(level - Double(i))))
                    context.fill(Path(roundedRect: CGRect(x: left, y: y, width: x - left, height: high), cornerRadius: high / 2), with: .color(color))
                    context.kitMark(CGPoint(x: x, y: size.height / 2), recipe, color)
                }
            }
            .frame(height: max(NoopOutlineBar.height, recipe.bars.marker + 4, recipe.bars.halo))
            HStack(spacing: 4) {
                ForEach(["Low", "Medium", "High"], id: \.self) { Text(verbatim: $0.noopLocalized).frame(maxWidth: .infinity) }
            }
            .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.inkSoft).lineLimit(1).minimumScaleFactor(0.8)
        }
        .accessibilityHidden(true)
    }
}

/// A night's signal on its line: your normal zone as a box, your normal as the line in it, the night as a dot, in the
/// scores' middle colour when it stands outside.
struct NoopKitZone: View {
    let recipe: NoopThemeRecipe
    let vital: Act2Vital
    let zone: NoopKitColor

    var body: some View {
        let good = Color(hex: recipe.scores.high)
        Canvas { context, size in
            func x(_ part: CGFloat) -> CGFloat { size.width * min(1, max(0, part)) }
            let y = size.height / 2
            context.fill(Path(roundedRect: CGRect(x: 0, y: y - 3, width: size.width, height: 6), cornerRadius: 3), with: .color(Color(hex: recipe.ring.track)))
            let from = x(vital.bandStart), to = x(vital.bandStart + vital.bandWidth)
            let box = Path(roundedRect: CGRect(x: from, y: y - 10, width: max(1, to - from), height: 20), cornerRadius: 7)
            context.fill(box, with: .color(Color(hex: zone)))
            context.stroke(box, with: .color(good.opacity(0.75)), lineWidth: 1.25)
            if vital.baseline >= 0 {
                context.fill(Path(CGRect(x: x(vital.baseline) - 1, y: y - 8, width: 2, height: 16)), with: .color(NoopHTMLColor.ink.opacity(0.7)))
            }
            let color = vital.outside ? Color(hex: recipe.scores.medium) : good, at = CGPoint(x: min(size.width - 6, max(6, x(vital.position))), y: y)
            if recipe.ring.glow > 0 {
                context.fill(Path(ellipseIn: CGRect(x: at.x - 14, y: y - 14, width: 28, height: 28)),
                             with: .radialGradient(Gradient(stops: NoopKitLight.out(color, edge: 6.0 / 14, strength: recipe.ring.glow)), center: at, startRadius: 0, endRadius: 14))
            }
            context.fill(Path(ellipseIn: CGRect(x: at.x - 6, y: y - 6, width: 12, height: 12)), with: .color(color))
        }
        .frame(height: 28)
        .accessibilityHidden(true)
    }
}
