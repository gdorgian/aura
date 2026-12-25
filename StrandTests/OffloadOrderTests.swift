import XCTest
@testable import NOOP_Staging
import WhoopProtocol
import WhoopStore

/// Store, then acknowledge. The ack tells the strap to free the records, so it must come after every write of the
/// chunk, never after a failed one, and frames must reach the Backfiller in the order the strap sent them.
@MainActor
final class OffloadOrderTests: XCTestCase {
    private enum Step: String { case insert, archive, raw, cursor }
    private struct Failed: Error {}

    /// Writes down each step when it has finished, a suspension after it began, and fails the one asked for.
    @MainActor private final class Journal: BackfillStoreWriting {
        var done: [String] = []
        var failing: Step?

        func step(_ step: Step) async throws {
            for _ in 0..<5 { await Task.yield() }
            if step == failing { throw Failed() }
            done.append(step.rawValue)
        }
        func insert(_ streams: Streams, deviceId: String) async throws
            -> (hr: Int, rr: Int, events: Int, battery: Int,
                spo2: Int, skinTemp: Int, resp: Int, gravity: Int) {
            try await step(.insert)
            return (0, 0, 0, 0, 0, 0, 0, 0)
        }
        #if canImport(Compression)
        func enqueueRawBatch(_ meta: RawBatchMeta, frames: [[UInt8]]) async throws { try await step(.raw) }
        #endif
        func setCursor(_ name: String, _ value: Int) async throws { try await step(.cursor) }
        func cursor(_ name: String) async throws -> Int? { nil }
    }

    private func metadata(_ cmd: UInt8, trim: UInt32, _ family: DeviceFamily) -> [UInt8] {
        func le32(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) } }
        let payload = le32(1_700_000_000) + [0, 0] + le32(0) + le32(trim)
        return family == .whoop5 ? puffinCommandFrame(cmd: cmd, seq: 0, payload: payload, type: 49)
                                 : frameFromPayload(payload, type: 49, seq: 0, cmd: cmd)
    }

    /// A record with a broken checksum: it needs the reject archive, so its chunk takes every step there is.
    private func rejectedRecord(_ family: DeviceFamily) -> [UInt8] {
        var frame = family == .whoop5 ? puffinCommandFrame(cmd: 0, seq: 18, payload: [1, 2, 3], type: 47)
                                      : frameFromPayload([1, 2, 3], type: 47, seq: 25)
        frame[frame.count - 1] ^= 0xff
        return frame
    }

    private func backfiller(_ journal: Journal, _ family: DeviceFamily) -> Backfiller {
        let b = Backfiller(store: journal, deviceId: "test",
                           ackTrim: { trim, _ in journal.done.append("ack \(trim)") },
                           enableRawCapture: true,
                           rejectedSink: { _, _, _ in
                               do { try await journal.step(.archive); return true } catch { return false }
                           })
        b.begin(family: family)
        return b
    }

    func testAChunkIsAckedOnlyAfterItsLastWrite() async {
        for family in [DeviceFamily.whoop4, .whoop5] {
            let journal = Journal(), b = backfiller(journal, family)
            await b.ingest(rejectedRecord(family))
            await b.ingest(metadata(2, trim: 42, family))
            XCTAssertEqual(journal.done, ["insert", "archive", "raw", "cursor", "ack 42"], "\(family)")
        }
    }

    /// Neither the chunk whose write failed nor the empty END after it is acked: that ack would free both.
    func testNoWriteMayFailAndStillBeAcked() async {
        for family in [DeviceFamily.whoop4, .whoop5] {
            for step in [Step.insert, .archive, .raw, .cursor] {
                let journal = Journal(), b = backfiller(journal, family)
                journal.failing = step
                await b.ingest(rejectedRecord(family))
                await b.ingest(metadata(2, trim: 42, family))
                journal.failing = nil
                await b.ingest(metadata(2, trim: 43, family))
                XCTAssertFalse(journal.done.contains { $0.hasPrefix("ack") }, "\(family), \(step): \(journal.done)")
                XCTAssertNil(b.lastAckedTrim)
            }
        }
    }

    /// 3,000 frames arrive before the drain has run once: every one is ingested, in order, one at a time.
    func testABurstFarLargerThanOneSliceKeepsItsOrder() async {
        var seen: [Int] = [], running = 0, most = 0
        let drain = BackfillDrain(batchSize: 12, ingest: { frame in
            running += 1; most = max(most, running)
            if frame[0] == 0 { await Task.yield() }
            seen.append(Int(frame[0]) | Int(frame[1]) << 8)
            running -= 1
        }, afterIngest: { true })
        for i in 0..<3_000 { drain.route([UInt8(i & 0xff), UInt8(i >> 8)]) }
        await drain.settle()
        XCTAssertEqual(seen, Array(0..<3_000))
        XCTAssertEqual(most, 1)
    }

    /// The link ends while the first chunk is being written, with a second one queued behind it. Neither is acked,
    /// and the next link's chunk waits for the old write, then goes through whole.
    func testALinkThatEndsInTheMiddleOfABatchAcksNothingAndTheNextOneStartsClean() async {
        for family in [DeviceFamily.whoop4, .whoop5] {
            let journal = Journal()
            let writing = expectation(description: "the first chunk is being written")
            var release: CheckedContinuation<Void, Never>?
            var held = false
            let b = Backfiller(store: journal, deviceId: "test",
                               ackTrim: { trim, _ in journal.done.append("ack \(trim)") },
                               rejectedSink: { _, trim, _ in
                                   if !held { held = true; await withCheckedContinuation { release = $0; writing.fulfill() } }
                                   journal.done.append("archive \(trim)")
                                   return true
                               })
            b.begin(family: family)
            let drain = BackfillDrain(batchSize: 12, ingest: { await b.ingest($0) }, afterIngest: { true })
            for trim in [UInt32(42), 43] {
                drain.route(rejectedRecord(family))
                drain.route(metadata(2, trim: trim, family))
            }
            await fulfillment(of: [writing], timeout: 2)
            XCTAssertFalse(journal.done.contains { $0.hasPrefix("ack") }, "the archive is still being written")

            drain.linkEnded(); b.linkEnded()
            XCTAssertTrue(drain.ingestOutlivedItsLink)
            b.begin(family: family)
            drain.route(rejectedRecord(family))
            drain.route(metadata(2, trim: 44, family))
            release?.resume()
            await drain.settle()

            XCTAssertEqual(journal.done.filter { $0 != "raw" && $0 != "cursor" },
                           ["insert", "archive 42", "insert", "archive 44", "ack 44"], "\(family)")
        }
    }
}
