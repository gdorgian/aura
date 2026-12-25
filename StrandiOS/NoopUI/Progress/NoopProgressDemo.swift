#if os(iOS) && DEBUG
import SwiftUI
import StrandFitness

/// Debug only: fixed Progress states for screenshots, built with the real engine and never saved.
///
/// - `--noop-progress-demo empty|one|full`: every Progress view (hub, Today card, strips) reads this state instead
///   of the stores. Empty is a first launch; one is the morning after the first night; full is a year in.
/// - `--noop-reward-reveal common|rare|epic|legendary`: the chest of that tier opens on a look of that rarity,
///   full screen, with no chest opened or marked in the store.
enum NoopProgressDemo {
    @MainActor static let snapshot: NoopProgressSnapshot? = {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--noop-progress-demo") else { return nil }
        switch i + 1 < args.count ? args[i + 1] : "full" {
        case "empty": return NoopProgressSnapshot(trophies: [], streak: 0, best: 0, pinned: nil, waiting: [], loaded: true)
        case "one": return one
        default: return full
        }
    }()

    private static let cal = Calendar.current

    /// `n` events, one a day, ending yesterday; `amount` each.
    private static func days(_ n: Int, amount: Double = 1) -> [TrophyEvent] {
        let start = cal.startOfDay(for: Date())
        return (0..<n).compactMap { k in cal.date(byAdding: .day, value: -(n - k), to: start).map { TrophyEvent(date: $0, amount: amount) } }
    }

    private static func progress(_ counts: [String: [TrophyEvent]]) -> [TrophyProgress] {
        TrophyCatalog.all.filter { $0.family != .fitness || counts[$0.id] != nil }
            .map { TrophyEngine.progress($0, events: counts[$0.id] ?? [], calendar: cal) }
    }

    /// The morning after the first night: First Night held, everything else at its start.
    private static var one: NoopProgressSnapshot {
        NoopProgressSnapshot(trophies: progress(["first-night": days(1), "full-nights": days(1), "always-on": days(1)]),
                             streak: 1, best: 1, pinned: nil, waiting: [], loaded: true)
    }

    /// About a year in: a few Tier IIs, Full Nights two nights short of Tier II, a rare one held, two chests waiting.
    private static var full: NoopProgressSnapshot {
        let trophies = progress([
            "show-up": days(160), "iron-diary": days(104), "tonnage": days(60, amount: 2_100), "long-road": days(90, amount: 4),
            "big-days": days(22), "green-days": days(26), "bounce-back": days(4), "full-nights": days(148), "clockwork": days(18),
            "always-on": [TrophyEvent(date: Date().addingTimeInterval(-86_400), amount: 41)], "rhythm": days(6),
            "field-notes": days(35), "new-best": days(31), "first-night": days(1), "first-light": days(1), "day-one": days(1),
            "dialled-in": days(14), "full-charge": days(1),
        ])
        let now = Date()
        return NoopProgressSnapshot(trophies: trophies, streak: 23, best: 41, pinned: nil,
                                    waiting: [RewardChest(id: "tr-full-nights.2", tier: .rare, reason: "Full Nights Tier II", earnedAt: now),
                                              RewardChest(id: "tr-iron-diary.3", tier: .epic, reason: "Iron Diary Gold", earnedAt: now)],
                                    rewardsWaiting: 2,
                                    loaded: true)
    }

    // MARK: Reveal

    @MainActor static var revealRequested: AnyView? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--noop-reward-reveal") else { return nil }
        let name = i + 1 < args.count ? args[i + 1] : "legendary"
        let tier = RewardChest.Tier.allCases.first { "\($0)" == name } ?? .legendary
        var view = NoopChestOpenView(chest: RewardChest(id: "demo-reveal-\(name)", tier: tier, reason: "A 30-day streak", earnedAt: Date())) {}
        view.preset = .item(presetItem(tier))
        return AnyView(view.preferredColorScheme(.dark))
    }

    /// The first look of a rarity: an orb, icon, outfit or widget, else a flame.
    @MainActor static func presetItem(_ tier: RewardChest.Tier) -> String {
        NoopCollectible.all.first { $0.rarity == tier && $0.kind != .widget }?.id
            ?? NoopFlameSkin.catalog.first { $0.rarity == tier }?.id ?? NoopFlameSkin.catalog[0].id
    }
}
#endif
