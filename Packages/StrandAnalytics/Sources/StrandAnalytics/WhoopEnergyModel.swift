import Foundation

/// The context selected before any calorie equation runs. Heart rate is an intensity input inside a
/// context; it is never, by itself, proof that the wearer was active.
public enum EnergyContext: String, Codable, CaseIterable, Equatable, Sendable {
    case offWrist
    case sleep
    case confirmedWorkout
    case locomotion
    case sedentary
    case unresolvedElevatedHR
    case unknown
}
