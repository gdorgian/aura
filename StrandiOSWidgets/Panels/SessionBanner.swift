import SwiftUI
import AppIntents
import StrandDesign

/// The recorded-session banner's views, apart from its ActivityKit wiring so the Debug widget board can draw
/// every sport's face inside the app (`--noop-widget-board`), like `LiftBanner`.
///
/// Each sport wears the figures that mean something for it (`NOOPActivityAttributes.Workout.Kind`): a run
/// reads pace and distance, a ride speed, a rower a 500 m split, a court or a class its strain. The clock always
/// leads, the heart rate sits top right in the colour of its zone. Cardio and every sport but weights are
/// Aura blue; weights are volt green.
struct SessionBanner {
    typealias Workout = NOOPActivityAttributes.Workout

    /// The heart rate as the banner shows it, worked out by the caller from the reading's age and the zones.
    struct Pulse {
        var bpm: Int?
        var zoneText: String
        var zoneInk: Color
        var tone: Color
    }

    struct Figure: Hashable {
        var value: String
        var label: String
    }

    let sky = Color(.sRGB, red: 143 / 255, green: 211 / 255, blue: 245 / 255, opacity: 1)
    let skyInk = Color(.sRGB, red: 4 / 255, green: 18 / 255, blue: 26 / 255, opacity: 1)
    let volt = Color(.sRGB, red: 210 / 255, green: 240 / 255, blue: 74 / 255, opacity: 1)
    let voltInk = Color(.sRGB, red: 22 / 255, green: 28 / 255, blue: 5 / 255, opacity: 1)
    let quiet = Color(.sRGB, red: 127 / 255, green: 138 / 255, blue: 133 / 255, opacity: 1)
    let secondary = Color(.sRGB, red: 198 / 255, green: 206 / 255, blue: 201 / 255, opacity: 1)
    let heartRed = Color(.sRGB, red: 255 / 255, green: 69 / 255, blue: 86 / 255, opacity: 1)
    let reachedGreen = Color(.sRGB, red: 46 / 255, green: 204 / 255, blue: 128 / 255, opacity: 1)

    static let dash = "\u{2013}"
    static let paceDash = "\u{2013}:\u{2013}\u{2013}"

    func kind(_ w: Workout) -> Workout.Kind { w.kind ?? .steady }

    func accent(_ w: Workout) -> Color { kind(w) == .strength ? volt : sky }

    func accentInk(_ w: Workout) -> Color { kind(w) == .strength ? voltInk : skyInk }

    // MARK: Figures

    /// The figures after the clock, in the order they read. Never more than two, so three columns fit any width.
    func figures(_ w: Workout) -> [Figure] {
        switch kind(w) {
        case .foot:
            [Figure(value: split(w.secPerKm.map { $0 * unit(w) / 1000 }), label: miles(w) ? "pace /mi" : "pace /km"), distance(w)]
        case .glide:
            [Figure(value: speed(w.secPerKm.map { $0 * unit(w) / 1000 }), label: miles(w) ? "mph" : "km/h"), distance(w)]
        case .swim:
            [Figure(value: split(w.secPerKm.map { $0 / 10 }), label: "pace /100 m"), Figure(value: metres(w.meters), label: "m")]
        case .paddle:
            [Figure(value: split(w.secPerKm.map { $0 / 2 }), label: "split /500 m"), distance(w)]
        case .steady:
            [Figure(value: bpm(w.avgBpm), label: "avg bpm"), Figure(value: strain(w.strain), label: "strain")]
        case .burst, .strength:
            [Figure(value: strain(w.strain), label: "strain"), Figure(value: bpm(w.peakBpm), label: "peak bpm")]
        case .calm:
            [Figure(value: bpm(w.avgBpm), label: "avg bpm")]
        }
    }

    /// The distance, as the compact island shows it, for a sport that has a route.
    func distanceShort(_ w: Workout) -> (value: String, unit: String)? {
        switch kind(w) {
        case .foot, .glide, .paddle: (short(w.meters.map { $0 * 1000 / unit(w) }), miles(w) ? "mi" : "km")
        case .swim: (metres(w.meters), "m")
        default: nil
        }
    }

    func miles(_ w: Workout) -> Bool { w.miles == true }

    /// Metres in the wearer's distance unit.
    func unit(_ w: Workout) -> Double { miles(w) ? 1609.344 : 1000 }

    private func distance(_ w: Workout) -> Figure {
        Figure(value: (max(0, w.meters ?? 0) / unit(w)).formatted(.number.precision(.fractionLength(2))), label: miles(w) ? "mi" : "km")
    }

    /// The island's narrow corner: two decimals under 10, one under 100, then whole.
    func short(_ meters: Double?) -> String {
        let k = max(0, meters ?? 0) / 1000
        let places = k < 10 ? 2 : k < 100 ? 1 : 0
        let step = pow(10, Double(places))
        return ((k * step).rounded(.down) / step).formatted(.number.precision(.fractionLength(places)))
    }

    func metres(_ meters: Double?) -> String {
        Int(max(0, meters ?? 0).rounded()).formatted(.number.grouping(.automatic))
    }

    /// Minutes and seconds of a pace or split; the dash until the app has one to send.
    func split(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite, seconds > 0, seconds < 3600 else { return Self.paceDash }
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    func speed(_ secPerUnit: Double?) -> String {
        guard let secPerUnit, secPerUnit.isFinite, secPerUnit > 0 else { return Self.dash }
        return (3600 / secPerUnit).formatted(.number.precision(.fractionLength(1)))
    }

    func bpm(_ value: Int?) -> String {
        guard let value, value > 0 else { return Self.dash }
        return "\(value)"
    }

    func strain(_ value: Double?) -> String {
        guard let value, value > 0 else { return Self.dash }
        return value.formatted(.number.precision(.fractionLength(1)))
    }

    static func clock(_ seconds: Int) -> String {
        let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    // MARK: Pieces

    /// The session's active time: a system timer while it runs (no push a second), a still figure once paused.
    func clock(_ w: Workout, size: CGFloat, tint: Color? = nil) -> some View {
        Group {
            if let paused = w.pausedElapsed {
                Text(Self.clock(paused))
            } else {
                Text(timerInterval: w.clockStart...Date.distantFuture, countsDown: false)
            }
        }
        .font(.custom(NoopSpecType.Face.outfitLight, fixedSize: size))
        .tracking(-size * 0.03)
        .monospacedDigit()
        .foregroundStyle(w.isPaused ? secondary : (tint ?? .white))
        .lineLimit(1)
    }

    private func label(_ text: String) -> some View {
        Text(text.noopLocalized)
            .font(.custom(NoopSpecType.Face.sansSemiBold, fixedSize: 11))
            .tracking(0.7)
            .textCase(String.noopHasCaps ? .uppercase : nil)
            .foregroundStyle(quiet)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }

    /// The clock and the sport's figures in equal columns, left-aligned, labels under the numbers.
    func figuresRow(_ w: Workout, size: CGFloat) -> some View {
        let ink: Color = w.isPaused ? secondary : .white
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                clock(w, size: size)
                    .minimumScaleFactor(0.7)
                label("time")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            ForEach(figures(w), id: \.label) { f in
                VStack(alignment: .leading, spacing: 2) {
                    Text(f.value)
                        .font(.custom(NoopSpecType.Face.outfitLight, fixedSize: size))
                        .tracking(-size * 0.03)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(f.value.contains(Self.dash) ? quiet : ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    label(f.label)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// The heart: red with its number while readings arrive, an outline and a dash once they stop.
    func heartFigure(_ pulse: Pulse, size: CGFloat) -> some View {
        HStack(alignment: .center, spacing: 5) {
            Image(systemName: pulse.bpm == nil ? "heart" : "heart.fill")
                .font(.system(size: size * 0.6, weight: .semibold))
                .foregroundStyle(pulse.bpm == nil ? quiet : heartRed)
                .shadow(color: pulse.bpm == nil ? .clear : heartRed.opacity(0.55), radius: 4)
            Text(pulse.bpm.map { "\($0)" } ?? Self.dash)
                .font(.custom(NoopSpecType.Face.outfitRegular, fixedSize: size))
                .tracking(-size * 0.02)
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(pulse.bpm == nil ? quiet : pulse.zoneInk)
                .lineLimit(1)
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pulse.bpm.map { "Heart rate \($0) beats a minute" } ?? "No heart rate")
    }

    /// The goal as a small ring and its words. A time goal's ring fills by itself from the session's clock;
    /// a distance goal moves when the app pushes its hundredths. A ring, not a bar: a linear ProgressView given
    /// the unbounded width some Live Activity regions propose lays out at a NaN origin and kills the extension.
    func goalLine(_ w: Workout) -> some View {
        let reached = w.goalReached == true
        return HStack(spacing: 6) {
            Group {
                if reached {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(reachedGreen)
                } else if w.isPaused || w.goalSeconds == nil {
                    ProgressView(value: min(1, max(0, w.goalFraction ?? pausedFraction(w))))
                        .progressViewStyle(.circular)
                } else if let s = w.goalSeconds {
                    ProgressView(timerInterval: w.clockStart...w.clockStart.addingTimeInterval(TimeInterval(s)),
                                 countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                        .progressViewStyle(.circular)
                }
            }
            .tint(accent(w))
            .frame(width: 14, height: 14)
            Text(reached ? "Goal reached" : (w.goalLabel ?? ""))
                .foregroundStyle(reached ? reachedGreen : secondary)
        }
    }

    private func pausedFraction(_ w: Workout) -> Double {
        guard let s = w.goalSeconds, s > 0, let p = w.pausedElapsed else { return 0 }
        return min(1, Double(p) / Double(s))
    }

    /// What the line under the sport says: paused, the goal, or the zone.
    @ViewBuilder
    func subline(_ w: Workout, pulse: Pulse) -> some View {
        Group {
            if w.isPaused {
                Text("Paused").foregroundStyle(secondary)
            } else if w.hasGoal {
                goalLine(w)
            } else {
                Text(pulse.zoneText).foregroundStyle(pulse.zoneInk)
            }
        }
        .font(.custom(NoopSpecType.Face.sansRegular, fixedSize: 12))
        .monospacedDigit()
        .lineLimit(1)
    }

    /// Pause/Resume acts in place; End opens the live screen, whose confirmation is what finishes a session,
    /// so a stray tap in a pocket can pause a run but never end it.
    func controls(_ w: Workout, height: CGFloat) -> some View {
        HStack(spacing: 8) {
            Button(intent: ToggleLiveSessionPauseIntent()) {
                Label(w.isPaused ? "Resume" : "Pause", systemImage: w.isPaused ? "play.fill" : "pause.fill")
                    .font(.custom(NoopSpecType.Face.sansSemiBold, fixedSize: 14))
                    .foregroundStyle(accentInk(w))
                    .frame(maxWidth: .infinity, minHeight: height)
                    .background(accent(w), in: Capsule())
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            Button(intent: OpenLiveSessionIntent()) {
                Label("End\u{2026}", systemImage: "stop.fill")
                    .font(.custom(NoopSpecType.Face.sansSemiBold, fixedSize: 14))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: height)
                    .background(Color.white.opacity(0.13), in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Faces

    /// The Lock Screen banner: the sport and its heart rate, the clock and the sport's figures, the two controls.
    /// Sized to stay inside the 160 pt iOS gives a Lock Screen Live Activity.
    func lockScreen(_ w: Workout, pulse: Pulse) -> some View {
        let tone = w.isPaused ? quiet : pulse.tone
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                ZStack {
                    Circle().fill(accent(w).opacity(w.isPaused ? 0.1 : 0.18))
                    Image(systemName: w.isPaused ? "pause.fill" : w.symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(w.isPaused ? quiet : accent(w))
                        .contentTransition(.symbolEffect(.replace))
                }
                .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(w.sport)
                        .font(.custom(NoopSpecType.Face.sansSemiBold, fixedSize: 15))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    subline(w, pulse: pulse)
                }
                Spacer(minLength: 8)
                heartFigure(pulse, size: 20)
            }
            figuresRow(w, size: 28)
            controls(w, height: 36)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(alignment: .topLeading) {
            RadialGradient(colors: [tone.opacity(w.isPaused ? 0.08 : 0.24), tone.opacity(0)],
                           center: .init(x: 0.08, y: 0.15), startRadius: 4, endRadius: 210)
        }
    }

    /// The expanded island's bottom: the same figures, smaller, then the controls. A goal sits in the island's
    /// top right corner instead (`expandedCorner`), so the island stays short.
    func expanded(_ w: Workout) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            figuresRow(w, size: 24)
            controls(w, height: 38)
        }
    }

    /// The expanded island's top right: the goal when one is set, else the zone, else Paused.
    func expandedCorner(_ w: Workout, pulse: Pulse) -> some View {
        subline(w, pulse: pulse)
            .minimumScaleFactor(0.8)
    }

    /// The compact island's left: the clock, in the sport's colour.
    func compactLeading(_ w: Workout) -> some View {
        clock(w, size: 14, tint: accent(w))
            .multilineTextAlignment(.leading)
            .frame(maxWidth: 54, alignment: .leading)
            .padding(.leading, 2)
    }

    /// The compact island's right: the distance for a sport with a route, else the heart rate.
    @ViewBuilder
    func compactTrailing(_ w: Workout, pulse: Pulse) -> some View {
        if let d = distanceShort(w) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(d.value)
                    .font(.custom(NoopSpecType.Face.outfitRegular, fixedSize: 14))
                    .fixedSize()
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(w.isPaused ? secondary : .white)
                Text(d.unit)
                    .font(.custom(NoopSpecType.Face.sansSemiBold, fixedSize: 11))
                    .foregroundStyle(quiet)
            }
            .lineLimit(1)
            .padding(.trailing, 2)
            .accessibilityElement(children: .combine)
        } else {
            heartFigure(pulse, size: 14)
                .padding(.trailing, 2)
        }
    }
}
