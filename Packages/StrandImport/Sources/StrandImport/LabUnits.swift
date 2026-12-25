import Foundation

/// Converts a lab value between the units labs print, so one marker's results can share a chart:
/// mass or substance per volume ("ng/mL", "mg/dL", "nmol/L", "mIU/L"), with a molar mass where grams
/// meet moles, and HbA1c between % and mmol/mol.
public enum LabUnits {
    /// Grams per mole of the substance each marker measures.
    static let molarMass: [String: Double] = [
        "vitamin_d": 400.64, "fasting_glucose": 180.16, "total_cholesterol": 386.65, "ldl": 386.65,
        "hdl": 386.65, "non_hdl": 386.65, "triglycerides": 885.7, "creatinine": 113.12, "iron": 55.845,
        "vitamin_b12": 1355.4, "folate": 441.4, "uric_acid": 168.11, "calcium": 40.08, "magnesium": 24.305,
        "testosterone": 288.42, "cortisol": 362.46, "urea": 60.06, "bilirubin": 584.66, "free_t4": 776.87,
    ]

    private struct Parsed { let amount: Double; let base: String; let volume: Double }

    private static let prefixes: [Character: Double] = ["p": 1e-12, "n": 1e-9, "u": 1e-6, "m": 1e-3, "d": 0.1, "k": 1e3]

    /// "ng/mL" → 1e-9 g per 1e-3 L. Nil for a unit that is not an amount per volume.
    private static func parse(_ unit: String) -> Parsed? {
        let text = unit.replacingOccurrences(of: "µ", with: "u").replacingOccurrences(of: "μ", with: "u")
            .replacingOccurrences(of: " ", with: "")
        let parts = text.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else { return nil }
        func split(_ part: String, bases: [String]) -> (Double, String)? {
            for base in bases {
                if part == base { return (1, base) }
                if part.lowercased().hasSuffix(base.lowercased()), part.count == base.count + 1,
                   let scale = prefixes[Character(part.prefix(1).lowercased())] {
                    // "M" is a prefix only before "mol"; "mIU" and "MIU" are different units.
                    if base == "IU", part.first == "M" { return nil }
                    return (scale, base)
                }
            }
            return nil
        }
        guard let (amount, base) = split(parts[0].replacingOccurrences(of: "iu", with: "IU").replacingOccurrences(of: "Iu", with: "IU"),
                                         bases: ["mol", "IU", "g", "U"]),
              let (volume, liter) = split(parts[1].replacingOccurrences(of: "l", with: "L"), bases: ["L"]), liter == "L"
        else { return nil }
        return Parsed(amount: amount, base: base.lowercased() == "iu" ? "IU" : base, volume: volume)
    }

    /// The value in `to`, or nil when the two units cannot be converted for this marker.
    public static func convert(_ value: Double, from: String, to: String, key: String) -> Double? {
        let a = from.trimmingCharacters(in: .whitespaces), b = to.trimmingCharacters(in: .whitespaces)
        if a == b { return value }
        if key == "hba1c" {
            let pa = a.contains("%"), pb = b.contains("%")
            if pa, b.lowercased().contains("mol") { return (value - 2.15) * 10.929 }
            if a.lowercased().contains("mol"), pb { return value / 10.929 + 2.15 }
        }
        guard let pa = parse(a), let pb = parse(b) else { return nil }
        // Amount per litre, in the source's base.
        let perLitre = value * pa.amount / pa.volume
        switch (pa.base, pb.base) {
        case let (x, y) where x == y:
            return perLitre * pb.volume / pb.amount
        case ("g", "mol"):
            guard let mass = molarMass[key] else { return nil }
            return perLitre / mass * pb.volume / pb.amount
        case ("mol", "g"):
            guard let mass = molarMass[key] else { return nil }
            return perLitre * mass * pb.volume / pb.amount
        default:
            return nil
        }
    }
}
