import Foundation
import WhoopStore

// MARK: - Food from words or a photo (Svea, opt-in)
//
// "2 eggs and toast" or a photo of the plate goes to the wearer's own AI model, only when they turned
// Svea on. The model answers in JSON; every item opens as an editable row before anything is saved.
// Words work with every provider; a photo needs a model that sees (OpenAI, OpenRouter, Anthropic, Gemini).

enum FoodAI {
    struct Item: Equatable, Identifiable {
        var id = UUID()
        var name: String
        var serving: String
        var grams: Double?
        var nutrients: Nutrients
        /// Where the numbers came from: "svea" for the model's own estimate, else the food table that gave them
        /// ("usda", "bls", "dish", a library food's source). `FoodTrust` reads it.
        var source = "svea"
        /// How many of `unit` were eaten, when the words said a count ("2 eggs"): logged as that many servings of one
        /// unit, so Edit reads "2 servings, one is 1 large · 50 g", not one serving of 100 g.
        var servings: Double = 1
        /// One serving, when `servings` is more than one ("1 large").
        var unit: String?
        /// Which kind of the food this is, when there were several to pick from ("Breast", "Fried").
        var kind: String?
        /// A pack's barcode, kept with the food when it is saved as your own.
        var barcode: String?
        /// Which of `nutrients` are borrowed from a similar food (`NutrientFill`), and from what.
        var estimate: NutrientEstimate?
        /// What the product database or a saved recipe says of how it was made. Never what a model says.
        var makeup: FoodMakeup?
        /// A mixed dish's main ingredients ("beetroot khachapuri": dough, beetroot, suluguni), each with its grams and,
        /// once matched to a published table, its own numbers; the dish is their sum (15 Nov 2026).
        var parts: [Item] = []
        /// The food's plain English name, when `name` is in another app language: the food tables are English,
        /// so this is what `grounded` looks up (16 Nov 2026).
        var matchName: String?
        var kcal: Double { nutrients[.energy] ?? nutrients.energyFromMacros }
        /// `makeup`, or the dish's main ingredients by their share of its energy.
        var madeOf: FoodMakeup? {
            if let makeup { return makeup }
            let total = parts.reduce(0) { $0 + $1.kcal }
            return FoodMakeup(parts: parts.map { FoodMakeup.Part(name: $0.name, share: total > 0 ? $0.kcal / total : 0) })
        }
        /// The weight of one serving, the base My foods keeps beside one serving's nutrients.
        var gramsPerServing: Double? { grams.map { $0 / max(servings, 0.01) } }

        /// The dish made again from its ingredients: its numbers and weight are theirs, summed.
        func rebuilt() -> Item {
            guard !parts.isEmpty else { return self }
            var out = self
            out.nutrients = Nutrients.total(parts.map(\.nutrients))
            out.estimate = .together(parts.map(\.estimate))
            let g = parts.compactMap(\.grams).reduce(0, +)
            if g > 0 { out.grams = g }
            return out
        }
    }

    /// The model's foods with published numbers where a published food matches: when every word the model named is
    /// in one built-in food's name (the search's best match) and the model gave a weight, that food's values per
    /// 100 g replace the model's, at the model's weight. The model then only judged what and how much.
    static func grounded(_ items: [Item], foods: FoodDatabase) async -> [Item] {
        var out: [Item] = []
        for item in items {
            guard item.source == "svea", let grams = item.grams, grams > 0,
                  let match = await foods.search(item.matchName ?? item.name, limit: 1).first,
                  Set(FoodDatabase.terms(item.matchName ?? item.name)).isSubset(of: Set(match.words)) else { out.append(item); continue }
            var g = item
            g.nutrients = match.per100g.scaled(by: grams / 100)
            g.source = match.source
            g.serving = "\(Int(grams.rounded())) g · \(match.candidate.name)"
            out.append(g)
        }
        // A dish's ingredients each take a published food's numbers at the weight the model gave; when every one
        // matched, the dish is their sum, so changing one changes the whole.
        for i in out.indices where !out[i].parts.isEmpty {
            var matched: [Item] = []
            for part in out[i].parts {
                guard let grams = part.grams, grams > 0, let hit = await foods.search(part.matchName ?? part.name, limit: 1).first else { continue }
                var m = part
                m.nutrients = hit.per100g.scaled(by: grams / 100)
                m.source = hit.source
                m.serving = "\(Int(grams.rounded())) g"
                matched.append(m)
            }
            if matched.count == out[i].parts.count {
                out[i].parts = matched
                out[i] = out[i].rebuilt()
            } else {
                out[i].parts = []
            }
        }
        return out
    }

    enum Failure: Error, Equatable {
        case off, noModel, noVision, unreadable, network

        var message: String {
            switch self {
            case .off: String(localized: "Turn on Svea in Settings › AI to describe or photograph food.")
            case .noModel: String(localized: "Svea has no AI model connected yet. Connect one in Settings › AI.")
            case .noVision: String(localized: "Your Svea model can't see photos. Describe the food instead, or pick a model that reads images.")
            case .unreadable: String(localized: "Svea couldn't make out a food there. Try again, or describe it.")
            case .network: String(localized: "Svea couldn't be reached. Check your connection and try again.")
            }
        }
    }

    static var prompt: String { basePrompt + "\n" + namingRule(for: AppLanguage.activeLocale) }

    /// Food names follow the app's language, not the photo's or the model's: a photo with no words gave
    /// a Russian name on an English phone (16 Nov 2026).
    static func namingRule(for locale: Locale) -> String {
        let code = locale.language.languageCode?.identifier ?? "en"
        let language = Locale(identifier: "en").localizedString(forLanguageCode: code) ?? "English"
        let rule = "Name foods and servings plainly in \(language), whatever language the person or any text in the photo uses."
        return code == "en" ? rule : rule + " Also give each food and each ingredient \"en\": its plain English name."
    }

    private static let basePrompt = """
    You estimate food for a nutrition log. Reply with JSON only, no prose:
    {"items":[{"name":"...","serving":"...","grams":0,"kcal":0,"protein":0,"carbs":0,"fat":0,"fiber":0,"sugar":0,"sodium_mg":0}]}
    For a mixed dish (khachapuri, a salad, a curry, a sandwich), also give its main ingredients with their grams in
    the portion: "ingredients":[{"name":"...","grams":0}], plain single foods a food table would list (wheat dough,
    beetroot, suluguni cheese). A plain food (an apple, a coffee) has no ingredients.
    One item per distinct food. Use typical portions when none is given. Grams and nutrients are for the
    whole portion eaten. If nothing is food, return {"items":[]}.
    When the person gives numbers (kcal, protein, carbs, fat, grams), for example from a menu or a label,
    those numbers are exact: use them as given and estimate only what they leave out. With a photo, their
    words say what is in it; trust them over what the photo seems to show.
    """

    // MARK: Asking

    static var provider: AIProvider? {
        AIProvider(rawValue: UserDefaults.standard.string(forKey: "ai.provider") ?? "")
    }

    static var model: String { UserDefaults.standard.string(forKey: "ai.model") ?? "" }

    static var canSee: Bool {
        switch provider {
        case .openAI, .openRouter, .anthropic, .gemini: true
        default: false
        }
    }

    /// An AI is set up and on, so words the phone does not know can be asked of it.
    @MainActor static var canAsk: Bool { (try? gate()) != nil }

    /// An AI that sees is set up and on: only then is a photo of a meal offered anywhere (9 Nov 2026).
    @MainActor static var canPhotograph: Bool { canSee && (try? gate()) != nil }

    @MainActor static func gate() throws -> (AIProvider, String, String) {
        guard CoachBriefScheduler.coachMasterEnabled else { throw Failure.off }
        guard let provider, !model.trimmingCharacters(in: .whitespaces).isEmpty || provider == .appleOnDevice else {
            throw Failure.noModel
        }
        let key: String
        if provider == .appleOnDevice || provider == .custom {
            key = AIKeyStore.read(for: provider.rawValue) ?? ""
        } else {
            guard let stored = AIKeyStore.read(for: provider.rawValue), !stored.isEmpty else { throw Failure.noModel }
            key = stored
        }
        return (provider, model, key)
    }

    @MainActor static func describe(_ words: String, session: URLSession = .shared) async throws -> [Item] {
        let (provider, model, key) = try gate()
        let reply: String
        do {
            reply = try await provider.client.send(key: key, model: model, systemPrompt: prompt,
                                                   messages: [(role: .user, content: words)], session: session)
        } catch {
            throw Failure.network
        }
        let items = parse(reply)
        guard !items.isEmpty else { noteUnreadable(reply); throw Failure.unreadable }
        return items
    }

    /// `jpeg`: a downscaled photo (the caller keeps it under ~1 MB).
    @MainActor static func photo(_ jpeg: Data, note: String = "", session: URLSession = .shared) async throws -> [Item] {
        let (provider, model, key) = try gate()
        guard canSee else { throw Failure.noVision }
        let ask = note.isEmpty ? "What food is in this photo, and how much?"
            : "What food is in this photo, and how much? The person says: \(note)"
        let reply: String
        do {
            reply = try await vision(provider: provider, model: model, key: key, jpeg: jpeg, text: ask, session: session)
        } catch let f as Failure {
            throw f
        } catch {
            throw Failure.network
        }
        let items = parse(reply)
        if items.isEmpty {
            noteUnreadable(reply)
            // The words alone often carry the whole meal (a recipe, a label): ask with them before giving up.
            if !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return try await describe(note, session: session) }
            throw Failure.unreadable
        }
        return items
    }

    /// The last reply that held no food, kept on the phone only, so a failure can be read back over the cable.
    static let lastUnreadableKey = "ai.food.lastUnreadable"
    private static func noteUnreadable(_ reply: String) {
        UserDefaults.standard.set(String(reply.prefix(4000)), forKey: lastUnreadableKey)
    }

    /// One photo and one question to a model that sees. `systemPrompt` defaults to the food prompt; the lab
    /// report read passes its own.
    static func vision(provider: AIProvider, model: String, key: String, jpeg: Data, text: String,
                       systemPrompt: String = prompt, session: URLSession) async throws -> String {
        let b64 = jpeg.base64EncodedString()
        switch provider {
        case .gemini:
            var out = ""
            try await provider.client.streamWithImage(key: key, model: model, systemPrompt: systemPrompt,
                                                      messages: [(role: .user, content: text)], inlineImage: b64,
                                                      session: session) { out += $0 }
            return out
        case .anthropic:
            var req = URLRequest(url: AIProvider.anthropic.endpoint, timeoutInterval: 60)
            req.httpMethod = "POST"
            req.setValue(key, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = [
                "model": model, "max_tokens": CoachOutputBudget.maxTokens, "system": systemPrompt,
                "messages": [["role": "user", "content": [
                    ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": b64]],
                    ["type": "text", "text": text]]]],
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            let json = try await performRequest(req, session: session)
            let blocks = json["content"] as? [[String: Any]] ?? []
            return blocks.compactMap { $0["text"] as? String }.joined()
        case .openAI, .openRouter:
            var req = URLRequest(url: provider.endpoint, timeoutInterval: 60)
            req.httpMethod = "POST"
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            // Older models take `max_tokens`; newer and reasoning models reject it and want
            // `max_completion_tokens` (upstream #2947). Ask the old way, and on that 400 once the new way,
            // as Svea's chat does.
            func body(modern: Bool) throws -> Data {
                try JSONSerialization.data(withJSONObject: [
                    "model": model, (modern ? "max_completion_tokens" : "max_tokens"): CoachOutputBudget.maxTokens,
                    "messages": [["role": "system", "content": systemPrompt],
                                 ["role": "user", "content": [
                                    ["type": "text", "text": text],
                                    ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(b64)"]]]]],
                ] as [String: Any])
            }
            req.httpBody = try body(modern: false)
            let json: [String: Any]
            do {
                json = try await performRequest(req, session: session)
            } catch let AICoachError.server(code, detail) where code == 400
                        && (detail.lowercased().contains("max_tokens") || detail.lowercased().contains("max_completion_tokens")
                            || detail.lowercased().contains("unsupported")) {
                req.httpBody = try body(modern: true)
                json = try await performRequest(req, session: session)
            }
            let choice = (json["choices"] as? [[String: Any]])?.first
            return ((choice?["message"] as? [String: Any])?["content"] as? String) ?? ""
        default:
            throw Failure.noVision
        }
    }

    // MARK: Reading the answer

    /// The items in a reply. Tolerates prose or a code fence around the JSON; drops anything without a
    /// name or with no energy at all.
    static func parse(_ reply: String) -> [Item] {
        let rows: [[String: Any]]
        if let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
           let data = String(reply[start...end]).data(using: .utf8),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let items = root["items"] as? [[String: Any]] {
            rows = items
        } else {
            rows = completeObjects(in: reply)
        }
        return rows.compactMap { row in
            let name = ((row["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            func num(_ k: String) -> Double? { number(row[k]) }
            var n = Nutrients()
            n[.energy] = num("kcal")
            n[.protein] = num("protein")
            n[.carbs] = num("carbs")
            n[.fat] = num("fat")
            n[.fiber] = num("fiber")
            n[.sugar] = num("sugar")
            n[.sodium] = num("sodium_mg")
            guard (n[.energy] ?? n.energyFromMacros) > 0 else { return nil }
            // Energy that disagrees with its own macros by more than a third is the model guessing twice;
            // the macros are the more checkable half.
            if let e = n[.energy], n.energyFromMacros > 0, abs(e - n.energyFromMacros) / max(e, 1) > 0.33 {
                n[.energy] = n.energyFromMacros.rounded()
            }
            let serving = ((row["serving"] as? String) ?? "1 portion").trimmingCharacters(in: .whitespacesAndNewlines)
            var item = Item(name: name, serving: serving.isEmpty ? "1 portion" : serving, grams: num("grams"), nutrients: n)
            item.matchName = english(row["en"])
            if let parts = row["ingredients"] as? [[String: Any]] {
                item.parts = parts.compactMap { part in
                    let partName = ((part["name"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !partName.isEmpty, let grams = number(part["grams"]), grams > 0 else { return nil }
                    var p = Item(name: partName, serving: "\(Int(grams.rounded())) g", grams: grams, nutrients: Nutrients())
                    p.matchName = english(part["en"])
                    return p
                }
            }
            return item
        }
    }

    /// A reply's number: 250, 2.5, or the number in a string ("12 g", "~250", "1,5").
    private static func number(_ value: Any?) -> Double? {
        if let d = value as? Double { return d.isFinite && d >= 0 ? d : nil }
        if let i = value as? Int { return i >= 0 ? Double(i) : nil }
        if let s = value as? String {
            let digits = s.replacingOccurrences(of: ",", with: ".")
                .filter { $0.isNumber || $0 == "." }
            return Double(digits)
        }
        return nil
    }

    private static func english(_ value: Any?) -> String? {
        let s = ((value as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    /// Every whole `{...}` item in a reply that was cut off before its JSON closed (a long meal and a reply
    /// limit), so the foods it did finish are kept.
    static func completeObjects(in reply: String) -> [[String: Any]] {
        guard let list = reply.range(of: "\"items\"") else { return [] }
        var out: [[String: Any]] = []
        var depth = 0, start: String.Index?, inString = false, escaped = false
        var i = list.upperBound
        while i < reply.endIndex {
            let c = reply[i]
            if inString {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
            } else if c == "\"" {
                inString = true
            } else if c == "{" {
                if depth == 0 { start = i }
                depth += 1
            } else if c == "}" {
                depth -= 1
                if depth == 0, let s = start,
                   let obj = try? JSONSerialization.jsonObject(with: Data(reply[s...i].utf8)) as? [String: Any] {
                    out.append(obj)
                }
            }
            i = reply.index(after: i)
        }
        return out
    }
}
