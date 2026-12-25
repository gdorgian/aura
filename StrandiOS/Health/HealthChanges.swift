#if os(iOS)
import Foundation
import HealthKit
import StrandAnalytics
import WhoopStore

/// Asks Health what came and went since a group of reads last ran, so the group reads only the days that changed
/// (`HealthReadPlan`). The place in Health's own list is taken before the days are read and kept only once their
/// rows are in the store, so nothing can fall between.
enum HealthChanges {
    enum Group: String { case days, food }

    struct Look {
        fileprivate var group: Group
        fileprivate var plan: HealthReadPlan
        fileprivate var place: Data
        let reach: HealthReadPlan.Reach
        /// Health reported that something went since the last read.
        var removed: Bool { plan.removed }
    }

    private static func placeKey(_ g: Group) -> String { "hkAnchor.v2.\(g.rawValue)" }
    private static func planKey(_ g: Group) -> String { "hkAnchor.v2.\(g.rawValue).plan" }
    private static var defaults: UserDefaults { HealthWriteLedger.store }

    private static func saved(_ g: Group) -> (plan: HealthReadPlan, place: HKQueryAnchor)? {
        guard let p = defaults.data(forKey: planKey(g)), let plan = try? JSONDecoder().decode(HealthReadPlan.self, from: p),
              let a = defaults.data(forKey: placeKey(g)),
              let place = try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: a) else { return nil }
        return (plan, place)
    }

    private static func save(_ g: Group, _ plan: HealthReadPlan, _ place: Data) {
        guard let p = try? JSONEncoder().encode(plan) else { return }
        defaults.set(p, forKey: planKey(g))
        defaults.set(place, forKey: placeKey(g))
    }

    /// The next read of this group reads everything: the wearer answered a permission, so old samples may have
    /// become readable without being new.
    static func forget(_ g: Group) {
        defaults.removeObject(forKey: planKey(g))
        defaults.removeObject(forKey: placeKey(g))
        if g == .days { defaults.removeObject(forKey: bodyKey) }
    }

    // MARK: - Body readings deleted in Health

    private static let bodyKey = "hkAnchor.v2.body"

    /// Notes which body readings Health holds and takes back the ones deleted there (`noteHealthBodySamples`). It
    /// starts over when the store is not the one last noted into, and then takes nothing back.
    static func takeBackDeletedBody(deviceId: String, oldestKept: Date, in health: HKHealthStore, store: WhoopStore) async {
        let stamp = try? await store.cursor(bodyKey)
        var place: HKQueryAnchor?
        if let stamp, stamp == defaults.integer(forKey: bodyKey + ".stamp"), let data = defaults.data(forKey: bodyKey) {
            place = try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: data)
        }
        let types: [HKSampleType] = [HKQuantityType(.bodyMass), HKQuantityType(.bodyFatPercentage),
                                     HKQuantityType(.leanBodyMass), HKQuantityType(.bodyMassIndex)]
        let others = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: oldestKept, end: nil, options: []), HealthKitBridge.notNoopAuthored,
        ])
        let since = place
        let read: (came: [HealthBodySample], went: [UUID], place: Data)?? = try? await HealthKitBridge.awaitQuery(on: health) { finish in
            HKAnchoredObjectQuery(queryDescriptors: types.map { HKQueryDescriptor(sampleType: $0, predicate: others) },
                                  anchor: since, limit: HKObjectQueryNoLimit) { _, came, went, place, error in
                guard error == nil, let place,
                      let data = try? NSKeyedArchiver.archivedData(withRootObject: place, requiringSecureCoding: true) else { return finish(nil) }
                finish(((came ?? []).filter { !HealthKitBridge.isNoopAuthored($0) }.compactMap(bodySample),
                        (went ?? []).map(\.uuid), data))
            }
        }
        guard let found = read ?? nil else { return }
        do {
            try await store.noteHealthBodySamples(came: found.came, went: found.went, fromStart: since == nil, deviceId: deviceId)
            if since == nil {
                let new = Int.random(in: 1...Int(Int32.max))
                try await store.setCursor(bodyKey, new)
                defaults.set(new, forKey: bodyKey + ".stamp")
            }
            defaults.set(found.place, forKey: bodyKey)
        } catch {}   // The place in Health's list stays, so the next pass asks for the same again.
    }

    /// The reading as the day pass stores it (`AppleHealthAggregator.metricPoints`).
    private static func bodySample(_ sample: HKSample) -> HealthBodySample? {
        guard let q = sample as? HKQuantitySample else { return nil }
        let kilo = HKUnit.gramUnit(with: .kilo), key: String, value: Double
        switch q.quantityType {
        case HKQuantityType(.bodyMass): key = "weight"; value = q.quantity.doubleValue(for: kilo)
        case HKQuantityType(.bodyFatPercentage): key = "body_fat"; value = q.quantity.doubleValue(for: .percent()) * 100
        case HKQuantityType(.leanBodyMass): key = "lean_mass"; value = q.quantity.doubleValue(for: kilo)
        case HKQuantityType(.bodyMassIndex): key = "bmi"; value = q.quantity.doubleValue(for: .count())
        default: return nil
        }
        return HealthBodySample(id: q.uuid, key: key, day: HealthKitBridge.dayString(q.startDate), value: value)
    }

    /// What changed, and how far back to read. nil when Health could not say (a locked phone): read everything and
    /// keep nothing.
    static func look(_ g: Group, types: [HKSampleType], windowStart: Date, oldestKept: Date, in health: HKHealthStore,
                     store: WhoopStore, now: Date) async -> Look? {
        let last = saved(g)
        guard let found = await ask(types, since: last?.place, from: last == nil ? now.addingTimeInterval(-3600) : oldestKept, in: health) else { return nil }
        guard var plan = last?.plan else {
            // Never read: `after` fills this in once everything has been.
            return Look(group: g, plan: HealthReadPlan(wholeAt: 0, timeZone: "", stamp: 0), place: found.place, reach: .whole)
        }
        plan.note(oldest: found.oldest, removed: found.removed)
        let stamp = try? await store.cursor(planKey(g))
        return Look(group: g, plan: plan, place: found.place,
                    reach: plan.reach(now: now, windowStart: windowStart, storeStamp: stamp, calendar: .current))
    }

    /// The days of `look` are in the store.
    static func landed(_ look: Look, whole: Bool, store: WhoopStore, now: Date) async {
        let stamp = Int.random(in: 1...Int(Int32.max))
        guard (try? await store.setCursor(planKey(look.group), stamp)) != nil else { return forget(look.group) }
        save(look.group, look.plan.after(whole: whole, now: now, stamp: stamp, timeZone: Calendar.current.timeZone.identifier), look.place)
    }

    /// Runs `write`, in which Aura takes back its own older samples and saves new ones, so that they do not look
    /// like another app's deletion afterwards. What others changed before and meanwhile is kept for the next read.
    @MainActor static func duringOwnWrite<T>(_ g: Group, types: [HKSampleType], oldestKept: Date, in health: HKHealthStore,
                                  _ write: @MainActor () async throws -> T) async rethrows -> T {
        await note(g, types, oldestKept, health, ownWrite: false)
        do {
            let out = try await write()
            await note(g, types, oldestKept, health, ownWrite: true)
            return out
        } catch {
            await note(g, types, oldestKept, health, ownWrite: true)
            throw error
        }
    }

    private static func note(_ g: Group, _ types: [HKSampleType], _ from: Date, _ health: HKHealthStore, ownWrite: Bool) async {
        guard var last = saved(g), let found = await ask(types, since: last.place, from: from, in: health) else { return }
        last.plan.note(oldest: found.oldest, removed: found.removed, ownWrite: ownWrite)
        save(g, last.plan, found.place)
    }

    private static func ask(_ types: [HKSampleType], since: HKQueryAnchor?, from: Date, in health: HKHealthStore) async
        -> (oldest: Int?, removed: Bool, place: Data)? {
        let others = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: from, end: nil, options: []), HealthKitBridge.notNoopAuthored,
        ])
        let read: (oldest: Int?, removed: Bool, place: Data)?? = try? await HealthKitBridge.awaitQuery(on: health) { finish in
            HKAnchoredObjectQuery(queryDescriptors: types.map { HKQueryDescriptor(sampleType: $0, predicate: others) },
                                  anchor: since, limit: HKObjectQueryNoLimit) { _, came, went, place, error in
                guard error == nil, let place,
                      let data = try? NSKeyedArchiver.archivedData(withRootObject: place, requiringSecureCoding: true) else { return finish(nil) }
                let oldest = (came ?? []).filter { !HealthKitBridge.isNoopAuthored($0) }.map(\.startDate).min()
                finish((oldest.map { Int($0.timeIntervalSince1970) }, !(went ?? []).isEmpty, data))
            }
        }
        return read ?? nil
    }
}
#endif
