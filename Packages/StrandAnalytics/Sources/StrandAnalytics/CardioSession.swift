import Foundation
import WhoopStore

// MARK: - Cardio, in the units the sport is actually measured in
//
// The strength lane got a screen that says what a session held and whether it is moving. Cardio never
// had the equivalent: a run, a ride and a swim all arrived as "duration, average heart rate, calories",
// which is the one description under which they are indistinguishable. A 42-minute run says nothing
// until it says 7.6 km at 5:31 /km; a ride says nothing until it says 31 km/h.
//
// This file derives exactly the figures those questions need, and NOTHING that needs a model:
//
//   • pace and speed  — distance over time. Arithmetic on two measured quantities.
//   • beats per km    — average heart rate spent per kilometre covered. Also arithmetic, and the one
//                       figure here that is genuinely comparable across weeks for the same sport.
//   • weekly totals   — sessions, moving time, distance, calories, Effort.
//   • cardio load     — the session Effort values, compared with the wearer's own recent baseline.
//                       Effort is derived from heart-rate TRIMP; moving time remains a separate total.
//   • bests           — longest, farthest, fastest average pace within a band of session lengths.
//
// ## What is deliberately not here
//
// No "cardio fitness score", no VO2max estimate, no training-zone prescription, no "you should run
// slower". Beats per kilometre is offered as a MEASURED figure with an explicit warning attached at
// the call site: it moves with heat, hills, wind and sleep, so a single pair of sessions says nothing
// and the caller must present a trend or nothing at all.
//
// Splits are also absent, and that is a data limit rather than a choice: a stored `WorkoutRow` carries
// one distance and one duration, so a per-kilometre split would have to be invented by dividing them —
// which would draw a perfectly flat pace chart for a run that had none.

/// What kind of cardio a stored sport label is, and therefore which readout it deserves.
///
/// Matched on the STORED label, which is a cross-platform stable string (never localized — see
/// `WorkoutCatalog`), lowercased and stripped of punctuation so "Treadmill run", "treadmill_run" and
/// "TreadmillRun" all land together. Anything unrecognised is `.unknown` and gets the neutral readout:
/// a sport this build has never seen must still show its duration and heart rate.
public enum CardioModality: String, Equatable, Sendable, CaseIterable, Codable {
    case foot, cycling, swimming, rowing, other, strength, unknown

    /// Whether this modality belongs in the cardio lane at all. Strength sessions do not: they have
    /// their own screen, and folding them in is how "average pace" ends up printed on a bench day.
    public var isCardio: Bool {
        switch self {
        case .strength: return false
        default:        return true
        }
    }

    /// How the sport's speed is conventionally read.
    public enum Readout: Equatable, Sendable { case pace, speed, none }

    public var readout: Readout {
        switch self {
        case .foot, .swimming:      return .pace     // minutes per kilometre / per 100 m
        case .cycling, .rowing:     return .speed    // kilometres per hour
        case .other, .unknown:      return .none
        case .strength:             return .none
        }
    }

    /// Whether this sport's pace is read per 100 METRES rather than per kilometre.
    ///
    /// Swimming is the one that differs, and it differs by convention rather than by arithmetic: every
    /// pool clock, every set written on a whiteboard and every swimmer talks in "1:37 per hundred".
    /// Showing a swim as "4:37 /km" is technically the same number and is read by nobody — the header
    /// above already said as much, but only the comment knew. This is the property that lets the
    /// display layer act on it.
    public var usesPerHundredMetres: Bool { self == .swimming }

    /// Locale-stable key; the display layer localizes.
    public var label: String {
        switch self {
        case .foot:      return "On foot"
        case .cycling:   return "Cycling"
        case .swimming:  return "Swimming"
        case .rowing:    return "Rowing"
        case .other:     return "Other cardio"
        case .strength:  return "Strength"
        case .unknown:   return "Unclassified"
        }
    }

    /// Classify a stored sport label.
    public static func of(sport: String) -> CardioModality {
        let key = sport.lowercased().filter { $0.isLetter || $0.isNumber }
        func has(_ needle: String) -> Bool { key.contains(needle) }

        // Strength first: "functional strength training" contains none of the cardio words, but
        // "strength" must never fall through to `.other` and start reporting a pace.
        if has("strength") || has("weightlifting") || has("bodybuilding") || has("powerlifting")
            || has("lifting") { return .strength }
        if has("run") || has("jog") || has("walk") || has("hike") || has("hiking")
            || has("trail") || has("treadmill") { return .foot }
        if has("cycl") || has("bike") || has("biking") || has("spinning") || has("peloton") { return .cycling }
        if has("swim") { return .swimming }
        if has("row") || has("kayak") || has("canoe") || has("paddle") { return .rowing }
        if has("elliptical") || has("hiit") || has("cardio") || has("stair") || has("ski")
            || has("skating") || has("rope") { return .other }
        return .unknown
    }
}
