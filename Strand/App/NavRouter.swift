import SwiftUI
import Observation

// MARK: - NavRouter
//
// A tiny shared navigation hook so a screen can ask the app shell to switch to another top-level
// destination without knowing how that shell is built. The two shells navigate very differently —
// macOS drives a `NavigationSplitView` sidebar selection (`RootView`), iOS uses a `TabView` whose
// "everything else" screens live behind the More tab (`RootTabView`) — so neither exposes a shared
// `selection` binding LiveView could reach. This object is the small, shared bridge between them.
//
// Usage: a screen calls `router.openDevices()`; the shell observes `requestedDestination` and routes
// itself (macOS sets the sidebar selection to `.devices`; iOS presents `DevicesView`). Each consumer
// clears the request once it's handled so the same tap can fire again later. Injected at both app
// roots (`StrandApp`, `StrandiOSApp`) with `.environment`.
@MainActor
@Observable
final class NavRouter {
    /// A top-level destination a screen can ask the shell to open. Deliberately minimal — the Devices
    /// manager, the v5 pillar screens the new in-hub rows deep-link to (Insights hub, Lab Book, the
    /// fused record, the experimental Rhythm visualization), Trends, and the active-workout return route
    /// the Today indicator card raises.
    enum Destination: String, Equatable, Identifiable {
        case devices
        case insightsHub
        case labBook
        case fusedRecord
        case rhythm
        case trends
        case activeWorkout
        case liveSession
        case breathe
        case journal
        case dataSources
        case sleep
        /// #1862: the Coach screen, opened from the Today Coach launcher sheet once the user picks a
        /// suggestion or submits the composer. The launcher deliberately owns no send/stream/consent
        /// surface of its own — it hands the question to the one screen that already has them.
        /// Also the K5 scheduled morning-brief notification's tap-through target.
        case coach
        case alarms

        var id: String { rawValue }

        /// Map a stored `UpdateItem.deepLink` route key to a Destination, if it names one. Lets the
        /// Updates inbox route a tapped item generically (e.g. a `.reading` item's "trends") without the
        /// inbox knowing every shell. Unknown keys return nil → the inbox just dismisses.
        init?(deepLinkKey: String) {
            self.init(rawValue: deepLinkKey)
        }
    }

    /// The destination a screen has asked the shell to open, or nil once handled. Observed so the
    /// active shell (macOS sidebar / iOS tab) reacts and routes itself, then resets this to nil.
    var requestedDestination: Destination?

    /// Set when a screen's top-bar "+" asks the shell to open the quick-action sheet (the sheet lives
    /// in the iOS shell). The shell presents it, then resets this to false.
    var quickActionsRequested = false

    /// #1862: open Coach, optionally with a question the launcher already collected.
    func openCoach() { requestedDestination = .coach }
    /// The log sheet was asked for from outside the app.
    var logRequested = false
}
