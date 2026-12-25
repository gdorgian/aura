#if os(iOS)
import Biscuit
import SwiftUI

// The tab-bar Biscuit's life of its own: what it thinks in its cloud, and the
// moments it speaks up (a good morning, a nudge before bed, a sync landing).

/// Held by reference, so the waits and pokes it tracks never redraw the bar.
@MainActor
final class NoopBiscuitRoamer {
    var planner = BiscuitRoamPlanner(seed: UInt64.random(in: .min ... .max))
    /// The last time the wearer did anything with the bar or the page above it.
    var touched = Date.distantPast
    /// How far down the finger has pulled it in this press.
    var pulled: CGFloat = 0
}

/// What Biscuit thinks, in a wisp of fog: two small puffs drift up out of its head, then the fog
/// gathers around the words and they sharpen out of it. Gone, it thins and spreads out.
struct NoopBiscuitThought: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Gathers by itself, so at 30 a second.
    @State private var motion = NoopBiscuitMotion()
    private var shown: CGFloat { motion[.fog] }

    /// Puff sizes, nearest Biscuit first, and how far each drifts left of the middle.
    private static let puffs: [(size: CGFloat, x: CGFloat)] = [(5, 3), (8, -4)]

    var body: some View {
        VStack(spacing: 3) {
            Text(text.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium))
                .foregroundStyle(NoopHTMLColor.canvas)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 150)
                .fixedSize(horizontal: false, vertical: true)
                .blur(radius: reduceMotion ? 0 : 5 * (1 - stage(2)))
                .opacity(stage(2))
                .padding(.horizontal, NoopSpace.m)
                .padding(.vertical, NoopSpace.s)
                .background {
                    NoopFog()
                        .fill(NoopHTMLColor.ink.opacity(0.93))
                        .blur(radius: 4 + (reduceMotion ? 0 : 6 * (1 - stage(1))))
                        .scaleEffect(reduceMotion ? 1 : 0.6 + 0.4 * stage(1), anchor: .bottom)
                        .opacity(stage(1))
                }
            ForEach(Self.puffs.indices.reversed(), id: \.self) { index in
                let puff = Self.puffs[index]
                Circle()
                    .fill(NoopHTMLColor.ink.opacity(0.85))
                    .frame(width: puff.size, height: puff.size)
                    .blur(radius: 1.2)
                    .offset(x: puff.x, y: reduceMotion ? 0 : 6 * (1 - stage(index)))
                    .opacity(stage(index))
            }
        }
        .accessibilityElement(children: .combine)
        .onAppear {
            motion.move(.fog, to: 1, .spring(reduceMotion ? 0.2 : 0.75))
        }
        .background { NoopBiscuitMotionClock(motion: motion) }
    }

    /// The puffs, the fog, then the words, each in turn over `shown`.
    private func stage(_ index: Int) -> CGFloat {
        if reduceMotion { return shown }
        return min(1, max(0, (shown - CGFloat(index) * 0.22) / 0.45))
    }
}

/// Fog: soft overlapping lobes around the words, blurred by the view so no edge shows.
struct NoopFog: Shape {
    /// Each lobe's centre and size, as fractions of the words' box.
    private static let lobes: [(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat)] = [
        (0.5, 0.5, 1.0, 0.9), (0.22, 0.42, 0.5, 0.95), (0.78, 0.45, 0.5, 0.9),
        (0.4, 0.2, 0.45, 0.6), (0.65, 0.78, 0.5, 0.6), (0.06, 0.62, 0.28, 0.55), (0.94, 0.38, 0.28, 0.55)
    ]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for lobe in Self.lobes {
            let w = rect.width * lobe.w, h = rect.height * lobe.h
            path.addEllipse(in: CGRect(x: rect.minX + rect.width * lobe.x - w / 2,
                                       y: rect.minY + rect.height * lobe.y - h / 2, width: w, height: h))
        }
        return path
    }
}

/// Fog thinning out as it goes: spreading, blurring and fading together.
struct NoopFogFade: ViewModifier {
    let amount: CGFloat
    func body(content: Content) -> some View {
        content
            .scaleEffect(1 + 0.12 * amount, anchor: .bottom)
            .blur(radius: 8 * amount)
            .opacity(1 - amount)
    }
}

/// The light Biscuit gives the bar: the soft fade it always had, stretched across the glass almost
/// to the Trends and Fitness icons. Still, so the blur is drawn once.
struct NoopBiscuitGlow: View {
    let color: Color

    var body: some View {
        Ellipse()
            .fill(EllipticalGradient(colors: [color.opacity(0.8), color.opacity(0.28), .clear],
                                     center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5))
            .frame(width: 170, height: 58)
            .blur(radius: 11)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// How much Biscuit talks, a setting the wearer picks.
enum NoopBiscuitTalkLevel: String, CaseIterable {
    case quiet, usual, chatty
}

/// Biscuit's lines, and the days it has already said the once-a-day ones.
enum NoopBiscuitTalk {
    private static let morningKey = "noop.biscuit.talk.morning"
    private static let eveningKey = "noop.biscuit.talk.evening"

    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }

    static var lastMorning: String? {
        get { UserDefaults.standard.string(forKey: morningKey) }
        set { UserDefaults.standard.set(newValue, forKey: morningKey) }
    }

    static var lastEvening: String? {
        get { UserDefaults.standard.string(forKey: eveningKey) }
        set { UserDefaults.standard.set(newValue, forKey: eveningKey) }
    }

    /// Recovery is 0–100.
    static func morning(recovery: Double?) -> String {
        guard let recovery else { return "Morning! Wear your device tonight and I'll read your sleep." }
        let percent = Int(recovery.rounded())
        if recovery >= 67 { return String(localized: "Morning! Recovery \(percent)%. Go get it.") }
        if recovery < 34 { return String(localized: "Morning. Recovery \(percent)%. Easy does it today.") }
        return String(localized: "Morning. Recovery \(percent)%. A steady day.")
    }

    static func evening(bed: Date) -> String {
        String(localized: "Bed by \(bed.formatted(date: .omitted, time: .shortened)) to meet tonight's sleep need.")
    }

    static let synced = "All synced."
    static let napping = "Wake me if you need me."
}

/// Watches the strap's sync on the glance, in a view of its own, so the glance's heart-rate updates
/// redraw this empty view and not Biscuit.
struct NoopBiscuitSyncWatch: View {
    @Environment(NoopLiveGlance.self) private var glance
    let onSynced: () -> Void

    var body: some View {
        Color.clear
            .onChange(of: glance.syncing) { was, now in
                if was, !now { onSynced() }
            }
    }
}
#endif
