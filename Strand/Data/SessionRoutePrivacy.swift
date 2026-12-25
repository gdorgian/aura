import Foundation
import StrandImport

/// What the wearer hid of ONE session's route, on top of Route privacy (`RoutePrivacyStore.rule`), by the session's
/// start time: the session keeps it under another sport name, and `Repository` moves it when the start is edited.
/// One small dictionary, so a backup carries it (`BackupAuraState.keys`).
enum SessionRoutePrivacy {
    typealias Rule = RoutePrivacy.SessionRule

    static let key = "routePrivacy.sessions.v1"

    static func load(startTs: Int, from defaults: UserDefaults = .standard) -> Rule? {
        all(defaults)[String(startTs)].flatMap(Rule.init(rawValue:))
    }

    static func set(_ rule: Rule?, startTs: Int, in defaults: UserDefaults = .standard) {
        var map = all(defaults)
        guard map[String(startTs)] != rule?.rawValue else { return }
        map[String(startTs)] = rule?.rawValue
        if map.isEmpty { defaults.removeObject(forKey: key) } else { defaults.set(map, forKey: key) }
    }

    static func move(from old: Int, to new: Int, in defaults: UserDefaults = .standard) {
        guard old != new, let rule = load(startTs: old, from: defaults) else { return }
        set(rule, startTs: new, in: defaults)
        set(nil, startTs: old, in: defaults)
    }

    /// Two records of one session, or two sessions joined into one: the stricter rule stands.
    static func strictest(_ rules: [Rule?]) -> Rule? {
        rules.contains(.map) ? .map : rules.contains(.ends) ? .ends : nil
    }

    private static func all(_ defaults: UserDefaults) -> [String: String] {
        defaults.dictionary(forKey: key) as? [String: String] ?? [:]
    }
}
