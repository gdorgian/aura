import Foundation
import StrandAnalytics
import WhoopStore

// MARK: - Everyday foods, on the phone
//
// About 7,500 plain foods from USDA FoodData Central (SR Legacy + Foundation, public domain), shipped as a
// 500 KB deflated table (`Tools/build-usda-foods.py` makes it). Nutrients are per 100 g; each food keeps up
// to five real portions ("1 large = 50 g"). It answers "egg", "rice" and "chicken breast" offline and in a
// few milliseconds; Open Food Facts stays for packaged products.
//
// Beside it, 7,140 foods of the German Nutrient Database BLS 4.0 (Max Rubner-Institut, CC BY 4.0), the same
// table shape (`Tools/build-bls-foods.py`): European breads, cheeses, sausages and dishes USDA lacks, with
// more minerals (iodine, chloride, copper, manganese). No portions; 100 g is the reference.
//
// And Greek dishes, each with a published value for that dish (USDA FNDDS, UK CoFID 2021, ANSES-CIQUAL 2020;
// `Tools/dish-sources.json` → `extract-dish-values.py` → `build-dish-foods.py`). Found by their Greek names too, and
// shown under them when the app runs in Greek. One search covers all three.
//
// Battery: nothing loads until the first search. The table is decompressed and indexed once, off the main
// thread, and kept for the life of the process (~3 MB).

final class FoodDatabase: @unchecked Sendable {
    static let shared = FoodDatabase()

    struct Food: Sendable {
        let id: Int
        /// Which table: "usda", "bls" or "dish" (a dish with a published value).
        let source: String
        let name: String
        /// The dish's own-language names by language code ("el", "ka"); empty for the ingredient tables.
        let localNames: [String: String]
        let category: String
        let per100g: Nutrients
        let portions: [FoodServing]
        /// Lower-case words of the name, for matching.
        let words: [String]
        /// Lower-case words of the part before the first comma ("Egg" of "Egg, whole, raw").
        let head: [String]
        let segments: Int
        /// A brand in capitals (SUBWAY, BUDWEISER): rarely what a plain word means.
        let branded: Bool
    }

    private let lock = NSLock()
    private var foods: [Food]?
    private var loading: Task<[Food], Never>?

    /// The table, loaded on first use. Later calls wait for the same load.
    func all() async -> [Food] {
        lock.lock()
        if let foods { lock.unlock(); return foods }
        if loading == nil {
            loading = Task.detached(priority: .userInitiated) { Self.load() }
        }
        let task = loading!
        lock.unlock()
        let loaded = await task.value
        lock.lock()
        foods = loaded
        lock.unlock()
        return loaded
    }

    // MARK: Search

    /// Every word a food is known by, for fixing typos. Built with the first correction, kept with the table.
    private var vocabulary: [String]?

    private func vocabularyWords() async -> [String] {
        let foods = await all()
        lock.lock()
        defer { lock.unlock() }
        if let vocabulary { return vocabulary }
        var set = Set(foods.flatMap(\.words))
        for key in Self.everyday.keys { set.formUnion(key.split(separator: " ").map(String.init)) }
        let sorted = set.sorted()
        vocabulary = sorted
        return sorted
    }

    /// The words typed that are, or start, a word of the food tables: spelled right.
    func known(_ query: String) async -> Set<String> {
        let vocab = await vocabularyWords()
        return Set(NearWord.words(query).filter { word in
            let stemmed = Self.stem(word)
            return vocab.contains { $0.hasPrefix(stemmed) }
        })
    }

    /// What was typed with its typos fixed, word by word: a word that starts no known word becomes the closest known
    /// word one letter away (two for long words), so "fredo espresso" is "freddo espresso" and "khinkly" is
    /// "khinkali". Numbers and the other words stay as typed.
    func corrected(_ query: String) async -> String {
        let vocab = await vocabularyWords()
        let words = Self.fold(query).lowercased().split(separator: " ").map(String.init)
        let fixed = words.map { word -> String in
            let letters = String(word.filter(\.isLetter))
            guard letters.count >= 4, letters == word else { return word }
            let stemmed = Self.stem(letters)
            if vocab.contains(where: { $0.hasPrefix(stemmed) }) { return word }
            let allowed = letters.count >= 7 ? 2 : 1
            var best: (String, Int)?
            for v in vocab where abs(v.count - letters.count) <= allowed && v.first == letters.first {
                let d = NearWord.distance(letters, v)
                guard d <= allowed else { continue }
                // Between two as close, the likelier slip: "aple" is an apple, not an ale.
                let rank = d * 2 + (NearWord.edits(letters, v) == nil ? 1 : 0)
                if rank < (best?.1 ?? .max) { best = (v, rank) }
            }
            return best?.0 ?? word
        }
        return fixed.joined(separator: " ")
    }

    /// The typed words with a half-typed last word finished as the food most matches name: "chick" is "chicken"
    /// (hundreds of foods) rather than "chickpeas" (a few). Nil when the last word is already whole.
    func completion(of terms: [String]) async -> [String]? {
        guard let last = terms.last else { return nil }
        let foods = await all()
        var heads: [String: Int] = [:]
        for f in foods {
            guard let word = f.head.first(where: { $0.hasPrefix(last) }) else { continue }
            heads[Self.stem(word), default: 0] += 1
        }
        // The word as typed wins only when it is itself what most matches name ("chick-n-strips" does not make "chick").
        guard let best = heads.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }),
              best.key != last else { return nil }
        return terms.dropLast() + [best.key]
    }

    /// The best matches for what was typed, best first. Every word typed must start a word of the name.
    func search(_ query: String, limit: Int = 12) async -> [Food] {
        await scored(query, limit: limit).map(\.food)
    }

    /// `search` with each match's score, so a caller can tell a close second from a distant one.
    func scored(_ query: String, limit: Int = 12) async -> [(food: Food, score: Double)] {
        // Typos are fixed here, so every screen that searches forgives them, not only typing in Add ("freddi
        // espresso" was found in Add and missed in the food sheet's list).
        let terms = Self.terms(await corrected(query))
        guard !terms.isEmpty else { return [] }
        let foods = await all()
        var scored: [(Double, Food)] = []
        scored.reserveCapacity(64)
        for f in foods {
            guard let s = Self.score(f, terms: terms) else { continue }
            scored.append((s, f))
        }
        // BLS adds what USDA lacks: a BLS food whose words all appear in a USDA match ("Olive oil" beside
        // "Oil, olive, salad or cooking") is the same food without USDA's portions, so it is left out.
        let usdaWords = scored.filter { $0.1.source == "usda" }.map { Set($0.1.words) }
        scored.removeAll { entry in
            guard entry.1.source == "bls" else { return false }
            let words = Set(entry.1.words)
            return usdaWords.contains { words.isSubset(of: $0) }
        }
        scored.sort { $0.0 > $1.0 }
        var out = scored.prefix(limit).map { (food: $0.1, score: $0.0) }
        if let pinned = Self.everyday[terms.joined(separator: " ")] {
            // The everyday foods for these words lead, scored as the best match.
            let byName = Dictionary(foods.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
            let top = (out.first?.score ?? 0) + 1
            let first = pinned.compactMap { byName[$0] }.map { (food: $0, score: top) }
            out = first + out.filter { f in !first.contains { $0.food.id == f.food.id } }
            out = Array(out.prefix(limit))
        }
        return out
    }

    /// Words of a query: lower case, numbers and filler dropped, plurals folded ("eggs" → "egg").
    static func terms(_ query: String) -> [String] {
        let query = fold(query)
        let filler: Set<String> = ["a", "an", "of", "and", "with", "the", "some", "x", "g", "ml", "gr", "grams", "cup", "cups",
                                   "slice", "slices", "piece", "pieces", "large", "medium", "small", "half", "bowl", "plate"]
        return query.lowercased()
            .split(whereSeparator: { !$0.isLetter })
            .map(String.init)
            .filter { $0.count >= 2 && !filler.contains($0) }
            .map(stem)
    }

    /// Lower case without accents, so "μουσακας" finds "Μουσακάς" and "puree" finds "purée".
    static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
    }

    /// Plural to singular, the common English shapes only: "berries" → "berry", "tomatoes" → "tomato", "eggs" → "egg".
    static func stem(_ w: String) -> String {
        if w.hasSuffix("ies"), w.count > 4 { return String(w.dropLast(3)) + "y" }
        if w.hasSuffix("oes"), w.count > 4 { return String(w.dropLast(2)) }
        if w.hasSuffix("s"), !w.hasSuffix("ss"), !w.hasSuffix("us"), w.count > 3 { return String(w.dropLast()) }
        return w
    }

    /// Forms people rarely mean unless they say so.
    private static let unusual: Set<String> = ["dried", "dehydrated", "powder", "powdered", "frozen", "canned", "concentrate",
                                               "imitation", "substitute", "formula", "infant", "mix", "prepared", "industrial",
                                               "commercial", "salted", "unenriched", "glucose", "flour", "low", "reduced",
                                               "nugget", "breaded", "baby", "toddler", "shake", "bar", "candy", "candie", "syrup"]
    /// Forms people mean when they say nothing more.
    private static let plain: Set<String> = ["whole", "white", "raw", "cooked", "brewed", "regular", "plain", "fresh", "fluid",
                                             "boiled", "roasted", "grilled", "steamed"]

    /// The everyday food people mean by these words. Matched before the ranking, so "milk" is a glass of milk.
    static let everyday: [String: [String]] = [
        "milk": ["Milk, whole, 3.25% milkfat, with added vitamin D", "Milk, reduced fat, fluid, 2% milkfat, with added vitamin A and vitamin D"],
        "chicken breast": ["Chicken, broilers or fryers, breast, meat only, cooked, roasted"],
        "chicken": ["Chicken, broilers or fryers, breast, meat only, cooked, roasted", "Chicken, broilers or fryers, thigh, meat only, cooked, roasted"],
        "chicken thigh": ["Chicken, broilers or fryers, thigh, meat only, cooked, roasted"],
        "salmon": ["Fish, salmon, Atlantic, farmed, cooked, dry heat", "Fish, salmon, Atlantic, wild, cooked, dry heat"],
        "almond": ["Nuts, almonds", "Nuts, almonds, dry roasted, without salt added"],
        "tuna": ["Fish, tuna, light, canned in water, drained solids"],
        "cheese": ["Cheese, cheddar", "Cheese, feta", "Cheese, mozzarella, whole milk"],
        "apple": ["Apples, raw, with skin"],
        "rice": ["Rice, white, long-grain, regular, enriched, cooked", "Rice, brown, long-grain, cooked"],
        "pasta": ["Pasta, cooked, enriched, without added salt"],
        "spaghetti": ["Pasta, cooked, enriched, without added salt"],
        "bread": ["Bread, white, commercially prepared", "Bread, whole-wheat, commercially prepared"],
        "toast": ["Bread, white, commercially prepared, toasted", "Bread, whole-wheat, commercially prepared, toasted"],
        "tomato": ["Tomatoes, red, ripe, raw, year round average"],
        "potato": ["Potatoes, baked, flesh and skin, without salt"],
        "yogurt": ["Yogurt, plain, whole milk", "Yogurt, Greek, plain, whole milk"],
        "orange": ["Oranges, raw, all commercial varieties"],
        "grape": ["Grapes, red or green (European type, such as Thompson seedless), raw"],
        "steak": ["Beef, short loin, t-bone steak, bone-in, separable lean only, trimmed to 1/8\" fat, choice, cooked, grilled"],
        "minced beef": ["Beef, ground, 85% lean meat / 15% fat, patty, cooked, pan-broiled"],
        "ground beef": ["Beef, ground, 85% lean meat / 15% fat, patty, cooked, pan-broiled"],
        "tofu": ["Tofu, firm, prepared with calcium sulfate and magnesium chloride (nigari)"],
        "cucumber": ["Cucumber, with peel, raw"],
        "coffee": ["Beverages, coffee, brewed, prepared with tap water"],
        "tea": ["Beverages, tea, black, brewed, prepared with tap water"],
        "wine": ["Alcoholic beverage, wine, table, red", "Alcoholic beverage, wine, table, white"],
        "beer": ["Alcoholic beverage, beer, regular, all"],
        "latte": ["Latte (2% milk)", "Latte (oat milk)"],
        "oat latte": ["Latte (oat milk)"],
        "oat milk latte": ["Latte (oat milk)"],
        "cappuccino": ["Cappuccino (2% milk)"],
        "flat white": ["Flat white (whole milk)"],
        "espresso": ["Beverages, coffee, brewed, espresso, restaurant-prepared"],
        // Greek iced coffees: the same coffee over ice, unsweetened unless said.
        "freddo espresso": ["Beverages, coffee, brewed, espresso, restaurant-prepared"],
        "freddo": ["Beverages, coffee, brewed, espresso, restaurant-prepared"],
        "freddo cappuccino": ["Cappuccino (2% milk)"],
    ]

    static func score(_ f: Food, terms: [String]) -> Double? {
        var total = 0.0
        for (i, t) in terms.enumerated() {
            let hit: Int
            if let exact = f.words.firstIndex(of: t) {
                hit = exact
                total += 14
            } else if let prefix = f.words.firstIndex(where: { $0.hasPrefix(t) }) {
                hit = prefix
                total += 3
            } else {
                return nil
            }
            if f.head.contains(t) { total += 10 }
            if i == 0, f.words.first == t { total += 12 }
            total -= Double(hit) * 0.8
        }
        let said = Set(terms)
        let extra = f.head.filter { !said.contains($0) }.count
        total += extra == 0 ? 10 : -Double(extra) * 6
        for w in f.words {
            if unusual.contains(w) && !said.contains(w) { total -= 8 }
            if plain.contains(w) && !said.contains(w) { total += 2.5 }
        }
        if f.branded { total -= 10 }
        total -= Double(f.segments) * 1.4
        total -= Double(f.name.count) * 0.04
        if !f.portions.isEmpty { total += 4 }
        return total
    }

    // MARK: Loading

    private static func load() -> [Food] {
        func table(_ name: String, source: String) -> [Food] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "deflate"),
                  let packed = try? Data(contentsOf: url),
                  let raw = try? (packed as NSData).decompressed(using: .zlib) as Data,
                  let text = String(data: raw, encoding: .utf8) else { return [] }
            return parse(text, source: source)
        }
        return table("usda-foods", source: "usda") + table("bls-foods", source: "bls")
            + table("dish-foods", source: "dish")
    }

    /// The table's text: two header lines (`#cats`, `#cols`), then one food per line:
    /// fdcId, name, category index, one column per nutrient (empty = unknown), portions "label=grams|…".
    private static let transparent: Set<String> = ["beverages", "beverage", "alcoholic", "nuts", "fish", "seeds", "spices"]

    static func parse(_ text: String, source: String = "usda") -> [Food] {
        var cats: [String] = []
        var cols: [Nutrient?] = []
        var out: [Food] = []
        out.reserveCapacity(7600)   // per table
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false)
            if f.first == "#cats" { cats = f.dropFirst().map(String.init); continue }
            if f.first == "#cols" { cols = f.dropFirst().map { Nutrient(rawValue: String($0)) }; continue }
            guard f.count >= 3 + cols.count, let id = Int(f[0]) else { continue }
            var n = Nutrients()
            for (i, nutrient) in cols.enumerated() {
                guard let nutrient, let v = Double(f[3 + i]) else { continue }
                n[nutrient] = v
            }
            let portions: [FoodServing] = f.count > 3 + cols.count
                ? f[3 + cols.count].split(separator: "|").compactMap { p in
                    guard let eq = p.lastIndex(of: "="), let g = Double(p[p.index(after: eq)...]), g > 0 else { return nil }
                    return FoodServing(label: String(p[..<eq]), grams: g)
                }
                : []
            let name = String(f[1])
            // After the portions, a dish's own-language names: "el=Μουσακάς|ka=…".
            let localNames: [String: String] = f.count > 4 + cols.count
                ? Dictionary(f[4 + cols.count].split(separator: "|").compactMap { pair in
                    pair.firstIndex(of: "=").map { (String(pair[..<$0]), String(pair[pair.index(after: $0)...])) }
                  }, uniquingKeysWith: { a, _ in a })
                : [:]
            var segs = fold(name).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            // "Beverages, coffee, brewed": the head is the coffee, not the shelf it sits on.
            while segs.count > 1, segs[0].split(separator: " ").allSatisfy({ transparent.contains(String($0)) }) {
                segs.removeFirst()
            }
            let localWords = localNames.values.flatMap { fold($0).split(whereSeparator: { !$0.isLetter }).map(String.init) }
            let words = segs.joined(separator: " ").split(whereSeparator: { !$0.isLetter }).map { stem(String($0)) } + localWords
            let head = segs[0].split(whereSeparator: { !$0.isLetter }).map { stem(String($0)) }
            let branded = name.split(separator: " ").contains { w in w.count >= 4 && w.allSatisfy { $0.isUppercase || !$0.isLetter } && w.contains { $0.isLetter } }
            let cat = Int(f[2]).flatMap { cats.indices.contains($0) ? cats[$0] : nil } ?? ""
            out.append(Food(id: id, source: source, name: name, localNames: localNames, category: cat, per100g: n, portions: portions, words: words, head: head,
                            segments: segs.count, branded: branded))
        }
        return out
    }
}

extension FoodDatabase.Food {
    /// As a candidate for the food sheet: 100 g first (the reference the nutrients describe), then its portions,
    /// the one people usually eat first.
    var candidate: FoodCandidate {
        FoodCandidate(id: "\(source)-\(id)", name: shownName, source: source,
                      servings: [FoodServing(label: "100 g", grams: 100)] + rankedPortions, nutrients: per100g)
    }

    /// The dish's own-language name when the app runs in that language ("Μουσακάς" in Greek), else the English one.
    var shownName: String {
        let language = AppLanguage.activeLocale.language.languageCode?.identifier ?? "en"
        return localNames[language] ?? name
    }

    /// Spoonfuls are how oils, butter, honey and spreads are eaten; cups are how drinks, cereals and grains are.
    private var spooned: Bool { ["Fats and Oils", "Sweets", "Spices and Herbs"].contains(category) || words.contains("butter") }
    private var poured: Bool {
        ["Beverages", "Dairy and Egg Products", "Breakfast Cereals", "Cereal Grains and Pasta", "Soups, Sauces, and Gravies"].contains(category)
            && !words.contains("egg") && !words.contains("cheese")
    }

    /// The portions, best first: one counted thing ("1 large", "1 medium", "1 slice") for most foods.
    var rankedPortions: [FoodServing] {
        func score(_ p: FoodServing) -> Double {
            let l = p.label.lowercased()
            var s = 0.0
            let counted = ["large", "medium", "small", "egg", "slice", "piece", "fruit", "each", "item", "serving", "fillet",
                           "breast", "thigh", "drumstick", "link", "patty", "sandwich", "bar", "cookie", "muffin", "bagel",
                           "roll", "can", "bottle", "glass", "container", "pot", "tortilla", "stalk", "spear", "clove", "whole"]
            if counted.contains(where: { l.contains($0) }) { s += 6 }
            // Eggs are counted large; most fruit and vegetables medium.
            if l.contains("medium") { s += words.contains("egg") ? 0 : 1 }
            if l.contains("large"), words.contains("egg"), !l.contains("extra") { s += 2 }
            if l.contains("cup") { s += poured ? 5 : -2 }
            if l.contains("tbsp") || l.contains("tablespoon") { s += spooned ? 7 : -5 }
            if l.contains("tsp") || l.contains("teaspoon") { s += spooned ? 4 : -5 }
            if l.contains("oz") { s -= 1 }
            if l.contains("(") { s -= 2 }
            if l.contains("nlea") { s += 1 }
            // A "portion" over a kilo is a whole roast or a carton, not a meal.
            if let g = p.grams, g > 700 { s -= 6 }
            return s
        }
        return portions.enumerated().sorted { a, b in
            let (sa, sb) = (score(a.element), score(b.element))
            return sa != sb ? sa > sb : a.offset < b.offset
        }.map(\.element)
    }
}
