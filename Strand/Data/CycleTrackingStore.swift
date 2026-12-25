import Foundation
import StrandAnalytics
import WhoopStore

// MARK: - Menstrual cycle tracker storage
//
// A logged period start is one value-1 metricSeries point under the dedicated local source
// `noop-cycle`. The source is intentionally separate from strap/import/computed ids so an import or
// re-analysis cannot overwrite sensitive user-entered history. This is the byte-parity twin of Android
// `CycleTrackingStore`: same source id, key, value, local ISO day, ordering, and real-delete semantics.
// No schema change is needed and no data leaves the device.

enum CycleTrackingStore {
    static let sourceId = "noop-cycle"
    static let periodStartKey = "period_start"
    static let loggedValue = 1.0
    static let earliestDay = "0000-01-01"
    static let latestDay = "9999-12-31"
}

extension Repository {

    /// Period-start days in `from...to`, oldest first: the first day of each period in the cycle log
    /// (`CycleLog`, Aura's own and Health's), and the starts an older build kept here. A value gate makes reads
    /// forward-compatible if another cycle event kind is ever projected into this source.
    func periodStarts(from: String = CycleTrackingStore.earliestDay,
                      to: String = CycleTrackingStore.latestDay) async -> [String] {
        await cyclePeriods().map(\.start).filter { $0 >= from && $0 <= to }
    }

    /// Every period, oldest first, from the cycle log and the older starts.
    func cyclePeriods(rows: [LogEntryRow]? = nil) async -> [CycleTracking.Period] {
        guard let store = await storeHandle() else { return [] }
        let legacy = ((try? await store.metricSeries(deviceId: CycleTrackingStore.sourceId,
                                                     key: CycleTrackingStore.periodStartKey,
                                                     from: CycleTrackingStore.earliestDay,
                                                     to: CycleTrackingStore.latestDay)) ?? [])
            .filter { $0.value >= CycleTrackingStore.loggedValue }.map(\.day)
        let logged: [LogEntryRow]
        if let rows { logged = rows } else { logged = await cycleRows() }
        return CycleTracking.periods(bleeding: CycleLog.bleeding(logged), starts: legacy)
    }
}
