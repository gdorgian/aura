import SwiftUI
import XCTest
@testable import NOOP_Staging

/// Which topic each Fitness card takes in the themes that light their cards.
@MainActor
final class FitnessLookTests: XCTestCase {
    /// Weights and cardio are told apart by colour in Aura, and stay so.
    func testWeightsAndCardioNeverShareATopic() {
        XCTAssertNotEqual(NoopFitnessLook.weights.neon, NoopFitnessLook.cardio.neon)
        XCTAssertNotEqual(NoopFitnessLook.weights.glow, NoopFitnessLook.cardio.glow)
        XCTAssertNotEqual(NoopFitnessLook.weights.neon, NoopFitnessLook.training.neon)
    }

    /// The cardio cards stand in twos: neither the one beside a card nor the one above it has its drawing.
    func testNeighbouringCardioCardsDiffer() {
        let looks = NoopFitnessSettings.Section.cardio.cards.map { NoopFitnessLook.of($0).neon }
        for i in looks.indices.dropFirst() {
            XCTAssertNotEqual(looks[i], looks[i - 1])
            if i > 1 { XCTAssertNotEqual(looks[i], looks[i - 2]) }
        }
    }

    /// A card and the page it opens are about the same thing.
    func testACardAndItsPageShareATopic() {
        let pairs: [(NoopFitnessSettings.Card, NoopFitnessMetric)] = [
            (.activeTime, .activeTime), (.activeEnergy, .activeEnergy), (.vo2, .vo2), (.recovery, .recovery),
            (.focus, .focus), (.zones, .zones), (.sets, .sets), (.volume, .volume),
        ]
        for (card, page) in pairs { XCTAssertEqual(NoopFitnessLook.of(card), NoopFitnessLook.of(page)) }
    }
}
