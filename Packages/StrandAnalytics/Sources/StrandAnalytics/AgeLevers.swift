import Foundation

/// What a suggested change to body age may ask for: never more than the wearer has held before.
public enum AgeLevers {
    /// Which way a factor gets better.
    public enum Better: Equatable, Sendable { case higher, lower, near(Double) }

    /// Weeks with a value before a past best can cap a suggestion. With one or two 4-week averages the best is
    /// just today, and every suggestion would vanish for someone new.
    public static let minWeeks = 12

    /// The best 4-week average in `weekly` (oldest first), or nil with fewer than `minWeeks` values or no four
    /// weeks in a row. `monthly` is for a factor whose weekly value already covers four weeks (workouts, drinks,
    /// food, body fat): its best single value is that average.
    public static func best(_ weekly: [Double?], better: Better, monthly: Bool) -> Double? {
        guard weekly.compactMap({ $0 }).count >= minWeeks else { return nil }
        let averages: [Double] = monthly ? weekly.compactMap { $0 } : weekly.indices.dropLast(3).compactMap { i in
            let four = weekly[i..<(i + 4)].compactMap { $0 }
            return four.count == 4 ? four.reduce(0, +) / 4 : nil
        }
        return switch better {
        case .higher: averages.max()
        case .lower: averages.min()
        case .near(let ideal): averages.min { abs($0 - ideal) < abs($1 - ideal) }
        }
    }

    /// `target` held at `best`, on the way from `now`. Someone already at or past their best stays at `now`.
    public static func capped(_ target: Double, from now: Double, best: Double?) -> Double {
        guard let best else { return target }
        return target >= now ? max(now, min(target, best)) : min(now, max(target, best))
    }

    /// The order of suggestions: most years first, and by key when two are worth the same, so the first one
    /// does not change from one opening to the next.
    public static func outranks(_ a: (years: Double, key: String), _ b: (years: Double, key: String)) -> Bool {
        let x = (a.years * 1e6).rounded(), y = (b.years * 1e6).rounded()
        return x == y ? a.key < b.key : x > y
    }
}
