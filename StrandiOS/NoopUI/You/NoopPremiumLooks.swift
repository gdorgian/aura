#if os(iOS)
import StrandFitness
import SwiftUI

/// What a premium look asks and how far it is, in the wearer's words.
enum NoopPremiumWords {
    static func path(_ path: LookChallenge.Path) -> String {
        switch path {
        case .active: String(localized: "Active days")
        case .sleep: String(localized: "Good nights")
        case .recovery: String(localized: "Recovered days")
        }
    }

    private static func night(_ minutes: Double) -> String {
        NoopGoalsText.amount(minutes * 60, .time)
    }

    static func ask(_ plan: LookChallenge.Plan, _ path: LookChallenge.Path) -> String {
        let most = String(localized: "Up to \(plan.perWeek) a week count.")
        let ask = switch path {
        case .active: String(localized: "\(plan.days) days with \(Int(plan.bar)) minutes of any sport.")
        case .sleep: String(localized: "\(plan.days) nights of \(night(plan.bar)) or more.")
        case .recovery: String(localized: "\(plan.days) mornings at \(Int(plan.bar.rounded()))% recovery or more, or rest after a low one.")
        }
        return "\(ask) \(most)"
    }

    static func left(_ progress: LookChallenge.Progress) -> String {
        progress.remaining == 1 ? String(localized: "One more day") : String(localized: "\(progress.remaining) more days")
    }

    /// The next step. A full week says so, so nobody trains for a day that will not count.
    static func next(_ progress: LookChallenge.Progress, plan: LookChallenge.Plan?, week: Int) -> String {
        if week >= progress.perWeek { return String(localized: "This week is full. The next day counts from Monday.") }
        switch progress.path {
        case .active: return String(localized: "Next: 20 minutes of any sport.")
        case .sleep: return plan.map { String(localized: "Next: a night of \(night($0.bar)) or more.") } ?? path(.sleep)
        case .recovery: return String(localized: "Next: a recovered morning, or rest after a low one.")
        }
    }
}

/// A thin line that fills, as quiet as the text under it.
struct NoopPremiumLine: View {
    let fraction: Double

    var body: some View {
        Capsule().fill(.white.opacity(0.14))
            .overlay(alignment: .leading) {
                GeometryReader { space in
                    Capsule().fill(NoopYouGold.ink).frame(width: max(fraction > 0 ? 4 : 0, space.size.width * min(1, fraction)))
                }
            }
            .frame(height: 4).accessibilityHidden(true)
    }
}

/// The premium looks at the top of the Looks page, in full colour with a small lock: each one can be picked.
struct NoopPremiumCard: View {
    let items: [NoopYouLooks.Item]
    let open: (NoopYouLooks.Item) -> Void
    private let premium = AuraPremium.shared
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                Text("Premium").font(NoopHTMLFont.outfit(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: line).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: NoopSpace.xs, alignment: .top), count: typeSize.isAccessibilitySize ? 1 : 2),
                      spacing: NoopSpace.s) {
                ForEach(items) { tile($0) }
            }
        }
        .padding(NoopSpace.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(NoopStackSurface(radius: NoopRadius.panel))
    }

    private var line: String {
        guard let active = premium.active, let look = NoopLook.named(active.look) else {
            if !AuraRoomStore.shared.premiumWaiting.isEmpty { return String(localized: "A chest is waiting") }
            return String(localized: "Pick one. Healthy days bring it, at your own pace.")
        }
        return "\(look.name) · \(NoopPremiumWords.left(active))"
    }

    private func tile(_ item: NoopYouLooks.Item) -> some View {
        let progress = item.owned ? nil : premium.progress.first { $0.look == item.id }
        let won = AuraRoomStore.shared.premiumWaiting.contains { $0.id == item.id }
        return Button { open(item) } label: {
            VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                NoopLookTile(look: item.look, height: 104, size: 82)
                    .overlay(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous)
                        .strokeBorder(item.inUse ? Color(hex: 0x90E9CE) : won || progress?.isActive == true ? NoopYouGold.ink : .clear, lineWidth: 1.5))
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: won ? "gift.fill" : item.owned ? "checkmark" : "lock.fill").font(.system(size: 10, weight: .bold))
                            .foregroundStyle(won ? NoopYouGold.ink : .white)
                            .frame(width: 24, height: 24).background(.black.opacity(0.5), in: Circle()).padding(NoopSpace.xxs)
                            .opacity(item.owned && !item.inUse ? 0 : 1)
                    }
                    .overlay(alignment: .bottom) {
                        if let progress {
                            // The gold line has to read on a bright picture too.
                            NoopPremiumLine(fraction: progress.fraction).padding(NoopSpace.xs).padding(.top, NoopSpace.l)
                                .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
                                .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: NoopRadius.button, bottomTrailingRadius: NoopRadius.button, style: .continuous))
                        }
                    }
                Text(verbatim: item.look.name).font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                    .foregroundStyle(item.inUse ? NoopYouColor.good : NoopHTMLColor.ink).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(item.look.name), \(item.look.kindTitle)"))
        .accessibilityValue(Text(verbatim: won ? String(localized: "A chest is waiting") : item.inUse ? String(localized: "In use")
            : item.owned ? String(localized: "Owned") : [String(localized: "Locked"), progress.map(NoopPremiumWords.left)].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityAddTraits(item.inUse ? [.isButton, .isSelected] : .isButton)
    }
}

/// In a locked premium look's sheet: the three ways to it, what the chosen one asks and how far the wearer is.
struct NoopPremiumAsk: View {
    let look: PremiumLook
    @Binding var path: LookChallenge.Path
    private let premium = AuraPremium.shared

    var body: some View {
        let progress = premium.progress.first { $0.look == look.id }
        let plan = premium.plan(look, path: path)
        VStack(spacing: NoopSpace.s) {
            NoopTabs(options: LookChallenge.Path.allCases.map { (NoopPremiumWords.path($0), $0) }, selection: $path)
                .environment(\.noopAccent, .of(NoopHTMLColor.inkSoft))
            VStack(spacing: NoopSpace.xs) {
                if let progress, progress.path == path {
                    NoopPremiumLine(fraction: progress.fraction).frame(maxWidth: 220)
                    Text(verbatim: NoopPremiumWords.left(progress)).font(NoopHTMLFont.outfit(NoopType.body, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    if progress.isActive {
                        Text(verbatim: NoopPremiumWords.next(progress, plan: plan, week: premium.week))
                    }
                } else if let plan {
                    Text(verbatim: NoopPremiumWords.ask(plan, path))
                    Text("A missed day costs nothing.")
                }
            }
            .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .top)
        }
    }
}
#endif
