#if os(iOS)
import UIKit
import WhoopStore

/// What adding a backup to a record that holds data brings back besides rows. Goals, the streak and chests
/// are joined with this phone's; settings and page layouts come from the backup only where this phone still
/// has its defaults, so a change made here stays.
enum BackupMergeSettings {

    static func apply(_ settingsJSON: Data, to defaults: UserDefaults) {
        let backup = BackupSettings.decode(settingsJSON)
        applySettings(backup, to: defaults)
        if let joined = backup["journal.customBehaviors"] as? String {
            addJournalBehaviours(joined.split(separator: "\n").map(String.init), to: defaults)
        }
        if let aura = backup[BackupAuraState.canonicalKey] as? String {
            applyAura(BackupAuraState.decode(aura), to: defaults)
        }
    }

    // MARK: Profile and display settings

    /// What a fresh install holds without the wearer choosing anything (`ProfileStore`).
    private static let factory: [String: AnyHashable] = [
        "profile.age": 30, "profile.sex": "male", "profile.weightKg": 75.0, "profile.heightCm": 178.0,
        "profile.waistCm": 0.0, "profile.hrMax": 0, "profile.zoneMode": "auto",
    ]

    private static func applySettings(_ backup: [String: Any], to defaults: UserDefaults) {
        BackupSettings.apply(backup.filter { canonical, _ in backupWins(canonical, in: defaults) }, to: defaults)
    }

    /// Whether the backup's value for a canonical setting is taken: only where this phone still has its default.
    /// The restore preview (`BackupRestorePreview`) asks the same, so what it says is what Add does.
    static func backupWins(_ canonical: String, in defaults: UserDefaults) -> Bool {
        guard let key = BackupSettings.appleDefaultsKey[canonical] else { return false }
        guard let here = defaults.object(forKey: key) as? AnyHashable else { return true }
        let registered = defaults.volatileDomain(forName: UserDefaults.registrationDomain)
        return here == factory[canonical] || here == registered[key] as? AnyHashable || here == "" as AnyHashable
    }

    /// The backup's own journal behaviours that this phone does not have are added to its catalogue.
    private static func addJournalBehaviours(_ names: [String], to defaults: UserDefaults) {
        guard let blob = defaults.data(forKey: JournalCatalogBackupKeys.items),
              var items = try? JSONDecoder().decode([JournalCatalogItem].self, from: blob) else {
            let here = defaults.stringArray(forKey: JournalCatalogBackupKeys.legacyCustom) ?? []
            defaults.set(here + names.filter { !here.contains($0) }, forKey: JournalCatalogBackupKeys.legacyCustom)
            return
        }
        let known = Set(items.map(\.canonical))
        var next = (items.map(\.sortIndex).max() ?? -1) + 1
        for name in names where !name.isEmpty && !known.contains(name) {
            items.append(JournalCatalogItem(canonical: name, displayName: nil, kind: .bool, group: .other,
                                            sortIndex: next, hidden: false, custom: true))
            next += 1
        }
        if let data = try? JSONEncoder().encode(items) { defaults.set(data, forKey: JournalCatalogBackupKeys.items) }
    }

    // MARK: Aura's own records

    private static func applyAura(_ backup: [String: Any], to defaults: UserDefaults) {
        // The theme comes only onto a phone still in Aura whose Today was never arranged, with what goes with it.
        let takesTheme = defaults.object(forKey: NoopPageLayout.orderKey("today")) == nil
            && (defaults.string(forKey: NoopTheme.key) ?? NoopHeroFamily.noop.rawValue) == NoopHeroFamily.noop.rawValue
        // A page's order, what it has seen and its version travel together, and only onto a page this
        // phone never rearranged.
        let pages = Set(BackupAuraState.pageLayoutKeys.map { $0.split(separator: ".").prefix(3).joined(separator: ".") })
        for page in pages where defaults.object(forKey: page) == nil && backup[page] != nil {
            for key in [page, page + ".known", page + ".version"] {
                if let value = backup[key] { defaults.set(value, forKey: key) }
            }
        }
        if takesTheme, backup[NoopTheme.key] == nil, let today = NoopPageLayout.savedOrder("today", in: defaults) {
            // A backup from before the theme had a value of its own: its Today says which it was.
            defaults.set(NoopTheme.family(ofToday: today).rawValue, forKey: NoopTheme.key)
        }
        let pageKeys = Set(BackupAuraState.pageLayoutKeys)
        let ownJournal = defaults.object(forKey: NoopJournalPrefs.enabledKey) != nil
        for key in BackupAuraState.keys where !pageKeys.contains(key) {
            guard let theirs = backup[key] else { continue }
            let ours = defaults.object(forKey: key)
            switch key {
            case NoopGoalsStore.storageKey:
                if let data = theirs as? Data,
                   let joined = NoopGoalsStore.merged(phone: ours as? Data, backup: data) {
                    defaults.set(joined, forKey: key)
                }
            // What was already celebrated or shown on either side is not played again.
            case NoopGoalsStore.celebratedStorageKey:
                defaults.set(max(theirs as? Int ?? 0, ours as? Int ?? 0), forKey: key)
            case NoopGoalsStore.seenStreakStorageKey:
                if let count = theirs as? Int, count >= ours as? Int ?? 0 {
                    defaults.set(count, forKey: key)
                    defaults.set(backup[NoopGoalsStore.seenDayStorageKey], forKey: NoopGoalsStore.seenDayStorageKey)
                }
            // Says how the journal's list was made, so it comes only with that list.
            case NoopJournalPrefs.ownOrderKey where ownJournal:
                break
            case let k where BackupAuraState.themeKeys.contains(k):
                if takesTheme { defaults.set(theirs, forKey: key) }
            case NoopGoalsStore.seenDayStorageKey:
                break   // goes with the count above
            case NoopGoalsStore.presentedStorageKey:
                let here = ours as? [String] ?? []
                defaults.set(here + (theirs as? [String] ?? []).filter { !here.contains($0) }, forKey: key)
            case NoopGoalsStore.goalMarksStorageKey:
                let here = ours as? [String: String] ?? [:]
                defaults.set(here.merging(theirs as? [String: String] ?? [:]) { mine, _ in mine }, forKey: key)
            case SessionRoutePrivacy.key:
                let here = ours as? [String: String] ?? [:]
                defaults.set(here.merging(theirs as? [String: String] ?? [:]) { mine, _ in mine }, forKey: key)
            case RoutePrivacyStore.placesKey:
                // Every place hidden on either side stays hidden.
                if let data = theirs as? Data, let joined = RoutePrivacyStore.mergedPlaces(phone: ours as? Data, backup: data) {
                    defaults.set(joined, forKey: key)
                }
            case AuraRoomStore.key:
                if let data = theirs as? Data, let merged = AuraRoomStore.merged(phone: ours as? Data, backup: data) {
                    defaults.set(merged, forKey: key)
                }
            case NoopProgressStore.trophiesKey:
                if let data = theirs as? Data, let joined = NoopProgressStore.mergedTrophies(phone: ours as? Data, backup: data) {
                    defaults.set(joined, forKey: key)
                }
            case NoopProgressStore.progressKey:
                if let data = theirs as? Data, let joined = NoopProgressStore.mergedProgress(phone: ours as? Data, backup: data) {
                    defaults.set(joined, forKey: key)
                }
            case TrophyHistoryLog.key:
                if let data = theirs as? Data, let joined = TrophyHistoryLog.merged(phone: ours as? Data, backup: data) {
                    defaults.set(joined, forKey: key)
                }
            case YearBarRecord.key:
                if let data = theirs as? Data, let joined = YearBarRecord.merged(phone: ours as? Data, backup: data) {
                    defaults.set(joined, forKey: key)
                }
            case "noop.chest.scenesOpened":
                defaults.set(max(theirs as? Int ?? 0, ours as? Int ?? 0), forKey: key)
            case AppIconRecord.key:
                // "" is the default icon: only then does the backup's take its place.
                if (ours as? String ?? "").isEmpty, let name = theirs as? String, !name.isEmpty {
                    defaults.set(name, forKey: key)
                    AppIconRecord.restored(in: defaults)
                }
            default:
                if ours == nil { defaults.set(theirs, forKey: key) }
            }
        }
    }
}

/// The app icon is held by iOS alone, so its name is kept beside Aura's records for backups to carry. After a
/// restore or merge brings one, the next launch puts it on.
enum AppIconRecord {
    static let key = "noop.appIcon"
    /// Set while a brought-back icon still waits for the next launch. Never backed up.
    private static let pendingKey = "noop.appIcon.pending"
    @MainActor private static var checked = false

    static func restored(in defaults: UserDefaults) {
        if !(defaults.string(forKey: key) ?? "").isEmpty { defaults.set(true, forKey: pendingKey) }
    }

    /// Remembers an icon the wearer picked; nil is the default.
    static func chose(_ name: String?, in defaults: UserDefaults = .standard) {
        defaults.setIfChanged(name ?? "", forKey: key)
        defaults.removeIfPresent(forKey: pendingKey)
    }

    /// The icon to put on: the brought-back one, only over the default icon and only if it is the wearer's.
    static func toApply(wanted: String?, current: String?, owned: [String]) -> String? {
        guard current == nil, let wanted, !wanted.isEmpty,
              NoopAppIconChoice.available(owned: owned).contains(where: { $0.alternateIconName == wanted })
        else { return nil }
        return wanted
    }

    /// Once per launch: puts a brought-back icon on, or else notes the one iOS shows.
    @MainActor static func atLaunch(defaults: UserDefaults = .standard) {
        // Not in the process that did the restore: it still holds the old unlocks.
        guard !checked, !LiveStoreReplacement.landed else { return }
        checked = true
        let current = UIApplication.shared.alternateIconName
        guard defaults.bool(forKey: pendingKey),
              let name = toApply(wanted: defaults.string(forKey: key), current: current,
                                 owned: NoopGoalsStore.shared.owned) else {
            return chose(current, in: defaults)
        }
        // iOS refuses the change while the app is still coming up; a failure waits for the next launch.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            UIApplication.shared.setAlternateIconName(name) { error in
                if error == nil { chose(name, in: defaults) }
            }
        }
    }
}
#endif
