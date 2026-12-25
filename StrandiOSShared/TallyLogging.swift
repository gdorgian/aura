#if os(iOS)
import Foundation
import AppIntents

/// One-tap Tally logging from the widget and Control Center. The intent is compiled into the widget extension so
/// a button can name it, but iOS runs a `LiveActivityIntent` in the app's process, where the app has set `log`
/// (`TallyLoggingHook`).
public enum TallyLogging {
    /// Logs a set: the move's key, the amount, the revision of the counts the button was drawn with (nil from
    /// Control Center). Returns the line to show.
    @MainActor public static var log: ((String, Int, Int?) async -> String)?

    /// What one tap of a "+10" adds: ten reps, or thirty seconds of a hold.
    public static func step(seconds: Bool) -> Int { seconds ? 30 : 10 }
}

/// The moves a Control Center button can be set to. The raw values are `Tally.Exercise` keys, which the widget
/// extension does not compile (`TallyTests` keeps the two lists the same).
enum TallyMove: String, AppEnum, CaseIterable {
    case pushups, pullups, squats, dips, chinups, lunges, situps, burpees, plank

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Exercise"
    static let caseDisplayRepresentations: [TallyMove: DisplayRepresentation] = [
        .pushups: "Push-ups", .pullups: "Pull-ups", .squats: "Squats", .dips: "Dips", .chinups: "Chin-ups",
        .lunges: "Lunges", .situps: "Sit-ups", .burpees: "Burpees", .plank: "Planks",
    ]

    var name: String {
        switch self {
        case .pushups: String(localized: "Push-ups")
        case .pullups: String(localized: "Pull-ups")
        case .squats: String(localized: "Squats")
        case .dips: String(localized: "Dips")
        case .chinups: String(localized: "Chin-ups")
        case .lunges: String(localized: "Lunges")
        case .situps: String(localized: "Sit-ups")
        case .burpees: String(localized: "Burpees")
        case .plank: String(localized: "Planks")
        }
    }

    var step: Int { TallyLogging.step(seconds: self == .plank) }
}

struct LogTallyIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Log a Tally Set"
    static let description = IntentDescription("Logs ten more reps without opening Aura.")
    /// Siri, Shortcuts and the Action button use "Log Something", which asks for the count.
    static let isDiscoverable = false

    @Parameter(title: "Exercise")
    var exercise: String

    @Parameter(title: "Amount")
    var amount: Int

    @Parameter(title: "Revision")
    var revision: Int?

    init() {}

    init(exercise: String, amount: Int, revision: Int? = nil) {
        self.exercise = exercise
        self.amount = amount
        self.revision = revision
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let line = await TallyLogging.log?(exercise, amount, revision) ?? String(localized: "Open Aura once, then try again.")
        return .result(dialog: IntentDialog(stringLiteral: line))
    }
}
#endif
