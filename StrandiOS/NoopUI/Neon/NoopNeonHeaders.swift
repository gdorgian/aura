import SwiftUI
import StrandAnalytics

// MARK: - Neon's headers
//
// Today has three thick rings side by side, and Recovery, Strain and Sleep one big one, straight on the page. The
// colours belong to the score, never to one look of all three: sleep runs lilac to blue and strain ice blue to violet
// whatever they are, and recovery wears its band's colour over the whole ring. The words stay a quiet grey.

extension NeonRing {
    /// A score's ring; strain's target is a lighter stretch of its track.
    static func of(_ kind: NoopHeroScore.Kind, fill: Double?, target: ClosedRange<Double>? = nil) -> NeonRing {
        // The band is the score's own, not the rounded arc's: 66.8 is still yellow.
        let score = fill ?? 0
        let fill = fill.map(stepped)
        return switch kind {
        case .sleep: .sleep(fill)
        case .strain: .strain(fill, target: target)
        case .recovery: .recovery(fill, score >= 0.67 ? .high : score >= 0.34 ? .middle : .low)
        }
    }

    /// A reading's ring in one band's colour.
    static func banded(_ fill: Double?, _ band: Recovery) -> NeonRing { .recovery(fill.map(stepped), band) }

    /// In two hundredths, so a figure on its way up the day seldom asks for a new picture.
    private static func stepped(_ fill: Double) -> Double { (min(1, max(0, fill)) * 200).rounded() / 200 }
}

/// The finished ring, which draws itself in once: a soft edge runs along the arc, and only that edge moves.
struct NoopNeonRingView: View {
    let ring: NeonRing
    let side: CGFloat
    @Environment(\.displayScale) private var scale

    /// The one quiet grey of the words at a ring, whatever the score: 7.9:1 on the page.
    static let quiet = Color(hex: 0xA3ABA7)
    static let figure = Color(hex: 0xF4F2EC)

    var body: some View {
        let wide = side + 2 * NeonRing.margin(side)
        ZStack {
            dial.frame(width: side, height: side)
            NoopSlotClock(continuous: false) { _, reveal in
                let picture = NoopNeonImage(still: .ring(ring, side: side, pixels: scale)) { Color.clear }
                if reveal < 1, let fill = ring.fill, fill > 0.1 {
                    picture.mask { AngularGradient(stops: Self.edge(reveal, fill), center: .center, startAngle: .degrees(-90 - Self.lead(fill)), endAngle: .degrees(270 - Self.lead(fill))) }
                } else {
                    picture
                }
            }
            .frame(width: wide, height: wide)
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }

    /// The dial alone, in the picture's own colours: under the arc while it draws in, and until the picture is there.
    private var dial: some View {
        Circle().fill(Color(hex: 0x151D1F))
            .overlay(Circle().fill(RadialGradient(colors: [Color(hex: 0x1C2426), Color(hex: 0x11181A)], center: UnitPoint(x: 0.5, y: 0.4),
                                                  startRadius: 0, endRadius: side * 0.46)).padding(side * 0.105))
            .overlay(Circle().strokeBorder(Color(hex: 0x272F33), lineWidth: side * 0.105).padding(side * 0.0525))
    }

    /// How many degrees before twelve o'clock the edge's circle starts: with the round start and its light, short of the tip.
    static func lead(_ fill: Double) -> Double { min(20, max(0, (1 - fill) * 360 - 8)) }

    /// Everything but the stretch of the arc the edge has not reached yet.
    static func edge(_ reveal: Double, _ fill: Double) -> [Gradient.Stop] {
        let start = lead(fill) / 360, end = min(1, start + fill + 0.04), at = start + (end - start) * reveal
        return [.init(color: .black, location: 0), .init(color: .black, location: at), .init(color: .clear, location: at + 0.05 * (1 - reveal)),
                .init(color: .clear, location: end), .init(color: end < 1 ? .black : .clear, location: min(1, end + 0.01)), .init(color: end < 1 ? .black : .clear, location: 1)]
    }
}

/// Today's header.
struct NoopNeonHeader: View {
    let values: NoopRingValues
    var open: (NoopCircle) -> Void = { _ in }
    @Environment(\.noopSkyBehind) private var skyBehind

    /// The quiet grey is lost on a bright sky.
    private var label: Color { skyBehind ? NoopHTMLColor.ink : NoopNeonRingView.quiet }

    var body: some View {
        VStack(spacing: NoopSpace.s) {
            HStack(alignment: .top, spacing: NoopSpace.xs) {
                place(.sleep)
                place(.recovery)
                place(.strain)
            }
            if values.recovery == nil, let gap = values.recoveryGap { NoopRecoveryGapLine(gap: gap) }
            else if let drift = values.recoveryDrift { NoopRecoveryGapLine(text: drift) }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private func place(_ place: NoopRingMetric) -> some View {
        let circle = values.circles[place], fill = values.text(circle) == nil ? nil : values.fill(circle)
        Group {
            switch circle {
            case .sleep: column(circle, values.sleep.map { "\(Int((min(1, $0) * 100).rounded()))" }, .of(.sleep, fill: values.sleep == nil ? nil : values.sleepFill))
            case .recovery: column(circle, values.text(circle), suffix: "%", .of(.recovery, fill: fill))
            case .strain: column(circle, values.text(circle), .of(.strain, fill: fill, target: values.strainTarget))
            // The colours of recovery's bands: these two have the same three.
            case .energy: column(circle, values.text(circle), .of(.recovery, fill: fill))
            case .food: column(circle, values.text(circle), .banded(fill, values.food?.band == .optimal ? .high : values.food?.band == .low ? .low : .middle))
            // Blue, green and amber, as everywhere.
            case .stress:
                let level = values.stress ?? 0
                column(circle, values.text(circle), level >= DaytimeStress.highBandFloor ? .banded(fill, .middle) : level >= 1 ? .banded(fill, .high) : .of(.strain, fill: fill))
            }
        }
        .noopCircleMenu(place)
    }

    /// `suffix` is only spoken: the ring says it is a share.
    private func column(_ circle: NoopCircle, _ text: String?, suffix: String = "", _ ring: NeonRing) -> some View {
        Button { open(circle) } label: {
            VStack(spacing: NoopSpace.s) {
                Color.clear.aspectRatio(1, contentMode: .fit).frame(maxWidth: 124)
                    .overlay {
                        GeometryReader { room in
                            NoopNeonRingView(ring: ring, side: room.size.width.rounded(.down))
                        }
                    }
                    .overlay {
                        NoopNeonFigure(text: text ?? "—", size: 37).foregroundStyle(text == nil ? NoopNeonRingView.quiet : NoopNeonRingView.figure)
                            .padding(.horizontal, 22)
                    }
                HStack(spacing: 4) {
                    // One line in every language: a second one would break a long name in the middle.
                    ViewThatFits(in: .horizontal) {
                        Text(verbatim: NoopRingLabel.text(circle.title).noopCaps).noopCardFont(.sans(13, weight: .medium)).noopCapsTracking(0.5)
                        Text(verbatim: NoopRingLabel.text(circle.title)).noopCardFont(.sans(13, weight: .medium)).minimumScaleFactor(0.62)
                    }
                    .lineLimit(1)
                    NoopFixedChevron(direction: .right, color: label).scaleEffect(0.85)
                }
                .foregroundStyle(label)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        // The ring's letters are Neon's on a page in any other theme too.
        .environment(\.noopNeon, .day)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text(verbatim: circle.name))
        .accessibilityValue(Text(verbatim: NoopOutlineHeader.spoken(circle, text, suffix, word: values.word(circle), target: ring.target)))
    }
}

/// A score page's header: one big ring, and under it the target or the night's times where the score has them.
struct NoopNeonHero: View {
    let score: NoopHeroScore
    var details: [NoopOutlineHero.Detail] = []
    static let side: CGFloat = 244

    private var words: NoopOutlineHero { NoopOutlineHero(score: score, details: details) }

    var body: some View {
        VStack(spacing: NoopSpace.xl) {
            VStack(spacing: 3) {
                (Text(verbatim: score.text ?? "—").font(NoopNeonType.figure(76))
                    + Text(verbatim: score.text == nil ? "" : score.suffix).font(NoopNeonType.figure(34)))
                    .tracking(-1).lineLimit(1).minimumScaleFactor(0.6)
                    .foregroundStyle(score.text == nil ? NoopNeonRingView.quiet : NoopNeonRingView.figure)
                Text(verbatim: words.title.noopLocalized.noopCaps).noopCardFont(.sans(14, weight: .medium)).noopCapsTracking(0.6)
                    .foregroundStyle(NoopNeonRingView.quiet).lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.center)
            }
            .frame(maxWidth: 160)
            .frame(width: Self.side, height: Self.side)
            .background { NoopNeonRingView(ring: .of(score.kind, fill: score.text == nil ? nil : score.fill, target: score.target), side: Self.side) }
            // The ring's light runs past its frame, onto the page.
            .padding(.top, NoopSpace.m)
            if let aim = score.targetText {
                HStack(spacing: NoopSpace.xs) {
                    Capsule().fill(Color(hex: 0x575F66)).frame(width: 20, height: 9).accessibilityHidden(true)
                    Text("Target \(aim)").noopCardFont(.sans(15, weight: .medium)).monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.ink).lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            if !details.isEmpty {
                HStack(alignment: .top, spacing: NoopSpace.xs) {
                    ForEach(details, id: \.title) { detail in
                        VStack(spacing: 2) {
                            NoopNeonFigure(text: detail.figure ?? "—", size: 28)
                                .foregroundStyle(detail.figure == nil ? NoopNeonRingView.quiet : NoopNeonRingView.figure)
                            Text(verbatim: detail.title.noopLocalized).noopCardFont(.sans(13)).foregroundStyle(NoopHTMLColor.inkSoft)
                                .lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .environment(\.noopNeon, .day)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: words.title.noopLocalized))
        .accessibilityValue(Text(verbatim: words.spoken))
    }
}
