import XCTest
import WhoopProtocol
@testable import StrandAnalytics

final class BeatRhythmTests: XCTestCase {
    /// Beats laid end to end from second 0, stamped with the whole second each ends in.
    private func beats(seconds: Int, _ length: (Int) -> Int) -> [RRInterval] {
        var out: [RRInterval] = [], at = 0.0, i = 0
        while at < Double(seconds) {
            let ms = length(i)
            at += Double(ms) / 1000
            out.append(RRInterval(ts: Int(at), rrMs: ms))
            i += 1
        }
        return out
    }

    func testEvenBeatsAreAllClose() throws {
        let night = try XCTUnwrap(BeatRhythm.night(beats(seconds: 3600) { 1000 + 60 * ($0 % 2) }, start: 0, end: 3600))
        XCTAssertEqual(night.closeShare, 1)
        XCTAssertEqual(night.minutesRead, 60)
        XCTAssertLessThanOrEqual(night.pairs.count, 1500)
    }

    func testUnevenBeatsAreCounted() throws {
        // Every tenth beat comes early and the next one late: of ten steps, in, out and back are not close.
        let rr = beats(seconds: 3600) { $0 % 10 == 0 ? 600 : $0 % 10 == 1 ? 1400 : 1000 }
        let night = try XCTUnwrap(BeatRhythm.night(rr, start: 0, end: 3600))
        XCTAssertEqual(night.closeShare, 0.7, accuracy: 0.01)
    }

    func testMissingBeatsAreLeftOutNotCalledUneven() throws {
        // Every third beat of the second half never arrived: those tiles are not read.
        let rr = beats(seconds: 7200) { _ in 1000 }.filter { $0.ts < 3600 || $0.ts % 3 != 0 }
        let night = try XCTUnwrap(BeatRhythm.night(rr, start: 0, end: 7200))
        XCTAssertEqual(night.minutesRead, 60)
        XCTAssertEqual(night.closeShare, 1)
    }

    func testTooLittleToReadIsNil() {
        XCTAssertNil(BeatRhythm.night(beats(seconds: 1500) { _ in 1000 }, start: 0, end: 1500))
        XCTAssertNil(BeatRhythm.night([], start: 0, end: 28_800))
    }
}
