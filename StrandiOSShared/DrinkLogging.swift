#if os(iOS)
import Foundation
import AppIntents

/// Water tracking, on by default (Dec 2026). Off, water leaves Aura: the tab choice, Today's water cards,
/// Nutrition's water, the + sheet's water, the rings, reminders, the Live Activity, the widget, the one-tap
/// buttons, the Apple Health write, the goals and Svea. Drinks already logged stay; turning it on brings it all
/// back. Settings › Look and feel › Water tracking.
public enum NoopHydration {
    static let key = "noop.waterTracking"

    /// The app's read: Settings writes the app's own defaults.
    public static var on: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// The widget's read: the app copies the switch into the app group (`publish`).
    public static var onShared: Bool {
        UserDefaults(suiteName: WidgetSnapshot.suiteName)?.object(forKey: key) as? Bool ?? true
    }

    /// App side: copy the switch into the app group, so the widget process sees it. Writes only on a change.
    public static func publish() {
        guard let group = UserDefaults(suiteName: WidgetSnapshot.suiteName), group.object(forKey: key) as? Bool != on else { return }
        group.set(on, forKey: key)
    }
}

/// One-tap drink logging from outside the app: the Control Center button and the Water widget.
///
/// The intent is compiled into the widget extension so a button can name it, but iOS runs a
/// `LiveActivityIntent` in the app's process, where the app has set `log` (see `DrinkLoggingHook`).
public enum DrinkLogging {
    /// Logs a drink (a `HydrationDrink` raw value) and returns the line to show. A nil amount is the
    /// wearer's usual size. Set as the app starts.
    @MainActor public static var log: ((String, Int?) async -> String)?
}

enum DrinkKind: String, AppEnum {
    case water, sparkling, electrolyte, tea, coffee, milk, juice, beer, wine

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Drink"
    static let caseDisplayRepresentations: [DrinkKind: DisplayRepresentation] = [
        .water: "Water", .sparkling: "Sparkling water", .electrolyte: "Electrolyte drink", .tea: "Tea",
        .coffee: "Coffee", .milk: "Milk", .juice: "Juice", .beer: "Beer", .wine: "Wine",
    ]
}

struct LogDrinkIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Log a Drink"
    static let description = IntentDescription("Logs your usual glass of water, or another drink, without opening Aura.")
    /// Siri, Shortcuts and the Action button use "Log Something", which the app owns; listing this one too
    /// would show the same action twice.
    static let isDiscoverable = false

    @Parameter(title: "Drink", default: .water)
    var drink: DrinkKind

    @Parameter(title: "Millilitres", description: "Leave empty for your usual size.")
    var millilitres: Int?

    init() {}

    init(drink: DrinkKind, millilitres: Int? = nil) {
        self.drink = drink
        self.millilitres = millilitres
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let line = await DrinkLogging.log?(drink.rawValue, millilitres) ?? String(localized: "Open Aura once, then try again.")
        return .result(dialog: IntentDialog(stringLiteral: line))
    }
}
#endif
