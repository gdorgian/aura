import XCTest
import WhoopStore
@testable import StrandAnalytics

/// Pins the cardio derivations.
///
/// Two kinds of test again. The arithmetic ones (pace, speed, beats per kilometre) exist so the units
/// can never silently invert — a pace that is really a speed reads plausibly and is wrong by a factor
/// of sixty. The rest hold restraint: a strength session must never acquire a pace, a 30-metre GPS
/// artefact must not become a sprint record, and a "fastest" must only ever compare sessions of
/// comparable length.
final class CardioSessionTests: XCTestCase {

    // MARK: - Classification

    /// A strength session is not cardio, however it is spelled. This is the guard that stops "average
    /// pace" appearing on a bench day.
    func testStrengthSessionsAreNotCardio() {
        for sport in ["Strength", "Strength Training", "TraditionalStrengthTraining",
                      "Functional Strength Training", "Weightlifting", "Bodybuilding"] {
            XCTAssertFalse(CardioModality.of(sport: sport).isCardio, sport)
        }
    }

    /// The stored labels this app actually writes, each landing on the modality whose readout matches.
    func testStoredLabelsClassifyToTheRightReadout() {
        XCTAssertEqual(CardioModality.of(sport: "Running"), .foot)
        XCTAssertEqual(CardioModality.of(sport: "Treadmill walk"), .foot)
        XCTAssertEqual(CardioModality.of(sport: "Indoor cycle"), .cycling)
        XCTAssertEqual(CardioModality.of(sport: "Open-water swim"), .swimming)
        XCTAssertEqual(CardioModality.of(sport: "Row machine"), .rowing)
        XCTAssertEqual(CardioModality.of(sport: "Elliptical"), .other)
        XCTAssertEqual(CardioModality.of(sport: "Kite surfing"), .unknown)
        XCTAssertEqual(CardioModality.of(sport: "Running").readout, .pace)
        XCTAssertEqual(CardioModality.of(sport: "Cycling").readout, .speed)
        XCTAssertEqual(CardioModality.of(sport: "Elliptical").readout, .none)
    }
}

/// Pins which sports are read in which unit.
final class CardioModalityUnitTests: XCTestCase {

    /// Swimming is spoken per hundred metres — every pool clock and every written set says so. The
    /// arithmetic is identical; the unit is the part swimmers can read.
    func testOnlySwimmingIsReadPerHundredMetres() {
        XCTAssertTrue(CardioModality.swimming.usesPerHundredMetres)
        for modality in [CardioModality.foot, .cycling, .rowing, .other, .unknown, .strength] {
            XCTAssertFalse(modality.usesPerHundredMetres, "\(modality)")
        }
    }

    /// The unit question is separate from the pace-or-speed question: swimming still reports a pace.
    func testSwimmingStillReportsAPace() {
        XCTAssertEqual(CardioModality.swimming.readout, .pace)
        XCTAssertEqual(CardioModality.cycling.readout, .speed)
    }
}
