import SwiftUI
import AppIntents
import StrandDesign

/// The lift banner's views, apart from its ActivityKit wiring so the Debug widget board can draw them
/// inside the app (`--noop-widget-board`) — a Live Activity cannot be inspected anywhere else.
/// Weights are volt green across Noop Aura; cardio and every other sport are Aura blue.
struct LiftBanner {
    let aura = Color(.sRGB, red: 210 / 255, green: 240 / 255, blue: 74 / 255, opacity: 1)
    let auraInk = Color(.sRGB, red: 22 / 255, green: 28 / 255, blue: 5 / 255, opacity: 1)
    let bodyInk = Color(.sRGB, red: 198 / 255, green: 206 / 255, blue: 201 / 255, opacity: 1)
    let disabledInk = NoopPalette.textQuiet

    // MARK: State colours: the live workout's own, so the banner and the bar read alike.

    let warm = Color(.sRGB, red: 242 / 255, green: 180 / 255, blue: 92 / 255, opacity: 1)
    let blue = Color(.sRGB, red: 143 / 255, green: 211 / 255, blue: 245 / 255, opacity: 1)
    let green = Color(.sRGB, red: 46 / 255, green: 204 / 255, blue: 128 / 255, opacity: 1)
    let heartRed = Color(.sRGB, red: 240 / 255, green: 96 / 255, blue: 93 / 255, opacity: 1)
    let pausedGrey = Color(.sRGB, red: 127 / 255, green: 138 / 255, blue: 133 / 255, opacity: 1)
    let darkInk = Color(.sRGB, red: 10 / 255, green: 12 / 255, blue: 11 / 255, opacity: 1)

    enum Phase { case working, resting, ready, done, paused }

    func phase(_ state: LiftActivityAttributes.ContentState) -> Phase {
        if state.isPaused { return .paused }
        if state.allDone == true { return .done }
        if isRunningRest(state) { return .resting }
        if state.isResting { return .ready }
        return .working
    }

    func tint(_ phase: Phase) -> Color {
        switch phase {
        case .working: warm
        case .resting, .ready: blue
        case .done: green
        case .paused: pausedGrey
        }
    }

    /// A rest is counting down: not paused, not yet over.
    func isRunningRest(_ state: LiftActivityAttributes.ContentState) -> Bool {
        guard state.isResting, !state.isPaused, !state.isReady, let end = state.restEndsAt else { return false }
        return end > .now
    }

    // MARK: Lock Screen

    /// Three rows, kept inside the ~160 pt iOS gives a Lock Screen Live Activity: the pulse and the total
    /// time; the set or rest clock beside the exercise's set track; then what is next and its two buttons.
    /// The banner's edge glows in the state's colour, as the live workout glows behind its bar.
    func lockScreen(_ state: LiftActivityAttributes.ContentState) -> some View {
        let ph = phase(state)
        return VStack(alignment: .leading, spacing: 8) {
            topRow(state)
            panel(state, phase: ph)
            bottomRow(state, phase: ph)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .overlay { edgeGlow(ph) }
    }

    func topRow(_ state: LiftActivityAttributes.ContentState) -> some View {
        ZStack {
            Text("AURA")
                .font(NoopSpecType.captionMicro)
                .tracking(2)
                .foregroundStyle(NoopPalette.textSecondary)
            HStack(spacing: 5) {
                if let bpm = state.bpm, bpm > 0 {
                    Image(systemName: "heart.fill").font(.system(size: 13)).foregroundStyle(heartRed)
                    Text("\(bpm)")
                        .font(.custom(NoopSpecType.Face.sansSemiBold, fixedSize: 15))
                        .monospacedDigit()
                        .foregroundStyle(heartRed)
                }
                Spacer(minLength: 0)
                totalClock(state)
                Image(systemName: "clock.fill").font(.system(size: 12)).foregroundStyle(NoopPalette.textSecondary)
            }
        }
        .frame(height: 18)
    }

    @ViewBuilder
    func totalClock(_ state: LiftActivityAttributes.ContentState) -> some View {
        if let held = state.heldSessionSeconds {
            Text(duration(held))
                .font(.custom(NoopSpecType.Face.sansSemiBold, fixedSize: 15))
                .monospacedDigit()
                .foregroundStyle(pausedGrey)
        } else if let start = state.sessionStartedAt {
            // A system timer with no fixed size: a fixed-size ticking timer once blanked the whole banner.
            Text(timerInterval: start...Date.distantFuture, countsDown: false)
                .font(.custom(NoopSpecType.Face.sansSemiBold, fixedSize: 15))
                .monospacedDigit()
                .foregroundStyle(NoopPalette.textPrimary)
                .multilineTextAlignment(.trailing)
                .lineLimit(1)
                .frame(maxWidth: 72, alignment: .trailing)
        }
    }

    func panel(_ state: LiftActivityAttributes.ContentState, phase ph: Phase) -> some View {
        HStack(spacing: 12) {
            bigClock(state, phase: ph)
                .frame(width: 92, alignment: .leading)
            track(state, phase: ph)
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 14)
        .frame(height: 52)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    func bigClock(_ state: LiftActivityAttributes.ContentState, phase ph: Phase) -> some View {
        let font = Font.custom(NoopSpecType.Face.outfitLight, fixedSize: 30)
        switch ph {
        case .paused:
            Text(duration(state.heldClockSeconds ?? 0)).font(font).monospacedDigit().foregroundStyle(pausedGrey)
        case .done:
            // Every set of the workout, done: the count, the flag is the button's.
            Text("\(state.setsDone)/\(state.setsPlanned)").font(font).monospacedDigit().foregroundStyle(green)
                .lineLimit(1).minimumScaleFactor(0.7)
        case .ready:
            Text("Go").font(font).foregroundStyle(blue)
        case .resting:
            if let end = state.restEndsAt {
                Text(timerInterval: min(state.stageStartedAt, end)...end, countsDown: true)
                    .font(font).monospacedDigit().foregroundStyle(NoopPalette.textPrimary).lineLimit(1)
            }
        case .working:
            if let end = state.holdEndsAt, end > state.stageStartedAt {
                // A timed set counts down to its time, as the set row in the app does.
                Text(timerInterval: state.stageStartedAt...end, countsDown: true)
                    .font(font).monospacedDigit().foregroundStyle(NoopPalette.textPrimary).lineLimit(1)
            } else {
                Text(timerInterval: state.stageStartedAt...Date.distantFuture, countsDown: false)
                    .font(font).monospacedDigit().foregroundStyle(NoopPalette.textPrimary).lineLimit(1)
            }
        }
    }

    @ViewBuilder
    func track(_ state: LiftActivityAttributes.ContentState, phase ph: Phase) -> some View {
        switch ph {
        case .resting:
            // The rest, draining as it runs out: a system progress view ticks on its own, no pushes needed.
            VStack(spacing: 5) {
                pill(String(localized: "interval.rest", defaultValue: "Rest", comment: "A pause between work intervals or between sets"), fill: blue, ink: darkInk)
                if let end = state.restEndsAt {
                    ProgressView(timerInterval: min(state.stageStartedAt, end)...end, countsDown: true) {
                        EmptyView()
                    } currentValueLabel: {
                        EmptyView()
                    }
                    .progressViewStyle(.linear)
                    .tint(blue)
                }
            }
        case .ready: pill("Ready", fill: blue, ink: darkInk)
        case .done: pill("Done", fill: green, ink: darkInk)
        case .paused: pill("Paused", fill: Color.white.opacity(0.16), ink: NoopPalette.textPrimary)
        case .working: setTrack(state)
        }
    }

    /// A square per set of the exercise: done ones lit, the current one a wide pill naming it, the rest dim.
    @ViewBuilder
    func setTrack(_ state: LiftActivityAttributes.ContentState) -> some View {
        if let set = state.trackSet, let count = state.trackSetCount, count > 0, count <= 8 {
            HStack(spacing: 5) {
                ForEach(1...count, id: \.self) { i in
                    if i == set {
                        pill(state.status, fill: Color.white.opacity(0.9), ink: darkInk)
                    } else {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(i <= (state.trackSetsDone ?? 0) || i < set ? warm : Color.white.opacity(0.2))
                            .frame(width: 13, height: 13)
                    }
                }
            }
        } else {
            pill(state.status, fill: Color.white.opacity(0.9), ink: darkInk)
        }
    }

    func pill(_ text: String, fill: Color, ink: Color) -> some View {
        Text(text)
            .font(.custom(NoopSpecType.Face.sansSemiBold, fixedSize: 13))
            .foregroundStyle(ink)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity)
            .frame(height: 24)
            .background(fill, in: Capsule())
    }

    func bottomRow(_ state: LiftActivityAttributes.ContentState, phase ph: Phase) -> some View {
        HStack(spacing: 10) {
            mark(ph)
            VStack(alignment: .leading, spacing: 1) {
                Text(state.trackExercise ?? state.exercise)
                    .font(.custom(NoopSpecType.Face.sansSemiBold, fixedSize: 16))
                    .foregroundStyle(NoopPalette.textPrimary)
                    .lineLimit(1)
                if let detail = state.trackDetail ?? state.detail {
                    Text(detail)
                        .font(.custom(NoopSpecType.Face.sansRegular, fixedSize: 12.5))
                        .monospacedDigit()
                        .foregroundStyle(NoopPalette.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if ph == .resting {
                Button(intent: AddLiftRestIntent()) {
                    Text("+30")
                        .font(.custom(NoopSpecType.Face.sansSemiBold, fixedSize: 13))
                        .monospacedDigit()
                        .foregroundStyle(blue)
                        .frame(width: 44, height: 40)
                        .background(blue.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            if ph != .done {
                Button(intent: ToggleLiftPauseIntent()) {
                    Image(systemName: ph == .paused ? "play.fill" : "pause.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(NoopPalette.textPrimary)
                        .frame(width: 40, height: 40)
                        .background(Color.white.opacity(0.14), in: Circle())
                }
                .buttonStyle(.plain)
            }
            mainButton(ph)
        }
        .frame(height: 42)
    }

    /// What this moment is: a set being worked (a lit bar), a rest leading on (an arrow), done or paused.
    @ViewBuilder
    func mark(_ ph: Phase) -> some View {
        switch ph {
        case .working:
            Capsule().fill(warm).frame(width: 3, height: 26).shadow(color: warm.opacity(0.7), radius: 4)
        case .resting, .ready:
            Image(systemName: "arrow.right").font(.system(size: 15, weight: .bold)).foregroundStyle(NoopPalette.textPrimary)
        case .done:
            Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(green)
        case .paused:
            Image(systemName: "pause").font(.system(size: 14, weight: .bold)).foregroundStyle(pausedGrey)
        }
    }

    /// The one step: log the set (✓), start the next (▶), or, every set done, open the workout to finish it.
    @ViewBuilder
    func mainButton(_ ph: Phase) -> some View {
        switch ph {
        case .paused:
            EmptyView()
        case .done:
            Button(intent: OpenLiftSessionIntent()) {
                Image(systemName: "flag.pattern.checkered").font(.system(size: 17, weight: .bold))
                    .foregroundStyle(darkInk)
                    .frame(width: 62, height: 40)
                    .background(green, in: Capsule())
            }
            .buttonStyle(.plain)
        default:
            Button(intent: AdvanceLiftIntent()) {
                Image(systemName: ph == .working ? "checkmark" : "play.fill").font(.system(size: 17, weight: .bold))
                    .foregroundStyle(darkInk)
                    .frame(width: 62, height: 40)
                    .background(Color.white, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    /// The banner's edge in the state's colour: a thin line with a soft glow inside it.
    @ViewBuilder
    func edgeGlow(_ ph: Phase) -> some View {
        if ph != .paused {
            ZStack {
                ContainerRelativeShape().strokeBorder(tint(ph).opacity(0.30), lineWidth: 10).blur(radius: 9)
                ContainerRelativeShape().strokeBorder(tint(ph).opacity(0.55), lineWidth: 1.2)
            }
            .allowsHitTesting(false)
        }
    }

    // MARK: Dynamic Island (expanded): the same panel and row, under the pulse and total clock.

    func expandedBottom(_ state: LiftActivityAttributes.ContentState) -> some View {
        let ph = phase(state)
        return VStack(alignment: .leading, spacing: 8) {
            panel(state, phase: ph)
            bottomRow(state, phase: ph)
        }
        .padding(.top, 2)
    }

    func expandedLeading(_ state: LiftActivityAttributes.ContentState) -> some View {
        HStack(spacing: 5) {
            if let bpm = state.bpm, bpm > 0 {
                Image(systemName: "heart.fill").font(.system(size: 13)).foregroundStyle(heartRed)
                Text("\(bpm)")
                    .font(.custom(NoopSpecType.Face.sansSemiBold, fixedSize: 15))
                    .monospacedDigit()
                    .foregroundStyle(heartRed)
            } else {
                stateMark(state, size: 7)
            }
        }
    }

    @ViewBuilder
    func clock(_ state: LiftActivityAttributes.ContentState,
                       compact: Bool) -> some View {
        if state.isReady && !state.isPaused {
            Text("Ready")
                .font(.custom(NoopSpecType.Face.outfitRegular,
                              fixedSize: compact ? 12.5 : 20))
                .tracking(compact ? -0.31 : -0.5)
                .foregroundStyle(stateInk(state))
                .lineLimit(1)
                .fixedSize()
        } else if state.isPaused {
            Text(duration(state.heldClockSeconds ?? 0))
                .font(.custom(NoopSpecType.Face.outfitLight,
                              fixedSize: compact ? 13.5 : 31))
                .tracking(compact ? -0.34 : -0.775)
                .monospacedDigit()
                .foregroundStyle(disabledInk)
                .lineLimit(1)
                .fixedSize()
        } else if state.isResting, let end = state.restEndsAt, end > .now {
            // A system timer, laid out the way the cardio banner's is: no fixed size and no tracking. With
            // `.fixedSize()` a ticking timer gave the Lock Screen an empty black banner (26 Oct 2026).
            Text(timerInterval: min(state.stageStartedAt, end)...end, countsDown: true)
                .font(.custom(NoopSpecType.Face.outfitLight,
                              fixedSize: compact ? 13.5 : 31))
                .monospacedDigit()
                .foregroundStyle(bodyInk)
                .multilineTextAlignment(.trailing)
                .lineLimit(1)
                .frame(maxWidth: compact ? 52 : 110, alignment: .trailing)
        } else {
            Text(timerInterval: state.stageStartedAt...Date.distantFuture, countsDown: false)
                .font(.custom(NoopSpecType.Face.outfitLight,
                              fixedSize: compact ? 13.5 : 31))
                .monospacedDigit()
                .foregroundStyle(stateInk(state))
                .multilineTextAlignment(.trailing)
                .lineLimit(1)
                .frame(maxWidth: compact ? 52 : 110, alignment: .trailing)
        }
    }

    @ViewBuilder
    func stateMark(_ state: LiftActivityAttributes.ContentState,
                           size: CGFloat) -> some View {
        if state.isPaused {
            Circle()
                .stroke(disabledInk, lineWidth: 1.4)
                .frame(width: size, height: size)
        } else if state.isReady {
            Circle()
                .stroke(aura, lineWidth: 1.5)
                .background(Circle().fill(aura.opacity(0.15)))
                .shadow(color: aura.opacity(0.7), radius: 4.5)
                .frame(width: size, height: size)
        } else {
            Circle()
                .fill(stateInk(state))
                .shadow(color: state.isResting ? .clear : aura.opacity(0.7), radius: 4.5)
                .frame(width: size, height: size)
        }
    }

    func stateInk(_ state: LiftActivityAttributes.ContentState) -> Color {
        if state.isPaused { return disabledInk }
        if state.isResting && !state.isReady { return bodyInk }
        return aura
    }

    func duration(_ seconds: Int) -> String {
        let safe = max(0, seconds)
        return String(format: "%d:%02d", safe / 60, safe % 60)
    }
}
