import Foundation

/// The one thing "Last night" asks about beyond its own questions: a rough night, or an empty yesterday. One a
/// morning at most: whichever came up first stays the only one.
public enum MorningQuestion: Equatable, Sendable {
    /// "What happened in the night?", after a rough one.
    case night
    /// Yesterday has no notes: fill it in, or later.
    case yesterday

    /// - `feel`: "rough", "okay" or "rested", nil until the wearer says.
    /// - `asked`: what this morning asked already.
    public static func pick(feel: String?, rough: Bool, yesterdayEmpty: Bool, asked: MorningQuestion?) -> MorningQuestion? {
        if let asked { return asked }
        if rough { return .night }
        // Yesterday waits for the word on the night, which may make it a rough one.
        return feel != nil && yesterdayEmpty ? .yesterday : nil
    }

    /// The wearer's word decides. Without it, a sleep score under 70 that is also under their usual range, or under
    /// 50 while there is no usual range yet.
    public static func isRough(feel: String?, score: Double?, normal: PersonalNormal?) -> Bool {
        if let feel { return feel == "rough" }
        guard let score else { return false }
        guard let normal else { return score < 50 }
        return score < 70 && normal.status(score) == .below
    }

    /// Whether yesterday is empty and may be asked about.
    /// - `empty`: the wearer logged nothing by hand on it.
    /// - `keepsJournal`: they logged a day item by hand in the last two weeks. The morning sheet's own night answers
    ///   do not count: someone who only answers those would be asked every morning.
    /// - `quietThrough`: no asking about days up to and including this one.
    public static func asksAboutYesterday(_ yesterday: String, empty: Bool, keepsJournal: Bool, quietThrough: String?) -> Bool {
        empty && keepsJournal && (quietThrough.map { yesterday > $0 } ?? true)
    }

    /// Days not asked about after one is: only that one when they filled it in, three more when they did not.
    public static func quiet(after yesterday: String, filled: Bool) -> String {
        filled ? yesterday : CorrelationEngine.shiftDay(yesterday, by: 3) ?? yesterday
    }
}
