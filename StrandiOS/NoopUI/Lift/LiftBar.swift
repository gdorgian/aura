#if os(iOS)
import SwiftUI
import StrandDesign
import WhoopStore
import StrandTraining

/// Timed sets (a plank, a hang): which they are, and how long each is held.
enum NoopLiftHold {
    /// How long a timed set is held: its routine's time, or 30 s, the routine editor's own default.
    static func seconds(_ line: LiftPlanItem, _ slot: LiftSlot, own: [LiftExerciseRow] = []) -> Int? {
        guard isTimed(line, own: own) else { return nil }
        return line.routinePlan?.sets[safe: slot.setIndex - 1]?.targetDurationS.flatMap { $0 > 0 ? $0 : nil } ?? 30
    }

    /// Timed by its routine, by the catalogue, or by the lifter's own exercise.
    static func isTimed(_ line: LiftPlanItem, own: [LiftExerciseRow] = []) -> Bool {
        if line.routinePlan?.sets.contains(where: { ($0.targetDurationS ?? 0) > 0 }) == true { return true }
        let timedModes: Set<TrainingMeasurementMode> = [.duration, .distanceDuration]
        if let mode = NoopFitnessExerciseChoice.lookup(line.exercise)?.definition?.mode { return timedModes.contains(mode) }
        let key = NoopFitnessExercisePicker.fold(line.exercise)
        guard let mine = own.first(where: { NoopFitnessExercisePicker.fold($0.name) == key }),
              let json = mine.definitionJSON?.data(using: .utf8),
              let definition = try? JSONDecoder().decode(TrainingExercise.self, from: json) else { return false }
        return timedModes.contains(definition.mode)
    }
}

/// The live workout's light: a wash of the session's state colour rising from the bottom of the screen
/// behind the bar, warm while a set is worked and cool at rest, crossfading as the state changes.
struct NoopLiftStateGlow: View {
    let phase: NoopLiftSessionBar.Phase
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var strength: Double {
        switch phase {
        case .working: 0.30
        case .done: 0.24
        case .resting: 0.18
        case .ready, .warmup: 0.12
        case .paused: 0.06
        }
    }

    var body: some View {
        let tint = NoopLiftSessionBar.tint(phase)
        LinearGradient(stops: [.init(color: tint.opacity(0), location: 0),
                               .init(color: tint.opacity(strength * 0.45), location: 0.55),
                               .init(color: tint.opacity(strength), location: 1)],
                       startPoint: .top, endPoint: .bottom)
            .frame(height: 460)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .opacity(reduceTransparency ? 0 : 1)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .noopAnimation(.easeInOut(duration: 0.9), value: phase)
    }
}

enum NoopSessionBarMetrics {
    /// The live bar's height; pages leave this much room, plus its gap, above the tab bar.
    static let height: CGFloat = 62
}

/// The one live-session bar. The lift screen, the lift session minimised over the tabs and a cardio
/// session minimised all draw it, so a session looks the same wherever it shows: what is being done
/// on top, its clock under it, the pulse, and one round button for the next step.
///
/// Its colour is the session's state, felt before it is read: warm while a set is worked, cool blue
/// while resting, green once every set is done, grey while paused.
struct NoopSessionBar<Status: View, Extra: View>: View {
    let title: String
    let tint: Color
    var bpm: Int? = nil
    /// Something is being done right now (a set is worked): the mark before the title moves.
    var active = false
    var button: NoopSessionBarButton? = nil
    /// A tap on the bar outside its button: opens the session from a minimised bar.
    var open: (() -> Void)? = nil
    @ViewBuilder var status: () -> Status
    @ViewBuilder var extra: () -> Extra

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        NoopActivityMark(active: active, tint: tint)
                        Text(title.noopLocalized)
                            .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                            .lineLimit(1).minimumScaleFactor(0.85)
                    }
                    status()
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).monospacedDigit().lineLimit(1)
                }
                Spacer(minLength: 6)
                if let bpm, bpm > 0 {
                    HStack(spacing: 4) {
                        Text("\(bpm)").font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(NoopHTMLColor.ink)
                            .contentTransition(.numericText(value: Double(bpm)))
                        Image(systemName: "heart.fill").font(.system(size: 11)).foregroundStyle(NoopHTMLColor.red)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(bpm) beats per minute")
                }
                extra()
            }
            .padding(.leading, 18).padding(.trailing, 12)
            .frame(height: NoopSessionBarMetrics.height)
            .background { NoopSessionBarGlass(tint: tint, shape: Capsule()) }
            .contentShape(Capsule())
            .noopPressableCard(if: open != nil) { open?() }
            // The next step, in its own glass circle beside the bar.
            if let button {
                NoopSessionBarRound(button: button)
            }
        }
        .shadow(color: Color.black.opacity(0.30), radius: 13, y: 8)
        .noopAnimation(NoopMotion.reveal, value: tint)
    }
}

/// The small mark before a live session's title: four dots that rise and fall in the state colour while
/// something is being done, still and grey otherwise.
struct NoopActivityMark: View {
    let active: Bool
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NoopAnimatedTimeline(minimumInterval: 1.0 / 30.0, paused: !active) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<4, id: \.self) { i in
                    let wave = active && !reduceMotion ? (sin(t * 6 + Double(i) * 0.9) + 1) / 2 : 0
                    Capsule().fill(active ? tint : NoopHTMLColor.muted)
                        .frame(width: 2.5, height: 3 + 7 * wave)
                }
            }
            .frame(width: 16, height: 10, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }
}

extension NoopSessionBar where Extra == EmptyView {
    init(title: String, tint: Color, bpm: Int? = nil, active: Bool = false, button: NoopSessionBarButton? = nil,
         open: (() -> Void)? = nil, @ViewBuilder status: @escaping () -> Status) {
        self.init(title: title, tint: tint, bpm: bpm, active: active, button: button, open: open, status: status, extra: { EmptyView() })
    }
}

/// The bar's surface: Liquid Glass with a breath of the state's colour, as the tab bar under it.
/// Where that glass is missing (before iOS 26, Reduce Transparency) it is a dark tinted capsule.
private struct NoopSessionBarGlass<S: Shape>: View {
    let tint: Color
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if #available(iOS 26.0, *), !reduceTransparency {
            Color.clear
                .glassEffect(.regular.tint(tint.opacity(0.07)).interactive(), in: shape)
                // The state's colour as a light along the leading edge, so the glass stays glass.
                .overlay(shape.fill(LinearGradient(colors: [tint.opacity(0.14), .clear],
                                                   startPoint: .leading, endPoint: UnitPoint(x: 0.6, y: 0.5)))
                    .allowsHitTesting(false))
                .overlay(shape.stroke(tint.opacity(0.22), lineWidth: 0.5))
        } else {
            ZStack {
                shape.fill(reduceTransparency ? AnyShapeStyle(NoopThemeFill(part: .raised)) : AnyShapeStyle(.ultraThinMaterial))
                shape.fill(NoopThemeFill(part: .raised).opacity(0.85))
                shape.fill(LinearGradient(colors: [tint.opacity(0.20), tint.opacity(0.04)],
                                          startPoint: .leading, endPoint: .trailing))
            }
            .overlay(shape.stroke(tint.opacity(0.30), lineWidth: 0.5))
        }
    }
}

/// The bar's round button: what the next tap does, drawn as a glyph on the state's colour.
struct NoopSessionBarButton: Equatable {
    enum Glyph: Equatable { case play, check, finish }
    var glyph: Glyph
    var tint: Color
    var label: String
    var disabled = false
    var perform: () -> Void

    static func == (a: Self, b: Self) -> Bool {
        a.glyph == b.glyph && a.tint == b.tint && a.label == b.label && a.disabled == b.disabled
    }
}

private struct NoopSessionBarRound: View {
    let button: NoopSessionBarButton

    var body: some View {
        Button(action: button.perform) {
            ZStack {
                NoopSessionBarGlass(tint: button.tint, shape: Circle())
                Group {
                    switch button.glyph {
                    case .finish:
                        Image(systemName: "flag.pattern.checkered").font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(button.tint)
                    case .play:
                        NoopCanonicalGlyph(name: .play, size: 18, color: button.tint)
                    case .check:
                        NoopCanonicalGlyph(name: .check, size: 20, color: button.tint)
                    }
                }
                .id(button.glyph)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
            .frame(width: NoopSessionBarMetrics.height, height: NoopSessionBarMetrics.height)
            .contentShape(Circle())
            .noopAnimation(.spring(response: 0.35, dampingFraction: 0.7), value: button.glyph)
            .noopAnimation(NoopMotion.reveal, value: button.tint)
        }
        .buttonStyle(NoopHTMLPressStyle())
        .disabled(button.disabled)
        .opacity(button.disabled ? 0.45 : 1)
        .accessibilityLabel(button.label)
    }
}

/// The lift session in the shared bar. The live screen passes what its button does (it writes the
/// typed numbers first); the minimised bar logs straight from the controller and opens the session
/// for the finish, where the effort is rated.
struct NoopLiftSessionBar: View {
    @Environment(LiftSessionController.self) private var live
    let units: UnitSystem
    var bpm: Int?
    /// Only the live screen keeps the rest's knocks and the +30, so they never play twice.
    var full = false
    var saving = false
    var open: (() -> Void)? = nil
    var advance: () -> Void
    var addRest: (() -> Void)? = nil
    /// The bpm under which a rest reads as ready (`RestReady.threshold`); nil shows the rest as before.
    var readyBelow: Int? = nil
    /// The rest whose heart rate has come down. It stays ready until that rest ends, so a reading that
    /// wavers around the value does not flicker the mark or knock twice.
    @State private var heartReadyRest: LiftSlot?

    enum Phase: Equatable { case warmup, working, resting, ready, done, paused }

    static func tint(_ phase: Phase) -> Color {
        switch phase {
        case .working: NoopHTMLColor.warm
        case .resting, .ready, .warmup: NoopHTMLColor.blueLight
        case .done: NoopHTMLColor.green
        case .paused: Color(hex: 0x7F8A85)
        }
    }

    var body: some View {
        if let engine = live.engine, let presentation = live.presentation(system: units) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let now = Int(context.date.timeIntervalSince1970)
                let phase = phase(engine, presentation, now: now)
                bar(engine: engine, presentation: presentation, phase: phase, now: now)
            }
        }
    }

    /// The phase as the controller last published it: no clock, so a view that only needs the colour
    /// redraws when the session changes, never every second. A rest that has run out reads as ready
    /// once the controller marks it (`restDidEnd`).
    static func phase(engine: LiftSessionEngine, presentation p: LiftSessionController.Presentation) -> Phase {
        if p.isPaused { return .paused }
        if engine.allCompleted { return .done }
        if engine.stage == .warmup { return .warmup }
        if p.isResting { return p.isReady ? .ready : .resting }
        return .working
    }

    private func phase(_ engine: LiftSessionEngine, _ p: LiftSessionController.Presentation, now: Int) -> Phase {
        if p.isPaused { return .paused }
        if engine.allCompleted { return .done }
        if engine.stage == .warmup { return .warmup }
        if p.isResting { return (engine.restRemaining(now: now) ?? 0) > 0 ? .resting : .ready }
        return .working
    }

    private var slot: LiftSlot? { live.engine.flatMap { $0.currentSlot ?? $0.nextPendingSlot } }

    @ViewBuilder
    private func bar(engine: LiftSessionEngine, presentation: LiftSessionController.Presentation,
                     phase: Phase, now: Int) -> some View {
        let item = slot.flatMap { engine.planItem(for: $0) }
        let remaining = presentation.heldClockSeconds ?? engine.restRemaining(now: now) ?? 0
        let restSlot: LiftSlot? = phase == .resting ? engine.currentSlot : nil
        let heartDown = restSlot != nil && RestReady.isReady(bpm: bpm, threshold: readyBelow,
                                                             secondsIntoRest: now - engine.stageStartedAt,
                                                             secondsLeft: remaining)
        let heartReady = restSlot != nil && (heartDown || heartReadyRest == restSlot)
        let title = phase == .done ? String(localized: "Every set done")
            : phase == .warmup ? String(localized: "Warm-up") : (item?.exercise ?? presentation.exercise)
        NoopSessionBar(title: title, tint: Self.tint(phase), bpm: bpm, active: phase == .working,
                       button: NoopSessionBarButton(glyph: glyph(phase), tint: Self.tint(phase == .paused ? .ready : phase),
                                                    label: label(phase), disabled: phase == .paused || saving,
                                                    perform: advance),
                       open: open) {
            status(engine: engine, presentation: presentation, phase: phase, now: now, remaining: remaining, item: item,
                   heartReady: heartReady)
        } extra: {
            if full, phase == .resting, let addRest {
                Button(action: addRest) {
                    Text("+30").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.blueLight)
                        .frame(width: 46, height: 40)
                        .background(NoopHTMLColor.blueLight.opacity(0.12), in: Capsule())
                        .noopHitTarget()
                }
                .buttonStyle(NoopHTMLPressStyle())
                .transition(.scale(scale: 0.8).combined(with: .opacity))
                .accessibilityLabel("Add 30 seconds of rest")
            }
        }
        // The rest, felt without looking: a knock at ten seconds left, a double knock at the end.
        .onChange(of: full && phase != .paused && presentation.isResting ? remaining : nil) { old, new in
            guard let old, let new, new < old else { return }
            if old > 10, new <= 10, new > 0 { NoopHaptics.play(.restSoon) }
            if old > 0, new == 0 { NoopHaptics.play(.restDone) }
        }
        // The heart is down before the timer is: one gentle knock, once per rest. A bar that comes back
        // (the keypad closed) takes the rest as it finds it, without a knock.
        .onChange(of: heartDown ? restSlot : nil, initial: true) { old, new in
            guard let new, heartReadyRest != new else { return }
            heartReadyRest = new
            if full, old != new { NoopHaptics.play(.restSoon) }
        }
    }

    @ViewBuilder
    private func status(engine: LiftSessionEngine, presentation: LiftSessionController.Presentation, phase: Phase,
                        now: Int, remaining: Int, item: LiftPlanItem?, heartReady: Bool) -> some View {
        switch phase {
        case .paused:
            Text("Paused").foregroundStyle(NoopHTMLColor.inkSoft)
        case .done:
            Text("Finish to save the workout").foregroundStyle(NoopHTMLColor.green)
        case .resting:
            HStack(spacing: NoopSpace.xxs) {
                Text("Rest \(liftClock(remaining))").foregroundStyle(NoopHTMLColor.blueLight)
                    .contentTransition(.numericText(countsDown: true))
                if heartReady {
                    // The pulse beside it is the bpm that is down.
                    Text("· Ready").foregroundStyle(NoopHTMLColor.green)
                        .accessibilityLabel("Heart rate is down. Ready for the next set.")
                }
            }
        case .ready:
            Text("Ready for the next set").foregroundStyle(NoopHTMLColor.blueLight)
        case .warmup:
            Text("Start when you are ready").foregroundStyle(NoopHTMLColor.copy)
        case .working:
            if now - engine.stageStartedAt > 2 * 3600, !full {
                // Two hours on one set means it was left running: ask rather than count on.
                Text("Still training?").foregroundStyle(NoopHTMLColor.warm)
            } else if let slot, let item {
                let inSet = max(0, now - engine.stageStartedAt)
                let set = live.isWarmup(slot) ? String(localized: "Warm-up") : String(localized: "Set \(workingNumber(slot))")
                if let hold = live.holdLength(item, slot) {
                    // A timed set counts down, like its row, then on past the time.
                    let left = hold - inSet
                    Text("\(set) · \(left >= 0 ? liftClock(left) : "+" + liftClock(-left))")
                        .foregroundStyle(left < 0 ? NoopHTMLColor.green : NoopHTMLColor.copy)
                } else {
                    Text("\(set) · \(liftClock(inSet))").foregroundStyle(NoopHTMLColor.copy)
                }
            }
        }
    }

    private func workingNumber(_ row: LiftSlot) -> Int {
        max(1, (1...row.setIndex).filter { !live.isWarmup(LiftSlot(exerciseIndex: row.exerciseIndex, setIndex: $0)) }.count)
    }

    private func glyph(_ phase: Phase) -> NoopSessionBarButton.Glyph {
        switch phase {
        case .done: .finish
        case .working: .check
        default: .play
        }
    }

    private func label(_ phase: Phase) -> String {
        switch phase {
        case .done: String(localized: "Finish the workout")
        case .working: slot.map { String(localized: "Log set \($0.setIndex)") } ?? String(localized: "Log the set")
        case .warmup: String(localized: "Start the first set")
        default: String(localized: "Start the next set")
        }
    }
}
#endif

#if os(iOS)
/// A session's reflection: a few words written as it is saved, kept in the session's note.
enum NoopLiftReflection {
    static func text(_ raw: String?) -> String? {
        let t = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return t.isEmpty ? nil : t
    }
}

/// Notes pinned to an exercise, not to one workout: "seat on 4", "left knee, go light". They show
/// every time the exercise comes up, in any routine or workout. Kept on this device, by name.
enum NoopExerciseNotes {
    static let key = "lift.exerciseNotes"

    static func note(_ exercise: String) -> String {
        (UserDefaults.standard.dictionary(forKey: key) as? [String: String])?[NoopFitnessExercisePicker.fold(exercise)] ?? ""
    }

    static func set(_ text: String, for exercise: String) {
        var all = (UserDefaults.standard.dictionary(forKey: key) as? [String: String]) ?? [:]
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        all[NoopFitnessExercisePicker.fold(exercise)] = trimmed.isEmpty ? nil : trimmed
        UserDefaults.standard.set(all, forKey: key)
    }
}

/// The note for a whole routine, pinned like an exercise's own.
struct NoopRoutineNote: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
            Image(systemName: "pin.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(NoopHTMLColor.warm)
                .accessibilityHidden(true)
            Text(text).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, NoopSpace.s).padding(.vertical, NoopSpace.xs)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Routine note: \(text)")
    }
}

/// An exercise's pinned note in its card: "Add note" until one is written, then the note itself,
/// edited in place with a tap.
struct NoopExerciseNoteRow: View {
    let exercise: String
    @State private var text = ""
    @State private var editing = false
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if editing {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "pin.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(NoopHTMLColor.warm)
                    TextField("A note for every time you do this", text: $text, axis: .vertical)
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.ink)
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit { focused = false }
                        .lineLimit(1...4)
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(NoopHTMLColor.warm.opacity(0.10), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous)
                    .strokeBorder(NoopHTMLColor.warm.opacity(0.45), lineWidth: 0.8))
            } else if !text.isEmpty {
                Button { edit() } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "pin.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(NoopHTMLColor.warm)
                        Text(text).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.inkSoft)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(NoopHTMLColor.warm.opacity(0.07), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityLabel("Note: \(text)")
                .accessibilityHint("Edits the note")
            } else {
                Button { edit() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "note.text").font(.system(size: 11, weight: .semibold))
                        Text("Add note").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(NoopHTMLColor.copy)
                    .padding(.horizontal, 11).frame(height: 28)
                    .background(Color.white.opacity(0.05), in: Capsule())
                    .noopHitTarget()
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityLabel("Add a note to \(exercise)")
            }
        }
        // Return finishes the note: a multi-line field would otherwise turn it into a new line and keep the keyboard.
        .onChange(of: text) { _, t in
            guard editing, t.contains("\n") else { return }
            text = t.replacingOccurrences(of: "\n", with: "")
            focused = false
        }
        .onAppear { text = NoopExerciseNotes.note(exercise) }
        .onChange(of: exercise) { _, name in text = NoopExerciseNotes.note(name) }
        .onChange(of: focused) { _, isFocused in
            guard !isFocused, editing else { return }
            NoopExerciseNotes.set(text, for: exercise)
            text = NoopExerciseNotes.note(exercise)
            noopWithAnimation(NoopMotion.swap) { editing = false }
        }
    }

    private func edit() {
        noopWithAnimation(NoopMotion.swap) { editing = true }
        DispatchQueue.main.async { focused = true }
    }
}
#endif
