import XCTest
import HealthKit
import WhoopStore
@testable import NOOP_Staging

/// What Aura's own samples carry into Apple Health: the strap that measured them, and the food and drinks logged in Aura.
final class HealthWriteDetailsTests: XCTestCase {
    private func strap(brand: String, model: String, nickname: String? = nil) -> PairedDevice {
        PairedDevice(id: "my-whoop", brand: brand, model: model, nickname: nickname, sourceKind: .liveBLE,
                     capabilities: [], status: .active, addedAt: 0, lastSeenAt: 0)
    }

    func testTheStrapIsNamedWithoutTheNickname() {
        let device = HealthKitBridge.healthDevice(strap(brand: "WHOOP", model: "WHOOP 4.0", nickname: "My band"))
        XCTAssertEqual(device?.name, "WHOOP 4.0")
        XCTAssertEqual(device?.manufacturer, "WHOOP")
        XCTAssertEqual(device?.model, "WHOOP 4.0")
        XCTAssertEqual(HealthKitBridge.healthDevice(strap(brand: "Polar", model: "H10"))?.name, "Polar H10")
        XCTAssertEqual(HealthKitBridge.healthDevice(strap(brand: "WHOOP", model: ""))?.name, "WHOOP")
        XCTAssertNil(HealthKitBridge.healthDevice(nil))
    }

    // MARK: Food, drinks and caffeine

    private var intakeTypes: [(Nutrient, HKQuantityType, HKUnit)] {
        HealthKitBridge.intakeWriteTypes.compactMap { n, id, unit in HKQuantityType.quantityType(forIdentifier: id).map { (n, $0, unit) } }
    }

    private func objects(_ entry: HealthIntakeEntry?, version: Int = 7) throws -> [HKObject] {
        HealthKitBridge.intakeObjects(try XCTUnwrap(entry), types: intakeTypes,
                                      foodType: try XCTUnwrap(HKObjectType.correlationType(forIdentifier: .food)), version: version)
    }

    func testAFoodIsOneNamedEntryWithASamplePerNutrient() throws {
        let row = LogEntryRow(id: "m-food-1", deviceId: "log", item: "food", day: "2026-12-22", start: 1_000_000, amount: 120,
                              unit: "kcal", source: "sheet", createdAt: 1)
        let food = FoodLogRow(id: "m-food-1", deviceId: "log", name: "Latte", source: "manual",
                              nutrients: Nutrients([.energy: 120, .caffeine: 80, .vitaminD: 2]), createdAt: 1)
        let made = try objects(.food(row, food, water: nil))
        let entry = try XCTUnwrap(made.first as? HKCorrelation)
        XCTAssertEqual(made.count, 1)
        XCTAssertEqual(entry.metadata?[HKMetadataKeyFoodType] as? String, "Latte")
        XCTAssertEqual(entry.objects.count, 3)
        let ids = entry.objects.compactMap { $0.metadata?[HKMetadataKeySyncIdentifier] as? String } + [entry.metadata?[HKMetadataKeySyncIdentifier] as? String]
        XCTAssertEqual(Set(ids).count, 4, "each has its own identifier")
        for object in Array(entry.objects) as [HKObject] + [entry] {
            XCTAssertEqual(object.metadata?[HKMetadataKeyExternalUUID] as? String, "noop:food:m-food-1")
            XCTAssertEqual(object.metadata?[HKMetadataKeySyncVersion] as? Int, 7)
            XCTAssertEqual(object.metadata?[HealthKitBridge.originMetadataKey] as? String, "noop",
                           "marked as Aura's, so Aura's own reads skip it")
        }
    }

    func testADrinkIsOneWaterSampleAtItsTime() throws {
        let made = try objects(.water(id: "w", ml: 180, at: 1_000_000))
        let sample = try XCTUnwrap(made.first as? HKQuantitySample)
        XCTAssertEqual(made.count, 1)
        XCTAssertEqual(sample.quantityType.identifier, HKQuantityTypeIdentifier.dietaryWater.rawValue)
        XCTAssertEqual(sample.quantity.doubleValue(for: .literUnit(with: .milli)), 180, accuracy: 0.001)
        XCTAssertEqual(sample.startDate, Date(timeIntervalSince1970: 1_000_000))
    }

    func testOtherAppsWaterAndCaffeineAreNotReadAsMeals() {
        XCTAssertFalse(HealthKitBridge.foodTypes.contains { $0.0 == .water || $0.0 == .caffeine })
    }
}
