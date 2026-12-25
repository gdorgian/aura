import XCTest
import GRDB
import WhoopProtocol
@testable import WhoopStore

/// The "has this strap any WHOOP 4.0 history beats" check runs on every night's R-R read for a strap the registry
/// does not call a 4.0. On a 5.0, which has none, the `(deviceId, ts)` index made the answer a walk of every beat the
/// strap owns; the unary `+` sends it to the source index (upstream #2949's owner check, mirrored).
final class Whoop4HistoryCheckPlanTests: XCTestCase {
    func testTheCheckSeeksTheSourceIndex() async throws {
        let store = try await WhoopStore.inMemory()
        let base = 1_790_000_000
        let rr = (0..<500).map { RRInterval(ts: base + $0, rrMs: 900, srcChannel: .whoop5Historical) }
        try await store.insert(Streams(rr: rr), deviceId: "my-whoop")
        let plan = try await store.whoop4HistoryCheckPlanInTest(deviceId: "my-whoop")
        XCTAssertTrue(plan.contains { $0.contains("rrInterval_source_suspect") }, "\(plan)")
    }

    func testOxygenAndBreathingRowsReadBackByPosition() async throws {
        let store = try await WhoopStore.inMemory()
        let base = 1_790_000_000
        try await store.insert(Streams(spo2: [SpO2Sample(ts: base, red: 1200, ir: 3400)], resp: [RespSample(ts: base + 1, raw: 77)]),
                               deviceId: "my-whoop")
        let spo2 = try await store.spo2Samples(deviceId: "my-whoop", from: base - 10, to: base + 10, limit: 10)
        let resp = try await store.respSamples(deviceId: "my-whoop", from: base - 10, to: base + 10, limit: 10)
        XCTAssertEqual(spo2, [SpO2Sample(ts: base, red: 1200, ir: 3400)])
        XCTAssertEqual(resp.map(\.raw), [77])
        XCTAssertEqual(resp.map(\.ts), [base + 1])
    }
}

extension WhoopStore {
    /// The query plan of the 4.0-history check, as the store runs it.
    func whoop4HistoryCheckPlanInTest(deviceId: String) throws -> [String] {
        try syncRead { db in
            try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN SELECT EXISTS(SELECT 1 FROM rrInterval WHERE +deviceId = ? AND srcChannel = ?)",
                             arguments: [deviceId, RRSourceChannel.whoop4Historical.rawValue]).map { $0["detail"] as String? ?? "" }
        }
    }
}
