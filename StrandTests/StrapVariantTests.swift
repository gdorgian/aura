import XCTest
import WhoopProtocol
import WhoopStore
@testable import NOOP_Staging

final class StrapVariantTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "StrapVariantTests"

    override func setUp() { defaults = UserDefaults(suiteName: suite); defaults.removePersistentDomain(forName: suite) }
    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    private func strap(_ peripheral: String?, model: String = "WHOOP 5.0 / MG", nickname: String? = nil) -> PairedDevice {
        PairedDevice(id: "whoop-\(peripheral ?? "none")", brand: "WHOOP", model: model, nickname: nickname, peripheralId: peripheral,
                     sourceKind: .liveBLE, capabilities: [], status: .active, addedAt: 0, lastSeenAt: 0)
    }

    func testTheLastProvenVariantNamesTheStrapWhileItIsAway() {
        XCTAssertEqual(StrapVariant.name(of: strap("AA"), defaults: defaults), "WHOOP 5.0 / MG")
        StrapVariant.remember(.mg, peripheralId: "AA", defaults: defaults)
        StrapVariant.remember(.unknown, peripheralId: "AA", defaults: defaults)
        XCTAssertEqual(StrapVariant.name(of: strap("aa"), defaults: defaults), "WHOOP MG")
        StrapVariant.remember(.fiveZero, peripheralId: "BB", defaults: defaults)
        XCTAssertEqual(StrapVariant.name(of: strap("BB"), defaults: defaults), "WHOOP 5.0")
        XCTAssertEqual(StrapVariant.name(of: strap("AA"), defaults: defaults), "WHOOP MG", "each strap keeps its own")
    }

    func testANicknameAnotherModelAndNoPeripheralKeepTheirName() {
        StrapVariant.remember(.mg, peripheralId: "AA", defaults: defaults)
        XCTAssertEqual(StrapVariant.name(of: strap("AA", nickname: "Gym"), defaults: defaults), "Gym")
        XCTAssertEqual(StrapVariant.name(of: strap("AA", model: "WHOOP 4.0"), defaults: defaults), "WHOOP 4.0")
        XCTAssertEqual(StrapVariant.name(of: strap(nil), defaults: defaults), "WHOOP 5.0 / MG")
    }
}
