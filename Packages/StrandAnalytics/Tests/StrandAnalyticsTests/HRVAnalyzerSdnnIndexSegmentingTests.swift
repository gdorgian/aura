import XCTest
import WhoopProtocol
@testable import StrandAnalytics

/// `sdnnIndex` takes each segment as an index range of one stable sort. These tests hold it to the
/// earlier per-segment filter-and-sort, bit for bit, over random nights.
final class HRVAnalyzerSdnnIndexSegmentingTests: XCTestCase {
    /// The earlier segmenting: filter the whole series for each segment, then sort that slice.
    private func filterPerSegmentIndex(_ rr: [RRInterval], segmentSec: Int) -> Double? {
        guard segmentSec > 0, let first = rr.map(\.ts).min(), let last = rr.map(\.ts).max(),
              last >= first else { return nil }
        var segStart = first
        var segmentSDNNs: [Double] = []
        while segStart <= last {
            let segment = rr.filter { $0.ts >= segStart && $0.ts < segStart + segmentSec }.sortedByTsStable()
            let times = segment.map(\.ts)
            let values = segment.map { Double($0.rrMs) }
            let coverage = HRVAnalyzer.rrCoverage(tsSec: times, rrMs: values)
            let verdict = HRVAnalyzer.classifyCoverage(coverage: coverage, collapsed: coverage)
            let accurate = HRVAnalyzer.beatAccurateFraction(tsSec: times, rrMs: values)
            if HRVAnalyzer.beatSpreadIsTrustworthy(verdict),
               HRVAnalyzer.beatValuesAreTrustworthy(beatAccurateFraction: accurate),
               let sd = HRVAnalyzer.analyze(rawRR: values).sdnn {
                segmentSDNNs.append(sd)
            }
            segStart += segmentSec
        }
        guard !segmentSDNNs.isEmpty else { return nil }
        return segmentSDNNs.reduce(0, +) / Double(segmentSDNNs.count)
    }

    /// Deterministic generator so a failure can be replayed.
    private struct SplitMix: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// A night of beats whose timestamps follow their own R-R (so many seconds hold two beats), with extra
    /// beats placed exactly on segment edges, a few gaps, and optionally the whole series shuffled.
    private func randomNight(_ rng: inout SplitMix, segmentSec: Int, sorted: Bool) -> [RRInterval] {
        let start = 1_700_000_000 + Int.random(in: 0..<10_000, using: &rng)
        let beats = Int.random(in: 0..<6_000, using: &rng)
        var t = Double(start)
        var rows: [RRInterval] = []
        for _ in 0..<beats {
            let rr = Int.random(in: 650...1_150, using: &rng)
            t += Double(rr) / 1000
            if Int.random(in: 0..<500, using: &rng) == 0 { t += Double(Int.random(in: 30...900, using: &rng)) }
            rows.append(RRInterval(ts: Int(t), rrMs: rr))
        }
        if let first = rows.first?.ts, let last = rows.last?.ts {
            var edge = first
            while edge <= last {
                for _ in 0..<Int.random(in: 0...3, using: &rng) {
                    rows.append(RRInterval(ts: edge, rrMs: Int.random(in: 650...1_150, using: &rng)))
                    rows.append(RRInterval(ts: edge - 1, rrMs: Int.random(in: 650...1_150, using: &rng)))
                }
                edge += segmentSec
            }
        }
        return sorted ? rows.sortedByTsStable() : rows.shuffled(using: &rng)
    }

    private func bits(_ value: Double?) -> UInt64? { value?.bitPattern }

    func testIndexRangesMatchFilterPerSegmentOnRandomNights() {
        var rng = SplitMix(state: 0x5EED_1234)
        var qualified = 0
        for round in 0..<120 {
            let segmentSec = [60, 300, 300, 300, 517][round % 5]
            let night = randomNight(&rng, segmentSec: segmentSec, sorted: round.isMultiple(of: 2))
            let expected = filterPerSegmentIndex(night, segmentSec: segmentSec)
            let actual = HRVAnalyzer.sdnnIndex(night, segmentSec: segmentSec)
            XCTAssertEqual(bits(actual), bits(expected), "round \(round), segment \(segmentSec) s, \(night.count) beats")
            if expected != nil { qualified += 1 }
        }
        XCTAssertGreaterThan(qualified, 60, "most random nights must produce an index, or the test checks little")
    }

    func testEqualTimestampsKeepTheirInputOrderAtSegmentEdges() {
        // Beats sharing a second straddle the 300 s edge; their input order must survive into each segment.
        var rows: [RRInterval] = []
        for s in 0..<600 { rows.append(RRInterval(ts: 1_000 + s, rrMs: 950 + (s * 37) % 90)) }
        for k in 0..<4 {
            rows.append(RRInterval(ts: 1_299, rrMs: 900 + k * 25))
            rows.append(RRInterval(ts: 1_300, rrMs: 1_000 - k * 25))
        }
        for segmentSec in [60, 300] {
            for night in [rows, rows.reversed()] {
                XCTAssertEqual(bits(HRVAnalyzer.sdnnIndex(night, segmentSec: segmentSec)),
                               bits(filterPerSegmentIndex(night, segmentSec: segmentSec)))
            }
        }
    }
}
