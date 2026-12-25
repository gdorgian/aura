#if os(iOS)
import ImageIO
import StrandFitness
import XCTest
@testable import NOOP_Staging

final class NoopYouLooksTests: XCTestCase {
    // MARK: A background on Today

    func testLandFollowsTheSunAndTheWeather() {
        let noon = NoopLandLight(sunAltitude: 40, condition: .clear, overcast: 0)
        XCTAssertEqual(noon.layers().map(\.name), ["day"])
        let midnight = NoopLandLight(sunAltitude: -40, condition: .rain, overcast: 1)
        XCTAssertEqual(midnight.layers().map(\.name), ["night"])
        for wet in [DaySky.Condition.rain, .snow, .fog] {
            XCTAssertEqual(NoopLandLight(sunAltitude: 40, condition: wet, overcast: 0).layers().map(\.name), ["rain"])
        }
        XCTAssertEqual(NoopLandLight(sunAltitude: -2, condition: .drizzle, overcast: 0).layers().map(\.name), ["day", "rain", "night"])
    }

    /// The land is made again in twelfths, not at every reading of the sun.
    func testLandLightMovesInSteps() {
        XCTAssertEqual(NoopLandLight(sunAltitude: -1, condition: .clear, overcast: 0), NoopLandLight(sunAltitude: -1.1, condition: .clear, overcast: 0))
    }

    @MainActor func testEveryBackgroundHasItsPictures() {
        for scene in AuraRoomStore.scenes + AuraRoomStore.seasonScenes {
            XCTAssertNotNil(AuraMedalArt.tile(scene), scene)
            XCTAssertNotNil(AuraMedalArt.scene(scene, pixels: 300), scene)
            for time in ["day", "night", "rain"] {
                XCTAssertEqual(AuraMedalArt.land(scene, time, pixels: 300)?.height, 200, "\(scene) \(time)")
            }
        }
    }

    @MainActor func testEveryPremiumBackgroundHasItsPictures() {
        for scene in AuraPremium.scenes {
            XCTAssertNotNil(AuraMedalArt.tile(scene), scene)
            XCTAssertNotNil(AuraMedalArt.scene(scene, pixels: 300), scene)
            for time in ["day", "evening", "night", "rain"] {
                XCTAssertEqual(AuraMedalArt.land(scene, time, pixels: 300)?.height, 200, "\(scene) \(time)")
            }
        }
    }

    /// The evening picture comes with the low sun, and the night waits until the sun is down.
    func testEveningStandsBetweenDayAndNight() {
        XCTAssertEqual(NoopLandLight(sunAltitude: 1, condition: .clear, overcast: 0).layers(evening: true).map(\.name), ["day", "evening"])
        XCTAssertEqual(NoopLandLight(sunAltitude: -40, condition: .clear, overcast: 0).layers(evening: true).map(\.name), ["night"])
        XCTAssertEqual(NoopLandLight(sunAltitude: 40, condition: .clear, overcast: 0).layers(evening: true).map(\.name), ["day"])
    }

    // MARK: The chest's lid

    private func run(_ lid: inout NoopChestLid, _ seconds: Double) {
        for _ in 0..<Int(seconds * 60) { lid.advance(1.0 / 60) }
    }

    func testLidFallsShutWhenLetGoEarly() {
        var lid = NoopChestLid()
        lid.lift(80)
        run(&lid, 0.5)
        XCTAssertGreaterThan(lid.angle, 0.3)
        XCTAssertFalse(lid.passed)
        lid.letGo()
        run(&lid, 1.5)
        XCTAssertEqual(lid.angle, 0)
        XCTAssertFalse(lid.moving)
    }

    func testLidPastItsPointOpensByItself() {
        var lid = NoopChestLid()
        lid.lift(400)
        run(&lid, 0.3)
        XCTAssertTrue(lid.passed)
        lid.letGo()
        run(&lid, 2.5)
        XCTAssertEqual(lid.angle, NoopChestLid.open)
        XCTAssertEqual(lid.light, 1)
        XCTAssertFalse(lid.moving, "the frame timer stops once the lid stands open")
    }

    func testATapOpensTheChestWithinASecondAndAHalf() {
        var lid = NoopChestLid()
        lid.openItself()
        run(&lid, 1.4)
        XCTAssertGreaterThan(lid.angle, NoopChestLid.open - 0.05)
    }

    // MARK: Opening what waits

    @MainActor func testChestsOpenOneAfterAnotherAndASavedGiftWaits() {
        let chest = RewardChest(id: "a", tier: .common, reason: "", earnedAt: Date())
        let fresh = AuraRoomStore.Gift(id: "focus-4", kind: .weekly, options: [])
        let saved = AuraRoomStore.Gift(id: "focus-1", kind: .weekly, options: [], opened: true)
        let waiting: [AuraRewards.Waiting] = [.chest(chest), .gift(saved), .gift(fresh)]
        XCTAssertEqual(NoopRewardsCover.following(waiting, seen: [])?.id, "a")
        XCTAssertEqual(NoopRewardsCover.following(waiting, seen: ["a"])?.id, "focus-4")
        XCTAssertNil(NoopRewardsCover.following(waiting, seen: ["a", "focus-4"]))
    }

    /// Every look a chest, a gift or the owned list can name has a short name and a kind.
    @MainActor func testEveryLookHasAName() throws {
        for id in AuraRoomStore.scenes + AuraRoomStore.seasonScenes + NoopUnlock.all.map(\.id) + AuraPremium.catalog.map(\.id) {
            XCTAssertFalse(try XCTUnwrap(NoopLook.named(id), id).name.isEmpty)
        }
        XCTAssertEqual(NoopLook.named("season-2027-1")?.id, "winter")
        XCTAssertNil(NoopLook.named("unknown"))
    }

    // MARK: The Looks card and page

    func testNewestLooksOfAnyKindComeFirst() {
        func at(_ day: Double) -> Date { Date(timeIntervalSince1970: 1_780_000_000 + day * 86_400) }
        var flame = RewardChest(id: "a", tier: .rare, reason: "", earnedAt: at(1)); flame.openedAt = at(3); flame.reward = .item("ocean")
        var freeze = RewardChest(id: "b", tier: .rare, reason: "", earnedAt: at(1)); freeze.openedAt = at(9); freeze.reward = .freeze(1)
        var outfit = RewardChest(id: "c", tier: .rare, reason: "", earnedAt: at(1)); outfit.openedAt = at(8); outfit.reward = .item("face-coach")
        let claims = [AuraRoomStore.Claim(look: "reef", at: nil), .init(look: "season-2027-1", at: at(5))]
        let owned = ["orb-gold", "ocean", "face-coach", "icon-frost"]
        XCTAssertEqual(NoopYouLooks.newest(chests: [flame, freeze, outfit], claims: claims, owned: owned) { $0.kind == .outfit }.map(\.id),
                       ["winter", "ocean", "reef", "icon-frost"])
        XCTAssertEqual(NoopYouLooks.newest(chests: [], claims: [], owned: []) { _ in false }, [])
    }

    func testSeasonOfADay() throws {
        for (month, scene) in [(12, "winter"), (2, "winter"), (3, "spring"), (8, "summer"), (11, "autumn")] {
            let day = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: month, day: 10)))
            XCTAssertEqual(NoopYouLooks.season(on: day), scene)
        }
    }

    func testFiltersKeepOnlyWhatFits() {
        let won = NoopYouLooks.Item(look: .background("reef"), owned: true, inUse: true), locked = NoopYouLooks.Item(look: .background("pines"), owned: false, inUse: false)
        let looks = NoopYouLooks(groups: [.init(kind: .background, items: [won, locked], plain: false, note: "n"), .init(kind: .widget, items: [locked])])
        XCTAssertEqual(looks.shown(.all).count, 2)
        XCTAssertEqual(looks.shown(.owned).map(\.items), [[won]])
        XCTAssertEqual(looks.shown(.owned).first?.inUse?.id, "reef")
        XCTAssertEqual(looks.shown(.locked).map(\.items), [[locked], [locked]])
        XCTAssertNil(looks.shown(.locked)[0].plain)
    }

    /// A choice made before 12.5 has no date, and still reads.
    func testOldGiftsStillRead() throws {
        let gift = try JSONDecoder().decode(AuraRoomStore.Gift.self, from: Data(#"{"id":"focus-1","kind":"weekly","options":["reef"],"opened":true,"claimed":"reef"}"#.utf8))
        XCTAssertEqual(gift.claimed, "reef")
        XCTAssertNil(gift.claimedAt)
    }
}
#endif
