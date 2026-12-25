import Foundation
import WhoopStore

/// A recipe the wearer builds from its ingredients: what went in,
/// summed, split into the servings it makes, and kept in My foods with its ingredients so it can be changed later.
enum Recipe {
    static let source = "recipe"

    /// Everything that went in, together.
    static func total(_ ingredients: [RecipeIngredient]) -> Nutrients {
        Nutrients.total(ingredients.map(\.nutrients))
    }

    /// The whole recipe's weight, when every ingredient's is known.
    static func grams(_ ingredients: [RecipeIngredient]) -> Double? {
        let known = ingredients.compactMap(\.grams)
        return !ingredients.isEmpty && known.count == ingredients.count ? known.reduce(0, +) : nil
    }

    /// The library food: nutrients are for one serving (the whole recipe over `makes`).
    /// `totalGrams`: the whole recipe's weight when the wearer set it (a cooked dish loses water); nil uses the
    /// ingredients' summed weight.
    static func item(id: String, name: String, ingredients: [RecipeIngredient], makes: Int, createdAt: Int,
                     favorite: Bool = true, totalGrams: Double? = nil) -> FoodItemRow {
        let n = max(1, makes)
        let label = n == 1 ? String(localized: "1 recipe") : String(localized: "1 serving")
        let whole = totalGrams.flatMap { $0 > 0 ? $0 : nil } ?? grams(ingredients)
        return FoodItemRow(id: id, deviceId: LogBook.deviceId, name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                           source: source, servings: [FoodServing(label: label, grams: whole.map { $0 / Double(n) })],
                           nutrients: total(ingredients).scaled(by: 1 / Double(n)), favorite: favorite,
                           createdAt: createdAt, estimate: .together(ingredients.map(\.estimate)), ingredients: ingredients)
    }

    /// The ingredients' weights added up, and whether every ingredient had one.
    static func summedGrams(_ ingredients: [RecipeIngredient]) -> (grams: Double, complete: Bool) {
        (ingredients.compactMap(\.grams).reduce(0, +), ingredients.allSatisfy { $0.grams != nil })
    }

    /// A saved recipe's whole weight as the wearer set it, or nil when it is the ingredients' own sum.
    static func setWeight(_ item: FoodItemRow) -> Double? {
        guard let list = item.ingredients, let one = item.servings.first?.grams else { return nil }
        let whole = one * Double(makes(item))
        let summed = summedGrams(list)
        return summed.complete && abs(summed.grams - whole) < 1 ? nil : whole
    }

    /// How many servings a saved recipe makes: its whole energy over one serving's.
    static func makes(_ item: FoodItemRow) -> Int {
        guard let list = item.ingredients, !list.isEmpty else { return 1 }
        func kcal(_ n: Nutrients) -> Double { n[.energy] ?? n.energyFromMacros }
        let whole = kcal(total(list)), one = kcal(item.nutrients)
        guard whole > 0, one > 0 else { return 1 }
        return max(1, Int((whole / one).rounded()))
    }

    /// "1 cup", or "1.5 × 1 cup" when more than one was used.
    static func amount(serving: String?, count: Double) -> String {
        let one = serving ?? String(localized: "1 serving")
        return count == 1 ? one : "\(count.formatted(.number.precision(.fractionLength(0...2)))) × \(one)"
    }

    static func ingredient(_ d: FoodDraft) -> RecipeIngredient {
        let amount = Self.amount(serving: d.serving, count: d.servings)
        return RecipeIngredient(name: d.name, brand: d.brand, amount: amount, grams: d.grams, nutrients: d.nutrients,
                                source: d.source, barcode: d.barcode, serving: d.serving, count: d.servings, estimate: d.estimate,
                                makeup: d.makeup)
    }

    static func ingredient(_ i: FoodAI.Item) -> RecipeIngredient {
        RecipeIngredient(name: i.name, amount: i.serving, grams: i.grams ?? grams(in: i.serving), nutrients: i.nutrients,
                         source: i.source, serving: i.serving, count: 1, estimate: i.estimate, makeup: i.madeOf)
    }

    /// A weight said in the serving itself: "40 g", "250 ml", "1 cup (240 ml)" (1 ml taken as 1 g). Nil otherwise.
    static func grams(in serving: String) -> Double? {
        let t = serving.lowercased().replacingOccurrences(of: ",", with: ".")
        guard let r = t.range(of: #"(\d+(\.\d+)?)\s*(g|gr|grams?|ml)\b"#, options: .regularExpression) else { return nil }
        let num = t[r].prefix { $0.isNumber || $0 == "." }
        return Double(num).flatMap { $0 > 0 ? $0 : nil }
    }

    /// Foods already logged, kept as a recipe's ingredients ("Save as a meal").
    static func ingredient(_ f: FoodLogRow) -> RecipeIngredient {
        RecipeIngredient(name: f.name, brand: f.brand, amount: amount(serving: f.serving, count: f.servings), grams: f.grams,
                         nutrients: f.nutrients, source: f.source, barcode: f.barcode, serving: f.serving, count: f.servings,
                         estimate: f.estimate, makeup: f.makeup)
    }

    /// The same ingredient with `count` of its serving: its numbers and weight follow in proportion.
    static func scaled(_ ing: RecipeIngredient, to count: Double) -> RecipeIngredient {
        let was = max(ing.count ?? 1, 0.0001)
        let factor = max(0, count) / was
        var out = ing
        out.nutrients = ing.nutrients.scaled(by: factor)
        out.grams = ing.grams.map { $0 * factor }
        out.count = count
        out.amount = amount(serving: ing.serving ?? ing.amount, count: count)
        return out
    }

    /// A found food at its usual serving, one of it: its amount can be changed after.
    static func ingredient(_ c: FoodCandidate) -> RecipeIngredient {
        let index = c.usualServing
        let serving = c.servings.indices.contains(index) ? c.servings[index] : FoodServing(label: String(localized: "1 serving"))
        var factor = 1.0
        if index > 0, let ref = c.servings.first?.grams, ref > 0, let g = serving.grams { factor = g / ref }
        return RecipeIngredient(name: c.name, brand: c.brand, amount: serving.label, grams: serving.grams,
                                nutrients: c.nutrients.scaled(by: factor),
                                source: c.id.hasPrefix("food-") ? "library" : c.source, barcode: c.barcode,
                                serving: serving.label, count: 1, estimate: c.estimate, makeup: c.makeup)
    }
}
