import Foundation

// MARK: - What a person leaves out
//
// Asked once in the planner and kept with the plan. A recipe of Aura's is judged by what its ingredients hold; a
// recipe the wearer built has only names, so it is never called free of anything: with something left out, it
// joins the plan only when the wearer says it fits.

public enum MealAvoid: String, CaseIterable, Codable, Sendable {
    case vegetarian, vegan, gluten, dairy, nuts, pork

    /// What a food may not hold.
    public var marks: Set<MealMark> {
        switch self {
        case .vegetarian: [.meat, .pork, .fish, .shellfish]
        case .vegan: [.meat, .pork, .fish, .shellfish, .egg, .dairy, .honey]
        case .gluten: [.gluten]
        case .dairy: [.dairy]
        case .nuts: [.nuts]
        case .pork: [.pork]
        }
    }
}

public struct MealDiet: Codable, Equatable, Sendable {
    public var avoids: [MealAvoid]
    /// Kinds of food named by the wearer: eggs, fish, soy.
    public var kinds: [MealMark]
    /// Single foods named by the wearer, by their id in `MealFoods`.
    public var foods: [String]
    /// Words the wearer typed that name no food of Aura's. A recipe that uses one in a name is left out.
    public var words: [String]
    /// Recipes of the wearer's own they said fit what they leave out, and ones they do not want planned.
    public var ownFits: [String]
    public var ownOff: [String]

    public init(avoids: [MealAvoid] = [], kinds: [MealMark] = [], foods: [String] = [], words: [String] = [],
                ownFits: [String] = [], ownOff: [String] = []) {
        self.avoids = avoids; self.kinds = kinds; self.foods = foods; self.words = words
        self.ownFits = ownFits; self.ownOff = ownOff
    }

    /// Whether anything is left out.
    public var isOpen: Bool { avoids.isEmpty && kinds.isEmpty && foods.isEmpty && words.isEmpty }

    public var marks: Set<MealMark> { avoids.reduce(into: Set(kinds)) { $0.formUnion($1.marks) } }

    /// `names`: the recipe's name and its foods' in the wearer's language, for the words they typed.
    public func allows(_ recipe: MealRecipe, names: [String] = []) -> Bool {
        guard recipe.holds.isDisjoint(with: marks), !recipe.parts.contains(where: { foods.contains($0.food.id) }) else { return false }
        let all = [recipe.name] + recipe.parts.map(\.food.name) + names
        return !words.contains { word in all.contains { Self.names(word, in: $0) } }
    }

    /// Whether a recipe of the wearer's own may be planned. `names`: its name and its ingredients'; `foodNames`: what
    /// the foods left out are called in the wearer's language.
    public func allowsOwn(id: String, names: [String], foodNames: [String]) -> Bool {
        guard !ownOff.contains(id), isOpen || ownFits.contains(id) else { return false }
        let left = (foodNames + foods.compactMap { MealFoods.byId[$0]?.name }).map(Self.word)
        return !names.contains { name in
            left.contains { Self.holds(name, $0) } || words.contains { Self.names($0, in: name) }
        }
    }

    /// Something else is left out now, so what the wearer said about their own recipes no longer stands.
    public mutating func changed(from before: MealDiet) {
        if marks != before.marks || Set(foods) != Set(before.foods) || Set(words) != Set(before.words) { ownFits = [] }
    }

    /// Whether any word of what was typed is in a food's name, whatever its ending: "strawberry" is in "Strawberries,
    /// frozen", "egg white" in "Eggs". It finds too much sooner than too little, because an allergy may hang on it.
    public static func names(_ typed: String, in name: String) -> Bool {
        let words = fold(typed).split { !$0.isLetter }.map(String.init)
        let long = words.filter { $0.count > 2 }
        return (long.isEmpty ? words : long).contains { holds(name, $0) }
    }

    /// `text` without its ending is in `name`. Three letters or fewer have to begin a word: "ham" is not in "champignon".
    private static func holds(_ name: String, _ text: String) -> Bool {
        let part = stem(text), whole = fold(name)
        guard !part.isEmpty else { return false }
        return part.count > 3 ? whole.contains(part) : whole.split { !$0.isLetter }.contains { $0.hasPrefix(part) }
    }

    static func stem(_ word: String) -> String {
        if word.count > 4, word.hasSuffix("ies") { return String(word.dropLast(3)) }
        return String(word.dropLast(word.count >= 8 ? 2 : word.count >= 4 ? 1 : 0))
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
    }

    /// Only what stands before a comma ("Brown rice, dry").
    static func word(_ text: String) -> String {
        fold(text).split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
    }
}

// MARK: - The shopping list

/// One thing to buy.
public struct MealShopItem: Equatable, Sendable, Identifiable {
    /// The food's id, or the ingredient's name in a recipe of the wearer's own.
    public let id: String
    public let name: String
    /// Nil when a recipe of the wearer's own gives no weight for it.
    public var grams: Double?
    /// The amounts as the wearer wrote them, where there is no weight ("2 × 1 cup").
    public var amounts: [String]

    public init(id: String, name: String, grams: Double?, amounts: [String] = []) {
        self.id = id; self.name = name; self.grams = grams; self.amounts = amounts
    }

    /// How many to buy, for a food that is counted: always enough.
    public var pieces: Int? {
        guard let grams, let piece = MealFoods.byId[id]?.piece else { return nil }
        return Int((grams / piece - 0.05).rounded(.up))
    }
}

public enum MealShopping {
    /// The day's list: each food once, its amounts added up, in the order it first comes up.
    public static func list(_ meals: [[MealShopItem]]) -> [MealShopItem] {
        var order: [String] = []
        var byId: [String: MealShopItem] = [:]
        for item in meals.joined() {
            guard var known = byId[item.id] else {
                order.append(item.id)
                byId[item.id] = item
                continue
            }
            if let more = item.grams { known.grams = (known.grams ?? 0) + more }
            known.amounts += item.amounts
            byId[item.id] = known
        }
        return order.compactMap { byId[$0] }
    }

    /// What `servings` of a recipe take.
    public static func items(_ recipe: MealRecipe, servings: Double) -> [MealShopItem] {
        recipe.parts.map {
            MealShopItem(id: $0.food.id, name: $0.food.name, grams: $0.grams * servings / Double(recipe.makes))
        }
    }
}
