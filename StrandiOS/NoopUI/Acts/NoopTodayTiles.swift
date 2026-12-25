import SwiftUI
import StrandAnalytics
import WhoopStore

// MARK: - Today's small tiles
//
// Half-width tiles for Today, two to a row (25 Oct 2026). Each shows one figure from data the app
// already measures and opens the page that explains it. A tile with nothing to show yet says so in its
// own words rather than guessing; the seeded shell (`day == nil`) draws the design's example person.

enum NoopTodayTile: String, CaseIterable {
    case heart, effort, steps, calories, stress, bedtime, debt, workout, weight, cycle, breathe, recovery, sleep, stacks, food, rhythm

    var id: String { "tile-" + rawValue }

    var section: NoopPageSection {
        switch self {
        case .heart: .init(id: id, title: String(localized: "Heart rate now"), detail: String(localized: "Your pulse, live while your device sends it"), topic: .tiles, onByDefault: false, half: true)
        // Bedtime and Effort are Today's two default tiles: tonight's plan beside today's load.
        case .effort: .init(id: id, title: String(localized: "Strain today"), detail: String(localized: "Today's strain against your target"), topic: .tiles, half: true)
        case .steps: .init(id: id, title: String(localized: "Steps"), detail: String(localized: "Today's steps against your usual"), topic: .tiles, onByDefault: false, half: true)
        case .calories: .init(id: id, title: String(localized: "Calories"), detail: String(localized: "What the day has burned so far"), topic: .tiles, onByDefault: false, half: true)
        case .stress: .init(id: id, title: String(localized: "Stress now"), detail: String(localized: "Where the last scored hour sat"), topic: .tiles, onByDefault: false, half: true)
        case .bedtime: .init(id: id, title: String(localized: "Bedtime"), detail: String(localized: "When to be asleep to meet tonight's need"), topic: .tiles, half: true)
        case .debt: .init(id: id, title: String(localized: "Sleep debt"), detail: String(localized: "What you owe your sleep right now"), topic: .tiles, onByDefault: false, half: true)
        case .workout: .init(id: id, title: String(localized: "Next workout"), detail: String(localized: "Today's planned routine, or a rest day"), topic: .tiles, onByDefault: false, half: true)
        case .weight: .init(id: id, title: String(localized: "Body weight"), detail: String(localized: "Your latest weight and where it is heading"), topic: .tiles, onByDefault: false, half: true)
        case .cycle: .init(id: id, title: String(localized: "Cycle"), detail: String(localized: "Your phase, read from skin temperature"), topic: .tiles, onByDefault: false, half: true)
        case .breathe: .init(id: id, title: String(localized: "Breathe"), detail: String(localized: "One tap to a minute of breathing"), topic: .tiles, onByDefault: false, half: true)
        case .recovery: .init(id: id, title: String(localized: "Recovery"), detail: String(localized: "This morning's recovery, in place of the rings"), topic: .tiles, onByDefault: false, half: true)
        case .sleep: .init(id: id, title: String(localized: "Sleep"), detail: String(localized: "Last night against your need, in place of the rings"), topic: .tiles, onByDefault: false, half: true)
        case .stacks: .init(id: id, title: String(localized: "Stacks"), detail: String(localized: "What you have taken today, out of your supplements"), topic: .tiles, onByDefault: false, half: true)
        case .food: .init(id: id, title: String(localized: "Food"), detail: String(localized: "Calories left of today's goal"), topic: .tiles, onByDefault: false, half: true)
        case .rhythm: .init(id: id, title: String(localized: "Daily rhythm"), detail: String(localized: "The shape of your days, from your movement"), topic: .tiles, onByDefault: false, half: true)
        }
    }

    init?(sectionID: String) {
        guard sectionID.hasPrefix("tile-") else { return nil }
        self.init(rawValue: String(sectionID.dropFirst(5)))
    }

    var symbol: String {
        switch self {
        case .heart: "heart.fill"
        case .effort: "bolt.fill"
        case .steps: "figure.walk"
        case .calories: "flame.fill"
        case .stress: "waveform.path"
        case .bedtime: "moon.fill"
        case .debt: "hourglass"
        case .workout: "dumbbell.fill"
        case .weight: "scalemass.fill"
        case .cycle: "circle.circle.fill"
        case .breathe: "wind"
        case .recovery: "bolt.heart.fill"
        case .sleep: "moon.zzz.fill"
        case .stacks: "pills.fill"
        case .food: "fork.knife"
        case .rhythm: "sun.and.horizon.fill"
        }
    }

    var tint: (Color, Color) {
        switch self {
        case .heart: (Color(hex: 0xFF8A98), Color(hex: 0xD93A55))
        case .effort: (Color(hex: 0xFFE3A3), Color(hex: 0xE89A2E))
        case .steps: (Color(hex: 0xD4F27A), Color(hex: 0x7AA81E))
        case .calories: (Color(hex: 0xFFB56E), Color(hex: 0xE0622A))
        case .stress: (Color(hex: 0x7FE6D6), Color(hex: 0x1F9C8F))
        case .bedtime: (Color(hex: 0xB7C0FF), Color(hex: 0x5B52E0))
        case .debt: (Color(hex: 0xD2B3FF), Color(hex: 0x7B4FD6))
        case .workout: (Color(hex: 0x8FE39B), Color(hex: 0x2F9A47))
        case .weight: (Color(hex: 0x8FDCEB), Color(hex: 0x2A8FB0))
        case .cycle: (Color(hex: 0xFFA3CC), Color(hex: 0xD2468C))
        case .breathe: (Color(hex: 0x9BE7FF), Color(hex: 0x1E9BD7))
        case .recovery: (Color(hex: 0xA6F0B8), Color(hex: 0x2FA85A))
        case .sleep: (Color(hex: 0xA9C8F5), Color(hex: 0x3F78C9))
        case .stacks: (Color(hex: 0xFFCFA8), Color(hex: 0xD9743A))
        case .food: (Color(hex: 0x9FF0C4), Color(hex: 0x23A866))
        case .rhythm: (Color(hex: 0xFFC9A8), Color(hex: 0xD9743A))
        }
    }
}

/// One of Today's small tiles, reading its own figure.
struct NoopTodayTileView: View, Equatable {
    let tile: NoopTodayTile
    var navigation: NoopNavigation
    let day: NoopDayRecord?
    let liveBPM: Int?

    /// Compared by what it is given, so a pass of Today that changes nothing skips the tile: after the day
    /// load Today ran 11 times and each pass rebuilt all 16 tiles (phone log, 10 Dec 2026). What a tile
    /// reads itself (stores, settings, the minute) still redraws it.
    static func == (a: Self, b: Self) -> Bool {
        a.tile == b.tile && a.navigation === b.navigation && a.day == b.day && a.liveBPM == b.liveBPM
    }

    @Environment(Repository.self) private var repo
    @Environment(AppModel.self) private var app
    @Environment(NoopFitnessSettings.self) private var fitness
    @AppStorage(UnitPrefs.systemKey) private var unitSystemRaw = UnitSystem.metric.rawValue
    /// nil until read; until then the last reading, so Today gone back to does not blink "Log a weight".
    @State private var weightsRead: [BodyMeasurementRow]?
    @MainActor private static var lastWeights: [BodyMeasurementRow] = []
    private var weights: [BodyMeasurementRow] { weightsRead ?? Self.lastWeights }

    private var seeded: Bool { day == nil }

    /// The one sheet a marker tile opens.
    static func markerSheet(_ tile: NoopTodayTile) -> NoopMetricSheetRequest? {
        switch tile {
        case .debt: NoopMetricSheetRequest(metricID: "my-whoop:sleep_debt_min", group: "marker", peers: noopSleepTrendIDs)
        case .steps: NoopMetricSheetRequest(metricID: "my-whoop:steps", group: "marker")
        case .weight: NoopMetricSheetRequest(metricID: "apple-health:weight", group: "marker", peers: NoopFitnessBodyScreen.sheetIDs)
        default: nil
        }
    }

    @Environment(\.noopRecipe) private var recipe
    @State private var sheetOpen = false
    /// The tile grows into its sheet, and the sheet shrinks back into the tile.
    @Namespace private var zoom
    @State private var frame = NoopPushOriginBox()
    @State private var stacksOpen = false
    @State private var rhythmOpen = false
    private let stacks = NoopStacksStore.shared
    @Environment(ProfileStore.self) private var profile
    /// Today's food against the goal, for the Food tile.
    @State private var nutrition: NutritionNow.Snapshot?
    @State private var foodRevision = 0

    var body: some View {
        let _ = NoopAutoScroll.logsBodies ? Self._printChanges() : ()
        // Read again each minute, so Bedtime's countdown and the last reading's time stay true.
        NoopSectionClock(.everyMinute) { _ in pill }
            .zoomSource(id: "tile", namespace: zoom)
            .noopTracksFrame(frame)
            .sheet(isPresented: $sheetOpen) {
                NoopTodayTileSheet(tile: tile, navigation: navigation, day: day, liveBPM: liveBPM)
                    .noopFloatingSheet(height: 560, key: "tile-\(tile)")
                    .zoomDestination(id: "tile", namespace: zoom)
            }
            .sheet(isPresented: $stacksOpen) {
                NoopStacksSheet(navigation: navigation).noopSheet().zoomDestination(id: "tile", namespace: zoom)
            }
            .sheet(isPresented: $rhythmOpen) { NoopDailyRhythmScreen().noopSheet() }
            // `--noop-auto-sheet-frames` opens and closes the sheet as a tap does.
            .onReceive(NotificationCenter.default.publisher(for: NoopAutoScroll.tileSheet)) { sheetOpen = $0.object as? String == tile.rawValue }
            .noopFrontTask(id: tile == .stacks ? "\(repo.refreshSeq)|\(navigation.journalRevision)|\(stacks.items.count)" : "") {
                if tile == .stacks { await stacks.reload(repo: repo) }
            }
            .noopFrontTask(id: tile == .food ? "\(repo.refreshSeq)|\(foodRevision)" : "") {
                guard tile == .food, !seeded else { return }
                nutrition = await NutritionNow.snapshot(repo: repo, profile: profile)
            }
            .onReceive(NotificationCenter.default.publisher(for: FoodLog.didChange)) { _ in
                if tile == .food { foodRevision += 1 }
            }
            .noopFrontTask(id: tile == .weight ? "\(repo.refreshSeq)|\(repo.bodySeq)" : "") {
                guard tile == .weight, !seeded else { return }
                let fresh = await Self.weights(repo: repo)
                Self.lastWeights = fresh
                weightsRead = fresh
            }
    }

    /// Every weigh-in, the oldest first. Apple Health's count too, as on Fitness › Body and the Trends weight marker.
    static func weights(repo: Repository) async -> [BodyMeasurementRow] {
        guard let store = await repo.storeHandle() else { return [] }
        let logged = (try? await store.bodyMeasurements(deviceId: repo.deviceId)) ?? []
        return await NoopFitnessBodyScreen.mergingHealth(logged, store: store).filter { $0.kind == .weight }.sorted { $0.ts < $1.ts }
    }

    /// The last 30 days' change, on the wearer's scale; nil from a single weigh-in.
    static func weightChange(_ weights: [BodyMeasurementRow], units: UnitSystem) -> Double? {
        guard let latest = weights.last, let then = weights.last(where: { $0.ts <= latest.ts - 30 * 86_400 }) ?? weights.first, then.ts < latest.ts else { return nil }
        return (latest.value - then.value) * (units == .imperial ? 2.20462 : 1)
    }

    /// The day's steps, and the wearer's usual day: the middle of the two weeks before it.
    static func steps(on key: String, days: [DailyMetric]) -> (count: Int?, usual: Int?) {
        let recent = days.filter { $0.day < key }.suffix(14).compactMap(\.steps).filter { $0 > 0 }.sorted()
        return (days.last { $0.day == key }?.steps, recent.count < 3 ? nil : recent[recent.count / 2])
    }

    private var pill: some View {
        let face = face
        return NoopSlotPill(symbol: tile.symbol, tint: face.tint ?? tile.tint, title: face.title, subtitle: face.subtitle,
                     accessory: face.accessory, accessibility: "\(tile.section.title), \(face.title), \(face.subtitle)",
                     beat: face.beat, dimmed: face.title == "—", glow: face.glow, score: face.score, name: tile.section.title, ends: face.ends) {
            NoopHaptics.play(.tick)
            // A tile that opens a page: the page grows out of the tile.
            navigation.pushOriginFrame = frame.frame
            switch tile {
            case .recovery:
                navigation.scoreDayOffset = navigation.todayDayOffset
                navigation.push(.recovery)
            case .sleep:
                navigation.selectedRestDay = min(navigation.todayDayOffset, NoopRestRecord.olderDays)
                navigation.push(.rest)
            case .stacks: stacksOpen = true
            case .food: navigation.push(.nutrition)
            case .cycle: navigation.push(.cycle)
            case .rhythm: rhythmOpen = true
            // A marker opens its one sheet, the same from every place.
            case .debt, .steps, .weight:
                navigation.pushOriginFrame = nil
                navigation.metricSheet = Self.markerSheet(tile)
            default: sheetOpen = true
            }
        }
    }

    private struct Face {
        var title: String
        var subtitle: String
        var accessory: NoopSlotPill.Accessory = .chevron
        var tint: (Color, Color)? = nil
        var beat: Int? = nil
        var glow = false
        var score: Color? = nil
        var ends: NoopOutlineReach.Ends? = nil
    }

    private var face: Face {
        switch tile {
        case .heart: heartFace
        case .effort: effortFace
        case .steps: stepsFace
        case .calories: caloriesFace
        case .stress: stressFace
        case .bedtime: bedtimeFace
        case .debt: debtFace
        case .workout: workoutFace
        case .weight: weightFace
        case .cycle: cycleFace
        case .breathe: Face(title: String(localized: "Breathe"), subtitle: String(localized: "One minute"))
        case .recovery: recoveryFace
        case .sleep: sleepFace
        case .stacks: stacksFace
        case .food: foodFace
        case .rhythm: Face(title: String(localized: "Daily rhythm"), subtitle: String(localized: "Your days' shape"))
        }
    }

    // MARK: Faces

    private func scoreColor(_ kind: NoopHeroScore.Kind, _ value: Double) -> Color {
        recipe?.score(kind, value) ?? NoopHeroFamily.outline.dayColor(kind, value)
    }

    private var heartFace: Face {
        if seeded { return Face(title: String(localized: "64 bpm"), subtitle: String(localized: "Heart rate"), accessory: .live, beat: 64) }
        if let liveBPM, liveBPM > 0 {
            // From the Fitbit when no strap is connected (Fitbit step 6b).
            let subtitle = FitbitLiveLink.shared.streaming ? String(localized: "Fitbit heart rate") : String(localized: "Heart rate")
            return Face(title: String(localized: "\(liveBPM) bpm"), subtitle: subtitle, accessory: .live, beat: liveBPM)
        }
        if let last = day?.dayHRPoints.last {
            let at = Date(timeIntervalSince1970: TimeInterval(last.ts))
            return Face(title: String(localized: "\(Int(last.bpm.rounded())) bpm"), subtitle: String(localized: "At \(Self.time.string(from: at))", comment: "Time of the last heart-rate reading"))
        }
        // While the day is read there is no telling whether the strap is on.
        guard day?.loaded == true else { return Face(title: "—", subtitle: String(localized: "Heart rate")) }
        return Face(title: "—", subtitle: String(localized: "Not live"))
    }

    private var effortFace: Face {
        let rings = seeded ? NoopAct2Screens.demoRings : (day?.rings ?? NoopRingValues())
        guard let strain = rings.strain else { return Face(title: "—", subtitle: String(localized: "Strain today")) }
        guard let target = rings.strainTarget else {
            return Face(title: noopStrainShort(strain), subtitle: String(localized: "Strain today"), accessory: .progress(strain / 100),
                        score: scoreColor(.strain, strain), ends: .init(high: noopEffortScale == .whoop ? "21" : "100"))
        }
        let low = noopStrainShort(target.lowerBound * 100), high = noopStrainShort(target.upperBound * 100)
        let line = strain >= target.lowerBound * 100 && strain <= target.upperBound * 100 ? "On target"
            : strain < target.lowerBound * 100 ? String(localized: "Target \(low)–\(high)") : String(localized: "Past target")
        return Face(title: noopStrainShort(strain), subtitle: line, accessory: .target(strain / 100, target),
                    score: scoreColor(.strain, strain), ends: .init(high: noopEffortScale == .whoop ? "21" : "100"))
    }

    private var recoveryFace: Face {
        let rings = seeded ? NoopAct2Screens.demoRings : (day?.rings ?? NoopRingValues())
        guard let recovery = rings.recovery else { return Face(title: "—", subtitle: String(localized: "Recovery")) }
        return Face(title: String(localized: "\(Int(recovery.rounded()))%"), subtitle: String(localized: "Recovery"), accessory: .progress(recovery / 100),
                    score: scoreColor(.recovery, recovery), ends: .init(high: "100"))
    }

    private var sleepFace: Face {
        let rings = seeded ? NoopAct2Screens.demoRings : (day?.rings ?? NoopRingValues())
        guard let minutes = rings.sleepMinutes else { return Face(title: "—", subtitle: String(localized: "Sleep")) }
        // Where a tile has its name above it, the line under the figure is the night's need.
        if recipe?.titles == .page, let need = seeded ? 480 : day?.rest.current.map({ day!.rest.needMin(of: $0) }), need > 0 {
            let whole = Int(need.rounded())
            return Face(title: Self.duration(minutes), subtitle: String(localized: "Need \(Self.duration(need))", comment: "Under last night's sleep on a small tile: how long the wearer needed"),
                        accessory: .progress(rings.sleep ?? 0), ends: .init(high: String(format: "%d:%02d", whole / 60, whole % 60)))
        }
        return Face(title: Self.duration(minutes), subtitle: String(localized: "Sleep"), accessory: .progress(rings.sleep ?? 0))
    }

    private var stacksFace: Face {
        guard !stacks.items.isEmpty else { return Face(title: String(localized: "Stacks"), subtitle: String(localized: "Tap to add")) }
        guard stacks.loaded else { return Face(title: "—", subtitle: String(localized: "Stacks")) }
        let taken = stacks.takenCount
        return Face(title: String(localized: "\(taken) of \(stacks.items.count)"), subtitle: String(localized: "Stacks"),
                    accessory: .progress(Double(taken) / Double(stacks.items.count)), ends: .init(high: stacks.items.count.formatted()))
    }

    private var foodFace: Face {
        if seeded { return Face(title: String(localized: "1,240 kcal"), subtitle: String(localized: "left today"), accessory: .progress(0.45)) }
        guard let n = nutrition else { return Face(title: "—", subtitle: String(localized: "Food")) }
        let left = n.kcalLeft
        if left < 0 {
            return Face(title: String(localized: "\(Int((-left).rounded()).formatted()) kcal"), subtitle: String(localized: "over goal"),
                        accessory: .progress(1), tint: (Color(hex: 0xFFD08A), Color(hex: 0xD98A1E)))
        }
        return Face(title: String(localized: "\(Int(left.rounded()).formatted()) kcal"), subtitle: String(localized: "left today"),
                    accessory: .progress(n.fraction))
    }

    private var stepsFace: Face {
        if seeded { return Face(title: "6,240", subtitle: String(localized: "Steps"), accessory: .progress(6240 / 7600)) }
        // Today is the present sleep cycle, the day the rings read (`NoopCycleDay`).
        let back = navigation.todayDayOffset == 0 ? (day?.cycleShift ?? 0) : navigation.todayDayOffset
        let today = Repository.localDayKey(Date().addingTimeInterval(-86_400 * Double(back)))
        let read = Self.steps(on: today, days: repo.days)
        guard let steps = read.count else { return Face(title: "—", subtitle: String(localized: "Steps today")) }
        guard let usual = read.usual else { return Face(title: steps.formatted(), subtitle: String(localized: "Steps today")) }
        // The ring closes at your usual day: the middle of the last two weeks.
        return Face(title: steps.formatted(), subtitle: String(localized: "Steps"),
                    accessory: .progress(Double(steps) / Double(max(1, usual))), ends: .init(high: usual.formatted()))
    }

    private var caloriesFace: Face {
        if seeded { return Face(title: "1,420", subtitle: String(localized: "kcal so far")) }
        guard let burned = day?.energy?.totalBurnedSoFar else { return Face(title: "—", subtitle: String(localized: "kcal today")) }
        return Face(title: Int(burned.rounded()).formatted(), subtitle: navigation.todayDayOffset > 0 ? "kcal" : "kcal so far")
    }

    private var stressFace: Face {
        let level: Double? = seeded ? 0.6 : day?.stressLevel
        guard let level else { return Face(title: "—", subtitle: String(localized: "Stress now")) }
        let step = NoopDayRecord.stressStep(level)
        return Face(title: NoopDayRecord.stressNames[step], subtitle: String(localized: "Stress now"), tint: NoopTodayTileSheet.stressTints[step])
    }

    private var bedtimeFace: Face {
        guard let plan = NoopTodayTileSheet.bedtimePlan(day: day) else { return Face(title: "—", subtitle: String(localized: "After a night")) }
        return bedFace(minuteOfDay: plan.bed)
    }

    /// Bedtime's face: the time, and in the last ninety minutes before it a countdown that lights up.
    private func bedFace(minuteOfDay bed: Int) -> Face {
        let clock = Calendar.current.date(bySettingHour: bed / 60, minute: bed % 60, second: 0, of: Date()) ?? Date()
        let title = Self.time.string(from: clock)
        let now = Self.minuteOfDay(Date())
        let until = ((bed - now) % 1440 + 1440) % 1440
        if until <= 90, until > 0 { return Face(title: title, subtitle: String(localized: "In \(Self.duration(Double(until)))"), glow: true) }
        if until == 0 || until > 1440 - 120 { return Face(title: title, subtitle: String(localized: "Time for bed"), glow: true) }
        return Face(title: title, subtitle: String(localized: "Bedtime"))
    }

    private var debtFace: Face {
        if seeded { return Face(title: String(localized: "1h 20m"), subtitle: String(localized: "tile.sleepDebt", defaultValue: "Sleep debt", comment: "Short label under the sleep debt figure on a Today tile; keep to about 11 letters")) }
        guard let debt = day?.rest.debt.last?.minutes else { return Face(title: "—", subtitle: String(localized: "tile.sleepDebt", defaultValue: "Sleep debt", comment: "Short label under the sleep debt figure on a Today tile; keep to about 11 letters")) }
        if debt < 10 { return Face(title: String(localized: "None"), subtitle: String(localized: "tile.sleepDebt", defaultValue: "Sleep debt", comment: "Short label under the sleep debt figure on a Today tile; keep to about 11 letters")) }
        return Face(title: Self.duration(debt), subtitle: String(localized: "tile.sleepDebt", defaultValue: "Sleep debt", comment: "Short label under the sleep debt figure on a Today tile; keep to about 11 letters"))
    }

    private var workoutFace: Face {
        if seeded { return Face(title: String(localized: "Upper body"), subtitle: String(localized: "Today")) }
        let cycleDay = NoopCycleDay.date(NoopCycleDay.today(repo)) ?? Date()
        if let plan = fitness.plans(on: cycleDay).first { return Face(title: plan.routineName, subtitle: String(localized: "Today")) }
        return Face(title: String(localized: "Rest day"), subtitle: String(localized: "No plan today"))
    }

    private var weightFace: Face {
        let units = UnitSystem(rawValue: unitSystemRaw) ?? .metric
        if seeded { return Face(title: UnitFormatter.massFromKilograms(78.4, system: units), subtitle: String(localized: "−0.6 in 30d")) }
        guard let latest = weights.last else { return Face(title: "—", subtitle: String(localized: "Log a weight")) }
        let title = UnitFormatter.massFromKilograms(latest.value, system: units)
        guard let shown = Self.weightChange(weights, units: units) else { return Face(title: title, subtitle: String(localized: "Body weight")) }
        let sign = shown > 0.05 ? "+" : shown < -0.05 ? "−" : "±"
        return Face(title: title, subtitle: String(localized: "\(sign)\(String(format: "%.1f", locale: AppLanguage.activeLocale, abs(shown))) in 30d", comment: "Weight change over the last 30 days, e.g. +0.4 in 30d"))
    }

    /// The phase in a word over the cycle day, from the periods you logged (`AppModel.cycleStatus`).
    private var cycleFace: Face {
        if seeded { return Face(title: NoopCycleText.phaseShort(.follicular), subtitle: String(localized: "Day \(9)")) }
        guard let status = app.cycleStatus, let day = status.cycleDay else {
            return Face(title: "—", subtitle: String(localized: "Log your period"))
        }
        let title = status.phase.map(NoopCycleText.phaseShort) ?? String(localized: "Day \(day)")
        return Face(title: title, subtitle: status.phase == nil ? String(localized: "Cycle") : String(localized: "Day \(day)"))
    }

    // MARK: Formatting

    private static func minuteOfDay(_ date: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    private static func duration(_ minutes: Double) -> String {
        NoopDurationText.short(minutes: Int(minutes.rounded()))
    }

    private static let time: DateFormatter = {
        let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("jj:mm"); return f
    }()
}
