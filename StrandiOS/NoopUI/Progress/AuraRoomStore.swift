#if os(iOS)
import Foundation
import Observation
import StrandFitness

/// The backgrounds, and the gifts whose content the wearer chooses. A choice stays until it is claimed; closing the
/// sheet never consumes a gift. `AuraRewards` joins it with the chests in `NoopGoalsStore`.
@MainActor @Observable final class AuraRoomStore {
    static let shared = AuraRoomStore()
    nonisolated static let key = "noop.trophyRoom.v1"
    nonisolated static let scenes = ["reef", "frost", "ridge", "studio", "pines", "lights", "garden", "court"]
    /// One a season, for the first focus finished in it. They are not among the eight a chest offers.
    nonisolated static let seasonScenes = ["winter", "spring", "summer", "autumn"]

    /// The painting a saved id stands for. Until 12.5 a season's gift was saved under its medal ("season-2027-1"), and a
    /// weekly chest with nothing new gave a numbered copy ("edition-focus-12-reef"). Saved data keeps those ids.
    nonisolated static func painting(_ id: String) -> String {
        if id.hasPrefix("edition-") { return id.hasSuffix("-reef") ? "reef" : "frost" }
        if let (_, season) = SeasonMedal.parse(id) { return seasonScenes[season.rawValue - 1] }
        return id
    }

    nonisolated static func isBackground(_ id: String) -> Bool {
        let scene = painting(id)
        return scenes.contains(scene) || seasonScenes.contains(scene) || AuraPremium.scenes.contains(scene)
    }

    struct Gift: Identifiable, Codable, Equatable, Sendable {
        enum Kind: String, Codable { case first, weekly, season }
        let id: String
        let kind: Kind
        var options: [String]
        var opened = false
        /// What was chosen; empty when it was opened with every look already owned.
        var claimed: String?
        /// Kept from 12.5 on; nil for a choice made before.
        var claimedAt: Date?
    }

    /// A look chosen from a gift, and when.
    struct Claim: Equatable {
        let look: String
        let at: Date?
    }

    private struct Saved: Codable, Equatable {
        var owned = Set<String>()
        /// What the Trophy Room was painted with until 12.5. Nothing reads it now; a saved one is kept.
        var scene = ""
        /// The background on Today, by its owner's choice; nil until one is chosen.
        var today: String?
        /// The medal the Trophy Room showed until 12.5. Nothing reads it now; a saved one is kept.
        var displayed: String?
        var gifts = [Gift]()
        /// The premium looks picked and won; nil until the first pick.
        var premium: LookChallenge.State?
        /// The strap's weave, by its owner's choice.
        var strap: String?
    }

    private let defaults: UserDefaults
    private var state: Saved
    /// The won background on Today; empty for none.
    var equipped: String { Self.painting(state.today ?? "") }
    var owned: [String] { [""] + ownedScenes.sorted() }
    /// The weave the strap is drawn in; empty for its own.
    var strap: String { state.strap ?? "" }
    var premium: LookChallenge.State { state.premium ?? LookChallenge.State() }
    /// Won by healthy days and not opened yet, the first won first.
    var premiumWaiting: [PremiumLook] {
        guard let wins = state.premium?.wins else { return [] }
        return AuraPremium.catalog.filter { wins[$0.id] != nil && !state.owned.contains($0.id) }
            .sorted { (wins[$0.id]?.at ?? .distantPast) < (wins[$1.id]?.at ?? .distantPast) }
    }
    var pending: [Gift] { state.gifts.filter { $0.claimed == nil } }
    /// Looks other than a background chosen from a gift. The goals store keeps them; it grants again any it misses.
    var claimedLooks: [String] { state.gifts.compactMap(\.claimed).filter { !$0.isEmpty && !Self.isBackground($0) } }

    var claims: [Claim] { state.gifts.compactMap { gift in gift.claimed.flatMap { $0.isEmpty ? nil : Claim(look: $0, at: gift.claimedAt) } }
        + premium.wins.filter { state.owned.contains($0.key) }.sorted { $0.key < $1.key }.map { Claim(look: $0.key, at: $0.value.at) } }

    /// Every look kept here: the backgrounds, and the premium looks of any kind.
    private var ownedScenes: Set<String> { Set(state.owned.map(Self.painting)) }
    private var freeScenes: [String] {
        let owned = ownedScenes
        return Self.scenes.filter { !owned.contains($0) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        state = Self.decode(defaults.data(forKey: Self.key)) ?? Saved()
    }

    private nonisolated static func decode(_ data: Data?) -> Saved? {
        data.flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
    }

    nonisolated static func merged(phone: Data?, backup: Data) -> Data? {
        guard let incoming = decode(backup) else { return nil }
        guard var result = decode(phone) else { return backup }
        result.owned.formUnion(incoming.owned)
        if let theirs = incoming.premium { result.premium = result.premium.map { LookChallenge.merged($0, theirs) } ?? theirs }
        for gift in incoming.gifts {
            if let i = result.gifts.firstIndex(where: { $0.id == gift.id }) {
                if result.gifts[i].claimed == nil && gift.claimed != nil { result.gifts[i] = gift }
                if gift.opened { result.gifts[i].opened = true }
            } else { result.gifts.append(gift) }
        }
        return try? JSONEncoder().encode(result)
    }

    private func commit(_ edit: (inout Saved) -> Void) {
        guard defaults !== UserDefaults.standard || !LiveStoreReplacement.landed else { return }
        var update = state
        edit(&update)
        guard update != state, let data = try? JSONEncoder().encode(update) else { return }
        defaults.set(data, forKey: Self.key)
        state = update
    }

    func grantFirstBackground(privateSource: Bool) {
        // No source, sport or date is stored. First-choice gifts only appear on You.
        grant(id: "first", kind: .first)
    }

    func grantWeeklyChest(id: String) { grant(id: id, kind: .weekly) }
    func grantSeasonalGift(id: String) {
        guard SeasonMedal.parse(id) != nil else { return }
        grant(id: id, kind: .season)
    }

    private func grant(id: String, kind: Gift.Kind) {
        guard !state.gifts.contains(where: { $0.id == id }) else { return }
        let options: [String]
        switch kind {
        case .first: options = freeScenes
        case .season: options = [Self.painting(id)]
        case .weekly: options = pair(for: Gift(id: id, kind: kind, options: []), others: [])
        }
        commit { $0.gifts.append(Gift(id: id, kind: kind, options: options)) }
    }

    /// What a waiting gift offers now, with what was won meanwhile taken out. `others` are the looks a chest may still
    /// give, for when the backgrounds run out. Empty when nothing is left at all.
    func options(for gift: Gift, others: [String] = []) -> [String] {
        guard let stored = pending.first(where: { $0.id == gift.id }) else { return [] }
        let free = freeScenes
        switch stored.kind {
        case .first where !free.isEmpty: return free
        case .season where !ownedScenes.contains(Self.painting(stored.id)): return [Self.painting(stored.id)]
        default: return pair(for: stored, others: others)
        }
    }

    /// Two to choose from: new backgrounds, and other looks only where fewer than two are left. In each, what the gift
    /// already showed comes first, and what waits on another gift last.
    private func pair(for gift: Gift, others: [String]) -> [String] {
        let reserved = Set(pending.filter { $0.id != gift.id && $0.kind == .weekly }.flatMap(\.options))
        func order(_ pool: [String]) -> [String] {
            let shown = gift.options.filter(pool.contains)
            let rest = pool.filter { !shown.contains($0) }
            return shown + rest.filter { !reserved.contains($0) } + rest.filter(reserved.contains)
        }
        // Each gift starts at its own place in the looks, so two gifts differ and one never changes between visits.
        let start = others.isEmpty ? 0 : gift.id.utf8.reduce(0) { ($0 * 31 + Int($1)) % others.count }
        return Array((order(freeScenes) + order(Array(others[start...] + others[..<start]))).prefix(2))
    }

    /// Opens a gift and returns its choices, kept from now on. With nothing left it counts as opened and is done.
    @discardableResult
    func open(_ id: String, others: [String] = []) -> [String] {
        guard let i = state.gifts.firstIndex(where: { $0.id == id && $0.claimed == nil }) else { return [] }
        let options = options(for: state.gifts[i], others: others)
        commit {
            $0.gifts[i].opened = true
            $0.gifts[i].options = options
            if options.isEmpty { $0.gifts[i].claimed = "" }
        }
        return options
    }

    /// Takes one of an opened gift's choices, once. A look other than a background is only written down here:
    /// `AuraRewards.claim` gives it.
    @discardableResult
    func claim(_ gift: Gift, choice: String, others: [String] = [], equip: Bool) -> Bool {
        guard let i = state.gifts.firstIndex(where: { $0.id == gift.id }),
              state.gifts[i].opened, options(for: gift, others: others).contains(choice) else { return false }
        commit {
            $0.gifts[i].claimed = choice
            $0.gifts[i].claimedAt = Date()
            guard Self.isBackground(choice) else { return }
            $0.owned.insert(choice)
            if equip { $0.today = choice }
        }
        return state.gifts[i].claimed == choice
    }

    func equip(_ scene: String) {
        guard scene.isEmpty || (Self.isBackground(scene) && ownedScenes.contains(scene)) else { return }
        commit { $0.today = scene }
    }

    // MARK: Premium looks

    func savePremium(_ new: LookChallenge.State) {
        guard new != premium else { return }
        commit { $0.premium = new }
    }

    /// Opens a premium look that was won; it is owned from then on.
    @discardableResult
    func openPremium(_ id: String) -> Bool {
        guard state.premium?.wins[id] != nil else { return false }
        commit { $0.owned.insert(id) }
        return state.owned.contains(id)
    }

    func wear(strap: String) {
        guard strap.isEmpty || state.owned.contains(strap) else { return }
        commit { $0.strap = strap }
    }
}
#endif
