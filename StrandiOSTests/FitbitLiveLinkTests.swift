import XCTest
@testable import NOOP_Staging

/// Step 6b of the Fitbit work: the Fitbit's live heart rate and firmware over Bluetooth.
@MainActor
final class FitbitLiveLinkTests: XCTestCase {
    func testOnlyAFitbitIsPicked() {
        XCTAssertTrue(FitbitLiveLink.isFitbit(name: "Google Fitbit Air"))
        XCTAssertFalse(FitbitLiveLink.isFitbit(name: "Kitchen Air"), "a MacBook Air")
        XCTAssertFalse(FitbitLiveLink.isFitbit(name: "K\u{2019}s AirPods"))
        XCTAssertFalse(FitbitLiveLink.isFitbit(name: "MY WHOOP 5.0"))
        XCTAssertFalse(FitbitLiveLink.isFitbit(name: nil))
    }

    func testTheFirmwareIsReadWithoutPadding() {
        XCTAssertEqual(FitbitLiveLink.firmware(from: Data("67.20001.253.2\0".utf8)), "67.20001.253.2")
        XCTAssertNil(FitbitLiveLink.firmware(from: Data()))
    }

    /// Every state of the link has its own words, and a strap that has the heart rate is said, not shown as a fault.
    func testTheLinkSaysWhereItStands() {
        let all: [FitbitLiveLink.Link] = [.off, .new, .looking, .missed, .denied, .radioOff, .away, .connected]
        XCTAssertEqual(Set(all.map { $0.title(strap: false) }).count, all.count)
        XCTAssertEqual(FitbitLiveLink.Link.away.title(strap: true), "Your strap has the heart rate")
        XCTAssertNotEqual(FitbitLiveLink.Link.away.detail(strap: true), FitbitLiveLink.Link.away.detail(strap: false))
    }

    func testTheFitbitsHeartRateShowsOnlyWithoutAStrap() {
        let live = LiveState()
        let link = FitbitLiveLink()
        link.attach(live: live)
        link.receive(measurement: [0x00, 71])
        XCTAssertEqual(live.heartRate, 71)
        XCTAssertTrue(link.streaming)

        live.heartRate = 64
        live.connected = true
        link.receive(measurement: [0x00, 90])
        XCTAssertEqual(live.heartRate, 64, "a connected strap keeps its own heart rate")

        link.receive(measurement: [0x00, 12])
        XCTAssertEqual(live.heartRate, 64, "an unreadable value is ignored")
    }
}
