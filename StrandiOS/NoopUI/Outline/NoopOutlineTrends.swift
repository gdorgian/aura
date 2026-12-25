import StrandAnalytics
import SwiftUI

// MARK: - Outline on Trends, Vitals and Heart

/// How fresh the body age is, and the door to every age.
private struct NoopOutlineAgeLinks: View {
    let hero: NoopTrendsHero
    @Environment(\.noopKit) private var kit

    var body: some View {
        VStack(spacing: NoopSpace.xxs) {
            if let freshness = hero.freshness, hero.bodyAge != nil {
                Button { hero.openInputs?() } label: {
                    HStack(spacing: 4) {
                        Text(freshness).monospacedDigit().multilineTextAlignment(.center)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    }
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityLabel(Text("Body age reads \(freshness)"))
                .accessibilityHint(Text("Shows each measure"))
            }
            Button(action: hero.openAges) {
                Text("YOUR AGES")
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .bold))
                    .foregroundStyle(kit?.action ?? NoopHTMLColor.ink)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous).strokeBorder(Color.white.opacity(0.24), lineWidth: 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
        }
    }
}

/// Trends' header: body age against your own age, then the pace of aging against real time, each on a line around it.
struct NoopOutlineAges: View {
    let hero: NoopTrendsHero
    @Environment(\.noopKit) private var kit

    /// Ten years either side of your own age.
    private var place: Double? {
        guard let body = hero.bodyAge, hero.chronoAge > 0 else { return nil }
        return 0.5 + (body - hero.chronoAge) / 20
    }
    private var pace: AgingPace.Result? { hero.paceIsShown ? hero.pace : nil }
    private var color: Color { hero.bodyAge == nil ? NoopHTMLColor.copy : NoopAuraOrbModel.palette(hero.colorScore).top }
    private var paceColor: Color {
        switch pace?.direction {
        case .slower: NoopHTMLColor.green
        case .faster: NoopHTMLColor.warm
        default: NoopHTMLColor.ink
        }
    }

    var body: some View {
        if let kit, kit.ages == .contours {
            NoopKitContourAges(recipe: kit, hero: hero, pace: pace) { NoopOutlineAgeLinks(hero: hero) }
        } else if let kit, kit.ages != .lines {
            VStack(spacing: NoopSpace.m) {
                if kit.ages == .band { NoopKitAgeBand(recipe: kit, hero: hero, place: place) }
                else if kit.ages == .ring { NoopKitAgeRing(recipe: kit, hero: hero, place: place) } else { NoopKitAgeFigure(recipe: kit, hero: hero, pace: pace?.pace) }
                card
            }
        } else {
            card
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: NoopSpace.l) {
            if kit?.ages ?? .lines == .lines {
                age
                Rectangle().fill(Color.white.opacity(0.13)).frame(height: 1).accessibilityHidden(true)
            }
            aging
            NoopOutlineAgeLinks(hero: hero)
        }
        .padding(NoopSpace.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { if kit?.ages == .band { NoopKitLitSection().noopPageWideBackdrop() } else { NoopOutlineSurface(topic: .neutral) } }
        .noopKitOpen()
    }

    private var age: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            Text("Body age").font(NoopHTMLFont.sans(NoopType.subhead, weight: .bold)).foregroundStyle(NoopHTMLColor.ink)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: NoopSpace.s) { figure; words.fixedSize() }
                VStack(alignment: .leading, spacing: 2) { figure; words }
            }
            if hero.bodyAge != nil {
                NoopOutlineScale(value: place, color: color)
                HStack(spacing: NoopSpace.xxs) {
                    Text("Your age")
                    Text(verbatim: AgesFormat.plain(hero.chronoAge)).fontWeight(.bold).monospacedDigit()
                }
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .opacity(hero.chronoAge > 0 ? 1 : 0)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hero.spoken)
    }

    private var figure: some View {
        Text(verbatim: (hero.bodyAge ?? hero.provisionalAge).map { AgesFormat.plain($0) } ?? "—")
            .font(kit?.font(62) ?? NoopHTMLFont.sans(62, weight: .bold)).monospacedDigit()
            .foregroundStyle(hero.bodyAge == nil ? NoopHTMLColor.faint : color)
            .lineLimit(1).minimumScaleFactor(0.6)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(hero.deltaLine.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                .foregroundStyle(hero.bodyAge == nil ? NoopHTMLColor.copy : NoopHTMLColor.ink)
            if hero.bodyAge != nil, let change = hero.weekChange, abs(change) >= 0.05 {
                HStack(spacing: 4) {
                    Image(systemName: change < 0 ? "arrow.down" : "arrow.up").font(.system(size: 10, weight: .bold))
                    Text("\(abs(change).formatted(.number.precision(.fractionLength(1)))) this week").monospacedDigit()
                }
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                .foregroundStyle(change < 0 ? NoopHTMLColor.green : NoopHTMLColor.warm)
            }
        }
        .multilineTextAlignment(.leading)
    }

    private var aging: some View {
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                Text("Pace of aging").font(NoopHTMLFont.sans(NoopType.subhead, weight: .bold)).foregroundStyle(NoopHTMLColor.ink)
                Spacer(minLength: NoopSpace.xs)
                Text(verbatim: pace.map { $0.pace.formatted(.number.precision(.fractionLength(1))) + "\u{00D7}" } ?? "—")
                    .font(kit?.font(NoopType.title2) ?? NoopHTMLFont.sans(NoopType.title2, weight: .bold)).monospacedDigit()
                    .foregroundStyle(pace == nil ? NoopHTMLColor.faint : paceColor)
            }
            Text(hero.paceWords.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            // −1× to 3×, as the ruler of the other themes: real time stands in the middle.
            if let kit, kit.ages == .band {
                NoopKitPace(value: pace.map { ($0.pace + 1) / 4 }, color: paceColor)
                HStack {
                    Text("Slow")
                    Spacer()
                    Text(String(localized: "speed.fast", defaultValue: "Fast"))
                }
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(kit.quiet)
            } else if kit?.ages != .figure {
                NoopOutlineScale(value: pace.map { ($0.pace + 1) / 4 }, color: paceColor)
                HStack {
                    Text("Slow").frame(maxWidth: .infinity, alignment: .leading)
                    Text(verbatim: "1.0\u{00D7}").monospacedDigit()
                    Text(String(localized: "speed.fast", defaultValue: "Fast")).frame(maxWidth: .infinity, alignment: .trailing)
                }
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pace.map { String(localized: "Pace of aging \($0.pace.formatted(.number.precision(.fractionLength(1)))) times real time") }
                            ?? String(localized: "Pace of aging not available yet"))
        .accessibilityValue(Text(verbatim: hero.paceWords.noopLocalized))
    }
}

/// One night's signal: its figure big, and where it stands between the edges of your own range.
struct NoopOutlineVitalCard: View {
    let vital: Act2Vital
    let topic: NoopGlowTopic
    @Environment(\.noopKit) private var kit
    /// The Vitals card's own "outside" yellow.
    static let outside = Color(hex: 0xF7D65A)

    var body: some View {
        if let kit, kit.vitals == .nights { NoopKitNightsCard(recipe: kit, vital: vital, topic: topic) }
        else if let kit, kit.dotted { NoopKitVitalCard(recipe: kit, vital: vital) }
        else if let kit, kit.bars.inline || kit.sand != nil { NoopKitVitalRow(recipe: kit, vital: vital) } else { card }
    }

    private var card: some View {
        let zoned = kit?.bars.zone != nil
        let color = vital.outside && !zoned ? Self.outside : kit?.figure(topic) ?? topic.bright
        return VStack(alignment: .leading, spacing: NoopSpace.s) {
            HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                if vital.outside {
                    Image(systemName: "exclamationmark.circle.fill").font(.system(size: 14, weight: .bold)).foregroundStyle(Self.outside)
                        .accessibilityHidden(true)
                }
                Text(vital.name.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .bold)).foregroundStyle(NoopHTMLColor.ink)
                Spacer(minLength: NoopSpace.xs)
                Text(vital.window.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .multilineTextAlignment(.trailing)
            }
            HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
                NoopOutlineFigure(text: "\(vital.value.noopLocalized) \(vital.unit.noopLocalized)", size: 32).foregroundStyle(color)
                Spacer(minLength: NoopSpace.xs)
                if !vital.delta.isEmpty { Act2VitalDeltaChip(text: vital.delta, outside: vital.outside, good: vital.deltaIsGood) }
            }
            VStack(spacing: 2) {
                if let kit, let zone = kit.bars.zone { NoopKitZone(recipe: kit, vital: vital, zone: zone) } else { line(color) }
                labels
            }
            if !vital.plain.isEmpty {
                Text(vital.plain.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(NoopSpace.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { NoopOutlineSurface(topic: topic) }
        .noopKitOpen()
    }

    /// The range as the lighter stretch, your normal as the pale line and the night as the dot: the page's legend names
    /// the three.
    private func line(_ color: Color) -> some View {
        Canvas { context, size in
            func x(_ part: CGFloat) -> CGFloat { size.width * min(1, max(0, part)) }
            let bar = CGRect(x: 0, y: (size.height - 7) / 2, width: size.width, height: 7)
            context.fill(Path(roundedRect: bar, cornerRadius: 2.5), with: .color(kit.map { Color(hex: $0.ring.track) } ?? .white.opacity(0.12)))
            context.fill(Path(CGRect(x: x(vital.bandStart), y: bar.minY, width: x(vital.bandStart + vital.bandWidth) - x(vital.bandStart), height: 7)),
                         with: .color(kit.map { Color(hex: $0.ring.range) } ?? topic.bright.opacity(0.42)))
            if vital.baseline >= 0 {
                context.fill(Path(CGRect(x: x(vital.baseline) - 1, y: 1, width: 2, height: size.height - 2)), with: .color(NoopHTMLColor.ink.opacity(0.7)))
            }
            let at = min(size.width - 8, max(8, x(vital.position)))
            context.fill(Path(ellipseIn: CGRect(x: at - 9, y: size.height / 2 - 9, width: 18, height: 18)), with: .color(Color(hex: kit?.card.fill ?? 0x111314)))
            context.fill(Path(ellipseIn: CGRect(x: at - 7, y: size.height / 2 - 7, width: 14, height: 14)), with: .color(color))
        }
        .frame(height: 20)
        .accessibilityHidden(true)
    }

    private var labels: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                Text(vital.lowLabel.noopLocalized).frame(maxWidth: .infinity, alignment: .leading)
                if vital.baseline >= 0 {
                    Text(vital.baselineLabel.noopLocalized).foregroundStyle(NoopHTMLColor.inkSoft).fixedSize()
                        .position(x: proxy.size.width * vital.baseline, y: 6.5)
                }
                Text(vital.highLabel.noopLocalized).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
        }
        .frame(height: 13)
    }
}

/// The Heart sheet's top: the pulse big and still.
struct NoopOutlineHeart: View {
    let bpm: Int?
    let caption: String
    @Environment(\.noopKit) private var kit

    var body: some View {
        let color = bpm == nil ? NoopHTMLColor.faint : NoopGlowTopic.heart.bright(kit)
        HStack(alignment: .center, spacing: NoopSpace.m) {
            Image(systemName: "heart.fill").font(.system(size: 30, weight: .bold)).foregroundStyle(color).accessibilityHidden(true)
            Text(verbatim: bpm.map(String.init) ?? "—").font(kit?.font(62) ?? NoopHTMLFont.sans(62, weight: .bold)).monospacedDigit()
                .foregroundStyle(color).lineLimit(1).fixedSize()
            Text(caption.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, NoopSpace.l).padding(.vertical, NoopSpace.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { NoopOutlineSurface(topic: .heart) }
        .noopKitOpen()
        .accessibilityElement(children: .combine)
    }
}
