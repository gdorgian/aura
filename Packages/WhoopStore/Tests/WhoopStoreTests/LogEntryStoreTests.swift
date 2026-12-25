import XCTest
@testable import WhoopStore

final class LogEntryStoreTests: XCTestCase {
    func testRoundTripOrderUpsertAndDelete() async throws {
        let store = try await WhoopStore.inMemory()
        let rows = [
            LogEntryRow(id: "late", deviceId: "d", item: "coffee", day: "2026-10-30", start: 2_000, amount: 80,
                        unit: "mg", source: "tap", createdAt: 2_000),
            LogEntryRow(id: "shelf", deviceId: "d", item: "magnesium", day: "2026-10-30", answer: true,
                        source: "sheet", createdAt: 1_500),
            LogEntryRow(id: "early", deviceId: "d", item: "water", day: "2026-10-30", start: 1_000, amount: 250,
                        unit: "ml", source: "tap", createdAt: 1_000),
            LogEntryRow(id: "no", deviceId: "d", item: "alcohol", day: "2026-10-29", answer: false,
                        source: "journal", createdAt: 900),
            LogEntryRow(id: "x", deviceId: "other", item: "water", day: "2026-10-30", source: "tap", createdAt: 1),
        ]
        try await store.upsertLogEntries(rows)

        var read = try await store.logEntries(deviceId: "d", from: "2026-10-30", to: "2026-10-30")
        XCTAssertEqual(read.map(\.id), ["early", "late", "shelf"], "timed in order, untimed last")
        XCTAssertEqual(read.last?.answer, true)

        let night = try await store.logEntries(deviceId: "d", from: "2026-10-29", to: "2026-10-29")
        XCTAssertEqual(night.first?.answer, false, "a no is kept")

        var edited = rows[0]
        edited.amount = 120
        edited.editedAt = 3_000
        try await store.upsertLogEntries([edited])
        read = try await store.logEntries(deviceId: "d", ids: ["late"])
        XCTAssertEqual(read.first?.amount, 120)
        XCTAssertEqual(read.first?.createdAt, 2_000, "an edit keeps when it was first logged")

        let removed = try await store.deleteLogEntries(ids: ["late", "missing"])
        XCTAssertEqual(removed, 1)
        let count = try await store.logEntryCount(deviceId: "d")
        XCTAssertEqual(count, 3)
    }

    func testEntriesOfItemsOnly() async throws {
        let store = try await WhoopStore.inMemory()
        try await store.upsertLogEntries([
            LogEntryRow(id: "a", deviceId: "d", item: "period", day: "2026-01-02", amount: 3, unit: "flow", source: "sheet", createdAt: 1),
            LogEntryRow(id: "b", deviceId: "d", item: "cycle.cramps", day: "2026-01-02", amount: 2, unit: "severity", source: "sheet", createdAt: 2),
            LogEntryRow(id: "c", deviceId: "d", item: "coffee", day: "2026-01-02", source: "tap", createdAt: 3),
            LogEntryRow(id: "d", deviceId: "d", item: "period", day: "2025-12-01", source: "sheet", createdAt: 4),
            LogEntryRow(id: "e", deviceId: "other", item: "period", day: "2026-01-02", source: "sheet", createdAt: 5),
        ])
        let read = try await store.logEntries(deviceId: "d", items: ["period", "cycle.cramps"], from: "2026-01-01", to: "2026-12-31")
        XCTAssertEqual(read.map(\.id), ["a", "b"])
        let none = try await store.logEntries(deviceId: "d", items: [], from: "0000-01-01", to: "9999-12-31")
        XCTAssertTrue(none.isEmpty)
    }
}
