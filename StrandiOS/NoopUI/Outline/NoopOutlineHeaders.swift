import SwiftUI

// MARK: - Outline's headers
//
// Today has the three rings in one outlined card with thin lines between them; Recovery, Strain and Sleep have one big
// ring in a card of their own. They draw in once and stand still, and look the same on a page in any other theme.

/// Today's header.
struct NoopOutlineHeader: View {
    let values: NoopRingValues
    var open: (NoopCircle) -> Void = { _ in }

    var body: some View {
        VStack(spacing: NoopSpace.s) {
            HStack(alignment: .top, spacing: 0) {
                place(.strain)
                divider
                place(.recovery)
                divider
                place(.sleep)
            }
            .padding(.vertical, NoopSpace.m)
            .padding(.horizontal, NoopSpace.xxs)
            .frame(maxWidth: .infinity)
            // As high as the rings are wide, whatever height the page offers.
            .fixedSize(horizontal: false, vertical: true)
            .background { NoopOutlineSurface(topic: .energy) }
            if values.recovery == nil, let gap = values.recoveryGap { NoopRecoveryGapLine(gap: gap) }
            else if let drift = values.recoveryDrift { NoopRecoveryGapLine(text: drift) }
        }
        .padding(.vertical, 4)
    }

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.13)).frame(width: 1).padding(.vertical, NoopSpace.xs).accessibilityHidden(true)
    }

    @ViewBuilder private func place(_ place: NoopRingMetric) -> some View {
        let circle = values.circles[place], day = NoopHeroFamily.outline
        Group {
            switch circle {
            case .strain: column(circle, values.text(circle), color: values.strain.map { day.dayColor(.strain, $0) }, target: values.strainTarget)
            case .recovery: column(circle, values.text(circle), suffix: "%", color: values.recovery.map { day.dayColor(.recovery, $0) })
            case .sleep:
                let score = values.sleep.map { min(1, $0) * 100 }
                column(circle, score.map { "\(Int($0.rounded()))" }, color: score.map { day.dayColor(.sleep, $0) })
            case .energy, .food, .stress: column(circle, values.text(circle), color: values.tint(circle))
            }
        }
        .noopCircleMenu(place)
    }

    private func column(_ circle: NoopCircle, _ text: String?, suffix: String = "", color: Color?, target: ClosedRange<Double>? = nil) -> some View {
        Button { open(circle) } label: {
            VStack(spacing: 10) {
                ZStack {
                    NoopOutlineRing(fill: values.fill(circle), color: color, target: target)
                    (Text(verbatim: text ?? "—").font(NoopHTMLFont.sans(24, weight: .bold))
                        + Text(verbatim: text == nil ? "" : suffix).font(NoopHTMLFont.sans(NoopType.footnote, weight: .bold)))
                        .monospacedDigit()
                        .foregroundStyle(color ?? NoopHTMLColor.faint)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .padding(.horizontal, NoopSpace.m)
                }
                .frame(maxWidth: 124)
                // One line in every language: a second one would break a long name in the middle.
                Text(verbatim: NoopRingLabel.text(circle.title)).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.ink).lineLimit(1).minimumScaleFactor(0.65)
            }
            .padding(.horizontal, NoopSpace.xs)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text(verbatim: circle.name))
        .accessibilityValue(Text(verbatim: Self.spoken(circle, text, suffix, word: values.word(circle), target: values.strainTarget)))
    }

    /// What VoiceOver reads for a ring, in Neon too.
    static func spoken(_ circle: NoopCircle, _ text: String?, _ suffix: String, word: String? = nil, target: ClosedRange<Double>?) -> String {
        guard let text else {
            return switch circle {
            case .recovery: String(localized: "not scored yet")
            case .strain: String(localized: "none yet")
            case .sleep: String(localized: "no sleep recorded")
            case .energy, .food, .stress: String(localized: "no reading yet")
            }
        }
        guard circle == .strain, let t = target else { return [text + suffix, word].compactMap { $0 }.joined(separator: ", ") }
        let aim = "\(noopStrainText(t.lowerBound * 100)) – \(noopStrainText(t.upperBound * 100))"
        return "\(text), " + String(localized: "Target \(aim)")
    }
}

/// A score page's header: one big ring, and under it the target or the night's times where the score has them.
struct NoopOutlineHero: View {
    /// A figure under the ring; "—" when there is none.
    struct Detail { let title: String; let figure: String? }

    let score: NoopHeroScore
    var details: [Detail] = []

    private var color: Color? { score.text == nil ? nil : NoopHeroFamily.outline.dayColor(score.kind, score.fill * 100) }
    var title: String {
        switch score.kind {
        case .recovery: "Recovery"
        case .strain: "Strain"
        case .sleep: "Sleep score"
        }
    }
    private var topic: NoopGlowTopic {
        switch score.kind {
        case .recovery: .energy
        case .strain: .move
        case .sleep: .night
        }
    }

    var body: some View {
        VStack(spacing: NoopSpace.l) {
            ZStack {
                NoopOutlineRing(fill: score.fill, color: color, target: score.target, line: 0.095)
                VStack(spacing: 2) {
                    (Text(verbatim: score.text ?? "—").font(NoopHTMLFont.sans(62, weight: .bold))
                        + Text(verbatim: score.text == nil ? "" : score.suffix).font(NoopHTMLFont.sans(28, weight: .bold)))
                        .monospacedDigit()
                        .foregroundStyle(color ?? NoopHTMLColor.faint)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    Text(verbatim: title.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                        .lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.center)
                }
                .frame(maxWidth: 156)
            }
            .frame(width: 232, height: 232)
            if let aim = score.targetText {
                HStack(spacing: NoopSpace.xs) {
                    HStack(spacing: 2) {
                        ForEach(0..<4, id: \.self) { _ in Rectangle().fill(NoopOutlineRing.aim).frame(width: 3, height: 12) }
                    }
                    .accessibilityHidden(true)
                    Text("Target \(aim)").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(NoopHTMLColor.ink).lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            if !details.isEmpty {
                HStack(alignment: .top, spacing: NoopSpace.xs) {
                    ForEach(details, id: \.title) { detail in
                        VStack(spacing: NoopSpace.xxs) {
                            NoopOutlineFigure(text: detail.figure ?? "—", size: 20)
                                .foregroundStyle(detail.figure == nil ? NoopHTMLColor.faint : NoopHTMLColor.ink)
                            Text(verbatim: detail.title.noopLocalized).font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .medium))
                                .foregroundStyle(NoopHTMLColor.inkSoft)
                                .lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .padding(NoopSpace.l)
        .frame(maxWidth: .infinity)
        .background { NoopOutlineSurface(topic: topic) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: title.noopLocalized))
        .accessibilityValue(Text(verbatim: spoken))
    }

    var spoken: String {
        let none = switch score.kind {
        case .recovery: String(localized: "not scored yet")
        case .strain: String(localized: "none yet")
        case .sleep: String(localized: "no sleep recorded")
        }
        return ([score.text.map { $0 + score.suffix } ?? none, score.targetText.map { String(localized: "Target \($0)") }].compactMap { $0 }
            + details.compactMap { d in d.figure.map { "\(d.title.noopLocalized) \($0)" } }).joined(separator: ", ")
    }
}
