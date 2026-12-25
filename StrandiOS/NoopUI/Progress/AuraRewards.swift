#if os(iOS)
import Foundation
import StrandFitness

/// Everything won and everything waiting, over the two records that keep it: the chests whose content is drawn
/// (`NoopGoalsStore`) and the gifts whose content is chosen (`AuraRoomStore`). One count, one owned list, one way to
/// open. Both records keep their own saved format and ids.
@MainActor final class AuraRewards {
    static let shared = AuraRewards(goals: .shared, room: .shared)

    let goals: NoopGoalsStore
    let room: AuraRoomStore

    init(goals: NoopGoalsStore, room: AuraRoomStore) {
        self.goals = goals
        self.room = room
    }

    enum Waiting: Identifiable, Equatable {
        case chest(RewardChest)
        case gift(AuraRoomStore.Gift)
        /// Won by healthy days (`AuraPremium`).
        case premium(PremiumLook)

        var id: String {
            switch self {
            case let .chest(chest): chest.id
            case let .gift(gift): gift.id
            case let .premium(look): "premium-\(look.id)"
            }
        }
    }

    enum Opened: Equatable {
        /// Drawn, and already kept.
        case reward(Reward)
        /// One of these is the wearer's to take with `claim`.
        case choice([String])
    }

    /// What can be opened now: premium looks first, then chests.
    var waiting: [Waiting] { room.premiumWaiting.map(Waiting.premium) + goals.unopened.map(Waiting.chest) + room.pending.map(Waiting.gift) }
    var waitingCount: Int { room.premiumWaiting.count + goals.unopened.count + room.pending.count }

    /// Every look won, by id: flames, icons, outfits, widgets and orbs, then backgrounds.
    var owned: [String] { goals.owned + room.owned.filter { !$0.isEmpty } }

    /// Looks a chest can still give, by id.
    private var others: [String] {
        let owned = Set(goals.owned)
        return NoopGoalsStore.chestCatalog.map(\.id).filter { !owned.contains($0) }
    }

    /// Looks owned out of those everyone can win at any time: what chests hold and the eight backgrounds.
    var tally: (have: Int, of: Int) {
        let all = NoopGoalsStore.chestCatalog.map(\.id) + AuraRoomStore.scenes
        return (all.filter(Set(owned).contains).count, all.count)
    }

    /// The title of a chest with nothing left in it.
    var nothingLeftTitle: String {
        let (have, of) = tally
        let premium = AuraPremium.catalog.allSatisfy { room.owned.contains($0.id) }
        return have == of && premium ? String(localized: "You have every look") : String(localized: "You have every look a chest can hold")
    }

    func options(for gift: AuraRoomStore.Gift) -> [String] { room.options(for: gift, others: others) }

    /// The one way to open. A chest gives the same reward however often it is asked; a gift with nothing left to
    /// choose is `.nothingLeft`. nil for an id that is not waiting.
    @discardableResult
    func open(_ id: String) -> Opened? {
        if let reward = goals.open(id) { return .reward(reward) }
        if let won = room.premiumWaiting.first(where: { Waiting.premium($0).id == id }) {
            return room.openPremium(won.id) ? .reward(.item(won.id)) : nil
        }
        guard room.pending.contains(where: { $0.id == id }) else { return nil }
        let options = room.open(id, others: others)
        return options.isEmpty ? .reward(.nothingLeft) : .choice(options)
    }

    /// Takes a gift's choice, once. The room's record goes first: stopped in between, `NoopGoalsStore` grants the look
    /// from it on the next launch.
    @discardableResult
    func claim(_ gift: AuraRoomStore.Gift, choice: String, equip: Bool) -> Bool {
        guard room.claim(gift, choice: choice, others: others, equip: equip) else { return false }
        if !AuraRoomStore.isBackground(choice) {
            goals.grant([choice])
            if equip { NoopUnlock.named(choice)?.equip() }
            // A widget just won should unlock now, not at the next publish.
            NoopCompanionPublish.publish(trainedToday: false)
        }
        return true
    }
}

extension Reward {
    /// A chest opened with every look owned and the freeze bank full.
    static let nothingLeft = Reward.freeze(0)
}
#endif
