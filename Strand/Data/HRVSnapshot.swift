import Foundation

/// The manual HRV reading: where it is stored and how long a capture runs. The capture screen is
/// Today's HRV card (`NoopAct2Day`); this keeps its key, source id and window in one place.
enum HRVSnapshot {
    /// Generic metric-series key for a manual HRV reading.
    static let metricKey = "hrv_snapshot"
    /// Source id this manual reading is stored under — its own source so it sits beside WHOOP / Apple
    /// for the per-source explorer, exactly like the other manual/imported sources.
    static let sourceId = "manual-hrv"

    /// Length of a capture in seconds. Long enough to collect ≥minBeats clean intervals at a resting
    /// rate (≈60 beats at 60 bpm) with headroom for ectopic/range rejection.
    static let captureSeconds = 60

    /// Whole seconds left for a monotonic elapsed time, never negative.
    static func remainingSeconds(elapsedMs: Int) -> Int {
        max(0, captureSeconds - elapsedMs / 1000)
    }

    /// The ingest gate: intervals on or after the 60-second deadline stay out, however late the
    /// countdown timer fires.
    static func captureWindowOpen(elapsedMs: Int) -> Bool {
        elapsedMs < captureSeconds * 1000
    }
}
