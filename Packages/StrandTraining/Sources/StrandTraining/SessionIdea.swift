import Foundation

/// Today's workout idea for the one morning notice: what the wearer planned, else the rotation's next routine, else
/// how hard a session fits this morning's recovery. An idea only; nothing is planned or started by it.
public enum SessionIdea: Equatable, Sendable {
    /// Planned by the wearer for today. `lighter` when recovery is low.
    case planned(String, lighter: Bool)
    /// The routine whose turn it is in the rotation.
    case next(String)
    case hard, steady, easy

    /// Aura's recovery bands: green from 67, red under 34.
    public static let greenFrom = 67.0
    public static let lowBelow = 34.0

    /// Nil when there is nothing to offer: ill, trained already, or no recovery and nothing planned.
    public static func today(ill: Bool, trained: Bool, recovery: Double?, planned: String?, next: String?) -> SessionIdea? {
        guard !ill, !trained else { return nil }
        let low = recovery.map { $0 < lowBelow } ?? false
        if let planned { return .planned(planned, lighter: low) }
        guard let recovery else { return nil }
        if low { return .easy }
        if let next { return .next(next) }
        return recovery >= greenFrom ? .hard : .steady
    }
}
