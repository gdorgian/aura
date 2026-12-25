#if os(iOS)
import SwiftUI
import StrandAnalytics
import StrandFitness

// How a trophy is drawn and said, in one place, so You, the Today card, the strips and the detail sheet read
// the same: its medal (family silhouette, family enamel, one glyph), its count ("21 / 30"), what a tier cost
// ("500 nights of 7 h · 1 y 11 mo") and the next step ("2 nights of 7 h → Full Nights Tier II").

extension Trophy {
    /// Whose words it takes: Green Days is named by the level in a theme whose high recovery is not Aura's green.
    private var wordID: String { id == "green-days" && NoopHeroFamily.current.recipe?.scores.ownBands == true ? "green-days.level" : id }

    /// The name in the app's language. Catalog keys carry the id ("trophy.name.full-nights"), so a trophy name never
    /// takes the translation of the same English word used elsewhere; a season medal falls back to its season.
    var localizedName: String { Bundle.main.localizedString(forKey: "trophy.name.\(wordID)", value: name.noopLocalized, table: nil) }

    /// What is counted, for "Counts nights of 7 h, for life."
    var localizedUnit: String { Bundle.main.localizedString(forKey: "trophy.unit.\(wordID)", value: unit.noopLocalized, table: nil) }

    /// A count with its unit in the language's plural form: "1 night of 7 h", "500 nights of 7 h".
    func localizedCount(_ n: Int) -> String {
        let english = "%lld " + unit.replacingOccurrences(of: "%", with: "%%")
        let format = Bundle.main.localizedString(forKey: "trophy.count.\(wordID) %lld", value: english.noopLocalized, table: nil)
        return String.localizedStringWithFormat(format, n)
    }
}

enum NoopTrophyLook {
    static func shape(_ t: Trophy) -> NoopMedal.Silhouette {
        switch t.family {
        case .rare: .crystal
        case .firsts: .token
        // A one-off outside Firsts (Well Worn) is a token too: one gem, earned once.
        case _ where !t.isTiered: .token
        case .training, .fitness: .coin
        case .effort: .hexagon
        case .rest: .seal
        case .wear, .logging: .narrowSeal
        case .records: .octagon
        }
    }

    /// The family's name, on the chips over All trophies and on the trophy's own page.
    static func area(_ family: Trophy.Family) -> String {
        switch family {
        case .training: String(localized: "Training")
        case .effort: String(localized: "Effort")
        case .rest: String(localized: "Rest")
        case .wear: String(localized: "Wear")
        case .logging: String(localized: "Logging")
        case .records: String(localized: "records.best", defaultValue: "Records", comment: "Personal records: best results, not stored entries")
        case .fitness: String(localized: "Fitness")
        case .firsts: String(localized: "Firsts")
        case .rare: String(localized: "Rare")
        }
    }

    static func enamel(_ t: Trophy) -> Color {
        switch t.id {
        case "green-days", "bounce-back", "first-light", "full-charge": return Color(hex: 0x3DE6A5)
        default: break
        }
        switch t.family {
        case .training, .fitness: return NoopHTMLColor.volt
        case .effort: return Color(hex: 0xFF8A3D)
        case .rest, .firsts: return Color(hex: 0x9AA5FF)
        case .wear: return NoopHTMLColor.aqua
        case .logging: return NoopHTMLColor.warm
        case .records: return NoopHTMLColor.gold
        case .rare: return Color(hex: 0x7FC9EE)
        }
    }

    static func symbol(_ t: Trophy) -> String {
        switch SeasonMedal.parse(t.id)?.season {
        case .winter: return "snowflake"
        case .spring: return "camera.macro"
        case .summer: return "sun.max.fill"
        case .autumn: return "leaf.fill"
        case nil: break
        }
        return switch t.id {
        case "show-up": "figure.run"
        case "iron-diary": "dumbbell.fill"
        case "tonnage": "scalemass.fill"
        case "long-road": "road.lanes"
        case "wheelhouse": "bicycle"
        case "lane-lines": "figure.pool.swim"
        case "range": "circle.hexagongrid.fill"
        case "big-days": "flame.fill"
        case "green-days": "bolt.heart.fill"
        case "bounce-back": "arrow.uturn.up"
        case "full-nights": "moon.fill"
        case "clockwork": "clock.fill"
        case "always-on": "applewatch"
        case "rhythm": "metronome.fill"
        case "field-notes": "book.closed.fill"
        case "on-record": "scalemass"
        case "clear-run": "leaf.fill"
        case "new-best": "arrow.up"
        case "on-target": "target"
        case "own-weight": "figure.strengthtraining.traditional"
        case "rep-bank": "number"
        case "routine-regular": "repeat"
        case "engine": "heart.circle.fill"
        case "well-worn": "shoeprints.fill"
        case "first-night": "moon.stars.fill"
        case "first-light": "sunrise.fill"
        case "day-one": "flag.fill"
        case "dialled-in": "dial.medium.fill"
        case "back-at-it": "arrow.counterclockwise"
        case "full-charge": "battery.100percent.bolt"
        case "year-round": "calendar"
        case "long-haul": "hourglass"
        case "balanced-week": "scale.3d"
        default: "medal.fill"
        }
    }

    /// A rare trophy is a "?" until it is earned; everything else shows its way to the first tier.
    static func status(_ p: TrophyProgress) -> NoopMedal.Status {
        if p.tier > 0 {
            return .earned(NoopMedal.Tier(rawValue: p.tier) ?? .five)
        }
        if p.trophy.family == .rare { return .hidden }
        return .locked(done: Int(p.value), target: Int(p.trophy.thresholds[0]))
    }

    static func medal(_ p: TrophyProgress, size: NoopMedal.Size = .grid) -> NoopMedal {
        NoopMedal(title: name(p.trophy), symbol: symbol(p.trophy), enamel: enamel(p.trophy), shape: shape(p.trophy),
                  state: status(p), size: size, chip: p.tier > 0 ? chip(p.trophy, days: p.value) : nil,
                  artKey: p.tier > 0 && !p.trophy.isPrivate ? p.trophy.awardId(tier: p.tier) : nil,
                  earnedDate: p.crossed.last)
    }

    /// A tier as earned, for a list of awards (Year in Sport). `still` draws a large medal as a picture, for an image.
    static func medal(_ t: Trophy, tier: Int, size: NoopMedal.Size, earned: Date? = nil, still: Bool = false) -> NoopMedal {
        NoopMedal(title: name(t, tier: tier), symbol: symbol(t), enamel: enamel(t), shape: shape(t),
                  state: .earned(NoopMedal.Tier(rawValue: tier) ?? .five), size: size,
                  chip: t.thresholds.indices.contains(tier - 1) ? chip(t, days: t.thresholds[tier - 1]) : nil,
                  artKey: t.isPrivate ? nil : t.awardId(tier: tier), earnedDate: earned, still: still)
    }

    /// Clear Run's picture is the chip those days earned (22 Dec 2026): one milestone, one reward.
    private static func chip(_ t: Trophy, days: Double) -> SoberChip? {
        t.id == TrophyCatalog.clearRun.id ? SoberChip.standing(for: Int(days)) : nil
    }

    /// A season medal carries its year: "Winter 2027".
    static func name(_ t: Trophy) -> String {
        guard let year = SeasonMedal.parse(t.id)?.year else { return t.localizedName }
        return "\(t.localizedName) \(String(year))"
    }

    /// "Full Nights Tier II"; a one-tier trophy is its name alone.
    static func name(_ t: Trophy, tier: Int) -> String {
        guard t.isTiered, let tier = NoopMedal.Tier(rawValue: tier) else { return name(t) }
        return name(name(t), tier: tier)
    }

    /// "Running Tier II".
    static func name(_ p: AuraSportMedals.Progress) -> String {
        let sport = p.sport.name.noopLocalized
        return NoopMedal.Tier(rawValue: p.tier).map { name(sport, tier: $0) } ?? sport
    }

    private static func name(_ medal: String, tier: NoopMedal.Tier) -> String {
        String(localized: "\(medal) Tier \(tier.numeral)")
    }

    // MARK: Counts

    /// "21 / 30" toward the next tier (or the first), "12K / 50K" for big sums; nil once maxed.
    static func count(_ p: TrophyProgress) -> String? {
        guard let next = p.next else { return nil }
        return count(p.value, of: next, p.trophy)
    }

    /// "21 / 30" for any count and target. Past the last tier it reads complete ("14 / 14", never "72 / 14").
    static func count(_ value: Double, of next: Double, _ t: Trophy) -> String {
        if let top = t.thresholds.last, value >= top { return "\(short(top, t)) / \(short(top, t))" }
        return "\(short(value, t)) / \(short(next, t))"
    }

    private static func short(_ v: Double, _ t: Trophy) -> String {
        if t.unit.hasPrefix("kg") { return String(localized: "\(Int((v / 1000).rounded(.down)).formatted()) t") }
        let n = Int(v.rounded(.down))
        return n >= 10_000 ? n.formatted(.number.notation(.compactName)) : n.formatted()
    }

    /// "500 nights of 7 h", "1 night of 7 h", "50 t lifted".
    static func amount(_ v: Double, _ t: Trophy) -> String {
        if t.unit.hasPrefix("kg") { return String(localized: "\((v / 1000).rounded(.up).formatted()) t lifted") }
        return t.localizedCount(Int(v.rounded(.up)))
    }

    /// What a tier cost: "500 nights of 7 h · 1 y 11 mo".
    static func cost(_ p: TrophyProgress, tier: Int) -> String {
        let what = amount(p.trophy.thresholds[tier - 1], p.trophy)
        guard let start = p.started, tier <= p.crossed.count else { return what }
        return "\(what) · \(span(from: start, to: p.crossed[tier - 1]))"
    }

    /// A span in its largest useful units: "12 d", "6 wk", "4 mo", "1 y 11 mo".
    static func span(from a: Date, to b: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: a, to: max(a, b))
        let y = c.year ?? 0, m = c.month ?? 0, d = c.day ?? 0
        if y > 0 { return m > 0 ? String(localized: "\(y) y \(m) mo") : String(localized: "\(y) y") }
        if m > 0 { return String(localized: "\(m) mo") }
        return d >= 14 ? String(localized: "\(d / 7) wk") : String(localized: "\(max(1, d)) d")
    }

    /// "2 nights of 7 h → Full Nights Tier II".
    static func nextLine(_ p: TrophyProgress) -> String? {
        guard let next = p.next else { return nil }
        return String(localized: "\(amount(next - p.value, p.trophy)) → \(name(p.trophy, tier: p.tier + 1))")
    }

    /// The chest the next tier pays, if it pays one.
    static func nextChest(_ p: TrophyProgress) -> RewardChest.Tier? {
        p.next == nil ? nil : ProgressRules.chest(forTier: p.tier + 1, of: p.trophy)
    }
}

/// What every Progress view reads, as one value: built from the stores in the body of the smallest view that needs
/// it, so the views redraw only when what they show changed.
struct NoopProgressSnapshot: Equatable {
    var trophies: [TrophyProgress]
    var streak: Int
    var best: Int
    var pinned: String?
    var waiting: [RewardChest]
    /// Every reward waiting on You: the chests above and the backgrounds and looks still to choose.
    var rewardsWaiting = 0
    var loaded: Bool
    /// The wear streak is shown (`NoopGoalsStore.wearStreakOn`).
    var wearOn = true

    /// The trophies to chase: Always On, the streak's own, only while the streak is shown.
    var chaseable: [TrophyProgress] { wearOn ? trophies : trophies.filter { $0.id != TrophyCatalog.alwaysOn.id } }
    var chase: TrophyProgress? { TrophyChase.pick(chaseable, pinned: pinned) }
    /// The biggest chest waiting, for its dot.
    var biggestWaiting: RewardChest.Tier? { waiting.map(\.tier).max() }

    @MainActor static var current: NoopProgressSnapshot {
        #if DEBUG
        if let demo = NoopProgressDemo.snapshot { return demo }
        #endif
        let p = NoopProgressStore.shared
        return NoopProgressSnapshot(trophies: p.trophies, streak: p.wear?.current ?? 0, best: p.wear?.best ?? 0,
                                    pinned: p.pinned, waiting: NoopGoalsStore.shared.unopened,
                                    rewardsWaiting: AuraRewards.shared.waitingCount, loaded: p.loaded,
                                    wearOn: NoopGoalsStore.shared.wearStreakOn)
    }

    /// The streak ring's rungs. A count on a rung passes that rung as the next one, so the ring reads full.
    static func rungs(_ count: Int) -> (last: Int, next: Int) {
        guard count > 0 else { return (0, ProgressRules.nextRung(after: 0)) }
        return (ProgressRules.rungs(through: count - 1).last ?? 0, ProgressRules.nextRung(after: count - 1))
    }
}

/// The streak ring in the wearer's own flame colour, for the Today card and the share card.
struct NoopProgressStreakRing: View {
    let count: Int
    var size: NoopStreakRing.Size = .card
    @AppStorage(NoopFlameSkin.storageKey) private var skinId = NoopFlameSkin.ember.id

    var body: some View {
        let r = NoopProgressSnapshot.rungs(count)
        NoopStreakRing(count: count, lastRung: r.last, nextRung: r.next, skin: NoopFlameSkin.named(skinId), size: size)
    }
}
#endif
