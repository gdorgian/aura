#if os(iOS)
import Foundation
import HealthKit
import StrandAnalytics
import UIKit
import WhoopStore

// MARK: - Food, drinks and caffeine to Apple Health
//
// With the switch on (`HealthIntakeOutbox`), what the wearer logs in Aura goes to Health: each food as one food
// entry (an `HKCorrelation` of type `.food`, named after it) holding a sample per nutrient Aura knows, each drink
// as water, each known dose as caffeine. Records are written one by one as they change, never by window, so
// nothing logged before the switch is touched. Aura's own samples never come back: every read of food, water and
// caffeine skips them (`notNoopAuthored`), and what came from Health is never written.
extension HealthKitBridge {

    /// The nutrients that map to a Health type, with the unit Aura stores them in.
    static let foodTypes: [(Nutrient, HKQuantityTypeIdentifier, HKUnit)] = [
        (.energy, .dietaryEnergyConsumed, .kilocalorie()),
        (.protein, .dietaryProtein, .gram()), (.carbs, .dietaryCarbohydrates, .gram()),
        (.fat, .dietaryFatTotal, .gram()), (.fiber, .dietaryFiber, .gram()), (.sugar, .dietarySugar, .gram()),
        (.saturatedFat, .dietaryFatSaturated, .gram()), (.monoFat, .dietaryFatMonounsaturated, .gram()),
        (.polyFat, .dietaryFatPolyunsaturated, .gram()),
        (.cholesterol, .dietaryCholesterol, .gramUnit(with: .milli)),
        (.sodium, .dietarySodium, .gramUnit(with: .milli)), (.potassium, .dietaryPotassium, .gramUnit(with: .milli)),
        (.calcium, .dietaryCalcium, .gramUnit(with: .milli)), (.iron, .dietaryIron, .gramUnit(with: .milli)),
        (.magnesium, .dietaryMagnesium, .gramUnit(with: .milli)), (.zinc, .dietaryZinc, .gramUnit(with: .milli)),
        (.phosphorus, .dietaryPhosphorus, .gramUnit(with: .milli)), (.chloride, .dietaryChloride, .gramUnit(with: .milli)),
        (.copper, .dietaryCopper, .gramUnit(with: .milli)), (.manganese, .dietaryManganese, .gramUnit(with: .milli)),
        (.selenium, .dietarySelenium, .gramUnit(with: .micro)), (.iodine, .dietaryIodine, .gramUnit(with: .micro)),
        (.chromium, .dietaryChromium, .gramUnit(with: .micro)), (.molybdenum, .dietaryMolybdenum, .gramUnit(with: .micro)),
        (.vitaminA, .dietaryVitaminA, .gramUnit(with: .micro)), (.vitaminC, .dietaryVitaminC, .gramUnit(with: .milli)),
        (.vitaminD, .dietaryVitaminD, .gramUnit(with: .micro)), (.vitaminE, .dietaryVitaminE, .gramUnit(with: .milli)),
        (.vitaminK, .dietaryVitaminK, .gramUnit(with: .micro)), (.thiamin, .dietaryThiamin, .gramUnit(with: .milli)),
        (.riboflavin, .dietaryRiboflavin, .gramUnit(with: .milli)), (.niacin, .dietaryNiacin, .gramUnit(with: .milli)),
        (.pantothenicAcid, .dietaryPantothenicAcid, .gramUnit(with: .milli)),
        (.vitaminB6, .dietaryVitaminB6, .gramUnit(with: .milli)), (.biotin, .dietaryBiotin, .gramUnit(with: .micro)),
        (.folate, .dietaryFolate, .gramUnit(with: .micro)), (.vitaminB12, .dietaryVitaminB12, .gramUnit(with: .micro)),
    ]

    /// What the switch asks to write: every food nutrient, water and caffeine. Never the food entry's own type,
    /// which HealthKit refuses to be asked for. Water and caffeine stay out of `foodTypes`: `OtherAppFood` reads
    /// that list, and other apps' water and caffeine already come in on their own.
    static let intakeWriteTypes: [(Nutrient, HKQuantityTypeIdentifier, HKUnit)] = foodTypes + [
        (.water, .dietaryWater, .literUnit(with: .milli)), (.caffeine, .dietaryCaffeine, .gramUnit(with: .milli)),
    ]

    private static let intakeTypes: [(Nutrient, HKQuantityType, HKUnit)] = intakeWriteTypes.compactMap { n, id, unit in
        HKQuantityType.quantityType(forIdentifier: id).map { (n, $0, unit) }
    }

    /// Decides the switch once, for someone who allowed food or water before it existed. Only reads what iOS already
    /// allows, so it shows nothing. Waits while the phone is locked: settings can read as empty then.
    func settleIntakeSwitch() {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: HealthIntakeOutbox.onKey) == nil, UIApplication.shared.isProtectedDataAvailable,
              HKHealthStore.isHealthDataAvailable() else { return }
        func allowed(_ id: HKQuantityTypeIdentifier) -> Bool {
            HKQuantityType.quantityType(forIdentifier: id).map { store.authorizationStatus(for: $0) == .sharingAuthorized } ?? false
        }
        guard HealthIntakeKind.startsOn(stored: nil, foodAllowed: allowed(.dietaryEnergyConsumed),
                                        waterAllowed: allowed(.dietaryWater)) else { return }
        defaults.set(true, forKey: HealthIntakeOutbox.onKey)
    }

    /// What the switch asks to read: the food, water and caffeine other apps logged.
    private static var intakeReadTypes: Set<HKObjectType> { Set(intakeTypes.map(\.1)) }

    /// iOS has not asked about every kind yet, such as caffeine for someone who allowed food before it was written.
    /// Asked for only from a tap.
    func intakeNeedsAsking() async -> Bool {
        guard auth == .authorized else { return false }
        return (try? await store.statusForAuthorizationRequest(toShare: Set(Self.intakeTypes.map { $0.1 as HKSampleType }),
                                                               read: Self.intakeReadTypes)) == .shouldRequest
    }

    /// What the switch adds to the kinds Aura asks to write. `asking`: from a tap, all of them; otherwise only those
    /// already answered, so no permission sheet comes up by itself.
    func intakeShareTypes(asking: Bool) -> [HKSampleType] {
        guard HealthIntakeOutbox.on else { return [] }
        return Self.intakeTypes.map(\.1).filter { asking || store.authorizationStatus(for: $0) != .notDetermined }
    }

    /// Turns saving food, drinks and caffeine on, asking Health to write those kinds, and to read the ones other apps
    /// logged. False when Health allowed writing none of them; the switch then stays off.
    func turnOnIntake() async -> Bool {
        guard auth == .authorized else { return false }
        do {
            try await store.requestAuthorization(toShare: Set(Self.intakeTypes.map { $0.1 as HKSampleType }), read: Self.intakeReadTypes)
        } catch { return false }
        OtherAppFood.wasAsked()
        guard Self.intakeTypes.contains(where: { store.authorizationStatus(for: $0.1) == .sharingAuthorized }) else { return false }
        UserDefaults.standard.setIfChanged(true, forKey: HealthIntakeOutbox.onKey)
        return true
    }

    /// Brings Health in line with every record marked since the last pass: Aura's copy of it is removed, and one
    /// still in the log is written again as it is now. What a pass could not do (a locked phone, a failed read)
    /// stays marked for the next, which runs after the next log and each time Aura opens.
    func syncIntake(repo: Repository) async {
        guard HealthIntakeOutbox.on, !intakeSyncing, HKHealthStore.isHealthDataAvailable(), Self.hasHealthKitEntitlement else { return }
        intakeSyncing = true
        defer { intakeSyncing = false }
        while HealthIntakeOutbox.on {
            let marks = Array(HealthIntakeOutbox.queue.marks.values)
            guard !marks.isEmpty, let entries = await repo.healthIntakeEntries(marks) else { return }
            let from = Calendar.current.startOfDay(for: Date().addingTimeInterval(-Double(OtherAppFood.windowDays) * 86_400))
            let done = await HealthChanges.duringOwnWrite(.food, types: OtherAppFood.sampleTypes, oldestKept: from, in: store) {
                await replaceIntake(marks, with: entries)
            }
            guard done else { return }
            HealthIntakeOutbox.update { $0.settle(marks) }
        }
    }

    private func replaceIntake(_ marks: [HealthIntakeQueue.Mark], with entries: [HealthIntakeEntry]) async -> Bool {
        guard let foodType = HKObjectType.correlationType(forIdentifier: .food) else { return false }
        let mine = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: HKSource.default()),
            HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: marks.map(\.healthKey)),
        ])
        // A glass of water is looked for as water alone, not under every nutrient.
        let hasFood = marks.contains { $0.kind == .food }
        let types = Self.intakeTypes.filter { nutrient, type, _ in
            (hasFood || nutrient == .water || nutrient == .caffeine) && store.authorizationStatus(for: type) == .sharingAuthorized
        }
        // Deleting a food entry does not delete what it holds, so both go.
        if hasFood { _ = try? await store.deleteObjects(of: foodType, predicate: mine) }
        for (_, type, _) in types {
            do { _ = try await store.deleteObjects(of: type, predicate: mine) }
            catch let error as HKError where error.code == .errorNoData { continue }
            catch { return false }
        }
        var version = 0
        HealthIntakeOutbox.update { version = $0.nextVersion(now: Int(Date().timeIntervalSince1970)) }
        let objects = entries.flatMap { Self.intakeObjects($0, types: types, foodType: foodType, version: version) }
        guard !objects.isEmpty else { return true }
        do { try await store.save(objects); return true } catch { return false }
    }

    /// A food becomes one Health food entry named after it, holding a sample per nutrient; a drink or a caffeine
    /// is a sample on its own.
    nonisolated static func intakeObjects(_ entry: HealthIntakeEntry, types: [(Nutrient, HKQuantityType, HKUnit)],
                                          foodType: HKCorrelationType, version: Int) -> [HKObject] {
        let at = Date(timeIntervalSince1970: TimeInterval(entry.at))
        func metadata(_ syncId: String) -> [String: Any] {
            var out: [String: Any] = [HKMetadataKeyExternalUUID: entry.healthKey, HKMetadataKeySyncIdentifier: syncId,
                                      HKMetadataKeySyncVersion: version, originMetadataKey: originMetadataValue]
            if let name = entry.name { out[HKMetadataKeyFoodType] = name }
            return out
        }
        let samples = types.compactMap { nutrient, type, unit in
            entry.amounts[nutrient].map {
                HKQuantitySample(type: type, quantity: HKQuantity(unit: unit, doubleValue: $0), start: at, end: at,
                                 metadata: metadata(entry.syncId(nutrient)))
            }
        }
        guard entry.name != nil, !samples.isEmpty else { return samples }
        return [HKCorrelation(type: foodType, start: at, end: at, objects: Set(samples), metadata: metadata(entry.healthKey))]
    }
}

extension Repository {
    /// The marked records as the log holds them now; one that is gone has no entry. Nil when the log could not be
    /// read, which must never look like records removed.
    func healthIntakeEntries(_ marks: [HealthIntakeQueue.Mark]) async -> [HealthIntakeEntry]? {
        guard let store = await storeHandle() else { return nil }
        let ids = marks.filter { $0.kind != .water }.map(\.id)
        guard let rows = try? await store.logEntries(deviceId: LogBook.deviceId, ids: ids),
              let foods = try? await store.foodLogs(deviceId: LogBook.deviceId, ids: ids) else { return nil }
        let rowById = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let foodById = Dictionary(foods.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return marks.compactMap { mark in
            switch mark.kind {
            case .food:
                guard let row = rowById[mark.id], let food = foodById[mark.id] else { return nil }
                let isDrink = NoopHydration.on && Repository.drinkKind(food) != nil
                return .food(row, food, water: isDrink ? Repository.foodWater(food) : nil)
            case .caffeine:
                return rowById[mark.id].flatMap(HealthIntakeEntry.caffeine)
            case .water:
                // A drink can move to the day beside its own when the night is known (`IntakeRefile`).
                guard let day = mark.day else { return nil }
                let entry = [0, -1, 1].lazy.compactMap { CorrelationEngine.shiftDay(day, by: $0) }
                    .compactMap { self.hydrationEntries(day: $0).first { $0.id.uuidString == mark.id } }.first
                return entry.flatMap { .water(id: mark.id, ml: $0.creditedMl, at: Int($0.loggedAt.timeIntervalSince1970)) }
            }
        }
    }
}
#endif
