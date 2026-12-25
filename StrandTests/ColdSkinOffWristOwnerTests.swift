import XCTest
import WhoopStore
@testable import NOOP_Staging

/// Cold skin may mark the day owner off the wrist only when the registry names a 5/MG. Every fallback keeps
/// the rule off, because a WHOOP 4.0's raw skin ADC read on the 5/MG scale looks cold.
final class ColdSkinOffWristOwnerTests: XCTestCase {

    private func device(_ id: String, brand: String = "WHOOP", model: String) -> PairedDevice {
        PairedDevice(id: id, brand: brand, model: model, peripheralId: nil, sourceKind: .liveBLE,
                     capabilities: [.hr], status: .active, addedAt: 1000, lastSeenAt: 1000)
    }

    func testAConfirmedFiveOrMGTurnsTheRuleOn() {
        for model in ["5.0 MG", "WHOOP 5.0 / MG", "5.0", "MG"] {
            XCTAssertTrue(IntelligenceEngine.coldSkinOffWrist(forOwner: "s", devices: [device("s", model: model)]),
                          model)
        }
    }

    func testEveryFallbackKeepsTheRuleOff() {
        XCTAssertFalse(IntelligenceEngine.coldSkinOffWrist(forOwner: "s", devices: [device("s", model: "4.0")]))
        XCTAssertFalse(IntelligenceEngine.coldSkinOffWrist(forOwner: "s", devices: [device("s", model: "WHOOP 4.0")]))
        // The legacy seeded label names no generation.
        XCTAssertFalse(IntelligenceEngine.coldSkinOffWrist(forOwner: "my-whoop",
                                                           devices: [device("my-whoop", model: "WHOOP")]))
        // The owner is not in the registry (an empty or failed registry read too).
        XCTAssertFalse(IntelligenceEngine.coldSkinOffWrist(forOwner: "serial-1", devices: [device("s", model: "5.0 MG")]))
        XCTAssertFalse(IntelligenceEngine.coldSkinOffWrist(forOwner: "s", devices: []))
        // A non-WHOOP owner.
        XCTAssertFalse(IntelligenceEngine.coldSkinOffWrist(forOwner: "o", devices: [device("o", brand: "Oura", model: "Ring 4")]))
    }
}
