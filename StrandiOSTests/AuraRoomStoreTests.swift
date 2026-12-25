import StrandFitness
import WhoopStore
import XCTest
@testable import NOOP_Staging

@MainActor
final class AuraRoomStoreTests: XCTestCase {
    private func withDefaults(_ test: (UserDefaults) throws -> Void) throws {
        let suite = "AuraRoomStoreTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try test(defaults)
    }

    func testOpeningAndClaimingPersistSeparately() throws {
        try withDefaults { defaults in
            let room = AuraRoomStore(defaults: defaults)
            room.grantWeeklyChest(id: "focus-1")
            let chest = try XCTUnwrap(room.pending.first)
            let choices = room.options(for: chest)
            XCTAssertEqual(Set(choices).count, 2)
            let choice = try XCTUnwrap(choices.first)
            XCTAssertFalse(room.claim(chest, choice: choice, equip: true))
            room.open(chest.id)

            let restored = AuraRoomStore(defaults: defaults)
            restored.grantWeeklyChest(id: chest.id)
            XCTAssertEqual(restored.pending.map(\.opened), [true])
            XCTAssertEqual(restored.options(for: chest), choices)
            XCTAssertFalse(restored.claim(chest, choice: "unknown", equip: true))
            XCTAssertTrue(restored.claim(chest, choice: choice, equip: false))
            XCTAssertFalse(restored.claim(chest, choice: try XCTUnwrap(choices.last), equip: true))
            XCTAssertEqual(restored.equipped, "")
            restored.equip(choice)

            let reopened = AuraRoomStore(defaults: defaults)
            reopened.grantWeeklyChest(id: chest.id)
            XCTAssertTrue(reopened.pending.isEmpty)
            XCTAssertEqual(reopened.equipped, choice)
            reopened.equip("unknown")
            XCTAssertEqual(reopened.equipped, choice)
            reopened.equip("")
            XCTAssertEqual(reopened.equipped, "")
            XCTAssertEqual(reopened.owned, ["", choice])
        }
    }

    func testFirstChoiceIsUnique() throws {
        try withDefaults { defaults in
            let room = AuraRoomStore(defaults: defaults)
            room.grantFirstBackground(privateSource: true)
            room.grantFirstBackground(privateSource: false)
            XCTAssertEqual(room.pending.count, 1)
            let gift = try XCTUnwrap(room.pending.first)
            XCTAssertEqual(Set(room.options(for: gift)), Set(AuraRoomStore.scenes))
        }
    }

    func testReservedChoicesReconcileWithoutDoubleGrant() throws {
        try withDefaults { defaults in
            let room = AuraRoomStore(defaults: defaults)
            room.grantWeeklyChest(id: "focus-1")
            room.grantWeeklyChest(id: "focus-4")
            let first = try XCTUnwrap(room.pending.first)
            let second = try XCTUnwrap(room.pending.last)
            XCTAssertTrue(Set(room.options(for: first)).isDisjoint(with: room.options(for: second)))
            let shared = try XCTUnwrap(room.options(for: first).first)
            room.grantFirstBackground(privateSource: false)
            let gift = try XCTUnwrap(room.pending.first { $0.kind == .first })
            room.open(gift.id)
            XCTAssertTrue(room.claim(gift, choice: shared, equip: true))
            room.open(first.id)
            XCTAssertFalse(room.claim(first, choice: shared, equip: true))
            XCTAssertFalse(room.options(for: first).contains(shared))
            XCTAssertEqual(Set(room.options(for: first)).count, 2)
        }
    }

    func testBackupNeverRevivesClaimAndKeepsBothOfflineChoices() throws {
        try withDefaults { phone in
            try withDefaults { backup in
                let a = AuraRoomStore(defaults: phone)
                let b = AuraRoomStore(defaults: backup)
                a.grantWeeklyChest(id: "focus-1")
                b.grantWeeklyChest(id: "focus-1")
                let chest = try XCTUnwrap(a.pending.first)
                let phoneChoice = try XCTUnwrap(a.options(for: chest).first)
                let otherChoice = try XCTUnwrap(b.options(for: chest).last)
                let key = AuraRoomStore.key
                let unopened = try XCTUnwrap(phone.data(forKey: key))
                a.open(chest.id)
                b.open(chest.id)
                XCTAssertTrue(a.claim(chest, choice: phoneChoice, equip: true))
                XCTAssertTrue(b.claim(chest, choice: otherChoice, equip: true))
                b.grantSeasonalGift(id: "season-2027-1")
                let fromBackup = try XCTUnwrap(backup.data(forKey: key))
                for data in [fromBackup, unopened, fromBackup] {
                    let result = try XCTUnwrap(AuraRoomStore.merged(phone: phone.data(forKey: key), backup: data))
                    phone.set(result, forKey: key)
                }
                let joined = AuraRoomStore(defaults: phone)
                XCTAssertEqual(joined.pending.map(\.id), ["season-2027-1"])
                XCTAssertEqual(Set(joined.owned), ["", phoneChoice, otherChoice])
                XCTAssertEqual(joined.equipped, phoneChoice)
                XCTAssertNil(AuraRoomStore.merged(phone: fromBackup, backup: Data()))
            }
        }
    }

    /// Wins all eight backgrounds, one weekly chest each.
    private func winAllBackgrounds(_ room: AuraRoomStore) throws {
        for i in AuraRoomStore.scenes.indices {
            room.grantWeeklyChest(id: "early-\(i)")
            let gift = try XCTUnwrap(room.pending.first)
            let choice = try XCTUnwrap(room.open(gift.id).first)
            XCTAssertFalse(room.owned.contains(choice))
            XCTAssertTrue(room.claim(gift, choice: choice, equip: true))
        }
        XCTAssertEqual(Set(room.owned), Set(AuraRoomStore.scenes + [""]))
    }

    private func makeRewards(_ defaults: UserDefaults) -> AuraRewards {
        AuraRewards(goals: NoopGoalsStore(defaults: defaults, replaced: { false }), room: AuraRoomStore(defaults: defaults))
    }

    func testSeasonGiftIsItsPaintingOnceAndAChoiceTheNextYear() throws {
        try withDefaults { defaults in
            let room = AuraRoomStore(defaults: defaults)
            room.grantSeasonalGift(id: "season-2026-5")
            XCTAssertTrue(room.pending.isEmpty)
            for (i, scene) in AuraRoomStore.seasonScenes.enumerated() {
                room.grantSeasonalGift(id: "season-2027-\(i + 1)")
                let gift = try XCTUnwrap(room.pending.first)
                XCTAssertEqual(room.open(gift.id), [scene])
                XCTAssertTrue(room.claim(gift, choice: scene, equip: true))
                XCTAssertEqual(room.equipped, scene)
                room.grantSeasonalGift(id: gift.id)
                XCTAssertTrue(room.pending.isEmpty)
            }
            room.grantSeasonalGift(id: "season-2028-1")
            let again = try XCTUnwrap(room.pending.first)
            let choices = room.open(again.id)
            XCTAssertEqual(choices.count, 2)
            XCTAssertTrue(choices.allSatisfy(AuraRoomStore.scenes.contains))
        }
    }

    func testOldEditionsAndSeasonsReadAsTheirPainting() throws {
        try withDefaults { defaults in
            defaults.set(Data("""
            {"owned":["edition-focus-36-frost","edition-first-reef","season-2027-4","court"],
             "scene":"edition-focus-36-frost","displayed":"sport-surfing.3",
             "gifts":[{"id":"focus-36","kind":"weekly","options":[],"opened":true,"claimed":"edition-focus-36-frost"},
                      {"id":"focus-40","kind":"weekly","options":["edition-focus-40-reef","edition-focus-40-frost"],"opened":true},
                      {"id":"season-2027-4","kind":"season","options":["season-2027-4"],"opened":true,"claimed":"season-2027-4"},
                      {"id":"season-2028-1","kind":"season","options":["season-2028-1"],"opened":true}]}
            """.utf8), forKey: AuraRoomStore.key)
            let room = AuraRoomStore(defaults: defaults)
            XCTAssertEqual(room.equipped, "", "the Trophy Room's painting comes to Today only when it is chosen again")
            XCTAssertEqual(room.owned, ["", "autumn", "court", "frost", "reef"])
            XCTAssertEqual(room.claimedLooks, [])
            XCTAssertEqual(room.pending.map(\.id), ["focus-40", "season-2028-1"])

            // Opened by the old build and not yet chosen: two real backgrounds now, none of them owned.
            let weekly = try XCTUnwrap(room.pending.first)
            let choices = room.options(for: weekly)
            XCTAssertEqual(choices.count, 2)
            XCTAssertTrue(choices.allSatisfy { AuraRoomStore.scenes.contains($0) && !room.owned.contains($0) })
            XCTAssertTrue(room.claim(weekly, choice: choices[0], equip: false))

            let season = try XCTUnwrap(room.pending.first)
            XCTAssertEqual(room.options(for: season), ["winter"])
            XCTAssertTrue(room.claim(season, choice: "winter", equip: false))
            room.equip("reef")
            XCTAssertEqual(AuraRoomStore(defaults: defaults).equipped, "reef")
        }
    }

    func testAllBackgroundsOwnedOffersTwoOtherLooksAndPaysOnce() throws {
        try withDefaults { defaults in
            let rewards = makeRewards(defaults)
            try winAllBackgrounds(rewards.room)
            rewards.room.grantWeeklyChest(id: "focus-48")
            XCTAssertEqual(rewards.waiting.map(\.id), ["focus-48"])
            XCTAssertEqual(rewards.waitingCount, 1)
            let gift = try XCTUnwrap(rewards.room.pending.first)
            guard case let .choice(choices)? = rewards.open(gift.id) else { return XCTFail("no choice") }
            let catalog = Set(NoopGoalsStore.chestCatalog.map(\.id))
            XCTAssertEqual(Set(choices).count, 2)
            XCTAssertTrue(choices.allSatisfy(catalog.contains))
            XCTAssertFalse(catalog.contains { $0.hasPrefix("orb-") })
            XCTAssertEqual(rewards.options(for: gift), choices, "the choice is kept")

            // One of them won from a chest meanwhile: another takes its place.
            rewards.goals.grant([choices[0]])
            let left = rewards.options(for: gift)
            XCTAssertEqual(left.count, 2)
            XCTAssertFalse(left.contains(choices[0]))
            XCTAssertTrue(left.contains(choices[1]))
            XCTAssertFalse(rewards.claim(gift, choice: choices[0], equip: false))

            XCTAssertTrue(rewards.claim(gift, choice: choices[1], equip: false))
            XCTAssertFalse(rewards.claim(gift, choice: left.first { $0 != choices[1] } ?? "", equip: false))
            XCTAssertNil(rewards.open(gift.id))
            XCTAssertEqual(rewards.goals.owned, choices)
            XCTAssertFalse(rewards.room.owned.contains(choices[1]))
            XCTAssertEqual(rewards.waitingCount, 0)
        }
    }

    func testClaimedLookIsNeverPaidAgainAfterAMerge() throws {
        try withDefaults { phone in
            try withDefaults { backup in
                let a = makeRewards(phone), b = makeRewards(backup)
                for r in [a, b] {
                    try winAllBackgrounds(r.room)
                    r.room.grantWeeklyChest(id: "focus-48")
                    r.goals.award(id: "tr-test", tier: .rare, reason: "test")
                }
                // The backup opened both; the phone still has both waiting.
                let gift = try XCTUnwrap(b.room.pending.first)
                guard case let .choice(choices)? = b.open(gift.id) else { return XCTFail("no choice") }
                XCTAssertTrue(b.claim(gift, choice: choices[0], equip: false))
                let paid = b.open("tr-test")
                XCTAssertEqual(b.open("tr-test"), paid)

                let room = try XCTUnwrap(AuraRoomStore.merged(phone: phone.data(forKey: AuraRoomStore.key),
                                                              backup: try XCTUnwrap(backup.data(forKey: AuraRoomStore.key))))
                let goals = try XCTUnwrap(NoopGoalsStore.merged(phone: phone.data(forKey: NoopGoalsStore.storageKey),
                                                                backup: try XCTUnwrap(backup.data(forKey: NoopGoalsStore.storageKey))))
                phone.set(room, forKey: AuraRoomStore.key)
                phone.set(goals, forKey: NoopGoalsStore.storageKey)
                let joined = makeRewards(phone)
                XCTAssertEqual(joined.waitingCount, 0)
                XCTAssertEqual(joined.open("tr-test"), paid)
                XCTAssertNil(joined.open("focus-48"))
                joined.room.grantWeeklyChest(id: "focus-48")
                joined.goals.award(id: "tr-test", tier: .rare, reason: "test")
                XCTAssertEqual(joined.waitingCount, 0)
                XCTAssertEqual(Set(joined.goals.owned), Set(b.goals.owned))
                XCTAssertEqual(joined.goals.freezeBank, b.goals.freezeBank)
                // What `settleFocus` grants again if the app stopped between the two saves.
                XCTAssertEqual(joined.room.claimedLooks, [choices[0]])
            }
        }
    }

    func testFreezeBankHoldsTwoAndEverythingOwnedStillOpens() throws {
        try withDefaults { defaults in
            let rewards = makeRewards(defaults)
            rewards.goals.grant(NoopGoalsStore.chestCatalog.map(\.id))
            // With every look owned a legendary chest rolls two freezes each time; the bank takes two in all.
            for i in 0..<3 { rewards.goals.award(id: "tr-\(i)", tier: .legendary, reason: "test") }
            for i in 0..<3 { rewards.open("tr-\(i)") }
            XCTAssertEqual(rewards.goals.freezeBank.count, ChestRoll.freezeCap)
            XCTAssertEqual(rewards.goals.freezesHeld, ChestRoll.freezeCap)
            XCTAssertEqual(rewards.open("tr-2"), .reward(.nothingLeft))
            XCTAssertEqual(rewards.waitingCount, 0)
            XCTAssertNotEqual(rewards.tally.have, rewards.tally.of, "the backgrounds are still to win")

            try winAllBackgrounds(rewards.room)
            XCTAssertEqual(rewards.tally.have, rewards.tally.of)
            rewards.room.grantWeeklyChest(id: "focus-48")
            XCTAssertEqual(rewards.open("focus-48"), .reward(.nothingLeft))
            XCTAssertEqual(rewards.waitingCount, 0)
            let again = AuraRoomStore(defaults: defaults)
            again.grantWeeklyChest(id: "focus-48")
            XCTAssertTrue(again.pending.isEmpty, "it stays counted as opened")
        }
    }

    /// The freezes spent are known before the first wear reading of a launch: the bank has room, so the chest pays.
    func testSpentFreezesAreRememberedAcrossLaunches() throws {
        try withDefaults { defaults in
            let before = makeRewards(defaults)
            before.goals.grant(NoopGoalsStore.chestCatalog.map(\.id))
            before.goals.award(id: "tr-0", tier: .legendary, reason: "test")
            XCTAssertEqual(before.open("tr-0"), .reward(.freeze(2)))
            before.goals.noteFreezesSpent(2)
            before.goals.award(id: "tr-1", tier: .legendary, reason: "test")

            let after = makeRewards(defaults)
            XCTAssertEqual(after.goals.freezesHeld, 0)
            XCTAssertEqual(after.open("tr-1"), .reward(.freeze(2)))
        }
    }

    func testHiddenWearStreakGivesNoFreeze() throws {
        try withDefaults { defaults in
            let rewards = makeRewards(defaults)
            rewards.goals.grant(NoopGoalsStore.chestCatalog.map(\.id))
            rewards.goals.setWearStreak(false)
            rewards.goals.award(id: "tr-0", tier: .legendary, reason: "test")
            XCTAssertEqual(rewards.open("tr-0"), .reward(.nothingLeft))
            XCTAssertTrue(rewards.goals.freezeBank.isEmpty)
        }
    }

    func testMergeKeepsTwoFreezesFromOneDayAndShowsNoMoreThanTwo() throws {
        func record(_ days: [Double]) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["goals": [], "restPerWeek": 2, "pauses": [], "goalsOn": true, "freezeBank": days] as [String: Any])
        }
        try withDefaults { defaults in
            let merged = try XCTUnwrap(NoopGoalsStore.merged(phone: record([86_400, 86_400]), backup: record([86_400, 172_800])))
            defaults.set(merged, forKey: NoopGoalsStore.storageKey)
            let store = NoopGoalsStore(defaults: defaults, replaced: { false })
            XCTAssertEqual(store.freezeBank.map(\.timeIntervalSinceReferenceDate), [86_400, 86_400, 172_800])
            XCTAssertEqual(store.freezesHeld, 2)
        }
    }

    // MARK: Premium looks

    private let now = Date(timeIntervalSince1970: 1_780_000_000)
    private func day(_ n: Int) -> Date { now.addingTimeInterval(Double(n) * 86_400) }

    private func evidence(_ days: some Sequence<Int>) -> LookChallenge.Evidence {
        LookChallenge.Evidence(sessions: days.map {
            LookChallenge.Session(PeriodGoal.Session(start: day($0).addingTimeInterval(3_600), durationS: 1_800, distanceM: 0, climbM: 0, sport: "running"),
                                  confirmed: true)
        })
    }

    /// `look` picked today and won by running every day for `weeks` weeks.
    private func won(_ id: String, weeks: Int = 20) throws -> LookChallenge.State {
        let look = try XCTUnwrap(AuraPremium.named(id)), found = evidence(0..<(weeks * 7))
        let picked = LookChallenge.pick(look, path: .active, in: .init(), evidence: .init(), now: now, calendar: NoopGoalsStore.cal)
        let state = LookChallenge.reading(picked, evidence: found, now: day(weeks * 7)).state
        XCTAssertNotNil(state.wins[id])
        return state
    }

    func testAPremiumWinWaitsThenIsOwnedAndWorn() throws {
        try withDefaults { defaults in
            let rewards = makeRewards(defaults)
            rewards.room.savePremium(try won("dunes"))
            XCTAssertEqual(rewards.waiting.map(\.id), ["premium-dunes"])
            XCTAssertEqual(rewards.waitingCount, 1)
            XCTAssertFalse(rewards.owned.contains("dunes"))
            rewards.room.equip("dunes")
            XCTAssertEqual(rewards.room.equipped, "", "a look that still waits cannot be put on")
            XCTAssertEqual(rewards.open("premium-dunes"), .reward(.item("dunes")))
            XCTAssertNil(rewards.open("premium-dunes"))
            XCTAssertTrue(rewards.waiting.isEmpty)
            rewards.room.equip("dunes")
            let again = AuraRoomStore(defaults: defaults)
            XCTAssertEqual(again.equipped, "dunes")
            XCTAssertTrue(again.owned.contains("dunes"))
        }
    }

    func testAWeaveIsWornOnceOwnedAndCanBeTakenOff() throws {
        try withDefaults { defaults in
            let room = AuraRoomStore(defaults: defaults)
            room.wear(strap: "strap-tide")
            XCTAssertEqual(room.strap, "")
            room.savePremium(try won("strap-tide"))
            XCTAssertTrue(room.openPremium("strap-tide"))
            room.wear(strap: "strap-tide")
            XCTAssertEqual(AuraRoomStore(defaults: defaults).strap, "strap-tide")
            room.equip("strap-tide")
            XCTAssertEqual(room.equipped, "", "a weave is no background")
            room.wear(strap: "")
            XCTAssertEqual(AuraRoomStore(defaults: defaults).strap, "")
        }
    }

    /// A record saved before premium looks reads as it was, and no chest or gift ever offers one.
    func testChestsNeverOfferPremiumLooks() throws {
        try withDefaults { defaults in
            defaults.set(Data(#"{"owned":["court"],"scene":"","today":"court","gifts":[]}"#.utf8), forKey: AuraRoomStore.key)
            let room = AuraRoomStore(defaults: defaults)
            XCTAssertEqual(room.equipped, "court")
            XCTAssertTrue(room.premiumWaiting.isEmpty)
            let premium = Set(AuraPremium.catalog.map(\.id))
            XCTAssertTrue(premium.isDisjoint(with: AuraRoomStore.scenes + AuraRoomStore.seasonScenes + NoopGoalsStore.chestCatalog.map(\.id)))
            for n in 0..<12 {
                room.grantWeeklyChest(id: "focus-\(n)")
                XCTAssertTrue(premium.isDisjoint(with: room.options(for: try XCTUnwrap(room.pending.last))))
            }
        }
    }

    func testMergeKeepsThePremiumWinsOfBothPhones() throws {
        func record(_ id: String) throws -> Data {
            try XCTUnwrap(withResult { defaults in
                let room = AuraRoomStore(defaults: defaults)
                room.savePremium(try won(id))
                XCTAssertTrue(room.openPremium(id))
                return defaults.data(forKey: AuraRoomStore.key)
            })
        }
        let a = try record("dunes"), b = try record("straight")
        for (phone, backup) in [(a, b), (b, a)] {
            try withDefaults { defaults in
                defaults.set(try XCTUnwrap(AuraRoomStore.merged(phone: phone, backup: backup)), forKey: AuraRoomStore.key)
                let room = AuraRoomStore(defaults: defaults)
                XCTAssertTrue(Set(["dunes", "straight"]).isSubset(of: room.owned))
                XCTAssertTrue(room.premiumWaiting.isEmpty)
            }
        }
    }

    private func withResult<T>(_ make: (UserDefaults) throws -> T) throws -> T {
        var made: T?
        try withDefaults { made = try make($0) }
        return try XCTUnwrap(made)
    }

    func testPrivateAndUnconfirmedWorkoutsNeverCount() {
        func row(_ sport: String, _ source: String) -> WorkoutRow {
            let start = Int(day(-2).timeIntervalSince1970)
            return WorkoutRow(startTs: start, endTs: start + 1_800, sport: sport, source: source, durationS: 1_800, energyKcal: nil, avgHr: nil,
                              maxHr: nil, strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil, kcalTyped: nil, avgHrTyped: nil)
        }
        func sessions(_ rows: [WorkoutRow]) -> [LookChallenge.Session] {
            AuraPremium.evidence(workouts: rows, sleeps: [], days: [], zones: [], from: day(-60), now: now).sessions
        }
        XCTAssertEqual(sessions([row("Running", "manual")]).map(\.confirmed), [true])
        XCTAssertEqual(sessions([row("Sexual activity", "manual"), row("Meditation", "manual")]), [])
        XCTAssertEqual(sessions([row("Walking", "manual")]).map(\.gentle), [true])
    }

    /// A look put aside for months still counts the days it was given.
    func testALookPutAsideKeepsItsDays() throws {
        let look = try XCTUnwrap(AuraPremium.named("dunes"))
        let state = LookChallenge.pick(look, path: .active, in: .init(), evidence: .init(), now: now, calendar: NoopGoalsStore.cal)
        let later = day(200)
        XCTAssertLessThanOrEqual(AuraPremium.start(state, now: later), now)
        XCTAssertEqual(LookChallenge.reading(state, evidence: evidence(0..<2), now: later).looks.first?.counted, 2)
    }
}
