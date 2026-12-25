import Foundation

/// What each Apple Health write last sent, by its key: a night, a day's vital, a workout. The write-back
/// runs after every strap sync, and used to delete and re-save the last 14 days of sleep, vitals and workouts
/// each time even when nothing had changed, which a tester felt in the battery (flOw, 23 Nov 2026). With
/// this, a pass sends only what is new or changed.
///
/// Once a day a full pass ignores it, so a sample deleted in the Health app, or a write that failed half
/// way, is put right within a day.
struct HealthWriteLedger {
    let defaults: UserDefaults
    let kind: String

    init(kind: String, defaults: UserDefaults = HealthWriteLedger.store) {
        self.kind = kind
        self.defaults = defaults
    }

    private var storeKey: String { "hkWriteLedger.v1.\(kind)" }
    private var stored: [String: String] { defaults.dictionary(forKey: storeKey) as? [String: String] ?? [:] }

    /// Whether `key` needs writing: never written, or written with something else.
    func changed(_ key: String, _ fingerprint: String) -> Bool { stored[key] != fingerprint }

    func wrote(_ key: String) -> Bool { stored[key] != nil }

    /// Remember what was written. Keys outside `keeping` are dropped, so the record stays the size of the
    /// write window instead of growing forever.
    func record(_ written: [String: String], keeping: Set<String>) {
        var next = stored.filter { keeping.contains($0.key) }
        for (k, v) in written { next[k] = v }
        defaults.set(next, forKey: storeKey)
    }

    // MARK: The daily full pass

    static let fullPassKey = "hkWriteLedger.v1.lastFullPass"

    /// A full pass is due when none has run in the last 24 hours.
    static func fullPassDue(now: Date = Date(), defaults: UserDefaults = HealthWriteLedger.store) -> Bool {
        let last = defaults.double(forKey: fullPassKey)
        return last <= 0 || now.timeIntervalSince1970 - last >= 86_400 || now.timeIntervalSince1970 < last
    }

    static func fullPassDone(now: Date = Date(), defaults: UserDefaults = HealthWriteLedger.store) {
        defaults.set(now.timeIntervalSince1970, forKey: fullPassKey)
    }

    // MARK: - Store

    /// Apple Health's bookkeeping: these ledgers and the daily full pass, the read anchors and the heart-rate
    /// write cursor (`HealthKitBridge`).
    static let storeKeyPrefixes = ["hkWriteLedger.v1.", "hkAnchor.v1.", "hkAnchor.v2.", "hkHRWriteCursor.v1."]

    static func isStoreKey(_ key: String) -> Bool {
        storeKeyPrefixes.contains { key.hasPrefix($0) }
    }

    /// Its own store: these keys are written on every Health pass, and a write to `UserDefaults.standard` redraws
    /// every view holding `@AppStorage` (8 Dec 2026).
    static let store = UserDefaults.bookkeeping(movingKeysWhere: isStoreKey)
}
