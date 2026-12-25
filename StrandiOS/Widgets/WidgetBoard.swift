#if os(iOS) && DEBUG
import SwiftUI
import WidgetKit

/// Debug-only: `--noop-widget-board [sample|first-day|empty|live|lock] [accented]` renders every panel widget at
/// its real sizes inside the app, so each state can be checked in one screenshot instead of one trip through
/// the widget gallery per size. `live` reads what the app last published to the App Group. The views are the
/// extension's own (compiled into Debug app builds only), drawn on the surface WidgetKit would put behind them.
struct WidgetBoard: View {
    static var requested: WidgetBoard? {
        let args = CommandLine.arguments
        guard let flag = args.firstIndex(of: "--noop-widget-board") else { return nil }
        let state = args.indices.contains(flag + 1) ? args[flag + 1] : "sample"
        return WidgetBoard(state: state, accented: args.contains("accented"))
    }

    let state: String
    let accented: Bool

    private var panels: WidgetPanels? {
        switch state {
        case "first-day": PanelSamples.firstDay
        case "empty": nil
        case "live": WidgetPanels.load()
        default: { var p = PanelSamples.panels; p.nutrition = .init(goal: 2_410, eaten: 1_170, protein: 74, proteinGoal: 122); return p }()
        }
    }

    private var entry: PanelsEntry { PanelsEntry(date: Date(), panels: panels) }

    /// The Lock Screen scores read the main snapshot: sample figures, nothing, or what the app published.
    private var scoreSnap: WidgetSnapshot {
        switch state {
        case "empty", "first-day": return WidgetSnapshot(recovery: nil, bpm: nil, batteryPct: nil, bonded: false, updated: .distantPast)
        case "live": return WidgetSnapshot.load() ?? WidgetSnapshot(recovery: nil, bpm: nil, batteryPct: nil, bonded: false, updated: .distantPast)
        default:
            var s = WidgetSnapshot(recovery: 75, bpm: 61, batteryPct: 64, bonded: true, updated: Date(),
                                   effort: 59, rest: 84, hrv: 62, restingHr: 52, restingHrWeek: [51, 54, 50, 53, 52, 50, 52],
                                   effortDisplay: "12.3", effortWhoop: true)
            s.stressSeries = [StressPoint(ts: Int64(Date().timeIntervalSince1970), level: 1.4)]
            s.stressDay = WidgetSnapshot.localDayNumber(Date())
            return s
        }
    }
    private var mode: WidgetRenderingMode { accented ? .accented : .fullColor }

    // The sizes this simulator's Home Screen gives each family (iPhone 17 Pro).
    private let small = CGSize(width: 164, height: 164)
    private let medium = CGSize(width: 350, height: 164)

    var body: some View {
        if state == "session" { sessionBoard } else if state == "lock" { lockBoard } else { board }
    }

    private var board: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("\(state)\(accented ? " · accented" : "")")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                row(PanelInk.night) { SleepWidgetView(familyOverride: $0, renderingOverride: mode, entry: entry) }
                row(PanelInk.blue) { StepsWidgetView(familyOverride: $0, renderingOverride: mode, entry: entry) }
                row(PanelInk.blue) { VitalsWidgetView(familyOverride: $0, renderingOverride: mode, entry: entry) }
                row(PanelInk.blush) { WeightWidgetView(familyOverride: $0, renderingOverride: mode, entry: entry) }
                row(PanelInk.volt) { WorkoutsWidgetView(familyOverride: $0, renderingOverride: mode, entry: entry) }
                row(PanelInk.blueLight) { TrainWidgetView(familyOverride: $0, entry: entry) }
                row(PanelInk.volt) { ConsistencyWidgetView(familyOverride: $0, renderingOverride: mode, entry: entry) }
                row(PanelInk.warm) { GoalWidgetView(familyOverride: $0, renderingOverride: mode, entry: entry) }
                row(PanelInk.green) { FoodWidgetView(familyOverride: $0, renderingOverride: mode, entry: entry) }
                row(PanelInk.warm) { StacksWidgetView(familyOverride: $0, entry: entry) }
                row(TallyWidgetView.tint) { TallyWidgetView(familyOverride: $0, renderingOverride: mode, entry: entry) }
                tile(CGSize(width: 350, height: 368), tint: TallyWidgetView.tint) {
                    TallyWidgetView(familyOverride: .systemLarge, renderingOverride: mode, entry: entry)
                }
                soberBoard
                Text("Lift banner").font(.caption.monospaced()).foregroundStyle(.secondary)
                ForEach(Array(Self.liftStates.enumerated()), id: \.offset) { _, state in
                    LiftBanner().lockScreen(state)
                        .frame(width: 370)
                        .background(Color(hex: "#0A0C0B"), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .environment(\.colorScheme, .dark)
                }
                Text("Lock Screen").font(.caption.monospaced()).foregroundStyle(.secondary)
                lockRow { SleepWidgetView(familyOverride: $0, renderingOverride: .vibrant, entry: entry) }
                lockRow { StepsWidgetView(familyOverride: $0, renderingOverride: .vibrant, entry: entry) }
                lockRow { GoalWidgetView(familyOverride: $0, renderingOverride: .vibrant, entry: entry) }
                lockRow { FoodWidgetView(familyOverride: $0, renderingOverride: .vibrant, entry: entry) }
                lockRow { TallyWidgetView(familyOverride: $0, renderingOverride: .vibrant, entry: entry) }
                lockRow { WorkoutsWidgetView(familyOverride: $0, renderingOverride: .vibrant, entry: entry) }
                ForEach(Array(LockScore.allCases.enumerated()), id: \.offset) { _, score in
                    lockRow { LockScoreView(familyOverride: $0, renderingOverride: .vibrant, score: score, snap: scoreSnap, date: Date()) }
                }
            }
            .padding(16)
        }
        .background(accented ? Color(hex: "#1B2A3A") : Color(hex: "#3A3632"))
    }

    /// Sober's dial at 12 days, in its first hours, past a year with its name, and as an empty ring: locked, then hidden by iOS.
    private var soberBoard: some View {
        let now = Date(), at = Int(now.timeIntervalSince1970)
        func since(_ seconds: Int, _ steps: [(Int, String)], title: String? = nil) -> SoberEntry {
            let start = at - seconds
            return SoberEntry(date: now, outside: SoberOutside(counter: .init(since: start, steps: steps.map {
                .init(days: $0.0, at: start + $0.0 * 86_400, name: $0.1)
            }, title: title)))
        }
        let entries = [since(12 * 86_400 + 3_600, [(7, "7 days"), (14, "14 days")]), since(5 * 3_600, [(1, "1 day")]),
                       since(400 * 86_400, [(365, "1 year"), (730, "2 years")], title: "Alcohol"),
                       SoberEntry(date: now, outside: SoberOutside(locked: true))]
        return VStack(alignment: .leading, spacing: 14) {
            ForEach(entries.indices, id: \.self) { i in row(SoberWidgetView.tint) { SoberWidgetView(familyOverride: $0, entry: entries[i]) } }
            row(SoberWidgetView.tint) { SoberWidgetView(familyOverride: $0, entry: entries[0]).redacted(reason: .privacy) }
            HStack(spacing: 10) {
                ForEach(entries.indices, id: \.self) { i in
                    SoberWidgetView(familyOverride: .accessoryCircular, entry: entries[i]).frame(width: 72, height: 72)
                }
                SoberMomentView().frame(width: 72, height: 72)
            }
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
        }
    }

    /// `--noop-widget-board lock`: the Lock Screen scores alone, sample figures then empty.
    private var lockBoard: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(LockScore.allCases.enumerated()), id: \.offset) { _, score in
                lockRow { LockScoreView(familyOverride: $0, renderingOverride: .vibrant, score: score, snap: scoreSnap, date: Date()) }
            }
            lockRow { LockScoreView(familyOverride: $0, renderingOverride: .vibrant, score: .strain,
                                    snap: WidgetSnapshot(recovery: nil, bpm: nil, batteryPct: nil, bonded: false, updated: .distantPast),
                                    date: Date()) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(hex: "#3A3632"))
    }

    /// The lift banner's three faces: the first set (nothing done yet), a running rest, and paused.
    static var liftStates: [LiftActivityAttributes.ContentState] {
        let now = Date()
        let start = now.addingTimeInterval(-188)
        return [
            // A set being worked: set 2 of 4, one done.
            .init(isResting: false, programName: "Full body A", exercise: "Bulgarian Split Squat", status: "Set 2",
                  detail: "– kg × 10", setsDone: 5, setsPlanned: 19, bpm: 71,
                  stageStartedAt: now.addingTimeInterval(-3), restEndsAt: nil,
                  trackExercise: "Bulgarian Split Squat", trackSet: 2, trackSetCount: 4, trackSetsDone: 1,
                  trackDetail: "– kg × 10", sessionStartedAt: start, allDone: false),
            // Resting, the next set on another exercise.
            .init(isResting: true, programName: "Full body A", exercise: "Bulgarian Split Squat",
                  status: "Resting after set 4", detail: "– kg × 10", setsDone: 8, setsPlanned: 19, bpm: 69,
                  stageStartedAt: now.addingTimeInterval(-20), restEndsAt: now.addingTimeInterval(100),
                  trackExercise: "Pike Push Up", trackSet: 1, trackSetCount: 3, trackSetsDone: 0,
                  trackDetail: "– kg × 10", sessionStartedAt: start, allDone: false),
            // A plank, counting down to its time.
            .init(isResting: false, programName: "Full body A", exercise: "Plank", status: "Set 1",
                  detail: nil, setsDone: 9, setsPlanned: 19, bpm: 74,
                  stageStartedAt: now.addingTimeInterval(-8), restEndsAt: nil,
                  trackExercise: "Plank", trackSet: 1, trackSetCount: 3, trackSetsDone: 0, trackDetail: "0:45 hold",
                  holdEndsAt: now.addingTimeInterval(37), sessionStartedAt: start, allDone: false),
            // Ready for the next set.
            .init(isResting: true, isReady: true, programName: "Full body A", exercise: "Pike Push Up",
                  status: "Ready for the next set", detail: "– kg × 10", setsDone: 10, setsPlanned: 19,
                  stageStartedAt: now.addingTimeInterval(-90), restEndsAt: now.addingTimeInterval(-5),
                  trackExercise: "Pike Push Up", trackSet: 2, trackSetCount: 3, trackSetsDone: 1,
                  trackDetail: "– kg × 10", sessionStartedAt: start, allDone: false),
            // Every set done.
            .init(isResting: true, isReady: true, programName: "Full body A", exercise: "Pike Push Up",
                  status: "All sets done", detail: nil, setsDone: 19, setsPlanned: 19, bpm: 88,
                  stageStartedAt: now.addingTimeInterval(-10), restEndsAt: now,
                  trackExercise: "Pike Push Up", trackSet: 3, trackSetCount: 3, trackSetsDone: 3,
                  sessionStartedAt: start, allDone: true),
            // Paused, a long name.
            .init(isResting: true, isPaused: true, programName: "Full body A", exercise: "Seated Machine Chest Press (Hammer Strength)",
                  status: "Paused · set 2", detail: "60 kg × 8", setsDone: 5, setsPlanned: 19,
                  stageStartedAt: now, restEndsAt: now.addingTimeInterval(60), heldClockSeconds: 61,
                  trackExercise: "Seated Machine Chest Press (Hammer Strength)", trackSet: 2, trackSetCount: 4,
                  trackSetsDone: 1, trackDetail: "60 kg × 8", heldSessionSeconds: 1_312, allDone: false),
        ]
    }

    // MARK: Session banner (`--noop-widget-board session`)

    /// Every kind of sport's banner, then the worst cases: no strap, paused for hours, a long name, a goal, a
    /// long swim and a long ride. Each as the Lock Screen draws it, the island's compact pill and its expanded bottom.
    private var sessionBoard: some View {
        let b = SessionBanner()
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(Self.sessionSamples.enumerated()), id: \.offset) { _, sample in
                    Text(sample.note).font(.caption.monospaced()).foregroundStyle(.secondary)
                    b.lockScreen(sample.workout, pulse: sample.pulse)
                        .frame(width: 370)
                        .background(Color(hex: "#0A0D0D").opacity(0.86),
                                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    HStack(spacing: 0) {
                        b.compactLeading(sample.workout)
                        Spacer(minLength: 110)
                        b.compactTrailing(sample.workout, pulse: sample.pulse)
                    }
                    .padding(.horizontal, 12)
                    .frame(width: 250, height: 37)
                    .background(.black, in: Capsule())
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            b.heartFigure(sample.pulse, size: 16)
                            Spacer(minLength: 8)
                            b.expandedCorner(sample.workout, pulse: sample.pulse)
                        }
                        b.expanded(sample.workout)
                    }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .frame(width: 370)
                        .background(.black, in: RoundedRectangle(cornerRadius: 40, style: .continuous))
                }
            }
            .environment(\.colorScheme, .dark)
            .padding(16)
        }
        .background(Color(hex: "#3A3632"))
    }

    struct SessionSample {
        let note: String
        let workout: NOOPActivityAttributes.Workout
        let pulse: SessionBanner.Pulse
    }

    static var sessionSamples: [SessionSample] {
        typealias W = NOOPActivityAttributes.Workout
        let now = Date()
        let z3 = Color(.sRGB, red: 46 / 255, green: 204 / 255, blue: 128 / 255, opacity: 1)
        let z4 = Color(.sRGB, red: 242 / 255, green: 180 / 255, blue: 92 / 255, opacity: 1)
        let mint = Color(.sRGB, red: 120 / 255, green: 214 / 255, blue: 196 / 255, opacity: 1)
        let grey = Color(.sRGB, red: 127 / 255, green: 138 / 255, blue: 133 / 255, opacity: 1)
        let live = SessionBanner.Pulse(bpm: 152, zoneText: "Zone 3 · steady", zoneInk: z3, tone: z3)
        let hard = SessionBanner.Pulse(bpm: 171, zoneText: "Zone 4", zoneInk: z4, tone: z4)
        let calm = SessionBanner.Pulse(bpm: 74, zoneText: "Resting", zoneInk: mint, tone: mint)
        let none = SessionBanner.Pulse(bpm: nil, zoneText: "No reading", zoneInk: grey, tone: grey)
        func w(_ sport: String, _ symbol: String, _ kind: W.Kind, mins: Double, paused: Int? = nil) -> W {
            W(sport: sport, symbol: symbol, clockStart: now.addingTimeInterval(-mins * 60), pausedElapsed: paused,
              kind: kind)
        }
        var run = w("Running", "figure.run", .foot, mins: 24.2); run.meters = 4_250; run.secPerKm = 342
        run.avgBpm = 148; run.strain = 9.4
        var walk = w("Walking", "figure.walk", .foot, mins: 0.1)
        var ride = w("Cycling", "figure.outdoor.cycle", .glide, mins: 72); ride.meters = 28_430; ride.secPerKm = 152
        var swim = w("Open-water swim", "figure.open.water.swim", .swim, mins: 31); swim.meters = 1_340; swim.secPerKm = 1_150
        var row = w("Rowing", "figure.rower", .paddle, mins: 18); row.meters = 3_810; row.secPerKm = 252
        var tread = w("Treadmill run", "figure.run.treadmill", .steady, mins: 32); tread.avgBpm = 151; tread.strain = 11.2
        var hiit = w("HIIT", "figure.highintensity.intervaltraining", .burst, mins: 21); hiit.strain = 13.6; hiit.peakBpm = 184
        var lift = w("Weightlifting", "figure.strengthtraining.traditional", .strength, mins: 48); lift.strain = 7.1; lift.peakBpm = 158
        var yoga = w("Yoga", "figure.yoga", .calm, mins: 37); yoga.avgBpm = 78
        // Worst cases.
        var longName = w("Stand-up paddleboard", "figure.mixed.cardio", .paddle, mins: 0, paused: 3 * 3600 + 12 * 60 + 45)
        longName.meters = 123_450; longName.secPerKm = 3_400
        var goal = w("Running", "figure.run", .foot, mins: 31); goal.meters = 2_410; goal.secPerKm = 371
        goal.goalFraction = 0.48; goal.goalLabel = "2.4 of 5 km"; goal.goalReached = false
        var reached = w("Indoor cycle", "figure.indoor.cycle", .steady, mins: 46); reached.goalSeconds = 2_700
        reached.goalLabel = "of 45:00"; reached.goalReached = true; reached.avgBpm = 139; reached.strain = 10.0
        var farRide = w("Mountain biking", "figure.outdoor.cycle", .glide, mins: 312); farRide.meters = 187_620; farRide.secPerKm = 99
        let old = W(sport: "Running", symbol: "figure.run", clockStart: now.addingTimeInterval(-600), pausedElapsed: nil)
        walk.meters = 0
        return [
            .init(note: "foot · run", workout: run, pulse: live),
            .init(note: "foot · first seconds, no fix yet", workout: walk, pulse: calm),
            .init(note: "glide · ride", workout: ride, pulse: live),
            .init(note: "swim · open water", workout: swim, pulse: live),
            .init(note: "paddle · row", workout: row, pulse: hard),
            .init(note: "steady · treadmill", workout: tread, pulse: live),
            .init(note: "burst · HIIT", workout: hiit, pulse: hard),
            .init(note: "strength · weights", workout: lift, pulse: live),
            .init(note: "calm · yoga", workout: yoga, pulse: calm),
            .init(note: "worst · long name, paused 3 h, no strap", workout: longName, pulse: none),
            .init(note: "goal · distance, half way", workout: goal, pulse: live),
            .init(note: "goal · reached", workout: reached, pulse: live),
            .init(note: "worst · 187 km ride, 5 h", workout: farRide, pulse: hard),
            .init(note: "older build · no kind, no figures", workout: old, pulse: live),
        ]
    }

    private func tile<V: View>(_ size: CGSize, tint: Color, @ViewBuilder _ view: () -> V) -> some View {
        ZStack {
            if !accented { PanelSurface(tint: tint) } else { Color.white.opacity(0.12) }
            view()
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
        .foregroundStyle(accented ? Color.white : Color.primary)
    }

    private func row<V: View>(_ tint: Color, @ViewBuilder _ view: @escaping (WidgetFamily) -> V) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            tile(medium, tint: tint) { view(.systemMedium) }
            HStack(spacing: 12) {
                tile(small, tint: tint) { view(.systemSmall) }
                if accented { tile(small, tint: tint) { view(.systemSmall) } }
            }
        }
    }

    private func lockRow<V: View>(@ViewBuilder _ view: @escaping (WidgetFamily) -> V) -> some View {
        HStack(spacing: 10) {
            view(.accessoryCircular).frame(width: 72, height: 72)
            view(.accessoryRectangular).frame(width: 170, height: 72)
            view(.accessoryInline).frame(width: 110, height: 26).lineLimit(1)
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }
}
#endif
