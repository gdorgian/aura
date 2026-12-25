import Combine
import Foundation
import StrandAnalytics
import StrandDesign
import WhoopStore
import SwiftUI

struct NoopAct2Screens: View, Equatable {
    /// Compared by what the shell gives it, so a shell pass that changes none of it skips this page (the
    /// shell runs on every settings write and navigation change, and each pass rebuilt the page in front). What the
    /// page reads itself (settings, the scene, its stores) still redraws it.
    static func == (a: Self, b: Self) -> Bool {
        a.navigation === b.navigation && a.day == b.day && a.battery == b.battery && a.charging == b.charging
            && a.displayName == b.displayName && a.heartSheet == b.heartSheet && a.shownRoute == b.shownRoute
            && a.cycleShift == b.cycleShift
    }

    @Bindable var navigation: NoopNavigation
    /// Where the rings sit on screen, so a score page opened from them grows out of them.
    @State private var ringsFrame = NoopPushOriginBox()
    @State private var scorePill = NoopScorePillState()
    @State private var lakeNow = NoopLake.now
    /// Where the day's top card sits: the overview unfolds out of it.
    @State private var overviewOrigin = NoopPushOriginBox()
    /// The wearer turned the weather sky on: stack cards are plain glass, on Today and the overview alike.
    @AppStorage(DaySky.enabledKey) private var auraSkyOn = true
    @AppStorage(DaySky.themedKey) private var themedSkyOn = false
    /// Svea's switch, watched here: Today reads only the parts of the coach it shows, so the coach no longer
    /// redraws it when the switch turns (7 Dec 2026).
    @AppStorage(NoopAISwitches.companionKey) private var companionOn = false
    /// The production shell's measured day. Nil only in the seeded Debug shell, which keeps drawing
    /// the design's example person unchanged.
    let day: NoopDayRecord
    /// The active device's charge and the live pulse; read only when `day` is set.
    var battery: Int? = nil
    /// The strap is on its charger and taking charge.
    var charging = false
    /// The wearer's own name from Your record, for the greeting.
    var displayName: String? = nil
    /// Drawn as the Heart sheet: only the Heart page, whatever the route behind it.
    var heartSheet = false
    /// The route this draws, from the shell. Read from `navigation` instead, a tab's page was redrawn whenever
    /// the path changed, the page of a hidden tab too (phone log, 8 Dec 2026). Nil outside the shell.
    var shownRoute: NoopRoute? = nil
    /// Today's own `NoopDayRecord.cycleShift`, also while `day` is a past day, so the calendar sheet marks
    /// and opens the day Today shows.
    var cycleShift = 0
    @Environment(UpdateStore.self) private var updateStore
    @Environment(AICoachEngine.self) private var coach
    @State private var askingLook = NoopDefaults.lookChoicePendingAtLaunch && NoopDefaults.needsLookChoice
    @State private var offeringBedtime = false
    /// Maintenance's asks: the evening full day and a moved figure.
    @State private var nudges = NoopMaintenanceNudges()
    /// The supplement slot due now and not taken (Today cards step 4).
    @State private var stacksDue: NoopStacksStore.DueSlot?
    @State private var medicinesDue: [MedicineDoses.Dose] = []
    /// Bedtime near and no alarm for the coming wake (Today cards step 4).
    @State private var alarmDue: NoopAlarmReminder.Due?
    /// No supplement stack yet: offered once.
    @State private var stacksOffer = false
    /// The weigh-in's time, while it is due.
    @State private var weighDue: DayCardTiming.Window?
    @State private var weighTyping: NoopWeighInReminder.Place?
    @State private var weighMeasuring: NoopWeighInReminder.Place?
    /// What was put away today, so the next time-of-day card takes the place at once.
    @AppStorage("noop.today.openedCards") private var openedCards = ""
    /// Water, caffeine, workouts, the evening log and the wind-down, each when it has something to say now.
    @State private var dayCards = NoopDayCards()
    /// When the next time-of-day card opens or closes; no view reads it.
    @State private var timeCardsOpen: Date?
    /// The fast running now, for its card in the stack.
    @State private var fast: FastLog.State?
    private let jetLag = NoopJetLagModel.shared
    /// Where Today's first card starts, from the top of the page's content: the sky reaches down to it.
    @State private var skyDepth = NoopSkyDepth()
    /// The page's content starts this far below the screen's top.
    fileprivate static let pageTop: CGFloat = 58
    private static let pageSpace = "todayPage"
    /// The plan's check-in due now: two hours after waking, or before bed.
    @State private var planCheck: NoopPlanCheckIn.Card?
    /// Last week's body age, while its card is due (from Monday).
    @State private var agesWeek: AgesWeekRecap?
    /// The day's lesson from the guides' list, chosen once a day.
    @State private var lesson: NoopGuide?
    @State private var offeringBackupPlace = false
    private let updates = NoopUpdateCenter.shared
    @State private var releaseCardHidden = false
    @State private var updateCardHidden = false
    /// The night the "Last night" sheet is asking about, while it is open.
    @State private var lastNightAsked: NoopRestRecord.Night?
    /// The year bar's sheet: the January one, its check-in, or the page that sets a number.
    @State private var yearOpen: NoopYearBarOpen?
    private let yearBar = NoopYearBarStore.shared
    /// Bumped each time this kept tab comes back into view: `.onAppear` does not fire again.
    @Environment(\.noopVisits) private var visits
    /// Detected activities waiting in Fitness; "Later" hides the card until the next new one.
    @State private var toReviewCount = NoopAct2Screens.knownToReview.count
    /// The waiting activities themselves, so a single one is asked in place (roadmap step 8).
    @State private var toReviewRows: [WorkoutRow] = NoopAct2Screens.knownToReview
    /// The newest light detection waiting for an answer, read again after each refresh (`reloadNudges`).
    @State private var unsureActivity: UnsureActivity? = Repository.unsureActivities.last
    /// "A long night" answered this launch; the answer itself is kept per night.
    @State private var longNightDone = false
    @State private var cycleCardDone = !NoopCycleDayCard.isDue
    @State private var themesCardDone = false
    /// Today is already drawn under setup: this redraws it at the end, so it sees that setup answered the themes card.
    @AppStorage("noop.onboarded") private var onboarded = false
    /// The one-time log reader question, answered (read once; the answer only goes one way).
    @State private var readerOfferDone = UserDefaults.standard.bool(forKey: NoopLogReaderOfferCard.answeredKey)
    @AppStorage("noop.toReview.laterCount") private var toReviewLaterCount = 0
    /// Starts true so the pair card never flashes before the registry has loaded. A strap that reports a
    /// battery has reached the app, so neither the card nor Vitals' button asks to pair it then.
    @State private var strapPaired = true
    /// A Fitbit and no strap: no pair card, and a pull syncs Google (`NoopStraps.fitbitOnly`).
    @State private var fitbitOnly = false
    private let google = GoogleHealthLink.shared
    /// "Later" on the Fitbit sign-in card: away until the next launch.
    @State private var googleSignInLater = false
    @State private var pairDeferred = NoopPairStrapCard.deferredThisLaunch
    @State private var askingWeatherPlace = NoopWeatherPlaceCard.isDue
    @State private var weatherPlaceOpen = false
    @Environment(AppModel.self) private var model
    @State private var zonesOpen = false
    @Environment(ProfileStore.self) private var profile
    @Environment(Repository.self) private var repo
    @Environment(NoopLiveGlance.self) private var glance
    private let planStore = CoachPlanStore.shared
    private let sveaToday = SveaTodayNotes.shared
    /// The weather now, for the sky behind Today's top; nil while it is off.
    @State private var skyNow: DaySky.Now? = DaySky.now
    /// The mountains behind the page, in a theme that has them, in place of the sky.
    @State private var scenery = NoopKitScenery()
    private var hasScenery: Bool { !skyOn && theme.recipe?.page.scene == .mountains }
    private let support = NoopSupportPrompt.shared

    @AppStorage("noop.schedule.kind") private var scheduleKind = "mostly-nights"
    @State private var todayPulseAnchor = Date()
    @State private var heartPulseAnchor = Date()
    @State private var showReleaseNotes = false
    @State private var todayLayout = NoopPageLayout(page: "today", catalog: NoopAct2Screens.todaySections)
    @State private var todayEditing = NoopPageEditing()
    /// What the header's three circles show, the way from their menu into editing, and the day's food score, read only
    /// while a circle shows it.
    @AppStorage(NoopTodayCircles.key) private var circles = NoopTodayCircles.standard
    @AppStorage(NoopFood.key) private var foodOn = true
    @State private var circlesDoor = NoopCirclesDoor()
    @State private var circleFood: (day: String, score: FoodQuality)?
    @State private var activityStatus = NoopActivityStatusState.load()
    @Environment(\.scenePhase) private var scenePhase
    @State private var activityStatusOpen = false
    /// The answer sheets a tap on three of the stack's cards opens: the long night's, End fast, the activity's.
    @State private var longNightOpen = false
    @State private var fastEndOpen = false
    @State private var quickFixRow: NoopQuickFixTarget?
    @State private var todayCalendarOpen = false
    @AppStorage(ProgressMedals.key) private var medalsOn = true
    @State private var sharingToday = false
    /// DEBUG `--aura-open-share-week`: the studio opens on the week in review.
    /// Set when a pull starts a sync: the strap's last sync time before it, to measure what came across.
    @State private var pulledSyncSince: TimeInterval?
    @State private var pullSyncResult: String?
    var body: some View {
        let _ = NoopAutoScroll.logsBodies ? Self._printChanges() : ()
        Group {
            switch heartSheet ? .heart : shownRoute ?? navigation.route {
            case .today, .inbox:
                todayScreen
            case .journal:
                NoopJournalScreen(navigation: navigation)
            case .vitals:
                vitalsScreen
            case .heart:
                heartScreen
            case .recovery:
                NoopRecoveryPage(navigation: navigation, day: day)
            case .strain:
                NoopStrainPage(navigation: navigation, day: day)
            case .breathe, .bcatalog, .bplayer, .bsweep, .bfound:
                NoopBreatheScreens(navigation: navigation)
            default:
                todayScreen
            }
        }
        // The registry's live list, so Today's pair card and Vitals' button leave the moment a strap pairs.
        .onChange(of: glance.syncing) { was, now in if was && !now { pulledSyncEnded() } }
        .onReceive(model.deviceRegistryPublisher.compactMap { $0 }.map(\.$devices).switchToLatest()) { devices in
            let paired = !NoopStraps.paired(devices).isEmpty
            if paired != strapPaired { withAnimation(NoopMotion.reveal) { strapPaired = paired } }
            let fitbit = NoopStraps.fitbitOnly(devices)
            if fitbit != fitbitOnly { withAnimation(NoopMotion.reveal) { fitbitOnly = fitbit } }
        }
        .sheet(isPresented: $showReleaseNotes) {
            WhatsNewView(presentation: .bell, onClose: { showReleaseNotes = false }, onFind: { route in
                showReleaseNotes = false
                NoopSheetExit.then { navigation.push(route) }
            })
            .noopSheet()
        }
    }

    // MARK: - Today

    /// Today stepped back to a day gone by: that day whole, and nothing that only means something now.
    private var pastDay: Bool { navigation.todayDayOffset > 0 }
    /// Cards that ask for something: they keep their ground where a recipe's cards are open.
    private static let askingSections: Set<String> = ["coach", "experiment"]
    private static let liveOnlySections: Set<String> = [
        "status", "coach", "alarm", "timer", "progress", NoopAgesPlanTodayCard.sectionID, "tile-heart", "heart-big", "heart-zones", "tile-stress", "tile-bedtime", "tile-debt",
        "tile-workout", "tile-weight", "tile-cycle", "tile-breathe", "tile-stacks",
        "water-glass", "water-pill", "water-line", "water-tide", "fasting", "detox", NoopYearBarStore.sectionID
    ]

    /// DEBUG `--aura-moment <kind>`: the seeded shell's Today never loads a record, so
    /// the moment's line shows anyway.
    private static var weekMomentForced: Bool {
        #if DEBUG
        CommandLine.arguments.contains("--aura-moment")
        #else
        false
        #endif
    }

    /// The waiting activities as last read. Today is rebuilt on every return to it, and starting empty made
    /// their card drop in a moment later and push the page down (5 Nov 2026).
    static var knownToReview: [WorkoutRow] = []

    /// The first visit to Today after a scored night opens "Last night", once a beat has passed so the page
    /// is seen first. Never over another sheet, on a day gone by, or while Today is being edited.
    private func askAboutLastNight() async {
        guard lastNightAsked == nil, let night = day.rest.latest, NoopLastNightSheet.isDue(night) else { return }
        // Longer than the beat the progression's queue takes (1.2 s): a medal and its chest go first.
        try? await Task.sleep(for: .seconds(2))
        guard !Task.isCancelled, todayIsFree, NoopLastNightSheet.isDue(night) else { return }
        lastNightAsked = night
    }

    /// The sheets that open by themselves, one at a time: the night first, then the new year.
    private func askOnToday() async {
        await askAboutLastNight()
        await askAboutYear()
    }

    /// In January the year's bar opens once, after the morning's own sheet and whatever else is up. Asked again on every
    /// visit until it has been seen.
    private func askAboutYear() async {
        guard onboarded, yearBar.isDue, yearOpen == nil, NoopYearBarDemo.state == nil else { return }
        await yearBar.load(repo)
        try? await Task.sleep(for: .seconds(2))
        guard !Task.isCancelled, todayIsFree, yearOpen == nil, yearBar.isDue, yearBar.shownRead?.offers.isEmpty == false,
              day.rest.latest.map({ NoopLastNightSheet.isDue($0) }) != true else { return }
        yearOpen = .main(.january)
    }

    private func openYear(_ open: NoopYearBarOpen) {
        Task {
            await yearBar.load(repo)
            if yearBar.shownRead != nil { yearOpen = open }
        }
    }

    /// Put away, by its button or a swipe.
    private func closeYear() {
        switch yearOpen {
        case .main(.january): yearBar.closed()
        case .month: if let key = yearBar.shownRead?.standing?.checkIn?.key { yearBar.checkedIn(key) }
        default: break
        }
        yearOpen = nil
        guard yearBar.justLocked else { return }
        // The bar draws back on the card once the sheet is out of the way.
        NoopSheetExit.then { yearBar.seen() }
    }

    /// Nothing else is asked, open or being edited on Today.
    private var todayIsFree: Bool {
        lastNightAsked == nil && !pastDay && !todayEditing.active && !showReleaseNotes
            && !activityStatusOpen && !todayCalendarOpen && !longNightOpen && !fastEndOpen && quickFixRow == nil && scenePhase == .active
            && nothingOverToday
    }

    /// Today is the page in front, with no sheet, moment, chest or What's New over it. A sheet asked for while
    /// another is up never comes, and the night would be filed as skipped.
    private var nothingOverToday: Bool {
        navigation.route == .today && !navigation.sessionRunning && model.workoutStart == nil && navigation.overlay == nil && !navigation.overviewPresented && !navigation.sveaChatsOpen
            && !navigation.celebrating && !navigation.chipUp && navigation.soberUrge == nil
            && UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first(where: \.isKeyWindow) }
                .first?.rootViewController?.presentedViewController == nil
    }

    private var yearShownToday: Bool { yearBar.record?.shownOn == NoopYearBarStore.today.key }

    private func reloadNudges() async {
        let unsure = Repository.unsureActivities.last
        if unsure != unsureActivity { withAnimation(NoopMotion.reveal) { unsureActivity = unsure } }
        guard !pastDay else { return }
        let next = await NoopMaintenanceNudges.load(repo: repo, profile: profile)
        if next != nudges { withAnimation(NoopMotion.reveal) { nudges = next } }
        let check = NoopPlanCheckIn.due(now: Date(), wokeAt: day.rest.latest?.endDate,
                                      bedtimeMinute: await repo.eveningBedtime())
        if check != planCheck { withAnimation(NoopMotion.reveal) { planCheck = check } }
        reloadAgesWeek()
        reloadLesson()
        await reloadFast()
        await jetLag.reload(repo: repo)
        await offerCards()
    }

    /// Today offers two cards once each, one a day, so they never arrive back to back: Fasting, which lives on
    /// Nutrition, to those whose fourth tab is another page, and Sober to everyone. A counter already running puts its
    /// card up by itself: until 22 Dec 2026 it was on Nutrition.
    private func offerCards() async {
        guard !pastDay else { return }
        if !NoopSoberTodayCard.placedOnce, await !repo.runningDetoxes().isEmpty { NoopSoberTodayCard.placeOnce() }
        let key = "noop.today.nutritionOfferDay"
        let today = Repository.localDayKey(Date())
        let defaults = UserDefaults.standard
        guard let next = (NoopFourthTab.current == .nutrition ? ["detox"] : ["fasting", "detox"]).first(where: { !defaults.bool(forKey: "noop.layout.today.offered.\($0)") }) else { return }
        // Still showing from earlier today: keep it; a new day: offer the next one.
        if todayLayout.suggestions.contains(next) { return }
        guard defaults.string(forKey: key) != today else { return }
        defaults.set(today, forKey: key)
        todayLayout.offer(next)
    }

    private func reloadAgesWeek() {
        let due = pastDay ? nil : NoopAgesWeekCard.due()
        if due != agesWeek { withAnimation(NoopMotion.reveal) { agesWeek = due } }
    }

    private func reloadLesson() {
        let due = pastDay ? nil : NoopLessonCard.due()
        if due != lesson { withAnimation(NoopMotion.reveal) { lesson = due } }
    }

    private func reloadFast() async {
        let next = await repo.currentFast(rule: NutritionGoals.load().fastRule)
        if next != fast { withAnimation(NoopMotion.reveal) { fast = next } }
        FastLiveActivityController.shared.update(fast: next, goalHours: NutritionGoals.load().fastGoalHours)
    }

    /// Detected activities waiting for an answer; "Later" stays until a new one arrives.
    private func reloadToReview() async {
        let rows = await NoopToReview.rows(repo)
        Self.knownToReview = rows
        if rows.count < toReviewLaterCount { toReviewLaterCount = rows.count }
        withAnimation(NoopMotion.reveal) {
            toReviewRows = rows
            toReviewCount = rows.count
        }
    }

    /// Pull down on Today, for a Fitbit with no strap: a Google read now, whatever the half-hour wait.
    private var googlePullSync: NoopPullSync {
        NoopPullSync(state: google.isBusy ? .syncing : .ready, result: pullSyncResult) {
            guard !google.isBusy else { return }
            Task {
                // A read that finished moves `lastSync`.
                let before = google.lastSync
                if await google.sync(repo: repo, force: true) {
                    // The read goes back two weeks.
                    await repo.refresh(changedSince: Date().addingTimeInterval(-16 * 86_400))
                    await model.scoreAfterFitbitRead()
                }
                let result: String
                if google.lastSync != before {
                    result = String(localized: "Up to date")
                    NoopHaptics.play(.tick)
                } else {
                    result = String(localized: "Sync stopped early")
                }
                pullSyncResult = result
                try? await Task.sleep(for: .seconds(2.6))
                if pullSyncResult == result { pullSyncResult = nil }
            }
        }
    }

    /// Pull down on Today to sync, through the same gate as "Sync now" in Strap controls. A strap that is
    /// not ready yet syncs as soon as it connects; a running sync or a held history starts nothing new.
    private var pullSync: NoopPullSync {
        let live = model.live
        #if DEBUG
        // Simulator check of the whole pull without a strap: `--noop-pull-demo`.
        if CommandLine.arguments.contains("--noop-pull-demo") {
            return NoopPullSync(state: .ready, result: pullSyncResult) {
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    NoopHaptics.play(.syncDone)
                    pullSyncResult = "+3h 12m from your strap"
                    try? await Task.sleep(for: .seconds(2.6))
                    pullSyncResult = nil
                }
            }
        }
        #endif
        let state: NoopPullSyncState = StrapStatus(live) == .needsYou(.historyHeld) ? .held
            : glance.syncing ? .syncing
            : live.historyReady ? .ready : .waiting
        return NoopPullSync(state: state, result: pullSyncResult) {
            pulledSyncSince = live.lastSyncedAt ?? 0
            if live.historyReady { model.ble.syncNow() } else { model.ble.armPendingManualSync() }
        }
    }

    /// When a pulled sync ends: how much the strap handed over, for a moment.
    private func pulledSyncEnded() {
        guard let since = pulledSyncSince else { return }
        pulledSyncSince = nil
        let live = model.live
        let result: String
        if live.lastSyncError != nil {
            result = String(localized: "Sync stopped early")
        } else if live.syncChunksThisSession > 0, since > 0, let now = live.lastSyncedAt, now - since >= 60 {
            let span = Duration.seconds(now - since).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
            result = String(localized: "+\(span) from your strap")
            NoopHaptics.play(.syncDone)
        } else {
            result = String(localized: "Up to date")
            NoopHaptics.play(.tick)
        }
        pullSyncResult = result
        Task {
            try? await Task.sleep(for: .seconds(2.6))
            if pullSyncResult == result { pullSyncResult = nil }
        }
    }

    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    private var todayGlows: Bool { theme == .glow }
    /// The weather sky, by the theme's own switch.
    private var skyOn: Bool { theme.wearsSky ? auraSkyOn : themedSkyOn }

    /// The orb or rings design that opens the page, the first one on it; nil when it has neither. The big heart rate
    /// is one only at the very top, where the Add sheet puts it as a header; further down it is a card.
    private var todayHeroID: String? {
        todayLayout.order.first { id in
            (NoopAgesPlanTodayCard.heroes.contains(id) || (id == "heart-big" && id == todayLayout.order.first))
                && !baseSectionEmpty(id)
        }
    }

    /// `--noop-designed-cards` (DEBUG): every card with a picture in the stack at once (dials, night sky, Svea's
    /// note, activity tiles, win medals, body gauges, flight arc, day sky), for the simulator. Samples stand in for
    /// the cards whose data the day lacks.
    #if DEBUG
    private static let designedCards = CommandLine.arguments.contains("--noop-designed-cards")
    private static let designedNote: SveaPageNote? = designedCards
        ? SveaPageNote(page: SveaTodayMoment.morning.rawValue, title: "🌙 A short night, steady body",
                       text: "You slept **6 h 10 min**, under your need, but your body held steady. Keep today easy and aim for bed by 23:00.",
                       followUps: [], writtenAt: Calendar.current.date(bySettingHour: 8, minute: 12, second: 0, of: Date()) ?? Date(),
                       figures: "")
        : nil
    /// A plan check-in with a one-line title, so the dial is seen above a message that starts high.
    private static let designedPlan: NoopPlanCheckIn.Card? = designedCards
        ? NoopPlanCheckIn.Card(id: "plan-designed", moment: .morning, kind: .move, title: String(localized: "Today's move"),
                               message: "Walk 20 minutes after lunch, at a pace where you can still talk.",
                               decline: String(localized: "Open plan"), accept: String(localized: "Got it"))
        : nil
    /// A run the strap caught this morning, for the activity tiles.
    /// A morning stack the wearer usually takes about now.
    private static let designedStacks: NoopStacksStore.DueSlot? = designedCards
        ? NoopStacksStore.DueSlot(slot: .morning, items: ["fishOil", "magnesium", "creatine"].map {
            NoopStacksStore.Item(item: $0, dose: "1 capsule", slot: .morning)
        }, window: .init(at: Date(), from: Date(), to: Date().addingTimeInterval(6 * 3600), usual: true))
        : nil
    /// Bedtime at 23:00 with no alarm set yet.
    private static let designedAlarm: NoopAlarmReminder.Due? = designedCards
        ? NoopAlarmReminder.Due(bedAt: Calendar.current.date(bySettingHour: 23, minute: 0, second: 0, of: Date()) ?? Date(),
                                window: .init(at: Date(), from: Date(), to: Date().addingTimeInterval(7200)))
        : nil
    private static let designedActivity: WorkoutRow? = designedCards
        ? WorkoutRow(startTs: Int(Date().timeIntervalSince1970) - 3 * 3600, endTs: Int(Date().timeIntervalSince1970) - 3 * 3600 + 2520,
                     sport: "Running", source: "detected", durationS: 2520, energyKcal: 412, avgHr: 148, maxHr: 171,
                     strain: nil, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil, kcalTyped: nil, avgHrTyped: nil)
        : nil
    /// Every card of the day's moments at once, an hour before a bedtime with no alarm.
    private static let designedDay: NoopDayCards? = designedCards
        ? NoopDayCards(water: .init(behindMl: 420, drankMl: 900, needMl: 2600, glassMl: 250, closes: Date().addingTimeInterval(5 * 3600)),
                       caffeine: Date().addingTimeInterval(1800), before: .init(name: nil, at: Date().addingTimeInterval(3600)),
                       after: designedActivity, evening: .init(at: Date(), from: Date(), to: Date().addingTimeInterval(7200)),
                       windDown: .init(at: Date().addingTimeInterval(42 * 60), needMin: 480, lights: true, alarm: nil))
        : nil
    #else
    private static let designedDay: NoopDayCards? = nil
    private static let designedCards = false
    private static let designedNote: SveaPageNote? = nil
    private static let designedPlan: NoopPlanCheckIn.Card? = nil
    private static let designedActivity: WorkoutRow? = nil
    private static let designedStacks: NoopStacksStore.DueSlot? = nil
    private static let designedAlarm: NoopAlarmReminder.Due? = nil
    #endif

    /// The time-of-day cards due now (Today cards step 4): at most three, the soonest to close first.
    private var smartShown: Set<String> {
        var due: [(id: String, window: DayCardTiming.Window)] = []
        if let s = stacksDue { due.append((s.cardID, s.window)) }
        if let weighDue { due.append((NoopWeighInReminder.card, weighDue)) }
        if let a = alarmDue { due.append((NoopAlarmReminder.card, a.window)) }
        let putAway = NoopTodayStack.opened(openedCards)
        // The jet lag card already says when to stop coffee and when to sleep; an unanswered alarm card, or Svea's
        // own note before bed, says when bed is.
        let travelling = NoopJetLagStackCard.shows(jetLag)
        let sveaSaysIt = NoopSveaTodayCard.latest(coach: coach)?.page == SveaTodayMoment.windDown.rawValue
        let alarmAsks = alarmDue != nil && !putAway.contains(Self.smartID(NoopAlarmReminder.card))
        due += dayCards.due.filter { card in
            switch NoopDayCards.Key(rawValue: card.id) {
            case .caffeine: !travelling
            case .windDown: !travelling && !alarmAsks && !sveaSaysIt
            default: true
            }
        }
        let shown = DayCardTiming.shown(due, putAway: Set(due.map(\.id).filter { putAway.contains(Self.smartID($0)) }), now: Date())
        // A weight being typed holds its card.
        return weighTyping == nil ? shown : shown.union([NoopWeighInReminder.card])
    }

    /// A time-of-day card's id in the stack, with its day: put away after midnight, it comes back the next evening, which
    /// has the same date.
    private static func smartID(_ card: String) -> String { "smart-\(card)-\(NoopHabitClock.dayKey())" }

    /// The wind-down card is up, so it counts down and the alarm row does not.
    private var windDownShows: Bool {
        guard dayCards.windDown != nil, !pastDay else { return false }
        let card = NoopDayCards.Key.windDown.rawValue
        return smartShown.contains(card) && !NoopTodayStack.opened(openedCards).contains(Self.smartID(card))
    }

    /// The day's moments (`NoopDayCards`), each a tap to its page, a swipe away until tomorrow.
    private func dayMomentCards(_ due: Set<String>) -> [NoopStackCard] {
        let dayCards = Self.designedDay ?? dayCards
        let smart = Self.designedDay == nil ? due : Set(NoopTimedCards.Card.allCases.map(\.rawValue))
        var cards: [NoopStackCard] = []
        func add<V: View>(_ key: NoopDayCards.Key, closes: Date, _ view: (_ later: @escaping () -> Void) -> V) {
            guard smart.contains(key.rawValue) else { return }
            let later = { NoopHabitClock.putAway(key.rawValue) }
            cards.append(.init(id: Self.smartID(key.rawValue), closes: closes, onPutAway: later,
                               onUndo: { NoopHabitClock.undoPutAway(key.rawValue) }, view(later)))
        }
        func open(_ key: NoopDayCards.Key, _ go: @escaping () -> Void) -> () -> Void {
            { NoopHabitClock.acted(key.rawValue); go() }
        }
        if let water = dayCards.water {
            add(.water, closes: water.closes) {
                NoopWaterPaceCard(water: water, onOpen: open(.water) { navigation.push(.hydration) }, onLater: $0)
            }
        }
        if let last = dayCards.caffeine {
            add(.caffeine, closes: last) {
                NoopCaffeineCutoffCard(last: last, onOpen: open(.caffeine) { navigation.push(.nutrition) }, onLater: $0)
            }
        }
        if let next = dayCards.before {
            add(.workoutBefore, closes: next.at) {
                NoopWorkoutSoonCard(next: next, rings: day.rings, onOpen: open(.workoutBefore) { navigation.push(.fitness) }, onLater: $0)
            }
        }
        if let row = dayCards.after {
            add(.workoutAfter, closes: Date(timeIntervalSince1970: TimeInterval(row.endTs) + DayCardRules.afterWorkout)) {
                NoopWorkoutDoneCard(row: row, rings: day.rings, onOpen: open(.workoutAfter) { openSession(row) }, onLater: $0)
            }
        }
        if let evening = dayCards.evening {
            add(.evening, closes: evening.to) {
                NoopEveningLogCard(onOpen: open(.evening) {
                    navigation.journalOpensOnAnswers = true
                    navigation.push(.journal)
                }, onLater: $0)
            }
        }
        if let lightsOut = dayCards.windDown {
            add(.windDown, closes: lightsOut.at.addingTimeInterval(3600)) {
                NoopWindDownCard(lightsOut: lightsOut, onOpen: open(.windDown) { navigation.push(.breathe) }, onLater: $0)
            }
        }
        return cards
    }

    /// A finished session as its row in Fitness opens it: a lift in the lift log, anything else in its sheet.
    private func openSession(_ row: WorkoutRow) {
        Task {
            let starts = row.memberStarts
            let lifts = (try? await repo.storeHandle()?.liftSessions(deviceId: repo.deviceId, fromTs: starts.min() ?? row.startTs,
                                                                      toTs: starts.max() ?? row.startTs)) ?? []
            guard let lift = lifts.first(where: { starts.contains($0.startTs) }) else {
                quickFixRow = NoopQuickFixTarget(row: row)
                return
            }
            navigation.liftDetailStartTs = lift.startTs
            navigation.liftDetailReturnRoute = .today
            navigation.push(.liftDetail)
        }
    }

    /// The day's one question at a time (a check on a detected activity, the backup place, a new release…)
    /// and the share moment: drawn under the orb or rings, never above them.
    /// The day's one-off cards, most urgent first: each waits under the one before it in Today's stack.
    private var todayPromptCards: [NoopStackCard] {
        guard !todayEditing.active, !pastDay else { return [] }
        var cards: [NoopStackCard] = []
        let designed = Self.designedCards
        // Svea's note on top, the rest under it.
        if let note = NoopSveaTodayCard.latest(coach: coach), sveaToday.notes.last != nil {
            // One id per page and day: Svea rewrites the note when its figures move, and a new id for each
            // rewrite brought an opened card back after a relaunch.
            cards.append(.init(id: "svea-\(note.page)-\(Repository.localDayKey(note.writtenAt))", NoopSveaTodayCard(note: note)))
        } else if let note = Self.designedNote {
            cards.append(.init(id: "svea-designed", NoopSveaTodayCard(note: note)))
        }
        // Google ended the Fitbit's sign-in: its data stops until the wearer signs in again (Fitbit plan, 16 Dec 2026).
        if google.state == .needsSignIn, google.enabledSwitch, !googleSignInLater {
            cards.append(.init(id: "google-sign-in", NoopNoticeCard(tint: NoopHTMLColor.warm, eyebrow: "Fitbit",
                                                                    title: "Sign in to Google again",
                                                                    message: "Google ends the sign-in every week. Until you sign in, Aura gets no new data from your Fitbit.",
                                                                    decline: "Later", accept: "Sign in",
                                                                    onDecline: { withAnimation(NoopMotion.reveal) { googleSignInLater = true } },
                                                                    onAccept: { navigation.push(.fitbit) },
                                                                    onOpen: { navigation.push(.fitbit) }) {
                Image(systemName: "key.fill")
            }))
        }
        if let check = planCheck ?? Self.designedPlan {
            cards.append(.init(id: check.id, NoopPlanCheckInCard(card: check, openPlan: { navigation.push(.ages) }) {
                withAnimation(NoopMotion.reveal) { planCheck = nil }
            }))
        }
        if let recap = agesWeek {
            cards.append(.init(id: "ages-week-\(NoopAgesWeekCard.week(recap))", onLeave: { NoopAgesWeekCard.handled(recap) },
                               NoopAgesWeekCard(open: {
                navigation.reset(to: .trends)
                NoopAgesLink.shared.open()
            }, later: {
                withAnimation(NoopMotion.reveal) { agesWeek = nil }
            })))
        }
        if let lesson {
            cards.append(.init(id: "lesson-\(lesson.rawValue)", onLeave: { NoopLessonCard.handled(lesson) },
                               NoopLessonCard(lesson: lesson, open: {
                NoopGuideCenter.shared.open(lesson, navigation: navigation)
            }, later: {
                NoopLessonCard.handled(lesson)
                withAnimation(NoopMotion.reveal) { self.lesson = nil }
            })))
        }
        if NoopLogReaderOfferCard.isDue(companionOn: companionOn, answered: readerOfferDone,
                                        phase: AuraDownloads.shared.logReader.phase) {
            // Shown once: put away or opened counts as answered.
            cards.append(.init(id: "log-reader", answersInPlace: true, onLeave: { NoopLogReaderOfferCard.answer() }, NoopLogReaderOfferCard { withAnimation(NoopMotion.reveal) { readerOfferDone = true } }))
        }
        if !cycleCardDone, day.cycleShift > 0 || designed {
            cards.append(.init(id: "cycle", answersInPlace: true, NoopCycleDayCard { withAnimation(NoopMotion.reveal) { cycleCardDone = true } }))
        }
        if askingLook {
            cards.append(.init(id: "look", answersInPlace: true, NoopNewLookCard { withAnimation(NoopMotion.reveal) { askingLook = false } }))
        }
        if !themesCardDone, onboarded && NoopThemesCard.isDue || designed {
            cards.append(.init(id: "themes", onLeave: { NoopThemesCard.handled(true) }, onUndo: { NoopThemesCard.handled(false) },
                               NoopThemesCard(open: {
                navigation.settingsFocus = "look-theme"
                navigation.settingsFocusGlowed = false
                navigation.push(.settingsLook)
            }, close: {
                withAnimation(NoopMotion.reveal) { themesCardDone = true }
            })))
        }
        if !strapPaired && battery == nil && !pairDeferred && !fitbitOnly {
            cards.append(.init(id: "pair", NoopPairStrapCard(onPair: { navigation.push(.pair) }, onLater: {
                NoopPairStrapCard.deferredThisLaunch = true
                withAnimation(NoopMotion.reveal) { pairDeferred = true }
            })))
        }
        if askingWeatherPlace, skyOn {
            cards.append(.init(id: "weather-place", NoopWeatherPlaceCard(onPick: { weatherPlaceOpen = true },
                onLater: { withAnimation(NoopMotion.reveal) { askingWeatherPlace = false } })))
        } else if designed {
            cards.append(.init(id: "weather-place-designed", NoopWeatherPlaceCard(onPick: {}, onLater: {})))
        }
        if !longNightDone, let night = day.rest.latest, designed || NoopLongNight.isDue(night, needMin: day.rest.needMin) {
            cards.append(.init(id: "long-night", answersInPlace: true, NoopLongNightCard(night: night, onAllSleep: {
                withAnimation(NoopMotion.reveal) { longNightDone = true }
            }, onFix: {
                longNightDone = true
                navigation.push(.rest)
            }, onAsk: { longNightOpen = true })))
        }
        if offeringBedtime || designed {
            cards.append(.init(id: "bedtime", answersInPlace: true, NoopBedtimeOfferCard { on in
                AuraNotices.set(.bedtime, on)
                Task { await AuraNotices.refresh(repo: repo) }
                withAnimation(NoopMotion.reveal) { offeringBedtime = false }
            }))
        }
        if toReviewCount > toReviewLaterCount {
            if let row = NoopActivityQuickFixCard.quick(toReviewRows) {
                cards.append(.init(id: "review-\(row.startTs)", answersInPlace: true, NoopActivityQuickFixCard(row: row, onChange: {
                    quickFixRow = NoopQuickFixTarget(row: row)
                }, onDone: {
                    Task { await reloadToReview() }
                })))
            } else {
                cards.append(.init(id: "review", NoopToReviewTodayCard(count: toReviewCount, onReview: {
                    navigation.push(.fitness)
                }, onLater: {
                    withAnimation(NoopMotion.reveal) { toReviewLaterCount = toReviewCount }
                })))
            }
        } else if let row = Self.designedActivity {
            cards.append(.init(id: "review-designed", answersInPlace: true, NoopActivityQuickFixCard(row: row, onChange: {
                quickFixRow = NoopQuickFixTarget(row: row)
            }, onDone: {})))
            cards.append(.init(id: "review-designed-count", NoopToReviewTodayCard(count: 3, onReview: {}, onLater: {})))
        }
        // A session the strap caught but nobody logged: one question, in the stack with the rest.
        if UserDefaults.standard.object(forKey: Repository.autoLogActivitiesKey) as? Bool ?? true,
           let unsure = unsureActivity {
            cards.append(.init(id: "unsure-\(unsure.row.startTs)", answersInPlace: true, NoopActivityOffer()))
        }
        if let moved = nudges.moved {
            cards.append(.init(id: "maintenance-moved-\(Int(moved.to.rounded()))", NoopMaintenanceMovedCard(moved: moved, onSee: {
                withAnimation(NoopMotion.reveal) { nudges.moved = nil }
                navigation.push(.nutrition)
            }, onDone: {
                withAnimation(NoopMotion.reveal) { nudges.moved = nil }
            })))
        }
        // The phone moved 3 h or more and no trip covers it: a plan filled in from the two zones.
        if !pastDay, let change = jetLag.offer {
            cards.append(.init(id: "travel-\(change.to.since)", NoopTravelOfferCard(model: jetLag, change: change, home: jetLag.offerHome)))
        }
        #if DEBUG
        // The travel card as it reads after a flight to Tokyo, for the flight arc.
        if designed, jetLag.offer == nil {
            cards.append(.init(id: "travel-designed", NoopNoticeCard(
                tint: NoopJetLagTone.tint, eyebrow: String(localized: "Jet lag"),
                title: NoopJetLagText.keepingHours(String(localized: "You are in \(TravelZones.city("Asia/Tokyo")), \(NoopJetLagText.hours(7)) h ahead"),
                                                   NoopJetLagText.hours(7)),
                message: String(localized: "Aura can plan your light and sleep from your nights at home, so your body clock catches up."),
                decline: "Not now", accept: "Plan it", onDecline: {}, onAccept: {}, card: .travelOffer(home: false)) {
                Image(systemName: "airplane")
            }))
        }
        #endif
        // A trip's jet lag plan: what to do now and next, and how far the clock has moved.
        if !pastDay, NoopJetLagStackCard.shows(jetLag) {
            // A new id for each step of the day, so the card returns when the advice changes.
            let step = jetLag.schedule.map { NoopJetLagAdvice.step($0, at: Date()) } ?? ""
            cards.append(.init(id: "jetlag-\(step)", NoopJetLagStackCard(model: jetLag) {
                NotificationCenter.default.post(name: .noopOpenJetLag, object: nil)
            }))
        }
        if NoopFastingStackCard.shows(fast), let fast {
            cards.append(.init(id: "fast-\(fast.start)", answersInPlace: fast.started, NoopFastingStackCard(fast: fast, goalHours: NutritionGoals.load().fastGoalHours, onEnd: {
                guard let row = fast.row else { return }
                Task { await repo.endFast(row) }
            }, onOpen: {
                navigation.push(.fasting)
            }, onHide: {
                withAnimation(NoopMotion.reveal) { self.fast = nil }
            }, onAskEnd: { fastEndOpen = true })))
        }
        // A medicine whose time has come: always shown, as the wearer set the time.
        if !pastDay, let last = medicinesDue.last {
            let due = medicinesDue
            cards.append(.init(id: "medicines-\(last.moment)", NoopMedicineTodayCard(doses: due, onTake: {
                NoopHaptics.play(.add)
                withAnimation(NoopMotion.reveal) { medicinesDue = [] }
                Task { await NoopMedicinesStore.shared.take(due, repo: repo, navigation: navigation) }
            }, onOpen: {
                navigation.medicinesSheetPresented = true
            })))
        }
        let smart = smartShown
        if let due = stacksDue, smart.contains(due.cardID) {
            cards.append(.init(id: Self.smartID(due.cardID), closes: due.window.to, onPutAway: { NoopHabitClock.putAway(due.cardID) },
                               onUndo: { NoopHabitClock.undoPutAway(due.cardID) },
                               NoopStacksTodayCard(due: due, onTakeAll: {
                NoopHabitClock.acted(due.cardID)
                Task { await NoopStacksStore.shared.takeAll(due.items, repo: repo, navigation: navigation) }
            }, onOpen: {
                NoopHabitClock.acted(due.cardID)
                navigation.stacksSheetPresented = true
            }, onLater: {
                NoopHabitClock.putAway(due.cardID)
            })))
        } else if let due = Self.designedStacks {
            cards.append(.init(id: "smart-stacks-designed", closes: due.window.to, NoopStacksTodayCard(due: due, onTakeAll: {}, onOpen: {
                navigation.stacksSheetPresented = true
            }, onLater: {})))
        }
        if stacksOffer || designed {
            cards.append(.init(id: "stacks-offer", NoopStacksOfferCard { navigation.stacksSheetPresented = true }))
        }
        if let due = alarmDue, smart.contains(NoopAlarmReminder.card) {
            cards.append(.init(id: Self.smartID(NoopAlarmReminder.card), closes: due.window.to,
                               onPutAway: { NoopHabitClock.putAway(NoopAlarmReminder.card) },
                               onUndo: { NoopHabitClock.undoPutAway(NoopAlarmReminder.card) },
                               NoopAlarmReminderCard(due: due, onOpen: {
                NoopHabitClock.acted(NoopAlarmReminder.card)
                navigation.push(.alarm)
            }, onLater: {
                NoopHabitClock.putAway(NoopAlarmReminder.card)
            })))
        } else if let due = Self.designedAlarm {
            cards.append(.init(id: "smart-alarm-designed", closes: due.bedAt, NoopAlarmReminderCard(due: due, onOpen: {
                navigation.push(.alarm)
            }, onLater: {})))
        }
        cards += dayMomentCards(smart)
        if let weighDue, smart.contains(NoopWeighInReminder.card) {
            cards.append(.init(id: Self.smartID(NoopWeighInReminder.card), answersInPlace: true, closes: weighDue.to,
                               onPutAway: { NoopHabitClock.putAway(NoopWeighInReminder.card) },
                               onUndo: { NoopHabitClock.undoPutAway(NoopWeighInReminder.card) },
                               NoopWeighInCard(learned: weighDue.isUsual(Date()), typing: $weighTyping, onMeasure: { weighMeasuring = $0 }) {
                withAnimation(NoopMotion.reveal) { self.weighDue = nil }
            }))
        }
        if let kcal = nudges.fullDayKcal, let key = nudges.fullDay {
            cards.append(.init(id: "full-day-\(key)", answersInPlace: true, NoopFullDayCard(kcal: kcal, goal: nudges.fullDayGoal) { all in
                NoopMaintenanceNudges.skipFullDay(key)
                withAnimation(NoopMotion.reveal) { nudges.fullDayKcal = nil }
                Task {
                    do { try await repo.storeHandle()?.setFoodDayComplete(deviceId: LogBook.deviceId, day: key, complete: all) } catch {
                        NoopToastCenter.shared.show(String(localized: "Your food answer could not be saved."),
                                                    symbol: "exclamationmark.triangle")
                        return
                    }
                    NoopMaintenance.forget()
                }
            }))
        }
        // The weigh-in at the wearer's own time, a time-of-day card, whatever the day's other nudges.
        if designed, weighDue == nil {
            cards.append(.init(id: "weigh-in-designed", answersInPlace: true,
                               NoopWeighInCard(learned: true, typing: $weighTyping, onMeasure: { weighMeasuring = $0 }) {}))
        }
        if designed, nudges.fullDayKcal == nil, nudges.moved == nil {
            cards.append(.init(id: "full-day-designed", answersInPlace: true, NoopFullDayCard(kcal: 1840, goal: 2300) { _ in }))
            cards.append(.init(id: "maintenance-moved-designed",
                               NoopMaintenanceMovedCard(moved: .init(from: 2300, to: 2450), onSee: {}, onDone: {})))
        }
        cards += updateCards
        // A download under way, done or stopped takes the "is out" card's place.
        if let release = updates.newest, updates.job(release.build) != .idle {
            if !updateCardHidden, UserDefaults.standard.integer(forKey: NoopUpdateProgressCard.doneKey) < release.build {
                cards.append(.init(id: "update-download-\(release.build)", NoopUpdateProgressCard(release: release, onNotes: {
                    updates.present(build: release.build)
                }, onHide: {
                    withAnimation(NoopMotion.reveal) { updateCardHidden = true }
                })))
            }
        } else if !releaseCardHidden, let release = updates.newest, NoopNewReleaseCard.isDue(release) {
            cards.append(.init(id: "release", NoopNewReleaseCard(release: release, onOpen: {
                updates.present(build: release.build)
            }, onLater: {
                withAnimation(NoopMotion.reveal) { releaseCardHidden = true }
            })))
        }
        if offeringBackupPlace {
            cards.append(.init(id: "backup", NoopBackupPlaceCard(onMove: {
                offeringBackupPlace = false
                navigation.push(.backup)
            }, onLater: {
                withAnimation(NoopMotion.reveal) { offeringBackupPlace = false }
            })))
        }
        return cards
    }

    /// What the bell used to hold, as cards: each unread update the way the Updates page answers it.
    /// A newer build stays with the release card, and a card put away before the stack existed stays on the page.
    private var updateCards: [NoopStackCard] {
        liveInboxItems.filter { $0.showsUnreadDot && $0.decision == nil }.compactMap { item -> NoopStackCard? in
            guard let sourceID = item.sourceItemID else { return nil }
            let read = { updateStore.markRead(sourceID) }
            let id = "update-\(item.id)"
            switch item.action {
            case .proposal:
                return NoopStackCard(id: id, NoopNoticeCard(tint: NoopHTMLColor.blue, eyebrow: "Svea's proposal",
                                                            title: item.title, message: item.subtitle,
                                                            decline: "Decline", accept: "Accept",
                                                            onDecline: { decideInbox(item, as: .decline) },
                                                            onAccept: { decideInbox(item, as: .accept) },
                                                            onOpen: { decideInbox(item, as: .change) }, time: item.date.map(NoopStackTime.text)) {
                    Image(systemName: "sparkles")
                })
            case .release:
                return NoopStackCard(id: id, NoopNoticeCard(tint: NoopHTMLColor.blue, eyebrow: "What's new",
                                                            title: item.title, message: item.subtitle,
                                                            decline: "Later", accept: "Read it",
                                                            onDecline: read,
                                                            onAccept: { read(); showReleaseNotes = true },
                                                            onOpen: { read(); showReleaseNotes = true }, time: item.date.map(NoopStackTime.text)) {
                    Image(systemName: "gift.fill")
                })
            case .report:
                return NoopStackCard(id: id, NoopNoticeCard(tint: NoopHTMLColor.warm, eyebrow: "Help Aura",
                                                            title: item.title, message: item.subtitle,
                                                            decline: "Got it", accept: "Report a bug",
                                                            onDecline: read,
                                                            onAccept: {
                                                                read()
                                                                NotificationCenter.default.post(name: .noopOpenBugReport, object: nil)
                                                            },
                                                            onOpen: {
                                                                read()
                                                                NotificationCenter.default.post(name: .noopOpenBugReport, object: nil)
                                                            }, time: item.date.map(NoopStackTime.text)) {
                    Image(systemName: "ladybug.fill")
                })
            case .none:
                return NoopStackCard(id: id, answersInPlace: true, NoopNoticeCard(tint: NoopHTMLColor.night, eyebrow: "Update",
                                                            title: item.title, message: item.subtitle,
                                                            decline: "Later", accept: "Got it",
                                                            onDecline: read, onAccept: read, time: item.date.map(NoopStackTime.text)) {
                    Image(systemName: "bell.fill")
                })
            case .restore, .update, .download:
                return nil
            }
        }
    }

    /// The day's cards: under the orb or rings, never above them.
    @ViewBuilder private var todayPrompts: some View {
        if !pastDay { NoopSveaTodayNoteWriter(day: day) }
        // Not a section of the page: while the page is edited it steps out, as its cards already do, so it
        // doesn't wobble with the section above it.
        if !todayEditing.active {
            todayStack
                .background {
                    if !pastDay {
                        NoopTimeCardsWatch(navigation: navigation, changed: reloadTimeCards,
                                           lightsOut: day.loaded ? NoopLightsOut(day: day) : nil,
                                           nextEdge: { timeCardsOpen })
                    }
                }
        }
    }

    /// A notable day's playful line with Share, after any question, while the page is not being edited.
    @ViewBuilder private var shareMoment: some View {
        if !todayEditing.active, !pastDay, !askingLook, day.loaded || Self.weekMomentForced {
            TodayShareMoment(day: day, skyOn: pictureBehind)
        }
    }

    /// The time-of-day cards, read again by `NoopTimeCardsWatch`.
    private func reloadTimeCards(running: Bool) async {
        let lightsOut = !pastDay && day.loaded ? NoopLightsOut(day: day).tonight(alarm: model.nextWakeAlarm) : nil
        // Before the day is read there is no bedtime yet, which would end a countdown already on the Lock Screen.
        if !pastDay, day.loaded { NoopBedtimeLiveActivity.shared.update(lightsOut) }
        // A past day draws none of them; they are read again on the way back.
        guard !pastDay else { return }
        let person = await NoopHabitClock.person(repo: repo)
        let stacks = await NoopStacksStore.shared.dueSlot(repo: repo, person: person)
        if stacks.due != stacksDue { withAnimation(NoopMotion.reveal) { stacksDue = stacks.due } }
        let medicines = NoopMedicinesStore.shared
        if !medicines.items.isEmpty { await medicines.reload(repo: repo) }
        let asked = medicines.due()
        if asked != medicinesDue { withAnimation(NoopMotion.reveal) { medicinesDue = asked } }
        let offer = NoopStacksOfferCard.isDue(person)
        if offer != stacksOffer { withAnimation(NoopMotion.reveal) { stacksOffer = offer } }
        let weighIn = await NoopWeighInReminder.due(repo: repo, person: person)
        // A weight being typed keeps its card past the window's end.
        if weighIn.due != weighDue, weighIn.due != nil || weighTyping == nil {
            withAnimation(NoopMotion.reveal) { weighDue = weighIn.due }
        }
        let alarm = NoopAlarmReminder.due(repo: repo, person: person, nextAlarm: model.nextWakeAlarm)
        if alarm.due != alarmDue { withAnimation(NoopMotion.reveal) { alarmDue = alarm.due } }
        let moments = await NoopDayCards.load(repo: repo, person: person, sex: profile.sex, lightsOut: lightsOut, running: running)
        guard !Task.isCancelled else { return }
        if moments != dayCards { withAnimation(NoopMotion.reveal) { dayCards = moments } }
        // At midnight too: the stack forgets the evening's put-aways then, and the cards remember them.
        let midnight = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: person.now))
        let edge = [stacks.edge, medicines.nextEdge(), weighIn.edge, alarm.edge, moments.edge, midnight].compactMap { $0 }.min()
        if edge != timeCardsOpen { timeCardsOpen = edge }
    }

    /// A trip's running plan whose card was hidden today: it keeps the plan's line, a tap from the plan.
    private var hiddenJetLagPlan: (text: String, open: () -> Void)? {
        let now = Date()
        guard let schedule = jetLag.schedule, let record = jetLag.record, JetLagTrips.isCurrent(schedule, now: now),
              !NoopJetLagStackCard.shows(jetLag, now: now) else { return nil }
        return (NoopJetLagAdvice.eyebrow(schedule, record, at: now), { NotificationCenter.default.post(name: .noopOpenJetLag, object: nil) })
    }

    private var todayStack: some View {
        NoopTodayStack(cards: todayPromptCards,
                       onAllUpdates: updateStore.items.isEmpty ? nil : { openOverview() },
                       onOverview: { openOverview() },
                       plan: pastDay ? nil : hiddenJetLagPlan ?? (!NoopAgesPlanTodayCard.hasPlan ? nil
                           : (text: NoopAgesPlanTodayCard.summary, open: { navigation.push(.ages) })))
            .environment(\.noopSkyBehind, pictureBehind)
            // Rain and snow land on the top card.
            .environment(\.noopSkyWeather, skyOn && !pastDay ? skyNow : nil)
            .environment(\.noopOverviewOrigin, overviewOrigin)
            .modifier(NoopStackHandover(navigation: navigation, shownRoute: shownRoute))
            // The sky runs on under the cards and fades into the page where they end, on any header, so the
            // weather shows through their clear glass.
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.pageSpace)).maxY } action: { y in
                // At least as deep as under the big orb, so the small rings header gets the same sky, running
                // down over the first cards instead of squeezed above them.
                // While the page is edited the stack steps out; the sky keeps its depth, so it holds still and
                // finds the stack where it left it on the way back.
                guard !todayEditing.active else { return }
                skyDepth.follow(max(430, y))
            }
    }

    private var todayScreen: some View {
        NoopScreen(topInset: Self.pageTop, pullToSync: strapPaired ? pullSync : fitbitOnly && google.state == .connected ? googlePullSync : nil,
                   columns: true) {
            VStack(spacing: 0) {
                todayHeader
                    .modifier(TodayRefreshWatch(skyOn: skyOn, nudges: reloadNudges, sky: {
                        withAnimation(NoopMotion.fade) { skyNow = DaySky.now }
                        scenery.look()
                        lakeNow = NoopLake.now
                    }, morning: revealMorning))
                    .onReceive(NotificationCenter.default.publisher(for: .noopWeatherPlaceChanged)) { _ in
                        withAnimation(NoopMotion.fade) { skyNow = DaySky.now }
                        scenery.look()
                    }
                    .onChange(of: hasScenery) { _, shows in if !shows { scenery.rest() } }

                // The date now always opens the calendar; the seeded shell's rail stays for the
                // design's example week. It spans the screen inside the page's own inset.


                // Nothing sits above the orb or the rings, Today's signature, except the day's
                // playful line, which points down at them. The day's questions go
                // right under whichever one the page wears, or first on a page with neither.
                shareMoment
                if todayHeroID == nil { todayPrompts.noopThemeCards(theme, .neutral, neon: .journal) }
                if yearBar.demo != nil {
                    todaySection(NoopYearBarStore.sectionID).noopThemeCards(theme, .of(NoopYearBarStore.sectionID), neon: .of(NoopYearBarStore.sectionID))
                }

                // Split, the orb or the rings, when they open the page, stay in view before the fold while the
                // cards scroll after it.
                NoopEditableSections(layout: todayLayout, editing: $todayEditing, isEmpty: todaySectionEmpty,
                                     leads: ringsLead) { id in
                    VStack(spacing: 0) {
                        todaySection(id).noopOwnLook(id)
                            .modifier(NoopKitHeaderGround(recipe: id == todayHeroID && (lake != nil || hasScenery) ? theme.recipe : nil, section: id, gap: Self.ringsGap))
                            .environment(\.noopKitKeepsCard, Self.askingSections.contains(id))
                        // The day's questions, cards in every theme.
                        if id == todayHeroID { todayPrompts.environment(\.noopKitKeepsCard, true) }
                    }
                    .noopTodayCard(theme, id)
                }
                    // Every card, however the wearer set the page up, reads the sky behind it.
                    .environment(\.noopSkyBehind, pictureBehind)
                    .environment(\.noopLake, lake.map { NoopLakeBehind(shown: $0, pageTop: Self.pageTop, space: Self.pageSpace, tone: todayScores.recovery.map { recovery in theme.recipe?.score(.recovery, recovery) ?? .clear }) })
                    .padding(.top, 4)
                    // Lower, the rings leave the lake's peaks in view.
                    .padding(.top, lake != nil && ringsLead ? 88 : 0)
            }
            .noopKitTop()
            // A theme's start of the page can hang on what the circles show.
            .onChange(of: circles.shown(foodOn: foodOn)) { _, _ in todayLayout.follow() }
            // Frost on the rings' and buttons' rims, as on the glass behind them.
            .environment(\.noopSkyFrost, skyOn && !pastDay ? NoopGlassFrost.amount(tempC: skyNow?.tempC ?? 20) : 0)
            // The overview takes the page's place: the page fades, the sky stays.
            // Under it the page rests its clocks: the overview's glass cards re-blur whatever moves behind them,
            // and a live page there made the cards open and close with hitches on the phone.
            .modifier(NoopUnderOverview(navigation: navigation, shownRoute: shownRoute))
            .environment(\.noopKitMood, hasScenery ? day.rings.recovery.flatMap { theme.recipe?.score(.recovery, $0) } : nil)
            .environment(\.noopKitGlass, hasScenery ? NoopKitGlassPlace(scenery: scenery, space: Self.pageSpace, pageTop: Self.pageTop) : nil)
            .coordinateSpace(name: Self.pageSpace)
            // The weather outside behind the top of the page, when the wearer turned the sky on.
            // It scrolls with the page and reaches up under the status bar.
            .background(alignment: .top) {
                if let recipe = theme.recipe, hasScenery {
                    NoopKitSceneBackdrop(recipe: recipe, scenery: scenery, pageTop: Self.pageTop)
                        .modifier(NoopUnderOverview(navigation: navigation, shownRoute: shownRoute, fades: false))
                } else if let lake {
                    NoopLakeBackdrop(lake: lake, pageTop: Self.pageTop).transition(.opacity)
                } else if !pastDay, let skyNow {
                    TodaySkyBackdrop(now: skyNow, light: skyNow.light(), land: DaySky.land.scene(), depth: skyDepth,
                                     navigation: navigation, shownRoute: shownRoute)
                        .transition(.opacity)
                }
            }
        }
        // The weigh-in's number pad has no return key: a drag on the page closes it.
        .scrollDismissesKeyboard(.interactively)
        // The header's buttons, in the closed Duo's status column; under the overview, which covers the page.
        .noopColumnActions { todayHeaderActions(upright: $0) }
        // The soft top edge waits until the sky has thinned away: over the sky it read as a dark band.
        .modifier(TodaySkyTopEdge(sky: hasScenery || lake != nil || !pastDay && skyNow != nil ? skyDepth : nil))
        .overlay(alignment: .top) {
            NoopScorePillLayer(state: scorePill, values: todayRings(todayHeroID ?? ""), editing: todayEditing, navigation: navigation, shownRoute: shownRoute)
        }
        .overlay {
            NoopOverviewLayer(navigation: navigation, shownRoute: shownRoute, origin: overviewOrigin) { overviewScreen }
        }
        .environment(\.noopCirclesDoor, circlesDoor)
        .onChange(of: circlesDoor.asks) { _, _ in
            NoopHaptics.play(.enterEdit)
            todayEditing.draft = todayLayout.editableOrder
            noopWithAnimation(NoopMotion.swap) { todayEditing.active = true }
        }
        .noopFrontTask(id: circleFoodStamp) {
            guard !circleFoodStamp.isEmpty else { return }
            let key = circleFoodDay
            circleFood = (key, await NoopTodayFood.score(day: key, repo: repo, profile: profile))
        }
        .noopEditBar($todayEditing, layout: todayLayout) { navigation.push(.settingsLook) }
        // From the screen too: the weigh-in's card leaves once the reading is in, under the results.
        .modifier(NoopWeighInMeasuring(measuring: $weighMeasuring, typing: $weighTyping))
        // Presented from the screen, not from the header button inside it.
        .auraShareSheet(isPresented: $sharingToday) {
            .build(origin: .today, record: day, week: AuraShareWeek.from(repo.days))
        }
        .onAppear {
            NoopAgesPlanTodayCard.leaveTodayOnce(todayLayout)
            if let open = NoopYearBarDemo.start() { yearOpen = open }
            #if DEBUG
            if CommandLine.arguments.contains("--aura-energy-demo"), !todayLayout.order.contains("energy-level") {
                todayLayout.save(["energy-level"] + todayLayout.order)
            }
            #endif
            if !askingLook { offeringBedtime = AuraNotices.shouldOfferBedtime(sleeps: repo.sleeps) }
            offeringBackupPlace = NoopBackupPlaceCard.isDue(nights: repo.sleeps.count)
            Task {
                await reloadToReview()
            }
            todayPulseAnchor = Date()
            revealMorning()
        }
        // Activities answered in Fitness: Today is kept alive, so re-read the count on every return.
        .onChange(of: visits) { _, _ in Task { await reloadToReview(); await reloadNudges(); await askOnToday() } }
        .onReceive(NotificationCenter.default.publisher(for: .noopFastChanged)) { _ in Task { await reloadFast() } }
        .onReceive(NotificationCenter.default.publisher(for: AgesWeekRecap.changed)) { _ in reloadAgesWeek() }
        .onReceive(NotificationCenter.default.publisher(for: NoopLessonCard.changed)) { _ in reloadLesson() }
        .onReceive(NotificationCenter.default.publisher(for: JetLagTrips.changed)) { _ in Task { await jetLag.reload(repo: repo) } }
        .onReceive(NotificationCenter.default.publisher(for: FoodLog.didChange)) { _ in Task { await reloadFast() } }
        // On launch the day usually arrives after Today has appeared; ask then, not only on the next visit.
        .onChange(of: repo.loaded) { _, loaded in
            if loaded, !askingLook, !offeringBedtime {
                offeringBedtime = AuraNotices.shouldOfferBedtime(sleeps: repo.sleeps)
            }
        }
    }

    /// The breathing room under the rings, before whatever section the wearer put next.
    static let ringsGap: CGFloat = NoopSpace.xl

    private static let morningKey = "noop.haptics.morningReveal"

    /// Once a day, the first time Today shows the morning's own recovery (not yesterday's, which the
    /// rings fall back on until it exists), the phone gives its feel: bright for green, steady for
    /// yellow, soft and slow for red.
    private func revealMorning() {
        let key = Repository.localDayKey(Date())
        guard let r = repo.days.last(where: { $0.day == key })?.recovery,
              UserDefaults.standard.string(forKey: Self.morningKey) != key else { return }
        UserDefaults.standard.set(key, forKey: Self.morningKey)
        NoopHaptics.play(r >= 67 ? .morningGreen : r >= 34 ? .morningYellow : .morningRed)
    }

    /// Today's sections in their default order. The header and the look-back banner stay above them.
    static let todaySections: [NoopPageSection] = [
        NoopPageSection(id: "rings-gyro", title: "Rings · Gyro", detail: "Three orbits turning around a glowing core", topic: .headers, onByDefault: false),
        NoopPageSection(id: "rings-donuts", title: "Rings · Donuts", detail: "Three thick rings, with strain's target", topic: .headers, onByDefault: false),
        NoopPageSection(id: "rings-dials", title: "Rings · Dials", detail: "Three plain dials, recovery coloured by its band", topic: .headers, onByDefault: false),
        NoopPageSection(id: "rings", title: "Rings · Living", detail: "Recovery, strain and sleep as living rings", topic: .headers, onByDefault: false),
        NoopPageSection(id: "rings-segmented", title: "Rings · Segmented", detail: "Sleep in its stages, strain heating up, recovery on a gauge", topic: .headers, onByDefault: false),
        NoopPageSection(id: "rings-glance", title: "Rings · Glance", detail: "Recovery as a sphere of light, strain and sleep as dot meters, vitals in one line", topic: .headers, onByDefault: false),
        NoopPageSection(id: "rings-glow", title: "Rings · Glow", detail: "Recovery on a round dial with the hours of the day, strain and sleep as glowing tiles", topic: .headers, onByDefault: false),
        NoopPageSection(id: "rings-outline", title: "Rings · Outline", detail: "Three thick rings in one outlined card, with strain's target striped on its ring", topic: .headers, onByDefault: false),
        NoopPageSection(id: "rings-neon", title: "Rings · Neon", detail: "Three thick rings, each from pale to deep in its own colours, with a soft light", topic: .headers, onByDefault: false),
        // The breathing orb is Aura's recognisable look and opens Today. Activity
        // status is set when it matters, so it waits in Add.
        NoopPageSection(id: "breathe", title: "Breathing orb", detail: "Your pulse as a breathing sphere; tap it to breathe", topic: .headers),
        NoopPageSection(id: "status", title: "Activity status", detail: "Active, sick, injured or on a break, and for how long", topic: .tiles, onByDefault: false, half: true),
        NoopTodayTile.bedtime.section,
        NoopTodayTile.heart.section,
        NoopPageSection(id: "heart-big", title: String(localized: "Heart rate · Big"), detail: String(localized: "Your pulse in large digits, its zone and the last half hour"), topic: .headers, onByDefault: false),
        NoopPageSection(id: "heart-zones", title: String(localized: "Heart rate · Zones"), detail: String(localized: "A header like the breathing orb: your pulse, the five zones and how long you have been in yours"), topic: .headers, onByDefault: false),
        NoopTodayTile.effort.section,
        NoopTodayTile.steps.section,
        NoopTodayTile.calories.section,
        NoopTodayTile.stress.section,
        NoopTodayTile.debt.section,
        NoopTodayTile.workout.section,
        NoopTodayTile.weight.section,
        NoopTodayTile.cycle.section,
        NoopTodayTile.breathe.section,
        NoopTodayTile.recovery.section,
        NoopTodayTile.sleep.section,
        NoopTodayTile.stacks.section,
        NoopTodayTile.food.section,
        NoopTodayTile.rhythm.section,
        NoopPageSection(id: "sleep", title: "Last night", detail: "Sleep against your need", topic: .sleep, look: "night"),
        // Water (13 Nov 2026): the glass on by default; the pill, day line and tide wait in Add.
        NoopWaterSlotStyle.glass.section,
        NoopWaterSlotStyle.pill.section,
        NoopWaterSlotStyle.line.section,
        NoopWaterSlotStyle.tide.section,
        NoopPageSection(id: "sleep-tide", title: "Last night · Tide", detail: "The night drawn as water, its depth the depth of sleep", topic: .sleep, onByDefault: false, look: "night"),
        // Progress (17 Dec 2026, plan E3): on by default, removable like every card.
        NoopPageSection(id: "progress", title: String(localized: "Progress"), detail: String(localized: "Your streak, the next trophy and any chest waiting"), topic: .fitness),
        NoopPageSection(id: "coach", title: "Svea", detail: "Your morning read and the conversation", topic: .tools),
        NoopPageSection(id: "day", title: "Your day", detail: "Heart rate from bedtime to now, with stress", topic: .heart),
        NoopPageSection(id: "energy-level", title: String(localized: "Energy"), detail: String(localized: "From waking to bedtime: what drains you and what refills you"), topic: .energy),
        NoopPageSection(id: "energy", title: "Calories", detail: "What today has cost", topic: .energy, look: "calories"),
        NoopPageSection(id: "energy-reservoir", title: "Calories · Reservoir", detail: "The day's burn filling toward midnight", topic: .energy, onByDefault: false, look: "calories"),
        NoopPageSection(id: "vitals", title: "Vitals", detail: "Five signals, each against your own zone", topic: .body, look: "vitals"),
        NoopPageSection(id: "vitals-constellation", title: "Vitals · Constellation", detail: "Five signals as stars around your own zone", topic: .body, onByDefault: false, look: "vitals"),
        NoopPageSection(id: "stress-card", title: "Stress", detail: "Today's level, its half hours and time spent high", topic: .heart, onByDefault: false),
        NoopPageSection(id: "experiment", title: String(localized: "Experiment"), detail: String(localized: "Test one thing on your sleep: which night tonight is, and one tap to log it"), topic: .sleep),
        NoopPageSection(id: "logged", title: "Timeline", detail: "The day so far, and one tap to add to it", topic: .food),
        NoopPageSection(id: "stacks", title: "Stacks", detail: "Your supplements for today, to tick off", topic: .food, onByDefault: false),
        NoopPageSection(id: "alarm", title: "Alarm", detail: "Your next alarm, and when to be asleep for it", topic: .tools, onByDefault: false),
        NoopPageSection(id: "timer", title: "Timer", detail: "A nap, the eggs: a buzz on your wrist when time is up", topic: .tools, onByDefault: false),
        // Fasting (4 Dec 2026): Nutrition's card, on Today for those whose fourth tab is not Nutrition.
        NoopPageSection(id: "fasting", title: String(localized: "Fasting"), detail: String(localized: "Your fast, its goal, and Start or End"), topic: .food, onByDefault: false),
        // Sober (22 Dec 2026): the way to its page, whatever the fourth tab is.
        NoopPageSection(id: "detox", title: String(localized: "Sober"), detail: String(localized: "Time free of alcohol, smoking or anything you quit"), topic: .food, onByDefault: false),
        // The year's bar (24 Dec 2026): put here the first time it has a card; shown only while there is one.
        NoopPageSection(id: NoopYearBarStore.sectionID, title: String(localized: "Your year"),
                        detail: String(localized: "The bar you set for the year, and how far you are"), topic: .fitness, onByDefault: false),
        // Get younger on Today (22 Nov 2026): put here by the first plan; shown only while a plan runs.
        NoopPageSection(id: NoopAgesPlanTodayCard.sectionID, title: String(localized: "Your plan"),
                        detail: String(localized: "Get younger: this week's habit and aim for each target"), topic: .fitness, onByDefault: false)
    ] + NoopThemeRecipe.all.map {
        NoopPageSection(id: $0.headerID, title: String(localized: "Rings · \($0.shownName)"), detail: String(localized: "The three scores as this theme draws them"),
                        topic: .headers, onByDefault: false)
    } + NoopThemeCards.all + NoopBorrowedCard.sections

    /// The seeded shell's rings.
    static let demoRings = NoopRingValues(recovery: 68, strain: 54, sleep: 0.92, sleepMinutes: 432, sleepRuns: nil)

    /// The day's overview, grown out of the stack as the score pages grow out of the rings.
    private func openOverview() {
        navigation.push(.inbox)
    }

    /// Svea's notes and her ask bar show only when she is on and set up.
    private var sveaOn: Bool { companionOn && coach.isConfigured }

    private func closeOverview() { navigation.closeOverview() }

    private func openRing(_ circle: NoopCircle) {
        if circle == .stress {
            navigation.sheetZoom = "stress"
            navigation.stressSheetPresented = true
            return
        }
        // The score page grows out of the rings.
        navigation.pushOriginFrame = ringsFrame.frame
        switch circle {
        case .recovery:
            navigation.scoreDayOffset = navigation.todayDayOffset
            navigation.push(.recovery)
        case .strain:
            navigation.scoreDayOffset = navigation.todayDayOffset
            navigation.push(.strain)
        case .sleep: openSleep()
        case .energy: navigation.push(.energy)
        case .food: navigation.push(.nutrition)
        case .stress: break
        }
    }

    /// Sleep's page keeps a week of nights; a day further back opens its oldest.
    /// `open`: a card's push that grows the page out of it; nil pushes plainly.
    private func openSleep(_ open: ((NoopRoute) -> Void)? = nil) {
        navigation.selectedRestDay = min(navigation.todayDayOffset, NoopRestRecord.olderDays)
        if let open { open(.rest) } else { navigation.push(.rest) }
    }

    /// The day's three circles for the header `id`, with only the readings they show.
    private func todayRings(_ id: String) -> NoopRingValues {
        let shown = circles.shown(foodOn: foodOn, recoveryFixed: NoopTodayCircles.recoveryFixed(id))
        var values = todayScores
        values.circles = shown
        if shown.place(of: .energy) != nil { values.energy = day.energyLevel?.now }
        if shown.place(of: .stress) != nil { values.stress = day.stressTimeline.last { $0.level != nil }?.level }
        if shown.place(of: .food) != nil, circleFood?.day == circleFoodDay { values.food = circleFood?.score }
        // The line under the rings is about Recovery.
        if shown.place(of: .recovery) == nil { values.recoveryGap = nil; values.recoveryDrift = nil }
        return values
    }

    private var circleFoodDay: String {
        pastDay ? Repository.localDayKey(Calendar.current.date(byAdding: .day, value: -navigation.todayDayOffset, to: Date()) ?? Date())
            : NoopCycleDay.today(repo)
    }

    /// Empty, and nothing is read, until a circle shows food.
    private var circleFoodStamp: String {
        guard circles.shown(foodOn: foodOn).place(of: .food) != nil, todayLayout.order.contains(where: NoopTodayCircles.has) else { return "" }
        return "\(circleFoodDay)|\(repo.days.count)|\(visits)|\(NoopTodayFood.shared.edits)"
    }

    private var todayScores: NoopRingValues {
        #if DEBUG
        if CommandLine.arguments.contains("--noop-demo-rings") {
            var demo = Self.demoRings
            demo.sleepRuns = day.rest.latest?.runs
            return demo
        }
        #endif
        return day.rings ?? Self.demoRings
    }

    /// The orb or the rings open the page.
    private var ringsLead: Bool { todayHeroID != nil && todayHeroID == todayLayout.order.first(where: { !todaySectionEmpty($0) }) }

    /// The theme's lake, on the days that would have a sky.
    private var lake: NoopLake? { !pastDay && NoopLake.isBehindToday(weather: skyOn, theme: theme) ? lakeNow : nil }
    /// The page's top is a picture, so words on it are white.
    private var pictureBehind: Bool { skyOn || lake != nil || hasScenery }

    /// The day the page shows: past midnight and not yet slept, still the one before.
    private var shownDate: Date {
        Calendar.current.date(byAdding: .day, value: -(pastDay ? navigation.todayDayOffset : day.cycleShift), to: Calendar.current.startOfDay(for: Date())) ?? Date()
    }

    /// The day before the one shown, from what Today already holds.
    private var todayBefore: NoopKitBefore {
        let shift = day.cycleShift, offset = navigation.todayDayOffset
        let row = repo.days.last { $0.day == noopDayKeyBefore(offset, shift: shift) }
        return NoopKitBefore(sleep: day.rest.current.flatMap { day.rest.before($0.dayKey)?.score }.map { min(1, $0 / 100) },
                             recovery: row?.recovery.map { $0 / 100 }, strain: row?.strain.map { $0 / 100 },
                             isYesterday: offset == 0 && shift == 0)
    }

    /// What Today's header says in a recipe whose header is a sentence.
    private var daySentence: NoopDaySentence {
        let night = day.rest.current, rings = todayScores, row = shownRow
        // Vitals carries an older night's HRV over a night without one; the sentence is about this night alone.
        let hrv = row?.avgHrv == nil ? nil : day.vitals.first { $0.key == "hrv" }
        return NoopDaySentence(asleep: night?.asleepMin, need: night.map { day.rest.needMin(of: $0) }, sleep: rings.sleep.map { min(1, $0) * 100 },
                               recovery: rings.recovery, gap: pastDay ? RecoveryScorer.gap(hasRecovery: rings.recovery != nil, nightRecorded: night != nil, nightHasHrv: row?.avgHrv != nil, calibrationNights: nil) : rings.recoveryGap, hrv: hrv?.value,
                               hrvSide: hrv.map { $0.baseline == nil ? .unknown : !$0.outside ? .within : $0.value > $0.high ? .above : .below } ?? .unknown,
                               isToday: !pastDay && day.cycleShift == 0, isFirst: day.loaded && repo.sleeps.isEmpty && repo.importedSleep.isEmpty)
    }

    /// The stored row of the day on screen.
    private var shownRow: DailyMetric? { repo.days.last { $0.day == noopDayKey(navigation.todayDayOffset, shift: day.cycleShift) } }

    /// From the same places as Strain's page, its calendar's steps and the tiles.
    private var soFar: NoopSoFarCard.Figures {
        let minutes = day.ribbonSessions.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) / 60 }
        return .init(steps: shownRow?.steps,
                     exercise: NoopSoFarCard.Figures.exercise(minutes, recorded: !day.ribbonPoints.isEmpty || !day.ribbonSessions.isEmpty),
                     energy: day.energy?.totalBurnedSoFar)
    }

    private func openSoFar(_ tile: NoopTodayTile) {
        switch tile {
        case .steps: navigation.metricSheet = NoopMetricSheetRequest(metricID: "my-whoop:steps", group: "marker")
        case .calories: navigation.push(.energy)
        default: openRing(.strain)
        }
    }

    /// An empty slot card at about the loaded card's inner height, drawn only before the day's first read.
    private func slotHold(height: CGFloat) -> some View {
        NoopSlotCard(tint: NoopHTMLColor.ink) { Color.clear.frame(height: height) }
            .accessibilityHidden(true)
    }

    private func todaySectionEmpty(_ id: String) -> Bool {
        return baseSectionEmpty(id)
    }

    private func baseSectionEmpty(_ id: String) -> Bool {
        if pastDay, Self.liveOnlySections.contains(id) || NoopBorrowedCard(rawValue: id)?.followsDay == false { return true }
        switch id {
        // Svea's card is a door to a conversation; until she can answer, it is a closed one.
        case "coach": return (!companionOn || !coach.isConfigured || coach.proactiveLevel == .off)
        // Before the day's first read the two cards hold their place (`slotHold`), so nothing pushes the page.
        case "sleep-tide": return day.loaded && day.rest.current == nil
        case "energy-reservoir": return day.loaded && day.energy == nil
        case "experiment": return pastDay
        case "progress": return !medalsOn
        case NoopAgesPlanTodayCard.sectionID: return !NoopAgesPlanTodayCard.hasPlan
        // A sample one stands on its own above the page (`NoopYearBarDemo`).
        case NoopYearBarStore.sectionID: return yearBar.demo != nil || yearBar.card == .none
        default: return day.loaded && day.rest.current == nil && NoopBorrowedCard(rawValue: id)?.needsNight == true
        }
    }

    @NoopSectionBuilder
    private func todaySection(_ id: String) -> AnyView {
        switch id {
        case "experiment":
            NoopExperimentTodayCard(navigation: navigation).noopCardGap()
        case "progress":
            NoopProgressCard(navigation: navigation).noopCardGap().environment(\.noopSkyBehind, pictureBehind)
        case "fasting":
            NoopIntakeFastingSlot(navigation: navigation).noopCardGap().environment(\.noopSkyBehind, pictureBehind)
        case NoopYearBarStore.sectionID:
            NoopYearBarCard(open: openYear).noopCardGap().environment(\.noopSkyBehind, pictureBehind)
        case "detox":
            NoopSoberTodayCard(navigation: navigation).noopCardGap().environment(\.noopSkyBehind, pictureBehind)
        case let id where NoopTodayTile(sectionID: id) != nil:
            let tile = NoopTodayTile(sectionID: id)!
            // Only the heart tile shows the pulse, so only it reads it.
            Group {
                if tile == .heart {
                    NoopLiveBPMReader(off: pastDay) { bpm in
                        NoopTodayTileView(tile: tile, navigation: navigation, day: day, liveBPM: bpm).equatable()
                    }
                } else {
                    NoopTodayTileView(tile: tile, navigation: navigation, day: day, liveBPM: nil).equatable()
                }
            }
            // The hold guide outlines the page's first tile.
            .noopGuideTarget(.hold, on: id == todayLayout.order.first(where: { NoopTodayTile(sectionID: $0) != nil }))
        case "status":
            NoopSlotPill(symbol: activityStatus.status.symbol, tint: activityStatus.status.tint,
                         title: activityStatus.status.title, subtitle: activityStatus.untilText, accessory: .menu,
                         accessibility: "Activity status, \(activityStatus.status.title), \(activityStatus.untilText)", name: "Activity status") {
                activityStatusOpen = true
            }
        case "sleep-tide":
            if let night = day.rest.current {
                NoopOriginCard(navigation: navigation) { open in
                    NoopSleepTide(night: night, needMin: day.rest.needMin(of: night)) { openSleep(open) }
                }
            } else if !day.loaded {
                slotHold(height: 200)
            }
        case "energy-reservoir":
            if let energy = day.energy {
                NoopOriginCard(navigation: navigation) { open in NoopEnergyReservoir(summary: energy) { open(.energy) } }
            } else if !day.loaded {
                slotHold(height: 148)
            }
        case "vitals-constellation":
            NoopOriginCard(navigation: navigation) { open in NoopVitalsConstellation(vitals: day.vitals ?? []) { open(.vitals) } }
        case "rings-gyro":
            NoopTodayRings(values: todayRings(id), style: .gyro, open: openRing)
                .noopTracksFrame(ringsFrame)
                .padding(.bottom, Self.ringsGap)
        case "rings-donuts":
            NoopTodayRings(values: todayRings(id), style: .donuts, open: openRing)
                .noopTracksFrame(ringsFrame)
                .padding(.bottom, Self.ringsGap)
        case "rings-dials":
            NoopTodayRings(values: todayRings(id), style: .dials, open: openRing)
                .noopTracksFrame(ringsFrame)
                .padding(.bottom, Self.ringsGap)
        case "rings":
            NoopTodayRings(values: todayRings(id), style: .living, open: openRing)
                .noopTracksFrame(ringsFrame)
                .padding(.bottom, Self.ringsGap)
        case "rings-segmented":
            NoopTodayRings(values: todayRings(id), style: .segmented, open: openRing)
                .noopTracksFrame(ringsFrame)
                .padding(.bottom, Self.ringsGap)
        case "rings-glance":
            NoopGlanceHeader(values: todayRings(id), kcal: day.energy?.totalBurnedSoFar,
                             sleepNeedMin: day.rest.current.map { day.rest.needMin(of: $0) },
                             vitalsLine: todayVitalsValue, vitalsOut: todayVitalsOut,
                             open: openRing, openVitals: { navigation.push(.vitals) })
                .noopTracksFrame(ringsFrame)
                .padding(.bottom, Self.ringsGap)
        case "rings-glow":
            // Once a minute, for the hand at now; a past day has none.
            NoopSectionClock(.everyMinute) { clock in
                let now = Calendar.current.dateComponents([.hour, .minute], from: clock.date)
                NoopGlowHeader(values: todayRings(id),
                               hour: pastDay ? nil : Double(now.hour ?? 0) + Double(now.minute ?? 0) / 60,
                               sleepNeedMin: day.rest.current.map { day.rest.needMin(of: $0) }, open: openRing)
            }
            .noopTracksFrame(ringsFrame)
            .padding(.bottom, Self.ringsGap)
        case "rings-outline":
            NoopOutlineHeader(values: todayRings(id), open: openRing)
                .noopTracksFrame(ringsFrame)
                .padding(.bottom, Self.ringsGap)
        case "rings-neon":
            NoopNeonHeader(values: todayRings(id), open: openRing)
                .noopTracksFrame(ringsFrame)
                .padding(.bottom, Self.ringsGap)
        case NoopStoodOutCard.section.id:
            NoopStoodOutCard(vitals: day.vitals, loaded: day.loaded) { navigation.metricSheet = NoopMetricSheetRequest(metricID: $0) }
        case NoopStrainWeekCard.section.id:
            NoopStrainDaysReader(keys: NoopStrainDay.week(to: shownDate), rings: day.rings, isToday: !pastDay) { days in
                NoopStrainWeekCard(week: days.map(NoopStrainWeek.init)) { openRing(.strain) }
            }
        case NoopStrainMonthCard.section.id:
            NoopStrainDaysReader(keys: NoopStrainDay.month(to: shownDate), rings: day.rings, isToday: !pastDay) { days in
                NoopStrainMonthCard(month: days.map(NoopStrainMonth.init), last: shownDate, isToday: !pastDay)
            }
        case NoopSixCard.section.id:
            NoopSixCardReader(navigation: navigation, day: day, key: Repository.localDayKey(shownDate))
        case NoopEventCard.section.id:
            NoopEventCard(event: NoopEventStore.shared.event, today: YearBarDay(shownDate))
        case NoopSoFarCard.section.id:
            NoopSoFarCard(figures: soFar, isToday: !pastDay, open: openSoFar)
        case NoopScoreCalendarCard.section.id:
            NoopScoreCalendarCard(last: shownDate, rings: todayScores)
        case NoopTrainingGridCard.section.id:
            NoopTrainingGridCard(last: shownDate, strain: todayScores.strain)
        case let id where NoopThemeRecipe.header(id) != nil:
            NoopKitHeader(recipe: NoopThemeRecipe.header(id)!, values: todayRings(id), before: todayBefore, open: openRing, day: daySentence,
                          vitalsLine: todayVitalsValue, openVitals: { navigation.push(.vitals) },
                          hrv: day.vitals.first { $0.key == "hrv" }.map { "\($0.format($0.value)) ms" })
                .noopTracksFrame(ringsFrame)
                .modifier(NoopScorePillWatch(state: scorePill))
                .padding(.bottom, Self.ringsGap)
        case "breathe":
            VStack(spacing: NoopSpace.cardGap) {
                // Production has no charge left to draw, so the gauge and its door to Charge are absent;
                // the orb is Breathe's door either way.
                Button { navigation.push(.breathe) } label: {
                    NoopLiveBPMReader(off: pastDay) { bpm in
                        Act2BreathingOrb(
                            // Nothing computes charge yet, so the measured orb draws no gauge; these
                            // fixed inputs only hold its breathing shape as designed.
                            wakeCharge: 92,
                            charge: 56,
                            recordedBPM: 72,
                            isHistorical: false,
                            measured: true,
                            liveBPM: bpm
                        )
                    }
                }
                .buttonStyle(NoopHTMLPressStyle())
                // The HTML lays a Ø176 hit target over the sphere itself: the gauge around it opens
                // Charge, the orb is Breathe's door.
                .overlay {
                    Circle()
                        .fill(Color.clear)
                        .frame(width: 176, height: 176)
                        .contentShape(Circle())
                        .onTapGesture { navigation.push(.breathe) }
                        .accessibilityLabel("Breathe")
                        .accessibilityAddTraits(.isButton)
                }
            }
        case "sleep":
            VStack(spacing: NoopSpace.cardGap) {
                if let night = day.rest.current, day.rest.needMin > 0 {
                    // The night's page grows out of the card, and back shrinks it there.
                    NoopOriginCard(navigation: navigation) { open in
                        NoopTodayNightCard(night: night, needMin: day.rest.needMin(of: night),
                                           nightWorker: isNightWorker, week: day.rest.slots) { openSleep(open) }
                    }
                } else if todayLastSleepLine != nil {
                HStack(spacing: 12) {
                    Act2Glyph(.moon, size: 19, color: NoopHTMLColor.night)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(todayLastSleepLine ?? (isNightWorker ? "Last sleep · 7h 12m, 7m over your need" : "Last night · 7h 12m, 7m over your need"))
                            .noopCardFont(.sans(NoopType.footnote))
                            .foregroundStyle(NoopHTMLColor.inkSoft)
                        if let note = todayLastSleepNote {
                            Text(note.noopLocalized)
                                .noopCardFont(.sans(NoopType.caption))
                                .foregroundStyle(.noopCardFaint)
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal, NoopSpace.cardPadding)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .noopCardGround(NoopHTMLColor.night.opacity(0.09), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).stroke(NoopHTMLColor.night.opacity(0.2), lineWidth: 0.5))
                }
                // Rest left the tab bar for Fitness (22 Oct 2026). With a night on record the sleep
                // card above is its door; this row stays for a phone with no night yet.
                if day.rest.current == nil || (day.rest.needMin ?? 0) <= 0 {
                if theme == .neon {
                    Button { openSleep() } label: {
                        NoopNeonRow(title: String(localized: "Rest"), topic: .sleep, word: String(localized: "Last night, tonight and sleep debt"), lit: false)
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                } else {
                act2DestinationRow(
                    title: "Rest",
                    detail: "Last night, tonight and sleep debt",
                    glyph: .moon,
                    tint: NoopHTMLColor.night,
                    value: nil,
                    valueColor: NoopHTMLColor.nightLight
                ) { openSleep() }
                }
                }
            }
        case "coach":
            // Svea in her one look, as on every other page. With a Get younger plan
            // running she names today's step for it; without one she offers to make one.
            if let step = SveaAgesPlan.todayStep() {
                NoopSveaFloat(line: String(localized: "Today for your plan: \(step.name)")) {
                    NotificationCenter.default.post(name: .noopAskSvea, object: String(localized:
                        "What should I do today for my plan? My step this week: \(step.habit)"),
                        userInfo: ["origin": String(localized: "Your plan")])
                }
            } else if AgesTargets.shared.all.isEmpty, SveaAgesPlan.record?.currentInputs != nil {
                NoopSveaFloat(line: String(localized: "Make a plan with Svea")) {
                    NotificationCenter.default.post(name: .noopAskSvea, object: String(localized:
                        "Suggest a Get younger plan for me from my data."),
                        userInfo: ["origin": String(localized: "Your plan")])
                }
            } else {
                NoopSveaFloat(line: day.briefWrittenAt != nil
                              ? String(localized: "Svea has read your morning")
                              : String(localized: "Ask Svea about your day")) {
                    navigation.openSvea(configured: coach.isConfigured)
                }
            }
        case "day":
            VStack(spacing: NoopSpace.cardGap) {
                // Once a minute, not on every heartbeat: the card shows no live number, only the day up to now.
                NoopSectionClock(.everyMinute) { clock in
                    NoopTodayDayRibbon(points: day.ribbonPoints, sleep: day.ribbonSleep,
                                       sessions: day.ribbonSessions, resting: todayResting?.value,
                                       minute: clock.date, stress: day.stressTimeline,
                                       onStress: { navigation.stressSheetPresented = true },
                                       openPastMidnight: !pastDay && day.cycleShift > 0,
                                       charging: day.ribbonCharging,
                                       until: pastDay ? day.dayEnd : nil) { navigation.push(.heart) }
                }
            
            }
        case "energy":
            NoopOriginCard(navigation: navigation) { open in NoopTodayEnergyCard(record: day) { open(.energy) } }
        case "vitals":
            NoopOriginCard(navigation: navigation) { open in
                if todayGlows {
                    Button { open(.vitals) } label: { NoopGlowVitalsCard(vitals: day.vitals ?? []) }
                        .buttonStyle(NoopHTMLPressStyle())
                } else if theme == .neon {
                    Button { open(.vitals) } label: { NoopNeonVitalsCard(vitals: day.vitals, loaded: day.loaded) }
                        .buttonStyle(NoopHTMLPressStyle())
                } else if theme.outlines {
                    Button { open(.vitals) } label: { NoopOutlineHealthCard(vitals: day.vitals, loaded: day.loaded) }
                        .buttonStyle(NoopHTMLPressStyle())
                } else {
                act2DestinationRow(
                    title: "Vitals",
                    detail: "Five signals, each against your own zone",
                    glyph: .lungs,
                    tint: todayVitalsOut > 0 ? Color(hex: 0xF2B45C) : NoopHTMLColor.blue,
                    value: todayVitalsValue,
                    valueColor: todayVitalsOut > 0 ? Color(hex: 0xF3C888) : NoopHTMLColor.blueLight
                ) { open(.vitals) }
                }
            }
        case "heart-big", "heart-zones":
            NoopLiveBPMReader(off: pastDay) { bpm in
                NoopBigHeartCard(style: id == "heart-zones" ? .zones : .line,
                                 liveBPM: bpm, lastToday: day.dayHRPoints.last.map { ($0.ts, $0.bpm) },
                                 zones: profile.hrZoneSet) { navigation.sheetZoom = "heart"; navigation.push(.heart) }
            }
            .noopShellZoomSource("heart")
        case "energy-level":
            if day.loaded {
                NoopEnergyLevelCard(day: day.energyLevel) { navigation.push(.energy) }
            } else {
                slotHold(height: 128)
            }
        case "stress-card":
            NoopTodayStressCard(timeline: day.stressTimeline) { navigation.sheetZoom = "stress"; navigation.stressSheetPresented = true }
                .noopShellZoomSource("stress")
        case "logged":
            NoopTimelineCard(navigation: navigation, daysBack: navigation.todayDayOffset)
        case let id where NoopWaterSlotStyle(rawValue: id) != nil:
            NoopWaterSlot(style: NoopWaterSlotStyle(rawValue: id)!, navigation: navigation)
        case "stacks":
            // On a past day it ticks that day's stacks.
            NoopStacksCard(navigation: navigation, day: pastDay
                ? Repository.localDayKey(Calendar.current.date(byAdding: .day, value: -navigation.todayDayOffset, to: Date()) ?? Date())
                : nil)
        case "alarm":
            NoopAlarmRow(navigation: navigation, lightsOut: NoopLightsOut(day: day), countsDown: !windDownShows)
        case "timer":
            NoopTimerCard()
        case NoopAgesPlanTodayCard.sectionID:
            NoopOriginCard(navigation: navigation) { open in NoopAgesPlanTodayCard(open: { open(.ages) }) {
                withAnimation(NoopMotion.reveal) {
                    todayLayout.save(todayLayout.order.filter { $0 != NoopAgesPlanTodayCard.sectionID })
                }
            } }
        default:
            if let card = NoopBorrowedCard(rawValue: id) { NoopBorrowedCardView(card: card, navigation: navigation, day: day) }
        }
    }

    // MARK: - Today, measured (production shell)

    /// "Last night · 6h 37m, 1h 23m short of your need". The HTML's template is the over case; the
    /// short case keeps its words and names the direction. A night older than a day and a half is
    /// dated instead of called last night.
    private var todayLastSleepLine: String? {
        guard let night = day.rest.current, day.rest.needMin > 0 else { return nil }
        let recent = Date().timeIntervalSince(night.endDate) < 36 * 3600
        let lead = recent ? (isNightWorker ? "Last sleep" : "Last night") : night.longDate
        let diff = (night.asleepMin - day.rest.needMin).rounded()
        let delta = diff >= 0
            ? "\(NoopRestRecord.duration(diff)) over your need"
            : "\(NoopRestRecord.duration(-diff)) short of your need"
        return "\(lead) \u{00B7} \(NoopRestRecord.duration(night.asleepMin)), \(delta)"
    }

    /// Imported stage totals can fill the design's second sleep line without claiming a cause or
    /// timing that a totals-only WHOOP backup cannot establish.
    private var todayLastSleepNote: String? {
        guard let stages = day.rest.current?.stages else { return nil }
        let parts = [("Deep", stages.deep), ("REM", stages.rem)]
            .filter { $0.1 > 0 }
            .map { "\($0.0) \(NoopRestRecord.duration($0.1))" }
        return parts.isEmpty ? nil : parts.joined(separator: " \u{00B7} ")
    }

    /// The day's end: now for today, the moment a past day was read at otherwise.
    private var dayClose: Date { day.dayEnd ?? Date() }

    /// The wearer's resting pulse (the Vitals figure), for the Heart rows.
    private var todayResting: NoopVital? { day.vitals.first { $0.key == "rhr" } }

    private var todayVitalsOut: Int { day.vitalsOut ?? 1 }

    private var todayVitalsValue: String? {
        guard day.vitalsBanded > 0 else { return nil }
        let phrases = [String(localized: "all in zone"), String(localized: "one to watch"), String(localized: "two to watch"),
                       String(localized: "three to watch"), String(localized: "four to watch"), String(localized: "five to watch")]
        return phrases[min(5, day.vitalsOut)]
    }

    /// The band, share (or back to today) and Settings: in Today's header row, or upright in the closed Duo's
    /// status column.
    @ViewBuilder private func todayHeaderActions(upright: Bool) -> some View {
        // Nothing paired that reports a charge (an Apple Watch or an import alone): no chip, not
        // a dash that never fills.
        if battery != nil || strapPaired || fitbitOnly {
            let chip = NoopBatteryChip(percent: battery, syncing: glance.syncing,
                                       charging: charging, upright: upright) { navigation.push(.youPage) }
                .accessibilityHint("Opens You")
            // In the column the chip is a header button's disc, as on every page there.
            Group { if upright || theme.recipe?.filled == true { chip } else { chip.noopFrostRim(Capsule()).noopKitLit() } }
                .noopGuideTarget(.battery, ready: battery != nil)
        }
        if pastDay {
            if upright {
                NoopHeaderButton(label: "Today", action: backToToday) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: NoopHeaderButton<Image>.icon, weight: .medium))
                }
            } else {
                Button(action: backToToday) {
                    Text("Today")
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .padding(.horizontal, NoopSpace.s)
                        .frame(height: NoopControlSize.small.height)
                        .background(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous).stroke(Color.white.opacity(0.09), lineWidth: 0.5))
                        .noopKitLit()
                        .noopHitTarget()
                }
                .buttonStyle(NoopHTMLPressStyle())
            }
        } else {
            // Today's card for a story or a photo: the share studio, rings first.
            todayHeaderButton("square.and.arrow.up", label: "Share today", upright: upright) { sharingToday = true }
        }
        // The bell went into the stack: each update is a card there, and the Updates page is "All updates"
        // under it.
        // Settings live behind this gear since You left the tab bar (9 Nov 2026).
        todayHeaderButton("gearshape", label: "Settings", upright: upright) {
            navigation.settingsQuery = ""
            navigation.push(.settings)
        }
    }

    private func backToToday() {
        NoopHaptics.play(.tick)
        withAnimation(NoopMotion.swap) { navigation.askToday(back: 0) }
    }

    /// A square glass button in Today's header row; in the closed Duo's column the round header button every page
    /// has there.
    @ViewBuilder private func todayHeaderButton(_ symbol: String, label: String, upright: Bool,
                                                action: @escaping () -> Void) -> some View {
        if upright {
            NoopHeaderButton(label: label, action: action) {
                Image(systemName: symbol).font(.system(size: NoopHeaderButton<Image>.icon, weight: .medium))
            }
        } else if let recipe = theme.recipe, recipe.filled {
            Button(action: action) {
                Image(systemName: symbol).font(.system(size: 16, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    .frame(width: NoopCloseButton.side, height: NoopCloseButton.side)
                    .noopKitControl(recipe, in: Circle())
                    .noopHitTarget()
            }
            .buttonStyle(NoopHTMLPressStyle())
            .accessibilityLabel(label.noopLocalized)
        } else {
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: NoopControlSize.small.icon, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.inkSoft)
                    .frame(width: NoopControlSize.small.height, height: NoopControlSize.small.height)
                    .modifier(TodayHeaderBox(round: theme.recipe?.style.controls == .colored))
                    .noopHitTarget()
            }
            .buttonStyle(NoopHTMLPressStyle())
            .accessibilityLabel(label.noopLocalized)
        }
    }

    /// The same controls round, over a header that is a sentence, and the day as its first words.
    @ViewBuilder private var todaySentenceRow: some View {
        let sky = skyOn && !pastDay
        HStack(spacing: NoopSpace.xs) {
            NoopHeaderActions(spacing: NoopSpace.xs) { _ in
                todayHeaderButton("gearshape", label: "Settings", upright: true) {
                    navigation.settingsQuery = ""
                    navigation.push(.settings)
                }
                if battery != nil || strapPaired || fitbitOnly {
                    NoopBatteryChip(percent: battery, syncing: glance.syncing, charging: charging, upright: true) { navigation.push(.strap) }
                        .noopGuideTarget(.battery, ready: battery != nil)
                }
            }
            Spacer(minLength: 0)
            NoopHeaderButton(label: "The day before") {
                NoopHaptics.play(.tick)
                withAnimation(NoopMotion.swap) {
                    NoopCycleDay.stepping(Binding(get: { navigation.todayDayOffset }, set: { navigation.askToday(back: $0) }), shift: day.cycleShift).wrappedValue += 1
                }
            } glyph: {
                Image(systemName: "chevron.left").font(.system(size: NoopHeaderButton<Image>.icon, weight: .medium))
            }
            Button {
                NoopHaptics.play(.tick)
                todayCalendarOpen = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "calendar").font(.system(size: 14, weight: .medium)).accessibilityHidden(true)
                    Text(Self.shortTitleFormatter.string(from: shownDate).noopCaps).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(1.4)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .foregroundStyle(NoopHTMLColor.ink)
                .padding(.horizontal, NoopSpace.s)
                .frame(height: NoopHeaderButton<EmptyView>.side)
                .modifier(NoopHeaderGlass(shape: Capsule()))
                .noopHitTarget()
            }
            .buttonStyle(NoopPlainHitStyle())
            .noopGuideTarget(.day)
            .accessibilityLabel(!pastDay && day.cycleShift > 0 ? String(localized: "\(todayTitle.noopLocalized), until you sleep, open the calendar") : String(localized: "\(todayTitle), open the calendar"))
            NoopHeaderActions(spacing: NoopSpace.xs) { _ in
                if pastDay {
                    NoopHeaderButton(label: "Today", action: backToToday) {
                        Image(systemName: "arrow.uturn.backward").font(.system(size: NoopHeaderButton<Image>.icon, weight: .medium))
                    }
                } else {
                    todayHeaderButton("square.and.arrow.up", label: "Share today", upright: true) { sharingToday = true }
                }
            }
        }
        VStack(alignment: .leading, spacing: 2) {
            Text(todayTitle.noopLocalized).font(.system(.title2, design: .rounded, weight: .medium)).lineLimit(1).minimumScaleFactor(0.6)
            // After midnight, before you sleep: why the date is yesterday's (`NoopCycleDay`).
            if !pastDay, day.cycleShift > 0 {
                Text("Until you sleep").font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).transition(.opacity)
            }
        }
        .foregroundStyle(sky ? NoopHTMLColor.ink : Color(hex: 0xC8C8CC))
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .accessibilityElement(children: .combine)
    }

    private var todayHeader: some View {
        // One row: the date opens the calendar, and across from it the band and the updates. The wearer's status is a tile on the page itself (25 Oct 2026).
        VStack(alignment: .leading, spacing: 14) {
            if theme.recipe?.header == .sentence { todaySentenceRow } else {
            HStack(alignment: theme.recipe?.figures == .serif ? .top : .center, spacing: 10) {
            Button {
                NoopHaptics.play(.tick)
                todayCalendarOpen = true
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    if theme.recipe?.figures == .serif {
                        // Large serif letters: the date small over one word, as this width holds no more.
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(Self.eyebrowFormatter.string(from: shownDate).noopCaps)
                                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).noopCapsTracking(1.4)
                                .foregroundStyle(NoopHTMLColor.ink).lineLimit(1).minimumScaleFactor(0.7)
                            TodayDateChevron(navigation: navigation)
                        }
                        titleWords(todayWord, font: NoopKitSerif.title(46))
                    } else {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        // Always the full size (6 Nov 2026): it used to shrink to fit beside the buttons. The
                        // month shortens instead when the whole date doesn't fit.
                        ViewThatFits(in: .horizontal) {
                            titleText(todayTitle)
                            titleText(todayTitleShort)
                            if todayGlows { titleText(todayTitleShort, tight: true) }
                            titleWords(todayTitleShort)
                        }
                        TodayDateChevron(navigation: navigation)
                    }
                    }
                    // After midnight, before you sleep: why the date is yesterday's (`NoopCycleDay`).
                    if !pastDay, day.cycleShift > 0 {
                        Text("Until you sleep")
                            .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                            .foregroundStyle(NoopHTMLColor.faint)
                            .transition(.opacity)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
            .noopGuideTarget(.day)
            .accessibilityLabel(!pastDay && day.cycleShift > 0 ? String(localized: "\(todayTitle.noopLocalized), until you sleep, open the calendar") : String(localized: "\(todayTitle), open the calendar"))

                Spacer(minLength: 4)

                // The band and the updates as two separate controls, each at the height of the date
                // beside them (25 Oct 2026).
                // On the closed iPhone Duo they stand in the status column instead (`noopColumnActions`).
                NoopHeaderActions(spacing: 9) { todayHeaderActions(upright: $0) }
                    .fixedSize()
            }
            }

            // The breathing prompt belongs to the orb and moves with it; a past day keeps its header.
        }
        .padding(.bottom, 4)
        // A status kept for a set time runs out on its own; read it again whenever Today comes back.
        .onAppear { activityStatus = .load() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { activityStatus = .load() }
            if phase == .active { Task { await askOnToday() } }
        }
        .task(id: "\(day.rest.latest?.dayKey ?? "")|\(repo.loaded)|\(onboarded)") { await askOnToday() }
        .onChange(of: navigation.celebrating) { _, up in if !up { Task { await askOnToday() } } }
        .sheet(isPresented: Binding(get: { lastNightAsked != nil }, set: { open in
            if !open, let night = lastNightAsked { NoopLastNightSheet.close(night); lastNightAsked = nil }
        })) {
            if let night = lastNightAsked {
                NoopLastNightSheet(night: night) {
                    NoopLastNightSheet.close(night)
                    lastNightAsked = nil
                } onFillYesterday: { day in
                    navigation.journalDay = day
                    navigation.journalOpensOnAnswers = true
                    navigation.push(.journal)
                }
                .noopSheet()
            }
        }
        // The night's sheet put away: the new year is next, if it waits.
        .onChange(of: lastNightAsked == nil) { _, away in if away { Task { await askAboutYear() } } }
        .sheet(item: Binding(get: { yearOpen }, set: { if $0 == nil { closeYear() } else { yearOpen = $0 } })) { open in
            NoopYearBarHost(open: open, next: { yearOpen = $0 }, close: closeYear)
                .onAppear { if open == .main(.january) { yearBar.shown() } }
        }
        // The coffee asks wait until no other sheet is up (`NoopSupportPrompt`), and never share a day with the new year...
        // ...and until the record has loaded, so the days are the wearer's own and not a cold start's zero.
        // The ask is read here, in the body, so one arriving redraws Today; the getter alone runs later.
        .sheet(item: Binding(get: { [showing = support.showing] in repo.loaded && lastNightAsked == nil && !showReleaseNotes && yearOpen == nil && !yearShownToday && !yearBar.isDue ? showing : nil },
                             set: { support.showing = $0 })) { ask in
            NoopSupportSheet(ask: ask, loadDays: {
                // The whole history, not the recent nights `repo.sleeps` holds: a long-time wearer's first night is old.
                let wake = await repo.allSleepSessions().map { Repository.localDayKey(Date(timeIntervalSince1970: TimeInterval($0.endTs))) }
                return NoopSupportPrompt.days(wakeDays: wake, importedDays: Set(repo.importedSleep.keys),
                                              since: UserDefaults.standard.string(forKey: NoopSupportPrompt.sinceKey),
                                              today: Repository.localDayKey(Date()))
            }) {
                support.showing = nil
            }
            .noopSheet([.large])
            // The sheet's own wash in the café's warm colour, top to bottom, not Today's blue.
            .environment(\.noopAccent, NoopAccent(fill: NoopHTMLColor.warm, ink: NoopHTMLColor.warmInk))
        }
        .sheet(isPresented: $weatherPlaceOpen) {
            NoopWeatherPlaceSheet(
                title: "Weather place",
                intro: "Where the weather sky and Water's hot days read the weather. Open-Meteo gets only this place.",
                onClose: { weatherPlaceOpen = false },
                onChange: {
                    guard DayWeather.source != .off else { return }
                    NoopWeatherPlaceCard.answer()
                    askingWeatherPlace = false
                }, startsOn: .city)
        }
        .sheet(isPresented: $longNightOpen) {
            if let night = day.rest.latest {
                NoopLongNightSheet(night: night, onAllSleep: {
                    longNightOpen = false
                    withAnimation(NoopMotion.reveal) { longNightDone = true }
                }, onFix: {
                    longNightOpen = false
                    longNightDone = true
                    navigation.push(.rest)
                })
                .noopFloatingSheet(height: NoopLongNightSheet.height)
            }
        }
        .sheet(isPresented: $fastEndOpen) {
            if let fast {
                NoopFastEndSheet(fast: fast, goalHours: NutritionGoals.load().fastGoalHours) { at in
                    fastEndOpen = false
                    NoopHaptics.play(.save)
                    guard let row = fast.row else { return }
                    Task { await repo.endFast(row, at: at) }
                }
                .environment(\.noopAccent, NoopAccent.of(NoopIntakeTone.fasting))
                .noopFloatingSheet(height: 470)
            }
        }
        .sheet(item: $quickFixRow) { target in
            NoopActivityConfirmSheet(row: target.row, onDone: { Task { await reloadToReview() } })
                .noopSheet()
        }
        .sheet(isPresented: $activityStatusOpen) {
            NoopActivityStatusSheet(state: $activityStatus)
                .noopFloatingSheet(height: NoopActivityStatusSheet.height)
        }
        .sheet(isPresented: $todayCalendarOpen) {
            // Each day ringed by the measure picked from the chips.
            NoopDayCalendarSheet(offset: Binding(get: { navigation.todayDayAsked }, set: { navigation.askToday(back: $0) }), shift: cycleShift, metrics: [
                NoopMonthSheetMeasure(id: "recovery", title: String(localized: "Recovery")) { date in
                    repo.days.last { $0.day == Repository.localDayKey(date) }?.recovery
                        .map { (min(1, $0 / 100), theme.dayColor(.recovery, $0)) }
                },
                NoopMonthSheetMeasure(id: "strain", title: String(localized: "Strain")) { date in
                    repo.days.last { $0.day == Repository.localDayKey(date) }?.strain
                        .map { (min(1, $0 / 100), theme.dayColor(.strain, $0)) }
                },
                // The night that ended on the day, as the Sleep page's calendar rings it.
                NoopMonthSheetMeasure(id: "sleep", title: String(localized: "Sleep")) { date in
                    let rest = day.rest, key = Repository.localDayKey(date)
                    guard rest.needMin > 0,
                          let n = rest.slots.lazy.compactMap({ $0 }).first(where: { $0.dayKey == key }) else { return nil }
                    let fill = n.score.map { $0 / 100 } ?? n.asleepMin / rest.needMin(of: n)
                    return (min(1, fill), theme.dayColor(.sleep, min(1, fill) * 100))
                },
            ])
            .noopFloatingSheet(height: NoopDayCalendarSheet.height)
        }
    }

    /// "Today, October 25"; a looked-back day by its own date.
    @ViewBuilder private func titleText(_ text: String, tight: Bool = false) -> some View {
        if todayGlows, NoopDotGlyphs.draws(text.noopLocalized) {
            NoopDotText(text: text.noopLocalized, pitch: tight ? 1.9 : 2.6).foregroundStyle(NoopHTMLColor.inkSoft)
        } else {
            titleWords(text)
        }
    }

    private func titleWords(_ text: String, font: Font? = nil) -> some View {
        // Volt writes it in capitals, as its card titles.
        let caps = theme.recipe?.titles == .white
        return Text(caps ? text.noopLocalized.noopCaps : text.noopLocalized)
            .font(font ?? theme.recipe?.pageTitle ?? NoopHTMLFont.outfit(NoopType.title3, weight: .medium))
            .tracking(caps ? 0.4 : theme.recipe?.pageTitle == nil ? -0.4 : 0)
            // A touch under full white, so the date doesn't shout over the page.
            .foregroundStyle(hasScenery ? AnyShapeStyle(LinearGradient(colors: [Color(hex: 0x6BF2B4), Color(hex: 0xBDE9A0), Color(hex: 0xF7D88A)], startPoint: .leading, endPoint: .trailing)) : AnyShapeStyle(NoopHTMLColor.inkSoft))
            .lineLimit(1).minimumScaleFactor(0.5)
    }

    /// Today's date: the present cycle's own day, which after midnight and before the next sleep is still
    /// the day that began with the last night (`NoopCycleDay`).
    private var todayCycleDate: Date {
        Calendar.current.date(byAdding: .day, value: -day.cycleShift, to: Date()) ?? Date()
    }

    /// "Today", "Yesterday" or the day of the week, under a small line with the date.
    private var todayWord: String {
        guard pastDay else { return String(localized: "Today") }
        return navigation.todayDayOffset == 1 ? String(localized: "Yesterday") : Self.longWeekdayFormatter.string(from: shownDate).noopCapitalizedFirst
    }

    /// "Today, Nov 6": the title when the full month doesn't fit beside the header buttons.
    private var todayTitleShort: String {
        let date = shownDate
        let day = Self.shortTitleFormatter.string(from: date)
        guard pastDay else { return String(localized: "Today, \(day)") }
        return navigation.todayDayOffset == 1 ? String(localized: "Yesterday, \(day)") : Self.weekdayFormatter.string(from: date) + ", " + day
    }

    private static let shortTitleFormatter: DateFormatter = {
        let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("MMMd"); return f
    }()

    private var todayTitle: String {
        guard pastDay, let date = Calendar.current.date(byAdding: .day, value: -navigation.todayDayOffset, to: Date()) else {
            return String(localized: "Today, \(Self.titleFormatter.string(from: todayCycleDate))")
        }
        return navigation.todayDayOffset == 1
            ? String(localized: "Yesterday, \(Self.titleFormatter.string(from: date))")
            : Self.weekdayFormatter.string(from: date) + ", " + Self.titleFormatter.string(from: date)
    }

    private static let eyebrowFormatter: DateFormatter = {
        let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEEMMMd"); return f
    }()

    private static let longWeekdayFormatter: DateFormatter = {
        let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEEE"); return f
    }()

    private static let weekdayFormatter: DateFormatter = {
        let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEE"); return f
    }()

    private static let titleFormatter: DateFormatter = {
        let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("MMMM d"); return f
    }()

    private func act2DestinationRow(
        title: String,
        detail: String,
        glyph: Act2GlyphKind,
        tint: Color,
        value: String?,
        valueColor: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 13) {
                Act2Glyph(glyph, size: 21, color: tint)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title.noopLocalized).noopCardFont(.sans(NoopType.subhead, weight: .semibold))
                    Text(detail.noopLocalized)
                        .noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .lineSpacing(2)
                }
                Spacer(minLength: 5)
                if let value {
                Text(value.noopLocalized)
                    .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(valueColor)
                    .fixedSize(horizontal: true, vertical: false)
                }
                Act2CSSChevron(size: 8, color: NoopHTMLColor.chevronDim)
            }
            .padding(.horizontal, NoopSpace.cardPadding)
            .padding(.vertical, 15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .noopCardFill(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).stroke(NoopHTMLColor.border, lineWidth: 0.5))
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    // MARK: - Overview

    /// The day's overview, in place of the old Updates page: over Today, whose
    /// page fades while its cards rise into a list; every update kept follows, answerable here as on its card. X, or
    /// a tap below the list, folds it back. The stack's chevron, "All updates" and a notification open it (`.inbox`).
    private var overviewScreen: some View {
        let cards = todayPromptCards
        // An update still waiting as a card is shown once, as the card.
        let shown = Set(cards.map(\.id))
        let groups = inboxGroups.compactMap { group -> Act2InboxGroup? in
            let items = group.items.filter { !shown.contains("update-\($0.id)") }
            return items.isEmpty ? nil : Act2InboxGroup(id: group.id, title: group.title, note: group.note, items: items)
        }
        return NoopScreen(bottomInset: sveaOn ? 110 : 40, topInset: 58) {
            VStack(alignment: .leading, spacing: 0) {
                NoopGlassDisc(symbol: "xmark", label: "Close", action: closeOverview)
                    .padding(.bottom, 14)
                    .modifier(NoopOverviewPiece(role: .fades))

                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Date().formatted(.dateTime.month(.wide).day()))
                            .font(NoopHTMLFont.outfit(NoopType.title2))
                            .tracking(-0.625)
                        Text("Overview")
                            .font(NoopHTMLFont.sans(NoopType.footnote))
                            .foregroundStyle(NoopHTMLColor.copy)
                    }
                    .padding(.bottom, 4)
                    .modifier(NoopOverviewPiece(role: .fades))

                    // Everything under the title rises out of Today's top card as one (`NoopOverviewRise`).
                    VStack(alignment: .leading, spacing: NoopStackLook.margin) {
                    NoopTodayStack(cards: cards, listed: true)

                    // Svea's earlier notes today under her latest, each opening its own chat.
                    if sveaOn {
                        ForEach(sveaToday.notes.dropLast().reversed(), id: \.page) { note in
                            NoopSveaTodayNoteView(note: note) {
                                NotificationCenter.default.post(name: .noopOpenSveaNote, object: note,
                                                                userInfo: ["origin": String(localized: "Today")])
                            }
                            .padding(.horizontal, NoopStackLook.widen)
                            .modifier(NoopOverviewPiece(role: .rest))
                        }
                    }

                    if groups.isEmpty, cards.isEmpty {
                        VStack(spacing: 9) {
                            Text("Nothing waiting")
                                .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.inkSoft)
                            Text("Proposals, notices and anything you put away land here. Nothing is repeated, and a run of the same finding counts once.")
                                .font(NoopHTMLFont.sans(NoopType.caption))
                                .foregroundStyle(.noopCardFaint)
                                .lineSpacing(4.56)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 26)
                        .frame(maxWidth: .infinity)
                        .modifier(NoopStackSurface())
                        .modifier(NoopOverviewPiece(role: .rest))
                    }

                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                NoopSectionLabel(group.title)
                                Spacer()
                                Text(group.note.noopLocalized)
                                    .font(NoopHTMLFont.sans(NoopType.eyebrow))
                                    .foregroundStyle(NoopHTMLColor.faint)
                            }
                            .padding(.horizontal, 2)
                            .padding(.top, 6)

                            VStack(spacing: 0) {
                                ForEach(Array(group.items.enumerated()), id: \.element.id) { index, item in
                                    if index > 0 {
                                        Divider().overlay(NoopHTMLColor.border)
                                    }
                                    inboxRow(item)
                                }
                            }
                            .padding(.horizontal, NoopSpace.cardPadding)
                            .padding(.vertical, 2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .modifier(NoopStackSurface())
                        }
                        .modifier(NoopOverviewPiece(role: .rest))
                    }
                    NoopActionButton(title: "Everything Aura found", systemImage: "clock.arrow.circlepath", variant: .secondary) {
                        navigation.push(.findings)
                    }
                    .modifier(NoopOverviewPiece(role: .rest))
                    }
                    .modifier(NoopOverviewRise())

                }

                // Below the list, room to tap.
                Color.clear
                    .frame(maxWidth: .infinity, minHeight: 320)
            }
            // A tap on any empty space folds the overview back, between the cards and in the margins too, as the Lock
            // Screen's do. Behind everything, so a card or a row takes its own tap.
            .background {
                Color.clear
                    .contentShape(Rectangle())
                    .padding(.horizontal, -NoopSpace.gutter)
                    .padding(.top, -NoopSpace.gutter)
                    .onTapGesture(perform: closeOverview)
                    .accessibilityHidden(true)
            }
        }
        // Ask Svea anything, under the day's notes.
        .overlay(alignment: .bottom) {
            if sveaOn {
                NoopSveaFloat(line: String(localized: "Ask Svea anything")) {
                    navigation.openSvea(configured: coach.isConfigured)
                }
                .padding(.horizontal, NoopSpace.gutter)
                .padding(.bottom, NoopSpace.l)
                .modifier(NoopOverviewPiece(role: .fades))
            }
        }
        .environment(\.noopSkyBehind, skyOn || hasScenery)
        .onAppear {
            // The overview is its own copy of this screen: it reads the day's cards as Today does.
            if !askingLook { offeringBedtime = AuraNotices.shouldOfferBedtime(sleeps: repo.sleeps) }
            offeringBackupPlace = NoopBackupPlaceCard.isDue(nights: repo.sleeps.count)
            Task {
                await reloadToReview()
                await reloadNudges()
            }
            updateStore.pruneExpired()
            // Worth knowing is read once: what was seen on the last open is gone now. An
            // update still waiting to download stays until it is installed.
            let gone = Set(updateStore.items.filter { $0.read && $0.category == .informative && $0.kind != .newVersion }.map(\.id))
            // Opening the overview is reading the updates in its list. Only a proposal still waiting on a yes or
            // no stays unread, and so does an update still shown as a card, which stays on Today.
            let cardIDs = Set(todayPromptCards.map(\.id))
            let read = Set(updateStore.items.filter { item in
                guard !item.read else { return false }
                let waiting = item.category == .actionable
                    && inboxDecision(for: item.id.uuidString) == nil
                    && storedDecision(for: item.planProposalId) == nil
                return !waiting && !cardIDs.contains("update-\(item.id.uuidString)")
            }.map(\.id))
            // One change, one save and one redraw, not one per update (5 Dec 2026).
            updateStore.settle(read: read, remove: gone)
        
        }
    }

    private func inboxRow(_ item: Act2InboxItem) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Circle()
                .fill(item.showsUnreadDot ? NoopHTMLColor.blue : Color.clear)
                .frame(width: 6, height: 6)
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(item.title.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: item.titleIsBold ? .semibold : .regular))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(item.when.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.eyebrow))
                        .foregroundStyle(NoopHTMLColor.faint)
                        .monospacedDigit()
                        .fixedSize(horizontal: true, vertical: false)
                }

                Text(item.subtitle.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .lineSpacing(3.96)
                    .fixedSize(horizontal: false, vertical: true)

                inboxActions(for: item)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // CSS line boxes match, but SwiftUI collapses the rows' normal leading around their
        // controls. These asymmetric half-point paddings reproduce the measured HTML row
        // bounds without changing wrapping or the 14px visual inset at either edge.
        .padding(.top, 15)
        .padding(.bottom, item.usesActionSpacing ? 17.5 : 16.5)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func inboxActions(for item: Act2InboxItem) -> some View {
        if let decision = item.decision {
            Text(inboxResolution(for: item, decision: decision))
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(decision == .accept ? Color(hex: 0x8FE3B4) : Color(hex: 0x7F8A85))
                .lineSpacing(3.26)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        } else {
            switch item.action {
            case .proposal:
                HStack(spacing: 7) {
                    inboxActionButton("Accept", tint: NoopAccent.page(NoopHTMLColor.blue).words, ink: NoopAccent.page(NoopHTMLColor.blueLight).words) {
                        decideInbox(item, as: .accept)
                    }
                    inboxActionButton("Change", tint: NoopHTMLColor.night, ink: Color(hex: 0xC9D0EE)) {
                        decideInbox(item, as: .change)
                    }
                    inboxActionButton("Decline", tint: Color.white, ink: NoopHTMLColor.inkSoft) {
                        decideInbox(item, as: .decline)
                    }
                }
                .padding(.top, 6)
            case .restore:
                HStack {
                    inboxActionButton("Put it back", tint: NoopAccent.page(NoopHTMLColor.blue).words, ink: NoopAccent.page(NoopHTMLColor.blueLight).words) {
                        restoreInboxItem(item)
                    }
                    Spacer()
                }
                .padding(.top, 6)
            case .release:
                HStack {
                    inboxActionButton("Read it", tint: NoopAccent.page(NoopHTMLColor.blue).words, ink: NoopAccent.page(NoopHTMLColor.blueLight).words) {
                        // Read now, so it leaves the list.
                        if let sourceItemID = item.sourceItemID {
                            withAnimation(NoopMotion.reveal) { updateStore.remove(sourceItemID) }
                        }
                        showReleaseNotes = true
                    }
                    Spacer()
                }
                .padding(.top, 6)
            case .update(let build):
                HStack {
                    inboxActionButton("Read and download", tint: NoopAccent.page(NoopHTMLColor.blue).words, ink: NoopAccent.page(NoopHTMLColor.blueLight).words) {
                        if let sourceItemID = item.sourceItemID {
                            updateStore.markRead(sourceItemID)
                        }
                        NoopUpdateCenter.shared.present(build: build)
                    }
                    Spacer()
                }
                .padding(.top, 6)
            case .download(let url):
                HStack {
                    inboxActionButton("Open release", tint: NoopAccent.page(NoopHTMLColor.blue).words, ink: NoopAccent.page(NoopHTMLColor.blueLight).words) {
                        if let sourceItemID = item.sourceItemID {
                            updateStore.markRead(sourceItemID)
                        }
                        UIApplication.shared.open(url)
                    }
                    Spacer()
                }
                .padding(.top, 6)
            case .report:
                HStack {
                    inboxActionButton("Report a bug", tint: NoopAccent.page(NoopHTMLColor.blue).words, ink: NoopAccent.page(NoopHTMLColor.blueLight).words) {
                        // Read now, so it leaves the list.
                        if let sourceItemID = item.sourceItemID {
                            withAnimation(NoopMotion.reveal) { updateStore.remove(sourceItemID) }
                        }
                        NotificationCenter.default.post(name: .noopOpenBugReport, object: nil)
                    }
                    Spacer()
                }
                .padding(.top, 6)
            case .none:
                EmptyView()
            }
        }
    }

    private func inboxActionButton(
        _ label: String,
        tint: Color,
        ink: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(label.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                .foregroundStyle(ink)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(tint.opacity(0.34), lineWidth: 0.5))
        }
        .buttonStyle(NoopPlainHitStyle())
    }

    private var inboxGroups: [Act2InboxGroup] {
        liveInboxGroups
    }

    private var liveInboxItems: [Act2InboxItem] {
        updateStore.sortedItems.map { item in
            let key = item.id.uuidString
            let decision = inboxDecision(for: key) ?? storedDecision(for: item.planProposalId)
            let action: Act2InboxAction
            if item.kind == .whatsNew {
                action = .release
            } else if item.deepLink == UpdateStore.bugReportLink {
                action = .report
            } else if item.kind == .newVersion, let link = item.deepLink, link.hasPrefix(UpdateWatch.buildLinkPrefix),
                      let build = Int(link.dropFirst(UpdateWatch.buildLinkPrefix.count)) {
                action = .update(build)
            } else if item.kind == .newVersion, let link = item.deepLink, let url = URL(string: link),
                      url.scheme == "https" {
                action = .download(url)
            } else if item.category == .actionable, decision == nil {
                action = .proposal(planProposalID: item.planProposalId)
            } else if item.category == .statusReminder, item.kind == .dismissedCard {
                action = .restore
            } else {
                action = .none
            }
            return Act2InboxItem(
                id: key,
                title: item.title,
                subtitle: item.message,
                when: inboxWhen(item.date),
                date: item.date,
                action: action,
                decision: decision,
                acceptedCopy: "Accepted.",
                sourceItemID: item.id,
                showsUnreadDot: !item.read,
                titleIsBold: item.category == .actionable
            )
        }
    }

    private var liveInboxGroups: [Act2InboxGroup] {
        let needs = liveInboxItems.filter { item in
            guard let sourceID = item.sourceItemID,
                  let source = updateStore.items.first(where: { $0.id == sourceID }) else { return false }
            return source.category == .actionable
        }
        let knowing = liveInboxItems.filter { item in
            guard let sourceID = item.sourceItemID,
                  let source = updateStore.items.first(where: { $0.id == sourceID }) else { return false }
            return source.category == .informative
        }
        let away = liveInboxItems.filter { item in
            guard let sourceID = item.sourceItemID,
                  let source = updateStore.items.first(where: { $0.id == sourceID }) else { return false }
            return source.category == .statusReminder && source.keptUntil == nil
        }
        // Findings (illness, strap battery, a new best) stay here for 90 days after they leave Today, so a
        // dismissed notification never loses one.
        let earlier = liveInboxItems.filter { item in
            guard let sourceID = item.sourceItemID,
                  let source = updateStore.items.first(where: { $0.id == sourceID }) else { return false }
            return source.keptUntil != nil
        }
        let pending = needs.filter { $0.decision == nil }.count
        return [
            needs.isEmpty ? nil : Act2InboxGroup(id: "decision", title: String(localized: "Needs a decision"), note: pending == 0 ? String(localized: "all answered") : String(localized: "\(pending) waiting"), items: needs),
            knowing.isEmpty ? nil : Act2InboxGroup(id: "knowing", title: "Worth knowing", note: "nothing to answer", items: knowing),
            away.isEmpty ? nil : Act2InboxGroup(id: "away", title: "Put away", note: "kept for seven days", items: away),
            earlier.isEmpty ? nil : Act2InboxGroup(id: "earlier", title: "Earlier", note: "kept for 90 days", items: earlier)
        ].compactMap { $0 }
    }

    private func decideInbox(_ item: Act2InboxItem, as decision: Act2InboxDecision) {
        navigation.inboxDecisionValues[item.id] = decision.rawValue
        if case let .proposal(planProposalID) = item.action, let planProposalID {
            switch decision {
            case .accept:
                planStore.accept(planProposalID)
            case .decline:
                planStore.decline(planProposalID)
            case .change:
                break
            }
        }
        if let sourceID = item.sourceItemID {
            updateStore.markRead(sourceID)
        }
    }

    private func restoreInboxItem(_ item: Act2InboxItem) {
        guard let sourceID = item.sourceItemID,
              let source = updateStore.items.first(where: { $0.id == sourceID }) else {
            navigation.inboxRestored = true
            return
        }
        if let payload = source.restorePayload {
            UserDefaults.standard.set(false, forKey: TodayCardDismissal.flagKey(payload))
        }
        updateStore.requestRestore(source)
    }

    private func inboxResolution(for item: Act2InboxItem, decision: Act2InboxDecision) -> String {
        switch decision {
        case .accept:
            return item.acceptedCopy
        case .change:
            return "Opened for editing — nothing changes until you save it."
        case .decline:
            return "Declined. Svea will not raise it again this week."
        }
    }

    private func inboxDecision(for id: String) -> Act2InboxDecision? {
        navigation.inboxDecisionValues[id].flatMap(Act2InboxDecision.init(rawValue:))
    }

    private func storedDecision(for proposalID: UUID?) -> Act2InboxDecision? {
        guard let proposalID,
              let proposal = planStore.proposals.first(where: { $0.id == proposalID }) else { return nil }
        switch proposal.status {
        case .proposed:
            return nil
        case .accepted, .completed:
            return .accept
        case .declined, .skipped:
            return .decline
        case .modifiedByUser, .paused, .rescheduled:
            return .change
        }
    }

    private func inboxWhen(_ date: Date) -> String {
        let calendar = Calendar.autoupdatingCurrent
        if calendar.isDateInToday(date) {
            return String(localized: "Today · \(AppClock.hourMinute(date))")
        }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return Self.inboxDateFormatter.string(from: date)
    }

    // MARK: - Charge

    // MARK: - Heart

    /// The Heart sheet (5 Nov 2026): the floating sheet the Stress sheet uses, over the page it was
    /// opened from, instead of a pushed page.
    private var heartScreen: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                NoopLiveBPMReader(off: pastDay) { bpm in
                    if theme == .neon {
                        NoopNeonPulseHero(anchor: heartPulseAnchor, bpm: heartHeroBPM(day, live: bpm), caption: heartHeroCaption(day, live: bpm))
                    } else {
                        Act2LiveHeartHero(anchor: heartPulseAnchor, bpm: heartHeroBPM(day, live: bpm),
                                          caption: heartHeroCaption(day, live: bpm))
                            .noopInGlow { NoopGlowHeartHero(bpm: heartHeroBPM(day, live: bpm), caption: heartHeroCaption(day, live: bpm).noopLocalized, live: bpm != nil) }
                    }
                }
                .noopThemeCards(theme, .heart, neon: .heart).environment(\.noopOutlineFigures, true)

                NoopHeartDayChart(dayPoints: day.dayHRPoints, start: day.dayStart, end: dayClose,
                                  resting: todayResting?.value, past: pastDay)
                    .noopThemeCards(theme, .heart, neon: .heart).environment(\.noopOutlineFigures, true)

                if let zones = liveHeartZones {
                    VStack(alignment: .leading, spacing: 13) {
                        NoopSectionLabel("Where the day was spent")
                        Act2WeightedZoneBar(zones: zones)
                        VStack(spacing: 9) {
                            ForEach(zones, id: \.name) { zone in
                                HStack(spacing: 11) {
                                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(zone.color).frame(width: 10, height: 10)
                                    Text(zone.name.noopLocalized)
                                        .noopCardFont(.sans(NoopType.footnote))
                                        .foregroundStyle(NoopHTMLColor.inkSoft)
                                    Spacer()
                                    Text(zone.range.noopLocalized)
                                        .noopCardFont(.sans(NoopType.caption))
                                        .foregroundStyle(.noopCardFaint)
                                    Text(zone.time.noopLocalized)
                                        .noopCardFont(.sans(NoopType.caption)).lineLimit(1).minimumScaleFactor(0.75)
                                        .frame(width: 62, alignment: .trailing)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, NoopSpace.cardPadding)
                    .padding(.top, 16)
                    .padding(.bottom, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .modifier(NoopStackSurface(radius: NoopRadius.panel))
                    .noopThemeCards(theme, .heart, neon: .workout).environment(\.noopOutlineFigures, true)
                }

                // The zones themselves, moved here from You (9 Nov 2026): where you set and read your five bands.
                // On top of the heart sheet, not pushed behind it.
                Button { zonesOpen = true } label: {
                    if theme == .neon {
                        NoopNeonRow(title: String(localized: "Your zones"), topic: .workout, word: "five bands for your effort".noopLocalized.noopCapitalizedFirst)
                    } else {
                        HStack(spacing: 12) {
                            Image(systemName: "chart.bar.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.blush)
                                .frame(width: 36, height: 36)
                                .background(NoopHTMLColor.blush.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Your zones")
                                    .font(NoopHTMLFont.sans(NoopType.body, weight: .medium))
                                    .foregroundStyle(NoopHTMLColor.ink)
                                Text("five bands for your effort")
                                    .font(NoopHTMLFont.sans(NoopType.footnote))
                                    .foregroundStyle(NoopHTMLColor.copy)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.faint)
                        }
                        .padding(.horizontal, NoopSpace.cardPadding)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .modifier(NoopStackSurface(radius: NoopRadius.panel))
                    }
                }
                .buttonStyle(NoopHTMLPressStyle())
                .noopThemeCards(theme, .move, neon: .workout).environment(\.noopOutlineFigures, true)

                Act2SpotReadingCard(lastNight: heartLastNightHRV, fitbitOnly: fitbitOnly)
                    .noopThemeCards(theme, .night, neon: .hrv).environment(\.noopOutlineFigures, true)

                if !heartLiveRows.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(heartLiveRows.enumerated()), id: \.offset) { index, row in
                        metricRow(row.title, note: row.note, value: row.value, warm: row.warm)
                        if index < heartLiveRows.count - 1 { Divider().overlay(NoopHTMLColor.border) }
                    }
                }
                .padding(.horizontal, NoopSpace.cardPadding)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity)
                .modifier(NoopStackSurface(radius: NoopRadius.panel))
                .noopThemeCards(theme, .heart, neon: .heart).environment(\.noopOutlineFigures, true)
                }

                NoopEcgReadingsSection()
                    .noopThemeCards(theme, .heart, neon: .hrv).environment(\.noopOutlineFigures, true)

                Text("Wrist optical readings lag a sharp change by a few seconds and lose accuracy in cold hands. Beat-to-beat is the honest one — it is what everything else here is built from.")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.faint)
                    .lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 2)
            }
            .padding(.horizontal, 18)
            .padding(.top, NoopSpace.xs)
            .padding(.bottom, 30)
        }
        .noopSheetHeader(inset: 18) {
            NoopSheetHeader(title: "Heart", subtitle: (pastDay ? day.dayStart ?? Date() : Date())
                                .formatted(.dateTime.weekday(.wide).day().month(.wide))) {
                navigation.heartSheetPresented = false
            }
        }
        .background(NoopCanvasFill())
        .onAppear { heartPulseAnchor = Date() }
        .sheet(isPresented: $zonesOpen) {
            NoopZonesScreen(navigation: navigation, zones: model.personalZones) { zonesOpen = false }
                .noopSheet()
        }
    }

    /// Last night's variability for the spot card, "56 ms"; "—" when none was recorded.
    private var heartLastNightHRV: String {
        return day.vitals.first { $0.key == "hrv" }.map { String(localized: "\($0.format($0.value)) ms") } ?? "\u{2014}"
    }

    /// Today's five-minute means sorted into the wearer's own five zones: the
    /// app's zones by number, never the design's example bands. Nil until the zones are the wearer's
    /// own or there is heart rate to sort. Time under zone 1 leads the list as Resting, so a quiet day
    /// still shows where its hours went instead of five empty rows.
    private var liveHeartZones: [Act2HeartZone]? {
        guard NoopZoneSource.current(profile).trusted, !day.dayHRPoints.isEmpty else { return nil }
        let set = profile.hrZoneSet
        let colors = Self.heartZoneColors
        var minutes = Array(repeating: 0, count: 5)
        var resting = 0
        for point in day.dayHRPoints {
            let zone = set.zoneNumber(forBPM: point.bpm)
            if (1...5).contains(zone) { minutes[zone - 1] += 5 } else if zone < 1 { resting += 5 }
        }
        let restingRow = set.zones.first.map { z in
            Act2HeartZone(name: String(localized: "Resting"), range: String(localized: "under \(Int(z.lower.rounded()))"),
                          time: resting == 0 ? "\u{2014}" : NoopRestRecord.duration(Double(resting)),
                          weight: resting, color: Color.white.opacity(0.16))
        }
        return (restingRow.map { [$0] } ?? []) + set.zones.prefix(5).enumerated().map { index, z in
            let lo = Int(z.lower.rounded()), hi = Int(z.upper.rounded())
            let m = minutes[index]
            return Act2HeartZone(name: NoopZoneSource.name(index + 1),
                                 range: index == 4 ? "\(lo)+" : "\(lo)\u{2013}\(hi)",
                                 time: m == 0 ? "\u{2014}" : NoopRestRecord.duration(Double(m)),
                                 weight: m, color: colors[min(index, colors.count - 1)])
        }
    }

    private func heartHeroBPM(_ day: NoopDayRecord, live: Int?) -> Int? {
        if let live { return live }
        #if DEBUG
        // `--noop-sample-heart` also gives the hero a pulse, so its glow can be checked without a strap.
        if day.dayHRPoints.isEmpty, CommandLine.arguments.contains("--noop-sample-heart") { return 72 }
        #endif
        return day.dayHRPoints.last.map { Int($0.bpm.rounded()) }
    }

    /// "bpm, live" while the strap streams; otherwise the newest five minutes, "bpm at 14:20".
    private func heartHeroCaption(_ day: NoopDayRecord, live: Int?) -> String {
        if live != nil {
            return FitbitLiveLink.shared.streaming ? String(localized: "bpm, live from your Fitbit") : String(localized: "bpm, live")
        }
        guard let last = day.dayHRPoints.last else { return "bpm" }
        let time = Date(timeIntervalSince1970: TimeInterval(last.ts + 150))
        return "bpm at \(AppClock.hourMinuteFormatter().string(from: time))"
    }

    /// Production rows: resting and variability from Vitals, the highest sample from today. The
    /// recovery row needs a named effort to measure from and is left out.
    private var heartLiveRows: [(title: String, note: String, value: String, warm: Bool)] {
        var rows: [(title: String, note: String, value: String, warm: Bool)] = []
        if let rhr = todayResting {
            var note = ""
            if let base = rhr.baseline {
                let diff = Int((rhr.value - base).rounded())
                let n = abs(diff)
                // English spells a small count out; other languages take the digit and their plural forms.
                let word = n.noopSpelled(Self.numberWords)
                note = diff == 0 ? "at your baseline"
                    : word != "\(n)" ? "\(word) beat\(n == 1 ? "" : "s") \(diff < 0 ? "under" : "over") your baseline"
                    : (diff < 0 ? String(localized: "\(n) beats under your baseline") : String(localized: "\(n) beats over your baseline"))
            }
            rows.append(("Resting heart rate", note, rhr.format(rhr.value), false))
        }
        if let hrv = day.vitals.first(where: { $0.key == "hrv" }) {
            rows.append(("HRV", "", String(localized: "\(hrv.format(hrv.value)) ms"), false))
        }
        if let peak = day.dayHRPoints.max(by: { $0.maxBpm < $1.maxBpm }) {
            let time = AppClock.hourMinuteFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(peak.ts)))
            rows.append(("Highest today", String(localized: "at \(time)"), String(localized: "\(Int(peak.maxBpm.rounded()))"), true))
        }
        return rows
    }

    private func metricRow(_ title: String, note: String, value: String, warm: Bool = false) -> some View {
        // The vitals that have a history open the shared metric sheet (NoopMetricSheet).
        let metricID: String? = ["Resting heart rate": "rhr", "HRV": "hrv"][title]
        return Button {
            if let metricID { navigation.metricSheet = NoopMetricSheetRequest(metricID: metricID) }
        } label: {
            HStack(spacing: NoopSpace.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.noopLocalized).noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.ink)
                    if !note.isEmpty {
                        Text(note.noopLocalized).noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint)
                    }
                }
                Spacer()
                Text(value.noopLocalized)
                    .noopCardFont(.outfit(NoopType.title3))
                    .foregroundStyle(theme == .neon ? .white : warm ? Color(hex: 0xF2B45C) : theme.outlines ? theme.recipe?.figure(.heart) ?? NoopGlowTopic.heart.bright : NoopHTMLColor.blue)
                if metricID != nil { NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim) }
            }
            .frame(minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .disabled(metricID == nil)
    }

    // MARK: - Vitals

    private var vitalsScreen: some View {
        // A split window (the iPhone Duo open): the cards cut once, where the two sides come out most even. One
        // spacing for the spread, the cards' 9 pt; the 14 pt gaps around them are made up with padding.
        NoopScreen(topInset: 58, columns: true) {
            NoopSpreadStack(spacing: 9) {
                Act2BackBar(label: "Vitals", action: { back(to: .today) })
                    .padding(.bottom, 16 - 9)

                if theme.recipe?.header == .sentence, let vitalsSay { NoopKitPageSay(say: vitalsSay) } else {
                HStack(spacing: 11) {
                    ZStack {
                        Circle()
                            .fill(vitalsDotColor.opacity(0.16))
                            .frame(width: 17, height: 17)
                        Circle()
                            .fill(vitalsDotColor)
                            .frame(width: 9, height: 9)
                    }
                    .frame(width: 9, height: 9)
                    Text(vitalsSummaryText.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.footnote))
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                    Spacer()
                }
                .opacity(vitalsSummaryText.isEmpty ? 0 : 1)
                .frame(height: vitalsSummaryText.isEmpty ? 0 : nil)
                .padding(.bottom, 14 - 9)
                }

                ForEach(vitalCards, id: \.name) { vital in
                    Act2VitalCard(vital: vital)
                        .noopThemeCards(theme, .of(vital: vital.key), neon: .of(vital: vital.key)).environment(\.noopOutlineFigures, true)
                }
                // With nothing measured the page used to hold only the legend for shading it
                // did not draw.
                if vitalCards.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No vitals recorded yet")
                            .noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.ink)
                        Text(fitbitOnly
                             ? "Each signal appears here after a night with your Fitbit on, set against your own normal range."
                             : "Each signal appears here after a night with the strap on, set against your own normal range.")
                            .noopCardFont(.sans(NoopType.caption))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                        if !strapPaired && battery == nil && !fitbitOnly {
                            NoopActionButton(title: "Pair a strap", size: .small, fullWidth: false) {
                                NoopHaptics.play(.tick)
                                navigation.push(.pair)
                            }
                            .padding(.top, 8)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                    .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).stroke(NoopHTMLColor.border, lineWidth: 0.5))
                    .noopThemeCards(theme, .neutral, neon: .vitals).environment(\.noopOutlineFigures, true)
                    // The empty list of cards above it kept its two 14 pt gaps.
                    .padding(.top, 14)
                }

                if fitnessAgeFigure != nil {
                    HStack(spacing: 14) {
                        Text(fitnessAgeFigure ?? "")
                            .noopCardFont(.outfit(NoopType.title2, weight: .light))
                            .tracking(-0.9)
                            .foregroundStyle(theme == .neon ? .white : theme.outlines ? theme.recipe?.figure(.neutral) ?? NoopGlowTopic.neutral.bright : NoopHTMLColor.blue)
                            .monospacedDigit()
                            .noopGlowFigure(fitnessAgeFigure ?? "", pitch: 4.2)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Fitness age").noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                            Text(fitnessAgeLine ?? "")
                                .noopCardFont(.sans(NoopType.caption))
                                .foregroundStyle(NoopHTMLColor.copy)
                                .lineSpacing(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                    .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).stroke(NoopHTMLColor.border, lineWidth: 0.5))
                    .noopThemeCards(theme, .move, neon: .workout).environment(\.noopOutlineFigures, true)
                    .padding(.top, 14 - 9)
                }

                if !vitalCards.isEmpty {
                Text(theme.recipe?.vitals == .nights
                     ? "Each dot is one night, the shaded stretch is your own normal zone and the line is the average of ten nights. If the last dot sits in the shade, there is nothing to read."
                     : theme.recipe?.dotted == true
                     ? "The bright stretch is your own normal zone, the line inside it is your baseline. If the dot sits in the bright stretch, there is nothing to read."
                     : theme.recipe?.sand != nil
                     ? "The sand between the two thin lines is your own normal zone, and it lies thickest at your normal. While the pointer stands on it, there is nothing to read."
                     : theme.recipe?.bars.inline == true
                     ? "Each bar runs from your own low to your own high, and the ring on it is your night. While it stands between the two, there is nothing to read."
                     : "The shaded stretch is your own normal zone, the pale line inside it is your baseline. If the dot sits in the shade, there is nothing to read.")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(theme.recipe?.dotted == true ? NoopHTMLColor.copy : NoopHTMLColor.faint)
                    .lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 2)
                    .padding(.top, 14 - 9)
                }
            }
            .noopGlowPage(theme, .heart)
        }
    }

    private var vitalCards: [Act2Vital] {
        return day.vitals.map { v in
            let base = v.baseline
            return Act2Vital(key: v.key, name: v.name, value: v.format(v.value), unit: v.unit, window: v.window,
                             delta: v.delta ?? "", plain: "",
                             lowLabel: v.format(v.low),
                             baselineLabel: base.map { String(localized: "your normal \(v.format($0))") } ?? "",
                             highLabel: v.format(v.high),
                             bandStart: v.fraction(v.low), bandWidth: v.fraction(v.high) - v.fraction(v.low),
                             baseline: base.map { v.fraction($0) } ?? -1,
                             position: v.fraction(v.value), outside: v.outside, deltaIsGood: v.deltaIsGood,
                             reading: v, day: Repository.localDayKey(shownDate))
        }
    }

    private var vitalsSay: NoopSay? {
        let banded = day.vitals.filter { $0.baseline != nil || $0.key == "spo2" }, out = banded.first(where: \.outside)
        return NoopPageSentence.vitals(inside: banded.filter { !$0.outside }.count, of: banded.count,
                                       out: out.map { v in (vitalCards.first { $0.key == v.key }?.name.noopLocalized ?? v.key, v.format(v.value) + (v.unit.isEmpty ? "" : " " + v.unit.noopLocalized), v.value > v.high) })
    }

    private var vitalsSummaryText: String {
        return NoopVital.summary(day.vitals) ?? ""
    }

    private var vitalsDotColor: Color {
        let out = day.vitals.contains(where: \.outside)
        return out ? Color(hex: 0xF2B45C) : NoopHTMLColor.blue
    }

    /// "31", from the stored weekly Fitness Age; nil hides the card.
    private var fitnessAgeFigure: String? {
        return day.fitnessAge.map { String(Int($0.value.rounded())) }
    }

    /// The HTML's line with its one slot, the years between Fitness Age and the confirmed calendar age.
    private var fitnessAgeLine: String? {
        let tail = String(localized: "An estimate from resting heart rate and recovery \u{2014} treat it as a direction, not a fact.")
        guard let fa = day.fitnessAge else { return nil }
        let years = fa.chrono - Int(fa.value.rounded())
        if years == 0 { return String(localized: "The same as your own.") + " " + tail }
        let n = abs(years)
        let word = n.noopSpelled(Self.numberWords)
        let lead = word.noopCapitalizedFirst
        let line = years > 0
            ? (n == 1 ? String(localized: "\(lead) year under your own.") : String(localized: "\(lead) years under your own."))
            : (n == 1 ? String(localized: "\(lead) year over your own.") : String(localized: "\(lead) years over your own."))
        return line + " " + tail
    }

    private static let numberWords = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight",
                                      "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen",
                                      "sixteen", "seventeen", "eighteen", "nineteen", "twenty"]

    // MARK: - Shared context

    

    private var isNightWorker: Bool { NoopScheduleInference.isNightWorker(kind: scheduleKind) }

    private func back(to fallback: NoopRoute) {
        navigation.canGoBack ? navigation.back() : navigation.reset(to: fallback)
    }
}

private extension NoopAct2Screens {
    static let inboxDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = AppClock.activeLocale
        formatter.timeZone = .autoupdatingCurrent
        formatter.setLocalizedDateFormatFromTemplate("d MMM")
        return formatter
    }()



    /// Zones 1–5, in order.
    static let heartZoneColors = [Color(hex: 0x3E6C86), Color(hex: 0x4FB8E8), NoopHTMLColor.blue,
                                  Color(hex: 0xF2B45C), NoopHTMLColor.amber]

}


// MARK: - Today's stack

/// The detected activity a tap on its Today card opens in the confirm sheet.
struct NoopQuickFixTarget: Identifiable {
    let row: WorkoutRow
    var id: Int { row.startTs }
}

/// What Today does after a data refresh. Its own modifier, so only it reads the refresh count and the days: read in
/// the page's body, each sync ran the whole page once for the count and once more for the new day.
private struct TodayRefreshWatch: ViewModifier {
    let skyOn: Bool
    let nudges: @MainActor () async -> Void
    let sky: @MainActor () -> Void
    let morning: @MainActor () -> Void
    @Environment(Repository.self) private var repo
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .noopFrontTask(id: repo.refreshSeq) { await nudges() }
            // No weather requests in the background; coming back sets the key again and reads the sky.
            .task(id: scenePhase == .background ? nil : [repo.refreshSeq, skyOn ? 1 : 0]) {
                guard scenePhase != .background else { return }
                _ = await DaySky.refresh()
                sky()
            }
            .onChange(of: skyOn) { _, _ in sky() }
            // The morning's score often lands while Today is open, after the sync.
            .onChange(of: repo.days.last?.recovery) { _, _ in morning() }
    }
}

/// The day's playful line, when it has one. Its own view, so only it reads the days for the week.
private struct TodayShareMoment: View {
    let day: NoopDayRecord
    let skyOn: Bool
    @Environment(Repository.self) private var repo

    var body: some View {
        let week = AuraShareWeek.from(repo.days)
        if AuraShareMoment.current(day.rings, weekReady: week.isReady) != nil {
            AuraShareMomentBanner(rings: day.rings, record: day, week: week)
                .environment(\.noopSkyBehind, skyOn)
        }
    }
}

/// Reads the time-of-day cards again after a sync, on coming back to Aura (a window may have opened or ended
/// meanwhile), when a supplement is ticked off elsewhere (the tile, the sheet, the widget), when a drink, an answer
/// a weight or a session is logged, when a card is switched off, when the alarm or tonight's bedtime changes, or when a window
/// opens or closes while Aura stays open. Its own view, so only it reads the store, the refresh count and the scene.
private struct NoopTimeCardsWatch: View {
    let navigation: NoopNavigation
    /// Told whether a session is running now.
    let changed: (Bool) async -> Void
    /// Tonight's bedtime figures, nil until the day is read: a new need moves the countdown to lights out.
    let lightsOut: NoopLightsOut?
    /// When a card next opens or closes: then the cards are read again and re-ranked. One wait, no loop.
    let nextEdge: () -> Date?
    @Environment(Repository.self) private var repo
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(LiftSessionController.self) private var lift
    @State private var edges = 0

    private var running: Bool { lift.isActive || navigation.sessionRunning || model.workoutStart != nil }

    private var key: String {
        let seen = [NoopStacksStore.shared.items.count, NoopStacksStore.shared.takenCount, NoopMedicinesStore.shared.items.count,
                    NoopMedicinesStore.shared.taken.count, repo.refreshSeq, repo.hydrationSeq, navigation.journalRevision,
                    navigation.workoutRevision, navigation.journalAnsweredToday, NoopFitnessSettings.live?.plans.count ?? 0, edges]
        return "\(seen)|\(running)|\(scenePhase == .active)|\(NoopTimedCards.shared.off.sorted())|\(String(describing: lightsOut))|\(model.nextWakeAlarm?.timeIntervalSince1970 ?? 0)|\(NoopMedicinesStore.shared.nextEdge()?.timeIntervalSince1970 ?? 0)"
    }

    var body: some View {
        Color.clear.task(id: key) {
            guard scenePhase == .active else { return }
            await changed(running)
            let now = Date()
            guard let edge = nextEdge(), edge > now else { return }
            try? await Task.sleep(for: .seconds(edge.timeIntervalSinceNow + 1))
            guard !Task.isCancelled else { return }
            edges += 1
        }
        // Weighed in from anywhere: that card is done.
        .onReceive(NotificationCenter.default.publisher(for: .noopWeightRecorded)) { _ in edges += 1 }
    }
}

/// One card in Today's stack, its view erased so cards of every kind can wait in one list.
struct NoopStackCard: Identifiable {
    let id: String
    let view: AnyView
    /// A card answered inside itself (the weigh-in's field): a tap opens it in place, so it is not put away;
    /// it leaves when answered.
    var answersInPlace = false
    /// Told when the card is opened or put away, for a card that stays away longer than the stack's own day.
    var onLeave: (() -> Void)? = nil
    /// Told only when the card is swiped away, not when it is opened: a time-of-day card counts it (`NoopHabitClock`).
    var onPutAway: (() -> Void)? = nil
    /// Told when that swipe is undone.
    var onUndo: (() -> Void)? = nil
    /// A time-of-day card's open window ends here: it ranks above the rest (`NoopTodayStack.rank`).
    var closes: Date? = nil
    init(id: String, answersInPlace: Bool = false, closes: Date? = nil, onLeave: (() -> Void)? = nil,
         onPutAway: (() -> Void)? = nil, onUndo: (() -> Void)? = nil, _ view: some View) {
        self.id = id
        self.answersInPlace = answersInPlace
        self.closes = closes
        self.onLeave = onLeave
        self.onPutAway = onPutAway
        self.onUndo = onUndo
        self.view = AnyView(view)
    }
}

/// The arrow beside Today's date; a spinner in its place while the day picked in the calendar is being read.
private struct TodayDateChevron: View {
    let navigation: NoopNavigation

    var body: some View {
        let reading = navigation.todayDayAsked != navigation.todayDayOffset
        Image(systemName: "chevron.down").font(.system(size: 13, weight: .bold))
            .foregroundStyle(NoopHTMLColor.faint)
            .opacity(reading ? 0 : 1)
            .overlay {
                if reading { ProgressView().controlSize(.mini).tint(NoopHTMLColor.faint) }
            }
    }
}

/// Today's sky behind the page, as deep as the card stack reaches. Its own view, so a new depth redraws the sky
/// and not the page.
private struct TodaySkyBackdrop: View {
    let now: DaySky.Now
    let light: DaySky.Light
    let land: DaySky.Land
    let depth: NoopSkyDepth
    let navigation: NoopNavigation
    let shownRoute: NoopRoute?
    @Environment(\.noopWindow) private var window

    /// The sky's depth on a split window: fixed, so the horizon, the haze and the fade into the page hold still
    /// while either side scrolls. Following the card stack there, the horizon moved and the bottom of the sky
    /// turned light as the cards scrolled. The open Duo's window is 669 pt
    /// tall: the horizon sits near its foot and the sky fills it.
    private static let splitDepth: CGFloat = 480

    var body: some View {
        let shown = window.splits ? Self.splitDepth : depth.value
        NoopWeatherSky(now: now, light: light, land: land, painting: AuraRoomStore.shared.equipped, depth: shown,
                       pageTop: NoopAct2Screens.pageTop)
            // Still under the overview: its glass cards re-blur whatever moves behind them.
            .modifier(NoopUnderOverview(navigation: navigation, shownRoute: shownRoute, fades: false))
            .frame(height: NoopWeatherSky.height(depth: shown))
            // 20 pt past each side of the window, as it ran past a phone's page margins.
            .noopPageWideBackdrop(extra: 40)
            .offset(y: -NoopWeatherSky.above)
    }
}

/// How far Today scrolls before its top edge shows, by the sky's depth; `sky` is nil while no sky is drawn.
/// Read here, so a new depth reaches the edge without redrawing the page.
private struct TodaySkyTopEdge: ViewModifier {
    let sky: NoopSkyDepth?

    func body(content: Content) -> some View {
        content.environment(\.noopTopEdgeAfter, sky.map { max(200, $0.value * 1.1) } ?? 6)
    }
}

/// Today's page under its overview: faded, not touchable, its clocks rested. It reads the overview's flag
/// itself: read in the page's body, the flag ran that body again at every open and close, and the page
/// measured and laid out every section for it (10 Dec 2026: one frame of 270 ms on the 11 Pro Max).
private struct NoopUnderOverview: ViewModifier {
    let navigation: NoopNavigation
    let shownRoute: NoopRoute?
    /// Off for the sky, which stays in view behind the overview.
    var fades = true
    @Environment(\.noopPageHidden) private var pageHidden
    @Environment(\.noopWindow) private var window

    func body(content: Content) -> some View {
        let open = navigation.overviewPresented && (shownRoute ?? navigation.route) == .today
        // On a split window the overview unfolds over the side before the fold, where the stack lives, and the
        // cards after the fold stay in view and in use: only that side fades.
        if fades, let half = window.sheetWidth(.leading) {
            content
                .mask(alignment: .leading) {
                    HStack(spacing: 0) {
                        Rectangle().opacity(open ? 0 : 1).frame(width: half)
                        Rectangle()
                    }
                }
        } else {
            content
                .environment(\.noopPageHidden, pageHidden || open)
                .opacity(fades && open ? 0 : 1)
                .allowsHitTesting(!(fades && open))
        }
    }
}

/// Today's overview, in view while its flag is set. The flag is read here, not in the page (`NoopUnderOverview`).
private struct NoopOverviewLayer<Content: View>: View {
    let navigation: NoopNavigation
    let shownRoute: NoopRoute?
    /// Today's top card on screen: the overview's list rises out of it.
    let origin: NoopPushOriginBox
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noopWindow) private var window

    var body: some View {
        if navigation.overviewPresented && (shownRoute ?? navigation.route) == .today {
            content()
                // On a split window it takes the side before the fold, where the stack it opens from lives; the cards
                // after the fold stay in view. Elsewhere the whole page, as before.
                .frame(width: window.sheetWidth(.leading))
                .frame(maxWidth: .infinity, alignment: .leading)
                // The bar is hidden over the overview only. The page under it keeps the bar's space: a change
                // there rebuilt the hidden page and redrew it on every frame of the opening (10 Dec 2026).
                .environment(\.noopTabBarCover, 0)
                .environment(\.noopOverviewOrigin, origin)
                .transition(reduceMotion ? .opacity : AnyTransition(NoopOverviewUnfold()))
        }
    }
}

/// The overview's own transition moves nothing itself: it tells each piece where the opening or closing
/// stands, and each piece moves its own way (`NoopOverviewPiece`).
private struct NoopOverviewUnfold: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content.environment(\.noopOverviewPhase, phase)
    }
}

extension EnvironmentValues {
    /// Where the overview's opening or closing stands; `.identity` at rest and outside the overview.
    @Entry var noopOverviewPhase: TransitionPhase = .identity
    /// The frame on screen of the stack's top card on Today, or, with every card answered, of the plan line or the arrow.
    @Entry var noopOverviewOrigin: NoopPushOriginBox? = nil
    /// The overview is up and has the stack's top card: Today's own copy is out of sight.
    @Entry var noopStackHandedOver = false
}

/// Tells Today's stack that the overview has taken its top card. The flag is read here, not in the page.
private struct NoopStackHandover: ViewModifier {
    let navigation: NoopNavigation
    let shownRoute: NoopRoute?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.environment(\.noopStackHandedOver, !reduceMotion && navigation.overviewPresented
                            && (shownRoute ?? navigation.route) == .today)
    }
}

/// The overview's list rising out of Today's top card and sinking back onto it (10 Dec 2026): its
/// top starts and ends exactly on that card, wherever the page and the overview are scrolled.
private struct NoopOverviewRise: ViewModifier {
    @Environment(\.noopOverviewPhase) private var phase
    @Environment(\.noopOverviewOrigin) private var origin

    func body(content: Content) -> some View {
        // Read as the opening or the closing starts: where the card is then.
        let card = phase == .identity ? nil : origin.map(\.frame).flatMap { $0 == .zero ? nil : $0.minY }
        content.visualEffect { content, proxy in
            content.offset(y: card.map { min(900, max(-300, $0 - proxy.frame(in: .global).minY)) } ?? 0)
        }
    }
}

/// One piece of Today's overview as it unfolds and folds back. The stack's top card is carried as the same
/// card; the cards under it slide out from behind it; the title fades. With no card waiting, the first card put
/// away takes the place of the plan line or the arrow, and the others slide out from behind it.
struct NoopOverviewPiece: ViewModifier {
    /// `fades`: in and out with the motion. `rest`: in a moment later, once what it replaces is out of the way.
    enum Role { case carried, tucked, rest, fades }
    let role: Role
    @Environment(\.noopOverviewPhase) private var phase
    @Environment(\.noopOverviewOrigin) private var origin

    func body(content: Content) -> some View {
        let away = phase != .identity
        let carried = role == .carried
        // Behind the carried card, its top edge under that card's, as the stack's slivers sit.
        let tuck: CGFloat = role == .tucked ? 9 - (origin?.frame.height ?? 0) - NoopSpace.s : 0
        let fade = carried ? NoopMotion.overviewLanding : role == .fades ? NoopMotion.overview
            : away ? NoopMotion.overviewCardsOut : NoopMotion.overviewCardsIn
        content
            // The carried card is whole from the first frame; folding back, it gives way to Today's own copy on
            // the frame that one comes back (`NoopTodayStack.stack`). The other cards show once they are out
            // from behind it: the glass is clear, and their words would read through it.
            .animation(fade) { $0.opacity(carried ? (phase == .didDisappear ? 0 : 1) : away ? 0 : 1) }
            .offset(y: away ? tuck : 0)
            .zIndex(carried ? 1 : 0)
    }
}

/// The day's cards stacked like notifications: one on top, the edges of up to two more peeking under it.
/// When the top one is done the next slides up. A tap on the stack or the chevron opens the day's overview, grown out
/// of the stack, where a tap on a card opens it.
struct NoopTodayStack: View {
    let all: [NoopStackCard]
    /// Set when an update is kept: the arrow then stays with every card answered and none put away.
    var onAllUpdates: (() -> Void)? = nil
    /// The overview, opened by the chevron under the stack.
    var onOverview: (() -> Void)? = nil
    /// The running plan, a line once every card is answered: its summary and the page it opens.
    var plan: (text: String, open: () -> Void)? = nil
    /// On the overview: every card of the day in a list, the ones put away after the rest.
    var listed = false
    /// When each of today's cards first came, "yyyy-MM-dd|id=unix;…": the newest sits on top.
    @AppStorage("noop.today.cardArrivals") private var arrivalsRaw = ""
    /// The cards opened today, "yyyy-MM-dd|id,id": a card once opened leaves Today until tomorrow.
    @AppStorage("noop.today.openedCards") private var openedRaw = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noopOverviewOrigin) private var origin
    @Environment(\.noopStackHandedOver) private var handedOver
    @Environment(\.noopSkyBehind) private var skyBehind
    /// The card just swiped away, offered back for a few seconds.
    @State private var undoID: String?
    /// Its `onUndo`, kept: Today may stop listing the card before Undo is tapped.
    @State private var undoAction: (() -> Void)?
    @State private var undoTask: Task<Void, Never>?

    init(cards: [NoopStackCard], onAllUpdates: (() -> Void)? = nil, onOverview: (() -> Void)? = nil,
         plan: (text: String, open: () -> Void)? = nil, listed: Bool = false) {
        all = cards
        self.onAllUpdates = onAllUpdates
        self.onOverview = onOverview
        self.plan = plan
        self.listed = listed
    }

    /// Any day's: a card still waiting from yesterday keeps yesterday's time; the rest go at the day's first note.
    private var arrivals: [String: Double] {
        let parts = arrivalsRaw.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return [:] }
        var out: [String: Double] = [:]
        for pair in parts[1].split(separator: ";") {
            let kv = pair.split(separator: "=", maxSplits: 1)
            if kv.count == 2, let t = Double(kv[1]) { out[String(kv[0])] = t }
        }
        return out
    }

    /// Notes the time each new card came; cards that came together keep the order Today gave them.
    private func noteArrivals() {
        var known = arrivals
        let now = Date().timeIntervalSince1970.rounded()
        var changed = !arrivalsRaw.hasPrefix(today + "|")
        if changed {
            let ids = Set(all.map(\.id))
            known = known.filter { ids.contains($0.key) }
        }
        for card in all where known[card.id] == nil {
            known[card.id] = now
            changed = true
        }
        guard changed else { return }
        arrivalsRaw = today + "|" + known.map { "\($0.key)=\(Int($0.value))" }.sorted().joined(separator: ";")
    }

    /// What needs doing first: a time-of-day card whose window is open, the soonest to close first; then a card
    /// answered in place (an action for today); then the rest, newest first.
    private var ordered: [NoopStackCard] {
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let ids = Self.rank(all.map { Ranked(id: $0.id, closes: $0.closes, dueToday: $0.answersInPlace) },
                            arrivals: arrivals, now: Date())
        // Shown once ever, so it lies on top until it is opened or closed; under the others nobody saw it.
        return (ids.filter { $0 == "themes" } + ids.filter { $0 != "themes" }).compactMap { byID[$0] }
    }

    struct Ranked {
        let id: String
        let closes: Date?
        let dueToday: Bool
    }

    /// The order of the stack. A card not yet noted counts as just come; ties keep Today's order.
    static func rank(_ cards: [Ranked], arrivals: [String: Double], now: Date) -> [String] {
        func tier(_ c: Ranked) -> Int { c.closes.map { $0 > now } == true ? 0 : c.dueToday ? 1 : 2 }
        return cards.enumerated().sorted { a, b in
            let ta = tier(a.element), tb = tier(b.element)
            if ta != tb { return ta < tb }
            if ta == 0, let ca = a.element.closes, let cb = b.element.closes, ca != cb { return ca < cb }
            let na = arrivals[a.element.id] ?? .infinity, nb = arrivals[b.element.id] ?? .infinity
            return na != nb ? na > nb : a.offset < b.offset
        }.map(\.element.id)
    }

    private var today: String { Repository.localDayKey(Date()) }
    private var opened: Set<String> { Self.opened(openedRaw) }
    /// The cards put away today, also for Today's choice of which time-of-day cards to offer.
    static func opened(_ raw: String) -> Set<String> {
        let parts = raw.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[0] == Repository.localDayKey(Date()) else { return [] }
        return Set(parts[1].split(separator: ",").map(String.init))
    }
    private func setOpened(_ ids: Set<String>) {
        openedRaw = today + "|" + ids.sorted().joined(separator: ",")
    }
    private var cards: [NoopStackCard] { ordered.filter { !opened.contains($0.id) } }
    /// Still offered today but put away: what the overview lists under "Put away".
    private var putAway: [NoopStackCard] { ordered.filter { opened.contains($0.id) } }

    /// A card answered or opened, folded or in the overview, is put away.
    private func tracked(_ card: NoopStackCard) -> some View {
        timed(card).environment(\.noopStackOpened, { putAwayOpened(card) })
    }

    /// The card with the time it first came, for its foot.
    private func timed(_ card: NoopStackCard) -> some View {
        card.view.environment(\.noopStackTime, arrivals[card.id].map { NoopStackTime.text(Date(timeIntervalSince1970: $0)) })
    }

    private func putAwayOpened(_ card: NoopStackCard) {
        guard !card.answersInPlace else { return }
        card.onLeave?()
        // After the tap's own action, so a card that opens a page is gone when you come back. The set is read
        // then, not at the tap, so two cards tapped within 0.6 s both stay gone.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            let ids = opened.union([card.id])
            withAnimation(NoopMotion.reveal) { setOpened(ids) }
        }
    }

    private var waiting: Int { min(2, cards.count - 1) }

    @State private var dragX: CGFloat = 0
    /// Past the point where letting go puts the card away; a tick marks the crossing.
    @State private var pastThreshold = false
    private static let threshold: CGFloat = 130
    /// Whether this touch is a sideways swipe, decided once as it starts: a scroll that wobbles sideways on
    /// its way never moves the card.
    @GestureState private var sideways: Bool?

    /// A sideways swipe past a third of the way puts the card away, with a few seconds to bring it back; a
    /// shorter one springs back. Vertical drags are left to the page's scroll.
    private func swipe(_ card: NoopStackCard) -> some Gesture {
        DragGesture(minimumDistance: 18)
            .updating($sideways) { value, sideways, _ in
                if sideways == nil { sideways = abs(value.translation.width) > abs(value.translation.height) * 1.4 }
            }
            .onChanged { value in
                guard sideways == true else { return }
                dragX = value.translation.width
                let past = abs(dragX) > Self.threshold
                if past != pastThreshold {
                    pastThreshold = past
                    if past { NoopHaptics.play(.tick) }
                }
            }
            .onEnded { value in
                guard dragX != 0 else { return }
                pastThreshold = false
                if abs(value.predictedEndTranslation.width) > Self.threshold {
                    putAwayCard(card, toward: value.translation.width > 0 ? 500 : -500)
                } else {
                    noopWithAnimation(NoopMotion.snap) { dragX = 0 }
                }
            }
    }

    /// The card flies off toward `away` and is put away until tomorrow, with Undo offered: a swipe's end,
    /// and VoiceOver's "Put away" action.
    private func putAwayCard(_ card: NoopStackCard, toward away: CGFloat) {
        card.onLeave?()
        card.onPutAway?()
        NoopHaptics.play(.remove)
        noopWithAnimation(.easeOut(duration: 0.22)) { dragX = away }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            let ids = opened.union([card.id])
            withAnimation(NoopMotion.reveal) { setOpened(ids) }
            dragX = 0
            offerUndo(card)
            // The last one cleared: a soft close to the morning's questions.
            if cards.isEmpty { NoopHaptics.play(.land) }
        }
    }

    private func offerUndo(_ card: NoopStackCard) {
        undoTask?.cancel()
        undoAction = card.onUndo
        withAnimation(NoopMotion.reveal) { undoID = card.id }
        undoTask = Task {
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(NoopMotion.reveal) { undoID = nil }
        }
    }

    private func undo() {
        guard let id = undoID else { return }
        NoopHaptics.play(.tick)
        undoTask?.cancel()
        undoAction?()
        withAnimation(NoopMotion.reveal) {
            setOpened(opened.subtracting([id]))
            undoID = nil
        }
    }

    var body: some View {
        let _ = NoopAutoScroll.logsBodies ? Self._printChanges() : ()
        if listed { list } else { stack }
    }

    /// The overview's cards: what still waits, then what was put away today.
    private var list: some View {
        VStack(alignment: .leading, spacing: NoopStackLook.margin) {
            let top = cards.first?.id
            ForEach(cards) { card in
                tracked(card).modifier(NoopOverviewPiece(role: card.id == top ? .carried : .tucked))
            }
            if !putAway.isEmpty {
                NoopSectionLabel("Put away")
                    .padding(.horizontal, 2)
                    .padding(.top, cards.isEmpty ? 0 : 6)
                    .modifier(NoopOverviewPiece(role: cards.isEmpty ? .rest : .tucked))
                let first = cards.isEmpty ? putAway.first?.id : nil
                ForEach(putAway) { card in
                    timed(card).modifier(NoopOverviewPiece(role: card.id == first ? .rest : .tucked))
                        .zIndex(card.id == first ? 1 : 0)
                }
            }
        }
        .padding(.horizontal, NoopStackLook.widen)
        .environment(\.noopInStack, true)
        .animation(NoopMotion.reveal, value: cards.map(\.id))
        .onAppear(perform: noteArrivals)
    }

    private var stack: some View {
        VStack(spacing: 6) {
            if let top = cards.first {
                // Folded, a tap opens the overview and puts nothing away; the card's one quick answer still works.
                tracked(top)
                    .environment(\.noopStackTap, { openOverview() })
                    .accessibilityAction(named: "Show the overview") { openOverview() }
                    .noopCardWeather()
                    .id(top.id)
                    .noopGuideTarget(.cards)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { origin?.frame = $0 }
                    // The overview carries this card up and brings it back (`NoopOverviewPiece`): out of sight
                    // the moment it opens, back on the frame the overview's copy lands.
                    .animation(handedOver ? nil : NoopMotion.overviewLanding) { $0.opacity(handedOver ? 0 : 1) }
                    // Swiped aside, the top card is put away until tomorrow, as a tap that opens it is.
                    .offset(x: dragX)
                    .rotationEffect(.degrees(reduceMotion ? 0 : Double(dragX) / 45), anchor: .bottom)
                    .opacity(1 - min(0.5, abs(Double(dragX)) / 400))
                    .simultaneousGesture(swipe(top))
                    .accessibilityAction(named: "Put away") { putAwayCard(top, toward: -500) }
                    // The edges under it fade with the page, and come back with the card.
                    .background(alignment: .bottom) {
                        slivers.animation(handedOver ? NoopMotion.overview : NoopMotion.overviewLanding) { $0.opacity(handedOver ? 0 : 1) }
                    }
                    .padding(.bottom, CGFloat(waiting) * 9)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 14)),
                                                                      removal: .opacity.combined(with: .scale(scale: 0.96))))
            }
            // One card with more behind it in the overview still gets a way in.
            // With every card answered or put away only the arrow stays, to today's put-away cards and updates,
            // and nothing at all when there is nothing to open (no "all set" card).
            let more = !putAway.isEmpty || onAllUpdates != nil
            let rises = cards.isEmpty && plan == nil
            if cards.isEmpty && plan != nil { planCard }
            if cards.count > 1 || more {
                arrowRow
                    .noopGuideTarget(.cards, on: cards.isEmpty)
                    // The overview rises from the arrow when no card or plan line sits above it.
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                        if rises { origin?.frame = frame }
                    }
            }
        }
        // Undo lies over the stack's lower edge and takes no layout of its own.
        .overlay(alignment: .bottom) {
            if undoID != nil { undoPill.transition(.opacity.combined(with: .scale(scale: 0.94))) }
        }
        .padding(.top, 12)
        .padding(.horizontal, NoopStackLook.widen)
        .environment(\.noopInStack, true)
        .animation(NoopMotion.reveal, value: cards.map(\.id))
        .onAppear(perform: noteArrivals)
        .onChange(of: all.map(\.id)) { _, _ in noteArrivals() }
    }

    /// The card just put away, offered back.
    private var undoPill: some View {
        Button(action: undo) {
            HStack(spacing: 6) {
                Text("Put away").foregroundStyle(NoopHTMLColor.inkSoft)
                Text("Undo").foregroundStyle(NoopHTMLColor.ink)
            }
            .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
            .padding(.horizontal, 14)
            .frame(height: 28)
            .noopPopupGlass(Capsule())
            // A 44 pt tap area reaching up from the capsule, never down over the tiles, and no wider than the pill.
            .padding(.top, NoopSpace.m)
            .padding(.horizontal, NoopSpace.s)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel("Undo put away")
    }

    /// Every card answered or put away: the running plan keeps its line, as its own card.
    private var planCard: some View {
        planLine
            .modifier(NoopStackSurface())
            .noopCardWeather()
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { origin?.frame = $0 }
            // Out of the way before the overview's first card shows in its place, and back after it has gone.
            .animation(handedOver ? NoopMotion.overviewCardsOut : NoopMotion.overviewCardsIn) { $0.opacity(handedOver ? 0 : 1) }
            .transition(.opacity)
    }

    /// The running plan once every card is answered: where it stands, a tap from the page.
    @ViewBuilder private var planLine: some View {
        if let plan {
            Button {
                NoopHaptics.play(.tick)
                plan.open()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "leaf.fill").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.green)
                    Text(plan.text).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.inkSoft).monospacedDigit().lineLimit(1)
                    Spacer(minLength: 8)
                    NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
        }
    }

    /// The cards waiting underneath, as edges below the top card: narrower and dimmer the deeper they sit.
    private var slivers: some View {
        ZStack(alignment: .bottom) {
            ForEach((0..<waiting).reversed(), id: \.self) { depth in
                let level = CGFloat(depth + 1)
                Color.clear
                    .modifier(NoopStackSurface())
                    .opacity(1 - 0.3 * (level - 1))
                    .scaleEffect(x: 1 - 0.05 * level, y: 1, anchor: .bottom)
                    .offset(y: 9 * level)
            }
        }
        .accessibilityHidden(true)
    }

    /// The arrow's row. While Undo is offered it stays, empty, so the tiles never move.
    @ViewBuilder private var arrowRow: some View {
        if undoID == nil { chevron } else { Color.clear.frame(height: NoopSpace.xxs + NoopSpace.s) }
    }

    private func openOverview() {
        NoopHaptics.play(.tick)
        onOverview?()
    }

    private var chevron: some View {
        Button(action: openOverview) {
            // The arrow alone, no pill and no count; VoiceOver still says how many wait.
            Image(systemName: "chevron.down")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(skyBehind ? NoopHTMLColor.inkSoft : NoopHTMLColor.faint)
                .frame(maxWidth: .infinity)
                .frame(height: NoopSpace.s)
                // A 44 pt tap area that reaches up over the slivers, not down over the tiles; the row itself
                // lays out only the arrow, close under the stack.
                .padding(.top, NoopSpace.l)
                .padding(.bottom, NoopSpace.s)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, NoopSpace.xxs - NoopSpace.l)
        .padding(.bottom, -NoopSpace.s)
        .accessibilityLabel(cards.count > 1 ? "Show all \(cards.count) cards" : "Show the overview")
        .accessibilityValue(cards.count > 1 ? String(localized: "\(cards.count - 1) more") : "")
    }
}

/// Behind a small button of Today's header: Aura's square, or a recipe's round one.
private struct TodayHeaderBox: ViewModifier {
    let round: Bool
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: round ? NoopControlSize.small.height / 2 : NoopRadius.control, style: .continuous)
        content
            .background(round ? NoopKitColored.fill : Color.white.opacity(0.06), in: shape)
            .overlay(shape.stroke(round ? NoopKitColored.line : Color.white.opacity(0.10), lineWidth: round ? 1 : 0.5))
            .noopFrostRim(shape)
            .noopKitLit()
    }
}
