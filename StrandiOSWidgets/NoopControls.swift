import AppIntents
import SwiftUI
import WidgetKit

@available(iOS 18.0, *)
struct SyncStrapControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.noop.control.sync") {
            ControlWidgetButton(action: SyncStrapControlIntent()) {
                Label("Sync Strap", systemImage: "arrow.triangle.2.circlepath")
            }
        }
        .displayName("Sync Strap")
        .description("Pull your strap's history into Aura.")
    }
}

@available(iOS 18.0, *)
struct AddFoodControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.noop.control.addfood") {
            ControlWidgetButton(action: OpenAddFoodIntent()) {
                Label("Add Food", systemImage: "fork.knife")
            }
        }
        .displayName("Add Food")
        .description("Open Aura ready to log what you ate.")
    }
}

/// Sober's urge screen. It names no habit: Control Center is there for anyone who picks the phone up.
@available(iOS 18.0, *)
struct TakeAMomentControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.noop.control.moment") {
            ControlWidgetButton(action: OpenMomentIntent()) {
                Label("Take a moment", systemImage: "wind")
            }
        }
        .displayName("Take a moment")
        .description("Open Aura on a slow breath.")
    }
}

@available(iOS 18.0, *)
struct FastControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.noop.control.fast") {
            ControlWidgetButton(action: ToggleFastIntent()) {
                Label("Fast", systemImage: "timer")
            }
        }
        .displayName("Fast")
        .description("Start a fast, or end the one running.")
    }
}

@available(iOS 18.0, *)
struct LiveHeartRateControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.noop.control.liveheart") {
            ControlWidgetButton(action: LiveHeartRateControlIntent()) {
                Label("Live Heart Rate", systemImage: "heart.fill")
            }
        }
        .displayName("Live Heart Rate")
        .description("Show or hide your heart rate on the Lock Screen.")
    }
}

@available(iOS 18.0, *)
struct LogWaterControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.noop.control.logwater") {
            ControlWidgetButton(action: LogDrinkIntent()) {
                Label("Log Water", systemImage: "drop.fill")
            }
        }
        .displayName("Log Water")
        .description("Log your usual glass of water without opening Aura.")
    }
}

/// Which move the Tally button logs; held in the button's own settings in Control Center.
@available(iOS 18.0, *)
struct TallyControlConfiguration: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Log a Tally Set"

    @Parameter(title: "Exercise", default: .pushups)
    var move: TallyMove
}

@available(iOS 18.0, *)
struct LogTallyControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "com.noop.control.logtally", intent: TallyControlConfiguration.self) { configuration in
            let move = configuration.move
            ControlWidgetButton(action: LogTallyIntent(exercise: move.rawValue, amount: move.step)) {
                Label("\(move.name) +\(WidgetPanels.Tally.text(move.step, seconds: move == .plank))", systemImage: "plusminus.circle.fill")
            }
        }
        .displayName("Log Reps")
        .description("Ten more reps of the move you choose, without opening Aura.")
    }
}
