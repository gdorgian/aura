import Foundation
import StrandAnalytics
#if os(iOS)
import UIKit
#endif

/// What the app can see of the phone (locked, on charge) and of the wearer's habit, for `BackgroundWorkPolicy`,
/// plus a daily count of the background work, so the strap log shows what it costs. iOS offers no "is anyone
/// using the phone" signal: locked is the honest stand-in. On a phone with no passcode it never reads locked,
/// and the app simply behaves as it did before this.
@MainActor
enum PhoneActivity {
    /// Its own store: these change on every sync and lock, and a write to `UserDefaults.standard` redraws every
    /// view holding `@AppStorage` (7 Dec 2026). The open habit moves over from the standard store once.
    nonisolated private static let store = UserDefaults(suiteName: "noop.bookkeeping") ?? .standard
    private static let modelKey = "noop.openModel"
    private static let lockedAtKey = "noop.phoneLockedAt"
    private static var model: AppOpenModel = (store.data(forKey: modelKey) ?? UserDefaults.standard.data(forKey: modelKey))
        .flatMap { try? JSONDecoder().decode(AppOpenModel.self, from: $0) } ?? AppOpenModel()

    static func start() {
        #if os(iOS)
        PhoneUse.prune()
        UIDevice.current.isBatteryMonitoringEnabled = true
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil, queue: .main) { _ in
            store.set(Date().timeIntervalSince1970, forKey: lockedAtKey)
            PhoneUse.append("lock")
        }
        center.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { _ in
            PhoneUse.append("unlock")
            let lockedAt = store.object(forKey: lockedAtKey) as? Double
            store.removeObject(forKey: lockedAtKey)
            MainActor.assumeIsolated {
                if let lockedAt, Date().timeIntervalSince1970 - lockedAt >= longLockSeconds { onLongLockEnded?() }
            }
        }
        #endif
    }

    /// A first unlock after this long is the closest thing iOS offers to "they just woke up".
    private static let longLockSeconds: TimeInterval = 3 * 3600
    /// Set by the app: the wearer has probably just woken, so last night should be scored now.
    static var onLongLockEnded: (() -> Void)?
    /// Last night is being scored for someone who just woke: it does not wait for the phone to go idle.
    static var nightWanted = false

    static func recordOpen() {
        model.recordOpen(at: Date())
        if let data = try? JSONEncoder().encode(model) { store.set(data, forKey: modelKey) }
    }

    static var nextLikelyOpen: Date? { model.nextLikelyOpen(after: Date()) }
    static var openLikelySoon: Bool { model.openIsLikelySoon(at: Date()) }

    static var locked: Bool {
        !UIApplication.shared.isProtectedDataAvailable
    }

    /// Settings > Battery and heat > Ease off when warm (on unless turned off).
    nonisolated static let easeOffKey = "noop.easeOffWhenWarm"

    /// Heavy background work waits (`BackgroundWorkPolicy`): the phone is hot (thermal state serious or critical)
    /// or in Low Power Mode, unless the wearer turned easing off.
    nonisolated static var hot: Bool {
        guard UserDefaults.standard.object(forKey: easeOffKey) as? Bool ?? true else { return false }
        let state = ProcessInfo.processInfo.thermalState
        return state == .serious || state == .critical || ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    static var charging: Bool {
        let state = UIDevice.current.batteryState
        return state == .charging || state == .full
    }

    /// How long the phone has been locked, or nil while it is not.
    static var lockedFor: TimeInterval? {
        guard locked else { return nil }
        guard let at = store.object(forKey: lockedAtKey) as? Double else { return nil }
        return max(0, Date().timeIntervalSince1970 - at)
    }

    // MARK: Daily cost

    private static let ledgerKey = "noop.backgroundLedger"

    private static func addToLedger(syncs: Int = 0, rescores: Int = 0, cpu: Double = 0, job: String? = nil) {
        let day = Repository.localDayKey(Date())
        var ledger = store.dictionary(forKey: ledgerKey) ?? [:]
        if ledger["day"] as? String != day { ledger = ["day": day] }
        ledger["syncs"] = (ledger["syncs"] as? Int ?? 0) + syncs
        ledger["rescores"] = (ledger["rescores"] as? Int ?? 0) + rescores
        ledger["cpu"] = (ledger["cpu"] as? Double ?? 0) + (job == nil ? cpu : 0)
        if let job {
            ledger["\(job).cpu"] = (ledger["\(job).cpu"] as? Double ?? 0) + cpu
            ledger["\(job).count"] = (ledger["\(job).count"] as? Int ?? 0) + 1
        }
        store.set(ledger, forKey: ledgerKey)
    }

    static func countSync() { addToLedger(syncs: 1) }
    static func countRescore(cpuSeconds: Double?) {
        nightWanted = false
        addToLedger(rescores: 1, cpu: cpuSeconds ?? 0)
    }

    /// Times one piece of work by the processor time the app used while it ran, for Settings > Battery and
    /// heat. Process-wide, so overlapping work is counted in both: an estimate, and the page says so.
    static func timeWork<T>(_ job: String, _ work: () async -> T) async -> T {
        let start = RescoreBackgroundScheduler.processCPUSeconds()
        let result = await work()
        let used = RescoreBackgroundScheduler.processCPUSeconds().flatMap { end in start.map { end - $0 } } ?? 0
        addToLedger(cpu: max(0, used), job: job)
        return result
    }

    /// Today's ledger (empty once the day has turned), for Settings > Battery and heat.
    static var todayLedger: [String: Any] {
        let ledger = store.dictionary(forKey: ledgerKey) ?? [:]
        return ledger["day"] as? String == Repository.localDayKey(Date()) ? ledger : [:]
    }

    /// One line for the strap log.
    static var ledgerLine: String {
        let ledger = store.dictionary(forKey: ledgerKey) ?? [:]
        return String(format: "Work today: %d syncs, %d re-scores, %.0f s CPU", ledger["syncs"] as? Int ?? 0,
                      ledger["rescores"] as? Int ?? 0, ledger["cpu"] as? Double ?? 0)
    }
}
