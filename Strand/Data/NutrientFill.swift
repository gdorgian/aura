import Foundation
import WhoopStore

// MARK: - Filling what a scanned product's label leaves out
//
// A scanned product usually lists energy, protein, carbohydrate, fat, sugar and salt, and nothing else, so its
// vitamins and minerals count as zero in the day's totals. The nutrients the product does not give are taken from
// the closest built-in food (USDA, BLS or a published dish) and marked as estimates (`NutrientEstimate`).
//
// Accuracy over coverage: the closest food must share a word of the product's name AND be close in make-up (protein,
// fat, carbohydrate and sugar within 10 g per 100 g together, energy within 20 %). Anything less fills nothing. The
// product's own values are never replaced, and energy and the three macros are never filled.

enum NutrientFill {

    /// Never filled: a product without these is not one a make-up match can be trusted on.
    static let never: Set<Nutrient> = [.energy, .protein, .carbs, .fat]
    /// Largest total gap in protein, fat, carbohydrate and sugar (g per 100 g).
    static let maxMacroGap = 10.0
    /// Largest energy gap, as a share of the product's energy.
    static let maxEnergyGap = 0.20

    /// The product per 100 g, or nil when its reference serving has no weight to scale by.
    static func per100g(_ c: FoodCandidate) -> Nutrients? {
        guard let grams = c.servings.first?.grams, grams > 0 else { return nil }
        return c.nutrients.scaled(by: 100 / grams)
    }

    /// Total macro gap (g per 100 g) between a product and a food, or nil when they are not comparable.
    static func gap(_ p: Nutrients, _ f: Nutrients) -> Double? {
        guard let pe = p[.energy], pe > 0, let fe = f[.energy], abs(fe - pe) / pe <= maxEnergyGap else { return nil }
        var total = 0.0
        for n in [Nutrient.protein, .fat, .carbs] {
            guard let a = p[n], let b = f[n] else { return nil }
            total += abs(a - b)
        }
        if let a = p[.sugar], let b = f[.sugar] { total += abs(a - b) }
        return total
    }

    /// The closest built-in food that shares a name word and is within the gaps, best first by gap.
    static func closest(name: String, per100g p: Nutrients, in foods: [FoodDatabase.Food]) -> FoodDatabase.Food? {
        let terms = Set(FoodDatabase.terms(name))
        guard !terms.isEmpty else { return nil }
        var best: (gap: Double, food: FoodDatabase.Food)?
        for f in foods where !terms.isDisjoint(with: f.words) {
            guard let g = gap(p, f.per100g), g <= maxMacroGap else { continue }
            if best == nil || g < best!.gap { best = (g, f) }
        }
        return best?.food
    }

    /// `c` with the nutrients it lacks filled from the closest food, scaled to its reference serving, and marked.
    /// Unchanged when it already carries an estimate, has no weight to compare by, or nothing is close enough.
    static func filled(_ c: FoodCandidate, foods: [FoodDatabase.Food]) -> FoodCandidate {
        guard c.estimate == nil, let p = per100g(c), let grams = c.servings.first?.grams,
              let donor = closest(name: c.name, per100g: p, in: foods) else { return c }
        var out = c
        var added: [Nutrient] = []
        for (n, v) in donor.per100g.values where c.nutrients[n] == nil && !never.contains(n) {
            out.nutrients[n] = v * grams / 100
            added.append(n)
        }
        guard !added.isEmpty else { return c }
        out.estimate = NutrientEstimate(from: donor.name,
                                        nutrients: added.sorted { $0.rawValue < $1.rawValue })
        return out
    }
}
