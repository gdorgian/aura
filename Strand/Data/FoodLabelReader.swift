import Foundation
import WhoopStore

// MARK: - Reading a nutrition label
//
// The phone reads the label's text (Vision, on the phone); this turns the rows into nutrients. Every value
// lands in an editable field, so a misread is one tap to fix. It reads the FIRST amount on each row: on a
// European label that is the "per 100 g" column, on a US label the only column (per serving).

enum FoodLabelReader {
    struct Result: Equatable {
        /// For `reference`.
        var nutrients: Nutrients
        /// What the amounts describe: "100 g", "100 ml", or the label's serving ("2/3 cup").
        var reference: FoodServing?
        /// A second serving the label names besides the reference ("1 bar (45 g)").
        var serving: FoodServing?
    }

    /// One nutrient per keyword. Order matters: the specific ones ("saturated fat") before the general ("fat").
    private static let keys: [(words: [String], nutrient: Nutrient, unit: String)] = [
        (["saturat"], .saturatedFat, "g"), (["trans"], .transFat, "g"), (["monounsat", "mono-unsat"], .monoFat, "g"),
        (["polyunsat", "poly-unsat"], .polyFat, "g"), (["added sugar"], .addedSugar, "g"),
        (["sugar"], .sugar, "g"), (["fibre", "fiber"], .fiber, "g"),
        (["carbohydrate", "carbs", "glucides"], .carbs, "g"), (["protein"], .protein, "g"),
        (["fat", "lipid"], .fat, "g"), (["cholesterol"], .cholesterol, "mg"), (["sodium"], .sodium, "mg"),
        (["potassium"], .potassium, "mg"), (["calcium"], .calcium, "mg"), (["iron"], .iron, "mg"),
        (["magnesium"], .magnesium, "mg"), (["vitamin d"], .vitaminD, "mcg"), (["vitamin c"], .vitaminC, "mg"),
        (["caffeine"], .caffeine, "mg"), (["alcohol"], .alcohol, "g"),
    ]

    static func read(rows raw: [String]) -> Result {
        let rows = raw.map { $0.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "µg", with: "mcg") }
        var out = Nutrients()
        var salt: Double?

        for row in rows {
            let lower = row.lowercased()
            // Energy: kcal wins; "Calories 230" on US labels; kJ only when there is nothing else.
            if lower.contains("kcal") || lower.contains("calories") || lower.contains("energy") || lower.contains("kj") {
                if out[.energy] == nil, let kcal = amount(in: lower, unit: "kcal") ?? caloriesFigure(lower) {
                    out[.energy] = kcal
                    continue
                }
                if out[.energy] == nil, let kj = amount(in: lower, unit: "kj") {
                    out[.energy] = kj / 4.184
                    continue
                }
                if lower.contains("kcal") || lower.contains("kj") { continue }
            }
            if lower.contains("salt"), !lower.contains("sodium"), let g = firstAmount(after: "salt", in: lower)?.grams {
                salt = salt ?? g
                continue
            }
            for key in keys {
                guard let word = key.words.first(where: { lower.contains($0) }) else { continue }
                // "Total Fat" must not be read as saturated: that row has its own key above.
                // US labels put some amounts first: "Includes 10g Added Sugars".
                if out[key.nutrient] == nil, let a = firstAmount(after: word, in: lower) ?? leadingAmount(in: lower, before: word) {
                    out[key.nutrient] = convert(a, to: key.unit)
                }
                break
            }
        }
        if out[.sodium] == nil, let salt { out[.sodium] = salt / 2.5 * 1000 }
        return Result(nutrients: out, reference: reference(rows), serving: servingSize(rows))
    }

    // MARK: Amounts

    struct Amount: Equatable {
        var value: Double
        var unit: String
        var grams: Double? {
            switch unit {
            case "g": value
            case "mg": value / 1000
            case "mcg", "ug": value / 1_000_000
            default: nil
            }
        }
    }

    /// The first "12.5 g" after `word`, skipping a percentage (a daily value) and the word's own digits.
    static func firstAmount(after word: String, in row: String) -> Amount? {
        guard let r = row.range(of: word) else { return nil }
        let tail = String(row[r.upperBound...])
        let pattern = #"(<\s*)?(\d+(?:\.\d+)?)\s*(mcg|ug|mg|g)\b(?!\s*%)"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: tail, range: NSRange(tail.startIndex..., in: tail)),
              let num = Range(m.range(at: 2), in: tail), let unit = Range(m.range(at: 3), in: tail),
              let v = Double(tail[num]) else {
            // A bare number with no unit ("Protein 9") is grams on a label.
            if let re = try? NSRegularExpression(pattern: #"^\D*?(\d+(?:\.\d+)?)(?!\s*%)\s*$"#),
               let m = re.firstMatch(in: tail, range: NSRange(tail.startIndex..., in: tail)),
               let num = Range(m.range(at: 1), in: tail), let v = Double(tail[num]) {
                return Amount(value: v, unit: "g")
            }
            return nil
        }
        // "< 0.5 g" reads as the half of it: closer than zero, never more than the label allows.
        let less = m.range(at: 1).location != NSNotFound
        return Amount(value: less ? v / 2 : v, unit: String(tail[unit]))
    }

    /// The last "10 g" before `word`, for rows that put the amount first.
    static func leadingAmount(in row: String, before word: String) -> Amount? {
        guard let r = row.range(of: word) else { return nil }
        let head = String(row[..<r.lowerBound])
        guard let re = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)\s*(mcg|ug|mg|g)\b"#) else { return nil }
        let all = re.matches(in: head, range: NSRange(head.startIndex..., in: head))
        guard let m = all.last, let num = Range(m.range(at: 1), in: head), let unit = Range(m.range(at: 2), in: head),
              let v = Double(head[num]) else { return nil }
        return Amount(value: v, unit: String(head[unit]))
    }

    private static func amount(in row: String, unit: String) -> Double? {
        let pattern = #"(\d+(?:\.\d+)?)\s*"# + unit + #"\b"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: row, range: NSRange(row.startIndex..., in: row)),
              let num = Range(m.range(at: 1), in: row) else { return nil }
        return Double(row[num])
    }

    /// "Calories 230" (US): the number after the word.
    private static func caloriesFigure(_ row: String) -> Double? {
        guard let r = row.range(of: "calories") else { return nil }
        let tail = String(row[r.upperBound...])
        guard let re = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)"#),
              let m = re.firstMatch(in: tail, range: NSRange(tail.startIndex..., in: tail)),
              let num = Range(m.range(at: 1), in: tail) else { return nil }
        return Double(tail[num])
    }

    private static func convert(_ a: Amount, to unit: String) -> Double {
        guard let g = a.grams else { return a.value }
        switch unit {
        case "mg": return g * 1000
        case "mcg": return g * 1_000_000
        default: return g
        }
    }

    // MARK: What the amounts are for

    private static func reference(_ rows: [String]) -> FoodServing? {
        for row in rows.map({ $0.lowercased() }) {
            if row.contains("100 ml") || row.contains("100ml") { return FoodServing(label: "100 ml", grams: 100) }
            if row.contains("100 g") || row.contains("100g") { return FoodServing(label: "100 g", grams: 100) }
        }
        return nil
    }

    /// "Serving size 2/3 cup (55g)" or "Portion 45 g".
    private static func servingSize(_ rows: [String]) -> FoodServing? {
        for row in rows {
            let lower = row.lowercased()
            guard let r = lower.range(of: "serving size") ?? lower.range(of: "per serving") ?? lower.range(of: "portion") else { continue }
            // Positions from the lowercased copy are not positions in `row`: count characters instead.
            let offset = lower.distance(from: lower.startIndex, to: r.upperBound)
            let tail = String(row.dropFirst(offset)).trimmingCharacters(in: CharacterSet(charactersIn: " :"))
            guard !tail.isEmpty else { continue }
            let grams: Double? = {
                guard let re = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)\s*(g|ml)\b"#),
                      let m = re.firstMatch(in: tail, range: NSRange(tail.startIndex..., in: tail)),
                      let num = Range(m.range(at: 1), in: tail) else { return nil }
                return Double(tail[num])
            }()
            return FoodServing(label: tail, grams: grams)
        }
        return nil
    }
}
