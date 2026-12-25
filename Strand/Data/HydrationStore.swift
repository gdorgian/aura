import Foundation
import WhoopStore
import StrandAnalytics

// MARK: - Hydration tracker (MVP) — opt-in, local-only water logging
//
// The user logs water with three quick taps (Sip 30 ml / Cup 237 ml / Bottle 500 ml). The day TOTAL is
// banked in the generic metric-series tall table under a dedicated source/key — the SAME `metricSeries`
// table + `upsertMetricSeries` path every other generic daily series uses (no schema change). Because the
// table holds one row per (deviceId, day, key), a tap reads the day's running total and re-upserts
// total + amount, so the stored value IS "the sum of today's hydration logged for this local day".
//
// This is the BYTE-PARITY twin of the Android `com.noop.analytics.HydrationStore`: identical source id
// ("hydration"), identical key ("hydration"), identical additive-accumulation logic, identical 7-day
// history projection (one row per local calendar day, 0 for empty days, oldest first). Per-tap timestamps
// are intentionally NOT persisted on either platform — the day total is the source of truth and the MVP
// detail shows the honest day figure. Everything stays on-device; nothing is synced.

enum HydrationStore {
    /// Source/device id the hydration total is written under — its own local-only source so it is never
    /// confused with strap-imported or computed metrics. MUST match the Android `SOURCE_ID`.
    static let sourceId = "hydration"

    /// metricSeries key for the daily total (ml). MUST match the Android `KEY`.
    static let key = "hydration"

    /// UserDefaults prefix for the per-day entry list (#798). One JSON array per local day, keyed
    /// `noop.hydrationEntries.<yyyy-MM-dd>`. Local-only, on-device, never synced - the same privacy posture
    /// as the day total. The day total in `metricSeries` stays the canonical figure the rest of the app
    /// reads (Today card, ring, 7-day history); the entry list is the editable detail behind it, kept in
    /// sync so deleting/editing an entry re-derives and re-banks the total.
    static let entriesKeyPrefix = "noop.hydrationEntries."

    /// AppStorage key for the user's custom container size (ml) (#798). Default `cupML` until set.
    static let customSizeKey = "noop.hydrationCustomSizeML"

    /// metricSeries key for water IMPORTED from the platform health store — Apple Health on iOS,
    /// Health Connect on Android (#949). MUST match the Android `KEY_IMPORTED`.
    ///
    /// Kept in its own row rather than folded into `key` so the two can never be confused, because they
    /// behave differently on write: `key` ACCUMULATES (each tap adds), while this one is REPLACED with
    /// the platform's recomputed day sum on every sync. That replacement is what makes re-importing
    /// idempotent without tracking a single sample id — HealthKit's `HKStatisticsCollectionQuery` and
    /// Health Connect's day bucket both hand back the whole day's total, so writing it wholesale means a
    /// second sync of the same day stores the same number, and a drink deleted in the source app makes
    /// the figure go DOWN on the next sync instead of being stranded forever.
    ///
    /// The user's own taps are never touched by a sync, and imported water is never editable here — it
    /// is owned by the app that logged it.
    static let importedKey = "hydrationImported"

    /// Bookkeeping key for the copies other apps made of Aura's drinks in Health, `[sample id: drink key]`
    /// (`ImportedDrinks.counted`).
    static let copiedDrinksKey = "noop.hydrationCopiedDrinks"

    /// Bookkeeping key for the names of the apps behind the imported water of the last day or two, as
    /// `[day: [name]]` JSON. Replaced by each import, so it never holds older days.
    static let importedSourcesKey = "noop.hydrationImportedSources"
    /// The store that key lives in: no view reads it through `@AppStorage`, so a write redraws nothing.
    static let importedSourcesDefaults = UserDefaults.bookkeeping(moving: [])

    static func entriesKey(forDay dayKey: String) -> String { entriesKeyPrefix + dayKey }

    /// The names to show for one day's imported water, from each app's own day sum: the app that logged
    /// most first, one name per app, apps with no water left out.
    static func sourceNames(_ sums: [(name: String, ml: Double)]) -> [String] {
        var byName: [String: Double] = [:]
        for s in sums {
            let name = s.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, s.ml > 0 else { continue }
            byName[name, default: 0] += s.ml
        }
        return byName.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
    }
}

// MARK: - Per-entry model (#798) - individual logged drinks for edit/delete

/// One logged drink: a stable id, the amount (ml) and the wall-clock time it was logged. Local-only;
/// persisted as a JSON array per local day. `Codable`/`Equatable` so the list round-trips through
/// UserDefaults and is unit-testable.
struct HydrationEntry: Identifiable, Equatable, Codable {
    let id: UUID
    var amountMl: Int
    var loggedAt: Date
    /// `HydrationDrink` raw value; nil (every entry before 13 Nov 2026) is plain water.
    var drink: String?

    init(id: UUID = UUID(), amountMl: Int, loggedAt: Date = Date(), drink: String? = nil) {
        self.id = id
        self.amountMl = amountMl
        self.loggedAt = loggedAt
        self.drink = drink == HydrationDrink.water.rawValue ? nil : drink
    }

    var kind: HydrationDrink { drink.flatMap(HydrationDrink.init(rawValue:)) ?? .water }

    /// What this drink counts toward the day's water: its volume times the drink's factor.
    var creditedMl: Double { Double(max(0, amountMl)) * kind.factor }
}

/// The drinks the water screen logs. What each counts for, and the studies behind it: `HydrationEngine.drinkFactors`.
/// Caffeine per ml is a typical brewed value (coffee ~40 mg/100 ml), a starting guess the caffeine card lets the
/// wearer correct.
enum HydrationDrink: String, CaseIterable, Identifiable {
    case water, sparkling, electrolyte, tea, coffee, milk, juice, beer, wine

    var id: String { rawValue }

    var name: String {
        switch self {
        case .water: String(localized: "Water")
        case .sparkling: String(localized: "Sparkling")
        case .electrolyte: String(localized: "Electrolyte")
        case .tea: String(localized: "Tea")
        case .coffee: String(localized: "Coffee")
        case .milk: String(localized: "Milk")
        case .juice: String(localized: "Juice")
        case .beer: String(localized: "Beer")
        case .wine: String(localized: "Wine")
        }
    }

    var factor: Double { HydrationEngine.drinkFactors[rawValue] ?? 1 }

    /// The sizes offered when picking this drink, smallest first.
    var sizes: [Int] {
        switch self {
        case .water, .electrolyte: [150, 250, 330, 500, 750]
        case .sparkling: [250, 330, 500, 750, 1000]
        case .tea: [150, 250, 300, 400, 500]
        case .coffee: [60, 120, 240, 350, 470]
        case .milk, .juice: [150, 200, 250, 330, 500]
        case .beer: [250, 330, 440, 500, 568]
        case .wine: [100, 125, 150, 175, 250]
        }
    }

    var usualSize: Int { sizes[2] }

    /// The log item this drink also writes, so caffeine and alcohol keep working as before.
    var sideItem: String? {
        switch self {
        case .coffee: "coffee"
        case .tea: "tea"
        case .electrolyte: "electrolytes"
        case .beer, .wine: "alcohol"
        default: nil
        }
    }

    var caffeineMgPerMl: Double? { self == .coffee ? 0.4 : nil }
}

/// Pure list operations over the per-day entries (#798). Kept free of persistence/UI so the add / delete /
/// edit / total math is unit-testable in isolation. The day total is ALWAYS the sum of the (clamped to ≥ 0)
/// entry amounts, so deleting or editing an entry can only ever produce a non-negative, self-consistent total.
enum HydrationEntries {
    /// Append a new entry. A non-positive amount is rejected (returns the list unchanged) so a stray 0/negative
    /// can never enter the list, matching `logHydration`'s no-op-on-non-positive contract.
    static func adding(_ entries: [HydrationEntry], amountMl: Int, at date: Date = Date(), drink: String? = nil,
                       id: UUID = UUID()) -> [HydrationEntry] {
        guard amountMl > 0 else { return entries }
        return entries + [HydrationEntry(id: id, amountMl: amountMl, loggedAt: date, drink: drink)]
    }

    /// Remove the entry with `id` (a no-op if absent).
    static func removing(_ entries: [HydrationEntry], id: UUID) -> [HydrationEntry] {
        entries.filter { $0.id != id }
    }

    /// Set an existing entry's amount. A non-positive amount removes the entry (an edit to 0 is a delete),
    /// keeping the list free of zero rows. Unknown ids are ignored.
    static func updating(_ entries: [HydrationEntry], id: UUID, amountMl: Int) -> [HydrationEntry] {
        guard amountMl > 0 else { return removing(entries, id: id) }
        return entries.map { $0.id == id ? HydrationEntry(id: $0.id, amountMl: amountMl, loggedAt: $0.loggedAt, drink: $0.drink) : $0 }
    }

    /// The day total (ml) = what each entry counts toward water (`creditedMl`). Always non-negative.
    static func total(_ entries: [HydrationEntry]) -> Double {
        entries.reduce(0) { $0 + $1.creditedMl }
    }
}

// MARK: - Logging + read seam (Repository extension)

extension Repository {

    /// The total fluid (ml) for a local day (yyyy-MM-dd) as the user should SEE it: what they logged by
    /// hand plus whatever was imported from Apple Health / Health Connect (#949). 0 when neither exists.
    /// Mirrors Android `HydrationStore.total`.
    ///
    /// Everything that DISPLAYS a day figure (Today card, ring, detail) wants this. Everything that
    /// WRITES a hand-logged drink must use `hydrationManualTotal` instead — see there.
    func hydrationTotal(day: String) async -> Double {
        await hydrationManualTotal(day: day) + hydrationImportedTotal(day: day)
    }

    /// Only what the user logged by hand — the row `logHydration` accumulates into.
    ///
    /// The write path MUST read this and not `hydrationTotal`: a quick-add stores `current + amount`, so
    /// reading the combined figure would fold every imported millilitre into the manual row, and the next
    /// sync would then add the imported water on top of the copy it had just made. One tap after an
    /// import would silently double the day, and it would compound on every tap after that.
    func hydrationManualTotal(day: String) async -> Double {
        await metricSeriesValue(key: HydrationStore.key, day: day)
    }

    /// Only what came from the platform health store (#949). Replaced wholesale by each sync.
    func hydrationImportedTotal(day: String) async -> Double {
        await metricSeriesValue(key: HydrationStore.importedKey, day: day)
    }

    /// One day's value for a hydration-source series, or 0 when the row is absent.
    private func metricSeriesValue(key: String, day: String) async -> Double {
        guard let store = await storeHandle() else { return 0 }
        let pts = (try? await store.metricSeries(deviceId: HydrationStore.sourceId,
                                                 key: key, from: day, to: day)) ?? []
        return pts.first?.value ?? 0
    }

    /// Replace the imported-water total for each given local day with the platform's recomputed day sum
    /// (#949). Called by the Apple Health sync; the Android twin is `HydrationStore.setImported`.
    ///
    /// REPLACES rather than adds, which is the whole reason this is idempotent — see `importedKey`. Days
    /// the health store has no water for resolve to 0, so water deleted in the source app disappears here
    /// too instead of lingering as a stale row.
    ///
    /// Only days whose value actually MOVED are written. The caller hands over its whole window (31 days
    /// on iOS) on every sync, and `sync` is driven by six hourly `HKObserverQuery` wakes — so writing it
    /// wholesale meant ~31 upserts plus a `hydrationSeq` bump, repeatedly through the day, to store
    /// numbers that were already there. Thirty of those days are historical and immutable; the usual
    /// honest answer is "nothing changed". One ranged read replaces the write burst.
    ///
    /// A day with NO row and a value of 0 is skipped rather than written, because an absent row already
    /// reads as 0 (`hydrationImportedTotal`). That is what keeps a user with no water in Health from
    /// accumulating a wall of zero rows. A day that HAS a row and is now 0 is still written — that is the
    /// deletion propagating, and it must not be mistaken for the no-op case.
    /// `mirror`: also keep one Timeline row a day with the sum, for a caller that has no drinks to give.
    func setImportedHydration(_ mlByDay: [String: Double], mirror: Bool = true) async {
        guard !mlByDay.isEmpty, let store = await storeHandle() else { return }
        let days = mlByDay.keys.sorted()
        guard let from = days.first, let to = days.last else { return }

        // No `?? []` here: a FAILED read must not look like "there are no rows". If it did, a day whose
        // water was just deleted would resolve to the skip-a-zero case below and its stale non-zero row
        // would survive. Bail instead and let the next sync do it properly — the health store is the
        // source of truth, so nothing is lost by waiting.
        guard let existing = try? await store.metricSeries(deviceId: HydrationStore.sourceId,
                                                           key: HydrationStore.importedKey,
                                                           from: from, to: to) else { return }
        var stored: [String: Double] = [:]
        for p in existing { stored[p.day] = p.value }

        // Return type spelled out rather than inferred: this file is app-target Swift that no CI
        // compiles, so a multi-statement closure leaning on inference is a needless place to be wrong.
        let changed: [MetricPoint] = mlByDay.compactMap { (day, ml) -> MetricPoint? in
            let value = max(0, ml)
            guard let current = stored[day] else {
                // No row yet: only worth creating one if there is actually something to record.
                return value == 0 ? nil : MetricPoint(day: day, key: HydrationStore.importedKey, value: value)
            }
            // Epsilon rather than ==: the same samples re-summed give the same Double, but a value that
            // ever drifted by a float hair would otherwise re-write every sync forever and quietly undo
            // the point of this. Well below a millilitre, so no real change is swallowed.
            guard abs(current - value) > 1e-9 else { return nil }
            return MetricPoint(day: day, key: HydrationStore.importedKey, value: value)
        }
        guard !changed.isEmpty else { return }

        _ = try? await store.upsertMetricSeries(changed, deviceId: HydrationStore.sourceId)
        if mirror { await mirrorImportedWater(Dictionary(uniqueKeysWithValues: changed.map { ($0.day, $0.value) })) }
        // Only on a real change — this bump re-reads the Today card, and firing it on every sync made the
        // card redo its hydration read for nothing. Same reason as logHydration: hydration writes never
        // bump refreshSeq, so the card has no other signal.
        noteHydrationChanged()
    }

    /// The drinks other apps logged on the days `from...to`, each a read-only row of the day log with its time, kind
    /// and app, and each day's sum from the same drinks. A day's older row, the sum on its own, goes. Days outside the
    /// window keep what they have. Rows that did not change are not written again; nothing is written when the log
    /// could not be read.
    func replaceImportedDrinks(_ drinks: [ImportedDrinks.Drink], from: String, to: String) async {
        guard from <= to, let store = await storeHandle(),
              let logged = try? await store.logEntries(deviceId: LogBook.deviceId, items: ["water"], from: from, to: to) else { return }
        let have = logged.filter { LogBook.isImportedWater($0.id) }
        let wanted = drinks.map(LogBook.entry(fromImported:)).filter { $0.day >= from && $0.day <= to }
        let kept = Dictionary(have.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let fresh = wanted.filter { kept[$0.id] != $0 }
        let ids = Set(wanted.map(\.id))
        let gone = have.map(\.id).filter { !ids.contains($0) }
        if !fresh.isEmpty { guard (try? await store.upsertLogEntries(fresh)) != nil else { return } }
        if !gone.isEmpty { _ = try? await store.deleteLogEntries(ids: gone) }
        var sums: [String: Double] = [:]
        var day: String? = from
        while let d = day, d <= to { sums[d] = 0; day = CorrelationEngine.shiftDay(d, by: 1) }
        for row in wanted { sums[row.day, default: 0] += row.amount ?? 0 }
        await setImportedHydration(sums, mirror: false)
        if !fresh.isEmpty || !gone.isEmpty { noteHydrationChanged() }
    }

    /// The drinks other apps logged on `from...to`, by day, oldest first. Empty for a day known only by its sum.
    func importedDrinks(from: String, to: String) async -> [String: [HydrationDay.ImportedDrink]] {
        guard let store = await storeHandle(),
              let rows = try? await store.logEntries(deviceId: LogBook.deviceId, items: ["water"], from: from, to: to) else { return [:] }
        return Dictionary(grouping: rows, by: \.day).compactMapValues { rows in
            let drinks = rows.compactMap(HydrationDay.ImportedDrink.init)
            return drinks.isEmpty ? nil : drinks
        }
    }

    /// Replace the names of the apps behind the imported water with `namesByDay` (the last day or two).
    /// Written only when they changed; a change re-reads the water page even when the day sum stayed.
    func setImportedHydrationSources(_ namesByDay: [String: [String]],
                                     defaults: UserDefaults = HydrationStore.importedSourcesDefaults) {
        let kept = namesByDay.filter { !$0.value.isEmpty }
        guard kept != Self.importedHydrationSources(defaults: defaults) else { return }
        if kept.isEmpty {
            defaults.removeObject(forKey: HydrationStore.importedSourcesKey)
        } else if let data = try? JSONEncoder().encode(kept) {
            defaults.set(data, forKey: HydrationStore.importedSourcesKey)
        }
        noteHydrationChanged()
    }

    /// The names of the apps behind `day`'s imported water, most first; empty when none are known.
    func hydrationImportedSources(day: String, defaults: UserDefaults = HydrationStore.importedSourcesDefaults) -> [String] {
        Self.importedHydrationSources(defaults: defaults)[day] ?? []
    }

    private static func importedHydrationSources(defaults: UserDefaults) -> [String: [String]] {
        guard let data = defaults.data(forKey: HydrationStore.importedSourcesKey),
              let decoded = try? JSONDecoder().decode([String: [String]].self, from: data) else { return [:] }
        return decoded
    }

    /// Water imported over the 7 days up to `day`, in ml: 0 means no other app wrote water to Health lately.
    func hydrationImportedWeek(endingOn day: String) async -> Double {
        guard let end = NoopCycleDay.date(day),
              let start = Calendar.current.date(byAdding: .day, value: -6, to: end),
              let store = await storeHandle() else { return 0 }
        let pts = (try? await store.metricSeries(deviceId: HydrationStore.sourceId, key: HydrationStore.importedKey,
                                                 from: Repository.localDayKey(start), to: day)) ?? []
        return pts.reduce(0) { $0 + $1.value }
    }

    /// Log `amountMl` of fluid for `day` (defaults to today's local day). Adds the amount to the day's
    /// stored total in one statement, so repeated taps accumulate. A non-positive amount is a no-op. Returns
    /// the new day total (ml). Additive by design — each tap is a quick-add, like the WHOOP buttons.
    /// Mirrors Android `HydrationStore.log`.
    @discardableResult
    func logHydration(amountMl: Int, day: String? = nil, at: Date = Date(), drink: HydrationDrink = .water,
                      id: UUID = UUID()) async -> Double {
        // Taps arrive faster than the store answers. Each log reads the day's entry list and writes it back
        // with the new drink, so two in flight would both read the same list and one glass would vanish:
        // run them in order.
        let previous = Self.hydrationLogTail
        let task = Task { @MainActor [weak self] () -> Double in
            _ = await previous?.value
            return await self?.logHydrationNow(amountMl: amountMl, day: day, at: at, drink: drink, id: id) ?? 0
        }
        Self.hydrationLogTail = Task { _ = await task.value }
        return await task.value
    }

    private static var hydrationLogTail: Task<Void, Never>?

    /// Waits for every quick-add already tapped to land, so a change that follows sees them.
    func hydrationLogsSettled() async { await Self.hydrationLogTail?.value }

    private func logHydrationNow(amountMl: Int, day: String?, at: Date, drink: HydrationDrink, id: UUID) async -> Double {
        let dayKey = day ?? NoopCycleDay.day()
        guard amountMl > 0, let store = await storeHandle() else { return await hydrationTotal(day: dayKey) }
        // Adds to the MANUAL row, never the combined figure (#949) — see `hydrationManualTotal`. One additive
        // statement: a read of the day that failed would otherwise count as 0 and this drink would replace it.
        let next: Double
        if let added = try? await store.addToMetricSeries(Double(amountMl) * drink.factor, day: dayKey,
                                                          key: HydrationStore.key, deviceId: HydrationStore.sourceId) {
            next = added
        } else {
            next = await hydrationManualTotal(day: dayKey)
        }
        // #798 - also record the per-entry row so the detail can show, edit and delete this exact drink.
        let entries = HydrationEntries.adding(Self.hydrationEntries(day: dayKey), amountMl: amountMl, at: at, drink: drink.rawValue, id: id)
        Self.writeHydrationEntries(entries, day: dayKey)
        if let added = entries.last { await mirrorWater(added, day: dayKey) }
        HealthIntakeOutbox.mark(.water, id: id.uuidString, day: dayKey)
        // Every drink the wearer logs passes here once; imports do not.
        if abs(at.timeIntervalSinceNow) < 3600 { NoopBiscuitStage.note(.drink(drink, ml: amountMl)) }
        // #989: hydration writes never bump refreshSeq, so tell the Today card directly.
        noteHydrationChanged()
        // `next` is the manual row; callers of this return value display it, so hand back the combined
        // figure (#949). Every in-tree caller discards it and re-reads, but a caller that trusted it
        // would otherwise show a total that drops the imported water.
        return next + (await hydrationImportedTotal(day: dayKey))
    }

    // MARK: - Per-entry edit/delete (#798)

    /// Today (or `day`)'s individual logged drinks, oldest first, as persisted in UserDefaults. Empty when
    /// nothing has been logged that day. Local-only; never synced.
    func hydrationEntries(day: String? = nil) -> [HydrationEntry] {
        Self.hydrationEntries(day: day ?? NoopCycleDay.day())
    }

    /// Delete one logged entry by id, then re-derive the day total from the surviving entries and re-bank it
    /// into `metricSeries` so the ring, Today card and 7-day history all reflect the deletion. Returns the
    /// new day total (ml).
    @discardableResult
    func deleteHydrationEntry(id: UUID, day: String? = nil) async -> Double {
        let dayKey = day ?? NoopCycleDay.day()
        let previous = Self.hydrationEntries(day: dayKey)
        let next = HydrationEntries.removing(previous, id: id)
        Self.writeHydrationEntries(next, day: dayKey)
        await mirrorWaterRemoved(id: id)
        HealthIntakeOutbox.mark(.water, id: id.uuidString, day: dayKey)
        return await rebankHydrationTotal(entries: next, previous: previous, day: dayKey)
    }

    /// Set an existing entry's amount (a non-positive amount deletes it), then re-derive + re-bank the day
    /// total. Returns the new day total (ml). Backs the "edit a logged drink / set a custom size" flow.
    @discardableResult
    func updateHydrationEntry(id: UUID, amountMl: Int, day: String? = nil) async -> Double {
        let dayKey = day ?? NoopCycleDay.day()
        let previous = Self.hydrationEntries(day: dayKey)
        let next = HydrationEntries.updating(previous, id: id, amountMl: amountMl)
        Self.writeHydrationEntries(next, day: dayKey)
        await mirrorWaterEdited(id: id, amountMl: amountMl)
        HealthIntakeOutbox.mark(.water, id: id.uuidString, day: dayKey)
        return await rebankHydrationTotal(entries: next, previous: previous, day: dayKey)
    }

    /// Move a logged drink to another time on its day. The total does not change.
    func retimeHydrationEntry(id: UUID, at: Date, day: String) {
        let next = Self.hydrationEntries(day: day).map {
            $0.id == id ? HydrationEntry(id: $0.id, amountMl: $0.amountMl, loggedAt: at, drink: $0.drink) : $0
        }
        Self.writeHydrationEntries(next, day: day)
        HealthIntakeOutbox.mark(.water, id: id.uuidString, day: day)
    }

    /// Move entries from one day to another, each day's hand-logged total re-banked (`IntakeRefile`).
    func moveHydrationEntries(_ moving: [HydrationEntry], from: String, to: String) async {
        let ids = Set(moving.map(\.id))
        let fromBefore = Self.hydrationEntries(day: from), toBefore = Self.hydrationEntries(day: to)
        let left = fromBefore.filter { !ids.contains($0.id) }
        let joined = (toBefore + moving).sorted { $0.loggedAt < $1.loggedAt }
        Self.writeHydrationEntries(left, day: from)
        Self.writeHydrationEntries(joined, day: to)
        _ = await rebankHydrationTotal(entries: left, previous: fromBefore, day: from)
        _ = await rebankHydrationTotal(entries: joined, previous: toBefore, day: to)
        // Each moved drink's Timeline row moves with it, so deleting the row still finds the drink.
        if let store = await storeHandle(),
           let rows = try? await store.logEntries(deviceId: LogBook.deviceId, ids: moving.map { "water-\($0.id.uuidString)" }),
           !rows.isEmpty {
            _ = try? await store.upsertLogEntries(rows.map { var r = $0; r.day = to; return r })
        }
    }

    /// Re-derive the day total from `entries` and upsert it into `metricSeries` (the canonical total). The
    /// per-entry list is the source of truth for an edited/deleted day; this keeps the rest of the app in sync.
    /// Water banked with no entry behind it (a restored day, whose drinks a backup does not carry) stays:
    /// it is what the stored total held beyond `previous`, the list before this change.
    @discardableResult
    private func rebankHydrationTotal(entries: [HydrationEntry], previous: [HydrationEntry],
                                      day dayKey: String) async -> Double {
        let untracked = max(0, await hydrationManualTotal(day: dayKey) - HydrationEntries.total(previous))
        let total = HydrationEntries.total(entries) + untracked
        if let store = await storeHandle() {
            _ = try? await store.upsertMetricSeries(
                [MetricPoint(day: dayKey, key: HydrationStore.key, value: total)],
                deviceId: HydrationStore.sourceId)
        }
        // #989: edits/deletes funnel through here; tell the Today card directly (see logHydration).
        noteHydrationChanged()
        // The entry list only ever describes hand-logged drinks, so re-deriving from it must not be
        // allowed to erase the imported row — write the manual figure, return the combined one (#949).
        return total + (await hydrationImportedTotal(day: dayKey))
    }

    // MARK: - Entry persistence (UserDefaults JSON, one array per local day)

    fileprivate static func hydrationEntries(day dayKey: String) -> [HydrationEntry] {
        guard let data = UserDefaults.standard.data(forKey: HydrationStore.entriesKey(forDay: dayKey)),
              let decoded = try? JSONDecoder().decode([HydrationEntry].self, from: data) else { return [] }
        return decoded.sorted { $0.loggedAt < $1.loggedAt }
    }

    fileprivate static func writeHydrationEntries(_ entries: [HydrationEntry], day dayKey: String) {
        let key = HydrationStore.entriesKey(forDay: dayKey)
        if entries.isEmpty {
            UserDefaults.standard.removeObject(forKey: key)
        } else if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// The last `days` local-day totals up to and including today, OLDEST first, as (day, ml) pairs — one
    /// entry per calendar day with 0 for days that have no log. Backs the 7-day mini bar history. `days`
    /// is clamped ≥ 1. Mirrors Android `HydrationStore.history` (a single ranged read projected onto the
    /// full day grid so empty days read as 0 rather than vanishing).
    func hydrationHistory(days: Int = 7, now: Date = Date()) async -> [(day: String, value: Double)] {
        let n = max(1, days)
        // Calendar days, not 24-hour steps: a 25-hour daylight-saving day otherwise names one day twice.
        let calendar = Calendar.current
        let today = NoopCycleDay.dayStart(for: now)
        func dayBack(_ k: Int) -> Date { calendar.date(byAdding: .day, value: -k, to: today) ?? today }
        let from = dayBack(n - 1)
        let fromKey = Repository.localDayKey(from)
        let toKey = Repository.localDayKey(today)
        var byDay: [String: Double] = [:]
        if let store = await storeHandle() {
            // Both rows, summed per day (#949) — the bars have to agree with the Today card and the
            // ring, and those read the combined `hydrationTotal`. Reading only the manual key here is
            // what would make an imported day render short.
            for key in [HydrationStore.key, HydrationStore.importedKey] {
                let pts = (try? await store.metricSeries(deviceId: HydrationStore.sourceId,
                                                         key: key,
                                                         from: fromKey, to: toKey)) ?? []
                for p in pts { byDay[p.day, default: 0] += p.value }
            }
        }
        return (0..<n).map { i in
            let key = Repository.localDayKey(dayBack(n - 1 - i))
            return (key, byDay[key] ?? 0)
        }
    }
}
