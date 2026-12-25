import StrandAnalytics
import SwiftUI

// MARK: - A dotted recipe's vitals and ages

/// One night's signal: its figure and where it stands on one line, the range in three steps of light under it.
struct NoopKitVitalCard: View {
    let recipe: NoopThemeRecipe
    let vital: Act2Vital

    private var color: Color { vital.outside ? NoopHTMLColor.warm : Color(hex: recipe.scores.high) }
    private var word: String {
        (!vital.outside ? "Normal" : vital.position > vital.bandStart + vital.bandWidth / 2 ? "Above normal" : "Below normal").noopLocalized
    }
    private var zone: String {
        [vital.baseline >= 0 ? vital.baselineLabel : "", String(localized: "zone \(vital.lowLabel)–\(vital.highLabel)")].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        let low = Double(max(0, vital.bandStart)), high = Double(min(1, vital.bandStart + vital.bandWidth))
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) { name; Spacer(minLength: 0); figure; verdict.fixedSize() }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) { name; Spacer(minLength: 0); figure }
                    verdict
                }
            }
            NoopKitDotRange(range: low...max(low, high), value: Double(vital.position), color: color, ground: Color(hex: recipe.card.fill),
                            normal: vital.baseline >= 0 ? Double(vital.baseline) : nil)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { Text(verbatim: vital.window.noopLocalized).fixedSize(); Spacer(minLength: 0); Text(verbatim: zone).fixedSize() }
                VStack(alignment: .leading, spacing: 2) { Text(verbatim: vital.window.noopLocalized); Text(verbatim: zone) }
            }
            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(recipe.quiet)
        }
        .padding(.horizontal, 17).padding(.vertical, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { NoopKitSurface(recipe: recipe) }
        .accessibilityElement(children: .combine)
    }

    private var name: some View { Text(verbatim: vital.name.noopLocalized).font(NoopHTMLFont.sans(16, weight: .medium)).foregroundStyle(NoopHTMLColor.ink) }
    private var figure: some View {
        NoopOutlineFigure(text: "\(vital.value.noopLocalized) \(vital.unit.noopLocalized)", size: 24, unitColor: recipe.quiet).foregroundStyle(NoopHTMLColor.ink)
    }
    private var verdict: some View { NoopKitVerdict(text: word, color: color) }
}

/// Trends' header: body age in the ball of light, against the wearer's own age under it, then the pace of aging.
struct NoopKitAges: View {
    let hero: NoopTrendsHero
    let recipe: NoopThemeRecipe
    private static let side: CGFloat = 236

    private var color: Color { hero.bodyAge == nil ? NoopHTMLColor.copy : NoopAuraOrbModel.palette(hero.colorScore).top }
    private var pace: AgingPace.Result? { hero.paceIsShown ? hero.pace : nil }
    /// Ten years either side of the wearer's own age.
    private var place: Double? {
        guard let body = hero.bodyAge, hero.chronoAge > 0 else { return nil }
        return min(1, max(0, 0.5 + (body - hero.chronoAge) / 20))
    }

    var body: some View {
        VStack(spacing: NoopSpace.l) {
            age
            aging
        }
    }

    private var age: some View {
        let known = hero.bodyAge != nil
        return VStack(spacing: NoopSpace.s) {
            ZStack {
                NoopInk(drawing: NoopGlanceBall(ball: Self.side, shades: .init(color), level: known ? 1 : 0), room: NoopGlanceSphere.room(Self.side))
                Text(verbatim: (hero.bodyAge ?? hero.provisionalAge).map { AgesFormat.plain($0) } ?? "—")
                    .font(NoopHTMLFont.outfit(NoopType.title1 + 24, weight: .light)).lineLimit(1)
                    .foregroundStyle(known ? NoopHTMLColor.ink : NoopHTMLColor.copy)
            }
            .frame(width: Self.side, height: Self.side).padding(.bottom, -NoopSpace.xs)
            Text("BODY AGE").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(1.2).foregroundStyle(NoopHTMLColor.copy)
            if known {
                HStack(spacing: 14) {
                    NoopKitVerdict(text: hero.deltaLine.noopLocalized, color: color)
                    if let change = hero.weekChange, abs(change) >= 0.05 {
                        HStack(spacing: 4) {
                            Image(systemName: change < 0 ? "arrow.down" : "arrow.up").font(.system(size: 11, weight: .medium))
                                .foregroundStyle(change < 0 ? Color(hex: recipe.scores.high) : NoopHTMLColor.warm)
                            Text("\(abs(change).formatted(.number.precision(.fractionLength(1)))) this week")
                        }
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
            } else {
                Text(verbatim: hero.deltaLine.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            if let place {
                VStack(spacing: 4) {
                    NoopKitDotRange(range: min(0.5, place)...max(0.5, place), value: place, color: color, ground: .black, normal: 0.5, lit: color)
                    HStack {
                        Text(verbatim: AgesFormat.plain(hero.chronoAge - 10)).foregroundStyle(recipe.quiet).frame(maxWidth: .infinity, alignment: .leading)
                        HStack(spacing: 4) { Text("Your age"); Text(verbatim: AgesFormat.plain(hero.chronoAge)) }.foregroundStyle(NoopHTMLColor.ink).fixedSize()
                        Text(verbatim: AgesFormat.plain(hero.chronoAge + 10)).foregroundStyle(recipe.quiet).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .font(NoopHTMLFont.sans(NoopType.caption)).lineLimit(1)
                }
                .frame(maxWidth: 300)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hero.spoken)
    }

    private var aging: some View {
        let words = NoopKitVerdict(text: hero.paceWords.noopLocalized,
                                   color: pace?.direction == .slower ? Color(hex: recipe.scores.high) : pace?.direction == .faster ? NoopHTMLColor.warm : recipe.quiet)
        return VStack(alignment: .leading, spacing: NoopSpace.xs) {
            VStack(alignment: .leading, spacing: NoopSpace.xs) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { NoopKitWords(text: "Pace of aging".noopLocalized); Spacer(minLength: 0); words.fixedSize() }
                    VStack(alignment: .leading, spacing: 4) { NoopKitWords(text: "Pace of aging".noopLocalized); words }
                }
                Text(verbatim: pace.map { $0.pace.formatted(.number.precision(.fractionLength(1))) + "\u{00D7}" } ?? "—")
                    .font(recipe.font(34)).foregroundStyle(pace == nil ? recipe.quiet : NoopHTMLColor.ink)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(pace.map { String(localized: "Pace of aging \($0.pace.formatted(.number.precision(.fractionLength(1)))) times real time") }
                                ?? String(localized: "Pace of aging not available yet"))
            .accessibilityValue(Text(verbatim: hero.paceWords.noopLocalized))
            if let freshness = hero.freshness, hero.bodyAge != nil {
                Button { hero.openInputs?() } label: {
                    HStack(spacing: 4) {
                        Text(freshness).multilineTextAlignment(.leading)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    }
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(recipe.quiet)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityLabel(Text("Body age reads \(freshness)"))
                .accessibilityHint(Text("Shows each measure"))
            }
            Button(action: hero.openAges) {
                Text("Your ages").font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    .frame(maxWidth: .infinity, minHeight: 44).noopKitControl(recipe, in: Capsule()).contentShape(Capsule())
            }
            .buttonStyle(NoopHTMLPressStyle())
        }
        .padding(17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { NoopKitSurface(recipe: recipe) }
    }
}
