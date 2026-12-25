import Foundation

/// How accurate `EcgMeasure` is, as `Tools/EcgCheck` measured it on public ECG made to look like a WHOOP MG
/// reading (100 Hz, the strap's 1.5 Hz high-pass, 30 s readings). The app shows these beside the numbers.
/// Re-run the tool after any change to `EcgMeasure` and update them.
///
/// Measured 2026-11-29:
/// - MIT-BIH Arrhythmia Database (Moody & Mark 2001, PhysioNet): 48 records, 2,880 readings, 101,941 beats
///   labelled by cardiologists, arrhythmias included.
/// - QT Database (Laguna et al. 1997, PhysioNet): 105 records, P, QRS and T boundaries labelled by a
///   cardiologist; intervals assume the strap's filter is the measured 1.5 Hz one.
public enum EcgAccuracy {
    public static let beatsChecked = 101_941
    /// Labelled beats Aura found.
    public static let beatSensitivity = 0.9885
    /// Beats Aura found that were real.
    public static let beatPositivePredictivity = 0.9823
    /// Median heart-rate error on readings the cardiologists called all normal (1,021 readings).
    public static let heartRateMedianErrorBpm = 0.02
    /// Median RMSSD error on the same readings (966 with a value): 2.4 ms, 8 %.
    public static let rmssdMedianErrorMs = 2.4
    /// Median interval errors against the QT Database labels.
    public static let qrsMedianErrorMs = 9.0
    public static let prMedianErrorMs = 43.0
    public static let qtMedianErrorMs = 43.0
    public static let qtDatabaseRecords = 105
}
