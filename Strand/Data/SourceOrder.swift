import Foundation

/// Which device each measure comes from . One order for
/// all data, and a measure may keep its own. A day takes each measure from the first device in its order that
/// recorded it, and a partial night falls to the next device. Apple Health is always last: any app can write
/// there, so it is only the last fallback.
///
/// The devices are groups: `strap` (the strap with its imports and its computed rows, one device), `fitbit` (a
/// Fitbit's Google or Apple Health reads and its exports, `Repository.fitbitSources`, one device), each other
/// wearable source (`Repository.historyFillSources`), and Apple Health.
enum SourceOrder {
    /// The measures that can keep their own order. Nights hold everything one night gives (sleep and stages,
    /// HRV, resting HR, skin temperature, and the Charge and Rest scored from them): a night never mixes devices.
    enum Measure: String, CaseIterable, Identifiable {
        case nights, spo2, breathing
        var id: String { rawValue }
    }

    /// How a day's steps, calories and Effort pick their device: the one worn longest that day
    /// (`Repository.dayOwners`), or the first in your order that recorded the day.
    enum DayFigures: String, CaseIterable {
        case wornLongest, order
    }
    nonisolated static let dayFiguresKey = "noop.sources.dayFigures"
    nonisolated static var dayFigures: DayFigures {
        DayFigures(rawValue: UserDefaults.standard.string(forKey: dayFiguresKey) ?? "") ?? .wornLongest
    }

    nonisolated static let strap = "strap"
    nonisolated static let fitbit = "fitbit"

    /// A night shorter than this share of the longest night a device recorded that day is partial. On the owner's
    /// 25 nights both the strap and the Fitbit recorded, the strap's sleep was 0.83 to 1.20 times the Fitbit's
    /// (checked 27 Nov), so a whole night stays above it and a strap that died at 3 am falls below.
    nonisolated static let completeNightShare = 0.75
    private static let globalKey = "noop.sources.order"
    private static func overrideKey(_ measure: Measure) -> String { "noop.sources.order.\(measure.rawValue)" }

    /// Every device in the order Aura uses when you have not set one: the strap, the wearables best first,
    /// Apple Health last.
    nonisolated static var defaultOrder: [String] {
        [strap] + devices(Repository.historyFillSources) + [Repository.appleHealthSource]
    }

    /// `order` kept to known devices, with every missing one added in the default order and Apple Health last. An
    /// order saved while a Fitbit's sources were apart keeps the Fitbit where its first source was.
    nonisolated static func normalized(_ order: [String]?) -> [String] {
        let known = defaultOrder
        var out = devices(order ?? []).filter { known.contains($0) && $0 != Repository.appleHealthSource }
        var seen = Set<String>()
        out = out.filter { seen.insert($0).inserted }
        out += known.filter { !seen.contains($0) && $0 != Repository.appleHealthSource }
        return out + [Repository.appleHealthSource]
    }

    /// `ids` with a Fitbit's sources as one `fitbit`, where the first of them was.
    private nonisolated static func devices(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.map { Repository.fitbitSources.contains($0) ? fitbit : $0 }.filter { seen.insert($0).inserted }
    }

    /// Your order for all data.
    nonisolated static var global: [String] {
        normalized(UserDefaults.standard.stringArray(forKey: globalKey))
    }

    /// A measure's own order, or nil when it follows yours.
    nonisolated static func override(for measure: Measure) -> [String]? {
        UserDefaults.standard.stringArray(forKey: overrideKey(measure)).map(normalized)
    }

    /// The order a measure is read in: its own, else yours.
    nonisolated static func order(for measure: Measure) -> [String] {
        override(for: measure) ?? global
    }

    static func setGlobal(_ order: [String]) {
        UserDefaults.standard.set(normalized(order), forKey: globalKey)
    }

    /// Gives `measure` its own order, or with nil makes it follow yours again.
    static func setOverride(_ order: [String]?, for measure: Measure) {
        if let order {
            UserDefaults.standard.set(normalized(order), forKey: overrideKey(measure))
        } else {
            UserDefaults.standard.removeObject(forKey: overrideKey(measure))
        }
    }

    /// The measure a strap or Apple Health series key belongs to, or nil for one outside the order.
    nonisolated static func measure(forKey key: String) -> Measure? {
        let strapKey = Repository.strapKey(key)
        if Repository.oneDeviceNightKeys.contains(strapKey) { return .nights }
        switch strapKey {
        case "spo2": return .spo2
        case "resp_rate": return .breathing
        default: return nil
        }
    }
}
