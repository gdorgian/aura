import Foundation

/// A rotation (A → B → C → A …): the next session is the routine after the one done last, however the week went.
/// Routines deleted since are skipped; a rotation never run starts at A.
public enum RoutineRotation {
    /// The routine to do next, or nil when fewer than two of the rotation's routines still exist.
    /// `lastDone` maps a routine id to the start of its most recent session.
    public static func next(order: [String], existing: Set<String>, lastDone: [String: Int]) -> String? {
        let live = order.filter(existing.contains)
        guard live.count >= 2 else { return nil }
        guard let latest = live.max(by: { (lastDone[$0] ?? .min) < (lastDone[$1] ?? .min) }),
              lastDone[latest] != nil, let index = live.firstIndex(of: latest) else { return live[0] }
        return live[(index + 1) % live.count]
    }

    /// The letter a routine wears in its rotation: A, B, C …
    public static func letter(_ index: Int) -> String {
        guard index >= 0 else { return "" }
        let scalars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        return index < scalars.count ? String(scalars[index]) : "\(index + 1)"
    }
}
