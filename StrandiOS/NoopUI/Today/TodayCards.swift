import Combine
import Foundation
import StrandAnalytics
import StrandDesign
import WhoopStore
import SwiftUI

enum Act2GlyphKind { case calendar, clock, moon, heart, lungs, spark }

struct Act2Glyph: View {
    let kind: Act2GlyphKind
    let size: CGFloat
    let color: Color

    init(_ kind: Act2GlyphKind, size: CGFloat, color: Color) {
        self.kind = kind
        self.size = size
        self.color = color
    }

    var body: some View {
        Canvas { context, canvas in
            let scale = min(canvas.width, canvas.height) / 24
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * scale, y: y * scale) }
            var path = Path()
            switch kind {
            case .calendar:
                path.addRect(CGRect(x: 5 * scale, y: 7.5 * scale, width: 14 * scale, height: 12.5 * scale))
                path.move(to: point(5, 11)); path.addLine(to: point(19, 11))
                path.move(to: point(8.6, 4.5)); path.addLine(to: point(8.6, 8.5))
                path.move(to: point(15.4, 4.5)); path.addLine(to: point(15.4, 8.5))
            case .clock:
                path.addEllipse(in: CGRect(x: 4.4 * scale, y: 4.4 * scale, width: 15.2 * scale, height: 15.2 * scale))
                path.move(to: point(12, 7.6)); path.addLine(to: point(12, 12.5)); path.addLine(to: point(15, 14.5))
            case .moon:
                // Exact SVG arcs from the HTML mask:
                // M20 14.5 A8.5 8.5 0 0 1 9.5 4 a8.5 8.5 0 1 0 10.5 10.5z
                path.move(to: point(20, 14.5))
                path.addArc(
                    center: point(17.67617498, 6.32382502),
                    radius: 8.5 * scale,
                    startAngle: .degrees(74.13383814),
                    endAngle: .degrees(195.86616186),
                    clockwise: false
                )
                path.addArc(
                    center: point(11.82382502, 12.17617498),
                    radius: 8.5 * scale,
                    startAngle: .degrees(254.13383814),
                    endAngle: .degrees(15.86616186),
                    clockwise: true
                )
                path.closeSubpath()
            case .heart:
                path.move(to: point(12, 20))
                path.addCurve(to: point(5, 10.6), control1: point(8, 17.5), control2: point(5, 14.2))
                path.addCurve(to: point(12, 8), control1: point(5, 6.1), control2: point(10, 5.1))
                path.addCurve(to: point(19, 10.6), control1: point(14, 5.1), control2: point(19, 6.1))
                path.addCurve(to: point(12, 20), control1: point(19, 14.2), control2: point(16, 17.5))
            case .lungs:
                path.move(to: point(12, 4)); path.addLine(to: point(12, 12))
                path.move(to: point(8.6, 20))
                path.addCurve(to: point(5, 16.6), control1: point(6.6, 20), control2: point(5, 18.6))
                path.addCurve(to: point(7.5, 9.9), control1: point(5, 13.9), control2: point(5.9, 11.5))
                path.addCurve(to: point(9.6, 10.8), control1: point(8.3, 9), control2: point(9.6, 9.6))
                path.addLine(to: point(9.6, 17.7))
                path.addCurve(to: point(8.6, 20), control1: point(9.6, 19), control2: point(9.1, 20))
                path.move(to: point(15.4, 20))
                path.addCurve(to: point(19, 16.6), control1: point(17.4, 20), control2: point(19, 18.6))
                path.addCurve(to: point(16.5, 9.9), control1: point(19, 13.9), control2: point(18.1, 11.5))
                path.addCurve(to: point(14.4, 10.8), control1: point(15.7, 9), control2: point(14.4, 9.6))
                path.addLine(to: point(14.4, 17.7))
                path.addCurve(to: point(15.4, 20), control1: point(14.4, 19), control2: point(14.9, 20))
            case .spark:
                path.move(to: point(12, 3.5)); path.addLine(to: point(13.6, 9)); path.addLine(to: point(19, 10.6))
                path.addLine(to: point(13.6, 12)); path.addLine(to: point(12, 17.5)); path.addLine(to: point(10.4, 12))
                path.addLine(to: point(5, 10.6)); path.addLine(to: point(10.4, 9)); path.closeSubpath()
            }
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.7 * scale, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size)
    }
}

struct Act2CSSChevron: View {
    enum Direction { case left, right }
    var direction: Direction = .right
    let size: CGFloat
    let color: Color

    var body: some View {
        Canvas { context, canvas in
            var path = Path()
            if direction == .right {
                path.move(to: CGPoint(x: 1, y: 0.8))
                path.addLine(to: CGPoint(x: canvas.width - 1, y: canvas.height / 2))
                path.addLine(to: CGPoint(x: 1, y: canvas.height - 0.8))
            } else {
                path.move(to: CGPoint(x: canvas.width - 1, y: 0.8))
                path.addLine(to: CGPoint(x: 1, y: canvas.height / 2))
                path.addLine(to: CGPoint(x: canvas.width - 1, y: canvas.height - 0.8))
            }
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.6, lineCap: .square, lineJoin: .miter))
        }
        .frame(width: size, height: size)
    }
}

struct Act2BackBar: View {
    let label: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            NoopBackButton(action: action)
            NoopBackTitle(label)
            Spacer()
        }
        .padding(.horizontal, -2)
        .padding(.top, -2)
    }
}

struct Act2VitalDeltaChip: View {
    let text: String
    let outside: Bool
    var good = true
    @Environment(\.noopNeon) private var neon
    /// Handoff primitive §6 and the Act 2 drawing: two states only — aura inside your zone, amber outside
    /// it — as the hue at 12 % with a 0.5 pt border of the hue. (`good` is kept for callers; a move inside
    /// the zone is not a finding, so it does not get a colour of its own.)
    var body: some View {
        let hue = outside ? NoopHTMLColor.warm : neon == nil ? NoopHTMLColor.blue : .white
        Text(text.noopLocalized)
            .noopCardFont(.sans(NoopType.eyebrow, weight: .semibold))
            .foregroundStyle(outside ? Color(hex: 0xF3C888) : neon == nil ? NoopHTMLColor.blueLight : .white)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(hue.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(hue.opacity(0.26), lineWidth: 0.5))
    }
}

struct Act2HeartbeatSample {
    let scale: CGFloat
    let glow: Double

    init(elapsed: TimeInterval, reduceMotion: Bool) {
        guard !reduceMotion else { scale = 1; glow = 0.45; return }
        let p = elapsed.truncatingRemainder(dividingBy: 1.05) / 1.05
        let keys = [0.0, 0.09, 0.18, 0.27, 0.42, 1.0]
        let scales = [1.0, 1.05, 1.01, 1.035, 1.0, 1.0]
        let glows = [0.45, 0.8, 0.55, 0.72, 0.45, 0.45]
        let upper = max(1, keys.firstIndex(where: { $0 >= p }) ?? keys.count - 1)
        let amount = Act2MotionMath.cssEase((p - keys[upper - 1]) / max(0.0001, keys[upper] - keys[upper - 1]))
        scale = CGFloat(scales[upper - 1] + (scales[upper] - scales[upper - 1]) * amount)
        glow = glows[upper - 1] + (glows[upper] - glows[upper - 1]) * amount
    }
}

enum Act2MotionMath {
    static func cssEase(_ progress: Double) -> Double {
        let x = min(1, max(0, progress))
        var lo = 0.0, hi = 1.0, t = x
        for _ in 0..<12 {
            t = (lo + hi) / 2
            if cubic(t, 0.42, 0.58) < x { lo = t } else { hi = t }
        }
        return cubic(t, 0, 1)
    }

    private static func cubic(_ t: Double, _ a: Double, _ b: Double) -> Double {
        let u = 1 - t
        return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t
    }
}

enum Act2ChargePalette {
    static func color(forCharge charge: Int) -> Color {
        let heat = min(1, max(0, (58 - Double(charge)) / 40))
        if heat < 0.03 { return NoopHTMLColor.blue }
        let rgb = components(forHeat: heat)
        return Color(.sRGB, red: rgb.0 / 255, green: rgb.1 / 255, blue: rgb.2 / 255, opacity: 1)
    }

    static func components(forHeat heat: Double) -> (Double, Double, Double) {
        let ramp = [
            (47.0, 178.0, 240.0),
            (224.0, 138.0, 155.0),
            (242.0, 180.0, 92.0),
            (240.0, 116.0, 44.0)
        ]
        let stops = [0.0, 0.5, 0.78, 1.0]
        for index in 1..<ramp.count where heat <= stops[index] || index == ramp.count - 1 {
            let amount = min(1, max(0, (heat - stops[index - 1]) / (stops[index] - stops[index - 1])))
            return (
                (ramp[index - 1].0 + (ramp[index].0 - ramp[index - 1].0) * amount).rounded(),
                (ramp[index - 1].1 + (ramp[index].1 - ramp[index - 1].1) * amount).rounded(),
                (ramp[index - 1].2 + (ramp[index].2 - ramp[index - 1].2) * amount).rounded()
            )
        }
        return ramp[0]
    }
}

/// Today's "What today has cost" card over a measured reading. Same box, type and bar as the
/// prototype card; every word comes from `NoopEnergyReading`'s designed cases.
struct NoopTodayEnergyCard: View {
    let record: NoopDayRecord
    let action: () -> Void

    private var reading: NoopEnergyReading? {
        NoopEnergyReading.make(record.energy, confirmed: record.energyConfirmed, past: record.dayEnd != nil,
                               since: record.energy.flatMap { NoopCycleDay.date($0.day) })
    }

    var body: some View {
        let _ = NoopAutoScroll.logsBodies ? Self._printChanges() : ()
        Button(action: action) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(alignment: .firstTextBaseline) {
                    NoopSectionLabel(record.dayEnd == nil && record.cycleShift == 0 ? "Calories since midnight" : "Calories")
                    Spacer()
                    if let chip = reading?.chip {
                        NoopEnergyChip(label: chip, calibrating: reading?.chipCalibrating ?? false)
                    }
                }
                if reading == nil && !record.energyConfirmed {
                    // Without a confirmed profile there is nothing to estimate from: say the one step
                    // that fills the card rather than hold a full card's height for a dash.
                    Text("Confirm your body profile and Aura estimates what today has cost.")
                        .noopCardFont(.sans(NoopType.footnote))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .lastTextBaseline, spacing: 7) {
                            Text(reading?.hero ?? "\u{2014}")
                                .noopCardFont(.outfit200(40)).tracking(-1.4)
                                .foregroundStyle(NoopHTMLColor.ink)
                                .monospacedDigit()
                            if reading != nil {
                                Text("kcal").noopCardFont(.sans(NoopType.caption))
                                    .foregroundStyle(NoopHTMLColor.copy.opacity(0.82))
                            }
                        }
                        .frame(minHeight: 40, alignment: .bottom)
                        if let note = reading?.heroNote {
                            Text(note.noopLocalized)
                                .noopCardFont(.sans(NoopType.caption))
                                .foregroundStyle(NoopHTMLColor.copy.opacity(0.82))
                        }
                    }
                }
                if let reading { NoopEnergyReadingLines(reading: reading) }
            }
            .padding(.horizontal, NoopSpace.cardPadding).padding(.top, 16).padding(.bottom, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .noopCardFill(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
            .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous)
                .strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
        }
        .buttonStyle(NoopHTMLPressStyle())
    }
}

/// A reading's split into resting and moving, its key, where the day is heading and how much of it was seen: the
/// lines under the figure on Today's Energy card, and under the figure on the Energy page's side before the fold
/// on a split window. No stack of its own, so the lines take the spacing of the stack they sit in.
struct NoopEnergyReadingLines: View {
    let reading: NoopEnergyReading

    var body: some View {
        if !reading.segments.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                GeometryReader { proxy in
                    HStack(spacing: 2) {
                        ForEach(Array(reading.segments.enumerated()), id: \.offset) { _, seg in
                            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Self.color(seg.kind))
                                .frame(width: max(0, (proxy.size.width - 2) * seg.fraction))
                        }
                    }
                }
                .frame(height: 6)
                HStack(spacing: 12) {
                    ForEach(Array(reading.legend.enumerated()), id: \.offset) { _, item in
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(Self.color(item.kind)).frame(width: 7, height: 7)
                            Text(item.label.noopLocalized).noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy)
                                .monospacedDigit()
                        }
                    }
                }
            }
        }
        if !reading.projection.isEmpty {
            Text(reading.projection.noopLocalized)
                .noopCardFont(.sans(NoopType.caption))
                .foregroundStyle(reading.projectionIsLive ? Color(hex: 0xB7C3C9) : NoopHTMLColor.copy)
                .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
        }
        Text(reading.coverage.noopLocalized)
            .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy.opacity(0.82))
            .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
    }

    static func color(_ kind: NoopEnergyReading.Kind) -> Color {
        switch kind {
        case .basal: NoopHTMLColor.blue
        case .active: Color(hex: 0x9FE2FB)
        case .basalSoft: NoopHTMLColor.blue.opacity(0.42)
        case .activeSoft: Color(hex: 0x9FE2FB).opacity(0.46)
        case .hairline: Color.white.opacity(0.08)
        }
    }
}

/// The energy confidence chip, in the act's aura hue (20-primitives §15).
struct NoopEnergyChip: View {
    let label: String
    let calibrating: Bool

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(NoopHTMLColor.blue.opacity(calibrating ? 0.42 : 0.75)).frame(width: 5, height: 5)
            Text(label.noopLocalized)
                .noopCardFont(.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(0.5).monospacedDigit()
                .foregroundStyle(calibrating ? Color(hex: 0x8B958F) : Color(hex: 0x9FE2FB))
        }
        .padding(.leading, 8).padding(.trailing, 9).padding(.vertical, 4)
        .background(NoopHTMLColor.blue.opacity(calibrating ? 0.07 : 0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(NoopHTMLColor.blue.opacity(calibrating ? 0.22 : 0.3), lineWidth: 0.5))
    }
}

/// "A reading, now": the HTML's bounded minute, run on the app's real spot capture — the strap's live
/// R-R, cleaned by `HRVAnalyzer` exactly as the old HRV snapshot screen did, and banked under the same
/// "hrv_snapshot" series when it takes. A capture that does not take saves nothing.
struct Act2SpotReadingCard: View {
    /// Last night's variability, for the "Last night" figure beside the result.
    let lastNight: String
    /// The wearer has a Fitbit and no strap (`NoopStraps.fitbitOnly`).
    let fitbitOnly: Bool
    @Environment(AppModel.self) private var model
    /// Bonded state only. The R-R feed comes through `onRRPackets`, which watches the packet count in a body of
    /// its own, so this card is not redrawn for each packet.
    @Environment(NoopLiveGlance.self) private var glance

    private enum Phase: Equatable { case idle, run, done, fail }
    @State private var phase: Phase = .idle
    @State private var buffer: [Int] = []
    @State private var start: ContinuousClock.Instant?
    @State private var left = HRVSnapshot.captureSeconds
    @State private var clean = 0
    @State private var value: Double?
    @Environment(\.noopNeon) private var neon
    private var faint: Color { neon == nil ? Color(hex: 0x8B958F) : NoopHTMLColor.copy }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(phase == .run ? "Reading \u{2014} hold still" : "A reading, now")
                        .noopCardFont(.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    Text(subtitle.noopLocalized)
                        .noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint)
                        .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button(action: tap) {
                    Text(buttonText.noopLocalized)
                        .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(phase == .run ? Color(hex: 0xC6CEC9) : neon == nil ? NoopHTMLColor.blueLight : .white)
                        .padding(.horizontal, 14).frame(minHeight: 36)
                        .background((phase == .run || neon != nil ? Color.white : NoopHTMLColor.blue).opacity(0.16),
                                    in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous)
                            .strokeBorder((phase == .run || neon != nil ? Color.white : NoopHTMLColor.blue).opacity(0.4), lineWidth: 0.5))
                }
                .buttonStyle(NoopPlainHitStyle())
                .disabled(!glance.bonded && phase != .run)
                .opacity(!glance.bonded && phase != .run ? 0.45 : 1)
            }
            if phase == .run {
                VStack(alignment: .leading, spacing: 11) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("0:" + (left < 10 ? "0" : "") + "\(left)")
                            .noopCardFont(.outfit200(34)).tracking(-1)
                            .foregroundStyle(neon == nil ? NoopHTMLColor.blueLight : .white).monospacedDigit()
                        Spacer()
                        Text("\(clean) clean beats")
                            .noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint).monospacedDigit()
                    }
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.07))
                            Capsule().fill(neon == nil ? NoopHTMLColor.blue : .white)
                                .frame(width: proxy.size.width * CGFloat(HRVSnapshot.captureSeconds - left)
                                       / CGFloat(HRVSnapshot.captureSeconds))
                        }
                    }
                    .frame(height: 4)
                    Text("Rest your arm and breathe normally. Moving does not spoil it \u{2014} it just makes the minute longer.")
                        .noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint)
                        .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                }
            }
            if phase == .done, let value {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .bottom, spacing: 16) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(Int(value.rounded())) ms").noopCardFont(.outfit200(38)).tracking(-1.3).monospacedDigit()
                            NoopSectionLabel("Just now")
                        }
                        Rectangle().fill(Color.white.opacity(0.1)).frame(width: 0.5, height: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(lastNight.noopLocalized).noopCardFont(.outfit(NoopType.title2, weight: .light)).tracking(-0.8)
                                .foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
                            NoopSectionLabel("Last night")
                        }
                    }
                    Text("A minute sitting up and a whole night lying down were not taken under the same conditions. Read this one against your other daytime readings, not against the night.")
                        .noopCardFont(.sans(NoopType.caption)).foregroundStyle(faint)
                        .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                }
            }
            if phase == .fail {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Not enough clean beats").noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                    Text("Nothing was saved. Sit down, rest the arm, and it usually takes on the second go.")
                        .noopCardFont(.sans(NoopType.caption)).foregroundStyle(faint)
                        .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The shared clear glass, tinted blue while a reading runs. The tint changes only with the phase.
        .modifier(NoopStackSurface(tint: phase == .run ? NoopHTMLColor.blue : .clear, radius: NoopRadius.panel))
        .onRRPackets(model.live) { rr in
            guard phase == .run, let ms = elapsedMs(), HRVSnapshot.captureWindowOpen(elapsedMs: ms) else { return }
            buffer.append(contentsOf: rr)
            clean = HRVAnalyzer.analyze(rawRR: buffer.map(Double.init),
                                        maxRejectedFraction: HRVAnalyzer.defaultSpotMaxRejectedFraction).nClean
        }
        // Ticks only while a reading runs: an always-on timer woke the main thread four times a second
        // for as long as the card was on screen.
        .task(id: phase == .run) {
            while phase == .run, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard phase == .run, let ms = elapsedMs() else { return }
                left = HRVSnapshot.remainingSeconds(elapsedMs: ms)
                if left == 0 { finish(ms) }
            }
        }
        .onDisappear { if phase == .run { stop() } }
    }

    /// Why no reading can start for a Fitbit, or nil. Says only what Aura gets: whether a Fitbit sends the time between
    /// beats is not known. A connected strap always runs it.
    static func blockedReason(strapConnected: Bool, fitbitOnly: Bool, fitbitStreaming: Bool) -> String? {
        guard !strapConnected, fitbitOnly || fitbitStreaming else { return nil }
        return String(localized: "This reading needs the time between heartbeats, and Aura gets only heart rate from your Fitbit.")
    }

    private var subtitle: String {
        if phase == .idle, let reason = Self.blockedReason(strapConnected: glance.connected, fitbitOnly: fitbitOnly,
                                                           fitbitStreaming: glance.fitbitLive) { return reason }
        return switch phase {
        case .run: "Counting clean beats. Stop any time; nothing is kept from a part-reading."
        case .done: "Sixty seconds of held-still beats, computed the same way as the overnight figure."
        case .fail: "Sixty seconds of held-still beats. This one did not take."
        case .idle: "About a minute, sitting still. Same maths as the overnight figure, so the two can sit side by side."
        }
    }

    private var buttonText: String {
        switch phase { case .run: "Stop"; case .idle: "Start"; case .fail: "Try again"; case .done: "Again" }
    }

    private func tap() {
        if phase == .run { stop(); return }
        guard glance.bonded else { return }
        buffer = []; clean = 0; value = nil
        left = HRVSnapshot.captureSeconds
        start = ContinuousClock().now
        phase = .run
        ScreenIdle.keepAwake(true)
    }

    private func stop() {
        phase = .idle; start = nil; buffer = []
        ScreenIdle.keepAwake(false)
    }

    private func elapsedMs() -> Int? {
        guard let start else { return nil }
        let c = (ContinuousClock().now - start).components
        return Int(c.seconds) * 1000 + Int(c.attoseconds / 1_000_000_000_000_000)
    }

    private func finish(_ ms: Int) {
        ScreenIdle.keepAwake(false)
        start = nil
        let raw = buffer.map(Double.init)
        let result: HRVAnalyzer.HRVResult? = HRVAnalyzer.spotCaptureOverCounted(beatTimeMs: raw.reduce(0, +), captureMs: Double(ms))
            ? nil : HRVAnalyzer.analyze(rawRR: raw, maxRejectedFraction: HRVAnalyzer.defaultSpotMaxRejectedFraction)
        guard let rmssd = result?.rmssd else { phase = .fail; return }
        value = rmssd
        phase = .done
        let point = MetricPoint(day: Repository.dayString(Date()), key: HRVSnapshot.metricKey, value: rmssd)
        Task {
            guard let store = await model.repo.storeHandle() else { return }
            do { _ = try await store.upsertMetricSeries([point], deviceId: HRVSnapshot.sourceId) } catch {
                NoopToastCenter.shared.show(String(localized: "The reading could not be saved."),
                                            symbol: "exclamationmark.triangle")
                return
            }
            await model.repo.refresh()
        }
    }
}

/// The Heart hero with a measured pulse: the design's beating figure and glow, without the example
/// person's zone line or beat-to-beat figure (nothing streams R-R to the phone live).
struct Act2LiveHeartHero: View {
    let anchor: Date
    let bpm: Int?
    let caption: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noopOutline) private var outline

    var body: some View {
        if outline { NoopOutlineHeart(bpm: bpm, caption: caption) } else { beating }
    }

    private var beating: some View {
        NoopAnimatedTimeline(minimumInterval: reduceMotion ? 1 : 1.0 / 30.0, paused: bpm == nil) { timeline in
            let beat = Act2HeartbeatSample(elapsed: max(0, timeline.date.timeIntervalSince(anchor)),
                                           reduceMotion: reduceMotion || bpm == nil)
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(bpm.map(String.init) ?? "\u{2014}")
                    .font(NoopHTMLFont.outfit200(64))
                    .tracking(-2.88)
                    .monospacedDigit()
                    .frame(minHeight: 64)
                    .scaleEffect(beat.scale)
                    .background {
                        Ellipse()
                            .fill(RadialGradient(colors: [NoopHTMLColor.blue.opacity(0.28), .clear], center: .center, startRadius: 0, endRadius: 60))
                            .frame(width: 120, height: 90)
                            .opacity(bpm == nil ? 0 : beat.glow)
                    }
                Text(caption.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(NoopHTMLColor.copy)
                Spacer()
            }
        }
    }
}

struct Act2WeightedZoneBar: View {
    let zones: [Act2HeartZone]
    @Environment(\.noopOutline) private var outline
    var body: some View {
        GeometryReader { proxy in
            let total = CGFloat(max(1, zones.reduce(0) { $0 + $1.weight }))
            HStack(spacing: 3) {
                ForEach(zones, id: \.name) { zone in
                    Rectangle()
                        .fill(zone.color)
                        .frame(width: max(0, (proxy.size.width - CGFloat(zones.count - 1) * 3) * CGFloat(zone.weight) / total))
                }
            }
            // Outline's bars are flat with hardly rounded ends.
            .clipShape(outline ? AnyShape(RoundedRectangle(cornerRadius: 2.5)) : AnyShape(Capsule()))
        }
        .frame(height: 12)
    }
}

// Source of truth: current `Noop Act 2 - The Day.dc.html` boxOrb/boxGlow/boxRing/drift
// keyframes, markup 101–117, and runtime formulas 742–853, cross-checked by noop-gauge.js.
// Keep this as a formula port; visual approximations drift out of phase with the gauge.

struct Act2VitalCard: View {
    let vital: Act2Vital
    @Environment(\.noopOutline) private var outline
    @Environment(\.noopNeon) private var neon
    /// The band and the dot are white on a Neon card, whose own colour says which signal it is.
    private var mark: Color { neon != nil ? .white : glows ? topic?.bright ?? NoopHTMLColor.blue : NoopHTMLColor.blue }
    @Environment(\.noopGlow) private var topic
    @Environment(\.noopGlows) private var glows

    var body: some View {
        if outline, let topic { NoopOutlineVitalCard(vital: vital, topic: topic) } else { card }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(vital.name.noopLocalized).noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                Spacer()
                Text(vital.window.noopLocalized).noopCardFont(.sans(NoopType.eyebrow)).foregroundStyle(.noopCardFaint)
            }
            HStack(alignment: .firstTextBaseline) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(vital.value.noopLocalized)
                        .noopCardFont(.outfit(NoopType.title2, weight: .light))
                        .tracking(-0.7)
                        .foregroundStyle(vital.outside ? Color(hex: 0xF3C888) : NoopHTMLColor.ink)
                        .monospacedDigit()
                        .frame(minHeight: 25)
                        .noopGlowFigure(vital.value.noopLocalized, pitch: 4.2, color: vital.outside ? Color(hex: 0xF3C888) : NoopHTMLColor.ink)
                    Text(vital.unit.noopLocalized).noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint)
                }
                Spacer()
                if !vital.delta.isEmpty {
                    Act2VitalDeltaChip(text: vital.delta, outside: vital.outside, good: vital.deltaIsGood)
                }
            }
            VStack(spacing: 6) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(neon == nil ? 0.06 : 0.14)).frame(height: 4)
                        Capsule().fill(mark.opacity(neon == nil ? 0.3 : 0.42))
                            .frame(width: proxy.size.width * vital.bandWidth, height: 4)
                            .offset(x: proxy.size.width * vital.bandStart)
                        if vital.baseline >= 0 {
                            Rectangle().fill(NoopHTMLColor.ink.opacity(0.55)).frame(width: 2, height: 16)
                                .offset(x: proxy.size.width * vital.baseline - 1)
                        }
                        ZStack {
                            Circle()
                                .fill((vital.outside ? Color(hex: 0xF2B45C) : mark).opacity(0.16))
                                .frame(width: 22, height: 22)
                            Circle()
                                .fill(vital.outside ? Color(hex: 0xF2B45C) : mark)
                                .frame(width: 14, height: 14)
                                .shadow(color: .black.opacity(0.4), radius: 3, y: 2)
                        }
                            .offset(x: proxy.size.width * vital.position - 11)
                    }
                    .frame(height: 22)
                }
                .frame(height: 22)

                GeometryReader { proxy in
                    ZStack(alignment: .topLeading) {
                        Text(vital.lowLabel.noopLocalized)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if vital.baseline >= 0 {
                            Text(vital.baselineLabel.noopLocalized)
                                .foregroundStyle(NoopHTMLColor.ink.opacity(neon == nil ? 0.5 : 0.8))
                                .fixedSize()
                                .position(x: proxy.size.width * vital.baseline, y: 6.5)
                        }
                        Text(vital.highLabel.noopLocalized)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .noopCardFont(.sans(NoopType.eyebrow))
                    .foregroundStyle(.noopCardFaint)
                    .monospacedDigit()
                }
                .frame(height: 13)
            }

            if !vital.plain.isEmpty {
                Text(vital.plain.noopLocalized)
                    .noopCardFont(.sans(NoopType.caption))
                    .foregroundStyle(.noopCardFaint)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .padding(.top, 15)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .noopCardGround(vital.outside ? Color(hex: 0xF2B45C).opacity(0.05) : NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).stroke(vital.outside ? Color(hex: 0xF2B45C).opacity(0.26) : NoopHTMLColor.border, lineWidth: 0.5))
    }
}
