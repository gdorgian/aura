import SwiftUI

// MARK: - The headers of a theme with glass scores
//
// Today's three glasses on one frosted panel, and a score page's large glass with what it says beside it. The words are
// the ones every header has; where the other themes draw yesterday on the ring, it is spoken here.

struct NoopKitGlassHeader: View {
    let recipe: NoopThemeRecipe
    let values: NoopRingValues
    var before = NoopKitBefore()
    let hrv: String?
    var open: (NoopCircle) -> Void = { _ in }

    var body: some View {
        VStack(spacing: NoopSpace.s) {
            HStack(alignment: .top, spacing: 0) {
                ForEach([NoopRingMetric.sleep, .recovery, .strain], id: \.self) { place in
                    column(values.circles[place]).noopCircleMenu(place)
                }
            }
            if values.recovery == nil, let gap = values.recoveryGap { NoopRecoveryGapLine(gap: gap) }
            else if let drift = values.recoveryDrift { NoopRecoveryGapLine(text: drift) }
        }
        .environment(\.noopSkyBehind, true)
        .padding(.horizontal, NoopSpace.xxs).padding(.top, 22).padding(.bottom, NoopSpace.m)
        .frame(maxWidth: .infinity)
        .modifier(NoopKitFrost(recipe: recipe, corner: 32, dim: 0.2))
        .noopKit(recipe, .neutral)
    }

    /// The day before, as it is spoken: energy, food and stress have none.
    private func past(_ circle: NoopCircle) -> String? {
        let score = switch circle {
        case .sleep: before.sleep.map { "\(Int(($0 * 100).rounded()))" }
        case .recovery: before.recovery.map { "\(Int(($0 * 100).rounded()))" }
        case .strain: before.strain.map { noopStrainShort($0 * 100) }
        case .energy, .food, .stress: String?.none
        }
        return score.map { before.isYesterday ? String(localized: "Yesterday, \($0)") : String(localized: "The day before, \($0)") }
    }

    private func column(_ circle: NoopCircle) -> some View {
        let text = values.short(circle), fact = values.fact(circle, hrv: hrv), word = circle == .recovery ? values.recovery.map(NoopThemeRecipe.band) : nil
        let target = circle == .strain ? values.strainTarget : nil
        return Button { open(circle) } label: {
            VStack(spacing: 0) {
                NoopKitVessel(recipe: recipe, fill: values.fill(circle), color: recipe.color(circle, values), target: target)
                    .overlay {
                        NoopOutlineFigure(text: text ?? "—", size: 36).noopKitOnGlass(recipe).padding(.horizontal, NoopSpace.xs)
                    }
                    .frame(maxWidth: 110).padding(.horizontal, NoopSpace.xs)
                ViewThatFits(in: .horizontal) {
                    Text(verbatim: NoopRingLabel.text(circle.title).noopCaps).noopCapsTracking(1.8)
                    Text(verbatim: NoopRingLabel.text(circle.title)).minimumScaleFactor(0.65)
                }
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).lineLimit(1).foregroundStyle(recipe.letters)
                .padding(.top, 14)
                Text(verbatim: fact ?? " ").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium)).monospacedDigit()
                    .foregroundStyle(NoopHTMLColor.ink).lineLimit(1).minimumScaleFactor(0.7)
                    .padding(.top, 5).padding(.horizontal, 2)
            }
            .frame(maxWidth: .infinity, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text(verbatim: circle.name))
        .accessibilityValue(Text(verbatim: [NoopOutlineHeader.spoken(circle, text, circle == .recovery ? "%" : "", target: target), word,
                                            circle == .strain || text == nil ? nil : fact, past(circle)].compactMap { $0 }.joined(separator: ", ")))
    }
}

/// What `NoopKitHero` shows, on the open page: the large glass at the left and the words at its right.
struct NoopKitGlassHero: View {
    let recipe: NoopThemeRecipe
    let score: NoopHeroScore
    let title: String
    let color: Color?
    let band: String?
    let details: [NoopOutlineHero.Detail]

    /// The result in a few words: how long the night was, the band of recovery, or where strain stands to its target.
    private var headline: String? {
        guard score.text != nil else { return nil }
        switch score.kind {
        case .sleep: return details.first { $0.title == "Asleep" }?.figure.map { String(localized: "\($0) asleep") }
        case .recovery: return band
        case .strain:
            guard let target = score.target else { return nil }
            return score.fill > target.upperBound ? String(localized: "Past target") : score.fill >= target.lowerBound ? String(localized: "On target") : nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.l) {
            HStack(spacing: NoopSpace.xl) {
                NoopKitVessel(recipe: recipe, fill: score.fill, color: color, target: score.target)
                    .overlay {
                        NoopOutlineFigure(text: score.text ?? "—", size: 58).noopKitOnGlass(recipe).padding(.horizontal, NoopSpace.m)
                    }
                    .frame(width: CGFloat(recipe.ring.page), height: CGFloat(recipe.ring.page))
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: (headline == nil ? title.noopLocalized : score.kind.outOf).noopCaps).noopCapsTracking(1.8)
                        .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).foregroundStyle(NoopHTMLColor.inkSoft)
                    if let headline {
                        Text(verbatim: headline).font(NoopKitSerif.title(27)).foregroundStyle(recipe.letters)
                            .lineLimit(2).minimumScaleFactor(0.6)
                    }
                    if let aim = score.targetText {
                        HStack(spacing: NoopSpace.xs) {
                            Capsule().fill(recipe.letters).frame(width: 4, height: 16).accessibilityHidden(true)
                            Text("Target \(aim)").font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).monospacedDigit().foregroundStyle(NoopHTMLColor.ink)
                                .lineLimit(2).minimumScaleFactor(0.7)
                        }
                        .padding(.top, 3)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, NoopSpace.s).padding(.vertical, NoopSpace.s)
            if !details.isEmpty { NoopKitFacts(recipe: recipe, facts: details.map { ($0.title.noopLocalized, $0.figure) }) }
        }
        .frame(maxWidth: .infinity)
    }
}

/// A row of small figures, each under its name, on a card.
struct NoopKitFacts: View {
    let recipe: NoopThemeRecipe
    let facts: [(name: String, figure: String?)]

    var body: some View {
        HStack(alignment: .top, spacing: NoopSpace.xs) {
            ForEach(facts, id: \.name) { fact in
                VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                    Text(verbatim: fact.name.noopCaps).noopCapsTracking(1.2).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                        .foregroundStyle(recipe.quiet).lineLimit(2).minimumScaleFactor(0.7)
                    NoopOutlineFigure(text: fact.figure ?? "—", size: 23, unitColor: recipe.quiet).foregroundStyle(fact.figure == nil ? recipe.quiet : recipe.letters)
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .padding(NoopSpace.m)
        .background { NoopKitSurface(recipe: recipe) }
    }
}
