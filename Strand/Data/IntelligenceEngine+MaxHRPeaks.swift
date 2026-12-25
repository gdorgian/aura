import Foundation
import WhoopProtocol
import WhoopStore
import StrandAnalytics

// Banks each day's highest workout heart rate held for five consecutive samples while a device's raw trace
// exists, and reads the level two days reached (`MaxHeartRate.measuredLevels`), so the maximum follows what
// was measured instead of staying on the age formula. After DX23876/noop (#2438).
//
// Every paired device counts, each on its own trace and its own two days, and the highest level is used. A
// Fitbit and imported exports are left out: they hold one reading a minute, which the five-sample rule cannot
// check, and a Fitbit peak held for two or three minutes still read well above a strap worn beside it.
extension IntelligenceEngine {
    static let workoutPeakKey = "hr_peak_workout_5s"

    static func measuredMaxHRLevels(repo: Repository, store: WhoopStore, strapId: String, pairedIds: [String],
                                    computedId: String, age: Double, maxDays: Int, now: Int,
                                    tzOffset: Int) async -> [String: MaxHeartRate.Level] {
        let newest = AnalyticsEngine.dayString(now, offsetSec: tzOffset)
        let start = CorrelationEngine.shiftDay(newest, by: -400) ?? newest
        var devices: [(id: String, key: String, banked: [MetricPoint])] = []
        for id in [strapId] + Set(pairedIds).subtracting([strapId]).sorted() {
            let key = id == strapId ? workoutPeakKey : workoutPeakKey + "." + id
            let banked = (try? await store.metricSeries(deviceId: computedId, key: key, from: start, to: newest)) ?? []
            if id != strapId, banked.isEmpty,
               (try? await store.hasHrInWindow(deviceId: id, from: now - 400 * 86_400, to: now)) != true { continue }
            devices.append((id, key, banked))
        }
        // A device's first run reads everything still retained; later runs only the days being scored.
        func firstRead(_ banked: [MetricPoint]) -> Int { now - (banked.isEmpty ? 400 : maxDays + 2) * 86_400 }
        let from = devices.map { firstRead($0.banked) }.min() ?? now
        let rows = await repo.workoutRows(days: (now - from) / 86_400).filter { $0.startTs >= from && $0.endTs > $0.startTs }
        let window = (0..<maxDays + 2).compactMap { CorrelationEngine.shiftDay(newest, by: -$0) }
        var perDevice: [[String: MaxHeartRate.Level]] = []
        for device in devices {
            let deviceFrom = firstRead(device.banked)
            var peaks: [String: Double] = [:]
            for row in rows where row.startTs >= deviceFrom {
                guard let trace = try? await store.hrSamples(deviceId: device.id, from: row.startTs,
                                                             to: row.endTs - 1, limit: 100_000),
                      let peak = StrainScorer.sustainedPeak(trace) else { continue }
                let day = AnalyticsEngine.dayString(row.startTs, offsetSec: tzOffset)
                peaks[day] = max(peaks[day] ?? 0, peak)
            }
            // A second device with no peak yet banks a zero, which confirms nothing, so its whole history is
            // not read again on every pass.
            if peaks.isEmpty, device.banked.isEmpty, device.id != strapId { peaks[newest] = 0 }
            if !peaks.isEmpty {
                _ = try? await store.upsertMetricSeries(peaks.map { MetricPoint(day: $0.key, key: device.key, value: $0.value) },
                                                        deviceId: computedId)
            }
            var all = Dictionary(device.banked.map { ($0.day, $0.value) }, uniquingKeysWith: max)
            all.merge(peaks) { _, fresh in fresh }
            perDevice.append(MaxHeartRate.measuredLevels(days: window, peaks: all, age: age))
        }
        let levels = MaxHeartRate.highest(perDevice)
        if let latest = levels[newest] {
            UserDefaults.standard.setIfChanged(latest.stored, forKey: MaxHeartRate.measuredLevelKey)
        } else {
            UserDefaults.standard.removeIfPresent(forKey: MaxHeartRate.measuredLevelKey)
        }
        return levels
    }
}
