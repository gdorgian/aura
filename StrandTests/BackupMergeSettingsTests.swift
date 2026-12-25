import XCTest
import SQLite3
import WhoopStore
import StrandFitness
import StrandImport
@testable import NOOP_Staging

/// Adding a backup to a record that holds data brings back goals, the streak, chests, and the settings and
/// page layouts this phone never changed.
final class BackupMergeSettingsTests: XCTestCase {

    private var suites: [String] = []

    override func tearDownWithError() throws {
        for name in suites { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        suites = []
    }

    private func freshDefaults() throws -> UserDefaults {
        let name = "backupmerge-test-\(UUID().uuidString)"
        suites.append(name)
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    private func day(_ n: Int) -> Date { Date(timeIntervalSinceReferenceDate: Double(n) * 86_400) }

    private func chest(_ id: String, opened: Bool) throws -> Any {
        var c = RewardChest(id: id, tier: .rare, reason: "test", earnedAt: day(1))
        if opened { c.openedAt = day(2); c.reward = .item("widget-road") }
        return try JSONSerialization.jsonObject(with: JSONEncoder().encode(c))
    }

    private func goalsRecord(start: Int, chests: [Any], owned: [String], restPerWeek: Int) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "goals": [], "restPerWeek": restPerWeek, "pauses": [], "chests": chests, "owned": owned,
            "goalsOn": true, "streaksOn": true, "startDay": day(start).timeIntervalSinceReferenceDate,
        ])
    }

    private func read(_ data: Data?) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? [String: Any])
    }

    /// The phone reinstalled today and earned one chest; the backup holds a long run and an opened chest.
    /// A restore brought back neither the nutrition plan (stored as data) nor a hand-set sleep need.
    func testNutritionPlanAndSleepNeedRoundTripThroughTheBackup() throws {
        let phone = try freshDefaults(), fresh = try freshDefaults()
        var goals = NutritionGoals()
        goals.calorieOverride = 2_150
        goals.save(phone)
        phone.set(420, forKey: SleepNeedPrefs.key)
        phone.set("fahrenheit", forKey: UnitPrefs.skinTempDisplayKey)
        let encoded = try XCTUnwrap(BackupAuraState.encode(from: phone))
        BackupAuraState.apply(encoded, to: fresh)
        XCTAssertEqual(NutritionGoals.load(fresh).calorieOverride, 2_150)
        XCTAssertEqual(SleepNeedPrefs.userMinutes(fresh), 420)
        XCTAssertEqual(fresh.string(forKey: UnitPrefs.skinTempDisplayKey), "fahrenheit")
    }

    /// Plans, stacks, habits and body age targets are the wearer's own work; a restore lost them.
    func testHiddenPlacesFromBothSidesStayHidden() throws {
        let home = RoutePrivacy.Place(name: "Home", lat: 1, lon: 2, radiusM: 300)
        let work = RoutePrivacy.Place(name: "Work", lat: 3, lon: 4, radiusM: 200)
        var moved = home
        moved.radiusM = 500
        let joined = try XCTUnwrap(RoutePrivacyStore.mergedPlaces(phone: JSONEncoder().encode([moved]),
                                                                  backup: JSONEncoder().encode([home, work])))
        XCTAssertEqual(try JSONDecoder().decode([RoutePrivacy.Place].self, from: joined), [moved, work])
    }

    func testWhatTheWearerBuiltRoundTripsThroughTheBackup() throws {
        let phone = try freshDefaults(), fresh = try freshDefaults()
        let keys = ["noop.plans", "noop.stacks.v1", "noop.log.habits", "noop.ages.targets.v1"]
        for (i, key) in keys.enumerated() { phone.set(Data([UInt8(i), 7]), forKey: key) }
        BackupAuraState.apply(try XCTUnwrap(BackupAuraState.encode(from: phone)), to: fresh)
        for (i, key) in keys.enumerated() { XCTAssertEqual(fresh.data(forKey: key), Data([UInt8(i), 7]), key) }
    }

    func testMergeKeepsTheBackupsStreakAndEveryUnlock() throws {
        let mine = try goalsRecord(start: 100, chests: [chest("a", opened: false), chest("new", opened: false)],
                                   owned: ["icon-frost"], restPerWeek: 2)
        let theirs = try goalsRecord(start: 50, chests: [chest("a", opened: true)],
                                     owned: ["widget-road"], restPerWeek: 1)

        let merged = try read(NoopGoalsStore.merged(phone: mine, backup: theirs))

        XCTAssertEqual(merged["startDay"] as? Double, day(50).timeIntervalSinceReferenceDate)
        XCTAssertEqual(merged["restPerWeek"] as? Int, 1)
        XCTAssertEqual(Set(merged["owned"] as? [String] ?? []), ["widget-road", "icon-frost"])
        let chests = try XCTUnwrap(merged["chests"] as? [[String: Any]])
        XCTAssertEqual(Set(chests.compactMap { $0["id"] as? String }), ["a", "new"])
        XCTAssertNotNil(chests.first { $0["id"] as? String == "a" }?["openedAt"], "An opened chest stays opened")
    }

    /// The year's bar: a restore brings it, and adding a backup keeps the one locked first with the check-ins of both.
    func testTheYearBarRidesTheBackupAndTheOneLockedFirstWins() throws {
        let old = try freshDefaults(), fresh = try freshDefaults(), phone = try freshDefaults()
        var first = YearBarRecord(year: 2027)
        first.goal = .fullNights
        first.bar = 220
        first.lockedOn = "2027-01-01"
        first.lockedAt = 100
        first.save(to: old)
        let encoded = try XCTUnwrap(BackupAuraState.encode(from: old))
        BackupAuraState.apply(encoded, to: fresh)
        XCTAssertEqual(YearBarRecord.load(from: fresh), first)

        var later = first
        later.bar = 245
        later.lockedAt = 900
        later.lastCheckIn = "2027-02"
        later.save(to: phone)
        BackupMergeSettings.apply(try XCTUnwrap(BackupSettings.encode([BackupAuraState.canonicalKey: encoded])), to: phone)
        XCTAssertEqual(YearBarRecord.load(from: phone)?.bar, 220)
        XCTAssertEqual(YearBarRecord.load(from: phone)?.lastCheckIn, "2027-02")
    }

    /// The widget outfit, chest scene, app icon and Biscuit's style ride the backup.
    func testUnlockChoicesRoundTripThroughTheBackup() throws {
        let source = try freshDefaults()
        let values: [String: Any] = ["noop.widget.face": "face-crown", "noop.chest.scenesOpened": 4,
                                     "noop.appIcon": "AppIcon-Frost", "noop.biscuit.style.name": "Crumb",
                                     "noop.biscuit.style.glow": false, "noop.biscuit.style.talk": "usual"]
        for (key, value) in values { source.set(value, forKey: key) }
        let restored = try freshDefaults()
        BackupAuraState.apply(try XCTUnwrap(BackupAuraState.encode(from: source)), to: restored)
        for (key, value) in values {
            XCTAssertEqual(restored.object(forKey: key) as? NSObject, value as? NSObject, key)
        }
    }

    func testTheJournalsOrderComesOnlyWithItsList() throws {
        let source = try freshDefaults()
        source.set("alcohol\nmood", forKey: NoopJournalPrefs.enabledKey)
        source.set(true, forKey: NoopJournalPrefs.ownOrderKey)
        let settings = try XCTUnwrap(BackupSettings.encode([
            "aura.state": try XCTUnwrap(BackupAuraState.encode(from: source)),
        ]))

        let fresh = try freshDefaults()
        BackupMergeSettings.apply(settings, to: fresh)
        XCTAssertEqual(fresh.string(forKey: NoopJournalPrefs.enabledKey), "alcohol\nmood")
        XCTAssertTrue(fresh.bool(forKey: NoopJournalPrefs.ownOrderKey))

        let used = try freshDefaults()
        used.set("mood\nstress", forKey: NoopJournalPrefs.enabledKey)
        BackupMergeSettings.apply(settings, to: used)
        XCTAssertEqual(used.string(forKey: NoopJournalPrefs.enabledKey), "mood\nstress")
        XCTAssertFalse(used.bool(forKey: NoopJournalPrefs.ownOrderKey))
    }

    func testMergeKeepsThisPhonesOutfitIconAndStyle() throws {
        let source = try freshDefaults()
        source.set("face-crown", forKey: "noop.widget.face")
        source.set(4, forKey: "noop.chest.scenesOpened")
        source.set("AppIcon-Frost", forKey: "noop.appIcon")
        source.set("Crumb", forKey: "noop.biscuit.style.name")
        source.set("Toast", forKey: "noop.biscuit.style.coat")
        let settings = try XCTUnwrap(BackupSettings.encode([
            "aura.state": try XCTUnwrap(BackupAuraState.encode(from: source)),
        ]))

        let phone = try freshDefaults()
        phone.set(6, forKey: "noop.chest.scenesOpened")
        phone.set("", forKey: "noop.appIcon")              // the default icon
        phone.set("Mine", forKey: "noop.biscuit.style.name")
        BackupMergeSettings.apply(settings, to: phone)

        XCTAssertEqual(phone.string(forKey: "noop.widget.face"), "face-crown")
        XCTAssertEqual(phone.integer(forKey: "noop.chest.scenesOpened"), 6)
        XCTAssertEqual(phone.string(forKey: "noop.appIcon"), "AppIcon-Frost")
        XCTAssertTrue(phone.bool(forKey: "noop.appIcon.pending"))
        XCTAssertEqual(phone.string(forKey: "noop.biscuit.style.name"), "Mine")
        XCTAssertEqual(phone.string(forKey: "noop.biscuit.style.coat"), "Toast")

        phone.set("AppIcon-Volt", forKey: "noop.appIcon")  // picked here
        BackupMergeSettings.apply(settings, to: phone)
        XCTAssertEqual(phone.string(forKey: "noop.appIcon"), "AppIcon-Volt")
    }

    @MainActor func testABroughtBackIconGoesOnlyOverTheDefaultAndOnlyIfOwned() {
        func apply(_ current: String?, _ owned: [String]) -> String? {
            AppIconRecord.toApply(wanted: "AppIcon-Frost", current: current, owned: owned)
        }
        XCTAssertEqual(apply(nil, ["icon-frost"]), "AppIcon-Frost")
        XCTAssertNil(apply("AppIcon-Volt", ["icon-frost"]))
        XCTAssertNil(apply(nil, []))
    }

    /// After a restore or merge landed, the store in memory writes nothing over what came back.
    @MainActor func testNothingIsWrittenOnceARestoreOrMergeHasLanded() throws {
        let name = "backupmerge-test-\(UUID().uuidString)"
        suites.append(name)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        var landed = false
        let store = NoopGoalsStore(defaults: defaults, replaced: { landed })
        store.setGoals(true)
        XCTAssertNotNil(defaults.data(forKey: "noop.goals.v1"), "Before that it saves as usual")

        landed = true
        let before = defaults.persistentDomain(forName: name)
        store.setStreaks(true)
        store.markPresented("chest")
        store.setGoals(false)

        XCTAssertEqual(defaults.persistentDomain(forName: name) as NSDictionary?, before as NSDictionary?)
    }

    /// The theme comes with its Today onto a phone still in Aura, from the Today of a backup too old to name it, and
    /// never over a theme or a Today of this phone's own.
    func testTheThemeComesOnlyOntoAPhoneThatChoseNothing() throws {
        func merged(_ backup: [String: Any], onto phone: [String: Any]) throws -> UserDefaults {
            let source = try freshDefaults(), here = try freshDefaults()
            backup.forEach { source.set($1, forKey: $0) }
            phone.forEach { here.set($1, forKey: $0) }
            BackupMergeSettings.apply(try XCTUnwrap(BackupSettings.encode(["aura.state": try XCTUnwrap(BackupAuraState.encode(from: source))])), to: here)
            return here
        }
        let today = "noop.layout.today"
        let new: [String: Any] = [NoopTheme.key: "glow", today: "rings-dials,day", NoopTheme.auraHeaderKey: "rings-gyro"]
        let taken = try merged(new, onto: [NoopTheme.key: "noop"])
        XCTAssertEqual(taken.string(forKey: NoopTheme.key), "glow")
        XCTAssertEqual(taken.string(forKey: NoopTheme.auraHeaderKey), "rings-gyro")
        XCTAssertEqual(try merged([today: "rings-dials,day"], onto: [NoopTheme.key: "noop"]).string(forKey: NoopTheme.key), "dials")
        for phone in [[NoopTheme.key: "donut"], [NoopTheme.key: "noop", today: "breathe,day"]] {
            let kept = try merged(new, onto: phone)
            XCTAssertEqual(kept.string(forKey: NoopTheme.key), phone[NoopTheme.key])
            XCTAssertNil(kept.object(forKey: NoopTheme.auraHeaderKey))
        }
    }

    /// Through the real merge: the phone's record holds data, its settings follow the rules, the streak comes.
    func testMergeIntoARecordWithDataBringsBackWhatThePhoneNeverChanged() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("backupmerge-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let source = try freshDefaults()
        source.set(try goalsRecord(start: 50, chests: [], owned: ["widget-road"], restPerWeek: 2), forKey: "noop.goals.v1")
        source.set(49, forKey: "noop.goals.celebrated")
        source.set("rest,sleep", forKey: "noop.layout.today")
        source.set(2, forKey: "noop.layout.today.version")
        source.set("a,b", forKey: "noop.layout.rest")

        let theirs = try await makeStore(tmp.appendingPathComponent("theirs.sqlite"), ts: 1)
        let mine = try await makeStore(tmp.appendingPathComponent("mine.sqlite"), ts: 2)
        let backup = tmp.appendingPathComponent("b.noopbak")
        try DataBackup.writeBackupForTesting(databaseAt: theirs, to: backup, settings: [
            "aura.state": try XCTUnwrap(BackupAuraState.encode(from: source)),
            "profile.age": 41, "profile.weightKg": 90.0,
        ])

        let phone = try freshDefaults()
        phone.set(30, forKey: "profile.age")            // untouched: what a fresh install writes
        phone.set(68.0, forKey: "profile.weightKg")     // changed here
        phone.set("stress", forKey: "noop.layout.rest") // rearranged here

        let result = DataBackup.merge(from: backup, toDatabaseAt: mine.path, settingsDefaults: phone)

        guard case .imported = result else { return XCTFail("Merge should succeed, got \(result)") }
        XCTAssertEqual(phone.integer(forKey: "profile.age"), 41)
        XCTAssertEqual(phone.double(forKey: "profile.weightKg"), 68)
        XCTAssertEqual(phone.string(forKey: "noop.layout.today"), "rest,sleep")
        XCTAssertEqual(phone.integer(forKey: "noop.layout.today.version"), 2)
        XCTAssertEqual(phone.string(forKey: "noop.layout.rest"), "stress")
        XCTAssertEqual(phone.integer(forKey: "noop.goals.celebrated"), 49)
        XCTAssertEqual(try read(phone.data(forKey: "noop.goals.v1"))["owned"] as? [String], ["widget-road"])
    }

    func testRestoreAndMergeReportTheirStepsInOrder() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("backupsteps-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let theirs = try await makeStore(tmp.appendingPathComponent("theirs.sqlite"), ts: 1)
        let mine = try await makeStore(tmp.appendingPathComponent("mine.sqlite"), ts: 2)
        let backup = tmp.appendingPathComponent("b.noopbak")
        try DataBackup.writeBackupForTesting(databaseAt: theirs, to: backup)

        let merged = Steps()
        _ = DataBackup.merge(from: backup, toDatabaseAt: mine.path, settingsDefaults: try freshDefaults(),
                             progress: { merged.add($0) })
        XCTAssertEqual(merged.all, [.opening, .checking, .savingCopy, .adding, .settings])

        let restored = Steps()
        _ = DataBackup.restore(from: backup, toDatabaseAt: mine.path, settingsDefaults: try freshDefaults(),
                               progress: { restored.add($0) })
        XCTAssertEqual(restored.all, [.opening, .checking, .savingCopy, .replacing, .settings])
    }

    /// A damaged backup is refused in plain words; what SQLite said is kept for the bug report only.
    func testADamagedBackupSaysSoPlainly() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("backupbad-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let bad = tmp.appendingPathComponent("bad.sqlite")
        try (Data("SQLite format 3\0".utf8) + Data(repeating: 7, count: 8_192)).write(to: bad)

        let result = DataBackup.restore(from: bad, toDatabaseAt: tmp.appendingPathComponent("live.sqlite").path,
                                        settingsDefaults: try freshDefaults())

        guard case .failure(let message) = result else { return XCTFail("Should be refused, got \(result)") }
        XCTAssertEqual(message, "This backup file is damaged. Nothing was changed. Try an earlier backup.")
        XCTAssertNotNil(UserDefaults.standard.string(forKey: DataBackup.lastFailureKey))
    }

    private final class Steps: @unchecked Sendable {
        private(set) var all: [BackupStep] = []
        func add(_ step: BackupStep) { all.append(step) }
    }

    /// A migrated store holding one heart-rate sample, so it counts as a record with data.
    private func makeStore(_ url: URL, ts: Int) async throws -> URL {
        _ = try await WhoopStore(path: url.path)
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        let sql = "INSERT INTO hrSample (deviceId, ts, bpm) VALUES ('my-whoop', \(ts), 60);"
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        return url
    }
}
