#if os(iOS)
import StrandAnalytics
import StrandFitness
import SwiftUI

/// You: who you are, the devices you wear, the streak with this week's challenge, and what you have
/// won. One page for what the Profile sheet, the strap page and Progress each held a part of. Every card follows the
/// picked theme; a theme never changes which cards there are.
struct NoopYouPage: View {
    var navigation: NoopNavigation
    let agesStore: NoopAgesStore
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    @Environment(AppModel.self) private var model

    var body: some View {
        NoopScreen(topInset: 56, columns: true) {
            // Open, the iPhone Duo keeps the wearer, the devices, the streak and the trophies before the fold and the looks after it.
            NoopSpreadStack(spacing: NoopSpace.cardGap) {
                NoopBackHeader(label: navigation.previousScreenTitle ?? "Today", title: "You") { navigation.back(or: .today) }
                    .padding(.bottom, -NoopSpace.xs)
                NoopYouHeader(navigation: navigation, agesStore: agesStore)
                    .padding(.bottom, NoopSpace.xxs)
                NoopYouDevices(navigation: navigation).noopThemeCards(theme, .body, neon: .vitals)
                NoopYouStreakSlot().noopThemeCards(theme, .move, neon: .energy)
                NoopYouTrophiesCard(navigation: navigation).noopThemeCards(theme, .energy, neon: .journal)
            } content: {
                NoopYouHighlightsCard(navigation: navigation).noopThemeCards(theme, .energy, neon: .workout)
                NoopYouMomentsCard().noopThemeCards(theme, .night, neon: .bedtime)
                NoopYouLooksCard(navigation: navigation).noopThemeCards(theme, .night, neon: .bedtime)
            }
        }
        .sheet(isPresented: Bindable(navigation).profileSheetPresented, onDismiss: {
            // A date of birth edited here rewrites the saved weekly age rows now, not at the next backstop tick.
            Task { await model.intelligence.runWeeklyAgeRowsIfNeeded() }
        }) { NoopYourDetailsSheet(navigation: navigation).noopSheet([.large]) }
    }
}

/// The streak card with what it opens, on its own so a sheet redraws none of the page.
private struct NoopYouStreakSlot: View {
    @State private var sheet: Sheet?
    @State private var reward: AuraRewards.Waiting?

    private enum Sheet: String, Identifiable {
        case menu, challenge
        var id: String { rawValue }
    }

    var body: some View {
        NoopYouStreakCard(openMenu: { sheet = .menu }, openChallenge: { sheet = .challenge }, openReward: { reward = $0 })
            .sheet(item: $sheet) { which in
                switch which {
                case .menu: NoopYouStreakMenu { sheet = nil }.noopFloatingSheet(height: 420)
                case .challenge: NoopYouChallengeSheet { sheet = nil }.noopSheet()
                }
            }
            .fullScreenCover(item: $reward) { waiting in NoopRewardsCover(first: waiting) { reward = nil } }
    }
}

/// A row that becomes a column at the accessibility text sizes, where a word no longer fits beside its neighbour.
struct NoopYouRow<Content: View>: View {
    var spacing: CGFloat = NoopSpace.s
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
            : AnyLayout(HStackLayout(alignment: .center, spacing: spacing))
        layout { content }
    }
}

/// A card that is one line with an arrow.
struct NoopYouLinkCard: View {
    let title: String
    var symbol: String?
    var value: String?
    let open: () -> Void

    var body: some View {
        HStack(spacing: NoopSpace.xs) {
            if let symbol { Image(systemName: symbol).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy) }
            Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
            Spacer(minLength: NoopSpace.xs)
            if let value {
                Text(verbatim: value).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            }
            NoopChevron()
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .frame(maxWidth: .infinity, minHeight: 60)
        .modifier(NoopStackSurface(radius: NoopRadius.panel))
        .noopPressableCard(open)
        .accessibilityElement(children: .combine)
    }
}
#endif
