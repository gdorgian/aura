#if os(iOS)
import Biscuit
import Combine
import Observation
import StrandAnalytics
import StrandFitness
import SwiftUI

// The app's side of Biscuit: the haptic for each reaction, the poke count it keeps for life, the
// lines it says at milestones, and the coat it wears.

extension BiscuitReaction {
    /// The haptic each reaction lands with: soft while it is enjoying itself, a thud once it is cross.
    var haptic: NoopHaptics.Kind {
        switch self {
        case .pat: .settle
        case .giggle: .giggle
        case .startle: .edge
        case .wince, .wink: .tick
        case .bounce: .plop
        case .eyeRoll, .angry: .grumble
        case .ignore: .pass
        case .squish, .purr: .squish
        }
    }

    /// A squish and a stroke are touches still going on; every other reaction answers a finished poke.
    var isPoke: Bool { self != .squish && self != .purr }
}

extension BiscuitColor {
    var swiftUI: Color { Color(red: red, green: green, blue: blue) }

    /// The coat for a recovery score: green in its green band, amber in its red one, teal between and
    /// on a day with no score.
    static func recovery(_ score: Double?) -> BiscuitColor {
        guard let score else { return .resting }
        return score >= 67 ? .goodRecovery : score < 34 ? .lowRecovery : .resting
    }
}

/// The mood Biscuit wears when nothing in the moment overrides it: read from the day, in one order
/// everywhere it appears, so the tab bar and the widget never disagree.
struct NoopBiscuitDay {
    var recovery: Double?
    /// Last night's HRV fell below the wearer's normal band.
    var hrvDip = false
    var trainedToday = false
    /// The wear streak reached one of its rungs today (3, 7, 14, 30…).
    var milestoneToday = false
    /// A trophy tier landed today; `grandMedalToday` when it was Tier IV, Tier V or a rare medal.
    var tierUpToday = false
    var grandMedalToday = false
    /// A live wear streak that ends tonight unless the band goes on.
    var streakAtRisk = false
    /// The wear streak broke and has not started again; its best stays.
    var streakBroke = false
    /// Today's strain sits inside its target band, or has gone past it.
    var strainOnTarget = false
    var strainPastTarget = false
    /// The latest scored stress hour is at the top of the 0–3 scale.
    var stressHigh = false
    /// Two or more vitals sit outside their bands, as the Vitals card says "to watch".
    var vitalsOff = false
    /// The day has loaded with no heart rate in it: the strap is not on.
    var noHeartRate = false
    /// Last night's sleep score, 0–1.
    var sleepScore: Double?
    /// When the wearer woke today. Low recovery only makes Biscuit sleepy for a while after it.
    var wokeAt: Date?
    /// Overnight resting heart rate, and today's five-minute heart-rate means (Unix seconds).
    var restingHR: Double?
    var dayHR: [(ts: Int, bpm: Double)] = []

    /// How long a poor night shows on Biscuit's face after waking.
    static let grogginess: TimeInterval = 2 * 3600

    /// The mean heart rate over the 30 minutes before `now`, if any was read in them.
    func recentHR(at now: Date) -> Double? {
        let from = Int(now.timeIntervalSince1970) - 1800, to = Int(now.timeIntervalSince1970)
        let bpm = dayHR.filter { $0.ts >= from && $0.ts <= to }.map(\.bpm)
        return bpm.isEmpty ? nil : bpm.reduce(0, +) / Double(bpm.count)
    }

    /// First match wins. `canSleep` lets Biscuit fall asleep at night where it is only around (the
    /// tab bar, the widget); where the wearer is talking to it, it is only sleepy. `sessionLive` is
    /// for the tab bar, which sits over a live session.
    func mood(at now: Date = Date(), canSleep: Bool = false, sessionLive: Bool = false,
              calendar: Calendar = .current) -> BiscuitMood {
        let hour = calendar.component(.hour, from: now)
        let lateNight = hour >= 23 || hour < 5
        let morning = hour < 12
        if milestoneToday { return .radiant }
        if sessionLive { return .focused }
        if grandMedalToday { return .radiant }
        if tierUpToday || trainedToday { return .proud }
        if streakAtRisk, hour >= 18 { return .worried }
        if lateNight { return canSleep ? .asleep : .sleepy }
        if streakBroke, morning { return .sad }
        if strainPastTarget { return .overwhelmed }
        // A poor night shows only while the wearer is waking up; after that Biscuit follows the heart.
        let groggy = wokeAt.map { now.timeIntervalSince($0) < Self.grogginess } ?? true
        if stressHigh || (groggy && vitalsOff) { return .worried }
        if groggy, let recovery, recovery < 34 { return .sleepy }
        if groggy, hrvDip { return .sleepy }
        if noHeartRate, hour >= 10 { return .skeptical }
        if let sleepScore, sleepScore >= 0.9, morning { return .delighted }
        if strainOnTarget { return .confident }
        // Up and moving, awake and ordinary, or sitting still: from the last 30 minutes against resting.
        if !groggy, let resting = restingHR, let recent = recentHR(at: now) {
            let lift = recent - resting
            if lift >= 25 { return .playful }
            if lift <= 5 { return .calm }
            return (recovery ?? 0) >= 67 ? .happy : .neutral
        }
        if let recovery, recovery >= 67 { return calendar.isDateInWeekend(now) ? .playful : .happy }
        // Calm's half-lidded eyes are for winding down; through the day an ordinary one is open-eyed.
        return hour >= 20 ? .calm : .neutral
    }

    /// What Biscuit wears for the moment. One thing on its head, by priority: coach gear while a
    /// session runs, the crown on a milestone day, the nightcap at bedtime.
    func outfits(at now: Date = Date(), sessionLive: Bool, calendar: Calendar = .current) -> Set<BiscuitOutfit> {
        let hour = calendar.component(.hour, from: now)
        var outfits: Set<BiscuitOutfit> = []
        if sessionLive { outfits.insert(.coach) }
        else if milestoneToday { outfits.insert(.crown) }
        else if hour >= 22 || hour < 5 { outfits.insert(.nightcap) }
        return outfits
    }

    /// Today as the shell's stores have it.
    @MainActor
    static func current(_ record: NoopDayRecord?, goals: NoopGoalsStore = .shared) -> NoopBiscuitDay {
        var day = NoopBiscuitDay()
        if let record, record.loaded {
            day.recovery = record.rings.recovery
            if let hrv = record.vitals.first(where: { $0.key == "hrv" }) { day.hrvDip = hrv.value < hrv.low }
            if let strain = record.rings.strain, let target = record.rings.strainTarget {
                day.strainOnTarget = target.contains(strain / 100)
                day.strainPastTarget = strain / 100 > target.upperBound
            }
            day.stressHigh = record.stressLevel.map { NoopDayRecord.stressStep($0) >= 2 } ?? false
            day.vitalsOff = record.vitalsOut >= 2
            day.noHeartRate = record.dayHRPoints.isEmpty
            day.sleepScore = record.rings.sleep
            day.wokeAt = record.rest.latest?.endDate
            day.restingHR = record.vitals.first(where: { $0.key == "rhr" })?.value
            day.dayHR = record.dayHRPoints.map { ($0.ts, $0.bpm) }
        }
        if let streak = goals.streak { day.trainedToday = streak.todayCover == .trained }
        // The streak is the wear streak (U-D1).
        let progress = NoopProgressStore.shared
        if let wear = progress.wear {
            day.milestoneToday = progress.rungReached(on: Date()) != nil
            day.streakAtRisk = progress.streakAtRisk
            day.streakBroke = wear.current == 0 && wear.best > 0
        }
        // Tiers earned in the last half day (an overnight one is dated the night before), and today's.
        let now = Date()
        for (id, date) in progress.awarded where now.timeIntervalSince(date) < 12 * 3_600 || Calendar.current.isDate(date, inSameDayAs: now) {
            guard let (t, tier) = ProgressRules.trophyTier(id) else { continue }
            day.tierUpToday = true
            if t.family == .rare || tier >= 4 { day.grandMedalToday = true }
        }
        return day
    }
}

/// Every poke Biscuit has ever had, and what it says when the count passes a milestone.
@MainActor
@Observable
final class NoopBiscuitPokes {
    static let shared = NoopBiscuitPokes()
    private static let countKey = "noop.biscuit.pokes"

    private(set) var count = UserDefaults.standard.integer(forKey: countKey)
    /// The milestone line, shown for a few seconds under Biscuit.
    private(set) var line: String?

    /// The reward for the 500th poke.
    static let toastedAt = 500

    /// In Biscuit's own voice: a little more put-upon at each one.
    private static let milestones: [Int: String] = [
        10: "Ten pokes. I'm keeping count, you know.",
        25: "Twenty-five. I'm a biscuit, not a button.",
        50: "Fifty. That side is officially crumbly.",
        100: "A hundred pokes. This is going in my diary.",
        250: "Two hundred and fifty. Do you poke your toaster too?",
        toastedAt: "Five hundred. Fine. You've earned my toasted coat — it's in Svea settings.",
        1000: "A thousand. I give up. We're friends now."
    ]

    @ObservationIgnored private var lineTask: Task<Void, Never>?

    func poked() {
        count += 1
        UserDefaults.standard.set(count, forKey: Self.countKey)
        guard let said = Self.milestones[count] else { return }
        line = said
        NoopBiscuitStyle.play(.milestone)
        lineTask?.cancel()
        lineTask = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            line = nil
        }
    }

    /// The coat to wear on a day with this recovery: the wearer's choice, or the day's colour.
    func coat(recovery: Double?) -> BiscuitColor {
        NoopBiscuitStyle.shared.coatColor(recovery: recovery)
    }
}

/// Biscuit in the tab bar's middle slot, where the + was: a tap opens Add, a hold opens Svea. It is
/// alive all day but frugal, drawing only while it blinks, glances, breathes or reacts, and it answers
/// the app around it: a look toward the tab you pick, a glance along a scroll, a hop when something is
/// logged, a celebration on a milestone, and sleep in its nightcap late at night.
/// The two opt-ins in Settings > AI. Biscuit is a beta that sits under the AI companion, so it is
/// only ever on with her.
enum NoopAISwitches {
    static let companionKey = "noop.ai.companion"
    static let biscuitKey = "noop.ai.biscuit"

    static var companionOn: Bool { UserDefaults.standard.bool(forKey: companionKey) }
    static var biscuitOn: Bool { companionOn && UserDefaults.standard.bool(forKey: biscuitKey) }

    /// First launch with the switch: anyone with a provider connected stays on, so an update breaks
    /// nothing; everyone else starts off. Runs once, and Biscuit starts off for all.
    static func settle(hasProvider: Bool) {
        guard UserDefaults.standard.object(forKey: companionKey) == nil else { return }
        UserDefaults.standard.set(hasProvider, forKey: companionKey)
    }
}

/// Biscuit's whole body quivering as it winds up: fast, small, and easing in and out.
private struct NoopBiscuitTremble: ViewModifier, Animatable {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let t = progress.truncatingRemainder(dividingBy: 1)
        return content.offset(x: 2.2 * sin(.pi * t) * sin(2 * .pi * 15 * t))
    }
}

struct NoopTabBiscuit: View {
    var navigation: NoopNavigation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Held, not observed: the slot never redraws for Biscuit's own frames or wake-ups.
    @State private var biscuit = BiscuitController(mood: .calm, frugal: true, framing: .head)
    private let style = NoopBiscuitStyle.shared
    @Environment(\.auraDayStore) private var dayStore
    @Environment(\.noopLiveBarInset) private var liveBarInset
    @Environment(\.noopWindow) private var window
    /// The glow under it, mirrored here: the controller is not observed.
    @State private var glow = BiscuitColor.resting

    /// Where a finger has pulled Biscuit, and where the app has nudged it (a scroll, a new tab).
    @State private var pull = CGSize.zero
    @State private var nudge = CGSize.zero
    @State private var scrollSettle: Task<Void, Never>?

    /// Crouched as it winds up (1 is flat), and trembling.
    @State private var squash: CGFloat = 0
    @State private var tremble: CGFloat = 0
    /// While it runs, the day's mood stays out of it.
    @State private var tantrum: Task<Void, Never>? { didSet { tantrumSince = Date() } }
    @State private var tantrumSince = Date.distantPast
    /// The wind-up is over well inside this; one that
    /// was cut short never hands the day's mood back, so after this it no longer holds it.
    private static let tantrumLimit: TimeInterval = 8

    /// Its own life on the bar: where it has drifted, its lean into a glide, lying down on the bar's
    /// bottom edge, a roll, a lean toward a tab, and the squash of running into the end of its patch.
    @Environment(\.scenePhase) private var scenePhase
    @State private var motion = NoopBiscuitMotion()
    /// Asleep, the whole body rises and falls with each breath; `breathing` holds for the length of one.
    @State private var sleeping = false
    @State private var breathing = false
    @State private var rest = Rest.awake
    @State private var roaming = false
    /// Bumped to stop a move in the middle and start the wait over.
    @State private var rouse = 0
    @State private var roamer = NoopBiscuitRoamer()
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var bubble: String?
    @State private var bubbleTask: Task<Void, Never>?
    /// The tabs are a rail on a split window and beside a status column (`railShift` in the shell), with Biscuit in it.
    private var inRail: Bool { window.hasRail }
    /// The bubble holds a progression line, so a tap on it counts as a dismissal (`NoopBiscuitProgress`).
    @State private var progressLine = false
    enum Rest { case awake, lying, dozing }
    /// Under its blanket, which keeps it rounder than a nap flat on the bar.
    @State private var tucked = false
    @State private var tuckingIn: Task<Void, Never>?
    /// What it carries from page to page, held apart from this view, which goes away with the bar.
    private let memory = NoopBiscuitStage.memory
    @Environment(Repository.self) private var repo
    @Environment(ProfileStore.self) private var profile
    /// How far it goes either way: short of the Trends and Fitness icons.
    private static let roamReach: CGFloat = 28

    private var onSvea: Bool { navigation.route.act == .svea }
    private var covered: Bool { navigation.addSheetPresented || navigation.overlay != nil }
    /// Something bigger is up over the page: a medal, a chip, a finished workout, an urge.
    private var occupied: Bool {
        navigation.celebrating || navigation.chipUp || navigation.cardioFinish != nil || navigation.soberUrge != nil
            || navigation.fitnessSheet != nil
    }

    /// It moves about only when someone could see it and nothing else has it: never in Low Power Mode,
    /// with Reduce Motion, in the background, under a sheet, or while a scripted moment runs.
    private var mayRoam: Bool {
        !reduceMotion && !lowPower && scenePhase == .active && !onSvea && !covered
            && tantrum == nil
    }

    /// Biscuit's patch: the middle of the bar and a little above its top edge. It rests in the middle
    /// and moves about inside it, never past it.
    private static let area = CGSize(width: 104, height: 78)
    private static let reach = CGSize(width: 22, height: 12)

    var body: some View {
        ZStack {
            // The light Biscuit gives off, stretched across the bar's glass. It stays in the middle and
            // spreads outward from there, wherever Biscuit drifts.
            NoopBiscuitGlow(color: glow.swiftUI)
                .offset(y: 12)
                .opacity(onSvea ? 0 : 1)
                .animation(.smooth(duration: 0.5), value: onSvea)
                .animation(.smooth(duration: 0.6), value: glow)
                .allowsHitTesting(false)
            biscuitView
                .overlay(alignment: inRail ? .leading : .bottom) {
                    // Out of its head: the cloud's last puff just clears the top of the hat. In the rail of a split
                    // window (the status column at the screen's edge) it stands beside Biscuit, toward the page.
                    if let bubble, !onSvea {
                        NoopBiscuitThought(text: bubble)
                            .fixedSize()
                            .padding(.bottom, inRail ? 0 : 56 + (biscuit.look == .umbrella ? 26 : 0))
                            .modifier(NoopBiscuitCarried(motion: motion, part: .lie, by: CGSize(width: 0, height: inRail ? 0 : 20)))
                            .alignmentGuide(.leading) { inRail ? $0[.trailing] + NoopSpace.xs : $0[.leading] }
                            .onTapGesture {
                                if progressLine { NoopBiscuitProgress.dismissed() }
                                hush()
                            }
                            .transition(reduceMotion ? .opacity : .asymmetric(
                                insertion: .identity,
                                removal: .modifier(active: NoopFogFade(amount: 1), identity: NoopFogFade(amount: 0))))
                    }
                }
                .offset(x: pull.width + nudge.width, y: pull.height + nudge.height)
                .modifier(NoopBiscuitCarried(motion: motion, part: .x, by: CGSize(width: 1, height: 0)))
        }
        .frame(width: Self.area.width, height: Self.area.height)
        .overlay {
            // Still, unlike Biscuit: a way out does not wander. Back down to the bar's middle, as the
            // patch sits a little above it.
            if onSvea {
                NoopIconButton(systemImage: "chevron.down", label: "Close Svea", action: goHome)
                    .offset(y: 8)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .animation(.smooth(duration: 0.25), value: onSvea)
        // Centred a little above the bar's middle: it stands proud of the top edge and still fills the
        // bar below, with no empty strip under it.
        .offset(y: -8)
    }

    /// Closes Svea; Biscuit comes back up with the bar.
    private func goHome() {
        NoopBiscuitStyle.play(.settle)
        navigation.closeSvea()
    }

    /// Crouches and quivers as it charges, then springs and Svea's page opens, ready to be asked.
    private func callSvea() {
        tantrum?.cancel()
        guard !reduceMotion else {
            NoopBiscuitStyle.play(.settle)
            openSvea()
            return
        }
        tantrum = Task { @MainActor in
            NoopBiscuitStyle.play(.crouch)
            biscuit.mood = .focused
            withAnimation(.easeOut(duration: 0.34)) { squash = 0.72 }
            withAnimation(.linear(duration: 0.34)) { tremble += 1 }
            try? await Task.sleep(for: .seconds(0.34))
            guard !Task.isCancelled else { return }
            NoopBiscuitStyle.play(.lift)
            withAnimation(.spring(duration: 0.3, bounce: 0.4)) { squash = 0 }
            openSvea()
            tantrum = nil
            dress()
        }
    }

    private func openSvea() {
        navigation.reset(to: .coach)
        navigation.askFocusRequest += 1
    }

    /// A finger's pull, eased off as it nears the edge of Biscuit's patch.
    private static func resisted(_ travel: CGSize) -> CGSize {
        func ease(_ x: CGFloat, _ limit: CGFloat) -> CGFloat { limit * tanh(x / limit) }
        return CGSize(width: ease(travel.width, reach.width), height: ease(travel.height, reach.height))
    }

    /// A short move toward `offset` that settles back to the middle.
    private func lean(_ offset: CGSize) {
        withAnimation(.spring(duration: 0.35, bounce: 0.2)) { nudge = offset } completion: {
            withAnimation(.smooth(duration: 0.6)) { nudge = .zero }
        }
    }

    private var biscuitView: some View {
        BiscuitView(controller: biscuit, label: "Add",
                    onTap: { roused(); navigation.plus() },
                    onLongPress: { roused(); callSvea() },
                    onDrag: { travel in
                        roused()
                        if let travel {
                            roamer.pulled = max(roamer.pulled, travel.height)
                            withAnimation(.interactiveSpring(duration: 0.18)) { pull = Self.resisted(travel) }
                        } else {
                            withAnimation(.spring(duration: 0.5, bounce: 0.35)) { pull = .zero }
                            if roamer.pulled > 34 { playBall() }
                            roamer.pulled = 0
                        }
                    })
            .frame(width: 66, height: 66)
            .scaleEffect(x: 1 + 0.3 * squash, y: 1 - 0.34 * squash, anchor: .bottom)
            .modifier(NoopBiscuitTremble(progress: tremble))
            .modifier(NoopBiscuitMoved(motion: motion))
            .background { NoopBiscuitMotionClock(motion: motion) }
            .noopEndless(breathing, settle: .smooth(duration: 0.6)) { t in
                let breath = t < 4.2 ? NoopSwing.at(t, up: 1.8, down: 2.4) : 0
                return NoopPose(scale: CGSize(width: 1 + 0.03 * breath, height: 1 + 0.06 * breath), anchor: .bottom)
            }
            // Svea's page is hers alone; Biscuit is back with the tab bar.
            .allowsHitTesting(!onSvea)
            .accessibilityHidden(onSvea)
            .biscuitReactions(biscuit)
            .accessibilityHint("Hold to talk to Svea")
            .task(id: style.revision) { dress() }
            .onReceive(Publishers.Merge(
                (dayStore?.recordChanges.map { _ in () }.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher()),
                NoopGoalsStore.shared.streakChanges.map { _ in () }.merge(with: NoopProgressStore.shared.wearChanges.map { _ in () })
                    .eraseToAnyPublisher()
            )) { _ in
                let wasMilestone = biscuit.outfits.contains(.crown)
                dress()
                if biscuit.outfits.contains(.crown), !wasMilestone { biscuit.play(.celebrate) }
            }
            .onChange(of: liveBarInset) { _, _ in dress() }
            .task(id: "\(mayRoam)-\(rouse)") { await roam() }
            .task(id: sleeping && mayBreathe) { await breathe() }
            .background(NoopBiscuitSyncWatch { synced() })
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: DispatchQueue.main)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { greetIfDue(); progressLineIfDue() }
            }
            .onChange(of: navigation.route.act == .svea, initial: true) { _, onSvea in
                if onSvea { hush() }
                if biscuit.visible == onSvea { biscuit.play(onSvea ? .hide : .appear) }
                if onSvea, tantrum != nil {
                    tantrum?.cancel()
                    tantrum = nil
                    dress()
                }
            }
            // Bedtime and midnight move the mood and the nightcap without any data changing, and a
            // scripted moment that was cut short lets go of the mood. Rests while it cannot be seen, and
            // catches up the moment it can.
            .task(id: scenePhase == .active && !onSvea && !covered) {
                guard scenePhase == .active, !onSvea, !covered else { return }
                dress()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(60))
                    dress()
                    greetIfDue()
                    progressLineIfDue()
                    momentIfDue()
                }
            }
            // A look toward the tab just picked: the two left of it, or the two right.
            .onChange(of: navigation.selectedTab) { old, new in
                guard old != new else { return }
                roused()
                let left = [.today, .trends].contains(new)
                biscuit.play(left ? .lookLeft : .lookRight)
                lean(CGSize(width: left ? -10 : 10, height: 0))
            }
            .onChange(of: navigation.logRevision) { _, _ in
                roused()
                // What it is about to answer, or is answering, has no hop of its own.
                if mayHop { biscuit.play(.bounce) }
            }
            // A beat after a page, a sheet closing or something to answer, once it can be seen.
            .task(id: MomentCue(route: navigation.route, shown: scenePhase == .active && !onSvea && !covered && !occupied, pending: memory.pending)) {
                repeat {
                    try? await Task.sleep(for: .seconds(0.8))
                    guard !Task.isCancelled else { return }
                } while !memory.pending.isEmpty && (roaming || bubble != nil || biscuit.moment.map { !$0.holds } == true)
                momentIfDue()
            }
            .task(id: WaterCue(seq: repo.hydrationSeq, shown: scenePhase == .active && !onSvea && !covered)) { await readWater() }
            .onChange(of: navigation.journalRevision) { _, _ in
                roused()
                if mayHop { biscuit.play(.nod) }
            }
            .onChange(of: navigation.journalCompleted) { _, _ in if mayHop { biscuit.play(.celebrate) } }
            // Held still while a sheet covers the bar.
            .onChange(of: navigation.addSheetPresented || navigation.overlay != nil, initial: true) { _, covered in
                biscuit.isPaused = covered
            }
            .task {
                try? await Task.sleep(for: .seconds(1.5))
                greetIfDue()
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--biscuit-showcase") { await showcase() }
                if let forced = NoopBiscuitStage.forced {
                    try? await Task.sleep(for: .seconds(5))
                    if forced == .tucked { tuckIn(.dozing) } else { biscuit.perform(forced) }
                }
                // `--noop-biscuit-line <kind>`: once the greeting has cleared, the line (NoopBiscuitProgress).
                if ProcessInfo.processInfo.arguments.contains("--noop-biscuit-line") {
                    try? await Task.sleep(for: .seconds(6.5))
                    progressLineIfDue()
                }
                #endif
            }
            .onAppear {
                biscuit.actsOnItsOwn = true
                NoopTabBarScroll.shared.onScroll = { [weak biscuit] delta in
                    // Reading the page does not wake it from under its blanket; a touch or another tab does.
                    guard !tucked, tuckingIn == nil else { return }
                    roused()
                    biscuit?.reactToScroll(delta: delta)
                    // Carried a little the way the page moves, then back to the middle once it stops.
                    let lift = max(-6, min(6, nudge.height * 0.7 - delta * 0.4))
                    withAnimation(.interactiveSpring(duration: 0.25)) { nudge.height = lift }
                    scrollSettle?.cancel()
                    scrollSettle = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(220))
                        guard !Task.isCancelled else { return }
                        withAnimation(.spring(duration: 0.5, bounce: 0.25)) { nudge.height = 0 }
                    }
                }
            }
    }

    // MARK: A life of its own

    /// The same conditions as moving about, less the scripted moments: a sleeping Biscuit is never in one.
    private var mayBreathe: Bool {
        !reduceMotion && !lowPower && scenePhase == .active && !onSvea && !covered
    }

    /// Slow sleeping breaths: in for 1.8 s, out for 2.4 s, a pause, and again, until it wakes. Only the
    /// whole Biscuit scales, so its drawing never redraws for it.
    private func breathe() async {
        breathing = false
        guard sleeping, mayBreathe else { return }
        while !Task.isCancelled {
            breathing = true
            try? await Task.sleep(for: .seconds(4.25))
            breathing = false
            try? await Task.sleep(for: .seconds(0.95))
        }
    }

    /// Lying down it is sleepy, and dozing it is asleep, whatever the day says.
    private func restMood(_ day: BiscuitMood) -> BiscuitMood {
        switch rest {
        case .awake: day
        case .lying: day == .asleep ? .asleep : .sleepy
        case .dozing: .asleep
        }
    }

    /// The wearer did something. A Biscuit that is down gets up with a start; one that is out on the bar
    /// comes back to the middle, where a tap expects it.
    private func roused() {
        roamer.touched = Date()
        roamer.planner.answered()
        tuckingIn?.cancel()
        tuckingIn = nil
        if biscuit.moment == .tucked { biscuit.endMoment() }
        guard roaming || rest != .awake || motion.target(.x) != 0 || motion.target(.lie) != 0 else { return }
        let wasDown = rest != .awake
        rest = .awake
        roaming = false
        rouse &+= 1
        tucked = false
        backToTheMiddle(reduceMotion ? nil : .spring(0.45, bounce: 0.35), touched: true)
        motion.move(.lie, to: 0, reduceMotion ? nil : .spring(0.45, bounce: 0.35), touched: true)
        if wasDown {
            biscuit.play(.startle)
            dress()
        }
    }

    /// Upright in its place, without unwinding a roll.
    private func backToTheMiddle(_ curve: NoopBiscuitMotion.Curve?, touched: Bool = false) {
        for part in [NoopBiscuitMotion.Part.x, .peek, .tilt, .squash] { motion.move(part, to: 0, curve, touched: touched) }
        motion.move(.spin, to: (motion.target(.spin) / 360).rounded() * 360, curve, touched: touched)
    }

    /// Waits, picks a move for the mood, does it; until something stops it.
    private func roam() async {
        guard mayRoam else {
            // Stopped in the middle of a move: back to the middle, still lying down if it was.
            if roaming {
                roaming = false
                backToTheMiddle(reduceMotion ? nil : .spring(0.4))
            }
            return
        }
        while !Task.isCancelled, rest != .dozing {
            do {
                try await Task.sleep(for: .seconds(roamer.planner.wait(liveliness: style.liveliness)))
                // Not while the wearer is busy with the page above it.
                guard Date().timeIntervalSince(roamer.touched) > 8, !roaming, biscuit.moment == nil || rest == .lying,
                      let action = roamer.planner.next(mood: biscuit.mood, lying: rest == .lying) else { continue }
                roaming = true
                try await perform(action)
                roaming = false
            } catch {
                return
            }
        }
    }

    private func perform(_ action: BiscuitRoamAction) async throws {
        // Carrying something, it keeps further from the tabs.
        let reach = biscuit.look == nil ? Self.roamReach : 18
        let side: CGFloat = Bool.random() ? 1 : -1
        switch action {
        case .wander:
            let slow = [.sad, .embarrassed].contains(biscuit.mood)
            let speed: CGFloat = slow ? 14 : 26
            try await glide(to: side * CGFloat.random(in: 12...reach), speed: speed)
            biscuit.play(.lookAround)
            try await pause(2.6)
            try await glide(to: 0, speed: speed)
        case .sway:
            // Tips its head, then drifts the way it tips: left, right, left, right, each a little wider.
            for (index, toward) in [CGFloat(-1), 1, -1, 1].enumerated() {
                let width = reach * (0.45 + 0.15 * CGFloat(index))
                motion.move(.tilt, to: Double(toward) * 13, .spring(0.3))
                biscuit.play(toward < 0 ? .lookLeft : .lookRight)
                try await pause(0.22)
                motion.move(.x, to: toward * width, .spring(0.55))
                try await pause(0.55)
            }
            // Stops dead in the middle and wobbles, catching its balance.
            motion.move(.x, to: 0, .spring(0.35))
            motion.move(.tilt, to: -16, .spring(0.35))
            try await pause(0.35)
            motion.move(.tilt, to: 0, .spring(1.1, bounce: 0.65))
            biscuit.play(.startle)
            try await pause(1.1)
        case .pace:
            for end in [-reach, reach, -reach, reach] { try await glide(to: end, speed: 60) }
            try await glide(to: 0, speed: 60)
            biscuit.play(.sigh)
        case .peekLeft, .peekRight:
            let toward: CGFloat = action == .peekLeft ? -1 : 1
            try await glide(to: toward * reach, speed: 30)
            motion.move(.peek, to: Double(toward) * 12, .spring(0.4, bounce: 0.2))
            biscuit.play(.peek)
            try await pause(2.4)
            motion.move(.peek, to: 0, .spring(0.4))
            try await glide(to: 0, speed: 30)
        case .roll:
            try await glide(to: -side * reach, speed: 30)
            motion.move(.x, to: side * reach, .eased(.easeInOut, 1.1))
            motion.move(.spin, to: motion.target(.spin) + Double(side) * 360, .eased(.easeInOut, 1.1))
            try await pause(1.1)
            biscuit.play(.shake)
            try await pause(0.8)
            try await glide(to: 0, speed: 26)
        case .bump:
            motion.bumpSide = side
            motion.move(.x, to: side * reach, .eased(.easeIn, 0.4))
            try await pause(0.4)
            motion.move(.squash, to: 1, .spring(0.12))
            biscuit.play(.startle)
            try await pause(0.12)
            motion.move(.squash, to: 0, .spring(0.5, bounce: 0.5))
            motion.move(.x, to: side * (reach - 14), .spring(0.5, bounce: 0.5))
            try await pause(0.5)
            biscuit.play(.shake)
            try await pause(1)
            try await glide(to: 0, speed: 22)
        case .lieDown:
            // Off to one end of its patch, and down onto the bar's bottom edge to sleep there.
            try await glide(to: side * reach, speed: 20)
            biscuit.play(.yawn)
            try await pause(1.2)
            motion.snug = false
            motion.move(.lie, to: 1, .spring(0.8, bounce: 0.12))
            rest = .lying
            dress()
            if style.talk == .chatty, mayTalk() { say(NoopBiscuitTalk.napping) }
        case .doze:
            rest = .dozing
            dress()
        }
    }

    /// Drifts across at `speed` points a second, looking the way it goes: a cloud glides, leaning into
    /// the move and easing upright as it settles.
    private func glide(to x: CGFloat, speed: CGFloat) async throws {
        let distance = abs(x - motion.target(.x))
        guard distance > 0.5 else { return }
        let seconds = max(0.5, Double(distance / speed))
        let toward: Double = x < motion.target(.x) ? -1 : 1
        biscuit.play(toward < 0 ? .lookLeft : .lookRight)
        motion.move(.x, to: x, .spring(seconds))
        motion.move(.tilt, to: toward * 7, .spring(seconds * 0.4))
        try await pause(seconds * 0.5)
        motion.move(.tilt, to: 0, .spring(seconds * 0.7))
        try await pause(seconds * 0.5)
    }

    private func pause(_ seconds: Double) async throws {
        try await Task.sleep(for: .seconds(seconds))
    }

    // MARK: What is going on around it

    /// A small hop or nod is right for what was just logged: nothing it is about to answer, or must not cheer at.
    private var mayHop: Bool {
        memory.pending.isEmpty && biscuit.moment == nil && Date().timeIntervalSince(memory.still) > 5
    }

    /// Never a word, or a thing of its own, over a workout or while the wearer breathes.
    private var undisturbed: Bool {
        liveBarInset == 0 && NoopBreatheSession.shared.sessionStart == nil && !NoopBreatheSession.shared.sweepRunning
    }

    /// The one gate for every line. Only the nudge before bed may come late at night.
    private func mayTalk(evening: Bool = false) -> Bool {
        undisturbed && !NoopTabBarScroll.shared.hidden
            && (evening || (5..<23).contains(Calendar.current.component(.hour, from: Date())))
            && NoopBiscuitStage.maySpeak(evening: evening)
    }

    private struct MomentCue: Equatable { let route: NoopRoute, shown: Bool, pending: [NoopBiscuitMemory.Pending] }
    private struct WaterCue: Equatable { let seq: Int, shown: Bool }

    /// What Biscuit does now, if anything, one thing at a time: first an answer to the wearer, then the weather, then
    /// something of its own, each within the day's limits (`BiscuitDiary`).
    private func momentIfDue(at now: Date = Date()) {
        guard NoopAISwitches.biscuitOn, !onSvea, !covered, !occupied, scenePhase == .active, tantrum == nil, bubble == nil,
              undisturbed, !NoopTabBarScroll.shared.hidden, !roaming, tuckingIn == nil, biscuit.moment == nil || biscuit.moment == .tucked, pull == .zero else { return }
        // Never on the water page itself, where it was in the way.
        let route = navigation.route
        if route != .hydration, let due = memory.pending.first {
            memory.pending.removeFirst()
            if now.timeIntervalSince(due.at) < due.cue.expires, let moment = due.cue.moment {
                roused()
                biscuit.perform(moment)
                if let look = due.cue.look {
                    memory.worn = (look, now.addingTimeInterval(15 * 60))
                    dress()
                }
                chime(due.cue.lines)
            }
            return
        }
        guard rest == .awake, biscuit.moment == nil else { return }
        let hour = Calendar.current.component(.hour, from: now)
        if route == .rest, navigation.selectedRestDay == 0, hour >= 20 || hour < 4, NoopBiscuitStage.answer(.day, "bed", every: 12) {
            tuckIn(.dozing)
            return
        }
        guard (6..<22).contains(hour), !weatherIfTurned(at: now) else { return }
        ideaIfDue(at: now, hour: hour)
    }

    /// Meets the weather when it turns, and once more when it has stayed for hours. True when it did something.
    private func weatherIfTurned(at now: Date) -> Bool {
        guard let weather = NoopBiscuitStage.weather(now: now) else { return false }
        let before = NoopBiscuitStage.diary.lastSky(now: now), turned = weather.sky != before
        if weather.sky == .rain {
            guard !memory.umbrellaUp else { return false }
            // Opened before the app was closed.
            if let last = NoopBiscuitStage.diary.last("sky-umbrella"), now.timeIntervalSince(last) < 3 * 3600 { return openUmbrella() }
        }
        // It had the umbrella under its arm.
        let ready = biscuit.look == .umbrellaReady
            || NoopBiscuitStage.diary.last("sign-rain").map { now.timeIntervalSince($0) < 5 * 3600 } ?? false
        if let moment = weather.sky.moment(after: before, ready: ready, isDay: weather.isDay) {
            if NoopBiscuitStage.claim(.weather, "sky-\(moment.rawValue)", every: turned ? 0.75 : 4, turn: turned || weather.sky == .rain, now: now) {
                NoopBiscuitStage.diary.felt(weather.sky, now: now)
                roused()
                dress()
                biscuit.perform(moment)
                if moment == .umbrella { _ = openUmbrella() }
                return true
            }
            // The day's fill of its own ideas: the umbrella is simply up.
            if weather.sky == .rain { return openUmbrella() }
        } else if turned {
            NoopBiscuitStage.diary.felt(weather.sky, now: now)
        }
        guard let sign = weather.sign,
              NoopBiscuitStage.claim(.weather, "sign-\(sign.rawValue)", every: 8, turn: true, now: now) else { return false }
        roused()
        dress()
        biscuit.play(sign == .rain ? .lookUp : .shake)
        chime(sign == .rain ? NoopBiscuitLines.rainSoon : NoopBiscuitLines.coldSoon)
        return true
    }

    private func openUmbrella() -> Bool {
        memory.umbrellaUp = true
        dress()
        return false
    }

    /// Something of its own: the hour, the day so far, and how the wearer is doing.
    private func ideaIfDue(at now: Date, hour: Int) {
        guard let record = dayStore?.record, record.loaded else { return }
        let stage = NoopBiscuitStage.self
        func act(_ moment: BiscuitMoment, _ lines: [String] = []) {
            roused()
            biscuit.perform(moment)
            chime(lines)
        }
        let recovery = record.rings.recovery
        if hour < 12 {
            if profile.isBirthday(now), stage.claim(.day, "birthday", every: 24 * 30, turn: true, now: now) { return act(.party, NoopBiscuitLines.birthday) }
            if stage.claim(.day, "stretch", every: 12, now: now) { return act(.stretch) }
            if let recovery, recovery < 34, stage.claim(.cheer, "rest", every: 20, now: now) { return tuckIn(.lying) }
            if let recovery, recovery >= 67, stage.claim(.training, "green", every: 20, now: now) {
                roused()
                biscuit.play(.celebrate)
                return
            }
            if Calendar.current.isDateInWeekend(now), stage.claim(.day, "weekend", every: 24 * 5, now: now) {
                roused()
                biscuit.play(.wave)
                return chime(NoopBiscuitLines.weekend)
            }
        }
        // One comforting thing at a time.
        guard stage.diary.last("comfort").map({ now.timeIntervalSince($0) > 5 * 3600 }) ?? true else { return }
        let day = NoopBiscuitDay.current(record), goals = NoopGoalsStore.shared
        func comfort(_ name: String, every hours: Double, _ lines: [String], by moment: BiscuitMoment = .comfort) -> Bool {
            guard stage.claim(.cheer, name, every: hours, now: now), stage.answer(.cheer, "comfort", every: 0, now: now) else { return false }
            act(moment, lines)
            return true
        }
        if hour >= 13, hour < 20, day.stressHigh, comfort("stress", every: 20, NoopBiscuitLines.stress, by: .breathe) { return }
        if hour >= 12, recovery.map({ $0 < 34 }) ?? false || day.sleepScore.map({ $0 < 0.55 }) ?? false,
           comfort("hard", every: 20, NoopBiscuitLines.hardDay) { return }
        if day.streakBroke, (NoopProgressStore.shared.wear?.best ?? 0) >= 3, comfort("streak", every: 24 * 30, NoopBiscuitLines.streak) { return }
        if goals.activePause == nil, let recap = goals.recap, recap.goals.contains(where: { !$0.progress.complete }) {
            _ = comfort("missed", every: 24 * 6, NoopBiscuitLines.missed)
        }
    }

    /// The day's water, for someone who logs it: read a beat after a drink, and again when half an hour old.
    private func readWater() async {
        guard scenePhase == .active, !onSvea, !covered else { return }
        let seq = repo.hydrationSeq
        if let waterRead = memory.waterRead, waterRead.seq == seq, Date().timeIntervalSince(waterRead.at) < 1800 { return }
        try? await Task.sleep(for: .seconds(1.5))
        guard !Task.isCancelled else { return }
        var day: HydrationDay?
        if NoopHydration.on, NoopBiscuitStage.allows(.water) {
            let today = NoopCycleDay.dayStart(for: Date())
            let logs = (0..<7).contains { back in
                Calendar.current.date(byAdding: .day, value: -back, to: today).map { !repo.hydrationEntries(day: Repository.localDayKey($0)).isEmpty } ?? false
            }
            var counts = logs
            if !counts { counts = await repo.hydrationImportedWeek(endingOn: NoopCycleDay.day()) > 0 }
            if counts { day = await repo.hydrationDay(sex: profile.sex) }
        }
        guard !Task.isCancelled else { return }
        memory.waterRead = (seq, Date())
        memory.water = day
        dress()
        if let day, day.drankMl > 0, day.status(at: Date()).goalMet, NoopBiscuitStage.answer(.water, "water-goal", every: 18) { NoopBiscuitStage.note(.waterGoal) }
    }

    /// Yawns, lies down in the middle of the bar, clear of the tabs for the whole night, and pulls its blanket up.
    /// Any touch or scroll wakes it.
    private func tuckIn(_ into: Rest) {
        roused()
        tuckingIn = Task { @MainActor in
            if !reduceMotion {
                roaming = true
                biscuit.play(.yawn)
                do {
                    try await pause(1.2)
                    try await glide(to: 0, speed: 20)
                } catch { return }
            }
            biscuit.perform(.tucked)
            tucked = true
            motion.snug = true
            motion.move(.lie, to: 1, reduceMotion ? nil : .spring(0.8, bounce: 0.12))
            rest = into
            roaming = false
            tuckingIn = nil
            dress()
        }
    }

    /// Pulled down and let go: it springs back and gets its ball out.
    private func playBall() {
        guard biscuit.moment != .ball, tantrum == nil, !onSvea else { return }
        biscuit.perform(.ball)
        guard !reduceMotion else { return }
        Task { @MainActor in
            var at = 0.0
            for beat in BiscuitMoment.ballBeats {
                try? await Task.sleep(for: .seconds(beat - at))
                at = beat
                guard biscuit.moment == .ball else { return }
                NoopBiscuitStyle.play(.tick)
            }
        }
    }

    // MARK: Talking

    private func say(_ line: String, for seconds: Double = 5) {
        guard !onSvea else { return }
        bubbleTask?.cancel()
        progressLine = false
        withAnimation(.spring(duration: 0.35, bounce: 0.2)) { bubble = line }
        AccessibilityNotification.Announcement(line.noopLocalized).post()
        NoopBiscuitStage.diary.spoke(on: NoopBiscuitTalk.dayKey(Date()), now: Date())
        bubbleTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            // Left to run its time: the row of dismissed lines ends.
            if progressLine { NoopBiscuitProgress.lapsed() }
            hush()
        }
    }

    /// Now and then, a line to go with what it does: only one it has not said for weeks, and only by day.
    private func chime(_ lines: [String]) {
        guard !lines.isEmpty, bubble == nil, !onSvea, mayTalk(), let line = NoopBiscuitStage.diary.line(from: lines, now: Date()) else { return }
        say(line)
    }

    /// The progression line due now (`BiscuitProgressLines`), while Today is in front and Biscuit is free to talk.
    private func progressLineIfDue() {
        guard NoopAISwitches.biscuitOn, style.talk != .quiet, navigation.selectedTab == .today, !onSvea, !covered,
              scenePhase == .active, tantrum == nil, bubble == nil, !occupied, mayTalk(),
              let line = NoopBiscuitProgress.due(recovery: dayStore?.record.rings.recovery) else { return }
        let text = NoopBiscuitProgress.text(line)
        guard !text.isEmpty else { return }
        NoopBiscuitProgress.shown(line)
        roused()
        biscuit.play(NoopBiscuitProgress.act(line))
        say(text, for: 6)
        progressLine = true
    }

    private func hush() {
        progressLine = false
        bubbleTask?.cancel()
        guard bubble != nil else { return }
        withAnimation(.smooth(duration: 0.5)) { bubble = nil }
    }

    /// Once a day each: a wave and good morning with the recovery, and a yawn and a nudge in the 45
    /// minutes before bedtime.
    private func greetIfDue(at now: Date = Date()) {
        guard style.talk != .quiet, !onSvea, !covered, !occupied, scenePhase == .active, tantrum == nil, bubble == nil,
              let record = dayStore?.record, record.loaded else { return }
        let today = NoopBiscuitTalk.dayKey(now)
        let hour = Calendar.current.component(.hour, from: now)
        if (5..<12).contains(hour), NoopBiscuitTalk.lastMorning != today, mayTalk() {
            NoopBiscuitTalk.lastMorning = today
            roused()
            if NoopBiscuitStage.claim(.day, "stretch", every: 12) { biscuit.perform(.stretch) } else if biscuit.moment == nil { biscuit.play(.wave) }
            say(NoopBiscuitTalk.morning(recovery: record.rings.recovery))
            return
        }
        guard NoopBiscuitTalk.lastEvening != today, mayTalk(evening: true),
              let plan = NoopTodayTileSheet.bedtimePlan(day: record) else { return }
        let minute = Calendar.current.component(.hour, from: now) * 60 + Calendar.current.component(.minute, from: now)
        let until = ((plan.bed - minute) % 1440 + 1440) % 1440
        guard until > 0, until <= 45,
              let bed = Calendar.current.date(bySettingHour: plan.bed / 60, minute: plan.bed % 60, second: 0, of: now) else { return }
        NoopBiscuitTalk.lastEvening = today
        // Already in bed, it only murmurs.
        if !tucked, tuckingIn == nil {
            roused()
            biscuit.play(.yawn)
        }
        say(NoopBiscuitTalk.evening(bed: bed))
    }

    /// A strap sync has landed: a hop of joy.
    private func synced() {
        guard !onSvea, !covered, scenePhase == .active, tantrum == nil else { return }
        roused()
        biscuit.play(.bounce)
        if !reduceMotion {
            motion.move(.hop, to: 1, .spring(0.26))
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(0.26))
                motion.move(.hop, to: 0, .spring(0.45, bounce: 0.45))
            }
        }
        if style.talk == .chatty, mayTalk() { say(NoopBiscuitTalk.synced, for: 3) }
    }

    #if DEBUG
    /// `--biscuit-showcase`: every move and line in a row, for checking them in the simulator.
    private func showcase() async {
        func step(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        rouse &+= 1
        await step(1)
        biscuit.play(.wave)
        say(NoopBiscuitTalk.morning(recovery: dayStore?.record.rings.recovery), for: 3.5)
        await step(4.5)
        for action in [BiscuitRoamAction.wander, .sway, .pace, .peekLeft, .peekRight, .roll, .bump] {
            roaming = true
            try? await perform(action)
            roaming = false
            await step(1.2)
        }
        synced()
        say(NoopBiscuitTalk.synced, for: 2.5)
        await step(3)
        biscuit.play(.yawn)
        say(NoopBiscuitTalk.evening(bed: Date().addingTimeInterval(1800)), for: 3.5)
        await step(4.5)
        roaming = true
        try? await perform(.lieDown)
        roaming = false
        await step(4)
        try? await perform(.doze)
    }
    #endif

    private func dress() {
        if let held = tantrum, held.isCancelled || Date().timeIntervalSince(tantrumSince) > Self.tantrumLimit {
            held.cancel()
            tantrum = nil
            withAnimation(.smooth(duration: 0.5)) { squash = 0 }
        }
        let day = NoopBiscuitDay.current(dayStore?.record)
        let mood = tantrum == nil ? restMood(day.mood(canSleep: true, sessionLive: liveBarInset > 0)) : biscuit.mood
        let now = Date()
        // Asleep, lying down or coaching, it carries nothing about.
        let hour = Calendar.current.component(.hour, from: now)
        let upAndAbout = rest == .awake && liveBarInset == 0 && (6..<22).contains(hour)
        let weather = upAndAbout ? NoopBiscuitStage.weather(now: now) : nil
        var worth = day.outfits(sessionLive: liveBarInset > 0)
        if weather?.sky.isCold == true || weather?.sign == .cold { worth.insert(.scarf) }
        if weather?.sky == .wind, worth.isDisjoint(with: BiscuitOutfit.hats) { worth.insert(.cap) }
        var outfits = style.outfits(worth)
        // To bed early, it puts its nightcap on early.
        if tucked, rest == .dozing, !style.autoOff.contains(.nightcap), outfits.isDisjoint(with: BiscuitOutfit.hats) { outfits.insert(.nightcap) }
        let recovery = dayStore?.record.rings.recovery
        let coat = style.coatColor(recovery: recovery)
        // Only real changes: each assignment wakes a resting Biscuit.
        if biscuit.mood != mood { biscuit.mood = mood }
        if sleeping != (mood == .asleep) { sleeping = mood == .asleep }
        if biscuit.outfits != outfits { biscuit.outfits = outfits }
        if biscuit.bodyColor != coat { biscuit.bodyColor = coat }
        let glow = style.glowColor(recovery: recovery)
        if self.glow != glow { self.glow = glow }
        style.apply(to: biscuit)
        if weather?.sky.isWet != true, memory.umbrellaUp { memory.umbrellaUp = false }
        let status = upAndAbout && NoopBiscuitStage.allows(.water) ? memory.water?.status(at: now) : nil
        let look = NoopBiscuitStage.forcedLook ?? (upAndAbout ? carried(weather, status, at: now) : nil)
        let parched = NoopBiscuitStage.forcedLook.map { $0 == .glass } ?? (status?.freshness == .murky)
        if biscuit.look != look { biscuit.look = look }
        if biscuit.parched != parched { biscuit.parched = parched }
    }

    /// The one thing it has on or beside it, the most telling first.
    private func carried(_ weather: NoopBiscuitStage.Weather?, _ status: HydrationEngine.Status?, at now: Date) -> BiscuitLook? {
        if let worn = memory.worn, worn.until > now { return worn.look }
        if weather?.sky.isWet == true { return memory.umbrellaUp ? .umbrella : nil }
        if weather?.sign == .rain { return .umbrellaReady }
        if status?.freshness == .murky { return .glass }
        if weather?.sky == .heat { return .shades }
        return status?.freshness == .fresh && (memory.water?.drankMl ?? 0) > 0 ? .fresh : nil
    }
}

extension View {
    /// Plays Biscuit's reactions to touch as haptics, and counts each poke towards its milestones.
    func biscuitReactions(_ biscuit: BiscuitController) -> some View {
        onAppear {
            biscuit.onReaction = { reaction in
                NoopBiscuitStyle.play(reaction.haptic)
                if reaction.isPoke { NoopBiscuitPokes.shared.poked() }
            }
        }
    }
}
#endif
