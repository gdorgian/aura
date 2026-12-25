#if os(iOS)
import Foundation
import HealthKit

/// Apple Watch ECGs read from Apple Health, for a side-by-side with the strap's readings. Read only: Aura
/// never writes an ECG to Health and stores none of these. Access is asked the first time the wearer opens
/// a comparison, on its own, so nobody else sees a Health sheet for it.
struct AppleWatchEcg: Identifiable, Sendable {
    let id: UUID
    let start: Date
    /// Apple's own classification, in plain words.
    let appleResult: String
    let averageHeartRate: Int?
    /// Lead-I-like voltages in microvolts, brought onto a 100 Hz grid like the strap's.
    let samples100Hz: [Double]

    static let store = HKHealthStore()

    /// Ask for read access to ECGs. iOS never says whether reading was allowed, so an empty list
    /// afterwards means "none" or "not allowed".
    static func requestAccess() async -> Bool {
        guard HKHealthStore.isHealthDataAvailable(), HealthKitBridge.hasHealthKitEntitlement else { return false }
        do {
            try await store.requestAuthorization(toShare: [], read: [HKObjectType.electrocardiogramType()])
            return true
        } catch {
            return false
        }
    }

    /// The Apple Watch ECG nearest `date`, within `window` either side, with its voltages.
    static func nearest(to date: Date, within window: TimeInterval = 7 * 86_400) async -> AppleWatchEcg? {
        let predicate = HKQuery.predicateForSamples(withStart: date.addingTimeInterval(-window),
                                                    end: date.addingTimeInterval(window))
        let samples: [HKElectrocardiogram] = await withCheckedContinuation { cont in
            let q = HKSampleQuery(sampleType: HKObjectType.electrocardiogramType(), predicate: predicate,
                                  limit: 50, sortDescriptors: nil) { _, results, _ in
                cont.resume(returning: (results as? [HKElectrocardiogram]) ?? [])
            }
            store.execute(q)
        }
        guard let ecg = samples.min(by: { abs($0.startDate.timeIntervalSince(date)) < abs($1.startDate.timeIntervalSince(date)) })
        else { return nil }
        let volts = await voltages(of: ecg)
        let hz = ecg.samplingFrequency?.doubleValue(for: .hertz()) ?? 512
        return AppleWatchEcg(id: ecg.uuid, start: ecg.startDate, appleResult: words(ecg.classification),
                             averageHeartRate: ecg.averageHeartRate.map {
                                 Int($0.doubleValue(for: HKUnit.count().unitDivided(by: .minute())).rounded())
                             },
                             samples100Hz: resample(volts, from: hz))
    }

    private static func voltages(of ecg: HKElectrocardiogram) async -> [Double] {
        await withCheckedContinuation { cont in
            var out: [Double] = []
            let q = HKElectrocardiogramQuery(ecg) { _, result in
                switch result {
                case .measurement(let m):
                    if let v = m.quantity(for: .appleWatchSimilarToLeadI)?.doubleValue(for: .voltUnit(with: .micro)) {
                        out.append(v)
                    }
                case .done, .error:
                    cont.resume(returning: out)
                @unknown default:
                    cont.resume(returning: out)
                }
            }
            store.execute(q)
        }
    }

    /// Average over one 100 Hz period, then linear resample: the same steps `Tools/EcgCheck` uses.
    static func resample(_ x: [Double], from hz: Double) -> [Double] {
        guard hz > 100, x.count > 2 else { return x }
        let ratio = hz / 100
        let w = max(1, Int(ratio.rounded()))
        var smooth = [Double](repeating: 0, count: x.count)
        var sum = 0.0
        for i in x.indices {
            sum += x[i]
            if i >= w { sum -= x[i - w] }
            smooth[i] = sum / Double(min(i + 1, w))
        }
        let shift = Double(w - 1) / 2
        let n = Int(Double(x.count) / ratio)
        return (0..<n).map { k in
            let pos = Double(k) * ratio + shift
            let j = min(x.count - 2, Int(pos))
            let f = pos - Double(j)
            return smooth[j] * (1 - f) + smooth[j + 1] * f
        }
    }

    private static func words(_ c: HKElectrocardiogram.Classification) -> String {
        switch c {
        case .sinusRhythm: return String(localized: "Sinus rhythm")
        case .atrialFibrillation: return String(localized: "Atrial fibrillation")
        case .inconclusiveLowHeartRate: return String(localized: "Inconclusive, low heart rate")
        case .inconclusiveHighHeartRate: return String(localized: "Inconclusive, high heart rate")
        case .inconclusivePoorReading: return String(localized: "Inconclusive, poor recording")
        case .inconclusiveOther: return String(localized: "Inconclusive")
        case .unrecognized, .notSet: return String(localized: "No result")
        @unknown default: return String(localized: "No result")
        }
    }
}
#endif
