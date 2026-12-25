import XCTest
import WhoopStore
@testable import NOOP_Staging

/// The lock on Sober: when it holds, and what it hides inside Aura.
@MainActor
final class SoberLockTests: XCTestCase {
    private let left = Date(timeIntervalSince1970: 1_800_000_000)

    override func tearDown() async throws {
        SoberLock.shared.held = nil
        await SoberUrgeActivity.shared.end().value
    }

    func testItStaysOpenForAMinuteAway() {
        XCTAssertTrue(SoberLockRule.staysOpen(left: left, now: left))
        XCTAssertTrue(SoberLockRule.staysOpen(left: left, now: left.addingTimeInterval(60)))
        XCTAssertFalse(SoberLockRule.staysOpen(left: left, now: left.addingTimeInterval(61)))
        XCTAssertFalse(SoberLockRule.staysOpen(left: left, now: left.addingTimeInterval(-5)), "a clock set back does not keep it open")
    }

    func testItHidesWhileLockedAndInTheAppSwitcher() {
        XCTAssertFalse(SoberLockRule.hides(on: false, open: false, inFront: false), "off, it never hides anything")
        XCTAssertTrue(SoberLockRule.hides(on: true, open: false, inFront: true))
        XCTAssertFalse(SoberLockRule.hides(on: true, open: true, inFront: true))
        XCTAssertTrue(SoberLockRule.hides(on: true, open: true, inFront: false), "the app switcher's picture")
    }

    func testTheTimelineNamesNoHabitWhileLocked() {
        let row = LogEntryRow(id: "detox-1", deviceId: LogBook.deviceId, item: DetoxLog.item, day: "2026-12-23", start: 1_800_000_000,
                              source: "sheet", note: DetoxLog.Target.kind(.alcohol).key, createdAt: 1_800_000_000)
        SoberLock.shared.held = .open
        XCTAssertEqual(NoopLogDisplay.value(row), "Alcohol")
        SoberLock.shared.held = .locked
        XCTAssertNil(NoopLogDisplay.value(row))
        XCTAssertFalse(NoopLogDisplay.spoken(row).localizedCaseInsensitiveContains("alcohol"))
    }

    /// The urge screen opens whatever the lock says.
    func testAnUrgeOpensWhileLocked() async throws {
        SoberLock.shared.held = .locked
        let repo = Repository(deviceId: "my-whoop")
        repo.setStoreForTesting(try await WhoopStore.inMemory())
        let start = Date().addingTimeInterval(-3 * 86_400)
        _ = await repo.startDetox(.kind(.alcohol), setup: .init(), day: Repository.localDayKey(start), start: start)
        let name = "sober-lock-tests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let navigation = NoopNavigation(defaults: defaults, resetsDay: false)
        // The app around the test may read its own counters into the store between two lines.
        for _ in 0..<100 where navigation.soberUrge == nil {
            await SoberStore.shared.reload(repo)
            navigation.openSoberUrge(repo: repo)
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertNotNil(navigation.soberUrge)
    }

    /// Locked, a slip carries the dose warning for every habit, the same words each time. Unlocked it is the drugs pack's alone.
    func testALockedSlipAlwaysWarnsOfTheDose() {
        let dose = NoopSoberSafety.dose.text
        for word in ["opioid", "alcohol", "sober"] { XCTAssertFalse(dose.lowercased().contains(word)) }
        for pack in SoberPack.allCases {
            for drug in [nil] + SoberDrug.allCases.map(Optional.some) {
                XCTAssertEqual(NoopSoberSafety.besideSlip(pack, drug: drug, locked: true)?.text, dose)
            }
        }
        XCTAssertEqual(NoopSoberSafety.besideSlip(.drugs, drug: .opioids, locked: false)?.text, NoopSoberSafety.opioids.text)
        XCTAssertNil(NoopSoberSafety.besideSlip(.drugs, drug: .stimulants, locked: false))
        XCTAssertNil(NoopSoberSafety.besideSlip(.smoking, drug: nil, locked: false))
    }

    func testTheLockRidesBackups() {
        XCTAssertTrue(BackupAuraState.keys.contains(SoberLock.key))
    }
}
