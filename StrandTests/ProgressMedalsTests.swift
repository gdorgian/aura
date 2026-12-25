import XCTest
import WhoopStore
import StrandFitness
@testable import NOOP_Staging

/// Settings › Fitness › Medals and trophies: on until the wearer turns it off, and it rides backups.
final class ProgressMedalsTests: XCTestCase {
    private func defaults() throws -> (UserDefaults, String) {
        let name = "medals-\(UUID().uuidString)"
        return (try XCTUnwrap(UserDefaults(suiteName: name)), name)
    }

    func testMedalsShowUntilTurnedOff() throws {
        let (d, name) = try defaults()
        defer { d.removePersistentDomain(forName: name) }
        XCTAssertTrue(ProgressMedals.shown(d), "on by default, so nothing changes for current wearers")
        d.set(false, forKey: ProgressMedals.key)
        XCTAssertFalse(ProgressMedals.shown(d))
        d.set(true, forKey: ProgressMedals.key)
        XCTAssertTrue(ProgressMedals.shown(d))
    }

    /// Medals off: the progression's queue is never read (so nothing is marked seen); a paid chest still opens.
    @MainActor
    func testMedalsOffRaiseNoMedalButAChest() {
        let chest = RewardChest(id: "ch-water-7", tier: .common, reason: "Water streak", earnedAt: Date(timeIntervalSince1970: 1_800_000_000))
        var read = 0
        let medal = ProgressShow.chest(RewardChest(id: "cp-medal", tier: .rare, reason: "Medal", earnedAt: chest.earnedAt))
        let queue: () -> ProgressShow? = { read += 1; return medal }
        XCTAssertEqual(ProgressMedals.next(medals: false, queue: queue, chest: { chest }), .chest(chest))
        XCTAssertNil(ProgressMedals.next(medals: false, queue: queue, chest: { nil }))
        XCTAssertEqual(read, 0, "with medals off the queue is not read")
        XCTAssertEqual(ProgressMedals.next(medals: true, queue: queue, chest: { chest }), medal)
        XCTAssertEqual(read, 1)
    }

    func testTheSwitchRidesABackup() throws {
        let (phone, a) = try defaults(), (restored, b) = try defaults()
        defer { phone.removePersistentDomain(forName: a); restored.removePersistentDomain(forName: b) }
        phone.set(false, forKey: ProgressMedals.key)
        BackupAuraState.apply(try XCTUnwrap(BackupAuraState.encode(from: phone)), to: restored)
        XCTAssertFalse(ProgressMedals.shown(restored))
    }
}
