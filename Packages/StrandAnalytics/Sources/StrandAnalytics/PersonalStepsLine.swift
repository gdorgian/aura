import Foundation

/// The steps-a-minute line above which a light bout is logged as a workout without asking, learned from
/// the wearer's own answers to "Workout, or just a busy hour?".
///
/// One wearer's labels (23 Nov 2026) showed heart rate cannot tell a light workout from a busy hour, and
/// steps a minute was the only signal that separated them (AUC 0.83). A learned gate over more features did
/// no better, so this learns one number per wearer, which a handful of answers can move.
///
/// Pure: no storage, no clock.
public enum PersonalStepsLine {
    /// Until the wearer has answered enough, light bouts under this are asked about.
    public static let defaultLine = 60.0
    /// The line never drops below the detector's own floor nor above a brisk walk.
    public static let floor = ActivityBoutDetector.lightMinStepsPerMin
    public static let ceiling = 95.0
    /// Answers of each kind needed before the line moves.
    public static let minAnswersEach = 3

    /// The line from past answers: midway between the median steps a minute of the bouts the wearer called
    /// a workout and of those they called a busy hour, clamped. The default until both sides have enough.
    ///
    /// Only when the workouts clearly step more than the busy hours. Where the two overlap (in recorded
    /// answers they did: medians 38 and 41), no line separates them, and a midpoint would start logging busy
    /// hours as workouts; then every light bout stays a question (`ceiling`).
    public static func line(workouts: [Double], busy: [Double]) -> Double {
        guard workouts.count >= minAnswersEach, busy.count >= minAnswersEach else { return defaultLine }
        let w = median(workouts), b = median(busy)
        guard w > b + minSeparation else { return ceiling }
        return min(ceiling, max(floor, (w + b) / 2))
    }

    /// How far apart the two medians must be before the line moves, in steps a minute.
    public static let minSeparation = 10.0

    static func median(_ xs: [Double]) -> Double {
        let s = xs.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}
