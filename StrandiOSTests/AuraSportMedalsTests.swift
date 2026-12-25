import XCTest
import WhoopStore
@testable import NOOP_Staging

final class AuraSportMedalsTests: XCTestCase {
    private typealias Medals = AuraSportMedals
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        return c
    }

    private func day(_ index: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 6, day: 1))!.addingTimeInterval(Double(index - 1) * 86_400)
    }

    private func live(_ name: String, _ count: Int) -> [Medals.Progress] {
        let sessions = (0..<count).compactMap { Medals.Session(sport: name, source: "manual", start: day($0 + 1)) }
        return Medals.progress(sessions, calendar: calendar)
    }

    func testArtworkAndThresholds() {
        let keys = Medals.catalog.flatMap { sport in (1...5).compactMap { sport.key(tier: $0) } }
        XCTAssertEqual(Set(keys).count, 565)
        XCTAssertEqual(Medals.thresholds, [1, 5, 15, 40, 100])
        XCTAssertEqual(Medals.lookup("Football", source: "apple-health").slug, "american-football")
        XCTAssertTrue(Medals.lookup("Football", source: "manual").isPrivate)
        XCTAssertTrue(Medals.lookup("Sexual activity").isPrivate)
        XCTAssertEqual(Medals.lookup("Swimming").slug, "swimming")
        for (i, threshold) in Medals.thresholds.enumerated() {
            XCTAssertEqual(live("Surfing", threshold).first?.tier, i + 1)
            XCTAssertEqual(live("Surfing", threshold - 1).first?.tier ?? 0, i)
        }
    }

    func testBackfillIncrementCorrectionRestoreAndAcknowledgement() throws {
        var phone = Medals.Ledger()
        phone.record(live("Running", 4), now: day(4), calendar: calendar)
        XCTAssertTrue(phone.pending(phone.owned([])).isEmpty)
        var backup = phone
        let hit = live("Running", 5)
        phone.record(hit, now: day(5), calendar: calendar)
        let key = try XCTUnwrap(phone.pending(phone.owned(hit)).first?.key)
        XCTAssertEqual(key, "sport-running.2")
        let data = try JSONEncoder().encode(phone)
        phone = try JSONDecoder().decode(Medals.Ledger.self, from: data)
        XCTAssertEqual(phone.pending(phone.owned(hit)).first?.key, key)
        phone.acknowledge([key])
        phone.record(live("Running", 2), now: day(6), calendar: calendar)
        let corrected = phone.owned(live("Running", 2)).first
        XCTAssertEqual(corrected?.crossed, [day(1), day(5)])
        XCTAssertEqual(corrected?.activeDays, 2)
        backup.record(hit + live("Walking", 1), now: day(7), calendar: calendar)
        let merged = try XCTUnwrap(Medals.Ledger.merge(phone, backup))
        XCTAssertTrue(merged.pending(merged.owned([])).isEmpty)
        XCTAssertEqual(merged.owned([]).count, 2)
        XCTAssertEqual(merged.owned([]).first?.tier, 2)
        XCTAssertEqual(Medals.Ledger.merge(merged, merged), merged)
    }

    func testPrivateEvidenceHasNoCueOrNamedGrant() throws {
        var book = Medals.Ledger()
        book.record([], now: day(1), calendar: calendar)
        book.record(live("Sexual activity", 5) + live("My custom label", 5), now: day(5), calendar: calendar)
        XCTAssertTrue(book.pending(book.owned([])).isEmpty)
        XCTAssertEqual(book.owned([]).map(\.tier), [2, 2])
        let data = String(decoding: try JSONEncoder().encode(book), as: UTF8.self).lowercased()
        XCTAssertFalse(data.contains("sexual"))
        XCTAssertFalse(data.contains("custom"))
    }

    func testCompletedWorkoutsAndExplicitLogDaysOnly() throws {
        let start = Int(day(1).timeIntervalSince1970)
        let now = Int(day(6).timeIntervalSince1970)
        func workout(_ from: Int, _ to: Int, _ source: String = "manual") -> Medals.Workout? {
            let row = WorkoutRow(startTs: from, endTs: to, sport: "Stretching", source: source,
                                 durationS: nil, energyKcal: nil, avgHr: nil, maxHr: nil, strain: nil,
                                 distanceM: nil, zonesJSON: nil, notes: nil, steps: nil, kcalTyped: nil, avgHrTyped: nil)
            return Medals.Workout(row, through: now)
        }
        let rows = [workout(start, start + 300), workout(start + 300, start + 600),
                    workout(start + 86_400, start + 90_000, "my-whoop-noop"),
                    workout(now - 100, now + 5), workout(start, start)].compactMap { $0 }
        XCTAssertEqual(rows.count, 3)
        func log(_ name: String, _ day: String, _ answer: Bool, _ source: String = "tap") -> LogEntryRow {
            LogEntryRow(id: UUID().uuidString, deviceId: LogBook.deviceId, item: name, day: "2026-06-" + day,
                        answer: answer, source: source, createdAt: start)
        }
        let logs = [log("stretching", "01", true), log("stretching", "02", false),
                    log("mindfulness", "02", true), log("stretching", "03", true, "workout"),
                    log("stretching", "04", true, "auto"), log("stretching", "12", true)]
        let history = [TimeZoneRow(since: 0, identifier: "UTC", offsetSeconds: 0)]
        let live = Medals.evidence(rows, logs: logs, zones: history, fallback: TimeZone(identifier: "America/Chicago")!,
                                   calendar: calendar, now: day(6))
        XCTAssertEqual(live.count, 2)
        XCTAssertEqual(live.first { $0.sport.slug == "stretching" }?.activeDays, 1)
        XCTAssertEqual(live.first { $0.sport.slug == "meditation" }?.activeDays, 1)
    }
}
