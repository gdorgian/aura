import Foundation
import GRDB

// MARK: - Nutrition (Aura, v53)
//
// A food you ate is two rows: its place on the day (`logEntry`, item "meal", amount = kcal) and what it
// held (`foodLog`, same id). The day log keeps working as it always has; nutrition reads `foodLog`.
// `foodItem` is the wearer's own library: foods they made, scanned, searched or logged before.

/// One nutrient Aura tracks. Values are stored per entry, already multiplied by the servings eaten.
public enum Nutrient: String, CaseIterable, Codable, Sendable {
    case energy, protein, carbs, fat, fiber, sugar, addedSugar
    case saturatedFat, transFat, monoFat, polyFat, cholesterol
    case sodium, potassium, calcium, iron, magnesium, zinc, phosphorus, chloride
    case copper, manganese, selenium, iodine, chromium, molybdenum
    case vitaminA, vitaminC, vitaminD, vitaminE, vitaminK
    case thiamin, riboflavin, niacin, pantothenicAcid, vitaminB6, biotin, folate, vitaminB12
    case caffeine, alcohol, water

    public enum Unit: String, Sendable { case kcal, g, mg, mcg, ml }
    public enum Group: String, CaseIterable, Sendable { case core, fats, minerals, vitamins, other }

    public var unit: Unit {
        switch self {
        case .energy: return .kcal
        case .protein, .carbs, .fat, .fiber, .sugar, .addedSugar, .saturatedFat, .transFat, .monoFat, .polyFat, .alcohol:
            return .g
        case .water: return .ml
        case .vitaminA, .vitaminD, .vitaminK, .biotin, .folate, .vitaminB12, .selenium, .iodine, .chromium, .molybdenum:
            return .mcg
        default: return .mg
        }
    }

    public var group: Group {
        switch self {
        case .energy, .protein, .carbs, .fiber, .sugar, .addedSugar: return .core
        case .fat, .saturatedFat, .transFat, .monoFat, .polyFat, .cholesterol: return .fats
        case .sodium, .potassium, .calcium, .iron, .magnesium, .zinc, .phosphorus, .chloride,
             .copper, .manganese, .selenium, .iodine, .chromium, .molybdenum: return .minerals
        case .vitaminA, .vitaminC, .vitaminD, .vitaminE, .vitaminK, .thiamin, .riboflavin, .niacin,
             .pantothenicAcid, .vitaminB6, .biotin, .folate, .vitaminB12: return .vitamins
        case .caffeine, .alcohol, .water: return .other
        }
    }

    /// The three that make up energy, in the order Aura shows them.
    public static let macros: [Nutrient] = [.protein, .carbs, .fat]
}

/// An amount of each nutrient. Missing means unknown, which is not the same as zero.
public struct Nutrients: Equatable, Codable, Sendable {
    public var values: [Nutrient: Double]

    public init(_ values: [Nutrient: Double] = [:]) {
        self.values = values.filter { $0.value.isFinite && $0.value >= 0 }
    }

    public subscript(_ n: Nutrient) -> Double? {
        get { values[n] }
        set { values[n] = newValue.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } }
    }

    public var kcal: Double { values[.energy] ?? 0 }
    public var isEmpty: Bool { values.isEmpty }

    /// Every amount times `factor` (servings eaten, or grams over the reference amount).
    public func scaled(by factor: Double) -> Nutrients {
        guard factor.isFinite, factor >= 0 else { return Nutrients() }
        return Nutrients(values.mapValues { $0 * factor })
    }

    /// The sum of several. A nutrient known for only some of them sums what is known.
    public static func total(_ list: [Nutrients]) -> Nutrients {
        var out: [Nutrient: Double] = [:]
        for n in list { for (k, v) in n.values { out[k, default: 0] += v } }
        return Nutrients(out)
    }

    /// Energy from the macros (4/4/9 kcal per g, alcohol 7) when no energy figure was given.
    public var energyFromMacros: Double {
        (values[.protein] ?? 0) * 4 + (values[.carbs] ?? 0) * 4 + (values[.fat] ?? 0) * 9 + (values[.alcohol] ?? 0) * 7
    }

    // Stored as {"protein": 12.5, …} so the column reads plainly and survives new keys.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode([String: Double].self)
        var out: [Nutrient: Double] = [:]
        for (k, v) in raw { if let n = Nutrient(rawValue: k) { out[n] = v } }
        self.init(out)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(Dictionary(uniqueKeysWithValues: values.map { ($0.key.rawValue, $0.value) }))
    }

    public var json: String {
        let data = (try? JSONEncoder.sorted.encode(self)) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    public init(json: String?) {
        guard let json, let data = json.data(using: .utf8),
              let n = try? JSONDecoder().decode(Nutrients.self, from: data) else { self.init(); return }
        self = n
    }
}

private extension JSONEncoder {
    static let sorted: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }()
}

/// A serving a food comes in: "1 cup" = 240 g. `grams` is nil when the label gives no weight.
public struct FoodServing: Equatable, Codable, Sendable, Hashable {
    public var label: String
    public var grams: Double?
    public init(label: String, grams: Double? = nil) {
        self.label = label
        self.grams = grams
    }
}

/// What a logged food held. Same id as its `logEntry` row.
/// Nutrients a food's own source did not give, filled from elsewhere and marked as estimates: which ones, and
/// where they came from ("Oat flakes (BLS 4.0)"). The label's own values are never in here.
public struct NutrientEstimate: Equatable, Codable, Sendable {
    public var from: String
    public var nutrients: [Nutrient]

    public init(from: String, nutrients: [Nutrient]) {
        self.from = from
        self.nutrients = nutrients
    }

    /// What is estimated in a dish made of foods with these: a sum holding one estimate is an estimate.
    public static func together(_ parts: [NutrientEstimate?]) -> NutrientEstimate? {
        let known = parts.compactMap { $0 }
        guard !known.isEmpty else { return nil }
        return NutrientEstimate(from: Set(known.map(\.from)).sorted().joined(separator: ", "),
                                nutrients: Set(known.flatMap(\.nutrients)).sorted { $0.rawValue < $1.rawValue })
    }

    var json: String { String(decoding: (try? JSONEncoder().encode(self)) ?? Data(), as: UTF8.self) }

    init?(json: String?) {
        guard let data = json?.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(NutrientEstimate.self, from: data) else { return nil }
        self = decoded
    }
}

/// What is known about how a food was made: the NOVA group its product carries in Open Food Facts, and for a
/// recipe or a dish read by ingredient, those ingredients with their share of the energy. Shares, not amounts, so
/// it holds however much was eaten. Never from a guess: a group an AI model names is not kept here.
public struct FoodMakeup: Codable, Equatable, Sendable {
    public struct Part: Codable, Equatable, Sendable {
        public var name: String
        /// Of the whole food's energy, 0 to 1.
        public var share: Double
        public var nova: Int?
        /// It has a brand or a barcode.
        public var packaged: Bool
        public init(name: String, share: Double, nova: Int? = nil, packaged: Bool = false) {
            self.name = name; self.share = share; self.nova = nova; self.packaged = packaged
        }
    }
    public var nova: Int?
    public var parts: [Part]

    /// Nil when nothing is known. A group outside 1 to 4 is not a NOVA group.
    public init?(nova: Int? = nil, parts: [Part] = []) {
        self.nova = nova.flatMap { (1...4).contains($0) ? $0 : nil }
        self.parts = parts
        if self.nova == nil, parts.isEmpty { return nil }
    }

    /// A recipe's: each ingredient's share of the energy. An ingredient that is itself a recipe brings its own parts.
    public static func of(_ ingredients: [RecipeIngredient]) -> FoodMakeup? {
        func kcal(_ i: RecipeIngredient) -> Double { i.nutrients[.energy] ?? i.nutrients.energyFromMacros }
        let total = ingredients.reduce(0) { $0 + kcal($1) }
        return FoodMakeup(parts: ingredients.flatMap { i -> [Part] in
            let share = total > 0 ? kcal(i) / total : 0
            if let inner = i.makeup?.parts, !inner.isEmpty, i.makeup?.nova == nil {
                return inner.map { Part(name: $0.name, share: $0.share * share, nova: $0.nova, packaged: $0.packaged) }
            }
            return [Part(name: i.name, share: share, nova: i.makeup?.nova, packaged: i.brand != nil || i.barcode != nil)]
        })
    }

    var json: String? { (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) } }

    init?(json: String?) {
        guard let data = json?.data(using: .utf8), let decoded = try? JSONDecoder().decode(FoodMakeup.self, from: data) else { return nil }
        self.init(nova: decoded.nova, parts: decoded.parts)
    }
}

/// Which packaged foods to ask about next: those logged before Aura kept the NOVA group (24 Dec 2026).
public enum MakeupBackfill {
    /// A product without a group is asked again after this many days, as the database keeps growing.
    public static let again = 90

    /// Up to `limit` of `barcodes` (newest first) that are due. `asked`: the day number each was last asked on.
    public static func due(_ barcodes: [String], asked: [String: Int], today: Int, limit: Int) -> [String] {
        Array(barcodes.filter { code in
            guard (8...14).contains(code.count), code.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
            guard let day = asked[code] else { return true }
            return today - day >= again || day > today
        }.prefix(limit))
    }
}

public struct FoodLogRow: Identifiable, Equatable, Sendable {
    public var id: String
    public var deviceId: String
    public var name: String
    public var brand: String?
    /// The serving it was logged in, e.g. "1 cup".
    public var serving: String?
    /// How many of `serving` were eaten.
    public var servings: Double
    /// Total grams eaten, when known.
    public var grams: Double?
    /// manual · search · barcode · label · health · svea · recipe · copy
    public var source: String
    public var barcode: String?
    /// The library food it came from, if any.
    public var foodId: String?
    /// For everything eaten (already times `servings`).
    public var nutrients: Nutrients
    public var createdAt: Int
    /// Which of `nutrients` are estimates, and from what.
    public var estimate: NutrientEstimate?
    /// Its NOVA group and ingredients, when known.
    public var makeup: FoodMakeup?

    public init(id: String, deviceId: String, name: String, brand: String? = nil, serving: String? = nil,
                servings: Double = 1, grams: Double? = nil, source: String, barcode: String? = nil,
                foodId: String? = nil, nutrients: Nutrients, createdAt: Int, estimate: NutrientEstimate? = nil,
                makeup: FoodMakeup? = nil) {
        self.estimate = estimate
        self.makeup = makeup
        self.id = id
        self.deviceId = deviceId
        self.name = name
        self.brand = brand
        self.serving = serving
        self.servings = servings
        self.grams = grams
        self.source = source
        self.barcode = barcode
        self.foodId = foodId
        self.nutrients = nutrients
        self.createdAt = createdAt
    }

    static func decode(_ row: Row) -> FoodLogRow {
        FoodLogRow(id: row["id"], deviceId: row["deviceId"], name: row["name"], brand: row["brand"],
                   serving: row["serving"], servings: row["servings"], grams: row["grams"], source: row["source"],
                   barcode: row["barcode"], foodId: row["foodId"], nutrients: Nutrients(json: row["nutrients"]),
                   createdAt: row["createdAt"], estimate: NutrientEstimate(json: row["estimate"]),
                   makeup: FoodMakeup(json: row["makeup"]))
    }
}

/// One ingredient of a recipe the wearer built: what it is, how much went in, and what that amount holds.
public struct RecipeIngredient: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var brand: String?
    /// How much went in, as the wearer would say it: "2 bananas", "250 ml", "1 scoop".
    public var amount: String
    public var grams: Double?
    /// For the whole amount that went in.
    public var nutrients: Nutrients
    /// Where its numbers came from: off · usda · label · svea · custom · library.
    public var source: String
    public var barcode: String?
    /// The one serving `amount` counts ("1 cup"), and how many of it went in, so the amount can be changed
    /// later and the numbers follow. Nil for an ingredient read as one lump ("2 bananas").
    public var serving: String?
    public var count: Double?
    /// Which of `nutrients` are estimates, and from what.
    public var estimate: NutrientEstimate?
    /// Its NOVA group, or its own ingredients when it is a recipe.
    public var makeup: FoodMakeup?

    public init(id: String = UUID().uuidString, name: String, brand: String? = nil, amount: String, grams: Double? = nil,
                nutrients: Nutrients, source: String, barcode: String? = nil, serving: String? = nil, count: Double? = nil,
                estimate: NutrientEstimate? = nil, makeup: FoodMakeup? = nil) {
        self.makeup = makeup
        self.id = id; self.name = name; self.brand = brand; self.amount = amount; self.grams = grams
        self.nutrients = nutrients; self.source = source; self.barcode = barcode
        self.serving = serving; self.count = count; self.estimate = estimate
    }

    static func decodeList(_ json: String?) -> [RecipeIngredient]? {
        guard let data = json?.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode([RecipeIngredient].self, from: data)
    }

    static func encodeList(_ list: [RecipeIngredient]?) -> String? {
        guard let list, let data = try? JSONEncoder().encode(list) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

/// A food in the wearer's library. Nutrients are for ONE `servings[0]`-sized serving.
public struct FoodItemRow: Identifiable, Equatable, Sendable {
    public var id: String
    public var deviceId: String
    public var name: String
    public var brand: String?
    public var barcode: String?
    /// custom · off (Open Food Facts) · usda · label · svea · recipe
    public var source: String
    /// The first is the reference serving the nutrients describe.
    public var servings: [FoodServing]
    public var nutrients: Nutrients
    public var favorite: Bool
    public var lastUsed: Int?
    public var useCount: Int
    public var createdAt: Int
    /// Which of `nutrients` are estimates, and from what.
    public var estimate: NutrientEstimate?
    /// A recipe the wearer built: what went into it. Nil for every other food.
    public var ingredients: [RecipeIngredient]?
    /// The product's NOVA group. A recipe's makeup is read from its ingredients: `madeOf`.
    public var makeup: FoodMakeup?
    public var madeOf: FoodMakeup? { ingredients.flatMap(FoodMakeup.of) ?? makeup }

    public init(id: String, deviceId: String, name: String, brand: String? = nil, barcode: String? = nil,
                source: String, servings: [FoodServing], nutrients: Nutrients, favorite: Bool = false,
                lastUsed: Int? = nil, useCount: Int = 0, createdAt: Int, estimate: NutrientEstimate? = nil,
                ingredients: [RecipeIngredient]? = nil, makeup: FoodMakeup? = nil) {
        self.estimate = estimate
        self.makeup = makeup
        self.ingredients = ingredients
        self.id = id
        self.deviceId = deviceId
        self.name = name
        self.brand = brand
        self.barcode = barcode
        self.source = source
        self.servings = servings.isEmpty ? [FoodServing(label: "1 serving")] : servings
        self.nutrients = nutrients
        self.favorite = favorite
        self.lastUsed = lastUsed
        self.useCount = useCount
        self.createdAt = createdAt
    }

    static func decode(_ row: Row) -> FoodItemRow {
        let servingsJSON: String? = row["servings"]
        let servings = servingsJSON.flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONDecoder().decode([FoodServing].self, from: $0) } ?? []
        return FoodItemRow(id: row["id"], deviceId: row["deviceId"], name: row["name"], brand: row["brand"],
                           barcode: row["barcode"], source: row["source"], servings: servings,
                           nutrients: Nutrients(json: row["nutrients"]), favorite: (row["favorite"] as Int) == 1,
                           lastUsed: row["lastUsed"], useCount: row["useCount"], createdAt: row["createdAt"],
                           estimate: NutrientEstimate(json: row["estimate"]),
                           ingredients: RecipeIngredient.decodeList(row["ingredients"]),
                           makeup: FoodMakeup(json: row["makeup"]))
    }
}

extension WhoopStore {

    // MARK: Logged food

    @discardableResult
    public func upsertFoodLogs(_ rows: [FoodLogRow]) async throws -> Int {
        guard !rows.isEmpty else { return 0 }
        return try syncWrite { db in
            for r in rows {
                try db.execute(sql: """
                    INSERT INTO foodLog (id, deviceId, name, brand, serving, servings, grams, source, barcode,
                                         foodId, nutrients, createdAt, estimate, makeup)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET name = excluded.name, brand = excluded.brand,
                        serving = excluded.serving, servings = excluded.servings, grams = excluded.grams,
                        source = excluded.source, barcode = excluded.barcode, foodId = excluded.foodId,
                        nutrients = excluded.nutrients, estimate = excluded.estimate, makeup = excluded.makeup
                    """, arguments: [r.id, r.deviceId, r.name, r.brand, r.serving, r.servings, r.grams, r.source,
                                     r.barcode, r.foodId, r.nutrients.json, r.createdAt, r.estimate?.json, r.makeup?.json])
            }
            return rows.count
        }
    }

    public func foodLogs(deviceId: String, ids: [String]) async throws -> [FoodLogRow] {
        guard !ids.isEmpty else { return [] }
        return try syncRead { db in
            let marks = Array(repeating: "?", count: ids.count).joined(separator: ",")
            var args: [DatabaseValueConvertible] = [deviceId]
            args += ids
            return try Row.fetchAll(db, sql: "SELECT * FROM foodLog WHERE deviceId = ? AND id IN (\(marks))",
                                    arguments: StatementArguments(args)).map(FoodLogRow.decode)
        }
    }

    /// The food logged on the days `from...to`, with the day each belongs to, in eating order.
    public func foodLogs(deviceId: String, from: String, to: String) async throws -> [(day: String, start: Int?, food: FoodLogRow)] {
        try syncRead { db in
            try Row.fetchAll(db, sql: """
                SELECT f.*, e.day AS entryDay, e.start AS entryStart FROM foodLog f
                JOIN logEntry e ON e.id = f.id AND e.deviceId = f.deviceId
                WHERE f.deviceId = ? AND e.day >= ? AND e.day <= ?
                ORDER BY e.day ASC, e.start IS NULL, e.start ASC, f.createdAt ASC
                """, arguments: [deviceId, from, to]).map { row in
                    (day: row["entryDay"], start: row["entryStart"], food: FoodLogRow.decode(row))
                }
        }
    }

    @discardableResult
    public func deleteFoodLogs(ids: [String]) async throws -> Int {
        guard !ids.isEmpty else { return 0 }
        return try syncWrite { db in
            var removed = 0
            for id in ids {
                try db.execute(sql: "DELETE FROM foodLog WHERE id = ?", arguments: [id])
                removed += db.changesCount
            }
            return removed
        }
    }

    // MARK: How old packaged food was made

    /// Barcodes of kept or logged food with nothing known about how it was made, newest first. One that another row
    /// already knows is filled from that row and left out.
    public func barcodesWithoutMakeup(deviceId: String) async throws -> [String] {
        let (open, known) = try syncRead { db -> ([String], [String: String]) in
            let open = try String.fetchAll(db, sql: """
                SELECT barcode FROM (
                    SELECT barcode, createdAt AS at FROM foodLog WHERE deviceId = ? AND makeup IS NULL AND barcode <> ''
                    UNION ALL
                    SELECT barcode, MAX(createdAt, COALESCE(lastUsed, 0)) FROM foodItem
                    WHERE deviceId = ? AND makeup IS NULL AND ingredients IS NULL AND barcode <> '')
                GROUP BY barcode ORDER BY MAX(at) DESC, barcode
                """, arguments: [deviceId, deviceId])
            guard !open.isEmpty else { return ([], [:]) }
            let rows = try Row.fetchAll(db, sql: """
                SELECT barcode, makeup FROM foodLog WHERE deviceId = ? AND makeup IS NOT NULL AND barcode <> ''
                UNION
                SELECT barcode, makeup FROM foodItem WHERE deviceId = ? AND makeup IS NOT NULL AND barcode <> ''
                """, arguments: [deviceId, deviceId])
            return (open, Dictionary(rows.map { ($0["barcode"] as String, $0["makeup"] as String) }, uniquingKeysWith: { a, _ in a }))
        }
        var left: [String] = []
        for code in open {
            if let makeup = FoodMakeup(json: known[code]) {
                try await fillMakeup(deviceId: deviceId, barcode: code, makeup)
            } else {
                left.append(code)
            }
        }
        return left
    }

    /// Writes how a product was made on every row with its barcode that says nothing yet, and touches nothing else.
    @discardableResult
    public func fillMakeup(deviceId: String, barcode: String, _ makeup: FoodMakeup) async throws -> Int {
        guard let json = makeup.json, !barcode.isEmpty else { return 0 }
        return try syncWrite { db in
            var changed = 0
            for table in ["foodLog", "foodItem"] {
                try db.execute(sql: "UPDATE \(table) SET makeup = ? WHERE deviceId = ? AND barcode = ? AND makeup IS NULL",
                               arguments: [json, deviceId, barcode])
                changed += db.changesCount
            }
            return changed
        }
    }

    // MARK: Library

    @discardableResult
    public func upsertFoodItems(_ rows: [FoodItemRow]) async throws -> Int {
        guard !rows.isEmpty else { return 0 }
        return try syncWrite { db in
            for r in rows {
                let servings = String(decoding: (try? JSONEncoder().encode(r.servings)) ?? Data("[]".utf8), as: UTF8.self)
                try db.execute(sql: """
                    INSERT INTO foodItem (id, deviceId, name, brand, barcode, source, servings, nutrients, favorite,
                                          lastUsed, useCount, createdAt, estimate, ingredients, makeup)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET name = excluded.name, brand = excluded.brand,
                        barcode = excluded.barcode, source = excluded.source, servings = excluded.servings,
                        nutrients = excluded.nutrients, favorite = excluded.favorite, lastUsed = excluded.lastUsed,
                        useCount = excluded.useCount, estimate = excluded.estimate, ingredients = excluded.ingredients,
                        makeup = excluded.makeup
                    """, arguments: [r.id, r.deviceId, r.name, r.brand, r.barcode, r.source, servings,
                                     r.nutrients.json, r.favorite ? 1 : 0, r.lastUsed, r.useCount, r.createdAt,
                                     r.estimate?.json, RecipeIngredient.encodeList(r.ingredients), r.makeup?.json])
            }
            return rows.count
        }
    }

    /// The library, most used first; favourites lead.
    public func foodItems(deviceId: String) async throws -> [FoodItemRow] {
        try syncRead { db in
            try Row.fetchAll(db, sql: """
                SELECT * FROM foodItem WHERE deviceId = ?
                ORDER BY favorite DESC, lastUsed IS NULL, lastUsed DESC, name COLLATE NOCASE ASC
                """, arguments: [deviceId]).map(FoodItemRow.decode)
        }
    }

    /// Whether the library holds any food, without reading it.
    public func hasFoodItems(deviceId: String) async throws -> Bool {
        try syncRead { db in
            try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM foodItem WHERE deviceId = ?)", arguments: [deviceId]) ?? false
        }
    }

    public func foodItem(deviceId: String, barcode: String) async throws -> FoodItemRow? {
        try syncRead { db in
            try Row.fetchOne(db, sql: "SELECT * FROM foodItem WHERE deviceId = ? AND barcode = ? LIMIT 1",
                             arguments: [deviceId, barcode]).map(FoodItemRow.decode)
        }
    }

    @discardableResult
    public func deleteFoodItems(ids: [String]) async throws -> Int {
        guard !ids.isEmpty else { return 0 }
        return try syncWrite { db in
            var removed = 0
            for id in ids {
                try db.execute(sql: "DELETE FROM foodItem WHERE id = ?", arguments: [id])
                removed += db.changesCount
            }
            return removed
        }
    }

    /// Marks a day as logged in full (`true`), as not (`false`), or clears the mark (`nil`).
    public func setFoodDayComplete(deviceId: String, day: String, complete: Bool?) async throws {
        try syncWrite { db in
            if let complete {
                try db.execute(sql: """
                    INSERT INTO foodDayMark (deviceId, day, complete) VALUES (?, ?, ?)
                    ON CONFLICT(deviceId, day) DO UPDATE SET complete = excluded.complete
                    """, arguments: [deviceId, day, complete ? 1 : 0])
            } else {
                try db.execute(sql: "DELETE FROM foodDayMark WHERE deviceId = ? AND day = ?", arguments: [deviceId, day])
            }
        }
    }

    /// The marks between two day keys, inclusive: day → logged in full or not.
    public func foodDayMarks(deviceId: String, from: String, to: String) async throws -> [String: Bool] {
        try syncRead { db in
            let rows = try Row.fetchAll(db, sql: "SELECT day, complete FROM foodDayMark WHERE deviceId = ? AND day >= ? AND day <= ?",
                                        arguments: [deviceId, from, to])
            return Dictionary(rows.map { (($0["day"] as String), ($0["complete"] as Int) != 0) }, uniquingKeysWith: { _, b in b })
        }
    }
}

/// v67: before 21 Dec 2026, a food typed in or read off a label was kept in My foods with one serving's nutrients
/// beside the grams of everything logged, so reusing it by weight halved or doubled the calories. Such a food was
/// saved at the moment it was logged, from the same numbers, so its log row proves the mistake: same time, name,
/// barcode and serving label, the food's grams equal to the log's total grams, more or less than one serving
/// logged, and every nutrient of the food times the servings equal to the log's. Only then are the grams divided
/// by the servings. Any other food is left as it is: one edited since, one with no such log row, or one whose
/// rows disagree. A repaired food no longer matches, so running this again changes nothing.
enum MyFoodsServingGramsRepair {
    static func run(_ db: Database) throws {
        let rows = try Row.fetchAll(db, sql: """
            SELECT i.id AS itemId, i.name AS itemName, i.barcode AS itemBarcode, i.servings AS itemServings,
                   i.nutrients AS itemNutrients, f.name AS logName, f.barcode AS logBarcode, f.serving AS logServing,
                   f.servings AS logServings, f.grams AS logGrams, f.nutrients AS logNutrients
            FROM foodItem i
            JOIN logEntry e ON e.deviceId = i.deviceId AND e.start = i.createdAt
            JOIN foodLog f ON f.id = e.id AND f.deviceId = e.deviceId
            WHERE i.source IN ('custom', 'label') AND i.ingredients IS NULL
              AND f.grams IS NOT NULL AND f.servings >= 0.01 AND f.servings <> 1
            """)
        var fixes: [String: [FoodServing]] = [:]
        var matches: [String: Int] = [:]
        for row in rows {
            let id: String = row["itemId"]
            let servingsJSON: String = row["itemServings"]
            guard let servings = try? JSONDecoder().decode([FoodServing].self, from: Data(servingsJSON.utf8)),
                  servings.count == 1, let grams = servings[0].grams,
                  let logGrams: Double = row["logGrams"], grams == logGrams,
                  servings[0].label == (row["logServing"] as String?),
                  (row["itemName"] as String).trimmingCharacters(in: .whitespacesAndNewlines) == (row["logName"] as String),
                  (row["itemBarcode"] as String?) == (row["logBarcode"] as String?)
            else { continue }
            let count: Double = row["logServings"]
            let item = Nutrients(json: row["itemNutrients"]), logged = Nutrients(json: row["logNutrients"])
            guard !item.isEmpty, item.values.allSatisfy({ key, value in
                logged[key].map { abs(value * count - $0) <= 1e-6 * max(1, $0) } ?? false
            }) else { continue }
            matches[id, default: 0] += 1
            fixes[id] = [FoodServing(label: servings[0].label, grams: grams / count)]
        }
        for (id, servings) in fixes where matches[id] == 1 {
            let json = String(decoding: try JSONEncoder().encode(servings), as: UTF8.self)
            try db.execute(sql: "UPDATE foodItem SET servings = ? WHERE id = ?", arguments: [json, id])
        }
    }
}
