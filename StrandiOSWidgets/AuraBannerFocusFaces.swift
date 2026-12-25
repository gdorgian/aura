import WidgetKit
import SwiftUI
import ActivityKit
import StrandDesign

/// What Aura's banner draws when it shows a focus instead of the pulse (`NOOPActivityAttributes.Focus`): the same
/// faces the water, streak and fast banners have on their own, so a focus looks like that banner.
struct AuraBannerFocusFaces {
    let focus: NOOPActivityAttributes.Focus

    var link: WidgetLink {
        if let urge = focus.urge { return .soberUrge(open: urge.urge) }
        if focus.timer != nil { return .today }
        if focus.water != nil { return .water }
        if focus.fast != nil { return .fasting }
        return .today
    }

    private func murky(_ water: WaterActivityAttributes.ContentState) -> Bool {
        !water.goalMet && water.behindAt <= Date.now
    }

    // MARK: Lock Screen

    private let timerTint = Color(hex: "#F2B45C")

    /// Counts down on its own; paused, the time left stands still; done, it says so.
    @ViewBuilder
    private func timerFigure(_ t: NOOPActivityAttributes.Countdown) -> some View {
        if t.done {
            Text("Time's up")
        } else if let left = t.pausedRemaining {
            Text(Duration.seconds(left).formatted(.time(pattern: left >= 3600 ? .hourMinuteSecond : .minuteSecond)))
        } else {
            Text(timerInterval: Date.now...max(t.endsAt, Date.now), countsDown: true)
        }
    }

    private func timerGlyph(_ t: NOOPActivityAttributes.Countdown) -> some View {
        Image(systemName: t.done ? "bell.fill" : t.pausedRemaining != nil ? "pause.fill" : "timer")
            .foregroundStyle(timerTint)
    }

    /// The timer card's buttons: +1 min and Stop while it runs, Done once time is up (vex, 27 Nov 2026).
    private func timerControls(_ t: NOOPActivityAttributes.Countdown) -> some View {
        HStack(spacing: 8) {
            if !t.done {
                Button(intent: AddTimerMinuteIntent()) {
                    Label("+1 min", systemImage: "plus")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(timerTint)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background(timerTint.opacity(0.18), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            Button(intent: StopTimerIntent()) {
                Label(t.done ? "Done" : "Stop", systemImage: t.done ? "checkmark" : "stop.fill")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .background(Color.white.opacity(0.13), in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    var lockScreen: some View {
        if let urge = focus.urge {
            SoberUrgeActivityLook.lockScreen(urge).padding()
        } else if let t = focus.timer {
            VStack(spacing: 10) {
                HStack(spacing: 14) {
                    timerGlyph(t).font(.title2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.label).font(.caption).foregroundStyle(StrandPalette.textSecondary)
                        timerFigure(t)
                            .font(.system(size: 30, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(StrandPalette.textPrimary)
                    }
                    Spacer(minLength: 4)
                    if !t.done {
                        Text(t.pausedRemaining != nil ? "Paused" : "Ends \(t.endsAt.formatted(date: .omitted, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(StrandPalette.textSecondary)
                    }
                }
                timerControls(t)
            }
            .padding()
        } else if let water = focus.water {
            let murky = murky(water)
            HStack(spacing: 14) {
                WaterActivityGlass(fraction: water.fraction, murky: murky)
                    .frame(width: 46, height: 46)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(WaterActivityLook.litres(water.drankMl, digits: 2))
                            .font(.system(size: 24, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(PanelInk.primary)
                        Text("of \(WaterActivityLook.litres(water.goalMl, digits: 1)) L")
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .foregroundStyle(PanelInk.copy)
                    }
                    WaterActivityLine(state: water, murky: murky)
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                WaterActivityButton(glassMl: water.glassMl, murky: murky)
            }
            .padding(16)
        } else if let streak = focus.streak {
            HStack(spacing: 14) {
                streakGlyph(streak.phase).font(.title)
                VStack(alignment: .leading, spacing: 2) {
                    Text(streak.title)
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundStyle(StrandPalette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(streak.detail)
                        .font(.caption)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                if streak.phase == .atRisk {
                    VStack(alignment: .trailing, spacing: 0) {
                        streakTimeLeft(until: streak.deadline)
                            .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(StrandPalette.statusWarning)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 92, alignment: .trailing)
                        Text("left").font(.caption2).foregroundStyle(StrandPalette.textSecondary)
                    }
                }
            }
            .padding()
        } else if let fast = focus.fast {
            FastActivityLook.lockScreen(fast).padding()
        }
    }

    // MARK: Dynamic Island

    @ViewBuilder
    var expandedLeading: some View {
        if let urge = focus.urge {
            SoberUrgeActivityLook.expandedLeading(urge)
        } else if let t = focus.timer {
            Label { Text(t.label) } icon: { timerGlyph(t) }
                .font(.subheadline).lineLimit(1).padding(.leading, 6)
        } else if let water = focus.water {
            HStack(spacing: 8) {
                WaterActivityGlass(fraction: water.fraction, murky: murky(water)).frame(width: 30, height: 30)
                Text(WaterActivityLook.litres(water.drankMl, digits: 2) + " L")
                    .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
            }
            .padding(.leading, 4)
        } else if let streak = focus.streak {
            Label { Text(streak.title) } icon: { streakGlyph(streak.phase) }
                .font(.subheadline).lineLimit(1).padding(.leading, 6)
        } else if let fast = focus.fast {
            FastActivityLook.expandedLeading(fast)
        }
    }

    @ViewBuilder
    var expandedTrailing: some View {
        if let t = focus.timer {
            timerFigure(t)
                .font(.system(.title3, design: .rounded).monospacedDigit())
                .foregroundStyle(timerTint)
                .frame(maxWidth: 110, alignment: .trailing)
                .padding(.trailing, 6)
        } else if let water = focus.water {
            WaterActivityButton(glassMl: water.glassMl, murky: murky(water))
        } else if let streak = focus.streak, streak.phase == .atRisk {
            streakTimeLeft(until: streak.deadline)
                .font(.system(.subheadline, design: .rounded).monospacedDigit())
                .foregroundStyle(StrandPalette.statusWarning)
                .frame(maxWidth: 80, alignment: .trailing)
                .padding(.trailing, 6)
        } else if let fast = focus.fast {
            FastActivityLook.expandedTrailing(fast)
        }
    }

    @ViewBuilder
    var expandedBottom: some View {
        if let urge = focus.urge {
            SoberUrgeActivityLook.buttons(urge).padding(.horizontal, 4)
        } else if let t = focus.timer {
            timerControls(t).padding(.horizontal, 4)
        } else if let water = focus.water {
            WaterActivityLine(state: water, murky: murky(water))
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 4)
        }
    }

    @ViewBuilder
    var compactLeading: some View {
        if focus.urge != nil {
            SoberUrgeActivityLook.glyph
        } else if let t = focus.timer {
            timerGlyph(t)
        } else if let water = focus.water {
            Image(systemName: "drop.fill").foregroundStyle(WaterActivityLook.tint(murky(water)))
        } else if let streak = focus.streak {
            streakGlyph(streak.phase)
        } else if focus.fast != nil {
            FastActivityLook.glyph
        }
    }

    @ViewBuilder
    var compactTrailing: some View {
        if let urge = focus.urge {
            SoberUrgeActivityLook.ring(urge, side: 20)
        } else if let t = focus.timer {
            Group {
                if t.done { Text("Done") } else { timerFigure(t) }
            }
            .monospacedDigit()
            .foregroundStyle(timerTint)
            .frame(maxWidth: 56)
        } else if let water = focus.water {
            Text(WaterActivityLook.litres(water.drankMl, digits: 2))
                .monospacedDigit()
                .foregroundStyle(WaterActivityLook.tint(murky(water)))
        } else if let streak = focus.streak {
            if streak.phase == .atRisk {
                streakTimeLeft(until: streak.deadline)
                    .monospacedDigit()
                    .foregroundStyle(StrandPalette.statusWarning)
                    .frame(maxWidth: 56)
            } else {
                Text("\(streak.days)").monospacedDigit()
            }
        } else if let fast = focus.fast {
            FastActivityLook.compactTrailing(fast)
        }
    }
}
