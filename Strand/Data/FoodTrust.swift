import Foundation

/// How far a food's numbers can be trusted, from where they came. Every food the sheet offers
/// says which it is:
/// - verified: a published food composition table (USDA, BLS 4.0, or a dish's published value).
/// - label: a product's own label, as its maker gave it (USDA branded foods) or as volunteers typed it from the
///   pack (Open Food Facts), or as the wearer photographed it.
/// - ai: Svea's estimate, used only when nothing published or labelled was found.
/// - own: what the wearer typed.
/// Nutrients a label left out and Aura filled are marked apart, per nutrient (`NutrientEstimate`).
enum FoodTrust: Equatable {
    case verified, label, ai, own

    static func of(source: String) -> FoodTrust {
        switch source {
        case "usda", "bls", "dish": return .verified
        case "off", "usda-branded", "label": return .label
        case "svea": return .ai
        default: return .own
        }
    }

    /// The words shown beside the food; nil for the wearer's own.
    var title: String? {
        switch self {
        case .verified: return String(localized: "Verified")
        case .label: return String(localized: "From the label")
        case .ai: return String(localized: "AI estimate")
        case .own: return nil
        }
    }
}
