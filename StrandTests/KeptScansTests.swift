import XCTest
@testable import NOOP_Staging

/// The rescore's scored days kept across launches: they come back bit for bit, and only for the build
/// that wrote them.
final class KeptScansTests: XCTestCase {
    private struct Scan: Codable, Equatable {
        var score: Double?
        var odd: [Double]
        var zones: [Int: Double]
        var lines: [String]
    }

    private var folder: URL!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("kept-scans-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private func file(stamp: String) -> KeptScans.File<Scan> {
        KeptScans.File(stamp: stamp, config: "a|b|c", days: [
            "2026-12-01": .init(key: "k1", scan: Scan(score: 0.1 + 0.2, odd: [.infinity, -.infinity, .pi],
                                                      zones: [1: 12.5, 5: 0], lines: ["rhr 52"])),
            "2026-12-02": .init(key: "k2", scan: Scan(score: nil, odd: [], zones: [:], lines: [])),
        ])
    }

    func testScansComeBackBitForBit() {
        KeptScans.save(file(stamp: "s1"), name: "days", in: folder)
        let back = KeptScans.load("days", as: Scan.self, stamp: "s1", in: folder)
        XCTAssertEqual(back?.config, "a|b|c")
        XCTAssertEqual(back?.days["2026-12-01"]?.key, "k1")
        XCTAssertEqual(back?.days["2026-12-01"]?.scan, file(stamp: "s1").days["2026-12-01"]?.scan)
        XCTAssertEqual(back?.days["2026-12-01"]?.scan.score?.bitPattern, (0.1 + 0.2).bitPattern)
        XCTAssertEqual(back?.days["2026-12-02"]?.scan, file(stamp: "s1").days["2026-12-02"]?.scan)
    }

    func testANotANumberSurvives() {
        var kept = file(stamp: "s1")
        kept.days["2026-12-03"] = .init(key: "k3", scan: Scan(score: .nan, odd: [.nan], zones: [:], lines: []))
        KeptScans.save(kept, name: "days", in: folder)
        let back = KeptScans.load("days", as: Scan.self, stamp: "s1", in: folder)
        XCTAssertEqual(back?.days["2026-12-03"]?.scan.score?.isNaN, true)
    }

    func testAnotherBuildReadsNothing() {
        KeptScans.save(file(stamp: "s1"), name: "days", in: folder)
        XCTAssertNil(KeptScans.load("days", as: Scan.self, stamp: "s2", in: folder))
    }

    func testNoFileReadsNothing() {
        XCTAssertNil(KeptScans.load("days", as: Scan.self, stamp: "s1", in: folder))
    }

    /// The rescore keeps each day as it finishes: a pass stopped after two of three days leaves those two on
    /// disk, under their keys and the pass's settings, and nothing for the day it never finished.
    func testAPassStoppedPartWayKeepsTheDaysItFinished() {
        let days = ["2026-12-01", "2026-12-02", "2026-12-03"]
        var cache: [String: (key: String, scan: Scan)] = [:]
        var written: [String: String] = [:]
        for (i, day) in days.prefix(2).enumerated() {
            cache[day] = (key: "k\(i)", scan: Scan(score: Double(i), odd: [], zones: [:], lines: []))
            written = KeptScans.keep(cache, config: "a|b|c", name: "days", stamp: "s1", in: folder)
        }
        let back = KeptScans.load("days", as: Scan.self, stamp: "s1", in: folder)
        XCTAssertEqual(back?.config, "a|b|c")
        XCTAssertEqual(back?.days.mapValues(\.key), ["2026-12-01": "k0", "2026-12-02": "k1"])
        XCTAssertEqual(back?.days["2026-12-02"]?.scan.score, 1)
        XCTAssertEqual(written, ["2026-12-01": "k0", "2026-12-02": "k1"])
    }

    /// A small file is written every 5 s, the first time 5 s after the loop starts; a write that took 3 s is
    /// followed by the next one no sooner than 30 s later, so writing stays about a tenth of the pass.
    func testWritesAreSpacedByFiveSecondsOrTenTimesTheLastWrite() {
        let start = Date(timeIntervalSince1970: 1_000)
        XCTAssertFalse(KeptScans.dueForWrite(now: start.addingTimeInterval(4.9), lastWriteAt: start, lastWriteTook: 0))
        XCTAssertTrue(KeptScans.dueForWrite(now: start.addingTimeInterval(5), lastWriteAt: start, lastWriteTook: 0),
                      "the first write of a pass")
        XCTAssertTrue(KeptScans.dueForWrite(now: start.addingTimeInterval(5), lastWriteAt: start, lastWriteTook: 0.02),
                      "a small file: every 5 s")
        XCTAssertFalse(KeptScans.dueForWrite(now: start.addingTimeInterval(29.9), lastWriteAt: start, lastWriteTook: 3))
        XCTAssertTrue(KeptScans.dueForWrite(now: start.addingTimeInterval(30), lastWriteAt: start, lastWriteTook: 3),
                      "a 3 s write: the next no sooner than 30 s")
    }

    func testThisBuildHasAStamp() {
        XCTAssertFalse(KeptScans.buildStamp.isEmpty)
    }
}
