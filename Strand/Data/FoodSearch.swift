import Foundation
import StrandAnalytics
import WhoopStore

// MARK: - Finding a food
//
// Three places, in this order: the wearer's own library (on the phone), then Open Food Facts for packaged
// food (a barcode, or the words typed). A lookup sends only the barcode or the search words; nothing about
// the wearer goes with it. Open Food Facts is free, needs no key, and its data is ODbL: Aura credits it
// wherever its results are shown.

/// A food found somewhere, before it is in the library. Nutrients are for `servings[0]`.
struct FoodCandidate: Identifiable, Equatable {
    var id: String
    var name: String
    var brand: String?
    var barcode: String?
    /// custom · off · usda · label · svea
    var source: String
    /// The first is the reference the nutrients describe (for Open Food Facts: 100 g or 100 ml).
    var servings: [FoodServing]
    var nutrients: Nutrients
    /// Open Food Facts' picture of the pack (front, small). Only
    /// ever an Open Food Facts address; fetching it sends nothing but the request for that image.
    var imageURL: URL? = nil
    /// Nutrients the source did not give, filled from the closest built-in food (`NutrientFill`).
    var estimate: NutrientEstimate? = nil
    /// The NOVA group Open Food Facts gives the product, or a recipe's ingredients.
    var makeup: FoodMakeup? = nil

    var kcalPerReference: Double { nutrients[.energy] ?? nutrients.energyFromMacros }

    /// The serving most people eat: the label's own portion when it has one, else the reference.
    var usualServing: Int { servings.count > 1 ? 1 : 0 }

    func item(deviceId: String, now: Int) -> FoodItemRow {
        FoodItemRow(id: "food-" + (barcode ?? UUID().uuidString), deviceId: deviceId, name: name, brand: brand,
                    barcode: barcode, source: source, servings: servings, nutrients: nutrients, createdAt: now,
                    estimate: estimate, makeup: makeup)
    }

    init(id: String, name: String, brand: String? = nil, barcode: String? = nil, source: String,
         servings: [FoodServing], nutrients: Nutrients) {
        self.id = id
        self.name = name
        self.brand = brand
        self.barcode = barcode
        self.source = source
        self.servings = servings.isEmpty ? [FoodServing(label: "1 serving")] : servings
        self.nutrients = nutrients
    }

    init(_ item: FoodItemRow) {
        self.init(id: item.id, name: item.name, brand: item.brand, barcode: item.barcode, source: item.source,
                  servings: item.servings, nutrients: item.nutrients)
        estimate = item.estimate
        makeup = item.madeOf
    }
}

/// A product a database knows by name but not by its numbers.
struct BarcodeHint: Equatable {
    var name: String
    var brand: String?
    var imageURL: URL?
}

enum BarcodeFind: Equatable {
    case food(FoodCandidate)
    case named(BarcodeHint)
    case none
}

enum OpenFoodFacts {
    static let productURL = "https://world.openfoodfacts.org/api/v2/product/"
    static let searchURL = "https://search.openfoodfacts.org/search"
    /// Open Food Facts asks every app to name itself. A generic name: nothing that points at the wearer.
    static let userAgent = "NoopAura/1 (iOS)"
    static let fields = "code,product_name,product_name_en,brands,serving_size,serving_quantity,serving_quantity_unit,quantity,nutriments,categories_tags,nova_group,image_front_small_url,image_front_url"
    /// Open Products Facts: the same software for everything that is not food, where some supplements and drinks
    /// end up. Asked after Open Food Facts, for a barcode it does not know (15 Nov 2026).
    static let productsURL = "https://world.openproductsfacts.org/api/v2/product/"

    /// A product by barcode, or nil when Open Food Facts does not know it.
    static func product(barcode: String, session: URLSession = .shared) async throws -> FoodCandidate? {
        try await record(barcode: barcode, base: productURL, session: session).flatMap(candidate)
    }

    /// The raw product a database holds for the barcode, or nil when it does not know it.
    static func record(barcode: String, base: String, session: URLSession = .shared) async throws -> [String: Any]? {
        let digits = barcode.filter(\.isNumber)
        guard !digits.isEmpty, var url = URLComponents(string: base + digits + ".json") else { return nil }
        url.queryItems = [URLQueryItem(name: "fields", value: fields)]
        guard let u = url.url else { return nil }
        let data = try await get(u, session: session)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["status"] as? Int) == 1, let product = root["product"] as? [String: Any] else { return nil }
        return product
    }

    /// What a product without numbers still tells: its name, brand and picture.
    static func hint(_ p: [String: Any]) -> BarcodeHint? {
        let name = productName(p)
        guard !name.isEmpty else { return nil }
        return BarcodeHint(name: name, brand: brand(p),
                           imageURL: imageURL(p["image_front_small_url"]) ?? imageURL(p["image_front_url"]))
    }

    /// Plain water: its entries rarely carry numbers (often only salt), yet it has none to give. Only spring and
    /// mineral waters count: a bare "waters" tag also covers flavoured ones ("Sparkling apple"), which need figures.
    static func isPlainWater(_ p: [String: Any]) -> Bool {
        let tags = (p["categories_tags"] as? [String]) ?? []
        guard tags.contains(where: { ["en:spring-waters", "en:mineral-waters", "en:natural-mineral-waters"].contains($0) })
        else { return false }
        return !tags.contains { $0.contains("flavoured") || $0.contains("sweetened") || $0.contains("soda") || $0.contains("juice") }
    }

    private static func productName(_ p: [String: Any]) -> String {
        ((p["product_name"] as? String) ?? (p["product_name_en"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func brand(_ p: [String: Any]) -> String? {
        let b: String? = {
            if let list = p["brands"] as? [String] { return list.first }
            return (p["brands"] as? String)?.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) }
        }()
        return b?.isEmpty == true ? nil : b
    }

    /// Products matching the words, best first.
    static func search(_ words: String, limit: Int = 20, session: URLSession = .shared) async throws -> [FoodCandidate] {
        let q = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2, var url = URLComponents(string: searchURL) else { return [] }
        url.queryItems = [URLQueryItem(name: "q", value: q), URLQueryItem(name: "page_size", value: String(limit)),
                          URLQueryItem(name: "fields", value: fields)]
        guard let u = url.url else { return [] }
        let data = try await get(u, session: session)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hits = root["hits"] as? [[String: Any]] else { return [] }
        return dedupe(hits.compactMap(candidate))
    }

    /// The same product entered twice (same name, brand and energy) shows once.
    static func dedupe(_ list: [FoodCandidate]) -> [FoodCandidate] {
        var seen = Set<String>()
        return list.filter { c in
            func plain(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
            let key = [plain(c.name), plain(c.brand ?? ""), String(Int(c.kcalPerReference.rounded()))].joined(separator: "|")
            return seen.insert(key).inserted
        }
    }

    private static func get(_ url: URL, session: URLSession) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            // A product it does not have, against a server that is busy or down.
            throw URLError((400..<500).contains(code) && code != 408 && code != 429 ? .fileDoesNotExist : .badServerResponse)
        }
        return data
    }

    // MARK: Reading a product

    /// One product, or nil when it has no name or no energy figure (useless to log). Plain water counts as 0 kcal.
    static func candidate(_ p: [String: Any]) -> FoodCandidate? {
        let name = productName(p)
        guard !name.isEmpty else { return nil }
        var per100 = nutrients((p["nutriments"] as? [String: Any]) ?? [:])
        if per100[.energy] == nil, per100.energyFromMacros == 0, isPlainWater(p) {
            per100[.energy] = 0; per100[.protein] = 0; per100[.carbs] = 0; per100[.fat] = 0
        }
        guard per100[.energy] != nil || per100.energyFromMacros > 0 else { return nil }
        let brand = brand(p)
        let unit = (p["serving_quantity_unit"] as? String)?.lowercased()
        let quantity = (p["quantity"] as? String)?.lowercased() ?? ""
        let liquid = unit == "ml" || quantity.contains("ml") || quantity.range(of: #"\d\s*l\b"#, options: .regularExpression) != nil
            || isPlainWater(p)
        var servings = [FoodServing(label: liquid ? "100 ml" : "100 g", grams: 100)]
        if let grams = number(p["serving_quantity"]), grams > 0, abs(grams - 100) > 0.5 {
            let label = (p["serving_size"] as? String).map(cleanServing) ?? "1 serving"
            servings.append(FoodServing(label: label, grams: grams))
        }
        let code = (p["code"] as? String) ?? number(p["code"]).map { String(Int($0)) }
        var found = FoodCandidate(id: "off-" + (code ?? name), name: name, brand: brand?.isEmpty == true ? nil : brand,
                                  barcode: code, source: "off", servings: servings, nutrients: per100)
        found.imageURL = imageURL(p["image_front_small_url"]) ?? imageURL(p["image_front_url"])
        found.makeup = makeup(p)
        return found
    }

    /// The NOVA group a product carries, or nil.
    static func makeup(_ p: [String: Any]) -> FoodMakeup? {
        FoodMakeup(nova: number(p["nova_group"]).flatMap { Int(exactly: $0) })
    }

    /// An https picture on Open Food Facts' own image host, or nil: nothing else is ever fetched.
    static func imageURL(_ value: Any?) -> URL? {
        guard let text = value as? String, let url = URL(string: text), url.scheme == "https",
              let host = url.host, host.hasSuffix(".openfoodfacts.org") || host.hasSuffix(".openproductsfacts.org") else { return nil }
        return url
    }

    /// "1 portion (330 ml)" reads as it is; a bare "30g" gets a space.
    static func cleanServing(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return "1 serving" }
        if let r = t.range(of: #"^(\d+(?:[.,]\d+)?)\s*(g|ml)$"#, options: .regularExpression) {
            let num = t[r].prefix { $0.isNumber || $0 == "." || $0 == "," }
            let unit = t[r].dropFirst(num.count).trimmingCharacters(in: .whitespaces)
            return "\(num) \(unit)"
        }
        return t
    }

    /// Open Food Facts keeps every mass in grams per 100 g (sodium 0.4 means 400 mg). Aura keeps
    /// milligrams and micrograms where those are the usual units.
    static func nutrients(_ n: [String: Any]) -> Nutrients {
        func v(_ key: String) -> Double? { number(n[key + "_100g"]) }
        var out = Nutrients()
        if let kcal = v("energy-kcal") {
            out[.energy] = kcal
        } else if let kj = v("energy-kj") ?? v("energy") {
            out[.energy] = kj / 4.184
        }
        let grams: [(String, Nutrient)] = [("proteins", .protein), ("carbohydrates", .carbs), ("fat", .fat),
                                           ("fiber", .fiber), ("sugars", .sugar), ("added-sugars", .addedSugar),
                                           ("saturated-fat", .saturatedFat), ("trans-fat", .transFat),
                                           ("monounsaturated-fat", .monoFat), ("polyunsaturated-fat", .polyFat)]
        for (key, nutrient) in grams { if let x = v(key) { out[nutrient] = x } }
        let milli: [(String, Nutrient)] = [("cholesterol", .cholesterol), ("sodium", .sodium), ("potassium", .potassium),
                                           ("calcium", .calcium), ("iron", .iron), ("magnesium", .magnesium),
                                           ("zinc", .zinc), ("phosphorus", .phosphorus), ("vitamin-c", .vitaminC),
                                           ("vitamin-e", .vitaminE), ("vitamin-b1", .thiamin), ("vitamin-b2", .riboflavin),
                                           ("vitamin-pp", .niacin), ("vitamin-b6", .vitaminB6), ("caffeine", .caffeine)]
        for (key, nutrient) in milli { if let x = v(key) { out[nutrient] = x * 1000 } }
        let micro: [(String, Nutrient)] = [("vitamin-a", .vitaminA), ("vitamin-d", .vitaminD), ("vitamin-k", .vitaminK),
                                           ("vitamin-b12", .vitaminB12), ("vitamin-b9", .folate), ("selenium", .selenium),
                                           ("iodine", .iodine)]
        for (key, nutrient) in micro { if let x = v(key) { out[nutrient] = x * 1_000_000 } }
        // Labels in Europe give salt, not sodium: salt is 2.5 times the sodium.
        if out[.sodium] == nil, let salt = v("salt") { out[.sodium] = salt / 2.5 * 1000 }
        return out
    }

    private static func number(_ any: Any?) -> Double? {
        if let d = any as? Double { return d.isFinite ? d : nil }
        if let i = any as? Int { return Double(i) }
        if let s = any as? String { return Double(s.replacingOccurrences(of: ",", with: ".")) }
        if let n = any as? NSNumber { return n.doubleValue }
        return nil
    }
}

extension Repository {
    /// The wearer's own foods whose name or brand holds every word typed, most used first. When none does, the
    /// ones a typing slip away, closest first.
    func libraryMatches(_ words: String) async -> [FoodCandidate] {
        let terms = words.lowercased().split(separator: " ").map(String.init).filter { !$0.isEmpty }
        guard !terms.isEmpty else { return [] }
        let kept = await foodLibrary()
        let held = kept.filter { item in
            let hay = (item.name + " " + (item.brand ?? "")).lowercased()
            return terms.allSatisfy { hay.contains($0) }
        }
        return (held.isEmpty ? await Self.slipped(words, in: kept) : held).map(FoodCandidate.init)
    }

    /// Foods whose name or brand is a typing slip away from `words`, closest first, else in the order given. A word
    /// the food tables know is spelled right and is no slip: "butter" is not "Better oat bar".
    nonisolated static func slipped(_ words: String, in foods: [FoodItemRow]) async -> [FoodItemRow] {
        let right = await FoodDatabase.shared.known(words)
        return foods.enumerated().compactMap { i, item in
            NearWord.edits(query: words, name: item.name + " " + (item.brand ?? ""), right: right).map { (edits: $0, place: i, item: item) }
        }.sorted { ($0.edits, $0.place) < ($1.edits, $1.place) }.map(\.item)
    }

    /// Packaged food logged before Aura kept how a product was made: asks Open Food Facts for the group of a few
    /// barcodes and writes it on their rows. Returns whether anything was learned. Only the barcode is sent.
    /// Stops at the first failure of the network or the server; a barcode answered with no group waits 90 days.
    func learnOldPackagedFood(limit: Int = 3) async -> Bool {
        guard let store = await storeHandle(),
              let open = try? await store.barcodesWithoutMakeup(deviceId: LogBook.deviceId), !open.isEmpty else { return false }
        let key = "noop.food.makeupAsked", box = UserDefaults.bookkeeping(moving: [])
        let known = box.dictionary(forKey: key) as? [String: Int] ?? [:]
        // A barcode that has left the list is forgotten.
        var asked = known.filter { open.contains($0.key) }
        let today = Int(Date().timeIntervalSince1970 / 86_400)
        var learned = false
        for code in MakeupBackfill.due(open, asked: asked, today: today, limit: limit) {
            var product: [String: Any]?
            do {
                product = try await OpenFoodFacts.record(barcode: code, base: OpenFoodFacts.productURL)
            } catch let error as URLError where error.code == .fileDoesNotExist {
            } catch {
                break
            }
            if Task.isCancelled { break }
            asked[code] = today
            if let product, let makeup = OpenFoodFacts.makeup(product),
               let rows = try? await store.fillMakeup(deviceId: LogBook.deviceId, barcode: code, makeup), rows > 0 { learned = true }
        }
        if asked != known { box.set(asked, forKey: key) }
        return learned
    }

    /// A barcode's food, or nil when no database has its numbers.
    func lookUpBarcode(_ code: String) async -> FoodCandidate? {
        if case .food(let found) = await findBarcode(code) { return found }
        return nil
    }

    /// A barcode's food: my foods first (a scanned food stays known offline), USDA branded (when a key is set), Open Food Facts, then Open Products Facts. When a database knows the
    /// product but not its numbers, its name, brand and picture come back to start the label scan from.
    func findBarcode(_ code: String) async -> BarcodeFind {
        if let store = await storeHandle(),
           let known = try? await store.foodItem(deviceId: LogBook.deviceId, barcode: code) {
            return .food(FoodCandidate(known))
        }
        if let branded = try? await UsdaBranded.product(barcode: code) { return .food(branded) }
        var named: BarcodeHint?
        for base in [OpenFoodFacts.productURL, OpenFoodFacts.productsURL] {
            guard let p = try? await OpenFoodFacts.record(barcode: code, base: base) else { continue }
            if let found = OpenFoodFacts.candidate(p) { return .food(found) }
            if named == nil { named = OpenFoodFacts.hint(p) }
        }
        return named.map(BarcodeFind.named) ?? .none
    }
}

/// USDA FoodData Central branded foods: a product's label as its maker submitted it, found by barcode. Asked only
/// with a key (`UsdaFdcApiKey` in Info.plist, from the gitignored secrets config); sends only the barcode and the key.
enum UsdaBranded {
    static let searchURL = "https://api.nal.usda.gov/fdc/v1/foods/search"

    static var apiKey: String? { key(Bundle.main.object(forInfoDictionaryKey: "UsdaFdcApiKey") as? String) }

    /// The key as Info.plist holds it, or nil when the build has none (empty, or the unexpanded setting).
    static func key(_ raw: String?) -> String? {
        guard let key = raw?.trimmingCharacters(in: .whitespaces), !key.isEmpty, !key.hasPrefix("$(") else { return nil }
        return key
    }

    /// USDA nutrient numbers in Aura's names and units (the numbers the USDA table uses). Vitamins A and D only as
    /// µg (320, 328): branded labels often give them in IU, which is a different quantity.
    static let numbers: [String: Nutrient] = [
        "208": .energy, "203": .protein, "205": .carbs, "204": .fat, "291": .fiber, "269": .sugar, "606": .saturatedFat,
        "645": .monoFat, "646": .polyFat, "605": .transFat, "601": .cholesterol, "307": .sodium, "306": .potassium,
        "301": .calcium, "303": .iron, "304": .magnesium, "309": .zinc, "305": .phosphorus, "401": .vitaminC,
        "320": .vitaminA, "328": .vitaminD, "418": .vitaminB12, "415": .vitaminB6, "435": .folate, "404": .thiamin,
        "405": .riboflavin, "406": .niacin, "323": .vitaminE, "430": .vitaminK, "317": .selenium, "262": .caffeine,
        "221": .alcohol, "539": .addedSugar]

    /// The branded food whose barcode is `code`, per 100 g, or nil (no key, not found, or no energy).
    static func product(barcode code: String, session: URLSession = .shared) async throws -> FoodCandidate? {
        guard let key = apiKey else { return nil }
        let digits = code.filter(\.isNumber)
        guard !digits.isEmpty, var url = URLComponents(string: searchURL) else { return nil }
        url.queryItems = [URLQueryItem(name: "api_key", value: key), URLQueryItem(name: "dataType", value: "Branded"),
                          URLQueryItem(name: "query", value: query(barcode: digits)), URLQueryItem(name: "pageSize", value: "5")]
        guard let u = url.url else { return nil }
        var request = URLRequest(url: u)
        request.setValue(OpenFoodFacts.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, _) = try await session.data(for: request)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let foods = root["foods"] as? [[String: Any]] else { return nil }
        // A UPC-A and the EAN-13 of the same product differ by a leading zero.
        let trimmed = digits.drop { $0 == "0" }
        guard let food = foods.first(where: { (($0["gtinUpc"] as? String) ?? "").drop { $0 == "0" } == trimmed }) else { return nil }
        return candidate(food, barcode: digits)
    }

    /// FoodData Central matches a barcode only as stored, and stores it with 12, 13 or 14 digits (leading zeros
    /// vary), while a scan gives 12 (UPC-A) or 13 (EAN-13). One query asks for each length the code fits.
    static func query(barcode digits: String) -> String {
        let core = String(digits.drop { $0 == "0" })
        let lengths = [12, 13, 14].filter { $0 >= core.count }
        return lengths.map { "gtinUpc:" + String(repeating: "0", count: $0 - core.count) + core }.joined(separator: " OR ")
    }

    static func candidate(_ food: [String: Any], barcode: String) -> FoodCandidate? {
        var n = Nutrients()
        for entry in (food["foodNutrients"] as? [[String: Any]]) ?? [] {
            guard let number = entry["nutrientNumber"] as? String, let nutrient = numbers[number],
                  let value = (entry["value"] as? NSNumber)?.doubleValue else { continue }
            n[nutrient] = value
        }
        guard n[.energy] != nil, let name = food["description"] as? String else { return nil }
        var servings = [FoodServing(label: "100 g", grams: 100)]
        if let size = (food["servingSize"] as? NSNumber)?.doubleValue, size > 0,
           ["g", "grm", "gram", "grams"].contains(((food["servingSizeUnit"] as? String) ?? "").lowercased()) {
            let label = (food["householdServingFullText"] as? String).map { "\($0) (\(Int(size.rounded())) g)" }
                ?? "1 serving (\(Int(size.rounded())) g)"
            servings.append(FoodServing(label: label, grams: size))
        }
        return FoodCandidate(id: "usda-branded-\(barcode)", name: name.capitalized,
                             brand: (food["brandName"] as? String) ?? (food["brandOwner"] as? String),
                             barcode: barcode, source: "usda-branded", servings: servings, nutrients: n)
    }
}
