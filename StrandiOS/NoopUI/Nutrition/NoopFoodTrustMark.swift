import SwiftUI

/// How far a food's numbers can be trusted, as a mark beside its name instead of a word in its line: a seal for published
/// tables, a page for a pack's label, a sparkle for an estimate. A food of your own has none.
struct NoopFoodTrustMark: View {
    let source: String

    var body: some View {
        switch FoodTrust.of(source: source) {
        case .verified: mark("checkmark.seal.fill", NoopHTMLColor.blueLight, "Verified")
        case .label: mark("doc.text.fill", NoopHTMLColor.inkSoft, "From the label")
        case .ai: mark("sparkle", NoopHTMLColor.warm, "AI estimate")
        case .own: EmptyView()
        }
    }

    private func mark(_ symbol: String, _ tint: Color, _ label: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(tint)
            .accessibilityLabel(label.noopLocalized)
    }
}

enum NoopFoodWords {
    /// A table's portion as people say it: "0.5 breast, bone and skin removed" is "½ breast", "1 cup" stays.
    static func portion(_ label: String) -> String {
        var p = (label.components(separatedBy: " · ").first ?? label)
        p = (p.components(separatedBy: ",").first ?? p).trimmingCharacters(in: .whitespaces)
        p = p.replacingOccurrences(of: "NLEA ", with: "")
        // "1 fruit yields" (the juice of one fruit) says "1 fruit".
        p = p.replacingOccurrences(of: " yields", with: "")
        // A bracketed detail ("1 cup (8 fl oz)") repeats what the weight beside it says.
        if let r = p.range(of: #"\s*\([^)]*\)"#, options: .regularExpression) { p.removeSubrange(r) }
        // Package wording says nothing a person reads: "1 serving 9 servings per 24 oz package" is "1 serving".
        if let r = p.range(of: #"\s+[\d.]+\s+servings?\s+per\b.*$"#, options: .regularExpression) { p.removeSubrange(r) }
        let fractions = ["0.5 ": "½ ", "0.25 ": "¼ ", "0.75 ": "¾ ", "0.33 ": "⅓ "]
        // "2 × 1 large" is "2 large".
        if let r = p.range(of: #"^([\d.,½¼¾⅓]+) × 1 "#, options: .regularExpression) {
            let n = p[r].components(separatedBy: " ").first ?? ""
            p = n + " " + p[r.upperBound...]
        }
        for (a, b) in fractions where p.hasPrefix(a) { p = b + p.dropFirst(a.count) }
        return p
    }

    /// A drink, by its portions or its name, so its amount reads and types in ml (a lemonade said
    /// 100 g and offered only g, oz and lb).
    static func isDrink(name: String, portions: [String]) -> Bool { MealReader.isDrink(name: name, portions: portions) }

    /// The amount line under a food: its portion and weight, "½ breast · 70 g".
    static func amount(serving: String, grams: Double?) -> String {
        let portion = portion(serving)
        guard let grams, grams > 0, !portion.hasSuffix(" g"), !portion.hasSuffix(" ml") else { return portion }
        return "\(portion) · \(Int(grams.rounded())) g"
    }
}
