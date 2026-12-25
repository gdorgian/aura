import XCTest
@testable import StrandTraining

final class SessionIdeaTests: XCTestCase {
    private func idea(ill: Bool = false, trained: Bool = false, recovery: Double? = 70, planned: String? = nil,
                      next: String? = nil) -> SessionIdea? {
        SessionIdea.today(ill: ill, trained: trained, recovery: recovery, planned: planned, next: next)
    }

    func testThePlanComesBeforeTheRotation() {
        XCTAssertEqual(idea(planned: "Legs", next: "Push"), .planned("Legs", lighter: false))
        XCTAssertEqual(idea(next: "Push"), .next("Push"))
    }

    func testLowRecoveryAsksForLess() {
        XCTAssertEqual(idea(recovery: 20, planned: "Legs"), .planned("Legs", lighter: true))
        XCTAssertEqual(idea(recovery: 20, next: "Push"), .easy)
        XCTAssertEqual(idea(recovery: 33.9), .easy)
    }

    func testWithoutRoutinesItFollowsRecovery() {
        XCTAssertEqual(idea(recovery: 34), .steady)
        XCTAssertEqual(idea(recovery: 66), .steady)
        XCTAssertEqual(idea(recovery: 67), .hard)
    }

    func testNothingWhenIllOrTrained() {
        XCTAssertNil(idea(ill: true, planned: "Legs"))
        XCTAssertNil(idea(trained: true, planned: "Legs"))
    }

    func testWithoutRecoveryOnlyAPlanIsOffered() {
        XCTAssertEqual(idea(recovery: nil, planned: "Legs"), .planned("Legs", lighter: false))
        XCTAssertNil(idea(recovery: nil, next: "Push"))
    }
}
