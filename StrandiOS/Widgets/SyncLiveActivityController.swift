#if os(iOS)
import ActivityKit
import Combine
import Foundation
import StrandAnalytics
import UIKit

/// Starts, updates and ends the strap-sync Live Activity.
///
/// Modelled on `LiveActivityController` (live HR) and `LiftLiveActivityController`, and separate from
/// both for the same reason they are separate from each other. Attached once at launch to `LiveState`,
/// rather than as a modifier on `StrandiOSApp.body` (that chain is past the type-checker's budget, and
/// this must also run in a process the Sync Strap shortcut launched with no scene at all).
///
/// WHO MAY START IT. iOS only lets an app start a Live Activity from the foreground, or from an App Intent
/// that adopts `LiveActivityIntent`. So a sync started in the foreground starts it here on the
/// `backfilling` edge; the Sync Strap shortcut starts it itself through `startFromShortcut`, while the
/// link is still coming up; and an automatic background sync (the 15-minute tick) can only update an
/// activity that already exists — it never starts one, and this never pretends otherwise.
///
/// ITS OWN BANNER. It never hands its state to Aura's heart-rate banner: when both run, both show, and the
/// heart-rate banner keeps its content. A finished sync leaves at once; no update
/// alerts, sounds or wakes the screen; and one the user removed is not brought back by the same sync.
///
/// PUSHES ARE CONTENT-DRIVEN. The elapsed clock ticks client-side from `startedAt`; a push goes out only
/// when the chunk count or the phase changes, and chunk pushes no more than every 2 s. In the background only the
/// phase goes out (`SyncBannerPush`). The words come from `SyncActivityCopy`, which is where they are tested.
@MainActor
final class SyncLiveActivityController {
    static let shared = SyncLiveActivityController()

    private var activity: Activity<SyncActivityAttributes>?
    private var cancellables: Set<AnyCancellable> = []
    /// For the strap log: a refused `Activity.request` must say so, or "no island" has no evidence.
    private weak var live: LiveState?
    private var startedAt = Date()
    private var lastPush: Date = .distantPast
    private var lastPushedChunks = -1
    /// The most chunks this chain counted, sent to the banner or not: what the closing line says.
    private var chunksSeen = 0
    /// What the banner carries now, and how many updates it has had: the count goes to the strap log.
    private var shown: SyncActivityAttributes.ContentState?
    private var pushes = 0
    private var backgroundPushes = 0
    private let authInfo = ActivityAuthorizationInfo()
    private var isStarting = false
    /// The user removed the banner during this chain of passes: its later passes start none. Cleared when the chain ends.
    private var removedThisChain = false
    /// How long iOS may show the activity as fresh without a push. Generous: a long history recovery can
    /// go minutes between acked chunks, and a shortcut-launched "connecting" run has no pushes at all
    /// until the strap answers. Matches `BLEManager.pendingManualSyncTTL`, after which a parked request
    /// no longer fires, so a connecting island that never syncs greys out at the same moment.
    private static let staleAfter: TimeInterval = 600
    /// How long "Sync interrupted" / "Sync didn't start" stays before dismissing: long enough to read, since
    /// the user may want to sync again. A completed sync leaves at once (`end`); the app shows the result.
    private static let failureShownFor: TimeInterval = 5

    /// Asked before a foreground sync STARTS a banner; true holds it back. The Lift Log sets it for the
    /// length of a gym session, whose own banner is the one on the Lock Screen. A banner the Sync Strap
    /// shortcut started still updates and ends as before.
    var holdsBackNewBanner: () -> Bool = { false }

    private init() {}

    func attach(to live: LiveState) {
        self.live = live
        live.backfillingChanges
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak live] on in
                guard let self, let live else { return }
                if on {
                    self.syncStarted(live)
                } else {
                    // One hop later, deliberately: `exitBackfilling` clears `backfilling` FIRST and stamps
                    // `lastSyncedAt` / `lastSyncError` further down the same synchronous call, so reading
                    // the outcome on the edge itself would see the previous sync's values.
                    DispatchQueue.main.async { self.chainMayHaveEnded(live) }
                }
            }
            .store(in: &cancellables)
        // A pass ended and another may follow at once (#364): the banner waits for that decision.
        live.syncChainContinuesChanges
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak live] continues in
                guard let self, let live, !continues else { return }
                self.chainMayHaveEnded(live)
            }
            .store(in: &cancellables)
        live.syncChunksThisSessionChanges
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak live] chunks in
                guard let self, let live, live.backfilling else { return }
                self.pushProgress(live, chunks: chunks)
            }
            .store(in: &cancellables)
        // No chunk comes to push it: the time left is taken off the banner.
        HistoryCatchUpStore.shared.stalled
            .sink { [weak self, weak live] in
                guard let self, let live, live.backfilling, let activity = self.activity else { return }
                if self.inBackground { self.pushProgress(live, chunks: live.syncChunksThisSession); return }
                self.push(activity, self.state(self.syncing(live)))
            }
            .store(in: &cancellables)
    }

    /// The Sync Strap shortcut's entry: may start the activity from the background because the intent is
    /// a `LiveActivityIntent`. Shows "Connecting…" until the link is up, or the running sync's state if
    /// one is already going.
    func startFromShortcut(live: LiveState) {
        adoptExisting()
        startedAt = Date()
        request(state: live.backfilling ? state(syncing(live)) : state(SyncActivityCopy.connecting()))
    }

    /// The shortcut found no model, or asked and nothing started: do not leave a "Connecting…" island up
    /// for a sync that is not coming.
    func shortcutDidNotStart() {
        guard let activity else { return }
        end(activity, with: state(SyncActivityCopy.notStarted()))
    }

    /// Foreground housekeeping: a "connecting" island from a shortcut whose sync never came is ended here
    /// rather than left greyed on the Lock Screen. Called on the `.active` scene phase.
    func reconcile(live: LiveState) {
        adoptExisting()
        // In front again: the count comes back on a banner that went without it.
        if let activity, live.backfilling { push(activity, state(syncing(live))); return }
        guard let activity, !live.backfilling,
              activity.content.state.phase == .connecting,
              Date().timeIntervalSince(activity.content.state.startedAt) > Self.staleAfter else { return }
        shortcutDidNotStart()
    }

    // MARK: - Edges

    private func syncStarted(_ live: LiveState) {
        adoptExisting()
        // The user removed this chain's banner: its later passes do not bring it back.
        if activity == nil, removedThisChain { return }
        // A strap holding its history back returns nothing to each sync; a banner would only promise data.
        if activity == nil, StrapHistoryHold.isHeld(historyEmpty: live.historySyncExperimental,
                                                    firmware: live.strapFirmware,
                                                    lockStatus: live.strapLockStatus) { return }
        if let activity {
            // Started by the shortcut while connecting: move it to syncing on the same clock.
            if activity.content.state.phase == .connecting { startedAt = activity.content.state.startedAt }
            let next = state(inBackground ? SyncActivityCopy.syncing(chunks: 0, pagesBehind: nil) : syncing(live))
            // The next pass of a chain changes nothing on a banner that already says so.
            if inBackground, shown == next { return }
            push(activity, next)
            return
        }
        // A sync has its own banner whenever iOS lets one start, even while Aura's banner runs.
        if UIApplication.shared.applicationState == .active, !holdsBackNewBanner() {
            startedAt = Date()
            request(state: state(syncing(live)))
        }
        // In the background iOS starts no new banner, so a background sync stays silent, honestly.
    }

    private func pushProgress(_ live: LiveState, chunks: Int) {
        chunksSeen = max(chunksSeen, chunks)
        guard let activity else { return }
        let now = shown ?? activity.content.state
        switch SyncBannerPush.onProgress(inBackground: inBackground, countChanged: chunks != lastPushedChunks,
                                         showsNumbers: now.chunks > 0 || now.detail != nil,
                                         sinceLastPush: Date().timeIntervalSince(lastPush), staleAfter: Self.staleAfter) {
        case .numbers?: push(activity, state(syncing(live)))
        case .plain?: push(activity, state(SyncActivityCopy.syncing(chunks: 0, pagesBehind: nil)))
        case nil: break
        }
    }

    private var inBackground: Bool { UIApplication.shared.applicationState == .background }

    /// A pass ended, or the word on whether another follows came in. The banner ends only with the whole chain:
    /// no pass running and none about to follow (`LiveState.syncChainContinues`), so a deep backlog drained in
    /// back-to-back passes keeps one banner from the first pass to the last.
    private func chainMayHaveEnded(_ live: LiveState) {
        guard !live.backfilling, !live.syncChainContinues else { return }
        removedThisChain = false
        defer { chunksSeen = 0 }
        guard let activity else { return }
        let chunks = max(chunksSeen, lastPushedChunks, live.syncChunksThisSession, 0)
        end(activity, with: state(SyncActivityCopy.final(lastSyncError: live.lastSyncError, chunks: chunks)))
    }

    // MARK: - Helpers

    private func syncing(_ live: LiveState) -> SyncActivityCopy.Line {
        SyncActivityCopy.syncing(chunks: live.syncChunksThisSession, pagesBehind: live.pagesBehindAtConnect,
                                 catchUp: HistoryCatchUpStore.shared.shown)
    }

    private func state(_ line: SyncActivityCopy.Line) -> SyncActivityAttributes.ContentState {
        .init(phase: SyncActivityAttributes.Phase(rawValue: line.phase.rawValue) ?? .syncing,
              chunks: line.chunks, startedAt: startedAt, status: line.status, detail: line.detail)
    }

    /// Re-adopt an activity that outlived a previous process — the shortcut's "connecting" island can
    /// easily be older than the process that finishes the sync. Only one still on screen: one the user
    /// removed or iOS ended is let go, never fed.
    private func adoptExisting() {
        if let activity, !Self.isShowing(activity) {
            self.activity = nil
            // Only a sync running counts: a removed banner with none running must not hold back the next sync.
            if live?.backfilling == true { removedThisChain = true }
        }
        if activity == nil { activity = Activity<SyncActivityAttributes>.activities.first(where: Self.isShowing) }
    }

    private static func isShowing(_ activity: Activity<SyncActivityAttributes>) -> Bool {
        activity.activityState == .active || activity.activityState == .stale
    }

    private func request(state: SyncActivityAttributes.ContentState) {
        // Each refusal names its gate. These are rare-event lines (one per attempted start), so they stay
        // always-on rather than behind a Test Centre domain.
        guard authInfo.areActivitiesEnabled else {
            live?.append(log: "Sync activity: not started — Live Activities are off for Aura in iOS Settings")
            return
        }
        guard UnitPrefs.syncLiveActivityEnabled() else {
            live?.append(log: "Sync activity: not started — \"Sync on the Lock Screen\" is off in Aura Settings")
            return
        }
        if let activity { push(activity, state); return }
        guard !isStarting else { return }
        isStarting = true
        do {
            activity = try Activity.request(
                attributes: SyncActivityAttributes(title: String(localized: "Strap sync")),
                content: ActivityContent(state: state, staleDate: Date().addingTimeInterval(Self.staleAfter)),
                pushType: nil)
            lastPush = Date()
            lastPushedChunks = state.chunks
            shown = state
            pushes = 0
            backgroundPushes = 0
            live?.append(log: "Sync activity: started (\(state.phase.rawValue), app state \(UIApplication.shared.applicationState.rawValue))")
        } catch {
            activity = nil
            live?.append(log: "Sync activity: request refused — \(error) (app state \(UIApplication.shared.applicationState.rawValue))")
        }
        isStarting = false
    }

    private func push(_ activity: Activity<SyncActivityAttributes>, _ state: SyncActivityAttributes.ContentState) {
        // The user removed it: let it go. Nothing in a running sync asks for a new one, so it stays gone.
        guard Self.isShowing(activity) else { self.activity = nil; removedThisChain = true; return }
        lastPush = Date()
        lastPushedChunks = state.chunks
        shown = state
        pushes += 1
        if inBackground { backgroundPushes += 1 }
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(Self.staleAfter))
        // No alert: a sync never lights the screen or sounds.
        Task { await activity.update(content, alertConfiguration: nil) }
    }

    /// A completed sync leaves at once; a failed one stays `failureShownFor`, then goes.
    private func end(_ activity: Activity<SyncActivityAttributes>, with state: SyncActivityAttributes.ContentState) {
        let policy: ActivityUIDismissalPolicy = state.phase == .done
            ? .immediate : .after(Date().addingTimeInterval(Self.failureShownFor))
        Task { await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: policy) }
        self.activity = nil
        live?.append(log: "Sync activity: ended after \(pushes) updates, \(backgroundPushes) in the background")
        lastPushedChunks = -1
        chunksSeen = 0
        shown = nil
        pushes = 0
        backgroundPushes = 0
    }
}
#endif
