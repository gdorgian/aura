import Foundation

/// The place where a build can put a strain model or calorie rows of its own. This source has none: Aura's own strain
/// scale scores the day, and the published Keytel rows give the active calories.
enum LocalModel {
    static func load(from bundle: Bundle) -> (any StrainModel)? { nil }

    static let activeRows: Calories.ActiveRows? = nil
}
