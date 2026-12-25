#if os(iOS)
import SwiftUI

// The dawn behind the year bar. Everything here is a still picture: gradients and a few stars, drawn once. A step moves
// the whole picture with the horizon, and the hold and the lock fade a warmer one in over it.

enum NoopYearBarColor {
    /// The bar itself, and words that belong to it.
    static let light = Color(hex: 0xFFF1D0)
    static let gold = Color(hex: 0xFFD89A)
    static let coming = Color(hex: 0xB9B9CC)
    /// A finished month.
    static let month = Color(hex: 0xB9B4D6)
}

/// The sky above a horizon and the dark below it. `horizon` is in points from the top. `lit` 0 is before dawn, 1 is the sun up.
struct NoopDawnSky: View {
    let size: CGSize
    let horizon: CGFloat
    var lit: Double = 0
    var stars = true

    private static let above: [Gradient.Stop] = [
        .init(color: Color(hex: 0x0D1430), location: 0), .init(color: Color(hex: 0x141C42), location: 0.30),
        .init(color: Color(hex: 0x262B54), location: 0.52), .init(color: Color(hex: 0x443752), location: 0.74),
        .init(color: Color(hex: 0x563C54), location: 0.88), .init(color: Color(hex: 0x633F4E), location: 0.96),
        .init(color: Color(hex: 0x74494C), location: 1)
    ]
    /// Whole in the half above the middle, where the bar stands when the sun comes up.
    private static let day: [Gradient.Stop] = [
        .init(color: Color(hex: 0x213A6D), location: 0.49), .init(color: Color(hex: 0x3D5188), location: 0.63),
        .init(color: Color(hex: 0x57598B), location: 0.73), .init(color: Color(hex: 0x896676), location: 0.84),
        .init(color: Color(hex: 0xDE9173), location: 0.94), .init(color: Color(hex: 0xFFC47C), location: 1)
    ]

    var body: some View {
        ZStack(alignment: .top) {
            Color(hex: 0x0D1024)
            // As tall as the page, so the horizon can stand anywhere on it.
            VStack(spacing: 0) {
                ZStack {
                    LinearGradient(stops: Self.above, startPoint: .top, endPoint: .bottom)
                    if stars { NoopDawnStars().equatable() }
                    LinearGradient(stops: Self.day, startPoint: .top, endPoint: .bottom).opacity(lit)
                }
                .frame(height: size.height)
                ZStack {
                    LinearGradient(stops: [.init(color: Color(hex: 0x33264A), location: 0), .init(color: Color(hex: 0x1C1B3C), location: 0.2),
                                           .init(color: Color(hex: 0x10132C), location: 0.6), .init(color: Color(hex: 0x0B0E20), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                    LinearGradient(stops: [.init(color: Color(hex: 0x7A5566), location: 0), .init(color: Color(hex: 0x292E56), location: 0.42),
                                           .init(color: Color(hex: 0x161A38), location: 1)],
                                   startPoint: .top, endPoint: .bottom).opacity(lit)
                }
                .frame(height: size.height)
            }
            .overlay {
                // The light where the sun is, or will be: wide along the horizon, and up in front of it.
                ZStack {
                    glow(width: size.width * 1.1, height: 300, color: Color(hex: 0xE9A565), opacity: 0.16 + 0.42 * lit)
                    glow(width: size.width * 1.7, height: 34, color: Color(hex: 0xFFC983), opacity: 0.5)
                }
            }
            .offset(y: horizon - size.height)
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .clipped()
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func glow(width: CGFloat, height: CGFloat, color: Color, opacity: Double) -> some View {
        EllipticalGradient(stops: [.init(color: color.opacity(opacity), location: 0), .init(color: color.opacity(opacity * 0.45), location: 0.4),
                                   .init(color: color.opacity(0), location: 1)], center: .center)
            .frame(width: width, height: height)
    }
}

/// A few faint stars, always the same ones.
private struct NoopDawnStars: View, Equatable {
    var body: some View {
        Canvas { context, size in
            var seed: UInt64 = 2027
            func next() -> Double {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Double(seed >> 33) / Double(1 << 31)
            }
            for _ in 0..<90 {
                let x = next() * size.width, y = next() * size.height, r = 0.5 + next() * 0.7
                // Out by the time the sky turns warm.
                let fade = max(0, 1 - y / size.height * 1.15)
                context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r * 2, height: r * 2)), with: .color(.white.opacity(0.55 * fade * next())))
            }
        }
    }
}

/// Half a sun standing on the horizon with its light on the water, `radius` high.
struct NoopYearSun: View {
    let radius: CGFloat
    /// 0 is under the horizon, 1 is up.
    var up: Double = 1
    var water = true

    var body: some View {
        VStack(spacing: 0) {
            Circle()
                .fill(LinearGradient(colors: [Color(hex: 0xFFF6E2), Color(hex: 0xFFEFCF), Color(hex: 0xFFD592)],
                                     startPoint: .top, endPoint: .center))
                .frame(width: radius * 2, height: radius * 2)
                .offset(y: radius * (1 - up))
                .frame(height: radius, alignment: .top)
                .clipped()
            if water {
                VStack(spacing: radius * 0.075) {
                    ForEach(0..<12) { i in
                        Capsule().fill(Color(hex: 0xFFE0A8).opacity(0.34 * (1 - Double(i) / 12)))
                            .frame(width: radius * (1.6 - 0.09 * CGFloat(i)), height: max(1, radius * 0.03))
                    }
                }
                .padding(.top, radius * 0.1)
                .opacity(up)
            }
        }
    }
}

/// The bar: a line of light across the whole width. `share` is how much of it is lit.
struct NoopYearLine: View {
    var share: Double = 1
    /// The point where the light ends, while it is not the whole line.
    var tip = false
    var height: CGFloat = 3
    var track: Double = 0.28

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(.white.opacity(track)).frame(height: 1)
                // Its light on what is around it, still: a soft band, not a blur.
                Rectangle()
                    .fill(LinearGradient(colors: [.clear, NoopYearBarColor.gold.opacity(0.5), .clear], startPoint: .top, endPoint: .bottom))
                    .frame(height: height * 5)
                    .scaleEffect(x: max(0, min(1, share)), anchor: .leading)
                Rectangle()
                    .fill(LinearGradient(colors: [NoopYearBarColor.gold, NoopYearBarColor.light], startPoint: .leading, endPoint: .trailing))
                    .frame(height: height)
                    .scaleEffect(x: max(0, min(1, share)), anchor: .leading)
                if tip {
                    Circle().fill(RadialGradient(colors: [NoopYearBarColor.gold.opacity(0.75), .clear], center: .center, startRadius: 2, endRadius: 18))
                        .frame(width: 36, height: 36)
                        .overlay { Circle().fill(.white).frame(width: 10, height: 10) }
                        .offset(x: geo.size.width * max(0, min(1, share)) - 18)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(height: 36)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// J to D under the bar: the months gone in gold, the ones to come dim.
struct NoopYearMonths: View {
    /// The months lit so far, 0 to 12.
    let gone: Int
    /// The month to make stand out, 0 for January.
    var now: Int?
    /// Only this month in gold: the year is over and one of its months is meant.
    var only: Int?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<12, id: \.self) { i in
                Text(verbatim: NoopYearBarText.monthLetters[i])
                    .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                    .foregroundStyle(only.map { $0 == i } ?? (i < gone) ? NoopYearBarColor.gold : NoopYearBarColor.coming)
                    .scaleEffect(now == i ? 1.35 : 1)
                    .frame(maxWidth: .infinity)
                    .lineLimit(1)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A year of months standing on the bar, the best or the latest in gold with its number.
struct NoopYearColumns: View {
    let months: [Double]
    let highlight: Int
    /// The number over the highlighted month.
    let label: String
    /// The height of `top`.
    let height: CGFloat
    let top: Double
    /// A line drawn across the columns at this height; the number over a month just under it moves up clear of it.
    var line: Double?
    /// Down on the horizon, or up: the months rise left to right, the highlighted one last.
    var up = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// When the last one starts to rise.
    static let lastAfter = 0.04 * 12

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(0..<12, id: \.self) { i in
                let gold = i == highlight
                UnevenRoundedRectangle(topLeadingRadius: 6, topTrailingRadius: 6, style: .continuous)
                    .fill(LinearGradient(colors: gold ? [Color(hex: 0xFFE3B0), Color(hex: 0xE5A860)]
                                                      : [NoopYearBarColor.month.opacity(0.62), NoopYearBarColor.month.opacity(0.34)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(maxWidth: 22)
                    .frame(height: top > 0 && months[i] > 0 ? max(3, height * months[i] / top) : 0)
                    .overlay(alignment: .top) {
                        if gold {
                            Text(verbatim: label)
                                .font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                                .fixedSize()
                                .frame(height: 30, alignment: .bottom)
                                .offset(y: -33 - lift(months[i]))
                        }
                    }
                    .scaleEffect(y: up || reduceMotion ? 1 : 0.02, anchor: .bottom)
                    .opacity(up ? 1 : 0)
                    // Reduce Motion fades them in where they stand.
                    .animation((reduceMotion ? NoopMotion.fade : NoopMotion.reveal).delay(reduceMotion ? 0 : gold ? Self.lastAfter : 0.04 * Double(i)), value: up)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    private func lift(_ month: Double) -> CGFloat {
        guard let line, top > 0 else { return 0 }
        let gap = height * (line - month) / top
        return (0..<36).contains(gap) ? gap : 0
    }
}
#endif
