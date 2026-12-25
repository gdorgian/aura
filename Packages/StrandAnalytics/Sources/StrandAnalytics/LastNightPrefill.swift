import Foundation

/// What the food log already says about last night, so the morning sheet can offer it as an answer.
/// Only a yes is offered: food not logged is not proof of no food.
public enum LastNightPrefill {
    public struct Food: Equatable, Sendable {
        /// Unix seconds.
        public let start: Int
        public let kcal: Double
        public let alcoholG: Double

        public init(start: Int, kcal: Double, alcoholG: Double) {
            self.start = start
            self.kcal = kcal
            self.alcoholG = alcoholG
        }
    }

    /// One standard drink.
    public static let gramsPerDrink = 14.0
    /// Alcohol counts from this long before sleep.
    public static let alcoholWindow = 12 * 3600
    /// A meal this close to sleep is late (the Timeline's "Kitchen closes" mark).
    public static let lateMealWindow = 3 * 3600

    /// Drinks in the 12 h before sleep, rounded, at least one when any alcohol was logged. Nil when none.
    public static func drinks(_ foods: [Food], sleep: Int) -> Int? {
        let grams = foods.filter { $0.start >= sleep - alcoholWindow && $0.start <= sleep }.reduce(0) { $0 + $1.alcoholG }
        guard grams > 0 else { return nil }
        return max(1, Int((grams / gramsPerDrink).rounded()))
    }

    /// True when food with energy was logged in the 3 h before sleep.
    public static func lateMeal(_ foods: [Food], sleep: Int) -> Bool {
        foods.contains { $0.start >= sleep - lateMealWindow && $0.start <= sleep && $0.kcal > 0 }
    }
}
