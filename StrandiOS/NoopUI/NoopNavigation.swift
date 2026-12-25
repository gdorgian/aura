import Foundation
import SwiftUI
import WhoopStore

/// Exact dates carried from a weekly summary into the existing daily metric explorer.
struct NoopInstrumentOverviewWindow: Equatable {
    let start: Date
    let end: Date
    let metricKey: String
    let weeklySummary: String?
    let deviceId: String
}

enum NoopAct: Int, CaseIterable {
    case night = 1
    case day
    case effort
    case picture
    case plumbing
    case ages
    case svea
    case goals
    case instrument
    case lift
    case fitness
    /// Nutrition, a tab of its own since 9 Nov 2026, in its own aqua.
    case nutrition
}

enum NoopTab: String, CaseIterable, Identifiable {
    case today = "Today"
    case trends = "Trends"
    case fitness = "Fitness"
    /// Nutrition took You's place. You was taken apart: Settings opens from a gear on
    /// Today, Bloodwork lives on Trends, Body on Fitness, zones in the heart sheet, daily rhythm as a Today slot.
    case nutrition = "Nutrition"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .today: "sun.max"
        case .trends: "chart.bar.xaxis"
        case .fitness: "figure.run"
        case .nutrition: NoopFourthTab.current.symbol
        }
    }

    var root: NoopRoute {
        switch self {
        case .today: .today
        case .trends: .trends
        case .fitness: .fitness
        case .nutrition: NoopFourthTab.current.route
        }
    }

    /// The tab's name as the wearer sees it: the fourth tab is named for what it holds.
    var title: String { self == .nutrition ? NoopFourthTab.current.title : rawValue }
}

/// Food tracking (testers, 21 Nov 2026), on by default. Off, calories and meals leave Aura: Nutrition leaves
/// the fourth tab, the + sheet logs a typed food as a plain item, and Today's Food tile, the Timeline's
/// meals and its food rings hide. Water stays. Nothing logged is deleted; turning it on brings it all back.
enum NoopFood {
    static let key = "noop.foodTracking"
    static var on: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}

/// What the fourth tab holds (testers, 21 Nov 2026): Nutrition, or for those who log no food, Water, Sleep or
/// Sober. The bar always keeps four tabs. Settings › Look › Fourth tab; the pages not picked still open
/// from where they always have.
enum NoopFourthTab: String, CaseIterable {
    case nutrition, water, sleep, sober

    static let key = "noop.fourthTab"
    static var current: NoopFourthTab { resolved(UserDefaults.standard.string(forKey: key) ?? "") }

    /// The stored choice, except that a page turned off gives way: Nutrition to Water while food tracking is
    /// off, Water to the default tab while water tracking is off, and Sleep when both are off. The choice itself
    /// is kept, so turning the page back on brings it back.
    static func resolved(_ raw: String, foodOn: Bool = NoopFood.on, waterOn: Bool = NoopHydration.on) -> NoopFourthTab {
        let picked = NoopFourthTab(rawValue: raw) ?? .nutrition
        switch picked {
        case .nutrition where !foodOn: return waterOn ? .water : .sleep
        case .water where !waterOn: return foodOn ? .nutrition : .sleep
        default: return picked
        }
    }

    /// What Settings offers: Nutrition only while food tracking is on, Water only while water tracking is on.
    static func choices(foodOn: Bool, waterOn: Bool) -> [NoopFourthTab] {
        allCases.filter { ($0 != .nutrition || foodOn) && ($0 != .water || waterOn) }
    }

    var route: NoopRoute {
        switch self {
        case .nutrition: .nutrition
        case .water: .hydration
        case .sleep: .rest
        case .sober: .sober
        }
    }

    var title: String {
        switch self {
        case .nutrition: "Nutrition"
        case .water: "Water"
        case .sleep: "Sleep"
        case .sober: "Sober"
        }
    }

    var symbol: String {
        switch self {
        case .nutrition: "fork.knife"
        case .water: "drop"
        case .sleep: "moon"
        case .sober: "leaf"
        }
    }
}

/// Canonical HTML routes. The notification design remains reachable as an explicitly inert
/// “Later” screen; no mirroring permission or firmware capability is implied by the route.

/// §10's six curves, named so a transition can be referred to rather than re-typed. Nothing here
/// is new: four of them simply had no name, which is why they were being missed.
enum NoopMotion {
    /// Every pushed screen. 300 ms, 9 pt rise + fade.
    static let enter = Animation.timingCurve(0.22, 0.61, 0.36, 1, duration: 0.3)
    /// A tile or card growing into its page, and shrinking back into it: a fast start and a long settle.
    static let grow = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.5)
    static let shrink = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.42)
    /// Today's overview unfolding out of the card stack and folding back: quick, no bounce (10 Dec 2026).
    static var overview: Animation { Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.28).speed(NoopAutoScroll.overviewSpeed) }
    /// The carried card changing hands as it lands back on Today: at once, when the fold is within a point of done.
    static var overviewLanding: Animation { Animation.linear(duration: 0.01).delay(0.24).speed(NoopAutoScroll.overviewSpeed) }
    /// The overview's other cards: in once they are out from behind the carried one, out before they are back under it.
    static var overviewCardsIn: Animation { Animation.easeOut(duration: 0.16).delay(0.08).speed(NoopAutoScroll.overviewSpeed) }
    static var overviewCardsOut: Animation { Animation.easeOut(duration: 0.07).speed(NoopAutoScroll.overviewSpeed) }
    /// The enter curve, quicker: a bar changing state in place (Svea's microphone: recording, transcribing, idle).
    static let enterShort = Animation.timingCurve(0.22, 0.61, 0.36, 1, duration: 0.2)
    /// Full-screen covers and sheets — anything arriving from the bottom edge over what stays.
    static let coverIn = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.34)
    static let coverOut = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.3)
    /// Content changing inside a container that stays: the session card's three states, the paused
    /// word, the tab tint, and a tab-level arrival — which came from nowhere, so it does not rise.
    static let swap = Animation.easeInOut(duration: 0.22)
    static let arrive = Animation.easeInOut(duration: 0.2)
    /// Things arriving into the chrome rather than over it: the live bar, and the bottom inset
    /// growing with it — one animation, two properties.
    static let settle = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.26)
    /// Anything that snaps into a detent.
    static let overshoot = Animation.timingCurve(0.34, 1.25, 0.64, 1, duration: 0.24)
    /// A shape answering a finger that is still down (the water picker's arc, its cancel target): a spring,
    /// so it retargets mid-flight as the finger moves.
    static let finger = Animation.spring(duration: 0.28, bounce: 0.14)
    /// Biscuit docking between the empty-chat hero and the 60 pt bar: a soft spring that lands.
    static let dock = Animation.spring(response: 0.5, dampingFraction: 0.7)

    // The curves screens kept typing by hand (named 28 Oct 2026, values unchanged): each one that
    // appeared three or more times now has a name, so the same motion is the same token.
    /// A small value or label settling: a chip, a count, a highlight.
    static let quick = Animation.easeOut(duration: 0.18)
    /// Something appearing or dimming in place.
    static let fade = Animation.easeOut(duration: 0.2)
    /// A two-state switch flipping: selected, expanded, shown.
    static let toggle = Animation.easeInOut(duration: 0.18)
    /// A row, card or detail coming into view.
    static let reveal = Animation.smooth(duration: 0.3)
    /// A slow, ambient change: a chart redrawing, a glow shifting.
    static let drift = Animation.smooth(duration: 0.6)
    static let driftLong = Animation.smooth(duration: 0.7)
    static let driftLonger = Animation.smooth(duration: 0.8)
    static let fadeSlow = Animation.easeOut(duration: 0.6)
    static let fadeOut = Animation.easeOut(duration: 0.3)
    static let fadeShort = Animation.easeOut(duration: 0.15)
    static let fadeMid = Animation.easeOut(duration: 0.25)
    /// A panel or layout moving into place.
    static let glide = Animation.spring(response: 0.5, dampingFraction: 0.85)
    /// A control answering a tap.
    static let pop = Animation.spring(response: 0.32, dampingFraction: 0.82)
    /// A large, slow settle: a hero or a sheet-sized piece.
    static let float = Animation.spring(response: 0.9, dampingFraction: 0.85)
    /// A snappy move back into place.
    static let snap = Animation.spring(response: 0.3, dampingFraction: 0.8)
    static let snappyShort = Animation.snappy(duration: 0.22)
    // `tick` is linear and continuous — the elapsed numeral, the import fill, the charge drain.
    // It is deliberately not an Animation: easing a clock makes it run fast in the middle.

    /// Returns `animation` normally, or nil (instant, no animation) when Reduce Motion is on, so a
    /// `withAnimation` / `.animation(_:value:)` call site snaps straight to the final frame.
    ///
    /// Mirrors `StrandDesign.NoopMotion.gated`. This shell-level `NoopMotion` shadows that one inside the
    /// app module, so a shared screen calling `NoopMotion.gated(...)` would otherwise resolve here and
    /// fail to compile on iOS while compiling fine on macOS.
    @inline(__always)
    static func gated(_ animation: Animation, reduced: Bool) -> Animation? {
        reduced ? nil : animation
    }

    /// How the last route change arrived, which is what decides whether the screen rises.
    enum Arrival {
        case pushed
        /// Back to a page already on the path: it is shown as it was left, under the page leaving.
        case popped
        case arrived
        case coverIn
        case coverOut
    }
}

enum NoopRoute: String, CaseIterable, Identifiable {
    // Act 1
    case rest, tonight, alarm
    // Act 2
    case today, inbox, journal, energy, vitals, stress, heart, recovery, strain, nutrition
    // Cycle tracking (21 Dec 2026): the Cycle tile's page, while tracking is on.
    case cycle
    // Sober (22 Dec 2026): its own page, from Today's card, its links or the fourth tab.
    case sober
    case breathe, bcatalog, bplayer, bsweep, bfound
    // Act 3
    case session, pick, ready, live, intervals
    // Act 4
    case trends, rhythm
    // Act 5
    case you, zones, history, strap, devices, apple, data, settings, widgets, appIcon, doubleTap, shortcuts, lab, automations, pair
    case googleHealth = "google-health"
    // You (25 Dec 2026): the wearer's page. Its own name: `you` is the page that left on 9 Nov 2026, and old links
    // to that one still go to Nutrition.
    case youPage = "you-page"
    /// The pages behind You's cards.
    case youTrophies = "you-trophies", youHighlights = "you-highlights", youLooks = "you-looks"
    // The Fitbit's own page (step 9 of the Fitbit work, 28 Nov 2026): battery, firmware, buzz, its alarm.
    case fitbit
    // Its Bluetooth link (24 Dec 2026): whether it is connected, what that gives, and finding it.
    case fitbitLink = "fitbit-link"
    case sources
    case importHistory = "import", reading, imported, rejected, backup
    // Utilities that left "Later" (21 Oct 2026): each is an Aura page over an engine that already ships.
    case howItWorks = "how-noop-works", limitations = "strap-limitations", siri = "siri-shortcuts"
    case shortcutExport = "shortcut-export", storage, digest = "weekly-digest", report = "trends-report"
    case hydration
    // Fasting (11 Dec 2026): the fast running now, the week's fasts and the nights inside them. A sheet over the
    // page it opens from, never a page of its own.
    case fasting
    // The companion's page in the Lab (29 Oct 2026), and making it yours (5 Nov 2026).
    case companion
    case biscuitStyle = "biscuit-style"
    // Everything Aura found, from the overview (24 Dec 2026).
    case findings
    // What to eat today, from its card on Nutrition (24 Dec 2026).
    case mealPlan = "meal-plan"
    // Settings pages (26 Oct 2026): one route each, so back, the edge swipe and a deep link behave
    // as they do for every other Act 5 screen. Devices (12 Dec 2026) is the hub's Devices row; the Strap page
    // opens from it. Not `devices`, which is Manage straps.
    case settingsToday = "settings-today", settingsSleep = "settings-sleep", settingsFitness = "settings-fitness"
    case settingsScores = "settings-scores", settingsYou = "settings-you", settingsStrap = "settings-strap"
    case settingsAlerts = "settings-notifications", settingsSvea = "settings-svea", settingsData = "settings-data"
    case settingsLook = "settings-look", settingsLater = "settings-later", settingsAbout = "settings-about"
    case settingsBattery = "settings-battery", settingsUpdates = "settings-updates", settingsDevices = "settings-devices"
    // Devices › Smart scale (12 Dec 2026): the switch, the chosen scale and its picker.
    case settingsScale = "settings-scale"
    /// Settings › Strap › Steps and placement (22 Dec 2026).
    case settingsStrapSteps = "settings-strap-steps"
    // Act 6
    case ages, driver, method, health
    // Act 7
    case coach, setup, consent, memory
    // Act 8
    case labs, picker, review
    // Act 9
    case instrumentIndex = "index", instrumentMetric = "metric", instrumentCompare = "compare", instrumentEffects = "effects"
    case instrumentRaw = "instrument-raw", instrumentCapture = "instrument-capture"
    // Act 10. Every raw value is PREFIXED, because `NoopRoute` is one flat enum across all ten acts
    // and four of Act 10's names are already spoken for: `live` and `detail` by Act 3, `review` by
    // Act 8, and `"import"` by Act 5's `importHistory`. Swift would reject the duplicates outright,
    // and the raw value is load-bearing beyond compilation — it is the view identity the shell
    // animates on and the `--noop-route` argument design launches with. The prefix also makes that
    // argument read the way the screen is named: `--noop-route lift-live`.
    case liftLive = "lift-live", liftLibrary = "lift-library"
    case liftDetail = "lift-detail", liftEdit = "lift-edit", liftImport = "lift-import"
    case liftReview = "lift-review", liftMuscles = "lift-muscles"
    // Fitness (22 Oct 2026): the training home that replaces the Effort and Lift tab-level entry.
    case fitness
    case fitnessDetail = "fitness-detail", fitnessMuscles = "fitness-muscles", fitnessEdit = "fitness-edit"
    case fitnessRoutine = "fitness-routine", fitnessCalendar = "fitness-calendar"
    case fitnessRoutineEdit = "fitness-routine-edit"
    case fitnessBody = "fitness-body", fitnessReport = "fitness-report", fitnessProgram = "fitness-program"
    case fitnessHeatmap = "fitness-heatmap"
    case fitnessGoals = "fitness-goals"
    // The old Progress page; its links open You (25 Dec 2026).
    case fitnessProgress = "fitness-progress"

    var id: String { rawValue }

    var act: NoopAct {
        switch self {
        case .rest, .tonight, .alarm: .night
        case .nutrition, .fasting, .mealPlan: .nutrition
        case .today, .inbox, .journal, .energy, .vitals, .stress, .heart, .recovery, .strain, .cycle, .sober, .findings,
             .breathe, .bcatalog, .bplayer, .bsweep, .bfound: .day
        case .session, .pick, .ready, .live, .intervals: .effort
        case .trends, .rhythm: .picture
        case .you, .youPage, .youTrophies, .youHighlights, .youLooks, .zones, .history, .strap, .devices, .apple, .googleHealth, .fitbit, .fitbitLink, .sources, .data, .settings,
             .widgets, .appIcon, .doubleTap, .shortcuts, .lab, .automations, .pair, .importHistory, .reading,
             .imported, .rejected, .backup,
             .howItWorks, .limitations, .siri, .shortcutExport, .storage, .digest, .report, .hydration, .companion, .biscuitStyle,
             .settingsToday, .settingsSleep, .settingsFitness, .settingsScores, .settingsYou, .settingsStrap, .settingsAlerts, .settingsSvea, .settingsData, .settingsLook, .settingsLater, .settingsAbout, .settingsBattery, .settingsUpdates, .settingsDevices, .settingsScale, .settingsStrapSteps: .plumbing
        case .ages, .driver, .method, .health: .ages
        case .coach, .setup, .consent, .memory: .svea
        case .labs, .picker, .review: .goals
        case .instrumentIndex, .instrumentMetric, .instrumentCompare, .instrumentEffects,
             .instrumentRaw, .instrumentCapture: .instrument
        case .liftLive, .liftLibrary, .liftDetail, .liftEdit, .liftImport,
             .liftReview, .liftMuscles: .lift
        case .fitness, .fitnessDetail, .fitnessMuscles, .fitnessEdit, .fitnessRoutine, .fitnessCalendar,
             .fitnessRoutineEdit, .fitnessBody, .fitnessReport, .fitnessProgram, .fitnessHeatmap, .fitnessGoals, .fitnessProgress: .fitness
        }
    }

    /// The highlighted destination follows the cross-Act grammar of the HTML.
    var tab: NoopTab {
        // The fourth tab's own page belongs to it; Nutrition, when not picked, opens from Today.
        switch self {
        case .nutrition, .fasting, .mealPlan, .you, .history: return NoopFourthTab.current == .nutrition ? .nutrition : .today
        case .hydration: return NoopFourthTab.current == .water ? .nutrition : .today
        case .rest: return NoopFourthTab.current == .sleep ? .nutrition : .today
        case .sober: return NoopFourthTab.current == .sober ? .nutrition : .today
        default: break
        }
        return switch self {
        // Rest left the tab bar for Fitness (22 Oct 2026); last night is a row on Today.
        case .rest, .tonight, .alarm,
             .today, .inbox, .journal, .energy, .vitals, .stress, .heart, .recovery, .strain, .cycle, .sober, .findings,
             .breathe, .bcatalog, .bplayer, .bsweep, .bfound,
             .coach, .setup, .consent, .memory,
             // Settings and everything under it open from the gear on Today.
             .youPage, .youTrophies, .youHighlights, .youLooks, .zones, .strap, .devices, .apple, .googleHealth, .fitbit, .fitbitLink, .sources, .data, .settings,
             .widgets, .appIcon, .doubleTap, .shortcuts, .lab, .automations, .pair, .importHistory, .reading,
             .imported, .rejected, .backup,
             .howItWorks, .limitations, .siri, .shortcutExport, .storage, .digest, .report, .hydration, .companion, .biscuitStyle,
             .settingsToday, .settingsSleep, .settingsFitness, .settingsScores, .settingsYou, .settingsStrap, .settingsAlerts, .settingsSvea, .settingsData, .settingsLook, .settingsLater, .settingsAbout, .settingsBattery, .settingsUpdates, .settingsDevices, .settingsScale, .settingsStrapSteps:
            .today
        case .trends, .rhythm,
             .ages, .driver, .method, .health,
             .instrumentIndex, .instrumentMetric, .instrumentCompare, .instrumentEffects,
             .instrumentRaw, .instrumentCapture,
             .labs, .picker, .review:
            .trends
        case .you, .nutrition, .fasting, .mealPlan, .history:
            .nutrition
        // Act 10 is deliberately not a sixth tab. A lift is an effort, so it lights the same key
        // Act 3 does. Act 3's sessions moved here from Today on 23 Oct 2026: training has one home.
        case .session, .pick, .ready, .live, .intervals,
             .liftLive, .liftLibrary, .liftDetail, .liftEdit, .liftImport,
             .liftReview, .liftMuscles, .fitness, .fitnessDetail, .fitnessMuscles, .fitnessEdit,
             .fitnessRoutine, .fitnessCalendar, .fitnessRoutineEdit, .fitnessBody, .fitnessReport, .fitnessProgram,
             .fitnessHeatmap, .fitnessGoals, .fitnessProgress:
            .fitness
        }
    }

    /// The tab bar goes on these: the full-screen session pages, and Svea's chat, which is its own screen
    /// with its own typing bar at the bottom edge.
    var hidesTabBar: Bool { hidesBottomBar || self == .coach }

    var hidesBottomBar: Bool {
        switch self {
        case .ready, .live, .intervals, .pair, .bplayer, .bsweep,
             .liftLive, .liftEdit, .liftImport, .liftReview, .fitnessRoutineEdit, .fitnessCalendar: true
        default: false
        }
    }
}

enum NoopWorkout: String, CaseIterable, Identifiable, Codable {
    case steadyRide = "Steady ride"
    case intervals = "Intervals"
    case longWalk = "Long walk"
    case strength = "Strength"
    case easySwim = "Easy swim"

    var id: String { rawValue }

    var minutes: Int {
        switch self {
        case .steadyRide: 42
        case .intervals: 34
        case .longWalk: 55
        case .strength: 38
        case .easySwim: 30
        }
    }

    var zone: String {
        switch self {
        case .steadyRide: "Zone 2 · 112–128"
        case .intervals: "6 × 2 min · Zone 4"
        case .longWalk: "Easy · below 112"
        case .strength: "Controlled sets"
        case .easySwim: "Zone 2 · 108–124"
        }
    }

    var symbol: String {
        switch self {
        case .steadyRide: "bicycle"
        case .intervals: "timer"
        case .longWalk: "figure.walk"
        case .strength: "dumbbell"
        case .easySwim: "figure.pool.swim"
        }
    }
}

/// The one completed-session record shared by Today, Session and Detail.  Keeping the measured
/// facts together prevents those three surfaces from silently recomputing different answers.
struct NoopFinishedSessionRecord: Codable, Equatable {
    let day: String
    let workout: NoopWorkout
    let endedAt: Date
    let durationSeconds: Int
    let distanceKilometres: Double?
    let chargeCost: Int?
    let sleepNeedMinutes: Int?
    /// A saved lift: its stored session id and program name. Absent on cardio (and on records
    /// written before lifts were recorded here, which decode with both nil).
    var liftSessionID: String? = nil
    var liftTitle: String? = nil

    var minutes: Int {
        max(0, Int((Double(durationSeconds) / 60).rounded()))
    }
}

enum NoopOverlay: Identifiable, Equatable {
    case addRecord
    case deepInsightsConfirmation
    case destructiveConfirmation(String)
    case instrumentSignalPickerA
    case instrumentSignalPickerB

    var id: String {
        switch self {
        case .addRecord: "add-record"
        case .deepInsightsConfirmation: "deep-insights"
        case .destructiveConfirmation(let value): "destructive-\(value)"
        case .instrumentSignalPickerA: "instrument-signal-a"
        case .instrumentSignalPickerB: "instrument-signal-b"
        }
    }
}

/// Runs something once the sheet that is closing has left the screen, as UIKit reports it. Fixed waits of 0.34 to
/// 0.45 s stood here: a page waited after the sheet had gone, or opened under one still sliding (24 Dec 2026).
@MainActor
enum NoopSheetExit {
    /// Call it as the sheet is told to close. With no sheet open the action runs at once.
    static func then(_ action: @escaping @MainActor () -> Void) {
        let top = sheets.last
        Task { @MainActor [weak top] in
            // A sheet that never closes (nothing told it to) must not swallow the action.
            let limit = ContinuousClock.now + .seconds(1.5)
            // Two looks in a row, so a sheet beneath that starts to close as the top one goes is waited for too.
            var clear = 0
            while clear < 2, ContinuousClock.now < limit {
                try? await Task.sleep(for: .milliseconds(8))
                clear = top?.presentingViewController == nil && !sheets.contains(where: { $0.isBeingDismissed }) ? clear + 1 : 0
            }
            action()
        }
    }

    /// Every sheet and cover on screen, bottom to top. A dialog is none: it closes before the sheet it stands on.
    private static var sheets: [UIViewController] {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var next = scene?.windows.first { $0.isKeyWindow }?.rootViewController?.presentedViewController
        var found: [UIViewController] = []
        while let sheet = next {
            if !(sheet is UIAlertController) { found.append(sheet) }
            next = sheet.presentedViewController
        }
        return found
    }
}

@MainActor
@Observable
final class NoopNavigation {
    private static let finishedSessionKey = "noop.html.finished-session"

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private let defaults: UserDefaults
    @ObservationIgnored private var pendingSheetTransition: UUID?

    /// Where Svea was opened from, so closing her goes back there rather than to a tab's root.
    @ObservationIgnored private var sveaReturn: [NoopRoute] = [.today]

    private(set) var path: [NoopRoute] = [.today] {
        didSet {
            forgetScroll(from: oldValue)
            if (oldValue.last ?? .today).act != .svea, route.act == .svea { sveaReturn = oldValue }
            if !path.contains(where: { $0.act == .instrument }) { instrumentOverviewWindow = nil }
            // A day picked on Recovery or Effort belongs to that visit; the next one opens on today.
            if !path.contains(.recovery) && !path.contains(.strain) { scoreDayOffset = 0 }
        }
    }
    @ObservationIgnored private(set) var scrollMemory = NoopScrollMemory()
    /// The current screen's slot in `scrollMemory`.
    var scrollKey: String { "\(path.count)-\(route.rawValue)" }

    /// Back keeps the offset of the screen returned to; any forward move (push, replace, tab) starts
    /// the arriving screen at the top and forgets everything deeper.
    private func forgetScroll(from old: [NoopRoute]) {
        let goingBack = path.count < old.count && Array(old.prefix(path.count)) == path
        let keep = goingBack ? path.count : path.count - 1
        scrollMemory.offsets = scrollMemory.offsets.filter { entry in
            (Int(entry.key.split(separator: "-").first ?? "") ?? 0) <= keep
        }
    }
    /// The Fitness detail open as a sheet over the Fitness page (the reference's pattern: swipe down and
    /// it is gone, the page underneath never left). Nil when none is.
    var fitnessSheet: NoopRoute?
    /// Sleep debt, Rhythm and the alarm, shown as sheets over the page that opened them.
    var sleepSheet: NoopRoute?
    var addSheetPresented = false
    /// The Add sheet opens straight into Add food (a meal tapped elsewhere, or a preview flag).
    var opensFoodSheet = false
    /// The Heart sheet (5 Nov 2026): Heart opens over the page it was opened from, not as a page of its own.
    var heartSheetPresented = false
    /// Add results: the lab picker, as a sheet over the page it is opened from.
    var labPickerPresented = false
    /// Your zones (19 Nov 2026): a sheet, as the heart sheet opens it, from every link and deep link.
    var zonesSheetPresented = false
    /// Energy (13 Nov 2026): a sheet over the page or sheet it was opened from, like Heart.
    var energySheetPresented = false
    /// The day's overview over Today: Today's cards rise into a list in place,
    /// with no page pushed. Route `.inbox` opens it.
    var overviewPresented = false
    /// Today's overview closes with the motion it opened with (`push(.inbox)`).
    func closeOverview() { noopWithAnimation(NoopMotion.overview) { overviewPresented = false } }
    /// Stress is always a sheet: Your day, the row, the tile, widgets and Shortcuts all open this one.
    var stressSheetPresented = false
    /// Fasting is a sheet: its cards, Today's stack card and its link all open this one.
    var fastingSheetPresented = false
    /// The urge on screen (22 Dec 2026), over whatever is open: `openSoberUrge` sets it, its row already saved.
    var soberUrge: NoopSoberUrge?
    /// The Sober counter a door asked for, by its id or what it is free of, until its page brings it in front.
    var soberCounter: String?
    /// The door asked to end or delete that counter (its row on the Timeline): the page opens the sheet for it.
    var soberLeaving = false
    /// A Sober chip is up over the page, in the hand or in its moment: no other celebration rises over it.
    var chipUp = false
    /// The progression's own full screen is up; a chip's moment waits until it is closed.
    var celebrating = false
    /// The stacks, to tick off: what a stack reminder opens, over Today.
    var stacksSheetPresented = false
    var medicinesSheetPresented = false
    /// Your details, a sheet the You page hosts.
    var profileSheetPresented = false
    /// Settings search, kept across a result's round trip so Back lands on the same results.
    /// Asks the shell to open a route (object: the `NoopRoute`), from a sheet outside it.
    static let openRouteNotification = Notification.Name("noop.navigation.openRoute")

    var settingsQuery = ""
    /// The row a search result opened. Its page scrolls to it and glows it once.
    var settingsFocus: String?
    var settingsFocusGlowed = false
    /// The metric the shared metric sheet (`NoopMetricSheet`) is open on; nil when closed.
    var metricSheet: NoopMetricSheetRequest?
    /// The day Recovery and Strain show, in days back from today; shared, so stepping back on one and
    /// opening the other keeps the day.
    var scoreDayOffset = 0
    /// The day Today shows, in days back; Today's tab always comes back to today itself.
    var todayDayOffset = 0
    /// The day picked for Today. Until that day is built, Today keeps the day it shows, date and numbers alike.
    private(set) var todayDayAsked = 0

    func askToday(back: Int) {
        todayDayAsked = back
        if back == 0, todayDayOffset != 0 { todayDayOffset = 0 }
    }
    /// Day offsets count back from today, so a past day left open must not drift a day at midnight or
    /// greet a returning user. Reset on a calendar day change, and on return after `dayResetAway`.
    @ObservationIgnored private var dayResetObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var backgroundedAt: Date?
    private static let dayResetAway: TimeInterval = 15 * 60
    static let fitnessSheetRoutes: Set<NoopRoute> = [.fitnessDetail, .fitnessMuscles]
    /// Tonight is no page of its own any more: it opens the alarm sheet.
    static let sleepSheetRoutes: Set<NoopRoute> = [.rhythm, .alarm, .tonight]

    /// A sheet opened from inside a sheet, and the level of the sheet it sits on.
    struct StackedSheet: Identifiable, Equatable {
        let id = UUID()
        let route: NoopRoute
        let parentLevel: Int
    }
    /// Sheets opened from inside a sheet, bottom to top. Each sits on the one before, which stays
    /// visible behind it, and a swipe down closes one layer at a time.
    var stackedSheets: [StackedSheet] = []
    /// The levels of the sheets on screen, reported by the sheets themselves (`noopSheet`).
    @ObservationIgnored private var openSheetLevels: [Int] = []
    static let stackableRoutes: Set<NoopRoute> = sleepSheetRoutes.union([.heart, .energy, .stress, .zones, .fasting])

    /// On a window split at the fold (the iPhone Duo open) these open as pages spread over both
    /// sides instead of sheets in one; elsewhere they stay sheets. Body age is decided by its own page
    /// (`NoopAct6Screens`), which reads the window.
    static let spreadRoutes: Set<NoopRoute> = [.energy, .rhythm]
    /// The window splits at the fold. Set by the shell when the window is measured; read only when a route opens,
    /// so it redraws nothing.
    @ObservationIgnored var windowSplits = false

    private func opensAsPage(_ route: NoopRoute) -> Bool { windowSplits && Self.spreadRoutes.contains(route) }

    /// The shell measured the window. On a split window an Energy or Rhythm sheet that is open (a `--noop-route`
    /// launch, an unfold) becomes its page; folded, a page stays a page.
    func windowSplitChanged(_ splits: Bool) {
        windowSplits = splits
        guard splits, stackedSheets.isEmpty else { return }
        let route: NoopRoute
        if energySheetPresented { energySheetPresented = false; route = .energy }
        else if sleepSheet == .rhythm { sleepSheet = nil; route = .rhythm }
        else { return }
        guard self.route != route else { return }
        arrival = .pushed
        origins[route] = nil
        noopWithAnimation(NoopMotion.enter) {
            path = (path.isEmpty ? [route == .rhythm ? NoopRoute.trends : .today] : path) + [route]
        }
    }

    func sheetOpened(level: Int) { openSheetLevels.append(level) }

    func sheetClosed(level: Int) {
        if let i = openSheetLevels.firstIndex(of: level) { openSheetLevels.remove(at: i) }
        if openSheetLevels.isEmpty, !stackedSheets.isEmpty { stackedSheets = [] }
    }

    /// Closes a stacked sheet and every sheet above it.
    func closeStackedSheet(_ id: UUID) {
        guard let i = stackedSheets.firstIndex(where: { $0.id == id }) else { return }
        stackedSheets.removeSubrange(i...)
    }

    private func presentSleepSheet(_ route: NoopRoute) {
        pendingSheetTransition = nil
        overlay = nil
        sleepSheet = route == .tonight ? .alarm : route
    }

    var overlay: NoopOverlay?
    /// Svea's chats, slid in from the left over the whole shell.
    var sveaChatsOpen = false
    /// Svea's chat shown as a sheet (`openSvea`).
    var sveaSheetOpen = false
    var selectedWorkout: NoopWorkout = .steadyRide
    var workoutChosenByUser = false

    // Change 2+3. The session is owned above the tab bar, not by `live`: the shell destroys a screen
    // when you navigate away, so a clock held by the screen ends the session the moment a tab is
    // tapped. Held here, the live bar can carry it across every screen in the app.
    /// How the current route was reached. A push rises; a tab-level arrival crossfades in place.
    var arrival: NoopMotion.Arrival = .arrived
    /// Where on screen the next push starts from: the tapped ring or tile sets it just before pushing,
    /// and the page then grows out of that spot. Used once.
    @ObservationIgnored var pushOriginFrame: CGRect?
    /// The Today card a shell sheet was just opened from (`noopShellZoomSource`): that sheet grows out of it and
    /// shrinks back into it. Nil for a sheet opened any other way, which rises as before. Cleared when it closes.
    @ObservationIgnored var sheetZoom: String?
    /// The frame the page now arriving grows from, nil for a push with no origin (it rises instead).
    @ObservationIgnored private(set) var pushOrigin: CGRect?
    /// Each page that grew out of a ring or tile, and the frame it grew from, so back can shrink it there.
    @ObservationIgnored private(set) var origins: [NoopRoute: CGRect] = [:]
    /// Set for the frame before such a back, so the page leaving takes the shrink as its removal.
    private(set) var closingToOrigin = false

    var sessionStartedAt: Date?
    var sessionPaused = false
    var sessionPausedElapsed = 0
    private(set) var finishedSession: NoopFinishedSessionRecord?
    /// A stored session to open on its own page, by when it started. The shell finds the row and shows it.
    var openSessionStart: Int?

    func openSession(startTs: Int) { openSessionStart = startTs }
    /// A cardio session just saved: Fitness shows "How hard was that?" and then the session.
    var cardioFinish: WorkoutRow?
    /// The lift just saved, so its page opens with the finish ring once.
    @ObservationIgnored var justFinishedLiftID: String?

    var sessionRunning: Bool { sessionStartedAt != nil }

    func beginSession(at date: Date) {
        // The bar rises and the bottom inset grows 52 in the same frames. If the inset lags,
        // the last card jumps.
        noopWithAnimation(NoopMotion.settle) {
            sessionStartedAt = date
            sessionPausedElapsed = 0
            sessionPaused = false
            finishedSession = nil
            defaults.removeObject(forKey: Self.finishedSessionKey)
        }
    }

    func sessionElapsed(at date: Date) -> Int {
        guard let started = sessionStartedAt else { return 0 }
        return sessionPaused ? sessionPausedElapsed : max(0, Int(date.timeIntervalSince(started)))
    }

    /// The canonical fixture opens part-way into a steady ride, so its clock starts at 14:32. The
    /// live bar and the live screen read the same number rather than disagreeing by that offset.
    private var sessionDisplayOffset: Int {
        return 0
    }

    func sessionElapsedDisplay(at date: Date) -> Int {
        sessionElapsed(at: date) + sessionDisplayOffset
    }

    func toggleSessionPause(at date: Date) {
        guard let started = sessionStartedAt else { return }
        // The heart rate crossfades to the word in place. The numeral simply stops, at full
        // contrast — a dimmed clock reads as a disconnected strap.
        noopWithAnimation(NoopMotion.swap) {
            if sessionPaused {
                sessionStartedAt = date.addingTimeInterval(TimeInterval(-sessionPausedElapsed))
                sessionPaused = false
            } else {
                sessionPausedElapsed = max(0, Int(date.timeIntervalSince(started)))
                sessionPaused = true
            }
        }
    }

    /// A real recorder may have resumed from disk after the picker state was reset, or may have
    /// started from the native workout catalogue with a sport absent from the five HTML templates.
    /// Never write the picker default as that session's name or substitute its example duration.
    func endRecordedSession(workout: NoopWorkout?, row: WorkoutRow?, at endedAt: Date = Date()) {
        if let workout, let row {
            let record = NoopFinishedSessionRecord(
                day: Self.dayFormatter.string(from: endedAt), workout: workout, endedAt: endedAt,
                durationSeconds: max(0, Int((row.durationS ?? Double(row.endTs - row.startTs)).rounded())),
                distanceKilometres: row.distanceM.map { $0 / 1000 },
                chargeCost: nil, sleepNeedMinutes: nil
            )
            finishedSession = record
            NoopBiscuitStage.note(.workout)
            if let data = try? JSONEncoder().encode(record) {
                defaults.set(data, forKey: Self.finishedSessionKey)
            }
        } else {
            finishedSession = nil
            defaults.removeObject(forKey: Self.finishedSessionKey)
        }
        // Upstream 12.0 discards a session under a minute (#2278): there is no row to land on, so the
        // wearer goes back to Session rather than to an empty detail screen.
        // A finished session goes back to Fitness, where it now sits in Today, and asks how it felt the
        // way a finished lift does. Under a minute nothing was saved and there is nothing to ask about.
        sessionStartedAt = nil
        sessionPaused = false
        sessionPausedElapsed = 0
        reset(to: .fitness)
        cardioFinish = row
    }

    /// A lift saved from the Lift Log is today's session too, so Today's card reads it rather than
    /// an earlier ride.
    func recordFinishedLift(sessionID: String, title: String?, durationSeconds: Int, at endedAt: Date = Date()) {
        var record = NoopFinishedSessionRecord(
            day: Self.dayFormatter.string(from: endedAt), workout: .strength, endedAt: endedAt,
            durationSeconds: max(0, durationSeconds), distanceKilometres: nil,
            chargeCost: nil, sleepNeedMinutes: nil)
        record.liftSessionID = sessionID
        record.liftTitle = title
        finishedSession = record
        NoopBiscuitStage.note(.workout)
        if let data = try? JSONEncoder().encode(record) {
            defaults.set(data, forKey: Self.finishedSessionKey)
        }
    }

    /// The live workout's own screen — intervals get theirs.
    var liveRoute: NoopRoute { selectedWorkout.act3.isIntervals ? .intervals : .live }
    var selectedRestDay = 0
    /// Updates is recreated when its route changes, so transient decisions must live above the
    /// screen just like an in-progress session. Release proposals still write their real stores;
    /// these values only preserve the current navigation session and Debug design fixture.
    var inboxDecisionValues: [String: String] = [:]
    var inboxRestored = false
    /// Bumped by every journal answer, so the tab-bar Biscuit can nod.
    var journalRevision = 0
    /// Bumped when every row on the journal page has an answer.
    var journalCompleted = 0
    /// Today's journal answers, for the "Your next sleep" row.
    var journalAnsweredToday = 0
    /// The day the journal opens on; consumed when it appears. Nil opens on today.
    @ObservationIgnored var journalDay: String?
    /// Open on the Journal face rather than the Timeline.
    @ObservationIgnored var journalOpensOnAnswers = false
    /// Open the Body page already measuring, for a weigh-in from the log.
    @ObservationIgnored var bodyOpensMeasuring = false
    /// Bumped by every log, so the tab-bar Biscuit can hop and cards can read again.
    var logRevision = 0
    /// Bumped whenever any workout is saved or removed. A manual one never moves the repository's refresh
    /// counter, so Today and the timelines would otherwise keep showing the day without it.
    var workoutRevision = 0
    var askFocusRequest = 0
    var instrumentOverviewWindow: NoopInstrumentOverviewWindow?
    var instrumentRawSessionID: String?
    var instrumentCompareAKey = "hrv"
    var instrumentCompareBKey = "reg"
    var instrumentCompareShift = 0
    private(set) var labPhotoRequestID = 0
    /// Act 10 route payloads live above the per-route views for the same reason the running
    /// session does: the shell deliberately recreates a screen whenever its route changes.
    var selectedLiftSessionID: String?
    /// Which card a Fitness detail page opens on, and which routine the routine page shows.
    var fitnessMetric: NoopFitnessMetric = .cardioLoad
    var fitnessRoutineID: String?
    /// Open "Muscle groups" on the load, as its card does; consumed when it appears.
    @ObservationIgnored var fitnessMusclesByLoad = false
    /// The exercise a strength detail page opens on; nil shows every muscle.
    var fitnessExercise: String?
    /// The month the review page opens on; consumed when it appears. Nil opens this month.
    var fitnessReportStart: Date?
    /// The calendar's day, so coming back from a session lands where it was opened.
    @ObservationIgnored var fitnessCalendarDay: Date?
    /// Open the review on a week rather than a month.
    @ObservationIgnored var fitnessReportWeek = false
    /// A lift opened from the shared workout history, by its start time (the saved workout row and the
    /// lift session share it). Consumed by `lift-detail` when it loads.
    var liftDetailStartTs: Int?
    var liftDetailReturnRoute: NoopRoute = .today

    /// `resetsDay` false for a stand-in: it only draws a page beneath, and the observers it registered were never
    /// removed, three more on every push and back (7 Dec 2026).
    init(defaults: UserDefaults = .standard, resetsDay: Bool = true) {
        self.defaults = defaults

        let today = Self.dayFormatter.string(from: Date())
        // Only when present: a removal posts a defaults change even for a missing key, and every view holding
        // @AppStorage redraws on it. Stand-ins run this init on each push (7 Dec 2026).
        if defaults.object(forKey: "noop.html.day-log") != nil { defaults.removeObject(forKey: "noop.html.day-log") }

        if let data = defaults.data(forKey: Self.finishedSessionKey),
           let stored = try? JSONDecoder().decode(NoopFinishedSessionRecord.self, from: data),
           stored.day == today {
            finishedSession = stored
        } else {
            finishedSession = nil
            if defaults.object(forKey: Self.finishedSessionKey) != nil { defaults.removeObject(forKey: Self.finishedSessionKey) }
        }

        #if DEBUG
        let arguments = CommandLine.arguments
        if let flag = arguments.firstIndex(of: "--noop-route"),
           arguments.indices.contains(flag + 1),
           let requestedRoute = NoopRoute(rawValue: arguments[flag + 1]) {
            if requestedRoute == .heart { heartSheetPresented = true }
            else if requestedRoute == .energy { energySheetPresented = true }
            else if requestedRoute == .inbox { overviewPresented = true }
            else if requestedRoute == .stress { stressSheetPresented = true }
            else if requestedRoute == .fasting { fastingSheetPresented = true }
            else if requestedRoute == .zones { path = [.settingsFitness]; zonesSheetPresented = true }
            // The Settings pages that left on 12 Dec 2026 open where their rows went.
            else if requestedRoute == .settingsToday { path = [.settingsLook] }
            else if requestedRoute == .settingsYou { path = [.today, .youPage]; profileSheetPresented = true }
            else if requestedRoute == .googleHealth { path = [.fitbit] }
            else if requestedRoute == .data { path = [.settingsData] }
            else { path = [requestedRoute] }
        }
        // `--noop-food-sheet` opens the Add sheet straight into Add food (nutrition previews).
        if arguments.contains("--noop-food-sheet") {
            addSheetPresented = true
            opensFoodSheet = true
        }
        if let flag = arguments.firstIndex(of: "--noop-fitness-metric"), arguments.indices.contains(flag + 1) {
            let all: [NoopFitnessMetric] = [.cardioLoad, .muscularLoad, .activeTime, .activeEnergy, .vo2,
                                            .recovery, .focus, .zones, .sets, .volume]
            if let m = all.first(where: { "\($0)" == arguments[flag + 1] }) { fitnessMetric = m }
        }
        // Deterministic Simulator QA for the context-sensitive centre action. This is compiled
        // only into Debug and still requires the explicit demo seed, so Release cannot expose a
        // prototype sheet or synthetic route state.
        #endif
        // `--noop-route fasting` with `--noop-fasting-demo <state>` in every build, so the test phone (Release) can
        // picture each state of the sheet. Without the demo the route argument stays a Debug one.
        let launch = CommandLine.arguments
        if NoopFastingDemo.state != nil, let flag = launch.firstIndex(of: "--noop-route"),
           launch.indices.contains(flag + 1), launch[flag + 1] == NoopRoute.fasting.rawValue {
            fastingSheetPresented = true
        }

        guard resetsDay else { return }
        // `--noop-route sober` with `--noop-sober-demo <state>`, in every build for the same reason.
        if let state = NoopSoberDemo.state {
            NoopSoberDemo.hold(state)
            if let flag = launch.firstIndex(of: "--noop-route"), launch.indices.contains(flag + 1), launch[flag + 1] == NoopRoute.sober.rawValue {
                path = [.sober]
            }
        }
        let center = NotificationCenter.default
        dayResetObservers = [
            center.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.resetDayOffsets() }
            },
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.backgroundedAt = Date() }
            },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let left = self.backgroundedAt else { return }
                    self.backgroundedAt = nil
                    if !Calendar.current.isDateInToday(left) || Date().timeIntervalSince(left) > Self.dayResetAway {
                        self.resetDayOffsets()
                    }
                }
            },
        ]
    }

    private func resetDayOffsets() {
        if todayDayAsked != 0 { askToday(back: 0) }
        if scoreDayOffset != 0 { scoreDayOffset = 0 }
    }

    var route: NoopRoute { path.last ?? .today }
    /// Shared reports and sleep consistency retain the tab from which they were opened.
    var selectedTab: NoopTab {
        switch route {
        case .digest, .report, .rhythm: path.first?.tab ?? route.tab
        case .labs, .picker, .review, .instrumentIndex, .instrumentMetric, .instrumentCompare, .instrumentEffects:
            path.first?.tab ?? route.tab
        default:
            // A tab's own page lights its tab. Any other page lights the tab its stack started from: Water
            // opened from Nutrition lit Today, its tab in the fixed map, and the light jumped to Nutrition
            // as a back landed (13 Nov 2026).
            if NoopTab.allCases.contains(where: { $0.root == route }) { route.tab }
            else { path.first?.tab ?? route.tab }
        }
    }

    var canGoBack: Bool { path.count > 1 }

    /// A tab's own page at the bottom of its stack: it draws no back chevron. Water and Sleep are one when
    /// picked as the fourth tab, and pushed pages anywhere else.
    var isTabRoot: Bool { path.count == 1 && NoopTab.allCases.contains { $0.root == route } }

    /// Whether an edge swipe has somewhere to go, so the screen may follow the finger. Spec
    /// 30-routes "screens with no back": the act homes have no up, and the forward-only states
    /// draw no chevron. Every other screen walks the back map. A sheet always closes first.
    var hasSwipeBack: Bool {
        if overlay != nil { return true }
        switch route {
        case .you, .reading, .imported, .rejected, .liftLive:
            return false   // handleBackSwipe returns without acting on these
        case .rest, .today, .session, .trends, .ages, .coach, .fitness, .nutrition:
            return canGoBack
        default:
            // Water as the fourth tab's own page has nowhere to go back to.
            return !isTabRoot
        }
    }
    /// A tab-level arrival. It did not come from anywhere, so it crossfades rather than rises,
    /// and the tab bar's tint travels over the same 200 ms — that tint move is the only signal
    /// that the tab changed, and without it a crossfade reads as a dropped frame.
    /// Screens retired by Fitness (25 Oct 2026): the old "Today's session" picker, its ready page and the
    /// Lift Log's Programs list. Their routes stay so deep links, widgets and back gestures still resolve;
    /// every one of them now lands on Fitness, where training starts.
    static func retired(_ route: NoopRoute) -> Bool {
        [.session, .pick, .ready, .liftLibrary, .instrumentIndex, .instrumentMetric, .fitnessProgress].contains(route)
    }

    /// Where a retired route lands: training on Fitness; the old You page on Nutrition, which took its tab;
    /// All signals and its one-signal sheet on Trends, which lists every marker.
    /// Settings › Today left on 12 Dec 2026: its old route opens Look and feel, where its rows went. Google Health
    /// joined the Fitbit's page the same day (Devices › Fitbit), and What Aura records left Your data (`.data`
    /// opens Your data; its text is in How Aura works). (Settings › You
    /// opens You with Your details over it: `openProfile()`.)
    static func landing(_ route: NoopRoute) -> NoopRoute {
        if route == .you { return .nutrition }
        if route == .fitnessProgress { return .youPage }
        if route == .settingsToday { return .settingsLook }
        if route == .googleHealth { return .fitbit }
        if route == .data { return .settingsData }
        if route == .instrumentIndex || route == .instrumentMetric { return .trends }
        return retired(route) ? .fitness : route
    }

    func reset(to route: NoopRoute) {
        // A live bar sets its frame before opening its session's screen, which then grows out of the bar.
        let origin = pushOriginFrame
        pushOriginFrame = nil
        let route = Self.landing(route)
        if route == .settingsYou { openProfile(); return }
        // You has no tab: it stands on Today, so its back button has somewhere to go.
        if route == .youPage { overviewPresented = false; land(on: route, over: .today); return }
        // On a split window the page, on its parent, so its back bar has somewhere to go.
        if opensAsPage(route) { reset(to: route == .rhythm ? .trends : .today); push(route); return }
        if route == .heart { reset(to: .today); heartSheetPresented = true; return }
        if route == .picker { reset(to: .labs); labPickerPresented = true; return }
        if route == .energy { reset(to: .today); energySheetPresented = true; return }
        if route == .inbox { reset(to: .today); overviewPresented = true; return }
        if route == .stress { reset(to: .today); stressSheetPresented = true; return }
        if route == .fasting { reset(to: .today); fastingSheetPresented = true; return }
        if route == .zones { reset(to: .settingsFitness); zonesSheetPresented = true; return }
        if Self.sleepSheetRoutes.contains(route) { reset(to: route == .rhythm ? .trends : .rest); presentSleepSheet(route); return }
        fitnessSheet = nil
        sleepSheet = nil
        stackedSheets = []
        pendingSheetTransition = nil
        overlay = nil
        overviewPresented = false
        arrival = .arrived
        pushOrigin = nil
        origins[route] = nil
        if let origin, !origin.isEmpty {
            arrival = .pushed
            pushOrigin = origin
            origins[route] = origin
        }
        noopWithAnimation(pushOrigin == nil ? NoopMotion.arrive : NoopMotion.grow) {
            path = [route]
        }
    }

    /// A sheet choice preserves the page it came from, after the sheet finishes closing.
    func dismissSheetThenPush(_ route: NoopRoute) {
        dismissSheet(then: route, pushed: true)
    }

    private func dismissSheet(then route: NoopRoute, pushed: Bool) {
        let transition = UUID()
        pendingSheetTransition = transition
        noopWithAnimation(NoopMotion.coverOut) { overlay = nil } completion: { [weak self] in
            guard let self, self.pendingSheetTransition == transition else { return }
            self.pendingSheetTransition = nil
            // The picker has a canonical parent regardless of which sheet opened it, so it goes
            // through its own door rather than being pushed onto the screen behind the sheet.
            if route == .picker { self.enterLabPicker() }
            else if pushed { self.push(route) }
            else { self.reset(to: route) }
        }
    }


    func closeSvea() {
        pendingSheetTransition = nil
        overlay = nil
        arrival = .arrived
        noopWithAnimation(NoopMotion.arrive) { path = sveaReturn }
    }

    /// Posted when the tab bar is tapped on the tab whose own page is already in front.
    static let tabTappedAgain = Notification.Name("noop.tab.tappedAgain")

    func select(tab: NoopTab) {
        NoopPerf.event("tab.select")
        if tab == .today { askToday(back: 0) }
        reset(to: tab.root)
    }

    /// A stand-in holding the same place, for working out and drawing the page a back swipe reveals.
    /// Going back on it moves nothing the wearer can see.
    func standIn() -> NoopNavigation {
        let copy = NoopNavigation(defaults: defaults, resetsDay: false)
        copy.scrollMemory = scrollMemory
        copy.sveaReturn = sveaReturn
        copy.path = path
        copy.windowSplits = windowSplits
        copy.fitnessSheet = fitnessSheet
        copy.scoreDayOffset = scoreDayOffset
        copy.todayDayOffset = todayDayOffset
        copy.todayDayAsked = todayDayAsked
        copy.selectedRestDay = selectedRestDay
        // The page under a back slide shows what the page in front will: without this the Sleep page's
        // Evening journal read "Add context…" during the slide and "2 logged today" once it landed.
        copy.journalAnsweredToday = journalAnsweredToday
        return copy
    }

    /// A stand-in for a page a tab's system stack keeps out of sight, at the end of `path`.
    func standIn(path: [NoopRoute]) -> NoopNavigation {
        let copy = standIn()
        copy.path = path
        return copy
    }

    /// The system's navigation stack moved by itself (a back swipe landed): take its path as it is.
    func followStack(_ new: [NoopRoute]) {
        guard new != path, !new.isEmpty else { return }
        var new = new
        if new.count < path.count, Array(path.prefix(new.count)) == new {
            arrival = .popped
            for gone in path.dropFirst(new.count) { origins[gone] = nil }
            // A return point left by a sheet reopens that sheet over the page beneath it, as `pop` does.
            if let last = new.last, Self.fitnessSheetRoutes.contains(last), new.count > 1 {
                fitnessSheet = last
                new.removeLast()
            }
        }
        var quiet = Transaction()
        quiet.disablesAnimations = true
        withTransaction(quiet) { path = new }
    }

    /// The path stands on a tab's own page, so iOS's navigation stack moves its pages (`stackTab` in the shell).
    private var inTabStack: Bool { NoopTab.allCases.contains { $0.root == path.first } }

    func push(_ route: NoopRoute) {
        // The system's stack slides a page in and never grows it out of its card, so there is no growth to time,
        // and nothing for back to shrink into: both waited for a motion nobody saw (24 Dec 2026).
        let origin = inTabStack ? nil : pushOriginFrame
        pushOriginFrame = nil
        pushOrigin = nil
        if Self.retired(route) || route == .you { reset(to: Self.landing(route)); return }
        if route == .settingsToday { push(.settingsLook); return }
        if route == .googleHealth { push(.fitbit); return }
        if route == .data { push(.settingsData); return }
        if route == .settingsYou { openProfile(); return }
        // On a split window Energy and Rhythm open under a sheet as pages; a sheet that opened one steps aside.
        if let top = openSheetLevels.max(), Self.stackableRoutes.contains(route), !opensAsPage(route) {
            stackedSheets.append(StackedSheet(route: route == .tonight ? .alarm : route, parentLevel: top))
            return
        }
        pendingSheetTransition = nil
        overlay = nil
        if Self.fitnessSheetRoutes.contains(route) { fitnessSheet = route; return }
        if route == .heart { heartSheetPresented = true; return }
        if route == .picker { labPickerPresented = true; return }
        if route == .energy, !opensAsPage(route) { energySheetPresented = true; return }
        if route == .inbox {
            if self.route == .today { noopWithAnimation(NoopMotion.overview) { overviewPresented = true } } else { reset(to: .inbox) }
            return
        }
        if route == .stress { stressSheetPresented = true; return }
        if route == .fasting { fastingSheetPresented = true; return }
        if route == .zones { zonesSheetPresented = true; return }
        if Self.sleepSheetRoutes.contains(route), !opensAsPage(route) { presentSleepSheet(route); return }
        guard self.route != route else { return }
        overviewPresented = false
        let fitnessReturn = fitnessSheet
        fitnessSheet = nil
        sleepSheet = nil
        stackedSheets = []
        arrival = .pushed
        if let origin, !origin.isEmpty { pushOrigin = origin }
        origins[route] = pushOrigin
        noopWithAnimation(pushOrigin == nil ? NoopMotion.enter : NoopMotion.grow) {
            // Leave a return point for a session opened from a Fitness sheet, so Back reopens the sheet it came from.
            path += (fitnessReturn.map { [$0] } ?? []) + [route]
        }
    }

    /// Enter a route through the parent drawn by the canonical HTML. Cross-section links can open
    /// a child from somewhere else, but its visible chevron and the edge swipe must still reveal
    /// the same parent.
    func enter(_ route: NoopRoute, from parent: NoopRoute) {
        if route == .heart || route == .energy || route == .stress || route == .fasting || route == .zones || Self.sleepSheetRoutes.contains(route) { push(route); return }
        if route == .settingsToday { enter(.settingsLook, from: parent); return }
        if route == .googleHealth { enter(.fitbit, from: .settingsDevices); return }
        if route == .data { enter(.settingsData, from: .settings); return }
        if route == .settingsYou { openProfile(); return }
        fitnessSheet = nil
        sleepSheet = nil
        stackedSheets = []
        pendingSheetTransition = nil
        overlay = nil
        guard self.route != route else { return }
        arrival = .pushed
        origins[route] = nil
        // Since 21 Oct 2026: back returns to where the wearer actually came from. The
        // canonical parent is only the fallback for a screen with no history behind it (a deep link,
        // a fresh launch); it no longer rewrites a real path — Settings → Buzz for notifications used
        // to come back to Your strap.
        noopWithAnimation(NoopMotion.enter) {
            if path.isEmpty { path = [parent, route] } else { path.append(route) }
        }
    }

    /// A finished session's summary sits directly on `parent`: back goes there, not through the
    /// pickers that led into the session.
    func land(on route: NoopRoute, over parent: NoopRoute) {
        fitnessSheet = nil
        sleepSheet = nil
        stackedSheets = []
        pendingSheetTransition = nil
        overlay = nil
        arrival = .pushed
        origins[route] = nil
        noopWithAnimation(NoopMotion.enter) { path = [parent, route] }
    }

    func replace(with route: NoopRoute) {
        if Self.retired(route) || route == .settingsToday || route == .settingsYou || route == .googleHealth || route == .data { reset(to: Self.landing(route)); return }
        fitnessSheet = nil
        sleepSheet = nil
        stackedSheets = []
        pendingSheetTransition = nil
        overlay = nil
        arrival = .pushed
        origins[route] = nil
        noopWithAnimation(NoopMotion.enter) {
            if path.isEmpty { path = [route] } else { path[path.count - 1] = route }
        }
    }

    /// A settings page chosen from the hub's list beside another (a split window): it takes the place of every
    /// page above Settings, so back still returns to Settings.
    func showSettingsPage(_ route: NoopRoute) {
        if let index = path.lastIndex(of: .settings), index + 2 < path.count {
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) { path.removeSubrange((index + 2)..<path.count) }
        }
        replace(with: route)
    }

    /// Set by the shell: plays a back as a back swipe's slide, the leaving page moving off the real page
    /// beneath (5 Nov 2026). It calls `pop` when the slide lands, and returns false when it cannot play
    /// (a swipe already under way, Reduce Motion), and the back happens at once instead.
    @ObservationIgnored var animatedBack: ((_ pop: @escaping () -> Void) -> Bool)?

    func back() {
        if !stackedSheets.isEmpty { stackedSheets.removeLast(); return }
        if fitnessSheet != nil { fitnessSheet = nil; return }
        if sleepSheet != nil { sleepSheet = nil; return }
        pendingSheetTransition = nil
        if overlay != nil {
            noopWithAnimation(NoopMotion.coverOut) { overlay = nil }
            return
        }
        guard path.count > 1, !closingToOrigin else { return }
        // A page that grew out of a ring or tile shrinks back into it: the push played backwards
        // (11 Nov 2026). The edge swipe keeps its slide. One frame first, so the page takes the shrink.
        if origins[route] != nil, !popsQuietly, !UIAccessibility.isReduceMotionEnabled {
            closingToOrigin = true
            DispatchQueue.main.async { [weak self] in self?.pop() }
            return
        }
        if let animatedBack, animatedBack({ [weak self] in self?.pop() }) { return }
        pop()
    }

    /// Set around a back swipe's landing: the page changes in one frame, under the swipe's cover.
    @ObservationIgnored var popsQuietly = false

    /// Back one page, now.
    private func pop() {
        guard path.count > 1 else { closingToOrigin = false; return }
        arrival = .popped
        origins[route] = nil
        let shrinking = closingToOrigin
        closingToOrigin = false
        noopWithAnimation(popsQuietly ? nil : shrinking ? NoopMotion.shrink : .timingCurve(0.22, 0.61, 0.36, 1, duration: 0.3)) {
            var returning = Array(path.dropLast())
            if let last = returning.last, Self.fitnessSheetRoutes.contains(last), returning.count > 1 {
                fitnessSheet = last
                returning.removeLast()
            }
            path = returning
        }
    }

    /// Return to `route` if it is already on the path, dropping everything above it; otherwise put
    /// it in place of the current screen. Breathe's sessions land on its root, not on whatever
    /// screen happened to open them.
    func unwind(to route: NoopRoute) {
        fitnessSheet = nil
        sleepSheet = nil
        stackedSheets = []
        pendingSheetTransition = nil
        overlay = nil
        guard let index = path.lastIndex(of: route) else { replace(with: route); return }
        guard index < path.count - 1 else { return }
        arrival = .popped
        noopWithAnimation(.timingCurve(0.22, 0.61, 0.36, 1, duration: 0.3)) {
            path.removeSubrange((index + 1)..<path.count)
        }
    }

    /// Follow the real entry path; the canonical parent is only a fallback for a root arrival.
    func back(or fallback: NoopRoute) {
        if canGoBack || overlay != nil { back() }
        else { reset(to: fallback) }
    }

    func show(_ overlay: NoopOverlay) {
        pendingSheetTransition = nil
        noopWithAnimation(NoopMotion.coverIn) { self.overlay = overlay }
    }

    func dismissOverlay() {
        pendingSheetTransition = nil
        noopWithAnimation(NoopMotion.coverOut) { overlay = nil }
    }

    /// The one door into Add results: every entrance (Labs, the + sheets, Act 5's lab row) raises the same
    /// picker sheet over the page it came from. Picking pages lands on Labs, where the report reads.
    func enterLabPicker() {
        pendingSheetTransition = nil
        overlay = nil
        labPickerPresented = true
    }


    /// The tab-bar + (23 Oct 2026): one Add sheet from every screen. It used to do ten different
    /// things by act, so the same key started a session on one page and opened a journal on the
    /// next, and from Today's session it led to a fixed list with no way to log a workout.
    func plus() {
        NoopPerf.event("plus.tap")
        pendingSheetTransition = nil
        noopWithAnimation(NoopMotion.coverOut) { overlay = nil }
        addSheetPresented = true
    }

    /// The path a link from outside Aura opens for a page that stands on You; nil for any other page.
    nonisolated static func onYou(_ route: NoopRoute) -> [NoopRoute]? {
        switch route {
        // Trophies, streaks and chests were on Progress before You.
        case .youPage, .fitnessProgress: [.today, .youPage]
        case .strap, .fitbit, .fitbitLink, .youTrophies, .youHighlights, .youLooks: [.today, .youPage, route]
        case .googleHealth: [.today, .youPage, .fitbit]
        default: nil
        }
    }

    /// Opens such a page from a widget, a notification or a shortcut, with You behind it.
    func openOnYou(_ route: NoopRoute) {
        guard let path = Self.onYou(route) else { return }
        reset(to: .youPage)
        if let last = path.last, last != .youPage { push(last) }
    }

    /// Opens Your details from anywhere: closes what is on top, opens You (or goes back to it), then raises the sheet.
    func openProfile() {
        overlay = nil
        addSheetPresented = false
        if let i = path.lastIndex(of: .youPage), i < path.count - 1 {
            arrival = .popped
            noopWithAnimation(NoopMotion.enter) { path = Array(path.prefix(i + 1)) }
        } else {
            push(.youPage)
        }
        NoopSheetExit.then { [weak self] in self?.profileSheetPresented = true }
    }

    /// Svea's chat as a sheet over wherever you are. Her full page opens only from a
    /// long press on + (or Biscuit's jump there), and when she is off or has no model, so her gate and
    /// setup screens can take the page.
    func openSvea(configured: Bool) {
        guard NoopAISwitches.companionOn, configured else {
            reset(to: .coach)
            return
        }
        // Another sheet closes first; the chat comes up once it has gone.
        let covered = metricSheet != nil || stressSheetPresented || addSheetPresented
        metricSheet = nil
        stressSheetPresented = false
        addSheetPresented = false
        if covered {
            NoopSheetExit.then { [weak self] in self?.sveaSheetOpen = true }
        } else {
            sveaSheetOpen = true
        }
    }

    /// A page opened from Svea's chat while it is a sheet: a page pushed now would land under the sheets, out
    /// of sight. So the sheets close first (the caller dismisses her own), and the page opens once they have gone.
    func pushAfterSveaSheet(_ route: NoopRoute) {
        sveaChatsOpen = false
        sveaSheetOpen = false
        metricSheet = nil
        heartSheetPresented = false
        energySheetPresented = false
        stressSheetPresented = false
        fastingSheetPresented = false
        sleepSheet = nil
        fitnessSheet = nil
        stackedSheets = []
        NoopSheetExit.then { [weak self] in self?.push(route) }
    }

    /// Runs `action` once the Add sheet has finished sliding away, so an in-shell overlay or a push
    /// doesn't animate underneath a sheet that is still on screen.
    func afterAddSheet(_ action: @escaping @MainActor () -> Void) {
        addSheetPresented = false
        NoopSheetExit.then(action)
    }

    /// Called by the root swipe recognizer. Sheets always close before navigation, matching the
    /// resolved Night Journal and Day Log behavior.
    func handleBackSwipe(startX: CGFloat, translation: CGSize) {
        // Match the native iOS back gesture: only a drag that starts at the leading edge may pop.
        // A screen-wide recognizer steals horizontal chart, picker, and slider gestures.
        guard startX <= 32,
              translation.width > 78,
              abs(translation.height) < 58 else { return }

        // A sheet always closes first, including on a screen whose route itself has no back action.
        if overlay != nil {
            back()
            return
        }

        // Act 5's visible chevrons are canonical destinations, not merely whatever happens to sit
        // underneath the current route in an in-memory path. Supplying the same fallback here makes
        // a direct launch, a cross-act entrance and a tapped chevron agree. The three import-result
        // states deliberately have no chevron and therefore no swipe exit.
        switch route {
        case .you, .reading, .imported, .rejected:
            return
        case .history, .mealPlan:
            back(or: .nutrition)
        case .data:
            back(or: .settings)
        case .strap, .googleHealth, .fitbit:
            back(or: .youPage)
        case .settings, .zones, .youPage:
            back(or: .today)
        case .devices, .apple:
            back(or: .strap)
        case .sources, .settingsStrap, .settingsScale:
            back(or: .settingsDevices)
        case .fitbitLink:
            back(or: .fitbit)
        case .settingsStrapSteps:
            back(or: .settingsStrap)
        case .pair:
            back(or: .devices)
        case .howItWorks, .limitations, .siri, .shortcutExport, .storage, .digest, .report, .hydration:
            back(or: .settings)
        case .companion:
            back(or: .lab)
        case .lab:
            back(or: .settingsAbout)
        case .biscuitStyle:
            back(or: .settingsSvea)
        case .appIcon:
            back(or: .settingsLook)
        case .doubleTap:
            back(or: .automations)
        case .widgets, .shortcuts, .automations,
             .settingsToday, .settingsSleep, .settingsFitness, .settingsScores, .settingsYou, .settingsAlerts, .settingsSvea, .settingsData, .settingsLook, .settingsLater, .settingsAbout,
             .settingsDevices:
            back(or: .settings)
        case .importHistory, .backup:
            back(or: .data)
        case .energy:
            back(or: .today)
        case .nutrition, .sober:
            // A tab of its own since 9 Nov 2026: at the tab's root there is nothing to go back to. Opened alone
            // while another page is the fourth tab, it goes back to Today, as its chevron says.
            if canGoBack { back() } else if !isTabRoot { reset(to: .today) }
        case .instrumentIndex, .instrumentMetric, .instrumentCompare, .instrumentEffects, .instrumentRaw:
            back(or: .trends)
        case .instrumentCapture:
            back(or: .instrumentRaw)
        case .liftLive:
            return
        case .liftLibrary:
            back(or: .fitness)
        case .liftDetail:
            back(or: liftDetailReturnRoute)
        case .liftEdit:
            back(or: .liftDetail)
        case .liftImport:
            back(or: .liftLibrary)
        case .liftReview:
            back(or: .liftImport)
        case .liftMuscles:
            back(or: .liftDetail)
        default:
            back()
        }
    }
}


extension NoopRoute {
    /// Pages drawn on Apple's Settings surfaces rather than the app's canvas and glow.
    var isSettingsPage: Bool {
        switch self {
        case .settings, .settingsToday, .settingsSleep, .settingsFitness, .settingsScores, .settingsYou, .settingsStrap,
             .settingsAlerts, .settingsSvea, .settingsData, .settingsLook, .settingsLater, .settingsAbout, .settingsBattery, .settingsUpdates,
             .settingsDevices, .settingsScale, .settingsStrapSteps, .appIcon, .doubleTap, .shortcuts, .automations, .lab: true
        default: false
        }
    }

    /// The screen's own name, as its header and a back chevron pointing at it say it.
    var screenTitle: String {
        switch self {
        case .rest: "Last night"
        case .tonight: "Tonight"
        case .alarm: "Smart alarm"
        case .today: "Today"
        case .inbox: "Overview"
        case .journal: "Your day"
        case .energy: "Energy"
        case .nutrition: "Nutrition"
        case .vitals: "Vitals"
        case .stress: "Stress"
        case .heart: "Heart"
        case .recovery: "Recovery"
        case .cycle: "Cycle"
        case .findings: "What changed"
        case .mealPlan: "Meal plan"
        case .sober: "Sober"
        case .strain: "Strain"
        case .breathe: "Breathe"
        case .bcatalog: "Ways to breathe"
        case .bplayer: "Breathing"
        case .bsweep: "Finding your pace"
        case .bfound: "Your pace"
        case .session: "Session"
        case .pick: "Choose a session"
        case .ready: "Ready"
        case .live: "Live session"
        case .intervals: "Intervals"
        case .trends: "Trends"
        case .rhythm: "Rhythm"
        case .you, .youPage: "You"
        case .youTrophies: "All trophies"
        case .youHighlights: "All highlights"
        case .youLooks: "Looks"
        case .zones: "Your zones"
        case .history: "History"
        case .strap: "Strap controls"
        case .devices: "Manage straps"
        case .apple: "Apple Health"
        case .googleHealth: "Google Health"
        case .fitbit: "Fitbit controls"
        case .fitbitLink: "Bluetooth link"
        case .sources: "Sources"
        case .data: "Your data"
        case .importHistory: "Bring your history in"
        case .reading: "Reading a file"
        case .imported: "What was written"
        case .rejected: "The wrong file"
        case .backup: "Backups"
        case .settings: "Settings"
        case .settingsToday: "Today"
        case .settingsSleep: "Sleep"
        case .settingsFitness: "Fitness"
        case .settingsScores: "Trends and scores"
        case .settingsYou: "You"
        case .settingsStrap: "Strap"
        case .settingsAlerts: "Notifications"
        case .settingsSvea: "AI"
        case .settingsData: "Your data"
        case .settingsLook: "Look and feel"
        case .settingsLater: "Roadmap"
        case .settingsBattery: "Phone battery and heat"
        case .settingsUpdates: "Updates"
        case .settingsAbout: "About"
        case .settingsDevices: "Devices"
        case .settingsScale: "Smart scale"
        case .settingsStrapSteps: "Steps and placement"
        case .widgets: "Widgets"
        case .appIcon: "App icon"
        case .doubleTap: "Double tap"
        case .shortcuts: "Siri and Shortcuts"
        case .howItWorks: "How Aura works"
        case .limitations: "Strap limitations"
        case .siri: "Siri and Shortcuts"
        case .shortcutExport: "Shortcuts export"
        case .storage: "Storage"
        case .digest, .report: "Your week"
        case .hydration: "Hydration"
        case .fasting: "Fasting"
        case .companion: "Biscuit"
        case .biscuitStyle: "Make it yours"
        case .lab: "Developer tools"
        case .automations: "Automations"
        case .pair: "Pair a strap"
        case .ages: "Your ages"
        case .driver: "Driver"
        case .method: "How it is figured"
        case .health: "Health"
        case .coach: "Svea"
        case .setup: "Svea"
        case .consent: "Data access"
        case .memory: "Memory"
        case .labs: "Biomarkers"
        case .picker: "Photograph the report"
        case .review: "Review lab results"
        case .instrumentIndex: "All signals"
        case .instrumentMetric: "One signal"
        case .instrumentCompare: "Compare signals"
        case .instrumentEffects: "Relationships"
        case .instrumentRaw: "Raw capture"
        case .instrumentCapture: "Capture"
        // Act 10 · The Lift.
        case .liftLive: "Lift session"
        case .liftLibrary: "Lift Log"
        case .liftDetail: "Lift detail"
        case .liftEdit: "Edit session"
        case .liftImport: "Import a program"
        case .liftReview: "Review the import"
        case .liftMuscles: "Muscles"
        case .fitness: "Fitness"
        case .fitnessDetail: "Fitness"
        case .fitnessMuscles: "Muscle groups"
        case .fitnessEdit: "Edit Fitness"
        case .fitnessRoutine: "Routine"
        case .fitnessCalendar: "Calendar"
        case .fitnessRoutineEdit: "Edit routine"
        case .fitnessBody: "Body"
        case .fitnessReport: "Review"
        case .fitnessProgram: "Build a program"
        case .fitnessHeatmap: "Your map"
        case .fitnessGoals: "Goals"
        case .fitnessProgress: "Progress"
        }
    }
}

extension NoopNavigation {
    /// The name of the screen a back would return to, or nil when there is no history behind this one
    /// (then a header keeps its designed label, which names the canonical parent back(or:) falls to).
    var currentScreenTitle: String {
        return route.screenTitle
    }

    var previousScreenTitle: String? {
        guard path.count > 1 else { return nil }
        let parent = path[path.count - 2]
        return parent.screenTitle
    }
}

private struct NoopBackLabelKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

private struct NoopSettingsSurfaceKey: EnvironmentKey {
    static let defaultValue = false
}

private struct NoopPageTitleKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    /// Set by the shell: where a back chevron actually leads, so its label matches the real path.
    var noopBackLabel: String? {
        get { self[NoopBackLabelKey.self] }
        set { self[NoopBackLabelKey.self] = newValue }
    }
    /// Set by the shell on Settings pages: Apple's own Settings surfaces, type and icons.
    var noopSettingsSurface: Bool {
        get { self[NoopSettingsSurfaceKey.self] }
        set { self[NoopSettingsSurfaceKey.self] = newValue }
    }
    /// Set by the shell: the name of the page on screen, for its header.
    var noopPageTitle: String? {
        get { self[NoopPageTitleKey.self] }
        set { self[NoopPageTitleKey.self] = newValue }
    }
}
