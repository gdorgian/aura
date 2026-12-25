#if os(iOS)
import SwiftUI
import StrandFitness

// NoopNextUp — on Goals: the one thing to do next, with a small button, and up to two things after it. A waiting
// chest first, then the closest quest and goal, then the days to the wear streak's next chest. With nothing left,
// it says so.

enum NoopNextUp {
    enum Item: Identifiable, Equatable {
        case chest(RewardChest, waiting: Int)
        case quest(NoopGoalsStore.QuestReading)
        case goal(NoopGoalsStore.GoalReading)
        case nextChest(days: Int)

        var id: String {
            switch self {
            case let .chest(c, _): "chest-\(c.id)"
            case let .quest(q): "quest-\(q.id)"
            case let .goal(g): "goal-\(g.id)"
            case .nextChest: "next-chest"
            }
        }

        /// The Fitness card already says how today stands and shows the goals; only a chest to open is news there.
        var showsOnFitness: Bool {
            if case .chest = self { return true }
            return false
        }
    }

    /// At most three, in the order they matter. `chestIn` is the days to the wear streak's next chest.
    static func items(unopened: [RewardChest], quests: [NoopGoalsStore.QuestReading], goals: [NoopGoalsStore.GoalReading],
                      chestIn: Int?) -> [Item] {
        var out: [Item] = []
        if let first = unopened.first { out.append(.chest(first, waiting: unopened.count)) }
        // The closest: furthest along, the earlier one on a tie.
        if let q = quests.filter({ !$0.complete }).max(by: { $0.fraction < $1.fraction }) { out.append(.quest(q)) }
        if let g = goals.filter({ !$0.progress.complete }).max(by: { $0.progress.fraction < $1.progress.fraction }) {
            out.append(.goal(g))
        }
        if let chestIn, chestIn > 0 { out.append(.nextChest(days: chestIn)) }
        return Array(out.prefix(3))
    }

    @MainActor static func items(_ store: NoopGoalsStore) -> [Item] {
        items(unopened: store.unopened, quests: store.quests, goals: store.readings, chestIn: NoopProgressStore.shared.nextChest?.days)
    }

    /// The words for an item, as one line.
    @MainActor static func line(_ item: Item) -> String {
        switch item {
        case let .chest(c, _): String(localized: "Your \(c.tier.label.lowercased()) chest is waiting")
        case let .quest(q): NoopQuestText.title(q.quest)
        case let .goal(g): goalLine(g)
        case let .nextChest(days): days == 1 ? String(localized: "1 day to your next chest") : String(localized: "\(days) days to your next chest")
        }
    }

    private static func goalLine(_ g: NoopGoalsStore.GoalReading) -> String {
        let left = NoopGoalsText.amount(g.progress.remaining, g.goal.metric)
        switch g.goal.period {
        case .week: return String(localized: "\(left) to your week")
        case .month: return String(localized: "\(left) to your month")
        case .year: return String(localized: "\(left) to your year")
        }
    }
}

struct NoopNextUpSection: View {
    private let store = NoopGoalsStore.shared
    @State private var opening: RewardChest?

    var body: some View {
        let items = NoopNextUp.items(store)
        VStack(alignment: .leading, spacing: NoopSpace.xs) {
            NoopSectionHeader("Next up")
            VStack(spacing: 0) {
                if let first = items.first {
                    lead(first)
                    ForEach(items.dropFirst()) { item in
                        Divider().overlay(NoopHTMLColor.border).padding(.leading, 52)
                        then(item)
                    }
                } else {
                    allDone
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 4)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
            .noopAnimation(NoopMotion.swap, value: items.map(\.id))
        }
        .fullScreenCover(item: $opening) { c in
            NoopRewardsCover(first: .chest(c)) { opening = nil }
        }
    }

    /// The first thing: bigger, with its button when there is something to press.
    private func lead(_ item: NoopNextUp.Item) -> some View {
        HStack(spacing: 12) {
            icon(item, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(NoopNextUp.line(item))
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let sub = subline(item) {
                    Text(sub).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 6)
            if case let .chest(c, _) = item {
                NoopActionButton(title: "Open", size: .small, fullWidth: false) { opening = c }
                    .accessibilityLabel("Open your \(c.tier.label.lowercased()) chest")
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
    }

    private func then(_ item: NoopNextUp.Item) -> some View {
        HStack(spacing: 12) {
            icon(item, size: 28).frame(width: 40)
            Text(NoopNextUp.line(item))
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    private var allDone: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundStyle(NoopHTMLColor.green)
                .frame(width: 40, height: 40).background(NoopHTMLColor.green.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text("All done for today").font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Text("Nothing is waiting for you.").font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private func subline(_ item: NoopNextUp.Item) -> String? {
        switch item {
        case let .chest(_, waiting): waiting > 1 ? String(localized: "\(waiting) chests to open") : nil
        case let .quest(q): NoopQuestText.status(q)
        case let .goal(g): NoopGoalsText.title(g.goal)
        case .nextChest: nil
        }
    }

    @ViewBuilder private func icon(_ item: NoopNextUp.Item, size: CGFloat) -> some View {
        switch item {
        case let .chest(chest, _):
            NoopChestArt(tier: chest.tier, size: size * 1.1, waiting: true).frame(width: size, height: size)
        case let .quest(q):
            disc(NoopQuestText.symbol(q.quest.area), NoopQuestText.colour(q.quest.tier), size)
        case let .goal(g):
            NoopGoalSportDisc(sport: g.goal.sport, tone: NoopHTMLColor.warm, size: size)
        case .nextChest:
            NoopChestArt(tier: .common, size: size).frame(width: size, height: size).opacity(0.7)
        }
    }

    private func disc(_ symbol: String, _ tone: Color, _ size: CGFloat) -> some View {
        Image(systemName: symbol).font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(tone)
            .frame(width: size, height: size).background(tone.opacity(0.14), in: Circle())
            .accessibilityHidden(true)
    }
}
#endif
