#if os(iOS)
import ScaleProtocol
import WhoopStore
import XCTest
@testable import NOOP_Staging

/// What draws weight or body composition reloads on `Repository.bodySeq`: a weigh-in is in none of `refresh()`'s
/// caches, so `refreshSeq` stays put and an open sheet kept the old numbers.
@MainActor
final class BodyRevisionTests: XCTestCase {
    private let person = NoopScaleData.Person(age: 40, male: true, heightCm: 180)
    private let day = Repository.localDayKey(Date().addingTimeInterval(-86_400))

    private func repo() async throws -> (Repository, WhoopStore) {
        let store = try await WhoopStore.inMemory()
        let repo = Repository(deviceId: "my-whoop")
        repo.setStoreForTesting(store)
        await repo.refresh()
        return (repo, store)
    }

    /// `change` moves the body revision and leaves every other page alone.
    private func moves(_ repo: Repository, _ what: String, _ change: () async -> Void) async {
        let (body, all) = (repo.bodySeq, repo.refreshSeq)
        await change()
        XCTAssertGreaterThan(repo.bodySeq, body, what)
        XCTAssertEqual(repo.refreshSeq, all, "\(what): no other page reloads")
    }

    func testEveryChangeOfALoggedWeightMovesIt() async throws {
        let (repo, _) = try await repo()
        let at = Int(Repository.dayKeyDate(day)!.timeIntervalSince1970) + 8 * 3600
        await moves(repo, "logged") { await repo.addLogEntry(item: "weight", day: day, start: at, amount: 80, unit: "kg") }
        var rows = await repo.logEntries(day: day)
        let row = try XCTUnwrap(rows.first { $0.item == "weight" })
        await moves(repo, "edited") { await repo.updateLogEntry(row, start: at, end: nil, amount: 79, note: nil) }
        rows = await repo.logEntries(day: day)
        let edited = try XCTUnwrap(rows.first { $0.item == "weight" })
        let kept = repo.deletedLogEntry(edited)
        await moves(repo, "deleted") { await repo.deleteLogEntry(edited) }
        await moves(repo, "undone") { await repo.restoreLogEntry(kept) }
    }

    func testAScaleWeighInAndANewFormulaMoveIt() async throws {
        let keys = [NoopMarkers.storageKey, NoopScaleData.autoPinnedKey]
        let before = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer { for (key, value) in zip(keys, before) { UserDefaults.standard.set(value, forKey: key) } }
        let (repo, store) = try await repo()
        let weighIn = NoopScaleWeighIn(reading: .init(weightKg: 80, lowOhm: 480, highOhm: 430, heartRate: nil), bodyFatPercent: 20,
                                       formula: NoopScaleSettings.xiaomi, person: person, at: Date())
        _ = try await store.upsertBodyMeasurements(weighIn.rows(deviceId: repo.deviceId))
        await moves(repo, "scale") { await weighIn.storeScaleData(repo: repo) }
        // The scan's card works the series out through the same call.
        await moves(repo, "formula") {
            await NoopScaleData.recalculate(repo: repo, person: person, formula: NoopScaleSettings.published)
        }
    }

    func testARefreshAndAnotherLogLeaveItAlone() async throws {
        let (repo, _) = try await repo()
        let body = repo.bodySeq
        await repo.refresh()
        let at = Int(Repository.dayKeyDate(day)!.timeIntervalSince1970) + 8 * 3600
        await repo.addLogEntry(item: "mood", day: day, start: at, amount: 4)
        XCTAssertEqual(repo.bodySeq, body)
    }

    /// See all and Edit list what has readings: a first weigh-in is there at once.
    func testAFirstWeighInJoinsTheListOfMeasures() async throws {
        let (repo, store) = try await repo()
        var all = await repo.exploreAllSeries()
        XCTAssertEqual(all?["smart-scale:scale_weight"]?.isEmpty, true)
        _ = try await store.upsertMetricSeries([MetricPoint(day: day, key: "scale_weight", value: 80)], deviceId: NoopScaleData.source)
        repo.noteBodyChanged()
        all = await repo.exploreAllSeries()
        XCTAssertEqual(all?["smart-scale:scale_weight"]?.count, 1)
    }
}
#endif
