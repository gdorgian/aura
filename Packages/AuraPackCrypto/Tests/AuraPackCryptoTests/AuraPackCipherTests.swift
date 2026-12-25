import AuraPackCrypto
import CryptoKit
import XCTest

final class AuraPackCipherTests: XCTestCase {
    let key = SymmetricKey(data: Data((0..<32).map { UInt8($0) }))
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    /// 2.5 chunks, so the last chunk is short.
    func plain() -> Data { Data((0..<2_560).map { UInt8(truncatingIfNeeded: $0 * 7 + 3) }) }

    func write(_ data: Data) throws -> URL {
        let url = dir.appendingPathComponent("pack")
        try data.write(to: url)
        return url
    }

    func open(_ pack: Data, key: SymmetricKey? = nil) throws -> Data {
        let out = dir.appendingPathComponent("plain")
        try AuraPackCipher.decrypt(try write(pack), to: out, key: key ?? self.key)
        return try Data(contentsOf: out)
    }

    func assertFails(_ pack: Data, _ failure: AuraPackCipher.Failure, key: SymmetricKey? = nil, line: UInt = #line) {
        XCTAssertThrowsError(try open(pack, key: key), line: line) { XCTAssertEqual($0 as? AuraPackCipher.Failure, failure, line: line) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("plain").path), "output left behind", line: line)
    }

    func testRoundTrip() throws {
        let pack = try PackSealer.seal(plain(), key: key, chunkSize: 1_024)
        XCTAssertEqual(UInt64(pack.count), AuraPackCipher.Header(chunkSize: 1_024, length: 2_560).packSize)
        XCTAssertEqual(try open(pack), plain())
    }

    func testEmptyAndExactChunks() throws {
        XCTAssertEqual(try open(try PackSealer.seal(Data(), key: key, chunkSize: 1_024)), Data())
        let even = Data(repeating: 9, count: 2_048)
        XCTAssertEqual(try open(try PackSealer.seal(even, key: key, chunkSize: 1_024)), even)
    }

    func testSameInputGivesTheSamePack() throws {
        XCTAssertEqual(try PackSealer.seal(plain(), key: key, chunkSize: 1_024), try PackSealer.seal(plain(), key: key, chunkSize: 1_024))
    }

    func testNoPlainBytesInThePack() throws {
        let text = Data(String(repeating: "PK\u{3}\u{4}clip/squat.mp4 ", count: 100).utf8)
        let pack = try PackSealer.seal(text, key: key, chunkSize: 1_024)
        XCTAssertNil(pack.range(of: Data("clip/squat".utf8)))
        XCTAssertNil(pack.range(of: Data("PK\u{3}\u{4}".utf8)))
    }

    func testTamperedChunkFails() throws {
        var pack = try PackSealer.seal(plain(), key: key, chunkSize: 1_024)
        pack[AuraPackCipher.headerSize + 1_100] ^= 1
        assertFails(pack, .chunk)
    }

    func testWrongKeyFails() throws {
        let pack = try PackSealer.seal(plain(), key: key, chunkSize: 1_024)
        assertFails(pack, .chunk, key: SymmetricKey(size: .bits256))
    }

    func testSwappedChunksFail() throws {
        let pack = try PackSealer.seal(Data(repeating: 1, count: 2_048), key: key, chunkSize: 1_024)
        let h = AuraPackCipher.headerSize, c = 1_024 + AuraPackCipher.overhead
        let swapped = pack[0..<h] + pack[(h + c)..<(h + 2 * c)] + pack[h..<(h + c)]
        assertFails(swapped, .chunk)
    }

    func testTruncatedOrExtendedFails() throws {
        let pack = try PackSealer.seal(plain(), key: key, chunkSize: 1_024)
        assertFails(pack.dropLast(), .size)
        assertFails(pack + Data([0]), .size)
    }

    func testChangedLengthFailsEvenWhenTheSizeFits() throws {
        // Two packs of 2,048 and 2,047 bytes differ by one; claim the shorter length on the longer pack's
        // first chunks: the header is in every chunk's authenticated data, so it fails as a chunk.
        let long = try PackSealer.seal(Data(repeating: 1, count: 2_048), key: key, chunkSize: 1_024)
        var forged = AuraPackCipher.Header(chunkSize: 1_024, length: 2_047).bytes
        forged.append(long.dropFirst(AuraPackCipher.headerSize).dropLast())
        assertFails(forged, .chunk)
    }

    func testHeaderParse() throws {
        let header = AuraPackCipher.Header(chunkSize: 1 << 20, length: 435_851_022)
        XCTAssertEqual(header.bytes.count, AuraPackCipher.headerSize)
        XCTAssertEqual(Array(header.bytes.prefix(5)), Array("AUPK".utf8) + [1])
        XCTAssertEqual(try AuraPackCipher.Header(parsing: header.bytes), header)
        XCTAssertEqual(header.chunks, 416)

        var badMagic = header.bytes; badMagic[0] = UInt8(ascii: "P")
        var badVersion = header.bytes; badVersion[4] = 2
        let zeroChunk = AuraPackCipher.Header(chunkSize: 0, length: 1).bytes
        let hugeChunk = AuraPackCipher.Header(chunkSize: AuraPackCipher.maxChunkSize + 1, length: 1).bytes
        for bad in [badMagic, badVersion, zeroChunk, hugeChunk, header.bytes.dropLast()] {
            XCTAssertThrowsError(try AuraPackCipher.Header(parsing: bad)) { XCTAssertEqual($0 as? AuraPackCipher.Failure, .header) }
        }
        assertFails(Data("PK\u{3}\u{4}not a pack at all".utf8), .header)
    }
}
