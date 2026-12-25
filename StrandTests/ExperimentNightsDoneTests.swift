import XCTest
import WhoopStore
import StrandAnalytics
@testable import NOOP_Staging

/// A05.1 (accuracy audit, 19 Dec 2026): a night counts as done only when the answer says it was done.
@MainActor
final class ExperimentNightsDoneTests: XCTestCase {

    private let plan = ExperimentPlan(id: "exp-read", title: "Reading", itemID: "reading",
                                      outcome: ExperimentOutcomes.outcome("totalSleepMin")!, layout: .alternating,
                                      washout: 0, minimumPerSide: 5, plannedNights: 14, startDay: "2026-11-01")

    private func row(_ id: String, day: String, answer: Bool?, amount: Double? = nil) -> LogEntryRow {
        LogEntryRow(id: id, deviceId: LogBook.deviceId, item: "reading", day: day, amount: amount, answer: answer,
                    source: "sheet", createdAt: 0)
    }

    func testANoAnswerIsNotDone() async throws {
        let store = try await WhoopStore.inMemory()
        let repo = Repository(deviceId: "my-whoop")
        repo.setStoreForTesting(store)
        try await store.upsertLogEntries([
            row("a", day: "2026-11-01", answer: false),            // "No"
            row("b", day: "2026-11-02", answer: true),             // "Yes"
            row("c", day: "2026-11-03", answer: nil),              // a tap with no answer: done
            row("d", day: "2026-11-04", answer: true),             // the same night twice
            row("e", day: "2026-11-04", answer: true),
            row("f", day: "2026-11-05", answer: false),            // answered Yes, then edited to No
        ])
        let done = await repo.experimentNightsDone(plan, to: "2026-11-14")
        XCTAssertEqual(done, ["2026-11-02", "2026-11-03", "2026-11-04"])
    }
}
