import XCTest
@testable import WhoopStore

final class BackupAuraStateTests: XCTestCase {
    private func fresh(_ name: String) -> UserDefaults {
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    func testRoundTripThroughSettingsJSON() throws {
        let from = fresh("aura.from")
        from.set(Data([1, 2, 3]), forKey: "noop.gear.list")
        from.set(["1|Run": "abc"], forKey: "noop.gear.picks")
        from.set(7, forKey: "noop.biscuit.pokes")
        let encoded = try XCTUnwrap(BackupAuraState.encode(from: from))
        let json = try XCTUnwrap(BackupSettings.encode([BackupAuraState.canonicalKey: encoded]))
        let decoded = try XCTUnwrap(BackupSettings.decode(json)[BackupAuraState.canonicalKey] as? String)

        let to = fresh("aura.to")
        BackupAuraState.apply(decoded, to: to)
        XCTAssertEqual(to.data(forKey: "noop.gear.list"), Data([1, 2, 3]))
        XCTAssertEqual(to.dictionary(forKey: "noop.gear.picks") as? [String: String], ["1|Run": "abc"])
        XCTAssertEqual(to.integer(forKey: "noop.biscuit.pokes"), 7)
    }

    func testPageArrangementsCross() throws {
        let from = fresh("aura.pages")
        from.set("breathe,tile-sleep,day", forKey: "noop.layout.today")
        from.set("breathe,tile-sleep,day,coach", forKey: "noop.layout.today.known")
        from.set(2, forKey: "noop.layout.today.version")
        from.set("coffee,portrait", forKey: "noop.layout.you")
        from.set(["hrv", "rhr"], forKey: "noop.trends.pinnedMarkers")
        let encoded = try XCTUnwrap(BackupAuraState.encode(from: from))

        let to = fresh("aura.pages.to")
        BackupAuraState.apply(encoded, to: to)
        XCTAssertEqual(to.string(forKey: "noop.layout.today"), "breathe,tile-sleep,day")
        XCTAssertEqual(to.string(forKey: "noop.layout.today.known"), "breathe,tile-sleep,day,coach")
        XCTAssertEqual(to.integer(forKey: "noop.layout.today.version"), 2)
        XCTAssertEqual(to.string(forKey: "noop.layout.you"), "coffee,portrait")
        XCTAssertEqual(to.stringArray(forKey: "noop.trends.pinnedMarkers"), ["hrv", "rhr"])
    }

    /// The theme crosses with what Aura gets back, and nothing of this phone's own stays between (24 Dec 2026).
    func testTheThemeCrosses() throws {
        let from = fresh("aura.theme")
        from.set("glow", forKey: "noop.theme")
        from.set("rings-gyro", forKey: "noop.theme.auraHeader")
        let to = fresh("aura.theme.to")
        to.set("dials", forKey: "noop.theme")
        to.set(Data([1]), forKey: "noop.theme.replaced")
        BackupAuraState.apply(try XCTUnwrap(BackupAuraState.encode(from: from)), to: to)
        XCTAssertEqual(to.string(forKey: "noop.theme"), "glow")
        XCTAssertEqual(to.string(forKey: "noop.theme.auraHeader"), "rings-gyro")
        XCTAssertNil(to.object(forKey: "noop.theme.replaced"))
    }

    /// A backup from before the theme had a value leaves none, so the next launch reads it from the restored Today.
    func testAnOldBackupLeavesTheThemeToItsToday() throws {
        let from = fresh("aura.theme.old")
        from.set("rings-dials,day", forKey: "noop.layout.today")
        let to = fresh("aura.theme.old.to")
        to.set("glow", forKey: "noop.theme")
        BackupAuraState.apply("not a backup", to: to)
        XCTAssertEqual(to.string(forKey: "noop.theme"), "glow")
        BackupAuraState.apply(try XCTUnwrap(BackupAuraState.encode(from: from)), to: to)
        XCTAssertNil(to.object(forKey: "noop.theme"))
        XCTAssertEqual(to.string(forKey: "noop.layout.today"), "rings-dials,day")
    }

    /// The journal's items keep their order over a restore (24 Dec 2026).
    func testJournalItemsCrossInOrder() throws {
        let from = fresh("aura.journal")
        from.set("q:Took creatine\nalcohol\nmood", forKey: "noop.journal.items")
        from.set("q:Window open", forKey: "noop.journal.nightCustoms")
        from.set(true, forKey: "noop.journal.ownOrder")
        let encoded = try XCTUnwrap(BackupAuraState.encode(from: from))
        let json = try XCTUnwrap(BackupSettings.encode([BackupAuraState.canonicalKey: encoded]))
        let decoded = try XCTUnwrap(BackupSettings.decode(json)[BackupAuraState.canonicalKey] as? String)

        let to = fresh("aura.journal.to")
        BackupAuraState.apply(decoded, to: to)
        XCTAssertEqual(to.string(forKey: "noop.journal.items"), "q:Took creatine\nalcohol\nmood")
        XCTAssertEqual(to.string(forKey: "noop.journal.nightCustoms"), "q:Window open")
        XCTAssertTrue(to.bool(forKey: "noop.journal.ownOrder"))
    }

    /// Where each strap is worn and how its days were counted cross a restore (22 Dec 2026).
    func testStrapStepsCross() throws {
        let from = fresh("aura.steps")
        from.set(Data(#"{"my-whoop":{"placement":"arm"}}"#.utf8), forKey: "noop.strapSteps.v1")
        let encoded = try XCTUnwrap(BackupAuraState.encode(from: from))

        let to = fresh("aura.steps.to")
        BackupAuraState.apply(encoded, to: to)
        XCTAssertEqual(to.data(forKey: "noop.strapSteps.v1"), from.data(forKey: "noop.strapSteps.v1"))
    }

    /// Notes pinned to exercises cross a restore (30 Nov 2026).
    func testExerciseNotesCross() throws {
        let from = fresh("aura.exerciseNotes")
        from.set(["push up": "Hands under shoulders", "bench press": "Seat on 4"], forKey: "lift.exerciseNotes")
        let encoded = try XCTUnwrap(BackupAuraState.encode(from: from))
        let json = try XCTUnwrap(BackupSettings.encode([BackupAuraState.canonicalKey: encoded]))
        let decoded = try XCTUnwrap(BackupSettings.decode(json)[BackupAuraState.canonicalKey] as? String)

        let to = fresh("aura.exerciseNotes.to")
        BackupAuraState.apply(decoded, to: to)
        XCTAssertEqual(to.dictionary(forKey: "lift.exerciseNotes") as? [String: String],
                       ["push up": "Hands under shoulders", "bench press": "Seat on 4"])
    }

    /// Experiments (their plans as JSON data) and the Nutrition page cross a restore (9 Nov 2026).
    func testExperimentsAndNutritionCross() throws {
        let from = fresh("aura.experiments")
        let plans = Data(#"[{"plan":{"id":"exp-1"}}]"#.utf8)
        from.set(plans, forKey: "noop.experiments.v1")
        from.set(true, forKey: "noop.nutrition.dots.percent")
        from.set("hero-ring,goals", forKey: "noop.layout.nutrition")
        let encoded = try XCTUnwrap(BackupAuraState.encode(from: from))

        let to = fresh("aura.experiments.to")
        BackupAuraState.apply(encoded, to: to)
        XCTAssertEqual(to.data(forKey: "noop.experiments.v1"), plans)
        XCTAssertTrue(to.bool(forKey: "noop.nutrition.dots.percent"))
        XCTAssertEqual(to.string(forKey: "noop.layout.nutrition"), "hero-ring,goals")
    }

    func testKeysOutsideTheListNeverCross() throws {
        let from = fresh("aura.outside")
        from.set("secret", forKey: "ai.apiKey")
        XCTAssertNil(BackupAuraState.encode(from: from))
        let plist = try PropertyListSerialization.data(fromPropertyList: ["ai.apiKey": "secret"], format: .binary, options: 0)
        let to = fresh("aura.outside.to")
        BackupAuraState.apply(plist.base64EncodedString(), to: to)
        XCTAssertNil(to.string(forKey: "ai.apiKey"))
    }

    func testGarbageChangesNothing() {
        let to = fresh("aura.garbage")
        to.set(3, forKey: "noop.biscuit.pokes")
        BackupAuraState.apply("not base64 !!", to: to)
        XCTAssertEqual(to.integer(forKey: "noop.biscuit.pokes"), 3)
    }

    func testOwnWaterBaseRidesTheBackup() {
        let from = UserDefaults(suiteName: "water-from-\(UUID().uuidString)")!
        let to = UserDefaults(suiteName: "water-to-\(UUID().uuidString)")!
        from.set(3000, forKey: "water.ownBaseML")
        BackupAuraState.apply(BackupAuraState.encode(from: from)!, to: to)
        XCTAssertEqual(to.integer(forKey: "water.ownBaseML"), 3000)
    }
    /// Food tracking turned off crosses a restore as off; a phone that never touched it carries nothing.
    func testFoodTrackingOffRidesTheBackup() throws {
        let from = fresh("aura.food")
        from.set(false, forKey: "noop.foodTracking")
        let to = fresh("aura.food.to")
        BackupAuraState.apply(try XCTUnwrap(BackupAuraState.encode(from: from)), to: to)
        XCTAssertEqual(to.object(forKey: "noop.foodTracking") as? Bool, false)
        XCTAssertNil(BackupAuraState.encode(from: fresh("aura.food.untouched")))
    }

    /// Water tracking turned off crosses a restore as off.
    func testWaterTrackingOffRidesTheBackup() throws {
        let from = fresh("aura.water")
        from.set(false, forKey: "noop.waterTracking")
        let to = fresh("aura.water.to")
        BackupAuraState.apply(try XCTUnwrap(BackupAuraState.encode(from: from)), to: to)
        XCTAssertEqual(to.object(forKey: "noop.waterTracking") as? Bool, false)
    }

    /// Activity detection turned off crosses a restore as off.
    func testTodaysCardsTurnedOffRideTheBackup() throws {
        let from = UserDefaults(suiteName: UUID().uuidString)!, to = UserDefaults(suiteName: UUID().uuidString)!
        from.set(["alarm", "water"], forKey: "noop.today.cards.off")
        BackupAuraState.apply(try XCTUnwrap(BackupAuraState.encode(from: from)), to: to)
        XCTAssertEqual(to.stringArray(forKey: "noop.today.cards.off"), ["alarm", "water"])
    }

    func testActivityDetectionOffRidesTheBackup() throws {
        let from = fresh("aura.detect")
        from.set(false, forKey: "fitness.autoLogActivities")
        let to = fresh("aura.detect.to")
        BackupAuraState.apply(try XCTUnwrap(BackupAuraState.encode(from: from)), to: to)
        XCTAssertEqual(to.object(forKey: "fitness.autoLogActivities") as? Bool, false)
    }

    /// Medals and trophies turned off cross a restore as off.
    func testMedalsOffRideTheBackup() throws {
        let from = fresh("aura.medals")
        from.set(false, forKey: "fitness.showMedals")
        let to = fresh("aura.medals.to")
        BackupAuraState.apply(try XCTUnwrap(BackupAuraState.encode(from: from)), to: to)
        XCTAssertEqual(to.object(forKey: "fitness.showMedals") as? Bool, false)
    }

    /// The session buzzes turned off cross a restore as off.
    func testSessionBuzzesOffRideTheBackup() throws {
        let from = fresh("aura.buzzes"), to = fresh("aura.buzzes.to")
        for key in ["haptics.workout", "haptics.breathing", "haptics.intervals"] { from.set(false, forKey: key) }
        BackupAuraState.apply(try XCTUnwrap(BackupAuraState.encode(from: from)), to: to)
        for key in ["haptics.workout", "haptics.breathing", "haptics.intervals"] {
            XCTAssertEqual(to.object(forKey: key) as? Bool, false, "\(key) comes back on after a restore")
        }
    }

    /// Cycle tracking and its setup cross a restore.
    func testCycleTrackingRidesTheBackup() throws {
        let from = fresh("aura.cycle")
        from.set(true, forKey: "noopCycleAwareness")
        from.set("hormonal", forKey: "noop.cycle.mode")
        from.set(31, forKey: "noop.cycle.length")
        from.set(6, forKey: "noop.cycle.periodLength")
        from.set(true, forKey: "noop.cycle.health")
        from.set(true, forKey: "noop.intake.health")
        let to = fresh("aura.cycle.to")
        BackupAuraState.apply(try XCTUnwrap(BackupAuraState.encode(from: from)), to: to)
        XCTAssertTrue(to.bool(forKey: "noopCycleAwareness"))
        XCTAssertEqual(to.string(forKey: "noop.cycle.mode"), "hormonal")
        XCTAssertEqual(to.integer(forKey: "noop.cycle.length"), 31)
        XCTAssertEqual(to.integer(forKey: "noop.cycle.periodLength"), 6)
        XCTAssertTrue(to.bool(forKey: "noop.cycle.health"))
        XCTAssertTrue(to.bool(forKey: "noop.intake.health"))
    }

    /// The alarm crosses switched off: its times come back, its on switch does not, extras land disabled.
    func testAlarmRidesTheBackupSwitchedOff() throws {
        let from = fresh("aura.alarm")
        from.set(true, forKey: "behavior.smartAlarmEnabled")
        from.set(390, forKey: "behavior.smartAlarmMinutes")
        from.set(try JSONSerialization.data(withJSONObject: [["minutes": 480, "weekdays": [1], "enabled": true]]), forKey: "alarm.extraSchedules")
        let to = fresh("aura.alarm.to")
        BackupAuraState.apply(try XCTUnwrap(BackupAuraState.encode(from: from)), to: to)
        XCTAssertFalse(to.bool(forKey: "behavior.smartAlarmEnabled"))
        XCTAssertEqual(to.integer(forKey: "behavior.smartAlarmMinutes"), 390)
        let extras = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(to.data(forKey: "alarm.extraSchedules"))) as? [[String: Any]])
        XCTAssertEqual(extras.first?["enabled"] as? Bool, false)
        XCTAssertEqual(extras.first?["minutes"] as? Int, 480)
    }

    /// A phone with its own alarm switched on keeps its times.
    func testAnArmedPhoneKeepsItsAlarm() throws {
        let from = fresh("aura.alarm2")
        from.set(390, forKey: "behavior.smartAlarmMinutes")
        let to = fresh("aura.alarm2.to")
        to.set(true, forKey: "behavior.smartAlarmEnabled")
        to.set(420, forKey: "behavior.smartAlarmMinutes")
        BackupAuraState.apply(try XCTUnwrap(BackupAuraState.encode(from: from)), to: to)
        XCTAssertEqual(to.integer(forKey: "behavior.smartAlarmMinutes"), 420)
    }

    /// The strap's Shortcuts and the awake screen cross a restore (24 Dec 2026).
    func testStrapOptionsCross() throws {
        let from = fresh("aura.strap")
        from.set("Focus & music", forKey: "behavior.wristOffShortcut")
        from.set("Back on", forKey: "behavior.wristOnShortcut")
        from.set(true, forKey: "syncKeepScreenOn")
        let encoded = try XCTUnwrap(BackupAuraState.encode(from: from))

        let to = fresh("aura.strap.to")
        BackupAuraState.apply(encoded, to: to)
        XCTAssertEqual(to.string(forKey: "behavior.wristOffShortcut"), "Focus & music")
        XCTAssertEqual(to.string(forKey: "behavior.wristOnShortcut"), "Back on")
        XCTAssertTrue(to.bool(forKey: "syncKeepScreenOn"))
    }

    /// The chart looks cross a restore (24 Dec 2026).
    func testChartLooksCross() throws {
        let from = fresh("aura.looks")
        from.set("bar", forKey: "trend.chart.style")
        from.set("ribbon", forKey: "noop.sleep.chart")
        from.set("deviation", forKey: "units.skinTempDisplay")
        let encoded = try XCTUnwrap(BackupAuraState.encode(from: from))

        let to = fresh("aura.looks.to")
        BackupAuraState.apply(encoded, to: to)
        XCTAssertEqual(to.string(forKey: "trend.chart.style"), "bar")
        XCTAssertEqual(to.string(forKey: "noop.sleep.chart"), "ribbon")
        XCTAssertEqual(to.string(forKey: "units.skinTempDisplay"), "deviation")
    }

    /// The scale's body scan crosses a restore (24 Dec 2026).
    func testScaleScanCrosses() throws {
        let from = fresh("aura.scan")
        from.set(Data(#"{"day":"2026-12-20"}"#.utf8), forKey: "noop.scale.scan")
        let encoded = try XCTUnwrap(BackupAuraState.encode(from: from))

        let to = fresh("aura.scan.to")
        BackupAuraState.apply(encoded, to: to)
        XCTAssertEqual(to.data(forKey: "noop.scale.scan"), Data(#"{"day":"2026-12-20"}"#.utf8))
    }

    /// The session offer's switch crosses a restore (24 Dec 2026).
    func testSessionOfferCrosses() throws {
        let from = fresh("aura.offer")
        from.set(true, forKey: "notices.sessionOffer")
        let encoded = try XCTUnwrap(BackupAuraState.encode(from: from))

        let to = fresh("aura.offer.to")
        BackupAuraState.apply(encoded, to: to)
        XCTAssertTrue(to.bool(forKey: "notices.sessionOffer"))
    }

    /// The routine rotation crosses a restore, and a backup made before it leaves the phone's own (24 Dec 2026).
    func testRoutineRotationCrosses() throws {
        let from = fresh("aura.rotation")
        from.set("push|pull|legs", forKey: "fitness.rotation")
        let to = fresh("aura.rotation.to")
        BackupAuraState.apply(try XCTUnwrap(BackupAuraState.encode(from: from)), to: to)
        XCTAssertEqual(to.string(forKey: "fitness.rotation"), "push|pull|legs")

        let older = fresh("aura.rotation.older")
        older.set("mono", forKey: "noop.appIcon")
        BackupAuraState.apply(try XCTUnwrap(BackupAuraState.encode(from: older)), to: to)
        XCTAssertEqual(to.string(forKey: "fitness.rotation"), "push|pull|legs")
    }
}
