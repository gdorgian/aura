#if os(iOS)
import SwiftUI
import StrandFitness

// MARK: - Fitness in Neon
//
// The Fitness cards whose words have fixed places wear their topic's drawing; the ones with charts, lists and maps keep
// their own layout on the calm fill. All words here are white: the drawing leaves room for them (`NeonWords`).

/// The head of a detail page: the figure, what it covers and what it is set against, on the page's drawing.
struct NoopFitnessNeonHero: View {
    let value: String
    var unit: String? = nil
    let caption: String
    var comparison: String? = nil
    var status: (text: String, color: Color)? = nil
    var trailing: String? = nil
    let topic: NeonTopic
    /// What the drawing keeps for itself at the right.
    private static let art: CGFloat = 124

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            NoopNeonFigure(text: [value.noopLocalized, unit?.noopLocalized].compactMap { $0 }.joined(separator: " "))
                .contentTransition(.opacity)
            Text(caption.noopLocalized).noopCardFont(.sans(14.5, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            if let comparison {
                Text(comparison.noopLocalized).noopCardFont(.sans(NoopType.footnote))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: NoopSpace.xs)
            if let status {
                // The colour stands on a dark pill of its own: on the drawing it would say nothing.
                HStack(spacing: 7) {
                    Circle().fill(status.color).frame(width: 8, height: 8)
                    Text(status.text.noopLocalized).noopCardFont(.sans(NoopType.footnote, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.75)
                }
                .padding(.horizontal, 11).frame(minHeight: 28)
                .background(.black.opacity(0.42), in: Capsule())
            }
            if let trailing {
                Text(trailing.noopLocalized).noopCardFont(.sans(NoopType.footnote)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(.white)
        .padding(.vertical, 18).padding(.leading, NoopNeonTile.side).padding(.trailing, Self.art)
        // Room for a line more or less, so a finger on the chart does not change the card's height.
        .frame(maxWidth: .infinity, minHeight: 190, alignment: .topLeading)
        .background {
            NoopNeonGround(topic: topic, lit: NoopNeonFigure.hasDigits(NoopDotFigure.parts(value)), words: { size in
                NeonWords(areas: [CGRect(x: 0, y: 0, width: size.width - Self.art + 6, height: size.height)])
            })
        }
        .accessibilityElement(children: .combine)
        .noopAnimation(NoopMotion.fadeShort, value: value)
    }
}

/// One of the day's sessions, as `NoopFitnessSessionRow` says it.
struct NoopFitnessNeonSession: View {
    let icon: String
    let when: String
    let title: String
    let detected: Bool
    let strain: String?
    let chips: [(symbol: String, text: String)]
    let opens: Bool
    let topic: NeonTopic
    private static let art: CGFloat = 92

    var body: some View {
        HStack(spacing: 13) {
            NoopSportIcon(sport: icon, size: 19, color: .white)
                .frame(width: 44, height: 44)
                .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(verbatim: when).noopCardFont(.sans(NoopType.caption, weight: .medium)).lineLimit(1)
                    if detected {
                        Text("detected").noopCardFont(.sans(NoopType.eyebrow, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                            .padding(.horizontal, 6).frame(minHeight: 17)
                            .background(.black.opacity(0.28), in: Capsule())
                    }
                }
                NoopNeonTitle(text: title, end: opens ? .opens : .none)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { figures }
                    VStack(alignment: .leading, spacing: 3) { figures }
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(.vertical, 16).padding(.leading, 15).padding(.trailing, Self.art)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            NoopNeonGround(topic: topic, words: { size in
                NeonWords(areas: [CGRect(x: 0, y: -24, width: size.width - Self.art + 4, height: size.height + 48)])
            })
        }
        .contentShape(RoundedRectangle(cornerRadius: NoopNeonGround.radius, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var figures: some View {
        ForEach(Array(chips.enumerated()), id: \.offset) { _, c in chip(c.symbol, c.text) }
        if let strain {
            chip("bolt.fill", strain).accessibilityLabel(Text("Strain \(strain)"))
        }
    }

    private func chip(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 9.5, weight: .semibold))
            Text(verbatim: text).noopCardFont(.sans(NoopType.caption, weight: .semibold)).monospacedDigit().lineLimit(1)
        }
        .fixedSize()
    }
}

/// A routine, a square of the row that scrolls sideways.
struct NoopFitnessNeonRoutine: View {
    let name: String
    let detail: String
    var start: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Strength").noopCardFont(.sans(NoopType.caption, weight: .semibold))
            Spacer(minLength: 48)
            Text(verbatim: name).noopCardFont(.sans(15.5, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: detail).noopCardFont(.sans(NoopType.caption, weight: .medium)).lineLimit(2).minimumScaleFactor(0.85)
            if let start { NoopRoutineStart(name: name, action: start) }
        }
        .foregroundStyle(.white)
        .multilineTextAlignment(.leading)
        .padding(16)
        .frame(width: 188, alignment: .leading)
        .frame(minHeight: 156, maxHeight: .infinity, alignment: .topLeading)
        .background {
            NoopNeonGround(topic: .strength, words: { size in
                NeonWords(areas: [CGRect(x: 0, y: 12, width: 100, height: 26), CGRect(x: 0, y: size.height - (start == nil ? 86 : 134), width: size.width, height: 80)])
            })
        }
    }
}

extension NoopFitnessZonesCard {
    /// The first zone's slate is lighter on Neon's fills, where Aura's own would sink.
    static func colors(_ neon: NeonTopic?) -> [Color] {
        neon == nil ? colors : [Color(hex: 0x9DB9C8)] + colors.dropFirst()
    }
}
#endif
