#if os(iOS)
import Foundation
import AppIntents
import WidgetKit

/// Taking a supplement from the Stacks widget. The intent is compiled into the widget extension so a capsule
/// can name it, but iOS runs a `LiveActivityIntent` in the app's process, where the app has set `toggle`
/// (`StacksLoggingHook`): it logs or un-logs the dose as the Stacks card does, then republishes the widgets.
public enum StacksLogging {
    @MainActor public static var toggle: ((String) async -> Void)?

    /// Flips the capsule in the widgets' copy at once, so it lies down (or stands up) on the tap, before the app
    /// has opened its database to log it (the widget lagged behind the tap). The app's
    /// republish then writes what was really logged.
    static func flipShown(_ id: String, now: Date = Date()) {
        guard var panels = WidgetPanels.load(), var stacks = panels.stacks,
              let index = stacks.capsules.firstIndex(where: { $0.id == id }) else { return }
        // A list from an earlier day is drawn with nothing taken; flip from that.
        if !Calendar.current.isDate(panels.updated, inSameDayAs: now) {
            stacks.capsules = stacks.capsules.map { var c = $0; c.taken = false; return c }
            panels.updated = now
        }
        stacks.capsules[index].taken.toggle()
        panels.stacks = stacks
        let previous = WidgetPanels.load()
        guard panels.saveIfChanged(previous: previous) else { return }
        WidgetCenter.shared.reloadTimelines(ofKind: "StacksWidget")
    }
}

struct TakeStackItemIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Take a Supplement"
    static let description = IntentDescription("Ticks one of today's supplements off in Aura, or back on.")
    /// Only the widget's capsules use it; Siri and Shortcuts log through "Log Something".
    static let isDiscoverable = false

    @Parameter(title: "Stack entry")
    var entry: String

    init() {}

    init(entry: String) {
        self.entry = entry
    }

    func perform() async throws -> some IntentResult {
        StacksLogging.flipShown(entry)
        await StacksLogging.toggle?(entry)
        return .result()
    }
}
#endif
