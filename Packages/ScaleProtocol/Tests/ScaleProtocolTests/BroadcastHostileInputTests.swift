import Foundation
import XCTest
@testable import ScaleProtocol

/// Cut, lengthened and random messages. The point is that nothing traps and nothing impossible comes out.
final class BroadcastHostileInputTests: XCTestCase {
    private typealias JSON = [String: Any]

    /// Repeats the same numbers on every run, so that a failure can be found again.
    private struct Repeatable: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    private static let key = "9c41e7d2035b8fa6172ec4906bd83f55"
    private let people = [ScaleUser(age: 52, male: true, heightCm: 174), ScaleUser(age: 9, male: false, heightCm: 131),
                          ScaleUser(age: 0, male: true, heightCm: 0), ScaleUser(age: -4, male: false, heightCm: -10),
                          ScaleUser(age: .max, male: true, heightCm: .infinity), ScaleUser(age: 40, male: false, heightCm: .nan)]

    private func broadcastDrivers() -> [any ScaleBroadcastDriver] {
        [XiaomiS800Driver(bindKeyHex: Self.key, address: "5A31C70E942B", lastStamp: nil), EtekcityFit8SDriver(), EufyC20Driver(),
         YunmaiXDriver(), QNBroadcastDriver(), OkOkDriver(), AiLinkBroadcastDriver(), AAAxDriver(), ScaleUpDriver()]
    }

    private func connectedDrivers() -> [any ScaleGattDriver] { [EtekcityESF551Driver(), YunmaiMiniDriver(), YunmaiSEDriver()] }

    private func check(_ m: ScaleMeasurement, _ note: String, line: UInt = #line) {
        XCTAssertTrue(m.weightKg.isFinite && m.weightKg > 0, note, line: line)
        var clean = m
        BodyLimits.removeImpossible(from: &clean)
        XCTAssertEqual(clean, m, note, line: line)
    }

    private func feed(_ ad: ScaleAdvertisement, _ note: String) {
        for user in people {
            for var driver in broadcastDrivers() {
                _ = driver.matches(ad)
                for _ in 0..<4 { if case .finished(let m) = driver.handle(ad, user: user) { check(m, "\(driver.id) \(note)") } }
                if let m = driver.flush(user: user) { check(m, "\(driver.id) \(note)") }
            }
        }
    }

    private func notify(_ bytes: [UInt8], _ note: String) {
        for user in people {
            for var driver in connectedDrivers() {
                let context = ScaleGattContext(user: user, now: Date(timeIntervalSince1970: 1_803_214_775), saved: ["yunmai/uid": "11873"])
                _ = driver.connected(context)
                for characteristic in ["FFF1", "FFE4"] {
                    let out = driver.received(characteristic: characteristic, bytes: bytes, context)
                    XCTAssertEqual(out.commands, [], "a message must never make a driver write")
                    out.measurements.forEach { check($0, "\(driver.id) \(note)") }
                }
                for m in driver.timerFired(context).measurements + driver.disconnected(context).measurements { check(m, note) }
            }
        }
    }

    private func cases() throws -> [JSON] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "1-broadcast.vectors", withExtension: "json", subdirectory: "Vectors"))
        let file = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? JSON)
        return try XCTUnwrap(file["cases"] as? [JSON])
    }

    func testEveryMessageCutAtEveryLength() throws {
        var count = 0
        for c in try cases() {
            let id = c["id"] as! String
            if let frame = c["frame"] as? String {
                let bytes = ScaleBytes.hex(frame)
                for length in 0...bytes.count { decode(Array(bytes.prefix(length)), mac: [1, 2, 3, 4, 5, 6]) }
            }
            for step in c["steps"] as? [JSON] ?? [] {
                if let hex = step["bytes"] as? String {
                    let bytes = ScaleBytes.hex(hex)
                    for length in 0...bytes.count { notify(Array(bytes.prefix(length)), "\(id) cut to \(length)"); count += 1 }
                }
                guard let ad = step["advertisement"] as? JSON else { continue }
                for (company, hex) in ad["manufacturer"] as? [String: String] ?? [:] {
                    let bytes = ScaleBytes.hex(hex)
                    for length in 0...bytes.count {
                        feed(ScaleAdvertisement(manufacturerData: [UInt16(company, radix: 16)!: Array(bytes.prefix(length))]), "\(id) cut to \(length)")
                        count += 1
                    }
                }
                for hex in (ad["serviceData"] as? [String: String] ?? [:]).values {
                    let bytes = ScaleBytes.hex(hex)
                    for length in 0...bytes.count {
                        feed(ScaleAdvertisement(serviceData: ["FE95": Array(bytes.prefix(length))]), "\(id) cut to \(length)")
                        count += 1
                    }
                }
            }
        }
        XCTAssertGreaterThan(count, 1000)
    }

    func testRandomBytes() {
        var random = Repeatable(state: 25_12_2026)
        let companies: [UInt16] = [0x06D0, 0xBC64, 0x942B, 0xFFFF, 0x20CA, 0x11CA, 0xF0FF, 0x37C0, 0x0621, 0x7EAC, 0x22D0, 0x22E0]
        let heads: [[UInt8]] = [[], [0xAA, 0xBB], [0x58, 0x59, 0xE2, 0x51], [0x78, 0x59, 0x04, 0x4C], [0x0D, 0x1E, 0, 2, 0],
                                [0xA5, 0x02, 0, 0x10, 0, 0, 1, 0x61, 0xA1, 0]]
        for round in 0..<3000 {
            let head = heads[round % heads.count]
            let bytes = head + (0..<Int.random(in: 0...40, using: &random)).map { _ in UInt8.random(in: 0...255, using: &random) }
            let company = companies[round % companies.count]
            feed(ScaleAdvertisement(manufacturerData: [company: sealed(bytes, company)], serviceData: ["FE95": bytes]), "random \(round)")
            notify(bytes, "random \(round)")
            decode(bytes, mac: Array(bytes.prefix(6)))
        }
    }

    /// Makes the checks of the boards that have one right, so that random values get past them.
    private func sealed(_ bytes: [UInt8], _ company: UInt16) -> [UInt8] {
        var b = bytes
        switch company {
        case 0x20CA where b.count >= 19: b = Array(b.prefix(19)); b[12] = b[0...11].reduce(0x20, ^)
        case 0x11CA where b.count >= 23: b = Array(b.prefix(23)); b[16] = b[0...15].reduce(0xCA ^ 0x11, ^)
        case 0x942B where b.count >= 14: b = Array(b.prefix(14)); b.replaceSubrange(4...6, with: [0x0B, 0x74, 0x17]); b[13] = b[7...12].reduce(0, ^)
        case 0x0621 where b.count >= 18: b[7] = b[8...17].reduce(0, &+)
        case 0x06D0 where b.count >= 20: b = Array(b.prefix(20)); b[15] = 1
        case 0x37C0 where b.count >= 13: b[6] |= 1
        default: break
        }
        return b
    }

    private func decode(_ bytes: [UInt8], mac: [UInt8]) {
        _ = XiaomiS400Frame.macFromPlainFrame(bytes)
        XCTAssertNil(XiaomiS400Frame.decode(bytes, mac: mac, key: XiaomiS400Frame.bindKey(hex: Self.key)!))
        XCTAssertNil(XiaomiS400Frame.decode(bytes, mac: [], key: []))
    }

    func testAnyUserCanBeWrittenWithoutATrap() {
        for user in people {
            for now in [Date.distantPast, .distantFuture, Date(timeIntervalSince1970: .nan)] {
                var driver = YunmaiMiniDriver()
                XCTAssertEqual(driver.connected(ScaleGattContext(user: user, now: now)).commands.count, 4)
            }
        }
    }

    func testRandomSessionsAlwaysGiveAPersonsOwnValues() {
        var random = Repeatable(state: 7)
        // Two people whose values never overlap, stepping on and off in any order.
        let people = [XiaomiS400Packet(weightKg: 71.3, heartRate: 84, lowOhm: 486.7), XiaomiS400Packet(weightKg: 58.2, heartRate: 77, lowOhm: 533.1),
                      XiaomiS400Packet(weightKg: 71.3), XiaomiS400Packet(weightKg: 58.2)]
        for _ in 0..<500 {
            var session = XiaomiS400Session(), now = 0.0
            for _ in 0..<40 {
                now += Double.random(in: 0...12, using: &random)
                let reading = Int.random(in: 0...9, using: &random) == 0 ? session.flush() : session.ingest(people.randomElement(using: &random)!, at: now)
                guard let reading, let low = reading.lowOhm else { continue }
                XCTAssertEqual(reading.weightKg == 71.3, low == 486.7)
                XCTAssertEqual(reading.weightKg == 71.3, reading.heartRate == 84)
            }
        }
    }
}
