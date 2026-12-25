import Foundation

/// Which trophies Svea and Biscuit may talk about (trophies plan U-B, U13a). They never name a weight trophy, and on a
/// red or ill day they never push training: only rest, wear and logging trophies are left.
public enum ProgressTalk {
    /// Trophies about body weight. Never named in a nudge.
    public static let weightTrophies: Set<String> = ["on-record", "own-weight"]

    /// The families a red or ill day still allows: what rest, sleep and wearing the band move.
    public static let restFamilies: Set<Trophy.Family> = [.rest, .wear, .logging]

    /// A red Charge (under 34), an illness signal or a pause: only rest, sleep and wear are talked about.
    public static func isRestDay(recovery: Double?, unwell: Bool, paused: Bool) -> Bool {
        unwell || paused || (recovery.map { $0 < 34 } ?? false)
    }

    public static func mayTalk(about t: Trophy, restDay: Bool) -> Bool {
        !weightTrophies.contains(t.id) && (!restDay || restFamilies.contains(t.family))
    }

    /// The trophy to talk about: the pinned one or the nearest, among those that may be named today.
    public static func chase(_ trophies: [TrophyProgress], pinned: String?, restDay: Bool) -> TrophyProgress? {
        TrophyChase.pick(trophies.filter { mayTalk(about: $0.trophy, restDay: restDay) }, pinned: pinned)
    }

    /// Close to its next tier: the last of the four steps, so at least 75 % of the way between the tiers.
    public static func isNear(_ p: TrophyProgress) -> Bool {
        p.trophy.isTiered && p.next != nil && p.step == TrophyProgress.stepsPerTier - 1
    }
}
