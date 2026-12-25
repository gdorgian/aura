import XCTest
@testable import WhoopStore

/// One copy of a night recorded by several sources: the kept blocks and their order are those of comparing every
/// block with every kept one, which is how `Repository.dedupBlocks` worked before.
final class OneSourcePerNightTests: XCTestCase {

    private func comparingAll(_ blocks: [CachedSleepSession]) -> [CachedSleepSession] {
        let severalSources = Set(blocks.compactMap(\.deviceId)).count > 1
        var seen = Set<[Int]>()
        var out: [CachedSleepSession] = []
        for b in blocks {
            guard seen.insert([b.startTs, b.endTs]).inserted else { continue }
            let twin = severalSources && out.contains { kept in
                guard let source = b.deviceId, let keptSource = kept.deviceId, source != keptSource else { return false }
                let overlap = min(b.endTs, kept.endTs) - max(b.effectiveStartTs, kept.effectiveStartTs)
                let bDuration = b.endTs - b.effectiveStartTs, keptDuration = kept.endTs - kept.effectiveStartTs
                return bDuration > 0 && keptDuration > 0 && overlap > bDuration / 2 && overlap > keptDuration / 2
            }
            if !twin { out.append(b) }
        }
        return out
    }

    private func block(_ start: Int, _ end: Int, _ device: String?, adjusted: Int? = nil) -> CachedSleepSession {
        CachedSleepSession(startTs: start, endTs: end, efficiency: nil, restingHr: nil, avgHrv: nil, stagesJSON: nil,
                           startTsAdjusted: adjusted, deviceId: device)
    }

    private func check(_ blocks: [CachedSleepSession], line: UInt = #line) {
        XCTAssertEqual(SleepSessionDedup.oneSourcePerNight(blocks), comparingAll(blocks), line: line)
    }

    func testNoneAndOne() {
        check([])
        check([block(100, 200, "a")])
        check([block(100, 200, nil), block(100, 200, "a")])
    }

    /// Overlaps of exactly half, one second more, odd lengths, no length and an end before the start.
    func testTheEdges() {
        for length in [1, 2, 3, 7, 8, 28_801] {
            for shift in -9...9 {
                for other in [length, length + 1, length * 2] {
                    check([block(86_400, 86_400 + length, "a"), block(86_400 + shift, 86_400 + shift + other, "b")])
                }
            }
        }
        check([block(500, 500, "a"), block(500, 500, "b"), block(400, 600, "b"), block(700, 600, "a")])
    }

    /// Made-up nights and naps from up to three sources: near copies, moved bedtimes, rows without a source,
    /// times before 1970 and a broken row years long.
    func testManyMadeUpHistories() {
        var state: UInt64 = 42
        func random(_ range: ClosedRange<Int>) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return range.lowerBound + Int(state >> 33) % range.count
        }
        for round in 0..<200 {
            var blocks: [CachedSleepSession] = []
            for source in ["a", "b", "c", nil].prefix(1 + round % 4) {
                for day in -5..<25 where random(0...9) > 0 {
                    let bed = day * 86_400 + 79_200 + random(-9_000...9_000)
                    blocks.append(block(bed, bed + random(1...36_000), source,
                                        adjusted: random(0...9) == 0 ? bed + random(-3_600...3_600) : nil))
                    if random(0...3) == 0 { blocks.append(block(bed + 40_000, bed + 40_000 + random(0...5_400), source)) }
                }
            }
            if round % 5 == 0 { blocks.insert(block(0, 400 * 86_400, "b"), at: blocks.count / 2) }
            if round % 7 == 0 { blocks.append(block(-86_400, 399 * 86_400, "a")) }
            check(blocks)
        }
    }
}
