import XCTest
@testable import WhoopProtocol

final class HistoryCatchUpTests: XCTestCase {
    private let capacity = 131_072

    private func ring(at page: Int, behind: Int) -> DataRange.RingPointers {
        .init(write: (page + behind) % capacity, acknowledged: page, capacity: capacity)
    }

    private func hex(_ h: String) -> [UInt8] {
        stride(from: 0, to: h.count - 1, by: 2).map {
            let i = h.index(h.startIndex, offsetBy: $0)
            return UInt8(h[i..<h.index(i, offsetBy: 2)], radix: 16)!
        }
    }

    // MARK: Share

    func testAnEverydaySyncIsNoCatchUp() {
        XCTAssertNil(HistoryCatchUp(ring(at: 100, behind: 599)))
        XCTAssertNil(HistoryCatchUp(ring(at: 100, behind: 0)))
        XCTAssertNotNil(HistoryCatchUp(ring(at: 100, behind: 600)))
    }

    func testTheShareFollowsTheAcknowledgedPages() throws {
        var c = try XCTUnwrap(HistoryCatchUp(ring(at: 1_000, behind: 1_000)))
        XCTAssertEqual(c.percent, 0)
        for page in stride(from: 1_005, through: 1_420, by: 5) { XCTAssertTrue(c.advance(to: UInt32(page))) }
        XCTAssertEqual(c.percent, 42)
        XCTAssertEqual(c.pagesLeft, 580)
        for page in stride(from: 1_425, through: 1_995, by: 5) { c.advance(to: UInt32(page)) }
        XCTAssertEqual(c.percent, 99)
        XCTAssertFalse(c.isFinished)
        // The strap wrote on while it was read: past the end is finished, not an error.
        c.advance(to: 2_003)
        XCTAssertTrue(c.isFinished)
        XCTAssertEqual(c.percent, 100)
        XCTAssertEqual(c.pagesLeft, 0)
    }

    func testTheRingWraps() throws {
        var c = try XCTUnwrap(HistoryCatchUp(ring(at: capacity - 400, behind: 800)))
        c.advance(to: UInt32(capacity - 1))
        XCTAssertEqual(c.percent, 49)
        c.advance(to: 0)
        XCTAssertEqual(c.percent, 50)
        c.advance(to: 200)
        XCTAssertEqual(c.percent, 75)
    }

    /// A page behind the last one is nearly a whole ring ahead of it, counted round: it must not read as finished.
    func testAPageThatIsNotAheadChangesNothing() throws {
        var c = try XCTUnwrap(HistoryCatchUp(ring(at: 1_000, behind: 1_000)))
        c.advance(to: 1_300)
        let before = c
        XCTAssertFalse(c.advance(to: 1_299))
        XCTAssertFalse(c.advance(to: 999))
        XCTAssertFalse(c.advance(to: 1_300))
        XCTAssertFalse(c.advance(to: 60_000))
        XCTAssertFalse(c.advance(to: 0xFFFF_FFFF))
        XCTAssertEqual(c, before)
    }

    /// More than half the ring waiting is a real backlog (a week or two), and is measured the same way.
    func testANearlyFullRing() throws {
        var c = try XCTUnwrap(HistoryCatchUp(ring(at: 10, behind: 120_000)))
        for page in stride(from: 1_210, through: 60_010, by: 1_200) { XCTAssertTrue(c.advance(to: UInt32(page))) }
        XCTAssertEqual(c.percent, 50)
    }

    // MARK: More than one session

    func testAReconnectKeepsTheStartAndNeverGoesBack() throws {
        var c = try XCTUnwrap(HistoryCatchUp(ring(at: 1_000, behind: 1_000)))
        c.advance(to: 1_500)
        c = try JSONDecoder().decode(HistoryCatchUp.self, from: JSONEncoder().encode(c))
        // The last ack was lost and the strap wrote 40 more pages.
        XCTAssertTrue(c.resume(ring(at: 1_495, behind: 545)))
        XCTAssertEqual(c.percent, 50)
        XCTAssertEqual(c.pagesLeft, 545)
        c.advance(to: 1_500)
        XCTAssertEqual(c.percent, 50)
        c.advance(to: 1_780)
        XCTAssertEqual(c.percent, 75)
    }

    func testABacklogReadElsewhereIsAnotherOne() throws {
        let c = try XCTUnwrap(HistoryCatchUp(ring(at: 1_000, behind: 1_000)))
        var finishedElsewhere = c, cleared = c, otherRing = c
        XCTAssertFalse(finishedElsewhere.resume(ring(at: 2_100, behind: 700)))
        XCTAssertFalse(cleared.resume(ring(at: 5, behind: 700)))
        XCTAssertFalse(otherRing.resume(.init(write: 1_900, acknowledged: 1_100, capacity: 65_536)))
    }

    /// Days later the old share says nothing about what waits now: a new backlog starts, honestly at its own start.
    func testABacklogThatOutgrewItsShareStartsAgain() throws {
        var c = try XCTUnwrap(HistoryCatchUp(ring(at: 1_000, behind: 1_000)))
        c.advance(to: 1_600)
        XCTAssertFalse(c.resume(ring(at: 1_600, behind: 5_000)))
    }

    func testTheRestOfABacklogStillCountsWhenItIsSmall() throws {
        var c = try XCTUnwrap(HistoryCatchUp(ring(at: 1_000, behind: 1_000)))
        c.advance(to: 1_900)
        XCTAssertTrue(c.resume(ring(at: 1_900, behind: 120)))
        XCTAssertEqual(c.percent, 90)
    }

    // MARK: Real replies

    /// WHOOP 4.0, 5.0 and MG replies: the pages behind are the write page less the acknowledged one.
    func testRingPointersFromRealReplies() {
        let whoop4 = hex("aa4c00a7247e220a01010000000050070100a307010050070100000000000000020035030000" +
                         "c2fc13008046394b00000000bbe1636aa02d0000bbe1636aa02d0000c6e4636ac07c000000000447ea04")
        XCTAssertEqual(DataRange.ringPointers(from: whoop4, cmdOff: 6),
                       .init(write: 0x107A3, acknowledged: 0x10750, capacity: capacity))
        let mg = hex("aa014c00010032d124982207010180b901005ab7010048b901005ab7010010000000000002" +
                     "00da1b00000ee31d00b0e1ff69d7430000a3ab266a3d4a0000a3ab266a3d4a00007cc7266a5c4f00000000623977f5")
        XCTAssertEqual(DataRange.ringPointers(from: mg, cmdOff: 10),
                       .init(write: 0x1B948, acknowledged: 0x1B75A, capacity: capacity))
        // The PENDING ack carries no pointers.
        XCTAssertNil(DataRange.ringPointers(from: hex("aa010c000100271124e8220402000000c391bc3d"), cmdOff: 10))
    }

    // MARK: Time left

    private func pace(pagesPerSecond: Double, seconds: Int, from start: TimeInterval = 0) -> HistoryCatchUpPace {
        var p = HistoryCatchUpPace()
        for s in 0...seconds { p.note(pages: Int(Double(s) * pagesPerSecond), at: start + Double(s)) }
        return p
    }

    func testNoTimeLeftBeforeEnoughWasMeasured() {
        XCTAssertNil(HistoryCatchUpPace().minutesLeft(pagesLeft: 1_000, at: 0))
        XCTAssertNil(pace(pagesPerSecond: 5, seconds: 30).minutesLeft(pagesLeft: 1_000, at: 30))
        XCTAssertNotNil(pace(pagesPerSecond: 5, seconds: 60).minutesLeft(pagesLeft: 1_000, at: 60))
    }

    func testTheTimeLeftIsRounded() {
        let p = pace(pagesPerSecond: 5, seconds: 60)
        XCTAssertEqual(p.minutesLeft(pagesLeft: 60, at: 60), 1)
        XCTAssertEqual(p.minutesLeft(pagesLeft: 1_560, at: 60), 5)
        XCTAssertEqual(p.minutesLeft(pagesLeft: 6_600, at: 60), 20)
        XCTAssertEqual(p.minutesLeft(pagesLeft: 17_900, at: 60), 60)
        XCTAssertEqual(p.minutesLeft(pagesLeft: 28_000, at: 60), 90)
        XCTAssertNil(p.minutesLeft(pagesLeft: 0, at: 60))
        XCTAssertNil(p.minutesLeft(pagesLeft: 1_000_000, at: 60))
    }

    func testTheTimeLeftGoesWhenChunksStop() {
        let p = pace(pagesPerSecond: 5, seconds: 60)
        XCTAssertNotNil(p.minutesLeft(pagesLeft: 1_000, at: 90))
        XCTAssertNil(p.minutesLeft(pagesLeft: 1_000, at: 91))
    }

    /// The minutes out of range are not reading time: the speed is measured again after them.
    func testAReconnectMeasuresAgain() {
        var p = pace(pagesPerSecond: 5, seconds: 60)
        p.note(pages: 305, at: 660)
        XCTAssertNil(p.minutesLeft(pagesLeft: 1_500, at: 660))
        for s in 1...60 { p.note(pages: 305 + s * 5, at: 660 + Double(s)) }
        XCTAssertEqual(p.minutesLeft(pagesLeft: 1_500, at: 720), 5)
    }

    func testTheSpeedFollowsTheLastThreeMinutes() {
        var p = pace(pagesPerSecond: 10, seconds: 60)
        for s in 1...240 { p.note(pages: 600 + s * 2, at: 60 + Double(s)) }
        XCTAssertEqual(p.minutesLeft(pagesLeft: 1_200, at: 300), 10)
    }

    // MARK: Reached time

    func testTheReachedTimeMovesOverANotWornGap() {
        let now = 1_800_000_000
        var r = HistoryReachedTime()
        XCTAssertNil(r.reached)
        r.note(now - 90_000, now: now)
        XCTAssertEqual(r.reached, now - 90_000)
        r.note(now - 30_000, now: now)
        XCTAssertEqual(r.reached, now - 30_000)
        // A small overlap is the same place.
        r.note(now - 30_600, now: now)
        XCTAssertEqual(r.reached, now - 30_000)
    }

    func testAWanderingClockShowsNoTime() {
        let now = 1_800_000_000
        var r = HistoryReachedTime()
        r.note(now + 86_400, now: now)
        XCTAssertNil(r.reached)
        r.note(now - 30_000, now: now)
        r.note(now - 900_000, now: now)
        XCTAssertNil(r.reached)
        r.note(5_000, now: now)
        XCTAssertNil(r.reached)
        r.note(now - 29_000, now: now)
        XCTAssertEqual(r.reached, now - 29_000)
    }
}
