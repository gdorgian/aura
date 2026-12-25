import XCTest
@testable import StrandAnalytics

final class HeartbeatSeriesTests: XCTestCase {
    /// Intervals stamped with the whole second they end in.
    private func stamped(_ ms: [Int], from start: Double = 1_000) -> [(ts: Int, ms: Int)] {
        var t = start
        return ms.map { t += Double($0) / 1000; return (Int(t), $0) }
    }
    private func lengths(_ run: HeartbeatSeries.Run) -> [Int] {
        zip(run.beats, run.beats.dropFirst()).map { Int((($1.at - $0.at) * 1000).rounded()) }
    }

    func testTheIntervalsComeBackExactly() {
        for ms in [[1000, 980, 1020, 1100], [612, 640, 655], Array(repeating: 1337, count: 3000)] {
            let runs = HeartbeatSeries.runs(stamped(ms), most: 10_000)
            XCTAssertEqual(runs.count, 1)
            XCTAssertEqual(lengths(runs[0]), ms)
            XCTAssertFalse(runs[0].beats.contains(where: \.gap))
        }
    }

    func testMissingTimeIsMarked() {
        let runs = HeartbeatSeries.runs(stamped([900, 950]) + stamped([1000, 1050], from: 2_000), most: 100)
        XCTAssertEqual(runs[0].beats.map(\.gap), [false, false, false, true, false, false])
        XCTAssertEqual(lengths(runs[0]).suffix(2), [1000, 1050])
    }

    func testAMissedBeatIsNoInterval() {
        let runs = HeartbeatSeries.runs(stamped([1000, 1000, 9000, 1000, 1000]), most: 100)
        XCTAssertFalse(lengths(runs[0]).isEmpty)
        XCTAssertEqual(runs[0].beats.filter(\.gap).count, 1)
    }

    func testALongNightIsSplitAndLosesNoInterval() {
        let ms = (0..<25).map { 900 + $0 }
        let runs = HeartbeatSeries.runs(stamped(ms), most: 10)
        XCTAssertTrue(runs.allSatisfy { $0.beats.count <= 10 })
        XCTAssertEqual(runs.flatMap(lengths), ms)
    }

    func testTimesAlwaysGoForwardFromAboveZero() {
        // Two batches whose stamps overlap.
        let runs = HeartbeatSeries.runs(stamped([1000, 1000, 1000], from: 1_000) + stamped([1000, 1000], from: 990), most: 50)
        for run in runs {
            XCTAssertGreaterThan(run.beats[0].at, 0)
            XCTAssertTrue(zip(run.beats, run.beats.dropFirst()).allSatisfy { $0.at < $1.at })
        }
    }

    func testNothingFromNothing() {
        XCTAssertTrue(HeartbeatSeries.runs([], most: 100).isEmpty)
        XCTAssertTrue(HeartbeatSeries.runs([(1, 0)], most: 100).isEmpty)
    }
}
