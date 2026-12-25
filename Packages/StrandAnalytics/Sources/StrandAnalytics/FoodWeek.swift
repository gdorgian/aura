import Foundation
import WhoopStore

/// How processed a food is, as far as Aura can say. Open Food Facts gives a packaged product its NOVA group;
/// 4 is ultra-processed. A food without one is judged by `rule` alone, and is otherwise unknown.
public enum FoodProcessing: Sendable, Equatable {
    case ultra, other, unknown

    public static func of(name: String, nova: Int?, packaged: Bool, language: String = "en") -> FoodProcessing {
        if let nova, (1...4).contains(nova) { return nova == 4 ? .ultra : .other }
        return rule(name: name, packaged: packaged, language: language)
    }

    /// Things NOVA itself names as ultra-processed and nobody makes at home.
    private static let ultraNames = [["cola"], ["energy", "drink"], ["energy", "drinks"], ["instant", "noodles"], ["instant", "noodle"],
                                     ["instant", "soup"], ["chicken", "nuggets"], ["fish", "fingers"], ["fish", "sticks"],
                                     ["hot", "dog"], ["hot", "dogs"], ["gummy", "bears"], ["marshmallow"], ["marshmallows"]]
    /// Plain foods that are not plants, and the words said about a plain food.
    private static let plainFoods: Set<String> = [
        "egg", "eggs", "chicken", "beef", "steak", "pork", "lamb", "veal", "fish", "salmon", "cod", "trout", "sardine", "sardines",
        "mackerel", "shrimp", "shrimps", "prawn", "prawns", "milk", "butter", "honey", "rice", "water", "coffee", "espresso", "tea",
        "ei", "eier", "huhn", "hahnchen", "rindfleisch", "lachs", "milch", "honig", "reis", "wasser", "kaffee", "tee",
        "huevo", "huevos", "pollo", "ternera", "salmon", "leche", "mantequilla", "miel", "arroz", "agua", "cafe", "te",
        "яицо", "яица", "курица", "говядина", "лосось", "молоко", "мед", "рис", "вода", "кофе", "чаи",
        "კვერცხი", "ქათამი", "საქონლის", "ორაგული", "რძე", "კარაქი", "თაფლი", "ბრინჯი", "წყალი", "ყავა", "ჩაი"]
    private static let plainWords: Set<String> = [
        "raw", "cooked", "boiled", "steamed", "roasted", "grilled", "baked", "poached", "scrambled", "brewed", "fresh", "frozen",
        "dried", "ripe", "whole", "skimmed", "plain", "organic", "with", "without", "and", "or", "of", "in", "skin", "peel", "salt",
        "red", "green", "yellow", "white", "black", "brown", "large", "medium", "small", "sliced", "chopped", "slice", "slices",
        "breast", "thigh", "leg", "fillet", "fillets", "meat", "only", "lean", "farmed", "wild", "atlantic", "flesh",
        "y", "con", "und", "mit", "и", "с", "და"]

    /// Plants by name, but bought ready-made as often as not: the name alone does not say how they were made.
    private static let madeFoods: Set<String> = [
        "hummus", "falafel", "pesto", "guacamole", "coleslaw", "popcorn", "tofu", "tempeh", "tahini", "palomitas",
        "vollkornbrot", "vollkornnudeln", "pan", "pasta", "хлеб", "хумус", "тофу", "тахини", "попкорн", "ჰუმუსი", "ტოფუ"]

    /// Conservative on purpose: a food is "not ultra-processed" only when every word of its name is a plain food or
    /// says how it was cooked, and it did not come out of a packet.
    static func rule(name: String, packaged: Bool, language: String) -> FoodProcessing {
        let read = PlantVariety.read(name, language: language)
        let words = read.words
        guard !words.isEmpty else { return .unknown }
        for phrase in ultraNames where words.count >= phrase.count {
            if (0...(words.count - phrase.count)).contains(where: { Array(words[$0..<($0 + phrase.count)]) == phrase }) { return .ultra }
        }
        guard !packaged, madeFoods.isDisjoint(with: words) else { return .unknown }
        let rest = words.indices.filter { !read.used.contains($0) }.map { words[$0] }
        let foods = rest.filter(plainFoods.contains)
        guard rest.allSatisfy({ plainFoods.contains($0) || plainWords.contains($0) }), !read.plants.isEmpty || !foods.isEmpty else { return .unknown }
        // "Rice milk", "peanut butter": a plant's milk or butter is a product, not milk.
        if foods.contains(where: ["milk", "butter", "milch", "leche"].contains),
           !read.plants.isEmpty || words.contains(where: ["rice", "reis", "arroz"].contains) { return .unknown }
        return .other
    }
}

/// The last week of logged food: which plants were in it, and how much of its energy was ultra-processed.
public struct FoodWeek: Equatable, Sendable {
    /// One logged food, or one ingredient the wearer can correct.
    public struct Eaten: Sendable {
        public var name: String
        public var kcal: Double
        public var packaged: Bool
        public var makeup: FoodMakeup?
        public init(name: String, kcal: Double, packaged: Bool, makeup: FoodMakeup?) {
            self.name = name; self.kcal = kcal; self.packaged = packaged; self.makeup = makeup
        }
    }

    /// Plant id to the foods it was in, as they are named in the log.
    public var plants: [String: [String]] = [:]
    /// Every food name (or ingredient) and the plants counted for it, for the list the wearer corrects.
    public var foods: [String: [String]] = [:]
    public var ultra = 0.0
    public var other = 0.0
    public var unknown = 0.0

    public var kcal: Double { ultra + other + unknown }
    public func share(_ part: Double) -> Double { kcal > 0 ? part / kcal : 0 }
    public var known: Double { kcal > 0 ? (ultra + other) / kcal : 0 }
    /// Under half known, no share is stated: the unknown part could turn it either way.
    public static let enoughKnown = 0.5
    public var canSay: Bool { known >= Self.enoughKnown }

    /// The name a correction is kept under.
    public static func key(_ name: String) -> String { PlantVariety.tokens(name).joined(separator: " ") }

    public init() {}

    /// `corrections`: a food's `key` to the plants the wearer says it has; an empty list means none.
    public init(_ eaten: [Eaten], corrections: [String: [String]] = [:], language: String = "en") {
        func count(_ name: String) {
            guard foods[name] == nil else { return }
            let ids = (corrections[Self.key(name)] ?? PlantVariety.plants(in: name, language: language)).filter { Plant.byId[$0] != nil }
            foods[name] = ids
            for id in ids { plants[id, default: []].append(name) }
        }
        func add(_ kcal: Double, _ p: FoodProcessing) {
            guard kcal.isFinite, kcal > 0 else { return }
            switch p {
            case .ultra: ultra += kcal
            case .other: other += kcal
            case .unknown: unknown += kcal
            }
        }
        for food in eaten {
            let parts = food.makeup?.parts ?? []
            // A correction on the dish itself stands for all of it.
            if parts.isEmpty || corrections[Self.key(food.name)] != nil { count(food.name) } else { parts.forEach { count($0.name) } }
            if food.makeup?.nova != nil || parts.isEmpty {
                add(food.kcal, .of(name: food.name, nova: food.makeup?.nova, packaged: food.packaged, language: language))
            } else {
                for part in parts {
                    add(food.kcal * part.share, .of(name: part.name, nova: part.nova, packaged: part.packaged, language: language))
                }
                // What the ingredients do not account for, past the rounding of their shares.
                let rest = 1 - parts.reduce(0) { $0 + $1.share }
                if rest > 0.001 { add(food.kcal * rest, .unknown) }
            }
        }
    }
}
