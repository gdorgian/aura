#if os(iOS)
import Foundation
import HealthKit
import StrandAnalytics
import WhoopStore

/// Cycle tracking and Apple Health: the cycle types only, asked when the wearer sets cycle tracking up and never
/// at launch (they are kept out of `HealthKitBridge`'s own sets for that reason). Reads the bleeding other apps
/// logged; writes only what was logged in Aura, never a row that came from Health.
enum CycleHealth {
    private static let store = HKHealthStore()
    /// Set once Health took the request. A build without the Health entitlement throws there, and reading
    /// anyway would stop the app inside HealthKit.
    static let askedKey = "noop.cycle.healthAsked"
    /// How far back the history import reaches.
    static let importYears = 3

    /// Each symptom's Health type. Mood and sleep changes are kept as present or not; appetite as a change.
    static let symptomTypes: [String: HKCategoryTypeIdentifier] = [
        "cycle.cramps": .abdominalCramps, "cycle.bloating": .bloating, "cycle.nausea": .nausea,
        "cycle.appetite": .appetiteChanges, "cycle.constipation": .constipation, "cycle.diarrhea": .diarrhea,
        "cycle.headache": .headache, "cycle.lowerBack": .lowerBackPain, "cycle.pelvic": .pelvicPain,
        "cycle.breast": .breastPain, "cycle.mood": .moodChanges, "cycle.fatigue": .fatigue,
        "cycle.memory": .memoryLapse, "cycle.acne": .acne, "cycle.drySkin": .drySkin, "cycle.hairLoss": .hairLoss,
        "cycle.sleep": .sleepChanges, "cycle.hotFlashes": .hotFlashes, "cycle.nightSweats": .nightSweats,
        "cycle.chills": .chills, "cycle.dryness": .vaginalDryness, "cycle.bladder": .bladderIncontinence,
    ]

    private static var flowType: HKCategoryType? { HKCategoryType.categoryType(forIdentifier: .menstrualFlow) }
    private static var spottingType: HKCategoryType? { HKCategoryType.categoryType(forIdentifier: .intermenstrualBleeding) }

    private static var types: Set<HKCategoryType> {
        Set(([.menstrualFlow, .intermenstrualBleeding] + Array(symptomTypes.values))
            .compactMap { HKCategoryType.categoryType(forIdentifier: $0) })
    }

    static var asked: Bool { UserDefaults.standard.bool(forKey: askedKey) }
    /// False on a phone without Apple Health (an iPad without it, a managed device).
    static var available: Bool { HKHealthStore.isHealthDataAvailable() && HealthKitBridge.hasHealthKitEntitlement }

    /// Ask once to read and write the cycle types. Health shows its sheet only while an answer is still open.
    /// False when Health is not there or the request failed.
    static func askAccess() async -> Bool {
        guard available else { return false }
        do {
            try await store.requestAuthorization(toShare: Set(types.map { $0 as HKSampleType }), read: Set(types.map { $0 as HKObjectType }))
            UserDefaults.standard.setIfChanged(true, forKey: askedKey)
            return true
        } catch {
            return false
        }
    }

    /// Brings in the bleeding other apps logged in Health over the last few years. Returns the number of days
    /// read, or nil when the read failed (the log then keeps what it had).
    @discardableResult
    static func importHistory(repo: Repository, now: Date = Date()) async -> Int? {
        guard asked, let flowType, let spottingType else { return nil }
        let from = Calendar.current.date(byAdding: .year, value: -importYears, to: now) ?? now
        let window = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: from, end: now.addingTimeInterval(86_400), options: []),
            HealthKitBridge.notNoopAuthored,
        ])
        guard let flows = await samples(flowType, window), let spots = await samples(spottingType, window) else { return nil }
        var days: [String: CycleTracking.Flow?] = [:]
        for s in spots { days[Repository.localDayKey(s.startDate)] = .some(.spotting) }
        for s in flows {
            // Health's values: 1 not given, 2 light, 3 medium, 4 heavy, 5 none (no bleeding that day).
            guard s.value != 5 else { continue }
            days[Repository.localDayKey(s.startDate)] = .some((2...4).contains(s.value) ? CycleTracking.Flow(rawValue: s.value) : nil)
        }
        await repo.replaceHealthPeriods(days, from: Repository.localDayKey(from), to: Repository.localDayKey(now))
        return days.count
    }

    nonisolated(unsafe) private static var lastImport: Date?

    /// The import again when the Cycle page opens, at most hourly, so a period another app logged since shows.
    static func refreshIfStale(repo: Repository, now: Date = Date()) async {
        guard CycleLog.on, asked else { return }
        if let lastImport, now.timeIntervalSince(lastImport) < 3_600 { return }
        lastImport = now
        await importHistory(repo: repo, now: now)
    }

    // MARK: Saving what was logged in Aura

    /// Brings Health in line with the cycle rows `ids` name: a row still there is saved again, replacing the copy
    /// Health holds; a row gone is removed. Only Aura's own rows, and only once Health was asked here and saving is
    /// on. A period day also refreshes the two days after it, whose "first day of the period" mark it can change.
    static func sync(ids: [String], repo: Repository) async {
        guard CycleLog.on, CycleLog.savesToHealth, asked, !ids.isEmpty,
              let whoop = await repo.storeHandle() else { return }
        let found = (try? await whoop.logEntries(deviceId: LogBook.deviceId, ids: ids)) ?? []
        let foundIds = Set(found.map(\.id))
        for id in ids where !foundIds.contains(id) && !id.hasPrefix("health-") { await remove(id) }
        var rows = found.filter { $0.source != LogBook.Source.health.rawValue }
        guard !rows.isEmpty else { return }
        let days = rows.map(\.day).sorted()
        let near = await repo.cycleRows(from: CyclePhaseEngine.shiftDay(days[0], by: -CycleTracking.periodGapDays) ?? days[0],
                                        to: CyclePhaseEngine.shiftDay(days[days.count - 1], by: CycleTracking.periodGapDays) ?? days[0])
        let bleeding = CycleLog.bleeding(near)
        let periodDays = Set(rows.filter { $0.item == CycleLog.periodItem }.map(\.day))
        let following = near.filter { row in
            row.item == CycleLog.periodItem && row.source != LogBook.Source.health.rawValue && !foundIds.contains(row.id)
                && periodDays.contains { d in (CyclePhaseEngine.daysBetween(d, row.day).map { (1...CycleTracking.periodGapDays).contains($0) } ?? false) }
        }
        rows += following
        for row in rows { await save(row, opensPeriod: CycleTracking.opensPeriod(row.day, bleeding: bleeding)) }
    }

    /// Every row logged in Aura, once Health was granted in the setup.
    static func syncAll(repo: Repository) async {
        let own = await repo.cycleRows().filter { $0.source != LogBook.Source.health.rawValue }
        await sync(ids: own.map(\.id), repo: repo)
    }

    private static func save(_ row: LogEntryRow, opensPeriod: Bool) async {
        guard let (type, value) = sample(for: row),
              store.authorizationStatus(for: type) == .sharingAuthorized,
              let start = dayStart(row.day),
              let end = Calendar.current.date(byAdding: .day, value: 1, to: start) else { return }
        var metadata: [String: Any] = [
            HKMetadataKeySyncIdentifier: row.id,
            HKMetadataKeySyncVersion: row.editedAt ?? row.createdAt,
            HealthKitBridge.originMetadataKey: HealthKitBridge.originMetadataValue,
        ]
        if type.identifier == HKCategoryTypeIdentifier.menstrualFlow.rawValue {
            metadata[HKMetadataKeyMenstrualCycleStart] = opensPeriod
        }
        // A day whose flow turned to spotting (or back) changes type: the copy under the other type goes first.
        await remove(row.id)
        try? await store.save(HKCategorySample(type: type, value: value, start: start, end: end, metadata: metadata))
    }

    /// The Health type and value a row is saved as.
    private static func sample(for row: LogEntryRow) -> (HKCategoryType, Int)? {
        if row.item == CycleLog.periodItem {
            if CycleLog.flow(row) == .spotting {
                return spottingType.map { ($0, HKCategoryValue.notApplicable.rawValue) }
            }
            // Health's flow: 1 not given, 2 light, 3 medium, 4 heavy, Aura's own numbers.
            return flowType.map { ($0, CycleLog.flow(row)?.rawValue ?? 1) }
        }
        guard let id = symptomTypes[row.item], let type = HKCategoryType.categoryType(forIdentifier: id) else { return nil }
        switch id {
        // Kept as present or not.
        case .moodChanges, .sleepChanges: return (type, HKCategoryValuePresence.present.rawValue)
        // Kept as more or less; Aura asks only how strong, so the direction is left unsaid.
        case .appetiteChanges: return (type, HKCategoryValueAppetiteChanges.unspecified.rawValue)
        // Health's severity: 2 mild, 3 moderate, 4 severe.
        default:
            let severity = min(3, max(1, Int((row.amount ?? 1).rounded())))
            return (type, severity + 1)
        }
    }

    /// Removes what Aura saved for the row `id`, under any cycle type.
    private static func remove(_ id: String) async {
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: [id]),
            HKQuery.predicateForObjects(from: [HKSource.default()]),
        ])
        for type in types where store.authorizationStatus(for: type) == .sharingAuthorized {
            _ = try? await store.deleteObjects(of: type, predicate: predicate)
        }
    }

    private static func dayStart(_ day: String) -> Date? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: day).map { Calendar.current.startOfDay(for: $0) }
    }

    private static func samples(_ type: HKCategoryType, _ predicate: NSPredicate) async -> [HKCategorySample]? {
        let read: [HKCategorySample]?? = try? await HealthKitBridge.awaitQuery(on: store) { finish in
            HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, found, error in
                finish(error == nil ? (found as? [HKCategorySample]) : nil)
            }
        }
        return read ?? nil
    }
}
#endif
