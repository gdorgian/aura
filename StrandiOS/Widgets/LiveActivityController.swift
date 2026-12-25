#if os(iOS)
import Foundation
import ActivityKit
import Combine
import UIKit

/// Starts, updates, and ends the live-HR Live Activity on the Lock Screen and in the Dynamic Island: the heart rate
/// while the strap measures it, the dash while it does not. It follows the strap from process start (`follow`).
@MainActor
final class LiveActivityController {
    private var activity: Activity<NOOPActivityAttributes>?
    /// What the banner reads — the live heart rate, the link, the day's recovery and effort — set once by `follow`.
    private weak var model: AppModel?
    /// Whether the Lift Log banner is on screen, which the heart rate banner makes room for.
    private var standsAside: () -> Bool = { false }
    /// Whether a lift is running, with or without its banner.
    private var lifting: () -> Bool = { false }
    private var cancellables: Set<AnyCancellable> = []
    private var lastPush: Date = .distantPast
    /// Whether Aura was in front at the last push, and the stale interval that push carried (`LiveHRBannerPushPolicy`).
    private var lastPushOnScreen = false
    private var lastStaleAfter: TimeInterval?
    /// The device unlocked: the next update is pushed at once, so the banner shows a fresh reading.
    private var pushOwed = false
    /// Pushes made with Aura on screen and off it since `countedSince`, written to the strap log about once an hour
    /// from the push path itself (`countPush`), so measuring costs no timer.
    private var pushesOn = 0
    private var pushesOff = 0
    private var countedSince: Date?
    /// What the banner was last pushed with, so an unchanged banner is not pushed again
    /// (`LiveHRBannerPushPolicy`). Nil until this controller pushes, and again once it ends the activity.
    private var shownState: NOOPActivityAttributes.ContentState?
    /// Cached `ActivityAuthorizationInfo` — `update` runs at ~1 Hz off the live HR stream, and
    /// instantiating this system bridge per tick is needless allocation. ActivityKit's auth status
    /// only changes via Settings, so caching for the controller's lifetime is safe.
    private let authInfo = ActivityAuthorizationInfo()
    /// Synchronous gate against concurrent `Activity.request` calls. The `else` branch below is
    /// re-entered while the first request is still in flight (it hasn't assigned `self.activity`
    /// yet), so without this guard two close-together HR samples could both fire `Activity.request`
    /// and create duplicate Live Activities.
    private var isStarting = false
    /// When the banner being fed was started, for iOS's eight-hour limit (`LiveHRBannerLifecycle.renewAfter`). Kept in
    /// the defaults with the banner's id, because a banner outlives the run that started it. Nil when unknown.
    private var startedAt: Date?
    /// The last figure shown and when, for the "Last 62 bpm, 4 min ago" line once the link drops.
    private var lastShownBPM: Int?
    private var lastShownAt: Date?
    /// Recent shown readings for the Ring banner's line (`ContentState.recent`).
    private var recentBPM: [(at: Date, bpm: Int)] = []
    private static let startedKey = "liveActivity.hr.startedAt"
    /// An end is in flight, so the ticks that arrive meanwhile neither end it again nor log it twice.
    private var isEnding = false
    /// iOS refused a start, and it was logged: once, not on every tick while NOOP is on screen.
    private var refusalLogged = false
    /// Banners NOOP has asked iOS to remove (`removeLeftovers`), so a tick that arrives before iOS has dropped one from
    /// its list neither asks again nor logs it twice.
    private var removing: Set<String> = []
    /// How long after the last push iOS treats the banner as fresh; after that the banner draws the dash
    /// (`NOOPLiveActivity.shownBpm`). A WHOOP 5.0 taken off the wrist goes quiet, and with nothing arriving iOS
    /// suspends NOOP, so no timer of NOOP's can clear the number: iOS's own stale date is what does it, in at most
    /// this long (a tester's log, 23 Sep 2026). A steady number is re-pushed once half of this has passed
    /// (`LiveHRBannerPushPolicy`), so a banner fed by a worn strap never goes stale. This is the on-screen value; an
    /// off-screen push carries `LiveHRBannerPushPolicy.offScreenStaleAfter`.
    static let staleAfter: TimeInterval = 30

    /// Follow the strap from process start, not from a screen. iOS starts NOOP in the background — the strap
    /// reconnecting, a sync, the Sync Strap shortcut — and a process started that way need not build any screen (the
    /// shortcut's never does), while a banner the previous run left on the Lock Screen is there to be picked up and
    /// fed from the first reading. Called once, from the app's `init`, like the Lift Log's own resume.
    func follow(_ model: AppModel, standsAside: @escaping () -> Bool, lifting: @escaping () -> Bool) {
        Self.current = self
        self.model = model
        self.standsAside = standsAside
        self.lifting = lifting
        // Refreshed once a change has landed, never from inside it (`LiveHRBannerInputs`). AppModel's median (`bpm`)
        // is an input in its own right: it moves on the R-R alone, and a clear that reached it that way refreshed
        // nothing, so the banner kept the last number until iOS's stale date drew the dash.
        LiveHRBannerInputs.settled([model.live.heartRateChanges.map { _ in () }.eraseToAnyPublisher(),
                                    model.live.connectedChanges.map { _ in () }.eraseToAnyPublisher(),
                                    model.live.chargingChanges.map { _ in () }.eraseToAnyPublisher(),
                                    model.live.batteryPctChanges.map { _ in () }.eraseToAnyPublisher(),
                                    model.bpmUpdates.map { _ in () }.eraseToAnyPublisher(),
                                    FitbitLiveLink.shared.streamingChanges.map { _ in () }.eraseToAnyPublisher()])
            .sink { [weak self] in self?.refreshBanner() }
            .store(in: &cancellables)
        // A recorded session starting, pausing, resuming or ending changes what the banner offers. Only those
        // edges: the session's samples move every second and are not the banner's business.
        model.activeWorkoutPublisher
            .map { $0.map { [$0.sport, "\($0.start.timeIntervalSince1970)", "\($0.pausedAt?.timeIntervalSince1970 ?? 0)",
                             "\(String(describing: $0.goal))", "\($0.goalReached)"] } }
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshBanner() }
            .store(in: &cancellables)
        // A route's distance, for a session recorded without a strap: then no heart-rate tick brings it.
        model.gpsRecorder.distanceMChanges
            .removeDuplicates { Int($0 / 10) == Int($1 / 10) }
            .throttle(for: .seconds(Self.figuresEvery), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in
                guard self?.model?.activeWorkout != nil else { return }
                self?.refreshBanner()
            }
            .store(in: &cancellables)
        // Its two switches (all day, and a workout's own) are the one way to be rid of the banner, so they act at once — not at the next heart-rate tick,
        // which a strap off the wrist may not send for hours.
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .map { _ in [UnitPrefs.liveActivityEnabled(), UnitPrefs.workoutLiveActivityEnabled()] }
            .prepend([UnitPrefs.liveActivityEnabled(), UnitPrefs.workoutLiveActivityEnabled()])
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in self?.refreshBanner() }
            .store(in: &cancellables)
        // Water, streak and fast hand their state over while this banner runs (`AuraBannerFocus`). A sync has its own.
        AuraBannerFocus.shared.changed
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.refreshBanner() }
            .store(in: &cancellables)
        // Off screen the banner's graph and time move once a minute; at unlock it gets a fresh push at once.
        NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.pushOwed = true
                self?.refreshBanner()
            }
            .store(in: &cancellables)
    }

    /// Whether this banner is on the Lock Screen and takes the water, streak and fast banners' place.
    var isCarrying: Bool { activity != nil && !isEnding }

    /// The running controller, for the Live Heart Rate shortcut. Nil only in the moments of a cold launch.
    private(set) static weak var current: LiveActivityController?

    enum ShortcutOutcome { case on, off, disabledInSettings, liftShowing, refused }

    /// Runs inside a `LiveActivityIntent`, the one place iOS lets a banner start with NOOP off screen. Asked for by
    /// name, so it goes up without waiting for the strap: it shows the dash, and the number once the link is up.
    /// Toggle goes by what is on the Lock Screen rather than by the switch: a banner swiped away with the switch still
    /// on should come back, not turn the switch off.
    func applyFromShortcut(_ action: LiveHeartRateAction) async -> ShortcutOutcome {
        let showing = Activity<NOOPActivityAttributes>.activities.contains(where: Self.isShowing)
        let turnOn: Bool
        switch action {
        case .on: turnOn = true
        case .off: turnOn = false
        case .toggle: turnOn = !showing
        }
        if turnOn, !authInfo.areActivitiesEnabled { return .disabledInSettings }
        UserDefaults.standard.set(turnOn, forKey: UnitPrefs.liveActivityKey)
        if !turnOn {
            refreshBanner()
            await waitForEnding()
            return .off
        }
        // A press straight after turning it off must not land on the banner still leaving.
        await waitForEnding()
        guard !standsAside() else { return .liftShowing }
        refreshBanner(appActive: true, requested: true)
        return activity == nil ? .refused : .on
    }

    private func waitForEnding() async {
        for _ in 0..<40 where isEnding {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// NOOP came on screen, the only time iOS lets it start the banner: offered now rather than at the next heart-rate
    /// change, which a strap off the wrist may not bring for a long while. Said by the caller, from the scene phase,
    /// because `applicationState` can still read inactive while the scene turns active.
    func appBecameActive() {
        refreshBanner(appActive: true)
    }

    /// #911: recovery and effort come from the SAME shared `Repository.widgetAnchor` the widget and the watch use, so
    /// the banner cannot name a different day at the rollover; memoized, because this runs on every heart-rate tick
    /// (re-deriving it once scanned the whole history, #1051).
    /// Pushes the banner now, for a Lock Screen button: iOS suspends the app again within moments, before the
    /// main-queue hop that `AuraBannerFocus.changed` takes.
    func pushNow() { refreshBanner() }

    private func refreshBanner(appActive: Bool? = nil, requested: Bool = false) {
        guard let model else { return }
        // With no strap connected, the Fitbit's live heart rate counts as a link (Fitbit step 6b).
        let fitbit = !model.live.connected && FitbitLiveLink.shared.streaming
        let connected = model.live.connected || fitbit
        let day = model.repo.cachedWidgetAnchor()
        update(bpm: connected ? (model.bpm ?? model.live.heartRate) : nil,
               recovery: day?.recovery.map { Int($0.rounded()) }, connected: connected, fitbit: fitbit, standsAside: standsAside(),
               appActive: appActive ?? (UIApplication.shared.applicationState == .active), requested: requested,
               effort: day?.strain.map { Int($0.rounded()) },
               workout: Self.workout(model.activeWorkout, meters: model.gpsRecorder.distanceM,
                                     secPerKm: model.gpsRecorder.paceSecPerKm,
                                     routed: model.gpsRecorder.isRecording || model.gpsRecorder.isPaused),
               focus: AuraBannerFocus.shared.focus())
        // A WHOOP 4.0 sends heart rate off screen only while asked. A session needs it with or without its banner.
        model.ble.setBannerHeartRate(model.activeWorkout != nil || lifting() ? .session
                                     : isCarrying && UnitPrefs.liveActivityEnabled() ? .allDay : .none)
    }

    /// The running session as the banner shows it, or nil when none is recording.
    static func workout(_ active: AppModel.ActiveWorkout?, meters: Double = 0, secPerKm: Double? = nil,
                        routed: Bool = false, now: Date = Date()) -> NOOPActivityAttributes.Workout? {
        guard let active else { return nil }
        let paused = active.isPaused ? Int(active.elapsed(at: now).rounded(.down)) : nil
        var w = NOOPActivityAttributes.Workout(sport: active.sport, symbol: NoopFitnessCardioLive.symbol(for: active.sport),
                                               clockStart: active.start.addingTimeInterval(active.pausedDuration),
                                               pausedElapsed: paused)
        switch active.goal {
        case .time(let s)?:
            w.goalSeconds = s
            w.goalLabel = "of \(NoopCardioGoalText.clock(s))"
        case .distance(let m)?:
            // In hundredths, so the banner is pushed about a hundred times over the whole distance.
            w.goalFraction = (min(1, meters / m) * 100).rounded(.down) / 100
            w.goalLabel = NoopCardioGoalText.progress(meters, of: m)
        case nil: break
        }
        if active.goal != nil { w.goalReached = active.goalReached }
        // The sport's own figures, rounded to what the banner shows, so a push is only due when one of them moves.
        let kind = NOOPActivityAttributes.Workout.Kind.of(sport: active.sport, routed: routed)
        w.kind = kind
        if kind.usesRoute {
            w.miles = NoopDistance.miles ? true : nil
            w.meters = (max(0, meters) / 10).rounded(.down) * 10
            // Pace over the first few metres is noise; the live screen shows it from 50 m on, and so does the banner.
            w.secPerKm = meters >= 50 ? secPerKm.flatMap { $0 > 0 && $0 < 3600 ? $0.rounded() : nil } : nil
        }
        w.avgBpm = active.avgHr > 0 ? active.avgHr : nil
        w.peakBpm = active.peakHr > 0 ? active.peakHr : nil
        w.strain = active.liveStrain > 0 ? (active.liveStrain * 10).rounded() / 10 : nil
        return w
    }

    /// The running figures move often; each is pushed at most this often, so iOS does not hold the banner back.
    static let figuresEvery: TimeInterval = 5

    /// The banner as it looks, without the moment each heart-rate tick stamps on it. Every tick sets `sampledAt` to now,
    /// so compared whole the banner always "changed" and went out every 2 s, about 80 % of Aura's background CPU in the
    /// widget extension (measured 10 Nov 2026). Compared this way it goes out when anything shown changes, as fast as
    /// before, and an unchanged one is refreshed every `staleAfter / 2` with a fresh time.
    static func untimed(_ s: NOOPActivityAttributes.ContentState) -> NOOPActivityAttributes.ContentState {
        var c = s
        c.sampledAt = nil
        c.lastSampledAt = nil
        return c
    }

    /// Whether the banner reads over the wearer's ceiling (`NOOPLiveActivity.overCeiling`), which changes its line.
    static func overCeiling(_ s: NOOPActivityAttributes.ContentState?) -> Bool {
        guard let bpm = s?.bpm, let ceiling = s?.ceilingBPM else { return false }
        return bpm > ceiling
    }

    /// The banner without its recent-reading graph and its "last reading" figure: off screen these alone wait for
    /// `LiveHRBannerPushPolicy.offScreenRefresh`. `lastBPM` follows the heart rate on every reading and is drawn only
    /// with the dash, which is pushed at once with the current one.
    nonisolated static func withoutGraph(_ s: NOOPActivityAttributes.ContentState) -> NOOPActivityAttributes.ContentState {
        var c = s
        c.recent = nil
        c.lastBPM = nil
        return c
    }

    /// Drive the activity from the latest live values (`LiveHRBannerLifecycle` decides start / push / end). Starts
    /// only in the foreground (`appActive`), with the strap CONNECTED (the live link, not the sticky "paired" flag),
    /// before a heart rate arrives if need be; a running banner shows the dash through a dropped link or a strap
    /// that is not measuring, and ends only when its switch is off or the Lift Log banner takes the screen
    /// (`standsAside`). Pushed when what it shows changes, and often enough to stay fresh (`LiveHRBannerPushPolicy`,
    /// `staleAfter`).
    private func update(bpm: Int?, recovery: Int?, connected: Bool, fitbit: Bool = false, standsAside: Bool, appActive: Bool, requested: Bool = false,
                        effort: Int?, workout recording: NOOPActivityAttributes.Workout?,
                        focus: NOOPActivityAttributes.Focus? = nil) {
        guard authInfo.areActivitiesEnabled else { return }
        #if DEBUG
        // The simulator preview owns the banner; with no strap this would push "no reading" over it.
        if CommandLine.arguments.contains("--noop-live-hr-preview") { return }
        #endif

        // A banner iOS ended (after about eight hours) or the user swiped away is gone: forget it, so the next time
        // NOOP is on screen it starts one again rather than pushing to nothing. (One NOOP is ending is not gone yet.)
        var endedByIOS = false
        if !isEnding, let activity, !Self.isShowing(activity) {
            endedByIOS = Self.listed(activity) == .ended
            self.activity = nil
            shownState = nil
            startedAt = nil
            log((Self.listed(activity) == .ended ? "ended by iOS" : "gone from the Lock Screen (dismissed)")
                + "; started again when NOOP is next on screen")
        }
        // Re-adopt an activity that outlived a previous app session. ActivityKit keeps Live Activities
        // alive across launches/relaunches, but a fresh controller starts with `activity == nil`, so
        // without recovering the handle here we can neither update nor END an already-showing activity
        // — which made the #336 opt-out a no-op (#341: toggle off, heart stays) and risked spawning a
        // duplicate on the start path below. Done on the HR tick rather than in `init` because
        // `Activity.activities` isn't reliably hydrated at the instant of process launch. A banner iOS ended is
        // removed here too, whichever run fed it: it can only show its last number.
        if activity == nil {
            let listed = Activity<NOOPActivityAttributes>.activities
            // Fed by an earlier run of Aura and ended by iOS since: this run is the first to see it.
            if listed.contains(where: { Self.listed($0) == .ended && !removing.contains($0.id) }) { endedByIOS = true }
            removeLeftovers(listed, beside: nil)
            if let adopted = listed.first(where: Self.isShowing) {
                activity = adopted
                startedAt = (UserDefaults.standard.dictionary(forKey: Self.startedKey)?[adopted.id] as? Double)
                    .map(Date.init(timeIntervalSince1970:))
                log("picked up the one already on the Lock Screen")
            }
        }

        // The switch (#336) and the gym banner on screen end it; nothing that passes does (`LiveHRBannerLifecycle`).
        let now = Date()
        let timing = focus?.timer != nil
        let shows = LiveHRBannerLifecycle.shows(allDay: UnitPrefs.liveActivityEnabled(),
                                                workoutSwitch: UnitPrefs.workoutLiveActivityEnabled(),
                                                recording: recording != nil, timing: timing)
        let workout = shows.workout ? recording : nil
        // iOS stopped a banner the wearer still wants, and only Aura on screen may start another: say so, once.
        if endedByIOS, activity == nil, !appActive, shows.wanted, !standsAside, connected {
            Task { await AuraNotices.bannerEnded() }
        }
        let age = startedAt.map { now.timeIntervalSince($0) }
        let step = LiveHRBannerLifecycle.step(
            // A recorded session brings the banner up even without a strap: its controls are worth having.
            // A recorded workout keeps its banner with the all-day switch off, which is about battery; the workout's
            // controls are wanted either way (vex, 27 Nov 2026) and have a switch of their own.
            // A running timer does the same: without the banner its +1 min and Stop had nowhere to show.
            switchOn: shows.wanted, standsAside: standsAside,
            linkUp: connected || workout != nil || timing || requested,
            showing: activity != nil, age: age, appActive: appActive)
        // A banner a strapless session or timer brought up has nothing left to show once it ends.
        if workout == nil, !timing, !connected, activity != nil,
           shownState?.workout != nil || shownState?.focus?.timer != nil, !isEnding {
            isEnding = true
            log("ended: its session or timer finished and no strap is connected")
            Task { await end() }
            return
        }
        switch step {
        case .nothing: return
        case .end:
            guard !isEnding else { return }
            isEnding = true
            log(shows.wanted ? "ended: the Lift Log banner takes its place" : "ended: its switch is off")
            Task { await end() }
            return
        case .start, .push, .renew: break
        }

        // Link down: the dash, never the last number (`bonded` stays true across a disconnect, and keying off it once
        // left a fabricated "live" HR standing). No timed end: a timer in a suspended app fires at its next wake,
        // which is typically the strap coming back — exactly when the banner should stay.
        // Aura's banner (NOOPLiveActivity) also states when the figure was taken, the last reading once the
        // link drops, and the wearer's zone and ceiling.
        let shown = connected ? bpm : nil
        if let shown, shown > 0 { lastShownBPM = shown; lastShownAt = now }
        // The Ring banner's line: one reading every 15 s, the last five minutes.
        if let shown, shown > 0, now.timeIntervalSince(recentBPM.last?.at ?? .distantPast) >= 15 {
            recentBPM.append((now, shown))
        }
        recentBPM.removeAll { now.timeIntervalSince($0.at) > 300 }
        let state = NOOPActivityAttributes.ContentState(
            bpm: shown, recovery: recovery, bonded: connected, effort: effort,
            sampledAt: shown == nil ? nil : now, lastBPM: lastShownBPM, lastSampledAt: lastShownAt,
            zoneNumber: shown.flatMap { b in model.map { $0.profile.hrZoneSet.zoneNumber(forBPM: Double(b)) } },
            ceilingBPM: model?.liveActivityCeilingBPM,
            workout: workout,
            // The strap's pack and charge: a Fitbit's battery is Google's, not this banner's.
            charging: connected && !fitbit && model?.live.charging == true ? true : nil,
            batteryPct: connected && !fitbit ? model?.live.batteryPct.map { Int($0.rounded()) } : nil,
            focus: focus,
            recent: shown == nil || recentBPM.count < 2 ? nil : recentBPM.map(\.bpm),
            source: fitbit && shown != nil ? "Fitbit" : nil)

        if step == .renew, activity != nil {
            // The fresh banner first, then the old one goes, so the Lock Screen is never without one; if iOS refuses
            // the fresh one, the old one stays.
            if start(state, at: now) {
                log("renewed after \(age.map { "\(Int($0 / 60)) min" } ?? "an unknown time"), "
                    + "so iOS's eight-hour limit starts again")
                removeLeftovers(Activity<NOOPActivityAttributes>.activities, beside: activity)
                AuraBannerFocus.shared.absorbStandalone()
            }
        } else if let activity {
            // The number giving way to the dash (the strap off the wrist, the link dropping) is pushed at once: no
            // tick follows it, so a push skipped for spacing would leave the last number standing.
            // A session starting, pausing or ending is pushed at once, like the dash: a tap on Pause that waited
            // for the next heart-rate tick would look ignored, and with no strap there may be no tick.
            // Going on or off the pack, and each whole percent while charging, is pushed at once too.
            // A session's running figures (distance, pace, strain) wait for `figuresEvery`.
            let figuresDue = shownState?.workout != state.workout
                && now.timeIntervalSince(lastPush) >= Self.figuresEvery
            guard shownState?.workout?.edges != state.workout?.edges
                    || shownState?.focus != state.focus
                    || figuresDue
                    || shownState?.charging != state.charging
                    || (state.charging == true && shownState?.batteryPct != state.batteryPct)
                    || LiveHRBannerPushPolicy.due(shown: shownState.map(Self.untimed), next: Self.untimed(state), reading: \.bpm,
                                                  sinceLastPush: now.timeIntervalSince(lastPush),
                                                  lastStaleAfter: lastStaleAfter ?? Self.staleAfter,
                                                  onScreen: appActive, lastPushOnScreen: lastPushOnScreen,
                                                  owed: pushOwed,
                                                  crossesLine: Self.overCeiling(shownState) != Self.overCeiling(state),
                                                  steady: Self.withoutGraph) else { return }
            if let shown = shownState, (shown.bpm == nil) != (state.bpm == nil) { logReading(state) }
            lastPush = now
            shownState = state
            pushOwed = false
            lastPushOnScreen = appActive
            let staleAfter = appActive ? Self.staleAfter : LiveHRBannerPushPolicy.offScreenStaleAfter
            lastStaleAfter = staleAfter
            let staleDate = now.addingTimeInterval(staleAfter)
            Task { await activity.update(ActivityContent(state: state, staleDate: staleDate)) }
            countPush(onScreen: appActive, at: now)
        } else if start(state, at: now) {
            log(state.bpm == nil ? "started, showing – until a heart rate arrives" : "started")
            removeLeftovers(Activity<NOOPActivityAttributes>.activities, beside: activity)
            AuraBannerFocus.shared.absorbStandalone()
        }
    }

    /// Removes at once each banner in `listed` that `LiveHRBannerLifecycle.removes` says goes: one iOS has ended, which
    /// stays on the Lock Screen frozen on its last number and takes no update, and — once NOOP has started `fresh` —
    /// any other one still showing. Each removal of an ended one leaves a line: it is what a second banner beside the
    /// live one would have been.
    private func removeLeftovers(_ listed: [Activity<NOOPActivityAttributes>],
                                 beside fresh: Activity<NOOPActivityAttributes>?) {
        for act in listed where act.id != fresh?.id {
            let state = Self.listed(act)
            guard LiveHRBannerLifecycle.removes(state, besideFresh: fresh != nil),
                  removing.insert(act.id).inserted else { continue }
            if state == .ended { log("removed one iOS had ended, which could only show its last number") }
            Task { await act.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// Ask iOS for a new banner, which it grants only while NOOP is on screen. Returns whether it did.
    @discardableResult
    private func start(_ state: NOOPActivityAttributes.ContentState, at now: Date) -> Bool {
        // Set the start gate SYNCHRONOUSLY before any await so a second `update` arriving on the
        // main actor while `Activity.request` is still in flight bails here instead of issuing a
        // second request. The 2-second throttle above only guards the update path.
        guard !isStarting else { return false }
        isStarting = true
        defer { isStarting = false }
        do {
            let started = try Activity.request(
                attributes: NOOPActivityAttributes(title: String(localized: "Live HR")),
                content: ActivityContent(state: state, staleDate: now.addingTimeInterval(Self.staleAfter)),
                pushType: nil
            )
            activity = started
            startedAt = now
            AuraNotices.bannerBack()
            UserDefaults.standard.set([started.id: now.timeIntervalSince1970], forKey: Self.startedKey)
            lastPush = now
            pushOwed = false
            lastPushOnScreen = true
            lastStaleAfter = Self.staleAfter
            shownState = state
            refusalLogged = false
            countPush(onScreen: true, at: now)
            return true
        } catch {
            if !refusalLogged {
                refusalLogged = true
                log("iOS did not start it: \(error.localizedDescription)")
            }
            return false
        }
    }

    /// Counts one push; once an hour has passed since the count began, logs
    /// "Live HR banner: banner pushes: 12 on, 58 off in the last 60 min" and starts again.
    private func countPush(onScreen: Bool, at now: Date) {
        if onScreen { pushesOn += 1 } else { pushesOff += 1 }
        guard let since = countedSince else { countedSince = now; return }
        let minutes = Int(now.timeIntervalSince(since) / 60)
        guard minutes >= 60 else { return }
        log("banner pushes: \(pushesOn) on, \(pushesOff) off in the last \(minutes) min")
        pushesOn = 0
        pushesOff = 0
        countedSince = now
    }

    /// The banner turning to the dash, or back to a number: pushed at once (`LiveHRBannerPushPolicy`), and logged.
    private func logReading(_ state: NOOPActivityAttributes.ContentState) {
        if state.bpm != nil {
            log("heart rate again")
        } else {
            log(state.bonded ? "– (strap connected, no heart rate)" : "– (strap not connected)")
        }
    }

    /// One line in NOOP's strap log for each thing that happens to the banner: started, picked up, renewed, ended,
    /// gone, and each turn to the dash and back. Rare, so always on. A tester's banner once showed the dash for a
    /// strap he was wearing, and a log without a word about the banner could not say why (24 Sep 2026).
    private func log(_ line: String) {
        model?.live.append(log: AppModel.stamped("Live HR banner: " + line))
    }

    /// Still on the Lock Screen and able to take an update: not ended by iOS, the user or NOOP.
    private static func isShowing(_ activity: Activity<NOOPActivityAttributes>) -> Bool {
        listed(activity) == .showing
    }

    /// The banner's state in `LiveHRBannerLifecycle`'s terms. `pending` (a start iOS 26 schedules) never comes from
    /// NOOP, which only starts banners at once, so it counts as gone: not NOOP's to feed or remove.
    private static func listed(_ activity: Activity<NOOPActivityAttributes>) -> LiveHRBannerLifecycle.Listed {
        switch activity.activityState {
        case .active, .stale: return .showing
        case .ended: return .ended
        default: return .gone
        }
    }

    private func end() async {
        // End every NOOP Live Activity, not just our cached handle — covers a straggler from a prior
        // session we never re-adopted (#341) and any rare duplicate. Iterating the live list is the
        // only way to reach activities this controller instance never started.
        for act in Activity<NOOPActivityAttributes>.activities {
            await act.end(nil, dismissalPolicy: .immediate)
        }
        self.activity = nil
        shownState = nil
        startedAt = nil
        isEnding = false
    }
}
#endif

#if DEBUG
/// Simulator check for the heart-rate island: `--noop-live-hr-preview` starts one with a sample reading,
/// since a simulator has no strap. Debug builds only; never in a release.
enum LiveHRIslandPreview {
    @MainActor static func startIfRequested() {
        let args = CommandLine.arguments
        guard let flag = args.firstIndex(of: "--noop-live-hr-preview") else { return }
        let now = Date()
        // `--noop-live-hr-preview water|streak|timer` shows that focus in place of the pulse.
        let kind = args.indices.contains(flag + 1) ? args[flag + 1] : ""
        let focus: NOOPActivityAttributes.Focus? = switch kind {
        case "water": .init(water: .init(drankMl: 1_330, goalMl: 3_700, glassMl: 250,
                                         behindAt: now.addingTimeInterval(-600), behindMl: 1_980))
        case "streak": .init(streak: StreakLiveActivityController.atRisk(
            days: 12, deadline: Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now)) ?? now, wearLeft: 100 * 60, freezeHeld: false))
        case "timer": .init(timer: .init(label: "Eggs", endsAt: now.addingTimeInterval(7 * 60)))
        default: nil
        }
        let state = NOOPActivityAttributes.ContentState(
            bpm: 132, recovery: nil, bonded: true, sampledAt: now.addingTimeInterval(-13),
            zoneNumber: 3, ceilingBPM: nil, focus: focus,
            recent: [118, 121, 124, 122, 127, 130, 128, 126, 129, 133, 131, 132])
        let content = ActivityContent(state: state, staleDate: now.addingTimeInterval(600))
        // After the app's own controller has settled (it pushes "no reading" with no strap attached).
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            let open = Activity<NOOPActivityAttributes>.activities
            if open.isEmpty {
                _ = try? Activity.request(attributes: NOOPActivityAttributes(title: "Live HR"),
                                          content: content, pushType: nil)
            }
            for act in open { await act.update(content) }
        }
    }
}
#endif
