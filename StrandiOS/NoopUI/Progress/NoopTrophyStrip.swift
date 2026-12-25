#if os(iOS)
import SwiftUI
import StrandFitness

/// A page's own trophies at its foot (plan U2, U7 step 8): Sleep shows Full Nights and Clockwork, Recovery Green
/// Days and Bounce Back, Strain Big Days. Each row is the medal, the step to the next tier and its bar; a tap opens
/// the one trophy sheet. Only trophies the wearer has inputs for show; with none, the strip is not drawn.
struct NoopTrophyStrip: View {
    let ids: [String]
    /// One line under the rows, for a rule worth saying where it applies ("counts up to 3 days a week").
    var note: String? = nil
    @State private var detail: TrophyProgress?
    @AppStorage(ProgressMedals.key) private var medalsOn = true
    @Environment(\.noopNeon) private var neon
    @Environment(\.noopKit) private var kit

    var body: some View {
        let all = NoopProgressSnapshot.current.trophies
        let shown = ids.compactMap { id in all.first { $0.id == id } }
        if medalsOn, !shown.isEmpty {
            VStack(alignment: .leading, spacing: NoopSpace.headerToCard) {
                NoopSectionLabel("Trophies", heading: true)
                if let kit, kit.opens {
                    VStack(spacing: 10) {
                        ForEach(shown) { p in row(p).padding(.horizontal, 17).background { NoopKitSurface(recipe: kit) } }
                    }
                } else {
                    card(shown).noopKitOpen()
                }
                if let note {
                    Text(note.noopLocalized)
                        .noopCardFont(.sans(NoopType.caption)).foregroundStyle(.noopCardFaint)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .sheet(item: $detail) { NoopTrophySheet(subject: .trophy($0)).noopSheet() }
        }
    }

    private func card(_ shown: [TrophyProgress]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { i, p in
                if i > 0 { Divider().overlay(NoopHTMLColor.border) }
                row(p)
            }
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .background {
            if let neon {
                NoopNeonGround(topic: neon)
            } else if let kit {
                NoopKitSurface(recipe: kit)
            } else {
                RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).fill(NoopThemeFill())
                    .strokeBorder(NoopHTMLColor.border, lineWidth: 0.5)
            }
        }
    }

    private func row(_ p: TrophyProgress) -> some View {
        Button { detail = p } label: {
            HStack(spacing: NoopSpace.s) {
                if kit?.opens == true {
                    NoopKitSymbol(name: NoopTrophyLook.symbol(p.trophy)).frame(width: 30).accessibilityHidden(true)
                } else {
                    NoopTrophyLook.medal(p, size: .chip)
                }
                VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: p.tier > 0 ? NoopTrophyLook.name(p.trophy, tier: p.tier) : NoopTrophyLook.name(p.trophy))
                            .noopCardFont(.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                        Spacer(minLength: NoopSpace.xs)
                        if let count = NoopTrophyLook.count(p) {
                            Text(verbatim: count)
                                .noopCardFont(.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
                        }
                    }
                    if let next = NoopTrophyLook.nextLine(p) {
                        Text(verbatim: next)
                            .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        NoopProgressBar(progress: p.toNext ?? 0, color: kit?.dotted == true ? .white : NoopTrophyLook.enamel(p.trophy), height: 6)
                        .noopAnimation(NoopMotion.driftLonger, value: p.toNext ?? 0)
                    }
                }
                NoopChevron()
            }
            .padding(.vertical, NoopSpace.s)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the trophy")
    }
}
#endif
