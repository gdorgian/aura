import Foundation

/// When a GPS session should pause on its own and pick up again: at a red light, a stop to drink, a gate.
/// Pure; the app feeds it each fix's speed and, on foot, the pedometer's own pause and resume events.
///
/// Hysteresis both ways so a slow corner or GPS wobble never flickers it: a pause needs the speed under
/// ``Mode/stopSpeed`` for ``Mode/stopSeconds``; a resume needs it over ``Mode/moveSpeed`` for
/// ``Mode/moveSeconds``. A standing phone gets no fixes at all (the recorder asks for one every few metres),
/// so ``tick(at:)`` counts a silence as long as ``Mode/stopSeconds`` as a stop. On foot the pedometer answers faster than GPS speed settles, so its "resume" ends a
/// pause at once and its "pause" starts one as soon as GPS agrees the wearer is slow.
public struct AutoPause: Sendable {
    public enum Mode: Sendable {
        case foot, ride

        /// Metres per second.
        var stopSpeed: Double { self == .ride ? 1.0 : 0.5 }
        var moveSpeed: Double { self == .ride ? 1.6 : 1.0 }
        var stopSeconds: Double { self == .ride ? 4 : 6 }
        var moveSeconds: Double { 2 }
    }

    public enum Event: Sendable, Equatable { case pause, resume }

    public let mode: Mode
    public private(set) var paused = false
    private var slowSince: Double?
    private var fastSince: Double?
    private var pedometerStopped = false
    private var lastFix: Double?

    public init(mode: Mode) { self.mode = mode }

    /// One GPS fix's speed (m/s; negative means unknown and is ignored) at `t` seconds. Returns the change,
    /// if any.
    public mutating func speed(_ v: Double, at t: Double) -> Event? {
        guard v >= 0, v.isFinite else { return nil }
        lastFix = t
        if paused {
            slowSince = nil
            if v > mode.moveSpeed {
                if fastSince == nil { fastSince = t }
                if t - fastSince! >= mode.moveSeconds { return set(false) }
            } else {
                fastSince = nil
            }
        } else {
            fastSince = nil
            if v < mode.stopSpeed {
                if slowSince == nil { slowSince = t }
                let need = pedometerStopped ? mode.stopSeconds / 2 : mode.stopSeconds
                if t - slowSince! >= need { return set(true) }
            } else {
                slowSince = nil
            }
        }
        return nil
    }

    /// Once a second: a moving session with no fix for ``Mode/stopSeconds`` has stopped.
    public mutating func tick(at t: Double) -> Event? {
        guard !paused, let last = lastFix else { return nil }
        let need = pedometerStopped ? mode.stopSeconds / 2 : mode.stopSeconds
        return t - last >= need ? set(true) : nil
    }

    /// The pedometer saw walking or running stop (`moving == false`) or start.
    public mutating func pedometer(moving: Bool, at t: Double) -> Event? {
        pedometerStopped = !moving
        if moving && paused { return set(false) }
        return nil
    }

    private mutating func set(_ p: Bool) -> Event {
        paused = p
        slowSince = nil
        fastSince = nil
        return p ? .pause : .resume
    }
}
