import SwiftUI
import StrandAnalytics

// MARK: - Food and your nights
//
// What the wearer eats against how the following night goes. Learning first (fully logged days towards
// two weeks), then one line per habit that holds up after correction. "Nothing yet" only once every habit had
// the days for a finding; until then each habit's usable days on both sides.
// Hidden until a day is logged: an empty promise is noise on a page about today.

struct NoopFoodBodyCard: View {
    let report: FoodBodyReport

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            NoopSectionLabel("Food and your nights")
            if report.isLearning {
                learning
            } else if report.canSayNothing {
                Text("Nothing you eat moves your nights yet, across \(report.pairedDays) logged days.")
                    .noopCardFont(.sans(NoopType.footnote))
                    .foregroundStyle(NoopHTMLColor.copy)
            } else if report.findings.isEmpty {
                counts
            } else {
                VStack(spacing: NoopSpace.m) {
                    ForEach(report.findings, id: \.habit) { row($0) }
                }
                Text("The night after, compared with days without. A pattern, not proof.")
                    .noopCardFont(.sans(NoopType.caption))
                    .foregroundStyle(.noopCardFaint)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(NoopSpace.cardPadding)
        .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
    }

    private var learning: some View {
        let needed = FoodBodyEngine.daysNeeded
        let done = min(report.pairedDays, needed)
        return VStack(alignment: .leading, spacing: NoopSpace.s) {
            Text("Log full days and Aura compares them with your sleep, HRV and recovery.")
                .noopCardFont(.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: NoopSpace.s) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.08))
                        Capsule().fill(NoopHTMLColor.green)
                            .frame(width: max(6, geo.size.width * Double(done) / Double(needed)))
                    }
                }
                .frame(height: 6)
                Text("\(done) of \(needed) days")
                    .noopCardFont(.sans(NoopType.caption))
                    .foregroundStyle(.noopCardFaint)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Before a finding is possible: how many usable days each habit has on each side.
    private var counts: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            Text("Not enough days on both sides to tell yet. Each habit needs \(PersonalInsights.minPairs) of each.")
                .noopCardFont(.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(report.usable.filter { $0.with + $0.without > 0 }, id: \.habit) { u in
                HStack(alignment: .firstTextBaseline) {
                    Text(u.habit.title.noopLocalized)
                        .noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Spacer(minLength: NoopSpace.s)
                    Text("\(u.with) days with, \(u.without) without")
                        .noopCardFont(.sans(NoopType.caption))
                        .foregroundStyle(.noopCardFaint)
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func row(_ f: FoodBodyFinding) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(f.habit.title.noopLocalized)
                    .noopCardFont(.sans(NoopType.body, weight: .medium))
                    .foregroundStyle(NoopHTMLColor.ink)
                Text("\(f.effect.nWith) days with, \(f.effect.nWithout) without")
                    .noopCardFont(.sans(NoopType.caption))
                    .foregroundStyle(.noopCardFaint)
                    .monospacedDigit()
            }
            Spacer(minLength: NoopSpace.s)
            Text(f.change.noopLocalized)
                .noopCardFont(.sans(NoopType.footnote, weight: .semibold))
                .foregroundStyle(f.isGood ? NoopHTMLColor.green : NoopHTMLColor.warm)
                .monospacedDigit()
                .fixedSize()
        }
        .accessibilityElement(children: .combine)
    }
}
