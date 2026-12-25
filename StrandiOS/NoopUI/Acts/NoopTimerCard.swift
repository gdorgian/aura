import SwiftUI

/// Today's timer section: a few one-tap lengths, the last custom one, and a dial for any other; while it runs, the
/// time left inside a ring that empties, the card filling from the left as time passes, pause in the ring, a minute
/// more and stop. A nap runs in the night colour, any other timer in aqua. It shows in Aura's banner on the Lock
/// Screen and in the Dynamic Island, and at the end the strap buzzes and a notification arrives (`AuraTimer`).
struct NoopTimerCard: View {
    private let timer = AuraTimer.shared
    @State private var choosing = false
    @State private var minutes = 15
    /// The last length started from the dial; offered as its own chip until a preset covers it.
    @AppStorage("noop.timer.lastCustom") private var lastCustom = 0
    /// The wearer's own rounds, kept for next time.
    @State private var choosingRounds = false
    @AppStorage("noop.timer.rounds.work") private var roundsWork = 40
    @AppStorage("noop.timer.rounds.rest") private var roundsRest = 20
    @AppStorage("noop.timer.rounds.count") private var roundsCount = 8
    /// The race plan being looked at, and its target for the whole of it in seconds.
    @State private var racing: Race?
    @State private var target = 0
    @State private var filling = false

    private static let presets: [Int] = [5, 10]
    private static let napMinutes = 20
    /// One turn of the dial.
    static let hour = 60
    /// The length a preset's ring is full at.
    private static let scale = 30

    static var napLabel: String { String(localized: "Nap") }
    private static var timerLabel: String { String(localized: "Timer") }

    var body: some View {
        // One container for both states, so the full screen stays up when the timer ends or is stopped from it.
        VStack(spacing: 0) { card }
            .fullScreenCover(isPresented: $filling) { NoopTimerFullScreen() }
    }

    @ViewBuilder
    private var card: some View {
        if let s = timer.state {
            NoopSectionClock(.periodic(from: .now, by: 1)) { context in
                running(s, now: context.date)
            }
            .sensoryFeedback(.success, trigger: s.isDone) { _, done in done }
        } else {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                header(tone: NoopHTMLColor.aqua, title: Self.timerLabel, trailing: nil)
                if choosing { custom } else if choosingRounds { roundsEditor } else if let racing { raceEditor(racing) } else { idle }
            }
            .modifier(NoopToneCard(tone: NoopHTMLColor.aqua, strength: 0.10))
            .animation(NoopMotion.reveal, value: choosing)
            .animation(NoopMotion.reveal, value: choosingRounds)
            .animation(NoopMotion.reveal, value: racing)
        }
    }

    // MARK: Idle

    private var idle: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            minutePresets
            // Work and rest rounds; the strap buzzes once as each rest starts and three times as each round starts.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: NoopSpace.s) { tabataChip; minuteChip; ownChip }
                VStack(alignment: .leading, spacing: NoopSpace.s) {
                    HStack(spacing: NoopSpace.s) { tabataChip; minuteChip }
                    ownChip
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: NoopSpace.s) { raceChips }
                VStack(alignment: .leading, spacing: NoopSpace.s) { raceChips }
            }
        }
    }

    private var raceChips: some View {
        ForEach(Race.allCases, id: \.self) { race in
            NoopChip(title: race.title, systemImage: race.symbol, isOn: false) {
                NoopHaptics.play(.tick)
                target = race.steps.reduce(0) { $0 + $1.seconds }
                racing = race
            }
            .accessibilityHint(race.line)
        }
    }

    /// The two race plans, in plain words. The times are a middle-of-the-field pace; the wearer sets their own total.
    enum Race: CaseIterable {
        case stations, triathlon

        var title: String {
            self == .stations ? String(localized: "8 runs, 8 stations") : String(localized: "Swim, ride, run")
        }
        var line: String {
            self == .stations ? String(localized: "8 runs of 1 km with a station after each.")
                : String(localized: "750 m in the water, 20 km on the bike and 5 km on foot, with two changes.")
        }
        var symbol: String { self == .stations ? "figure.cross.training" : "figure.open.water.swim" }

        var steps: [AuraTimer.Step] {
            switch self {
            case .stations:
                let stations: [(String, Int)] = [
                    (String(localized: "Ski machine 1,000 m"), 285), (String(localized: "Sled push 50 m"), 180),
                    (String(localized: "Sled pull 50 m"), 270), (String(localized: "Burpee broad jumps 80 m"), 330),
                    (String(localized: "Rowing 1,000 m"), 295), (String(localized: "Farmer's carry 200 m"), 135),
                    (String(localized: "Sandbag lunges 100 m"), 300), (String(localized: "100 wall balls"), 420),
                ]
                return stations.flatMap {
                    [.init(name: String(localized: "Run 1 km"), seconds: 345), .init(name: $0.0, seconds: $0.1)]
                }
            case .triathlon:
                let change = AuraTimer.Step(name: String(localized: "Change of kit"), seconds: 120, working: false)
                return [.init(name: String(localized: "Swim 750 m"), seconds: 1080), change,
                        .init(name: String(localized: "Ride 20 km"), seconds: 2460), change,
                        .init(name: String(localized: "Run 5 km"), seconds: 1740)]
            }
        }
    }

    /// The plan before it starts: what it is, the target for all of it, and the time each step gets from that.
    private func raceEditor(_ race: Race) -> some View {
        let steps = AuraTimer.scaled(race.steps, to: target)
        return VStack(alignment: .leading, spacing: NoopSpace.m) {
            Text(race.line)
                .noopCardFont(.sans(NoopType.footnote, weight: .medium))
                .foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            NoopFitnessStepper(label: "Target", value: Self.length(target / 60),
                               decrement: { target = max(1800, target / 300 * 300 - (target % 300 == 0 ? 300 : 0)) },
                               increment: { target = min(18000, target / 300 * 300 + 300) },
                               canDecrement: target > 1800, canIncrement: target < 18000)
            VStack(spacing: NoopSpace.xs) {
                ForEach(steps.indices, id: \.self) { i in
                    HStack {
                        Text(verbatim: steps[i].name)
                            .foregroundStyle(steps[i].working ? NoopHTMLColor.ink : NoopHTMLColor.copy)
                        Spacer(minLength: NoopSpace.s)
                        Text(verbatim: Self.clock(steps[i].seconds)).monospacedDigit()
                            .foregroundStyle(NoopHTMLColor.copy)
                    }
                    .noopCardFont(.sans(NoopType.footnote, weight: .medium))
                    .accessibilityElement(children: .combine)
                }
            }
            Text("Ahead of the target, tap Skip in full screen. Behind it, add a minute.")
                .noopCardFont(.sans(NoopType.caption, weight: .medium))
                .foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: NoopSpace.s) {
                NoopActionButton(title: "Cancel", variant: .secondary, size: .medium) { racing = nil }
                NoopActionButton(title: "Start", size: .medium) {
                    timer.start(steps: steps, label: race.title)
                    racing = nil
                }
            }
        }
        .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
    }

    private var tabataChip: some View {
        NoopChip(title: "Tabata 20/10 × 8", systemImage: "repeat", isOn: false) {
            NoopHaptics.play(.tick)
            timer.start(intervals: .tabata, label: String(localized: "Tabata"))
        }
        .accessibilityLabel(String(localized: "Tabata: 8 rounds of 20 seconds on, 10 off"))
    }

    private var minuteChip: some View {
        NoopChip(title: "1 min on/off × 10", systemImage: "repeat", isOn: false) {
            NoopHaptics.play(.tick)
            timer.start(intervals: .minuteOnOff, label: String(localized: "Intervals"))
        }
        .accessibilityLabel(String(localized: "10 rounds of 1 minute on, 1 off"))
    }

    private var ownChip: some View {
        NoopChip(title: "Your rounds", systemImage: "slider.horizontal.3", isOn: false) {
            NoopHaptics.play(.tick)
            choosingRounds = true
        }
    }

    private var ownRounds: AuraTimer.Intervals { .init(work: roundsWork, rest: roundsRest, rounds: roundsCount) }

    /// Work, rest and rounds, each with − and +; the total under them.
    private var roundsEditor: some View {
        VStack(spacing: NoopSpace.m) {
            NoopFitnessStepper(label: "Work", value: Self.clock(roundsWork),
                               decrement: { roundsWork = Self.step(roundsWork, by: -1, floor: 5) },
                               increment: { roundsWork = Self.step(roundsWork, by: 1, floor: 5) },
                               canDecrement: roundsWork > 5, canIncrement: roundsWork < 600)
            NoopFitnessStepper(label: String(localized: "interval.rest", defaultValue: "Rest", comment: "A pause between work intervals or between sets"), value: Self.clock(roundsRest),
                               decrement: { roundsRest = Self.step(roundsRest, by: -1, floor: 0) },
                               increment: { roundsRest = Self.step(roundsRest, by: 1, floor: 0) },
                               canDecrement: roundsRest > 0, canIncrement: roundsRest < 600)
            NoopFitnessStepper(label: "Rounds", value: "\(roundsCount)",
                               decrement: { roundsCount = max(1, roundsCount - 1) },
                               increment: { roundsCount = min(30, roundsCount + 1) },
                               canDecrement: roundsCount > 1, canIncrement: roundsCount < 30)
            Text(String(localized: "\(Self.clock(ownRounds.total)) in all"))
                .noopCardFont(.sans(NoopType.caption, weight: .medium)).monospacedDigit()
                .foregroundStyle(NoopHTMLColor.copy)
            HStack(spacing: NoopSpace.s) {
                NoopActionButton(title: "Cancel", variant: .secondary, size: .medium) { choosingRounds = false }
                NoopActionButton(title: "Start", size: .medium) {
                    timer.start(intervals: ownRounds, label: String(localized: "Rounds"))
                    choosingRounds = false
                }
            }
        }
        .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
    }

    /// One step of a work or rest length: 5 s under a minute, 15 s to five minutes, 30 s above, up to ten minutes.
    static func step(_ seconds: Int, by direction: Int, floor: Int) -> Int {
        let size = direction > 0 ? (seconds < 60 ? 5 : seconds < 300 ? 15 : 30)
                                 : (seconds <= 60 ? 5 : seconds <= 300 ? 15 : 30)
        return min(600, max(floor, seconds + direction * size))
    }

    private var minutePresets: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Self.presets, id: \.self) { m in
                preset(String(m), caption: String(localized: "min"), arc: Double(m) / Double(Self.scale), tone: NoopHTMLColor.aqua,
                       label: String(localized: "\(m) minute timer")) {
                    timer.start(seconds: m * 60, label: Self.timerLabel)
                }
            }
            preset(String(Self.napMinutes), caption: Self.napLabel, arc: Double(Self.napMinutes) / Double(Self.scale),
                   tone: NoopHTMLColor.night, symbol: "moon.fill", label: String(localized: "20 minute nap")) {
                timer.start(seconds: Self.napMinutes * 60, label: Self.napLabel)
            }
            if lastCustom > 0, !Self.presets.contains(lastCustom), lastCustom != Self.napMinutes {
                preset(lastCustom < 60 ? String(lastCustom) : Self.length(lastCustom),
                       caption: lastCustom < 60 ? String(localized: "min") : String(localized: "last"),
                       arc: Double(lastCustom) / Double(Self.scale), tone: NoopHTMLColor.aqua,
                       label: String(localized: "\(Self.length(lastCustom)) timer")) {
                    timer.start(seconds: lastCustom * 60, label: Self.timerLabel)
                }
            }
            preset(nil, caption: String(localized: "Custom"), arc: 0, tone: NoopHTMLColor.aqua, symbol: "dial.low",
                   label: String(localized: "Custom timer")) {
                minutes = lastCustom > 0 ? lastCustom : 15
                choosing = true
            }
        }
    }

    /// One round preset: a ring filled to its length (half an hour is a full ring), the number inside, a word under.
    private func preset(_ number: String?, caption: String, arc: Double, tone: Color, symbol: String? = nil,
                        label: String, action: @escaping () -> Void) -> some View {
        Button {
            NoopHaptics.play(.tick)
            action()
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    Circle().fill(tone.opacity(0.10))
                    Circle().stroke(Color.white.opacity(0.08), lineWidth: 3)
                    Circle().trim(from: 0, to: min(1, arc))
                        .stroke(tone, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    if let number {
                        VStack(spacing: 0) {
                            if let symbol {
                                Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(tone)
                            }
                            Text(number)
                                .noopCardFont(.outfit(number.count > 3 ? NoopType.footnote : NoopType.body, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(NoopHTMLColor.ink)
                                .minimumScaleFactor(0.7)
                                .lineLimit(1)
                        }
                    } else if let symbol {
                        Image(systemName: symbol).font(.system(size: 20, weight: .medium)).foregroundStyle(tone)
                    }
                }
                .frame(width: 58, height: 58)
                // A long translation ("Свой вариант", "Benutzerdefiniert") shrinks instead of cutting; wrapped, a
                // one-word German caption broke mid-word.
                Text(caption)
                    .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel(label)
    }

    private var custom: some View {
        VStack(spacing: NoopSpace.m) {
            NoopTimerDial(minutes: $minutes, tone: NoopHTMLColor.aqua)
                .frame(maxWidth: .infinity)
            HStack(spacing: NoopSpace.s) {
                NoopActionButton(title: "Cancel", variant: .secondary, size: .medium) { choosing = false }
                NoopActionButton(title: "Start", size: .medium) {
                    lastCustom = minutes
                    timer.start(seconds: minutes * 60, label: Self.timerLabel)
                    choosing = false
                }
            }
        }
        .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
    }

    // MARK: Running

    private func running(_ s: AuraTimer.State, now: Date) -> some View {
        let left = s.remaining(at: now)
        let phase = s.stage(elapsed: s.total - left)
        let tone = Self.tone(s, working: phase?.working)
        let done = Double(s.total - left) / Double(max(1, s.total))
        let trailing: String = s.isDone ? String(localized: "Ended \(AppClock.hourMinute(s.doneAt ?? now))")
            : s.isPaused ? String(localized: "Paused")
            : String(localized: "Ends \(AppClock.hourMinute(s.endsAt))")
        return VStack(alignment: .leading, spacing: NoopSpace.s) {
            header(tone: tone, title: s.label, trailing: trailing)
            HStack(alignment: .center, spacing: NoopSpace.m) {
                Text(s.isDone ? String(localized: "Time's up") : Self.clock(phase?.left ?? left))
                    .noopCardFont(.outfit200(s.isDone ? NoopType.title2 : NoopType.title1 + 8))
                    .tracking(s.isDone ? 0 : -1.5)
                    .monospacedDigit()
                    .foregroundStyle(s.isDone ? tone : NoopHTMLColor.ink)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(NoopMotion.quick, value: left)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                if !s.isDone {
                    ring(s, done: done, tone: tone)
                }
            }
            if let phase, !s.isDone {
                Text(phase.name.map { String(localized: "\($0) · step \(phase.number) of \(phase.count) · \(Self.clock(left)) in all") }
                     ?? String(localized: "\(Self.phaseName(phase.working)) · round \(phase.number) of \(phase.count) · \(Self.clock(left)) in all"))
                    .noopCardFont(.sans(NoopType.caption, weight: .medium)).monospacedDigit()
                    .foregroundStyle(NoopHTMLColor.copy)
            }
            HStack(spacing: NoopSpace.s) {
                if s.isDone {
                    NoopActionButton(title: "Done", size: .medium) { timer.clear() }
                } else {
                    // Rounds keep their schedule, so only a plain timer or a step takes another minute.
                    if s.intervals == nil {
                        NoopActionButton(title: "+1 min", variant: .secondary,
                                         size: .small, fullWidth: false) {
                            timer.add(seconds: 60)
                        }
                    }
                    NoopActionButton(title: "Full screen", variant: .secondary, size: .small, fullWidth: false) {
                        filling = true
                    }
                    Spacer(minLength: 0)
                    NoopActionButton(title: "Stop", variant: .destructive, size: .small, fullWidth: false) {
                        timer.clear()
                    }
                }
            }
        }
        .modifier(NoopToneCard(tone: tone, strength: s.isDone ? 0.2 : 0.14, fill: s.isDone ? 0 : done))
    }

    /// The ring empties as time runs out; the button inside pauses and resumes.
    private func ring(_ s: AuraTimer.State, done: Double, tone: Color) -> some View {
        Button {
            NoopHaptics.play(.tick)
            s.isPaused ? timer.resume() : timer.pause()
        } label: {
            ZStack {
                Circle().stroke(Color.white.opacity(0.08), lineWidth: 5)
                Circle()
                    .trim(from: 0, to: max(0.001, 1 - done))
                    .stroke(tone, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .scaleEffect(x: -1, y: 1)
                    .animation(.linear(duration: 1), value: done)
                Image(systemName: s.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(tone)
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: 64, height: 64)
            .contentShape(Circle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel(s.isPaused ? String(localized: "Resume") : String(localized: "Pause"))
    }

    // MARK: Parts

    /// A nap is night, work is warm, rest and any other timer aqua; ended, it is warm.
    static func tone(_ s: AuraTimer.State, working: Bool?) -> Color {
        s.isDone ? NoopHTMLColor.warm : s.label == napLabel ? NoopHTMLColor.night
            : working == true ? NoopHTMLColor.warm : NoopHTMLColor.aqua
    }

    static func phaseName(_ working: Bool) -> String {
        working ? String(localized: "Work")
            : String(localized: "interval.rest", defaultValue: "Rest", comment: "A pause between work intervals or between sets")
    }

    static func name(_ stage: AuraTimer.Stage) -> String { stage.name ?? phaseName(stage.working) }

    private func header(tone: Color, title: String, trailing: String?) -> some View {
        HStack(spacing: NoopSpace.xs) {
            NoopCanonicalGlyph(name: .timer, size: 15, color: tone)
                .frame(width: 28, height: 28)
                .background(tone.opacity(0.16), in: Circle())
            Text(title)
                .noopCardFont(.sans(NoopType.subhead, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
            Spacer(minLength: 0)
            if let trailing {
                Text(trailing)
                    .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(tone)
                    .monospacedDigit()
            }
        }
    }

    /// "25 min", or "1 h 30 min" past an hour.
    static func length(_ minutes: Int) -> String {
        minutes < 60 ? String(localized: "\(minutes) min")
            : minutes % 60 == 0 ? String(localized: "\(minutes / 60) h") : String(localized: "\(minutes / 60) h \(minutes % 60) min")
    }

    static func clock(_ seconds: Int) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}

/// The running timer over the whole screen, to read from across the room: the time left in this phase as large as
/// it fits, its name, what comes next and the round. It draws `AuraTimer`'s own state and keeps no time itself.
/// Closing it leaves the timer running; the screen stays awake only while this is open and the timer runs.
private struct NoopTimerFullScreen: View {
    private let timer = AuraTimer.shared
    @Environment(\.dismiss) private var dismiss

    private var ticking: Bool { timer.state.map { !$0.isPaused && !$0.isDone } ?? false }

    var body: some View {
        ZStack {
            NoopHTMLColor.canvas.ignoresSafeArea()
            if let s = timer.state {
                // On the timer's own whole seconds, so the digits turn when the phase does.
                TimelineView(.periodic(from: s.endsAt.addingTimeInterval(-TimeInterval(s.total)), by: 1)) { context in
                    face(s, now: context.date)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: ticking, initial: true) { _, on in ScreenIdle.hold(.timer, on) }
        .onChange(of: timer.state == nil) { _, gone in if gone { dismiss() } }
        .onDisappear { ScreenIdle.hold(.timer, false) }
    }

    private func face(_ s: AuraTimer.State, now: Date) -> some View {
        let left = s.remaining(at: now)
        let elapsed = s.total - left
        let phase = s.isDone ? nil : s.stage(elapsed: elapsed)
        let next = s.isDone ? nil : s.next(elapsed: elapsed)
        let tone = NoopTimerCard.tone(s, working: phase?.working)
        let name = phase.map(NoopTimerCard.name) ?? s.label
        return GeometryReader { proxy in
            let wide = proxy.size.width > proxy.size.height
            VStack(spacing: wide ? NoopSpace.xs : NoopSpace.l) {
                HStack {
                    NoopCloseButton { dismiss() }
                    Spacer(minLength: NoopSpace.s)
                    if let phase {
                        Text(phase.name == nil ? "Round \(phase.number) of \(phase.count)" : "Step \(phase.number) of \(phase.count)")
                            .font(NoopHTMLFont.outfit(NoopType.title2, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(NoopHTMLColor.ink)
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                }
                Spacer(minLength: 0)
                VStack(spacing: 0) {
                    Text(s.isPaused ? "\(name) \u{00B7} \(String(localized: "Paused"))" : name)
                        .font(NoopHTMLFont.outfit(NoopType.title1 * 1.5, weight: .semibold))
                        .foregroundStyle(tone)
                        .lineLimit(1).minimumScaleFactor(0.5)
                    Text(s.isDone ? String(localized: "Time's up") : NoopTimerCard.clock(phase?.left ?? left))
                        .font(NoopHTMLFont.outfit(wide ? proxy.size.height * 0.5 : proxy.size.width * 0.46, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.ink)
                        .lineLimit(1).minimumScaleFactor(0.2)
                        .accessibilityAddTraits(.updatesFrequently)
                    if let phase {
                        Text(next.map { String(localized: "Next: \("\(NoopTimerCard.name($0)) \(NoopTimerCard.clock($0.left))")") }
                             ?? (phase.name == nil ? String(localized: "Last round") : String(localized: "Last step")))
                            .font(NoopHTMLFont.outfit(NoopType.title2, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(NoopHTMLColor.copy)
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                }
                .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
                controls(s, skips: next != nil, tone: tone)
            }
            .padding(NoopSpace.l)
        }
        .background(tone.opacity(s.isPaused ? 0.10 : 0.26).ignoresSafeArea())
        .animation(NoopMotion.reveal, value: phase?.number)
        .animation(NoopMotion.reveal, value: phase?.working)
    }

    @ViewBuilder
    private func controls(_ s: AuraTimer.State, skips: Bool, tone: Color) -> some View {
        if s.isDone {
            NoopActionButton(title: "Done") { timer.clear() }
        } else {
            HStack(spacing: NoopSpace.xl) {
                disc("stop.fill", String(localized: "Stop"), side: 72) { timer.clear() }
                disc(s.isPaused ? "play.fill" : "pause.fill", s.isPaused ? String(localized: "Resume") : String(localized: "Pause"),
                     side: 104, tone: tone) { s.isPaused ? timer.resume() : timer.pause() }
                // A plain timer has nothing to skip to; the space keeps pause in the middle.
                disc("forward.end.fill", String(localized: "Skip"), side: 72) { timer.skip() }
                    .opacity(s.changes.isEmpty ? 0 : skips ? 1 : 0.35)
                    .disabled(!skips)
                    .accessibilityHidden(s.changes.isEmpty)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func disc(_ symbol: String, _ label: String, side: CGFloat, tone: Color? = nil,
                      action: @escaping () -> Void) -> some View {
        Button {
            NoopHaptics.play(.tick)
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: side * 0.36, weight: .semibold))
                .foregroundStyle(tone == nil ? NoopHTMLColor.ink : Color.black)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: side, height: side)
                .background(tone ?? Color.white.opacity(0.14), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel(label)
    }
}

/// Turn to set a length: one turn is an hour, a minute a tick, up to three hours. The ring fills with the
/// minutes past the last whole hour; the hours show under the number.
private struct NoopTimerDial: View {
    @Binding var minutes: Int
    let tone: Color
    @State private var lastAngle: Double?
    @State private var exact: Double = 0

    private static let range = 1...180
    private static let side: CGFloat = 188

    var body: some View {
        let lap = minutes % NoopTimerCard.hour
        let fraction = lap == 0 ? 1 : Double(lap) / Double(NoopTimerCard.hour)
        ZStack {
            Circle().stroke(Color.white.opacity(0.07), lineWidth: 14)
            ForEach(0..<12, id: \.self) { i in
                Capsule().fill(Color.white.opacity(0.18))
                    .frame(width: 2, height: 6)
                    .offset(y: -Self.side / 2 + 20)
                    .rotationEffect(.degrees(Double(i) * 30))
            }
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(tone, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Circle()
                .fill(NoopHTMLColor.ink)
                .frame(width: 22, height: 22)
                .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                .offset(y: -Self.side / 2)
                .rotationEffect(.degrees(fraction * 360))
            VStack(spacing: 2) {
                Text("\(minutes)")
                    .noopCardFont(.outfit200(NoopType.title1 + 12))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(minutes)))
                    .foregroundStyle(NoopHTMLColor.ink)
                Text(minutes >= 60 ? NoopTimerCard.length(minutes) : minutes == 1 ? String(localized: "minute") : String(localized: "minutes"))
                    .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.copy)
            }
        }
        .frame(width: Self.side, height: Self.side)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let c = CGPoint(x: Self.side / 2, y: Self.side / 2)
                    let angle = atan2(value.location.x - c.x, c.y - value.location.y) * 180 / .pi
                    if let lastAngle {
                        var delta = angle - lastAngle
                        if delta > 180 { delta -= 360 }
                        if delta < -180 { delta += 360 }
                        exact = min(Double(Self.range.upperBound), max(Double(Self.range.lowerBound), exact + delta / 6))
                        let rounded = Int(exact.rounded())
                        if rounded != minutes { minutes = rounded }
                    } else {
                        exact = Double(minutes)
                    }
                    lastAngle = angle
                }
                .onEnded { _ in lastAngle = nil }
        )
        .sensoryFeedback(.selection, trigger: minutes)
        .accessibilityElement()
        .accessibilityLabel(String(localized: "Length"))
        .accessibilityValue(NoopTimerCard.length(minutes))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: minutes = min(Self.range.upperBound, minutes + 1)
            case .decrement: minutes = max(Self.range.lowerBound, minutes - 1)
            @unknown default: break
            }
        }
    }
}
