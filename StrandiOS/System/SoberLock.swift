import LocalAuthentication
import Observation
import SwiftUI

/// When Sober is locked, as a pure rule.
enum SoberLockRule {
    /// Aura may be away this long before Sober locks again: long enough to answer a message, too short to put the phone
    /// down and have it picked up.
    static let grace: TimeInterval = 60

    /// Whether an open Sober is still open after Aura was away from `left` to `now`. A clock set back locks it.
    static func staysOpen(left: Date, now: Date) -> Bool { (0...grace).contains(now.timeIntervalSince(left)) }

    /// Whether the habit is hidden inside Aura. Away from the front it always is, for the app switcher's picture.
    static func hides(on: Bool, open: Bool, inFront: Bool) -> Bool { on && !(open && inFront) }
}

/// The lock on Sober: Face ID or Touch ID, with the phone's passcode as the way back. Off until the wearer turns it on.
///
/// `isOn` decides what leaves the app: with it on, no widget, notice or Siri answer says anything of a counter, however
/// lately it was opened. `hides` decides what shows inside it. The urge screen opens either way, without names.
@MainActor
@Observable
final class SoberLock {
    static let shared = SoberLock()
    static let key = "noop.sober.lock"

    private(set) var isOn = UserDefaults.standard.bool(forKey: SoberLock.key)
    /// Locked at every start.
    private var open = false
    private var inFront = true
    @ObservationIgnored private var leftAt: Date?
    @ObservationIgnored private var asking = false
    /// iOS asks once by itself on each arrival; after a cancel only the button asks.
    @ObservationIgnored private var asked = false

    /// What a picture shows in the place of the wearer's own lock: nothing is asked and nothing is saved.
    enum Held { case locked, open, noPasscode }
    var held: Held?

    var hides: Bool {
        if let held { return held == .locked }
        // A sample is not the wearer's.
        if SoberStore.shared.sample != nil { return false }
        return SoberLockRule.hides(on: isOn, open: open, inFront: inFront)
    }

    /// The switch as the setting shows it.
    var shownOn: Bool { held.map { $0 != .noPasscode } ?? isOn }

    /// Aura came to the front, or left it. Face ID's own sheet makes it inactive and no more, so only the background counts
    /// as leaving.
    func scene(_ phase: ScenePhase, now: Date = Date()) {
        if inFront != (phase == .active) { inFront = phase == .active }
        switch phase {
        case .background:
            if leftAt == nil { leftAt = now }
            asked = false
        case .active:
            if let left = leftAt, open, !SoberLockRule.staysOpen(left: left, now: now) { open = false }
            leftAt = nil
        default: break
        }
    }

    /// iOS draws a "Remove this counter?" over the lock's cover, so an open one goes, answered by nobody, before the app
    /// switcher takes its picture.
    static func closeQuestions(_ phase: ScenePhase, _ close: () -> Void) {
        guard phase != .active, shared.isOn else { return }
        var now = Transaction()
        now.disablesAnimations = true
        withTransaction(now, close)
    }

    /// The Sober page came to the front, locked.
    func arrive() {
        guard held == nil, isOn, !open, !asked else { return }
        asked = true
        unlock()
    }

    /// The page was left: the next visit asks again.
    func leavePage() { asked = false }

    func unlock() {
        guard held == nil, isOn, !open else { return }
        Task { if await confirm() { open = true } }
    }

    enum Turned { case done, noPasscode, refused }

    /// On only after iOS knew the wearer once, so nobody locks themselves out. Off needs nothing more: the setting is behind
    /// the lock itself.
    func turn(_ on: Bool, repo: Repository) async -> Turned {
        guard held == nil, on != isOn else { return .done }
        if on {
            guard Self.hasPasscode else { return .noPasscode }
            guard await confirm() else { return .refused }
            open = true
        }
        isOn = on
        UserDefaults.standard.set(on, forKey: Self.key)
        await SoberReminders.lockChanged(on, repo: repo)
        return .done
    }

    /// Everything was deleted, the setting with it.
    func reset() {
        isOn = false
        open = false
    }

    static var hasPasscode: Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) || error?.code != LAError.passcodeNotSet.rawValue
    }

    /// Asks iOS who holds the phone. A phone whose passcode was taken off, or one a backup moved to, has nothing to ask
    /// with: it opens, since taking the passcode off needed the passcode. What leaves the app stays quiet.
    private func confirm() async -> Bool {
        guard !asking else { return false }
        guard Self.hasPasscode else { return true }
        asking = true
        defer { asking = false }
        return (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: String(localized: "Open Sober"))) ?? false
    }
}
