#if os(iOS)
import Foundation
import HealthKit
import WhoopStore

/// Reads the meals other apps wrote to Apple Health into Aura's food log (`OtherAppMeals`): calories, macros and
/// every nutrient Health has a type for. Read access is asked the first time Nutrition or Fasting opens, not at
/// launch. Never writes to Health.
enum OtherAppFood {
    private static let store = HKHealthStore()
    /// Fasting history reaches 60 days back.
    static let windowDays = 61
    nonisolated(unsafe) private static var lastRead: Date?

    /// Set once Health took the request. A build without the Health entitlement throws there, and reading
    /// anyway would stop the app inside HealthKit.
    private static let askedKey = "noop.otherAppFood.asked"

    private static var types: [(Nutrient, HKQuantityType, HKUnit)] {
        HealthKitBridge.foodTypes.compactMap { n, id, unit in HKQuantityType.quantityType(forIdentifier: id).map { (n, $0, unit) } }
    }

    /// Ask once to read food, and never again by itself: iOS puts its sheet up at every ask while an answer is open
    /// (22 Dec 2026). An answer left open is asked for from Settings › Apple Health. The sheet can stay up for
    /// minutes, so a page shows its own data before it calls this.
    static func askAccess() async {
        guard HKHealthStore.isHealthDataAvailable(), !UserDefaults.standard.bool(forKey: askedKey) else { return }
        do {
            try await store.requestAuthorization(toShare: [], read: Set(types.map(\.1)))
            wasAsked()
        } catch {}
    }

    static var asked: Bool { UserDefaults.standard.bool(forKey: askedKey) }

    static func wasAsked() {
        UserDefaults.standard.setIfChanged(true, forKey: askedKey)
        HealthChanges.forget(.food)
    }

    /// The food types, for `HealthChanges`.
    static var sampleTypes: [HKSampleType] {
        types.map(\.1) + [HKObjectType.correlationType(forIdentifier: .food)].compactMap { $0 }
    }

    /// Read again, at most every five minutes unless `force`: the days that changed since the last read, or all of
    /// them (`HealthReadPlan`). A failed read keeps the meals already in the log.
    /// `changed`: Health just reported a new meal, so the five minutes do not count. True once the meals are in the log.
    @discardableResult
    static func refresh(repo: Repository, force: Bool = false, changed: Bool = false, now: Date = Date()) async -> Bool {
        guard asked else { return false }
        if !force, !changed, let lastRead, now.timeIntervalSince(lastRead) < 300 { return false }
        lastRead = now
        let from = Calendar.current.startOfDay(for: now.addingTimeInterval(-Double(windowDays) * 86_400))
        guard let log = await repo.storeHandle() else { return false }
        let look = await HealthChanges.look(.food, types: sampleTypes, windowStart: from, oldestKept: from, in: store, store: log, now: now)
        var first = from, write = from, whole = true
        if !force, case .days(let r, let w)? = look?.reach { first = r; write = w; whole = false }
        guard let read = await read(from: first, to: now) else { return false }
        // The day before the first one to write was read only for a meal that runs over midnight.
        let landed = await repo.replaceOtherAppMeals(OtherAppMeals.group(read.samples), from: Repository.localDayKey(write),
                                                     to: Repository.localDayKey(now))
        if landed, read.complete, let look { await HealthChanges.landed(look, whole: whole, store: log, now: now) }
        return landed && read.complete
    }

    /// Every food sample another app wrote, with the meal it belongs to. Nil when a read failed; not `complete` when
    /// a nutrient's did.
    private static func read(from: Date, to: Date) async -> (samples: [OtherAppMeals.Sample], complete: Bool)? {
        guard let foodType = HKObjectType.correlationType(forIdentifier: .food) else { return nil }
        let window = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: from, end: to, options: .strictStartDate),
            HealthKitBridge.notNoopAuthored,
        ])
        // Health's food entries first: their samples belong to that entry's meal and carry its name.
        var mealOf: [UUID: (id: String, name: String?)] = [:]
        // A read that timed out fails the whole read, so the log keeps its meals.
        guard let entries: [HKCorrelation] = try? await HealthKitBridge.awaitQuery(on: store, { finish in
            HKCorrelationQuery(type: foodType, predicate: window, samplePredicates: nil) { _, found, _ in
                finish(found ?? [])
            }
        }) else { return nil }
        for entry in entries {
            let name = entry.metadata?[HKMetadataKeyFoodType] as? String
            for object in entry.objects { mealOf[object.uuid] = (entry.uuid.uuidString, name) }
        }
        var out: [OtherAppMeals.Sample] = []
        var complete = true
        for (nutrient, type, unit) in types {
            // A read that timed out counts as a failed read.
            let read: [HKQuantitySample]?? = try? await HealthKitBridge.awaitQuery(on: store) { finish in
                HKSampleQuery(sampleType: type, predicate: window, limit: HKObjectQueryNoLimit,
                              sortDescriptors: nil) { _, found, error in
                    finish(error == nil ? (found as? [HKQuantitySample]) : nil)
                }
            }
            let found = read ?? nil
            // Energy carries the meal; a failed energy read must not empty the log.
            guard let found else { if nutrient == .energy { return nil } else { complete = false; continue } }
            for s in found {
                let bevel = s.metadata?[OtherAppMeals.bevelMealKey].map { "\($0)" }
                let entry = mealOf[s.uuid]
                out.append(OtherAppMeals.Sample(start: Int(s.startDate.timeIntervalSince1970), nutrient: nutrient,
                                                value: s.quantity.doubleValue(for: unit),
                                                app: s.sourceRevision.source.name, meal: bevel ?? entry?.id,
                                                name: entry?.name ?? s.metadata?[HKMetadataKeyFoodType] as? String,
                                                id: s.uuid.uuidString))
            }
        }
        return (out, complete)
    }
}
#endif
