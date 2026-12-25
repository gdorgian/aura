import Combine
import Foundation
import StrandAnalytics
import StrandDesign
import WhoopStore
import SwiftUI

struct Act2BreathingOrb: View {
    let wakeCharge: Int
    let charge: Int
    let recordedBPM: Int
    let isHistorical: Bool
    /// Production: no charge gauge (nothing computes charge left) and the pulse is the live reading,
    /// or no figure at all, never the prototype's breathing simulation.
    var measured = false
    var liveBPM: Int? = nil

    /// One breath for every copy of the orb (5 Nov 2026): it used to start again from its smallest, dimmest
    /// point whenever Today was drawn anew, so going back showed the orb dim and swell; the page under a back
    /// swipe and the page that took over were also out of step.
    private static let breathEpoch = Date()
    private var arrival: Date { Self.breathEpoch }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noopPageHidden) private var pageHidden
    @ObservedObject private var motion = NoopMotionState.shared
    /// The word in the orb, changed only when the breath does.
    @State private var breathLabel = "In"

    var body: some View {
        if measured { measuredOrb } else { prototypeOrb }
    }

    /// The production orb. Its breath only scales and fades, so Core Animation plays it and the app sleeps.
    private var measuredOrb: some View {
        let still = motion.poseStill(reduceMotion)
        return ZStack {
            NoopAmbientLayers(layers: Self.breathLayers, started: arrival, still: still)
                .frame(width: 306, height: 306)
                .accessibilityHidden(true)
            orbText(bpm: liveBPM, label: still ? "Hold" : breathLabel)
        }
        .frame(height: 318)
        // Rests with its page; on return it reads the breath from `arrival` again, so the word is in step.
        .task(id: still || pageHidden) {
            guard !still, !pageHidden else { return }
            while !Task.isCancelled {
                let cycle = Date().timeIntervalSince(arrival).truncatingRemainder(dividingBy: 16)
                breathLabel = Act2OrbFrame.labels[min(3, Int(max(0, cycle) / 4))]
                try? await Task.sleep(for: .seconds(4 - cycle.truncatingRemainder(dividingBy: 4) + 0.02))
            }
        }
    }

    /// Scale and opacity over the 16 s breath: in, hold, out, hold. Same numbers as `Act2OrbFrame`.
    private static func breath(_ keyPath: String, from low: Double, to high: Double) -> NoopAmbientLayer.Motion {
        let ease = CAMediaTimingFunction(controlPoints: 0.42, 0, 0.58, 1)
        let flat = CAMediaTimingFunction(name: .linear)
        return .init(keyPath: keyPath, values: [low, high, high, low, low], keyTimes: [0, 0.25, 0.5, 0.75, 1],
                     timing: [ease, flat, ease, flat], duration: 16, still: (low + high) / 2)
    }

    @MainActor private static let breathLayers: [NoopAmbientLayer] = {
        let rest = Act2OrbFrame(elapsed: 0, wakeCharge: 0, charge: 0, recordedBPM: 0, isHistorical: false)
        return [
            NoopAmbientLayer(side: 306) { Act2ChargeTicks(frame: rest, scored: false) },
            NoopAmbientLayer(side: 306, sharpness: 1.24,
                             motions: [breath("transform.scale", from: 0.86, to: 1.24),
                                       breath("opacity", from: 0.32, to: 0.8)]) { glowCircle },
            NoopAmbientLayer(side: 306, sharpness: 1.32,
                             motions: [breath("transform.scale", from: 0.8, to: 1.32),
                                       breath("opacity", from: 0.55, to: 0.12)]) { ringCircle },
            NoopAmbientLayer(side: 306, sharpness: 1.16,
                             motions: [breath("transform.scale", from: 0.82, to: 1.16)]) { ballCircle.compositingGroup() },
            NoopAmbientLayer(side: 306, blend: "overlayBlendMode",
                             motions: [.init(keyPath: "transform.rotation.z", values: [0, .pi, 2 * .pi], duration: 24, still: 0)]) { sheenCircle }
        ]
    }()

    private static var glowCircle: some View {
        Circle()
            .fill(RadialGradient(stops: [.init(color: NoopHTMLColor.blue.opacity(0.4), location: 0),
                                         .init(color: NoopHTMLColor.blue.opacity(0), location: 0.68),
                                         .init(color: .clear, location: 1)],
                                 center: .center, startRadius: 0, endRadius: 189.50))
            .frame(width: 268, height: 268)
            .blur(radius: 6)
    }

    private static var ringCircle: some View {
        Circle().stroke(NoopHTMLColor.blueLight.opacity(0.5), lineWidth: 1).frame(width: 224, height: 224)
    }

    private static var ballCircle: some View {
        Circle()
            .fill(RadialGradient(stops: [.init(color: Color(hex: 0x9FE2FB), location: 0),
                                         .init(color: Color(hex: 0x2FB2F0), location: 0.55),
                                         .init(color: Color(hex: 0x0A5F92), location: 1)],
                                 center: UnitPoint(x: 0.38, y: 0.32), startRadius: 0, endRadius: 161.95))
            .frame(width: 176, height: 176)
            .shadow(color: Color(hex: 0x0B6FA8).opacity(0.55), radius: 26, y: 18)
            .overlay {
                Circle()
                    .fill(LinearGradient(colors: [.clear, Color(hex: 0x042A42).opacity(0.5)],
                                         startPoint: UnitPoint(x: 0.5, y: 0.42), endPoint: .bottom))
                    .blendMode(.multiply)
                    .frame(width: 176, height: 176)
            }
    }

    private static var sheenCircle: some View {
        Circle()
            .fill(AngularGradient(stops: [.init(color: .clear, location: 0),
                                          .init(color: Color.white.opacity(0.32), location: 0.29),
                                          .init(color: .clear, location: 0.58),
                                          .init(color: .clear, location: 1)],
                                  center: .center, startAngle: .degrees(200), endAngle: .degrees(560)))
            .frame(width: 176, height: 176)
    }

    private func orbText(bpm: Int?, label: String) -> some View {
        VStack(spacing: 6) {
            if let bpm {
                Text("\(bpm)")
                    .font(NoopHTMLFont.outfit(52, weight: .thin))
                    .tracking(-1.56)
                    .foregroundStyle(Color(hex: 0xF6FDFF))
                    .monospacedDigit()
                    .shadow(color: Color(hex: 0x041E30).opacity(0.55), radius: 8, y: 2)
                    .frame(minHeight: 52)
                    .accessibilityLabel("Heart rate \(bpm) beats per minute")
            }
            Text(noopOrbWord(label).noopCaps)
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                .noopCapsTracking(1.375)
                .foregroundStyle(Color(hex: 0xF6FDFF).opacity(0.86))
                .shadow(color: Color(hex: 0x041E30).opacity(0.5), radius: 4, y: 1)
                // The word changes with every breath; VoiceOver names the door it opens instead.
                .accessibilityLabel("Breathe")
        }
    }

    private var prototypeOrb: some View {
        // 30 fps like every other ambient loop: the breath is a 16 s cycle whose fastest move is a
        // 4 s scale, and each frame re-renders two blurs and a 26 pt shadow on the home screen.
        NoopAnimatedTimeline(minimumInterval: reduceMotion ? 1 : 1.0 / 30.0) { timeline in
            let frame = Act2OrbFrame(
                elapsed: max(0, timeline.date.timeIntervalSince(arrival)),
                wakeCharge: wakeCharge,
                charge: charge,
                recordedBPM: recordedBPM,
                isHistorical: isHistorical
            )
            orb(frame)
        }
    }

    private func orb(_ frame: Act2OrbFrame) -> some View {
        ZStack {
            // Keep the HTML's 306 pt surround in the measured state. An unscored surround has no
            // active ticks or pointer: those would falsely imply an intraday Charge reading.
            Act2ChargeTicks(frame: frame, scored: !measured)
                .frame(width: 306, height: 306)

            Circle()
                .fill(
                    RadialGradient(
                        stops: [
                            .init(color: NoopHTMLColor.blue.opacity(0.4), location: 0),
                            .init(color: NoopHTMLColor.blue.opacity(0), location: 0.68),
                            .init(color: .clear, location: 1)
                        ],
                        center: .center,
                        startRadius: 0,
                        // CSS `radial-gradient(circle, ...)` defaults to farthest-corner.
                        endRadius: 189.50
                    )
                )
                .frame(width: 268, height: 268)
                .blur(radius: 6)
                .scaleEffect(frame.glowScale)
                .opacity(frame.glowOpacity)

            Circle()
                .stroke(NoopHTMLColor.blueLight.opacity(0.5), lineWidth: 1)
                .frame(width: 224, height: 224)
                .scaleEffect(frame.ringScale)
                .opacity(frame.ringOpacity)

            Circle()
                .fill(
                    RadialGradient(
                        stops: [
                            .init(color: Color(hex: 0x9FE2FB), location: 0),
                            .init(color: Color(hex: 0x2FB2F0), location: 0.55),
                            .init(color: Color(hex: 0x0A5F92), location: 1)
                        ],
                        center: UnitPoint(x: 0.38, y: 0.32),
                        startRadius: 0,
                        endRadius: 161.95
                    )
                )
                .frame(width: 176, height: 176)
                .shadow(color: Color(hex: 0x0B6FA8).opacity(0.55), radius: 26, y: 18)
                .overlay {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [.clear, Color(hex: 0x042A42).opacity(0.5)],
                                startPoint: UnitPoint(x: 0.5, y: 0.42),
                                endPoint: .bottom
                            )
                        )
                        .blendMode(.multiply)
                }
                .scaleEffect(frame.orbScale)

            if !measured && frame.heat >= 0.03 {
                Circle()
                    .fill(
                        RadialGradient(
                            stops: [
                                .init(color: frame.warm.opacity(0.42 * frame.heat + 0.1), location: 0),
                                .init(color: frame.warm.opacity(0), location: 0.68),
                                .init(color: .clear, location: 1)
                            ],
                            center: .center,
                            startRadius: 0,
                            endRadius: 189.50
                        )
                    )
                    .frame(width: 268, height: 268)
                    .blur(radius: 6)
                    .scaleEffect(frame.glowScale)
                    .opacity(frame.glowOpacity)

                Circle()
                    .fill(
                        RadialGradient(
                            stops: [
                                .init(color: frame.warm.opacity(0.98), location: 0),
                                .init(color: frame.warm.opacity(0.86), location: 0.55),
                                .init(color: frame.warmDeep.opacity(0.98), location: 1)
                            ],
                            center: UnitPoint(x: 0.38, y: 0.32),
                            startRadius: 0,
                            endRadius: 161.95
                        )
                    )
                    .frame(width: 176, height: 176)
                    .shadow(color: frame.warm.opacity(0.42), radius: 26, y: 18)
                    .scaleEffect(frame.orbScale)
                    .opacity(min(1, frame.heat * 1.15))
            }

            Circle()
                .fill(
                    AngularGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: Color.white.opacity(0.32), location: 0.29),
                            .init(color: .clear, location: 0.58),
                            .init(color: .clear, location: 1)
                        ],
                        center: .center,
                        startAngle: .degrees(200),
                        endAngle: .degrees(560)
                    )
                )
                .frame(width: 176, height: 176)
                .rotationEffect(.degrees(frame.sheenAngle))
                .blendMode(.overlay)

            VStack(spacing: 6) {
                if let shown = measured ? liveBPM : frame.bpm {
                Text("\(shown)")
                    .font(NoopHTMLFont.outfit(52, weight: .thin))
                    .tracking(-1.56)
                    .foregroundStyle(Color(hex: 0xF6FDFF))
                    .monospacedDigit()
                    .shadow(color: Color(hex: 0x041E30).opacity(0.55), radius: 8, y: 2)
                    .frame(minHeight: 52)
                }
                Text(noopOrbWord(frame.label).noopCaps)
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .noopCapsTracking(1.375)
                    .foregroundStyle(Color(hex: 0xF6FDFF).opacity(0.86))
                    .shadow(color: Color(hex: 0x041E30).opacity(0.5), radius: 4, y: 1)
            }
        }
        .frame(height: 318)
    }
}

struct Act2ChargeTicks: View {
    let frame: Act2OrbFrame
    let scored: Bool

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let count = 41
            let span = 250.0
            let start = -125.0

            for index in 0..<count {
                let angle = start + Double(index) / Double(count - 1) * span
                let radians = angle * .pi / 180
                let outward = CGVector(dx: sin(radians), dy: -cos(radians))
                let length: CGFloat = index.isMultiple(of: 5) ? 15 : 9
                let tickCenter = CGPoint(
                    x: center.x + outward.dx * 142,
                    y: center.y + outward.dy * 142
                )
                var tick = Path()
                tick.move(to: CGPoint(
                    x: tickCenter.x - outward.dx * length / 2,
                    y: tickCenter.y - outward.dy * length / 2
                ))
                tick.addLine(to: CGPoint(
                    x: tickCenter.x + outward.dx * length / 2,
                    y: tickCenter.y + outward.dy * length / 2
                ))

                let on = scored && index <= frame.activeTick
                let ghost = scored && !on && index <= frame.wakeTick
                let color: Color
                if !scored {
                    color = Color(hex: 0x7F8A85).opacity(0.38)
                } else if on {
                    let opacity = 0.32 + 0.68 * Double(index) / Double(max(1, frame.activeTick))
                    color = frame.tickColor.opacity(opacity)
                } else if ghost {
                    color = Color(hex: 0x9FE2FB).opacity(0.38)
                } else {
                    color = Color.white.opacity(0.13)
                }
                context.stroke(
                    tick,
                    with: .color(color),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round)
                )
            }

            guard scored else { return }
            let markerRadians = (-125 + frame.fraction * 250) * .pi / 180
            let outward = CGVector(dx: sin(markerRadians), dy: -cos(markerRadians))
            let tangent = CGVector(dx: cos(markerRadians), dy: sin(markerRadians))
            let markerCenter = CGPoint(
                x: center.x + outward.dx * 131,
                y: center.y + outward.dy * 131
            )
            var marker = Path()
            marker.move(to: CGPoint(
                x: markerCenter.x + outward.dx * 4.5,
                y: markerCenter.y + outward.dy * 4.5
            ))
            marker.addLine(to: CGPoint(
                x: markerCenter.x - outward.dx * 4.5 + tangent.dx * 6,
                y: markerCenter.y - outward.dy * 4.5 + tangent.dy * 6
            ))
            marker.addLine(to: CGPoint(
                x: markerCenter.x - outward.dx * 4.5 - tangent.dx * 6,
                y: markerCenter.y - outward.dy * 4.5 - tangent.dy * 6
            ))
            marker.closeSubpath()
            context.addFilter(.shadow(color: .black.opacity(0.5), radius: 6))
            context.fill(marker, with: .color(NoopHTMLColor.ink))
        }
    }
}

/// The orb's breathing cue. Each word gets its own key: the plain "In" and "Out" mean energy in and out, and
/// the plain "Hold" means keep, not a held breath (Spanish read "Mantener", 17 Dec 2026).
func noopOrbWord(_ label: String) -> String {
    switch label {
    case "In": String(localized: "orb.breathe.in", defaultValue: "In")
    case "Out": String(localized: "orb.breathe.out", defaultValue: "Out")
    case "Hold": String(localized: "orb.breathe.hold", defaultValue: "Hold", comment: "The orb's cue: hold the breath")
    default: label.noopLocalized
    }
}

struct Act2OrbFrame {
    static let labels = ["In", "Hold", "Out", "Hold"]

    let elapsed: TimeInterval
    let wakeCharge: Int
    let charge: Int
    let recordedBPM: Int
    let isHistorical: Bool

    let bpm: Int
    let label: String
    let orbScale: CGFloat
    let glowScale: CGFloat
    let glowOpacity: Double
    let ringScale: CGFloat
    let ringOpacity: Double
    let sheenAngle: Double
    let shownCharge: Int
    let fraction: Double
    let activeTick: Int
    let wakeTick: Int
    let heat: Double
    let warm: Color
    let warmDeep: Color
    let tickColor: Color

    init(elapsed: TimeInterval, wakeCharge: Int, charge: Int, recordedBPM: Int, isHistorical: Bool) {
        self.elapsed = elapsed
        self.wakeCharge = wakeCharge
        self.charge = charge
        self.recordedBPM = recordedBPM
        self.isHistorical = isHistorical

        let cycle = elapsed.truncatingRemainder(dividingBy: 16)
        let phaseIndex = min(3, max(0, Int(cycle / 4)))
        label = Self.labels[phaseIndex]
        let settle = min(7.0, floor(elapsed / 16) * 1.5)
        let swing = [3.0, 1.0, -3.0, -1.0][phaseIndex]
        bpm = Int((70 - settle + swing).rounded())

        let breath: Double
        if cycle < 4 {
            breath = Self.cssEaseInOut(cycle / 4)
        } else if cycle < 8 {
            breath = 1
        } else if cycle < 12 {
            breath = 1 - Self.cssEaseInOut((cycle - 8) / 4)
        } else {
            breath = 0
        }
        orbScale = 0.82 + (1.16 - 0.82) * breath
        glowScale = 0.86 + (1.24 - 0.86) * breath
        glowOpacity = 0.32 + (0.8 - 0.32) * breath
        ringScale = 0.8 + (1.32 - 0.8) * breath
        ringOpacity = 0.55 + (0.12 - 0.55) * breath
        sheenAngle = elapsed.truncatingRemainder(dividingBy: 24) / 24 * 360

        let drain = min(1, max(0, elapsed / 1.15))
        let drainEase = 1 - pow(1 - drain, 3)
        shownCharge = Int((Double(wakeCharge) + Double(charge - wakeCharge) * drainEase).rounded())
        fraction = min(1, max(0.04, Double(shownCharge) / 100))
        activeTick = Int((fraction * 40).rounded())
        wakeTick = Int((min(1, max(0.04, Double(wakeCharge) / 100)) * 40).rounded())
        heat = min(1, max(0, (58 - Double(shownCharge)) / 40))

        let components = Act2ChargePalette.components(forHeat: heat)
        warm = Color(
            .sRGB,
            red: components.0 / 255,
            green: components.1 / 255,
            blue: components.2 / 255,
            opacity: 1
        )
        warmDeep = Color(
            .sRGB,
            red: components.0 * 0.5 / 255,
            green: components.1 * 0.42 / 255,
            blue: components.2 * 0.34 / 255,
            opacity: 1
        )
        tickColor = heat < 0.03 ? NoopHTMLColor.blue : warm
    }

    /// CSS `ease-in-out` is cubic-bezier(.42, 0, .58, 1), which requires solving X before reading Y.
    private static func cssEaseInOut(_ progress: Double) -> Double {
        let x = min(1, max(0, progress))
        var lower = 0.0
        var upper = 1.0
        var parameter = x
        for _ in 0..<14 {
            parameter = (lower + upper) / 2
            let estimate = cubic(parameter, 0.42, 0.58)
            if estimate < x { lower = parameter } else { upper = parameter }
        }
        return cubic(parameter, 0, 1)
    }

    private static func cubic(_ value: Double, _ first: Double, _ second: Double) -> Double {
        let inverse = 1 - value
        return 3 * inverse * inverse * value * first
            + 3 * inverse * value * value * second
            + value * value * value
    }
}

