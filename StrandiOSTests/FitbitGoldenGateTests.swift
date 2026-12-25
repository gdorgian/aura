import XCTest
@testable import NOOP_Staging

/// The DTLS tests replay a made-up BOOTSTRAP handshake: the layout of a real one, invented random numbers, and the
/// protected records worked out by a separate script (DTLS 1.2, PSK, AES-128-CCM). Our server must derive the same
/// keys and send byte for byte the Finished that script expects.
@MainActor
final class FitbitGoldenGateTests: XCTestCase {
    private func hex(_ s: String) -> Data {
        Data(stride(from: 0, to: s.count, by: 2).map { i in
            UInt8(s[s.index(s.startIndex, offsetBy: i)..<s.index(s.startIndex, offsetBy: i + 2)], radix: 16)!
        })
    }

    /// Handshake messages (record bodies) in one datagram.
    private func messages(_ datagram: Data) -> [Data] {
        var out: [Data] = []
        var d = [UInt8](datagram)
        while d.count >= 13 {
            let len = Int(d[11]) << 8 | Int(d[12])
            out.append(Data(d[13..<(13 + len)]))
            d.removeFirst(13 + len)
        }
        return out
    }

    private let clientHello = "16fefd000000000000000000580100004c000000000000004cfefd6955b9006908a8eaf746ae31d2b604a2860fefd672832de4d83bdd6543fd5aca00000008c0a400a8c03700ff0100001a000a000400020017000b00020100001600000017000000230000"
    private let clientFlight = "16fefd000000000000000100171000000b000100000000000b0009424f4f54535452415014fefd000000000000000200010116fefd0001000000000000003000010000000000005125501478f9d91a0cfefcc1639c42df04c861d7f6ac8d46b328ed6596db0b34fdc5438f65e85b5e"
    private let serverHello = "16fefd0000000000000000005d020000510000000000000051fefd6955b900c41e35e3d009b2ab3b4534bb83e4f88b10a8ed37a91e158d62c7672d20376540bbc96feddd0098a833a8085508169e471dd2b6763abc3c91e05b8034a4c0a4000009ff010001000017000016fefd0000000000000001000c0e0000000001000000000000"
    private let serverFinished = "14fefd000000000000000200010116fefd000100000000000000300001000000000000184a820ed4ac00b05df70327bb7a5cc90a174c3b95dbc3af729646b6dd81d184738b83ed58fd6392"
    private let airRequest = "17fefd000100000000000200300001000000000002908c16d3122b21c5c86d350d4fb212f6b595b8500b407777e1cc57530e90d26e775399773f6baa9a"

    private func replayed() -> FitbitDTLSServer {
        let server = FitbitDTLSServer { $0 == FitbitGoldenGate.bootstrapIdentity ? FitbitGoldenGate.bootstrapKey : nil }
        let sh = messages(hex(serverHello))
        server.replay(clientHello: messages(hex(clientHello))[0], serverHello: sh[0], serverHelloDone: sh[1], nextSeq: 2)
        return server
    }

    func testTheBootstrapHandshakeMatchesTheSeparateScript() {
        let server = replayed()
        let events = server.receive(hex(clientFlight))
        XCTAssertEqual(events, [.send(hex(serverFinished)), .established("BOOTSTRAP")])
    }

    func testTheAirsRequestDecryptsAndIsAnswered() throws {
        let server = replayed()
        _ = server.receive(hex(clientFlight))
        guard case .app(let plain) = try XCTUnwrap(server.receive(hex(airRequest)).first) else { return XCTFail() }
        XCTAssertEqual(plain, hex("4402000200003c31b5617370656e04696e666fff08011800"), "POST aspen/info")
        let m = try XCTUnwrap(FitbitCoAP.parse(plain))
        XCTAssertTrue(m.isRequest)
        XCTAssertEqual(FitbitCoAP.answer(m), hex("6484000200003c31"), "4.04")
    }

    func testAnotherIdentityIsRefused() {
        let server = FitbitDTLSServer { _ in nil }
        let first = server.receive(hex(clientHello))
        XCTAssertEqual(first.count, 1)
        let events = server.receive(hex(clientFlight))
        XCTAssertEqual(events.first, .send(hex("15fefd000000000000000200020273")), "fatal unknown_psk_identity")
        XCTAssertTrue(events.contains(.refused("BOOTSTRAP")))
        XCTAssertFalse(server.established)
    }

    func testCCMRoundTrip() {
        let key = Data(repeating: 7, count: 16), nonce = Data(repeating: 1, count: 12), aad = Data([1, 2, 3])
        let plain = Data((0..<40).map { UInt8($0) })
        let sealed = FitbitCCM.seal(key: key, nonce: nonce, aad: aad, plain: plain)
        XCTAssertEqual(FitbitCCM.open(key: key, nonce: nonce, aad: aad, sealed: sealed), plain)
        var broken = sealed; broken[0] ^= 1
        XCTAssertNil(FitbitCCM.open(key: key, nonce: nonce, aad: aad, sealed: broken))
    }

    func testIPPacketsMatchTheCaptureAndSplitFromTheStream() {
        let packet = FitbitIP.packet(Data([0x15, 0xfe]), id: 1)
        XCTAssertEqual(packet.prefix(20), hex("4500001e00010000ff11"  + "67cc" + "a9fe0002a9fe0003"))
        var stream = Data([0x00]) + packet + packet.prefix(5)
        XCTAssertEqual(FitbitIP.take(from: &stream), [Data([0x15, 0xfe])])
        XCTAssertEqual(stream.count, 5, "a partial packet waits")
    }

    func testCoAPRequestLayout() {
        let get = FitbitCoAP.request(FitbitCoAP.get, path: ["md", "606"], id: 0x1234, token: Data([1, 2, 3, 4]))
        XCTAssertEqual(get, hex("440112340102030" + "4b26d6403363036"))
        let post = FitbitCoAP.request(FitbitCoAP.post, path: ["settings"], id: 1, token: Data([9]), payload: Data([0x0a]))
        XCTAssertEqual(post, hex("41020001" + "09" + "b873657474696e6773" + "ff0a"))
        let answer = FitbitCoAP.parse(hex("644500001c3b8c71d10a06ff0801"))
        XCTAssertEqual(answer?.codeText, "2.05")
        XCTAssertEqual(answer?.payload, Data([0x08, 0x01]))
    }

    func testSettingsAndBatteryBodies() {
        XCTAssertEqual(FitbitAirResources.haptics([3, 2]), hex("0a040a0208030a040a020802"))
        XCTAssertEqual(FitbitAirResources.hapticStrength(hex("0a040a020803")), 3)
        XCTAssertNil(FitbitAirResources.hapticStrength(hex("0a040a020801")))
        // field 1 string skipped, 10 = 0, 12 = 3951, 13 = 55 (the Android project's calibration read)
        let body = hex("0a03616263" + "5000" + "60ef1e" + "6837")
        XCTAssertEqual(FitbitAirResources.battery(body), .init(level: 55, millivolts: 3951, onCharger: false))
    }

    func testGattlinkResetAndAckedData() {
        let link = FitbitGattlink()
        var sent: [Data] = []
        var got = Data()
        var ready = false
        link.write = { sent.append($0) }
        link.onReady = { ready = true }
        link.onData = { got += $0 }
        link.maxPacket = 5
        link.reset()
        XCTAssertEqual(sent, [Data([0x80])])
        link.receive(Data([0x81, 0, 0, 32, 32]))
        XCTAssertTrue(ready)
        XCTAssertEqual(sent.last, Data([0x81, 0, 0, 8, 8]))
        link.send(Data([1, 2, 3, 4, 5, 6]))
        XCTAssertEqual(sent.suffix(2), [Data([0, 1, 2, 3, 4]), Data([1, 5, 6])], "split at the packet size, PSN 0 and 1")
        link.receive(Data([0x40 | 1, 0, 9, 9]))   // ack PSN 1, then data PSN 0
        XCTAssertEqual(got, Data([9, 9]))
        sent = []
        link.receive(Data([0x80]))
        XCTAssertEqual(sent, [Data([0x81, 0, 0, 8, 8])], "the Air's reset is answered")
        link.onResetRequest = { false }
        sent = []
        link.receive(Data([0x80]))
        XCTAssertEqual(sent, [], "silent on hand-back")
    }
}
