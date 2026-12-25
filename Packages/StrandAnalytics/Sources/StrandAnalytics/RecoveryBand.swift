import Foundation

/// The heart-rate band a guarded session stays inside: the higher today's recovery, the higher the band.
///
/// Set as a share of heart-rate reserve (max minus resting). The top runs from 60 % at recovery 0 to 82 % at
/// recovery 100, and the band is 15 points of the reserve deep. Without a recovery it sits halfway.
public struct RecoveryBand: Codable, Equatable, Sendable {
    public static let topAtLowest = 0.60
    public static let topAtHighest = 0.82
    public static let depth = 0.15

    /// Beats a minute, both inside the band.
    public let low: Int
    public let high: Int
    /// No recovery yet today, so the band is the one for a middling day.
    public let isNeutral: Bool

    /// `recovery` is 0…100. Nil when the two heart rates cannot carry a band.
    public init?(recovery: Double?, restingHR: Double, maxHR: Double) {
        guard restingHR.isFinite, maxHR.isFinite, restingHR >= 25, maxHR <= 230, maxHR - restingHR >= 40 else { return nil }
        let known = recovery.flatMap { $0.isFinite ? min(100, max(0, $0)) : nil }
        let top = Self.topAtLowest + (Self.topAtHighest - Self.topAtLowest) * (known ?? 50) / 100
        let reserve = maxHR - restingHR
        low = Int((restingHR + reserve * (top - Self.depth)).rounded())
        high = Int((restingHR + reserve * top).rounded())
        isNeutral = known == nil
    }

    /// Whether a stored band is still one a coach can use.
    public var isValid: Bool { low >= 30 && high <= 230 && low < high }
}

/// Says when the strap should buzz during a guarded session: once each time heart rate leaves the band, and
/// never twice within `minimumGapSec`, so an hour of drifting costs the strap's battery a handful of buzzes.
///
/// Pure: seconds and beats in, a cue or nothing out. Under the band counts only once the band was reached,
/// so a warm-up is silent.
public struct RecoveryBandCoach: Sendable {
    /// Seconds outside before it counts as having left.
    public static let dwellSec = 20
    /// Seconds back inside before leaving can count again.
    public static let settleSec = 10
    /// Seconds between any two buzzes.
    public static let minimumGapSec = 180
    /// A longer silence from the strap starts the count over.
    public static let maxSampleGapSec = 10
    /// Beats inside the edge that count as back in the band, so a pulse on the edge does not re-arm.
    public static let margin = 2

    public enum Cue: Equatable, Sendable {
        /// Under the band: a bit more.
        case push
        /// Over the band: ease off.
        case easeOff
    }

    private enum Side { case under, inside, over }

    private var band: RecoveryBand?
    /// In the band since the last buzz, or not yet buzzed.
    private var armed = true
    private var reached = false
    private var side: Side?
    private var sideSince = 0
    private var lastSampleAt: Int?
    private var lastCueAt: Int?

    public init() {}

    /// One reading. `active` is false while the session is paused or the strap is off; the band has to be
    /// reached again after that, and the gap since the last buzz still counts.
    public mutating func update(now: Int, bpm: Int?, band: RecoveryBand?, active: Bool) -> Cue? {
        guard let band, band.isValid else { self = Self(); return nil }
        if band != self.band {
            let last = lastCueAt
            self = Self()
            lastCueAt = last
            self.band = band
        }
        guard active else {
            side = nil; reached = false; armed = true; lastSampleAt = nil
            return nil
        }
        guard let bpm, (30...230).contains(bpm) else { side = nil; return nil }
        if let lastSampleAt, now - lastSampleAt > Self.maxSampleGapSec || now < lastSampleAt { side = nil }
        lastSampleAt = now

        let current: Side = bpm < band.low ? .under : bpm > band.high ? .over : .inside
        if current != side { side = current; sideSince = now }

        if current == .inside {
            // Near the edge it keeps waiting; two beats in, it settles.
            let settled = bpm >= band.low + Self.margin && bpm <= band.high - Self.margin
            if !settled { sideSince = now }
            if now - sideSince >= Self.settleSec { armed = true; reached = true }
            return nil
        }
        if current == .over { reached = true }
        guard armed, reached, now - sideSince >= Self.dwellSec else { return nil }
        if let lastCueAt, now >= lastCueAt, now - lastCueAt < Self.minimumGapSec { return nil }
        armed = false
        lastCueAt = now
        return current == .over ? .easeOff : .push
    }
}
