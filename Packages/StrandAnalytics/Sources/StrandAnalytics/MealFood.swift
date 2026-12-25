import Foundation
import WhoopStore

// MARK: - The meal planner's foods
//
// Every ingredient of Aura's own recipes, tied to its USDA FoodData Central entry (public domain). The values are
// in `MealFoodValues`, made by `Tools/build-meal-foods.py`. The entries are for the food as it is bought: raw meat,
// dry rice. What a food holds is stated for every food, with no default, because someone with an allergy reads it.

/// What a food is or holds that people leave out.
public enum MealMark: String, CaseIterable, Codable, Sendable {
    case meat, pork, fish, shellfish, egg, dairy, gluten, nuts, soy, sesame, honey
}

public struct MealFood: Equatable, Sendable, Identifiable {
    public let id: String
    /// The entry in USDA FoodData Central.
    public let fdcId: Int
    /// English; the app shows it in the wearer's language.
    public let name: String
    public let holds: Set<MealMark>
    /// What some packets of it hold as well, by their label. It never clears or blocks a recipe; the recipe says to
    /// read the label.
    public let mayHold: Set<MealMark>
    /// The weight of one, for foods that are counted.
    public let piece: Double?
    public let per100g: Nutrients
}

public enum MealFoods {
    /// - Peanuts count as nuts. Oats count as gluten, as most are milled beside wheat. Soy sauce is made with wheat.
    /// - Cheese may be set with animal rennet, so its label counts for a vegetarian. Parmesan always is: not used.
    /// - Coconut is not used, as people with a nut allergy are told different things about it.
    public static let all: [MealFood] = [
        food("oats", 173904, "Oats", [.gluten], mayHold: []),
        food("buckwheat", 170685, "Buckwheat, dry", [], mayHold: [.gluten]),
        food("egg", 171287, "Eggs", [.egg], mayHold: [], piece: 50),
        food("greekYogurt", 170903, "Greek yogurt, low fat", [.dairy], mayHold: []),
        food("cottage", 173417, "Cottage cheese, 1 % fat", [.dairy], mayHold: []),
        food("milk", 172205, "Milk, 2 % fat", [.dairy], mayHold: []),
        food("soyMilk", 172456, "Soy milk", [.soy], mayHold: []),
        food("feta", 173420, "Feta", [.dairy], mayHold: [.meat]),
        food("mozzarella", 170847, "Mozzarella", [.dairy], mayHold: [.meat]),
        food("butter", 173430, "Butter", [.dairy], mayHold: []),
        food("banana", 173944, "Bananas", [], mayHold: [], piece: 118),
        food("apple", 171688, "Apples", [], mayHold: [], piece: 182),
        food("orange", 169097, "Oranges", [], mayHold: [], piece: 131),
        food("pear", 169118, "Pears", [], mayHold: [], piece: 178),
        food("blueberries", 173950, "Blueberries, frozen", [], mayHold: []),
        food("strawberries", 168173, "Strawberries, frozen", [], mayHold: []),
        food("avocado", 171705, "Avocados", [], mayHold: []),
        food("lemon", 167747, "Lemon juice", [], mayHold: []),
        food("honey", 169640, "Honey", [.honey], mayHold: []),
        food("almonds", 170567, "Almonds", [.nuts], mayHold: []),
        food("walnuts", 170187, "Walnuts", [.nuts], mayHold: []),
        food("peanutButter", 172470, "Peanut butter", [.nuts], mayHold: []),
        food("pumpkinSeeds", 170556, "Pumpkin seeds", [], mayHold: [.nuts]),
        food("chia", 170554, "Chia seeds", [], mayHold: []),
        food("tahini", 170189, "Tahini", [.sesame], mayHold: [.nuts]),
        food("wholeBread", 172689, "Whole wheat bread, toasted", [.gluten], mayHold: [.dairy, .egg, .soy, .nuts, .sesame]),
        food("pita", 174916, "Whole wheat pita", [.gluten], mayHold: [.dairy, .sesame], piece: 64),
        food("cornTortilla", 175036, "Corn tortillas", [], mayHold: [.gluten], piece: 24),
        food("brownRice", 169703, "Brown rice, dry", [], mayHold: []),
        food("whiteRice", 169756, "White rice, dry", [], mayHold: []),
        food("pasta", 168927, "Pasta, dry", [.gluten], mayHold: [.egg]),
        food("quinoa", 168874, "Quinoa, dry", [], mayHold: [.gluten]),
        food("potato", 170026, "Potatoes", [], mayHold: []),
        food("sweetPotato", 168482, "Sweet potatoes", [], mayHold: []),
        food("corn", 168398, "Sweetcorn, frozen", [], mayHold: []),
        food("riceCakes", 170250, "Rice cakes", [], mayHold: [.gluten, .sesame], piece: 9),
        food("lentils", 172420, "Lentils, dry", [], mayHold: [.gluten]),
        food("redLentils", 174284, "Red lentils, dry", [], mayHold: [.gluten]),
        food("chickpeas", 173801, "Chickpeas, canned, drained", [], mayHold: []),
        food("kidneyBeans", 174285, "Kidney beans, canned, drained", [], mayHold: []),
        food("blackBeans", 175238, "Black beans, canned", [], mayHold: []),
        food("whiteBeans", 175204, "White beans, canned", [], mayHold: []),
        food("peas", 170016, "Green peas, frozen", [], mayHold: []),
        food("edamame", 168410, "Edamame, frozen", [.soy], mayHold: []),
        food("tofu", 172475, "Firm tofu", [.soy], mayHold: []),
        food("tempeh", 174272, "Tempeh", [.soy], mayHold: [.gluten]),
        food("soyProtein", 174302, "Soy protein powder", [.soy], mayHold: [.dairy, .gluten, .nuts]),
        food("soySauce", 174277, "Soy sauce", [.soy, .gluten], mayHold: []),
        food("chicken", 171077, "Chicken breast, raw", [.meat], mayHold: []),
        food("turkey", 172850, "Ground turkey, raw", [.meat], mayHold: []),
        food("beef", 171790, "Lean ground beef, raw", [.meat], mayHold: []),
        food("pork", 168249, "Pork tenderloin, raw", [.meat, .pork], mayHold: []),
        food("salmon", 175167, "Salmon, raw", [.fish], mayHold: []),
        food("cod", 171955, "Cod, raw", [.fish], mayHold: []),
        food("tuna", 171986, "Tuna in water, drained", [.fish], mayHold: [.soy]),
        food("shrimp", 174210, "Shrimp, raw", [.shellfish], mayHold: []),
        food("tomato", 170457, "Tomatoes", [], mayHold: []),
        food("cannedTomato", 170051, "Canned tomatoes", [], mayHold: []),
        food("cucumber", 169225, "Cucumber", [], mayHold: []),
        food("lettuce", 169249, "Lettuce", [], mayHold: []),
        food("spinach", 168462, "Spinach", [], mayHold: []),
        food("broccoli", 169330, "Broccoli", [], mayHold: []),
        food("cabbage", 169975, "Cabbage", [], mayHold: []),
        food("greenBeans", 169962, "Green beans, frozen", [], mayHold: []),
        food("pepper", 170108, "Red bell pepper", [], mayHold: []),
        food("zucchini", 169291, "Zucchini", [], mayHold: []),
        food("carrot", 170393, "Carrots", [], mayHold: []),
        food("onion", 170000, "Onions", [], mayHold: []),
        food("garlic", 1104647, "Garlic", [], mayHold: []),
        food("ginger", 169231, "Ginger", [], mayHold: []),
        food("parsley", 170416, "Parsley", [], mayHold: []),
        food("oil", 171413, "Olive oil", [], mayHold: []),
        food("salt", 173468, "Salt", [], mayHold: []),
        food("cinnamon", 171320, "Cinnamon", [], mayHold: []),
        food("cumin", 170923, "Cumin", [], mayHold: [.gluten]),
        food("paprika", 171329, "Paprika", [], mayHold: [.gluten]),
        food("curry", 170924, "Curry powder", [], mayHold: [.gluten]),
        food("cocoa", 169593, "Cocoa powder", [], mayHold: [.dairy]),
    ]

    public static let byId: [String: MealFood] = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    private static func food(_ id: String, _ fdcId: Int, _ name: String, _ holds: Set<MealMark>, mayHold: Set<MealMark>,
                             piece: Double? = nil) -> MealFood {
        MealFood(id: id, fdcId: fdcId, name: name, holds: holds, mayHold: mayHold, piece: piece,
                 per100g: values[fdcId]?.nutrients ?? Nutrients())
    }

    /// USDA's name and values for each entry.
    static let values: [Int: (name: String, nutrients: Nutrients)] = {
        let lines = MealFoodValues.table.split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false) }
        guard let head = lines.first else { return [:] }
        let columns = head.dropFirst(2).map { Nutrient(rawValue: String($0)) }
        var out: [Int: (name: String, nutrients: Nutrients)] = [:]
        for line in lines.dropFirst() where line.count == columns.count + 2 {
            guard let id = Int(line[0]) else { continue }
            var n = Nutrients()
            for (i, column) in columns.enumerated() {
                if let column, let value = Double(line[i + 2]) { n[column] = value }
            }
            out[id] = (String(line[1]), n)
        }
        return out
    }()
}
