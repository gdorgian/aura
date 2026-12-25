#if os(iOS)
import Foundation
import AppIntents

/// The bridge between the Live Activity's Pause/Resume button and the recorder.
///
/// The intent is compiled into the widget extension so the button can name it, but iOS runs a
/// `LiveActivityIntent` in the app's process, where the shell has registered `togglePause`. Nothing
/// here can finish a session: ending goes through the live screen and its confirmation.
public enum LiveSessionControl {
    /// Control Center's buttons. Set as the app starts, so they work when iOS launches it to run one.
    @MainActor static var syncStrap: (() async -> Void)?
    @MainActor static var toggleLiveHeartRate: (() async -> Void)?
    @MainActor public static var togglePause: (() -> Void)?
    /// The lift banner's rest buttons: add seconds to the running rest, or end it now.
    @MainActor public static var adjustLiftRest: ((Int) -> Void)?
    @MainActor public static var skipLiftRest: (() -> Void)?
    /// The lift banner's main button: the set in progress is done (its rest starts), or, once a rest is
    /// over, the next set starts. The same one step as the strap's double-tap and the bar's button.
    @MainActor public static var advanceLift: (() -> Void)?
    /// The lift banner's pause: holds the set and rest clocks, or lets them run again.
    @MainActor public static var toggleLiftPause: (() -> Void)?
    /// Pushes the lift banner at once. A Lock Screen button runs with the app in the background, which iOS
    /// suspends again within moments: the session's own debounced push never got the chance to run, so a tap
    /// on Skip changed the session and left the banner showing the old rest.
    @MainActor public static var pushLiftBanner: (() -> Void)?
    /// The timer banner's buttons, the timer card's own: add seconds, or stop (a finished timer is put away).
    /// Each pushes the banner before it returns, for the same reason as `pushLiftBanner`.
    @MainActor static var addTimer: ((Int) -> Void)?
    @MainActor static var stopTimer: (() -> Void)?
    /// Fasting from the Lock Screen, Control Center and Shortcuts. Each returns false when it could not act (no
    /// fast to end, or the safety screen not yet seen for a start).
    @MainActor static var startFast: (() async -> Bool)?
    @MainActor static var endFast: (() async -> Bool)?
    @MainActor static var toggleFast: (() async -> Bool)?
    /// Sober's urge screen: a new urge, or for an id the one it belongs to.
    @MainActor static var openUrge: ((String?) -> Void)?
    /// Its banner's "Passed", for the urge it stands for.
    @MainActor static var passUrge: ((String) async -> Void)?
}

/// Says why a fast did not start or end, where Shortcuts shows it.
struct FastIntentError: Error, CustomLocalizedStringResourceConvertible {
    let localizedStringResource: LocalizedStringResource
}

/// "Start a fast": from Shortcuts, the Action button or Siri through a shortcut.
struct StartFastIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Start a fast"
    static let description = IntentDescription("Starts a fast in Aura now.")

    func perform() async throws -> some IntentResult {
        guard await LiveSessionControl.startFast?() == true else {
            throw FastIntentError(localizedStringResource: "Open Aura once to start your first fast, or a fast is already running.")
        }
        return .result()
    }
}

/// "End your fast": the fast banner's button, and Shortcuts.
struct EndFastIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "End your fast"
    static let description = IntentDescription("Ends the fast you started in Aura.")

    func perform() async throws -> some IntentResult {
        guard await LiveSessionControl.endFast?() == true else {
            throw FastIntentError(localizedStringResource: "No fast you started is running.")
        }
        return .result()
    }
}

/// Control Center's Fast button: starts a fast, or ends the one running.
struct ToggleFastIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Start or end a fast"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        _ = await LiveSessionControl.toggleFast?()
        return .result()
    }
}

/// "+1 min" on the timer banner.
struct AddTimerMinuteIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Add a minute to the timer"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await MainActor.run { LiveSessionControl.addTimer?(60) }
        return .result()
    }
}

/// "Stop" on the timer banner, or "Done" once time is up.
struct StopTimerIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop the timer"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await MainActor.run { LiveSessionControl.stopTimer?() }
        return .result()
    }
}

/// "+30 s" on the lift banner while a rest runs.
struct AddLiftRestIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Add 30 seconds to the rest"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            LiveSessionControl.adjustLiftRest?(30)
            LiveSessionControl.pushLiftBanner?()
        }
        return .result()
    }
}

/// "Skip" on the lift banner: the rest ends now and the next set is ready.
struct SkipLiftRestIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "End the rest now"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            LiveSessionControl.skipLiftRest?()
            LiveSessionControl.pushLiftBanner?()
        }
        return .result()
    }
}

/// "Set done" / "Start set" on the lift banner: the session's one step, from the Lock Screen.
struct AdvanceLiftIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Log the set"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            LiveSessionControl.advanceLift?()
            LiveSessionControl.pushLiftBanner?()
        }
        return .result()
    }
}

/// Pause / Resume on the lift banner.
struct ToggleLiftPauseIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause or resume the workout"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            LiveSessionControl.toggleLiftPause?()
            LiveSessionControl.pushLiftBanner?()
        }
        return .result()
    }
}

/// The lift banner's finish flag: opens the workout, where its effort is rated and it is saved.
struct OpenLiftSessionIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Finish the workout"
    static let isDiscoverable = false
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            if let url = URL(string: "noop://lift-live") {
                NotificationCenter.default.post(name: .noopOpenWidgetLink, object: url)
            }
        }
        return .result()
    }
}

/// End…: opens the app on the live screen, whose confirmation finishes the session. An intent rather than a
/// `Link`, because on the Lock Screen a link inside a Live Activity was delivered to the neighbouring
/// button's intent instead (simulator, 25 Oct 2026): End… resumed a paused run and opened nothing.
struct OpenLiveSessionIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Open the running session"
    static let isDiscoverable = false
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            NotificationCenter.default.post(name: .noopOpenWidgetLink, object: WidgetLink.liveSession.url)
        }
        return .result()
    }
}

/// The Add food control: opens the app on food search.
struct OpenAddFoodIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Food"
    static let isDiscoverable = false
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            NotificationCenter.default.post(name: .noopOpenWidgetLink, object: WidgetLink.addFood.url)
        }
        return .result()
    }
}

/// Take a moment, Control Center's button. Shortcuts, Siri and the Action button use the app's own `TakeAMomentIntent`;
/// listing this one too would show the same action twice.
struct OpenMomentIntent: AppIntent {
    static let title: LocalizedStringResource = "Take a moment"
    static let isDiscoverable = false
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        await MainActor.run { LiveSessionControl.openUrge?(nil) }
        return .result()
    }
}

/// "Passed" on the urge's banner: that urge is answered, without opening Aura.
struct PassUrgeIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "The urge passed"
    static let isDiscoverable = false

    @Parameter(title: "Urge") var urge: String

    init() {}
    init(urge: String) { self.urge = urge }

    func perform() async throws -> some IntentResult {
        await LiveSessionControl.passUrge?(urge)
        return .result()
    }
}

/// "Open" on the urge's banner: the same urge, where it was left. An intent and not a link, as `OpenLiveSessionIntent` is.
struct OpenUrgeIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Open the urge"
    static let isDiscoverable = false
    static let openAppWhenRun = true

    @Parameter(title: "Urge") var urge: String

    init() {}
    init(urge: String) { self.urge = urge }

    func perform() async throws -> some IntentResult {
        let urge = urge
        await MainActor.run { LiveSessionControl.openUrge?(urge) }
        return .result()
    }
}

struct ToggleLiveSessionPauseIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause or resume the session"
    static let description = IntentDescription("Pauses the running session, or resumes a paused one.")
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await MainActor.run { LiveSessionControl.togglePause?() }
        return .result()
    }
}
#endif

#if os(iOS)
/// Control Center and Action Button: run in the app, through the closures it sets as it starts.
struct SyncStrapControlIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Sync Strap"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await LiveSessionControl.syncStrap?()
        return .result()
    }
}

struct LiveHeartRateControlIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Live Heart Rate"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await LiveSessionControl.toggleLiveHeartRate?()
        return .result()
    }
}
#endif
