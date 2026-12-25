#if os(iOS)
import Foundation
import HealthKit
import StrandAnalytics
import StrandImport
import WhoopStore

/// The night's beat-to-beat data for Apple Health, so other apps can work with it: the heartbeat series (iOS 13)
/// and, on iOS 27, the night's HRV under Health's own RMSSD type. Both belong to one switch, off until the wearer
/// turns it on; that tap is the only place Health is asked for them.
extension HealthKitBridge {
    static let beatsOnKey = "noop.healthBeats"
    static var beatsOn: Bool { UserDefaults.standard.bool(forKey: beatsOnKey) }

    /// The RMSSD type, where this iOS has it.
    static var rmssdId: HKQuantityTypeIdentifier? {
        if #available(iOS 27.0, *) { .heartRateVariabilityRMSSD } else { nil }
    }

    private static var beatTypes: Set<HKSampleType> {
        var out: Set<HKSampleType> = [HKSeriesType.heartbeat()]
        if let id = rmssdId, let type = HKQuantityType.quantityType(forIdentifier: id) { out.insert(type) }
        return out
    }

    /// Asks Health for the kinds and turns the switch on. False when it allowed none; the switch then stays off.
    func turnOnBeats() async -> Bool {
        guard auth == .authorized else { return false }
        do { try await store.requestAuthorization(toShare: Self.beatTypes, read: []) } catch { return false }
        guard Self.beatTypes.contains(where: { store.authorizationStatus(for: $0) == .sharingAuthorized }) else { return false }
        UserDefaults.standard.setIfChanged(true, forKey: Self.beatsOnKey)
        await writeBackAfterNewData()
        return true
    }

    /// Nights older than this are not sent: a night is about 30,000 beats.
    private static let beatDays = 3

    /// Writes the heartbeats of the last closed nights, each night once, and again when its times change. `nights`:
    /// the spans the sleep write exports, by the night's own key.
    func writeHeartbeats(nights: [(key: Int, from: Int, to: Int)], device: HKDevice?, repo: Repository, now: Date) async throws -> Int {
        let type = HKSeriesType.heartbeat()
        guard Self.beatsOn, store.authorizationStatus(for: type) == .sharingAuthorized else { return 0 }
        let recent = nights.filter { $0.to >= Int(now.timeIntervalSince1970) - Self.beatDays * 86_400 }
        let ledger = HealthWriteLedger(kind: "beats")
        var written: [String: String] = [:]
        let window = Set(recent.map { "\($0.key)" })
        var saved = 0
        defer { if !written.isEmpty { ledger.record(written, keeping: window) } }
        for night in recent where ledger.changed("\(night.key)", "\(night.from)-\(night.to)") {
            let intervals = await repo.rrIntervals(from: night.from, to: night.to, limit: StreamReadCap.rr)
            let runs = HeartbeatSeries.runs(intervals.map { (ts: $0.ts, ms: $0.rrMs) }, most: Int(HKHeartbeatSeriesBuilder.maximumCount))
            // A night with no beats yet may get them at the next sync.
            guard !runs.isEmpty else { continue }
            let key = "noop:beats:\(night.key)"
            let mine = NSCompoundPredicate(andPredicateWithSubpredicates: [
                HKQuery.predicateForObjects(from: HKSource.default()),
                HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [key]),
            ])
            try await Self.replaceBeats(runs, mine: mine, type: type, key: key, device: device, in: store)
            written["\(night.key)"] = "\(night.from)-\(night.to)"
            saved += runs.reduce(0) { $0 + $1.beats.count }
        }
        return saved
    }

    /// Off the main thread: Health takes one beat at a time.
    nonisolated private static func replaceBeats(_ runs: [HeartbeatSeries.Run], mine: NSPredicate, type: HKSeriesType, key: String,
                                                 device: HKDevice?, in store: HKHealthStore) async throws {
        do { _ = try await store.deleteObjects(of: type, predicate: mine) }
        catch let error as HKError where error.code == .errorNoData {}
        do {
            for run in runs {
                let builder = HKHeartbeatSeriesBuilder(healthStore: store, device: device, start: Date(timeIntervalSince1970: run.start))
                do {
                    for beat in run.beats { try await builder.addHeartbeat(at: beat.at, precededByGap: beat.gap) }
                    try await builder.addMetadata([HKMetadataKeyExternalUUID: key, originMetadataKey: originMetadataValue])
                    _ = try await builder.finishSeries()
                } catch {
                    builder.discard()
                    throw error
                }
            }
        } catch {
            // Half a night is not left behind.
            _ = try? await store.deleteObjects(of: type, predicate: mine)
            throw error
        }
    }
}
#endif
