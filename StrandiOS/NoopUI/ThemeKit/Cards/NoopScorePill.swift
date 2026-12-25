import SwiftUI

// MARK: - The pill of scores
//
// Today's three circles in one line at the top, once the rings have scrolled away. Only the pill reads that it is time:
// the page behind it is not drawn again.

@MainActor @Observable final class NoopScorePillState {
    /// The rings' foot has passed under the pill.
    var ringsPassed = false
}

struct NoopScorePill: View {
    /// Not a card, so it is on no page's list: this only ties it to its theme.
    static let section = NoopPageSection(id: "score-pill", title: "Scores", detail: "", topic: .headers, theme: NoopThemeRecipe.flare.id)
    static let height: CGFloat = 46

    /// Whether the rings are gone from sight: their foot is above the pill's own.
    nonisolated static func passed(ringsFoot: CGFloat, top: CGFloat) -> Bool { ringsFoot < top + height }

    let values: NoopRingValues
    @Environment(\.noopKit) private var kit

    var body: some View {
        let look = kit ?? .aura
        ViewThatFits(in: .horizontal) {
            row(look, names: true)
            row(look, names: false)
        }
        .padding(.horizontal, NoopSpace.m)
        .frame(minHeight: Self.height)
        .background(Color(hex: 0x1E1E20).opacity(0.94), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.75))
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: values.accessibilityText))
    }

    private func row(_ look: NoopThemeRecipe, names: Bool) -> some View {
        HStack(spacing: NoopSpace.m) {
            ForEach([NoopRingMetric.sleep, .recovery, .strain], id: \.self) { score(look, values.circles[$0], names) }
        }
    }

    private func score(_ look: NoopThemeRecipe, _ circle: NoopCircle, _ named: Bool) -> some View {
        HStack(spacing: 6) {
            Circle().fill(look.color(circle, values) ?? look.quiet).frame(width: 9, height: 9)
            Text(verbatim: values.short(circle) ?? "—").font(.system(.body, design: .rounded, weight: .bold)).monospacedDigit().foregroundStyle(NoopHTMLColor.ink)
            if named { Text(verbatim: circle.title.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(Color(hex: 0xC2C2CA)) }
        }
        .lineLimit(1).fixedSize()
    }
}

/// On the rings: tells the pill when their foot passes under it, and nothing in between.
struct NoopScorePillWatch: ViewModifier {
    let state: NoopScorePillState

    func body(content: Content) -> some View {
        let top = NoopScorePillLayer.top
        content.onGeometryChange(for: Bool.self) { NoopScorePill.passed(ringsFoot: $0.frame(in: .global).maxY, top: top) } action: { state.ringsPassed = $0 }
    }
}

/// The pill over Today. It alone reads the state, so its coming and going draws nothing but itself.
struct NoopScorePillLayer: View {
    let state: NoopScorePillState
    let values: NoopRingValues
    let editing: NoopPageEditing
    let navigation: NoopNavigation
    let shownRoute: NoopRoute?
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop

    static var top: CGFloat { max(NoopWindow.statusInset, 20) + 6 }

    var body: some View {
        if let recipe = theme.recipe, NoopThemeCards.shows(NoopScorePill.section) {
            let shown = state.ringsPassed && !editing.active && !(navigation.overviewPresented && (shownRoute ?? navigation.route) == .today)
            ZStack {
                if shown { NoopScorePill(values: values).noopKit(recipe, .neutral).transition(.opacity) }
            }
            .noopAnimation(NoopMotion.fade, value: shown)
            .padding(.top, Self.top)
            .allowsHitTesting(false)
        }
    }
}
