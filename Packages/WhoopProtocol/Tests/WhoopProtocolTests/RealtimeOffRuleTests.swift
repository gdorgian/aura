import XCTest
@testable import WhoopProtocol

final class RealtimeOffRuleTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_796_083_200)
    private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

    func testARelaunchSendsOffOnce() {
        var r = RealtimeOffRule()
        XCTAssertTrue(r.takeOff(wanted: false))
        r.offSent(at: t0)
        XCTAssertFalse(r.takeOff(wanted: false))
    }

    func testTwoLinksInARowGetOneEach() {
        var r = RealtimeOffRule()
        XCTAssertTrue(r.takeOff(wanted: false)); r.offSent(at: t0)
        r.linkEnded()
        XCTAssertTrue(r.takeOff(wanted: false)); r.offSent(at: at(60))
        XCTAssertFalse(r.takeOff(wanted: false))
    }

    func testAConfirmedStopSendsNothingMore() {
        var r = RealtimeOffRule()
        r.onSent(); r.frameArrived(at: t0); r.offSent(at: at(1))
        r.frameArrived(at: at(2))                     // already on its way
        XCTAssertFalse(r.takeOff(wanted: false))
    }

    /// As the night of 13 Nov 2026 looks in the strap events: no stop, and the stream ran on.
    func testALostStopIsRepeatedOnce() {
        var r = RealtimeOffRule()
        r.onSent(); r.offSent(at: t0); r.frameArrived(at: at(30))
        XCTAssertTrue(r.takeOff(wanted: false)); r.offSent(at: at(30))
        r.frameArrived(at: at(90))                    // someone else's stream: left alone
        XCTAssertFalse(r.takeOff(wanted: false))
    }

    func testNothingGoesOutWhileItIsWanted() {
        var r = RealtimeOffRule()
        XCTAssertFalse(r.takeOff(wanted: true))
        XCTAssertTrue(r.takeOff(wanted: false))       // and it is still owed afterwards
    }

    func testWantedAgainASecondAfterOff() {
        var r = RealtimeOffRule()
        XCTAssertTrue(r.takeOff(wanted: false)); r.offSent(at: t0)
        r.onSent(); r.frameArrived(at: at(10))
        XCTAssertFalse(r.takeOff(wanted: true))
        r.offSent(at: at(20)); r.frameArrived(at: at(40))
        XCTAssertTrue(r.takeOff(wanted: false))       // a new need has its own repeat
    }
}
