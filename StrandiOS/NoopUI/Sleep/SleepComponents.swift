import Foundation
import SwiftUI
import StrandDesign

// MARK: - Act 1 graphic components

struct Act1LinkRow: View {
    let title: String
    let detail: String?
    let glyph: NoopCanonicalGlyphName
    let action: () -> Void
    @Environment(\.noopNeon) private var neon

    var body: some View {
        Button(action: action) {
            if let neon {
                NoopNeonRow(title: title.noopLocalized, topic: neon, word: detail?.noopLocalized ?? "", lines: 3)
            } else {
                HStack(spacing: 13) {
                    NoopCanonicalGlyph(name: glyph, size: 21, color: NoopHTMLColor.night)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title.noopLocalized)
                            .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.ink)
                        if let detail {
                            Text(detail.noopLocalized)
                                .font(NoopHTMLFont.sans(NoopType.caption))
                                .foregroundStyle(NoopHTMLColor.copy)
                                .noopAct1LineBox(fontSize: 12, ratio: 1.5)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    NoopA4CSSChevron(direction: .right, color: NoopHTMLColor.chevronDim)
                }
                .padding(.horizontal, NoopSpace.cardPadding)
                .padding(.vertical, 15)
                .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).stroke(NoopHTMLColor.border, lineWidth: 0.5))
            }
        }
        .buttonStyle(NoopHTMLPressStyle())
    }
}

struct Act1SleepRing: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var motion = NoopMotionState.shared
    let hours: String
    let delta: String
    let progress: Double
    let selectedStage: Int?
    /// Measured stage per slice of the night. Nil draws the prototype sequence (seeded shell), or a
    /// single tone when `measured` is set and the night has no recorded timeline.
    var slices: [Int]? = nil
    /// Already translated: it carries the need as a duration.
    var needCaption: String? = String(localized: "the ring closes at your need \u{00B7} 7h 05m")
    /// Whether the delta chip takes the aura tint (over, or even).
    var closes: Bool? = nil
    /// Set by the production caller: when true and `slices` is nil the night has no timeline, so
    /// the arc is drawn as one tone rather than as an invented stage order.
    var measured = false

    var body: some View {
        Group {
            ZStack {
                Act1RingCanvas(progress: progress, selectedStage: selectedStage,
                               stages: slices, singleTone: measured && slices == nil)
                    .frame(width: 232, height: 232)

                VStack(spacing: 0) {
                    Text(hours.noopLocalized)
                        .font(NoopHTMLFont.act1Outfit200(46))
                        .tracking(-1.84)
                        .monospacedDigit()
                        // Held inside the ring's inner circle: "6 ч 49 мин" ran onto the arc at full size.
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .frame(maxWidth: Self.valueWidth)
                        .frame(minHeight: 46, alignment: .top)
                        .offset(y: -8)
                        .shadow(color: .black.opacity(0.6), radius: 12, y: 2)
                    Text("ASLEEP")
                        .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                        .noopCapsTracking(2.1)
                        .foregroundStyle(Color(hex: 0x93A0A6))
                        .padding(.top, 8)
                    Text(delta.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(deltaCloses ? NoopHTMLColor.blueLight : NoopHTMLColor.inkSoft)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            deltaCloses ? NoopHTMLColor.blue.opacity(0.13) : Color.white.opacity(0.07),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                }
                .accessibilityElement(children: .combine)

                if let needCaption {
                    Text(needCaption)
                        .font(NoopHTMLFont.sans(NoopType.eyebrow))
                        .foregroundStyle(NoopQuietInk())
                        // A long translation takes a second line instead of running off the page; centred under
                        // the ring in any column, where a fixed x held it to the phone's (Duo review, 17 Dec 2026).
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .padding(.horizontal, NoopSpace.gutter)
                        // Measured against the final HTML at 402 × 874: the caption's centre sits 19 pt
                        // below the ring box, just above the read-out card.
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .offset(y: 253)
                }
            }
            .background {
                NoopAmbientLayers(layers: Self.ambient, started: NoopAmbientLayers.clockStart, still: motion.poseStill(reduceMotion))
                    .frame(width: 340, height: 340)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: needCaption == nil ? 250 : 272)
    }

    /// What moves around the ring: its glow, breathing over 9 s, and the specks, turning over 90 s.
    @MainActor private static let ambient: [NoopAmbientLayer] = [
        NoopAmbientLayer(side: 340, motions: [.init(keyPath: "opacity", values: [0.7, 1, 0.7],
                                                    timing: [.init(name: .easeInEaseOut), .init(name: .easeInEaseOut)],
                                                    duration: 9, still: 0.85)]) {
            Circle()
                .fill(RadialGradient(stops: [.init(color: Color(hex: 0x5D6BC4).opacity(0.42), location: 0),
                                             .init(color: .clear, location: 0.62)],
                                     center: .center, startRadius: 0, endRadius: 145))
                .frame(width: 290, height: 290)
                .blur(radius: 18)
        },
        NoopAmbientLayer(side: 340) {
            Circle()
                .fill(RadialGradient(stops: [.init(color: Color(hex: 0x4FB8E8).opacity(0.16), location: 0),
                                             .init(color: .clear, location: 0.66)],
                                     center: .center, startRadius: 0, endRadius: 98))
                .frame(width: 196, height: 196)
                .blur(radius: 10)
        },
        NoopAmbientLayer(side: 340, motions: [.init(keyPath: "transform.rotation.z", values: [0, .pi, 2 * .pi],
                                                    duration: 90, still: 0)]) {
            Act1NightSpeckField().frame(width: 250, height: 250)
        }
    ]

    /// The inside of the 232 pt ring (radius 96, its thickest stage 18 pt wide), less a margin. 160 let
    /// "6 Std. 49 Min." touch the arc on both sides (Duo review, 17 Dec 2026).
    private static let valueWidth: CGFloat = 146

    private var deltaCloses: Bool {
        closes ?? (delta.contains("over") || delta.contains("even"))
    }
}

struct Act1RingCanvas: View {
    let progress: Double
    let selectedStage: Int?
    var stages: [Int]? = nil
    var singleTone = false

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 232, size.height / 232)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = 96 * scale
            let start = 138.0
            let fullSweep = 264.0
            let usedSweep = fullSweep * min(1, max(0, progress))

            func point(_ degrees: Double) -> CGPoint {
                let radians = degrees * .pi / 180
                return CGPoint(x: center.x + cos(radians) * radius, y: center.y + sin(radians) * radius)
            }
            func arc(from a0: Double, to a1: Double) -> Path {
                var path = Path()
                let steps = max(2, Int(ceil(abs(a1 - a0) / 2)))
                for index in 0...steps {
                    let angle = a0 + (a1 - a0) * Double(index) / Double(steps)
                    let p = point(angle)
                    if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
                return path
            }
            func color(_ stage: Int) -> Color {
                let base = [Color.white.opacity(0.22), NoopHTMLColor.nightLight, Color(hex: 0x4FB8E8), Color(hex: 0x5D6BC4)][stage]
                return selectedStage == nil || selectedStage == stage ? base : Color.white.opacity(0.08)
            }
            func width(_ stage: Int) -> CGFloat { [5, 10, 14, 18][stage] * scale }

            context.stroke(
                arc(from: start, to: start + fullSweep),
                with: .color(Color.white.opacity(0.06)),
                style: StrokeStyle(lineWidth: 17 * scale, lineCap: .round, lineJoin: .round)
            )

            // One tone (light) when the night has no measured timeline; the arc still closes at need.
            let stages = singleTone ? [1] : (self.stages ?? [1])
            let segmentSweep = usedSweep / Double(max(1, stages.count))
            context.drawLayer { glow in
                glow.addFilter(.blur(radius: 9 * scale))
                for (index, stage) in stages.enumerated() {
                    let a0 = start + Double(index) * segmentSweep + 0.3
                    let a1 = start + Double(index + 1) * segmentSweep - 0.3
                    glow.stroke(arc(from: a0, to: a1), with: .color(color(stage)), style: StrokeStyle(lineWidth: width(stage), lineCap: .round, lineJoin: .round))
                }
            }
            for (index, stage) in stages.enumerated() {
                let a0 = start + Double(index) * segmentSweep + 0.3
                let a1 = start + Double(index + 1) * segmentSweep - 0.3
                context.stroke(arc(from: a0, to: a1), with: .color(color(stage)), style: StrokeStyle(lineWidth: width(stage), lineCap: .round, lineJoin: .round))
            }

            let wake = point(start + usedSweep)
            context.fill(Path(ellipseIn: CGRect(x: wake.x - 3.2 * scale, y: wake.y - 3.2 * scale, width: 6.4 * scale, height: 6.4 * scale)), with: .color(NoopHTMLColor.ink))
        }
    }
}

struct Act1NightSpeck: Identifiable {
    let id: Int
    let x: CGFloat
    let y: CGFloat
    let size: CGFloat
    let opacity: Double
}

struct Act1NightSpeckField: View {
    private static func hash(_ value: Int) -> Double {
        let raw = sin(Double(value) * 91.7 + 74.3) * 21_374.1234
        return raw - floor(raw)
    }

    private static let specks: [Act1NightSpeck] = (0..<42).map { index in
        let angle = Double(index) * 2.39996 + hash(index) * 1.3
        let radius = 0.78 + hash(index + 60) * 0.3
        let size = 1.1 + hash(index + 21) * 2.2
        return Act1NightSpeck(
            id: index,
            x: CGFloat((50 + cos(angle) * radius * 47) / 100 * 250),
            y: CGFloat((50 + sin(angle) * radius * 47) / 100 * 250),
            size: CGFloat(size),
            opacity: 0.16 + hash(index + 5) * 0.4
        )
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Self.specks) { speck in
                Circle()
                    .fill(Color(hex: 0xD6DEFF).opacity(speck.opacity))
                    .frame(width: speck.size, height: speck.size)
                    .shadow(color: Color(hex: 0x7A8ADC).opacity(0.7), radius: speck.size * 1.3)
                    .position(x: speck.x, y: speck.y)
            }
        }
    }
}

struct Act1StageStrip: View {
    let selectedStage: Int?
    /// Measured stage totals; nil draws the prototype's proportions.
    var minutes: NoopRestRecord.StageMinutes? = nil
    @Environment(\.noopNeon) private var neon

    private var fractions: (deep: Double, rem: Double, light: Double, awake: Double) {
        guard let m = minutes else { return (0.22, 0.25, 0.51, 0.02) }
        let total = max(1, m.deep + m.rem + m.light + m.awake)
        return (m.deep / total, m.rem / total, m.light / total, m.awake / total)
    }

    var body: some View {
        GeometryReader { proxy in
            let availableWidth = max(0, proxy.size.width - 6)
            let f = fractions
            HStack(spacing: 2) {
                segment(stage: 3, color: neon == nil ? Color(hex: 0x5D6BC4) : NoopNeonStageBars.colors[3], width: availableWidth * f.deep)
                segment(stage: 2, color: neon == nil ? Color(hex: 0x4FB8E8) : NoopNeonStageBars.colors[2], width: availableWidth * f.rem)
                segment(stage: 1, color: neon == nil ? NoopHTMLColor.nightLight : NoopNeonStageBars.colors[1], width: availableWidth * f.light)
                segment(stage: 0, color: neon == nil ? Color.white.opacity(0.22) : NoopNeonStageBars.colors[0], width: availableWidth * f.awake)
            }
        }
    }

    private func segment(stage: Int, color: Color, width: CGFloat) -> some View {
        Rectangle()
            .fill(selectedStage == nil || selectedStage == stage ? color : Color.white.opacity(0.09))
            .frame(width: width)
    }
}

struct Act1LineBoxModifier: ViewModifier {
    let fontSize: CGFloat
    let ratio: CGFloat
    let nativeRatio: CGFloat

    func body(content: Content) -> some View {
        let native = fontSize * nativeRatio
        let target = fontSize * ratio
        let leading = max(0, target - native)
        content
            .lineSpacing(leading)
            .padding(.vertical, leading / 2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    func noopAct1LineBox(fontSize: CGFloat, ratio: CGFloat, nativeRatio: CGFloat = 1.22) -> some View {
        modifier(Act1LineBoxModifier(fontSize: fontSize, ratio: ratio, nativeRatio: nativeRatio))
    }
}
