import StrandAnalytics
import SwiftUI
import WhoopStore
import XCTest
@testable import NOOP_Staging

/// What Sober lets out of Aura: the widgets' snapshot, and what they draw from it.
@MainActor
final class SoberOutsideTests: XCTestCase {
    private let day = SoberMath.day

    override func setUp() { SoberOutside.save(nil) }
    override func tearDown() {
        SoberOutside.save(nil)
    }

    /// A counter with everything private filled in.
    private func shown() async throws -> (SoberStore.Shown, Repository) {
        let repo = Repository(deviceId: "my-whoop")
        repo.setStoreForTesting(try await WhoopStore.inMemory())
        let start = Date().addingTimeInterval(-12.1 * 86_400)
        _ = await repo.startDetox(.kind(.alcohol), setup: .init(), day: Repository.localDayKey(start), start: start)
        var shown = await repo.soberShown()
        let id = try XCTUnwrap(shown.counters.first?.id)
        var plan = SoberPlan()
        plan.reason = "secret-reason"
        shown.plans[id] = plan
        return (shown, repo)
    }

    private func text(_ outside: SoberOutside?) throws -> String {
        String(decoding: try JSONEncoder().encode(XCTUnwrap(outside)), as: UTF8.self).lowercased()
    }

    func testTheSnapshotHoldsNothingPrivate() async throws {
        let (shown, _) = try await shown(), id = shown.counters[0].id.lowercased()
        let plain = try text(.of(shown, details: false, locked: false))
        for word in ["alcohol", "secret", "sober", "detox", id] { XCTAssertFalse(plain.contains(word), "\(word) in \(plain)") }

        let named = SoberOutside.of(shown, details: true, locked: false)
        XCTAssertEqual(named?.counter?.title, "Alcohol")
        XCTAssertFalse(try text(named).contains("secret"))
        XCTAssertFalse(try text(named).contains(id))

        let locked = SoberOutside.of(shown, details: true, locked: true)
        XCTAssertEqual(locked, SoberOutside(locked: true))
        XCTAssertEqual(try text(locked), #"{"locked":true}"#, "locked, it holds nothing but that")
        XCTAssertNil(locked?.face(at: Date()))
    }

    func testRestingAndEndedCountersLeaveIt() async throws {
        let (shown, repo) = try await shown()
        XCTAssertNotNil(SoberOutside.of(shown, details: false, locked: false))
        var resting = shown
        resting.counters = []
        XCTAssertNil(SoberOutside.of(resting, details: false, locked: false))

        // The app around the test follows the same changes with its own store, so each step is read again until it stands.
        func reads(_ there: Bool) async throws -> Bool {
            for _ in 0..<100 {
                await SoberStore.shared.reload(repo)
                if (SoberOutside.load() != nil) == there { return true }
                try await Task.sleep(for: .milliseconds(20))
            }
            return false
        }
        let written = try await reads(true)
        XCTAssertTrue(written)
        await repo.deleteDetox(shown.counters[0].row)
        let gone = try await reads(false)
        XCTAssertTrue(gone, "a deleted counter takes the snapshot with it")
    }

    /// The widget's face counts as the page's dial does, on each of the first 800 days and at each change.
    func testTheFaceCountsAsThePageDoes() throws {
        let since = 1_700_000_000
        for n in Swift.stride(from: 0, through: 800, by: 1) {
            let now = since + n * day + 3_600, date = Date(timeIntervalSince1970: TimeInterval(now))
            var steps = Array(SoberMath.reached(since: since, now: now).suffix(1))
            steps.append(SoberMath.next(since: since, now: now))
            let outside = SoberOutside(counter: .init(since: since, steps: steps.map { .init(days: $0, at: SoberMath.date(of: $0, since: since), name: "") }))
            let face = try XCTUnwrap(outside.face(at: date)), dial = SoberMath.Dial(since: since, now: now)
            XCTAssertEqual(face.lines, dial.lines, "day \(n)")
            XCTAssertEqual(face.done, dial.done, "day \(n)")
            XCTAssertEqual(face.years, dial.years, "day \(n)")
            XCTAssertEqual(face.next?.days, SoberMath.next(since: since, now: now), "day \(n)")
            XCTAssertEqual(face.number, n == 0 ? 1 : n)
        }
    }

    func testItCountsOnAWeekAheadWithFewEntries() {
        let since = 1_700_000_000
        let outside = SoberOutside(counter: .init(since: since, steps: [.init(days: 14, at: since + 14 * day, name: "")]))
        let now = Date(timeIntervalSince1970: TimeInterval(since + 12 * day + 100)), changes = outside.changes(after: now)
        XCTAssertEqual(changes.first?.timeIntervalSince1970, TimeInterval(since + 13 * day))
        XCTAssertEqual(changes.count, 7)
        XCTAssertEqual(outside.face(at: changes[0])?.number, 13)
        // The first day counts by the hour.
        XCTAssertEqual(outside.changes(after: Date(timeIntervalSince1970: TimeInterval(since))).count, 24 + 6)
        XCTAssertTrue(SoberOutside(locked: true).changes(after: now).isEmpty)
    }

    /// Siri: only on an unlocked phone with Sober not locked, and only of counters that run.
    func testSiriTellsNothingWhileLocked() async throws {
        XCTAssertTrue(HowLongFreeIntent.tells(unlocked: true, soberLocked: false))
        XCTAssertFalse(HowLongFreeIntent.tells(unlocked: false, soberLocked: false))
        XCTAssertFalse(HowLongFreeIntent.tells(unlocked: true, soberLocked: true))
        XCTAssertFalse(HowLongFreeIntent.tells(unlocked: false, soberLocked: true))
        let (shown, _) = try await shown(), now = Int(Date().timeIntervalSince1970)
        XCTAssertEqual(HowLongFreeIntent.running(shown, now: now).map { $0.seconds / day }, [12])
        XCTAssertTrue(HowLongFreeIntent.running(shown, now: shown.counters[0].started - 60).isEmpty, "one that has not begun")
    }

    /// iOS takes ten and drops the whole list with one more.
    func testSiriHasTenPhrasesAtMost() {
        XCTAssertLessThanOrEqual(NOOPShortcuts.appShortcuts.count, 10)
    }

    /// Hidden by iOS, or locked in Aura, a widget has no number to draw: an empty ring.
    func testAHiddenWidgetIsAnEmptyRing() async throws {
        let (shown, _) = try await shown(), now = Date()
        let open = try XCTUnwrap(SoberOutside.of(shown, details: true, locked: false))
        XCTAssertEqual(open.face(at: now)?.number, 12)
        XCTAssertNil(open.face(at: now, redacted: true))
        XCTAssertNil(SoberOutside.of(shown, details: true, locked: true)?.face(at: now))
    }

    /// Before its start a counter shows nothing, and the timeline wakes at the start.
    func testACounterThatHasNotBegun() {
        let since = 1_700_000_000, outside = SoberOutside(counter: .init(since: since, steps: []))
        let before = Date(timeIntervalSince1970: TimeInterval(since - 50))
        XCTAssertNil(outside.face(at: before))
        XCTAssertEqual(outside.changes(after: before).first?.timeIntervalSince1970, TimeInterval(since))
    }
}
