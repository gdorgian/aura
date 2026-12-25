import StrandDesign
import SwiftUI

// MARK: - Sleep lanes
//
// The night as one lane per stage, each run of a stage drawn at its true length, under the night's
// heart rate. The pulse line takes the colour of the stage the night was in at that moment, so a
// drop into deep sleep reads in the line itself. Tapping a lane picks that stage out of both.

struct NoopSleepLanes: View {
    let runs: [NoopRestRecord.StageRun]
    let span: ClosedRange<Date>
    let minutes: NoopRestRecord.StageMinutes
    /// The night's heart rate, oldest first; nil while loading, which keeps its place, and empty when none was recorded.
    let heart: [(time: Date, bpm: Double)]?
    /// Minutes from falling asleep until the pulse settled near its low (`NightHeartSettle`); nil when unknown.
    let settledMinutes: Int?
    @Binding var selected: Int?
    @Environment(\.noopGlow) private var glow
    @Environment(\.noopOutline) private var outline
    @Environment(\.noopKit) private var kit
    @Environment(\.noopNeon) private var neon

    /// The lanes in dots stand on the card itself.
    private var dotted: Bool { kit?.dotted == true }

    private static var names: [String] { [String(localized: "Awake"), String(localized: "Light"), String(localized: "REM"), String(localized: "Deep")] }
    /// Top to bottom: awake, REM, light, deep.
    private static let order = [0, 2, 1, 3]

    var body: some View {
        VStack(spacing: NoopSpace.xs) {
            if heart.map({ $0.count >= 2 }) ?? true {
                NoopSleepPulse(runs: runs, span: span, heart: heart ?? [], settledMinutes: settledMinutes, selected: selected)
            }
            ForEach(Self.order, id: \.self) { stage in lane(stage) }
        }
    }

    private func lane(_ stage: Int) -> some View {
        let color = (kit?.stageColors ?? NoopTodayNightCard.stageColors(neon: neon != nil))[stage]
        let total = max(1, minutes.asleep + minutes.awake)
        let value = [minutes.awake, minutes.light, minutes.rem, minutes.deep][stage]
        let on = selected == nil || selected == stage
        return Button {
            noopWithAnimation(NoopMotion.quick) { selected = selected == stage ? nil : stage }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(dotted ? Self.names[stage] : Self.names[stage].noopCaps)
                        .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                        .noopCapsTracking(dotted ? 0 : 1.1)
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text("\(Int((value / total * 100).rounded()))%")
                        .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(dotted ? NoopHTMLColor.copy : stage == 0 ? NoopHTMLColor.inkSoft : color)
                    Spacer()
                    Text(NoopRestRecord.duration(value))
                        .noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.ink)
                }
                // Outline's and Neon's bars are flat, as these already are.
                if dotted {
                    NoopKitDotStages(runs: runs.map { .init(stage: $0.stage, from: $0.from, to: $0.to) }, lanes: [stage], colors: kit?.stageColors ?? [])
                } else if glow != nil, !outline, neon == nil {
                    NoopGlowStageLine(runs: runs.filter { $0.stage == stage && $0.to >= $0.from }.map { $0.from...$0.to },
                                      color: stage == 0 ? .white : color)
                        .frame(height: 12)
                } else {
                    NoopSleepLaneTrack(runs: runs.filter { $0.stage == stage },
                                       color: stage == 0 ? Color.white.opacity(0.75) : color)
                        .frame(height: 20)
                }
            }
            .padding(.horizontal, dotted ? 0 : 12)
            .padding(.vertical, dotted ? 4 : 10)
            .background(Color.white.opacity(dotted ? 0 : selected == stage ? 0.07 : 0.035), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .opacity(on ? 1 : 0.4)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopPlainHitStyle())
        .accessibilityLabel("\(Self.names[stage]), \(NoopRestRecord.duration(value))")
        .accessibilityAddTraits(selected == stage ? .isSelected : [])
    }
}

/// One stage's runs on a faintly hatched track.
private struct NoopSleepLaneTrack: View {
    let runs: [NoopRestRecord.StageRun]
    let color: Color

    var body: some View {
        Canvas { context, size in
            let track = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 6, style: .continuous)
            context.fill(track, with: .color(.white.opacity(0.03)))
            var hatch = context
            hatch.clip(to: track)
            var lines = Path()
            var x = -size.height
            while x < size.width {
                lines.move(to: CGPoint(x: x, y: size.height))
                lines.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 5
            }
            hatch.stroke(lines, with: .color(.white.opacity(0.05)), lineWidth: 1)
            for run in runs {
                let x0 = CGFloat(run.from) * size.width, w = max(2, CGFloat(run.to - run.from) * size.width)
                let rect = CGRect(x: x0, y: 0, width: w, height: size.height)
                context.fill(Path(roundedRect: rect, cornerRadius: min(3, w / 2), style: .continuous), with: .color(color))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The night's heart rate, each stretch coloured by the stage the night was in, with its low marked.
private struct NoopSleepPulse: View {
    let runs: [NoopRestRecord.StageRun]
    let span: ClosedRange<Date>
    let heart: [(time: Date, bpm: Double)]
    let settledMinutes: Int?
    let selected: Int?
    @Environment(\.noopNeon) private var neon
    @Environment(\.noopKit) private var kit

    private var low: (time: Date, bpm: Double)? { heart.min { $0.bpm < $1.bpm } }

    /// "Low 53 · settled in 15m". The time of the single lowest reading is left out: on a flat night it
    /// can fall anywhere, while how soon the pulse settled says how quickly the body wound down.
    private func lowText(_ bpm: Int) -> String {
        guard let settledMinutes else { return String(localized: "Low \(bpm) bpm") }
        return String(localized: "Low \(bpm) · settled in \(NoopDurationText.short(minutes: settledMinutes))",
                      comment: "Night heart chart: the lowest pulse, and how long after falling asleep it settled near it")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(dotted ? "Heart rate" : "HEART RATE")
                    .noopCardFont(.sans(NoopType.caption, weight: .semibold))
                    .noopCapsTracking(dotted ? 0 : 1.1)
                    .foregroundStyle(dotted ? AnyShapeStyle(NoopHTMLColor.ink) : AnyShapeStyle(.noopCardFaint))
                Spacer()
                if let low {
                    Text(lowText(Int(low.bpm.rounded())))
                        .noopCardFont(.sans(NoopType.caption))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.copy)
                }
            }
            Group { if dotted, let kit { dots(kit) } else { chart } }.frame(height: 92)
                .opacity(heart.isEmpty ? 0 : 1)
        }
        .padding(.horizontal, dotted ? 0 : 12)
        .padding(.vertical, dotted ? 4 : 10)
        .background(Color.white.opacity(dotted ? 0 : 0.035), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var dotted: Bool { kit?.dotted == true }

    /// White columns on a scale from just under the night's low, the picked stage's brighter than the rest.
    private func dots(_ kit: NoopThemeRecipe) -> some View {
        let values = heart.map(\.bpm), low = ((values.min() ?? 50) - 5) / 5, high = ((values.max() ?? 80) + 2) / 5
        let scale = low.rounded(.down) * 5...high.rounded(.up) * 5, length = span.upperBound.timeIntervalSince(span.lowerBound)
        let step: Double = scale.upperBound - scale.lowerBound > 30 ? 20 : 10
        return HStack(spacing: 0) {
            GeometryReader { proxy in
                NoopKitDotColumns(columns: NoopKitDotColumns.bars(heart.map { ($0.time, $0.bpm) }, from: span.lowerBound, to: span.upperBound,
                                                                  count: Int(proxy.size.width / NoopKitDots.pitch), gap: 300, scale: scale) { at in
                    let part = at.timeIntervalSince(span.lowerBound) / length
                    return selected == nil || runs.first { part >= $0.from && part < $0.to }?.stage ?? 0 == selected ? .white : NoopKitDots.missing
                })
            }
            GeometryReader { proxy in
                ForEach(Array(stride(from: (scale.lowerBound / step).rounded(.down) * step + step, to: scale.upperBound, by: step)), id: \.self) { v in
                    Text(verbatim: "\(Int(v))").font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(kit.quiet).fixedSize()
                        .position(x: proxy.size.width - 8, y: proxy.size.height * (1 - (v - scale.lowerBound) / (scale.upperBound - scale.lowerBound)))
                }
            }
            .frame(width: 30)
            .dynamicTypeSize(.large)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var spoken: String {
        low.map { String(localized: "Heart rate through the night, lowest \(Int($0.bpm.rounded())) beats per minute") } ?? String(localized: "Heart rate through the night")
    }

    private var chart: some View {
        Canvas { context, size in
            let values = heart.map(\.bpm), stages = kit?.stageColors ?? NoopTodayNightCard.stageColors(neon: neon != nil)
            let lo = ((values.min() ?? 50) - 2).rounded(.down), hi = ((values.max() ?? 80) + 2).rounded(.up)
            let length = span.upperBound.timeIntervalSince(span.lowerBound)
            func x(_ t: Date) -> CGFloat { CGFloat(t.timeIntervalSince(span.lowerBound) / length) * size.width }
            func y(_ v: Double) -> CGFloat { size.height * CGFloat(1 - (v - lo) / max(1, hi - lo)) }
            // Quiet guides on round beats, labelled at the right end so the line keeps the lanes' width.
            let step: Double = hi - lo > 30 ? 10 : 5
            var v = (lo / step).rounded(.up) * step
            while v < hi {
                var g = Path()
                g.move(to: CGPoint(x: 0, y: y(v))); g.addLine(to: CGPoint(x: size.width, y: y(v)))
                context.stroke(g, with: .color(.white.opacity(0.06)), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                context.draw(Text("\(Int(v))").font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(.noopCardFaint),
                             at: CGPoint(x: size.width, y: y(v) - 2), anchor: .bottomTrailing)
                v += step
            }
            // The line, segment by segment in its stage's colour.
            func stage(at t: Date) -> Int {
                let f = t.timeIntervalSince(span.lowerBound) / length
                return runs.first { f >= $0.from && f < $0.to }?.stage ?? 0
            }
            func color(_ s: Int) -> Color {
                let base = s == 0 ? Color.white.opacity(0.7) : stages[s]
                return selected == nil || selected == s ? base : Color.white.opacity(0.12)
            }
            var i = 0
            while i < heart.count - 1 {
                let s = stage(at: heart[i].time)
                var path = Path()
                path.move(to: CGPoint(x: x(heart[i].time), y: y(heart[i].bpm)))
                var j = i + 1
                while j < heart.count {
                    // A gap of more than five minutes is a gap, not a line.
                    if heart[j].time.timeIntervalSince(heart[j - 1].time) > 300 { break }
                    path.addLine(to: CGPoint(x: x(heart[j].time), y: y(heart[j].bpm)))
                    if stage(at: heart[j].time) != s { break }
                    j += 1
                }
                context.stroke(path, with: .color(color(s)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                i = j
            }
            if let low, selected == nil {
                let p = CGPoint(x: x(low.time), y: y(low.bpm))
                context.fill(Path(ellipseIn: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)), with: .color(.white))
            }
        }
        .accessibilityLabel(spoken)
    }
}
