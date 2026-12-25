import Foundation
import WhoopProtocol

/// A day strain scale and target that a build can install in place of Aura's own (`DayStrainScorer.auraDayValue`
/// and the target bands of its callers). Which one a build holds is up to its `LocalModel.swift`; without one
/// every caller uses Aura's own.
public protocol StrainModel: Sendable {
    /// Changes whenever a number the model holds changes, so stored days are scored again.
    var identity: String { get }
    /// The day on 0-21. nil without usable heart rate, 0 for a measured quiet day. `endTimestamp` is the
    /// exclusive end of the day when the caller knows it.
    func dayStrain21(_ hr: [HRSample], restingHR: Double, hrMax: Double, endTimestamp: Double?) -> Double?
    /// The target band on 0-21 for a recovery percent, nil when the model has none.
    func targetBand21(recovery: Double) -> ClosedRange<Double>?
}

public enum InstalledStrain {
    /// The running app's model, set once at launch. nil in a build that has none.
    public static var model: (any StrainModel)? {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); defer { lock.unlock() }; stored = newValue }
    }
    private static let lock = NSLock()
    /// Every access is in `model`, under `lock`.
    private nonisolated(unsafe) static var stored: (any StrainModel)?

    /// The model this build carries in `bundle`, if any.
    public static func load(from bundle: Bundle) -> (any StrainModel)? { LocalModel.load(from: bundle) }
}
