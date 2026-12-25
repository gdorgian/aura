import Foundation

/// Every write to `UserDefaults.standard` posts a change, even when the value is the same or the key was
/// never there, and SwiftUI then redraws every view holding any `@AppStorage`, whatever key it reads
/// (measured 7 Dec 2026: an unrelated key redrew the shell and Today). Writers that may repeat a value use these.
extension UserDefaults {
    /// Writes only when the stored value differs; nil removes.
    func setIfChanged(_ value: Any?, forKey key: String) {
        guard let value else { return removeIfPresent(forKey: key) }
        if let old = object(forKey: key) as? NSObject, old.isEqual(value) { return }
        set(value, forKey: key)
    }

    /// Removes only a key that is there.
    func removeIfPresent(forKey key: String) {
        if object(forKey: key) != nil { removeObject(forKey: key) }
    }
}

extension UserDefaults {
    static let bookkeepingSuite = "noop.bookkeeping"
    /// nil when the suite cannot open.
    private static let bookkeepingStore = UserDefaults(suiteName: bookkeepingSuite)

    /// The store for values the app writes often and no view reads: a write here redraws nothing. `keys` found
    /// in the standard store move over once and are then removed there, so no stale copy stays behind. Nothing
    /// is removed when the suite cannot open, because the standard store is then the only copy. The suite's own
    /// domain is checked, not `object(forKey:)`, which may also search the app's domain.
    static func bookkeeping(moving keys: [String]) -> UserDefaults {
        guard let store = bookkeepingStore else { return .standard }
        let own = store.persistentDomain(forName: bookkeepingSuite) ?? [:]
        for key in keys {
            guard let value = standard.object(forKey: key) else { continue }
            if own[key] == nil { store.set(value, forKey: key) }
            standard.removeObject(forKey: key)
        }
        return store
    }

    /// The same, for families of keys known only by their start.
    static func bookkeeping(movingKeysWhere isOwn: (String) -> Bool) -> UserDefaults {
        bookkeeping(moving: standard.dictionaryRepresentation().keys.filter(isOwn))
    }

    /// Erase all local data: everything in the bookkeeping store goes with the settings.
    static func clearBookkeeping() {
        bookkeepingStore?.removePersistentDomain(forName: bookkeepingSuite)
    }
}
