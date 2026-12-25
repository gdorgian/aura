import XCTest
@testable import WhoopProtocol

final class BroadcastFlagTests: XCTestCase {
    /// The strap's 121 answer as it arrives, for the broadcast key.
    private func answer(_ value: String, result: UInt8 = 1) -> [UInt8] {
        var name = [UInt8](repeating: 0, count: 32)
        for (i, b) in Array(DeviceConfigWriteGate.broadcastHrKey.utf8).enumerated() { name[i] = b }
        var inner: [UInt8] = [36, 1, 121, 0x0A, result] + name + Array(value.utf8)
        inner += [UInt8](repeating: 0, count: (4 - inner.count % 4) % 4)
        let length = inner.count + 4
        var frame: [UInt8] = [0xAA, 0x01, UInt8(length & 0xFF), UInt8(length >> 8), 0x00, 0x01]
        let head = crc16Modbus(frame)
        frame += [UInt8(head & 0xFF), UInt8(head >> 8)] + inner
        let tail = crc32(inner)
        for k in 0..<4 { frame.append(UInt8((tail >> (8 * UInt32(k))) & 0xFF)) }
        return frame
    }

    private func value(_ frame: [UInt8]) -> Bool? {
        guard case .success(let r) = DeviceConfigReadProbe.parse(frame: frame, family: .whoop5, expecting: 121)
        else { return nil }
        return DeviceConfigWriteGate.broadcastOn(r)
    }

    func testFrameValues() {
        XCTAssertEqual(value(answer("1")), true)
        XCTAssertEqual(value(answer("0")), false)
        var broken = answer("1")
        broken[20] ^= 0xFF
        XCTAssertNil(value(broken))
    }

    func testReadsOncePerLinkAndOnlyAfterASync() {
        var f = BroadcastFlag()
        XCTAssertNil(f.nextStep(canRead: true))
        f.syncEnded()
        XCTAssertNil(f.nextStep(canRead: false))      // a 4.0 has no known read
        XCTAssertEqual(f.nextStep(canRead: true), .read)
        f.readStarted()
        f.syncEnded()
        XCTAssertNil(f.nextStep(canRead: true))
    }

    func testAsksAfterAReinstallAndOnlyOnce() {
        var f = BroadcastFlag()                       // nothing saved: a new install, or the reset on a family switch
        f.syncEnded(); f.readStarted(); f.answered(value(answer("1")))
        XCTAssertTrue(f.asks(switchOn: false))
        XCTAssertFalse(f.asks(switchOn: true))
        XCTAssertNil(f.nextStep(canRead: true))       // never "off" by itself
        f.leaveOn()
        XCTAssertFalse(f.asks(switchOn: false))
        var next = BroadcastFlag(saved: f.saved)      // the next connection
        next.answered(true)
        XCTAssertFalse(next.asks(switchOn: false))
        next.answered(false)                          // it went off: a later "on" is a new question
        next.answered(true)
        XCTAssertTrue(next.asks(switchOn: false))
    }

    func testAFailedReadShowsNothingAndAsksNothing() {
        var f = BroadcastFlag()
        f.syncEnded(); f.readStarted(); f.answered(nil)
        XCTAssertNil(f.onStrap)
        XCTAssertFalse(f.asks(switchOn: false))
        XCTAssertNil(f.nextStep(canRead: true))
    }

    func testOffTappedWhileAwayGoesOutAtTheNextLink() {
        var f = BroadcastFlag()
        f.switched(on: false)
        var next = BroadcastFlag(saved: f.saved)
        XCTAssertNil(next.nextStep(canRead: true))
        next.syncEnded()
        XCTAssertEqual(next.nextStep(canRead: true), .writeOff)
        next.writeStarted(on: false)
        XCTAssertNil(next.nextStep(canRead: true))    // its read-back is this link's read
        next.answered(value(answer("0")))
        XCTAssertFalse(next.saved.offPending)
        XCTAssertEqual(next.onStrap, false)
    }

    func testTheStrapLeavingInTheMiddleKeepsTheOff() {
        var f = BroadcastFlag()
        f.switched(on: false); f.syncEnded(); f.writeStarted(on: false)
        f.answered(nil)                               // the link ended before the read-back
        XCTAssertTrue(f.saved.offPending)
        XCTAssertNil(f.nextStep(canRead: true))       // one try a link
        var next = BroadcastFlag(saved: f.saved)
        next.syncEnded()
        XCTAssertEqual(next.nextStep(canRead: true), .writeOff)
    }

    func testOnCancelsAPendingOff() {
        var f = BroadcastFlag()
        f.switched(on: false); f.switched(on: true); f.syncEnded()
        XCTAssertEqual(f.nextStep(canRead: true), .read)
    }

    func testAStrapThatRefusesIsNotAskedForever() {
        var f = BroadcastFlag()
        f.switched(on: false); f.syncEnded(); f.writeStarted(on: false); f.answered(nil, refused: true)
        XCTAssertFalse(f.saved.offPending)
    }

    func testAFamilyWithoutReadBackGetsTheOffOnce() {
        var f = BroadcastFlag()
        f.switched(on: false); f.syncEnded()
        XCTAssertEqual(f.nextStep(canRead: false), .writeOff)
        f.writeStarted(on: false); f.sentUnconfirmed()
        XCTAssertFalse(f.saved.offPending)
        XCTAssertNil(f.onStrap)
    }
}
