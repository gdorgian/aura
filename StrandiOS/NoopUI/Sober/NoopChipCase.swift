#if os(iOS)
import StrandAnalytics
import StrandDesign
import SwiftUI

// MARK: - The case (23 Dec 2026)
//
// A dark field with round wells. Every chip earned lies in one, the next is an empty well that says how many lines are
// still to come. Nothing later is shown, so ten years do not stand over day two. A tap lifts a chip out.

/// A round well: the light falls in from above, so its upper wall is dark and its lower lip shines.
struct NoopChipWell: View {
    let size: CGFloat

    var body: some View {
        Circle()
            .fill(LinearGradient(colors: [Color(hex: 0x030406), Color(hex: 0x10141B)], startPoint: .top, endPoint: .bottom))
            .overlay {
                Circle().strokeBorder(LinearGradient(colors: [.black.opacity(0.9), .white.opacity(0.16)], startPoint: .top, endPoint: .bottom),
                                      lineWidth: max(1, size * 0.018))
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The dark field the wells are cut in.
private struct NoopChipField: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
        content
            .background(shape.fill(LinearGradient(colors: [Color(hex: 0x171B24), Color(hex: 0x0B0E14)], startPoint: .top, endPoint: .bottom)))
            .overlay(shape.strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
    }
}

/// The counter's chips in their wells. `latest` shows that many of the newest; `ahead` adds the next, empty one.
struct NoopChipCase: View {
    let counter: DetoxLog.State
    let plan: SoberPlan?
    let now: Int
    var latest: Int?
    var ahead = true
    /// The chip that is out of its well.
    var out: NoopChipLift?
    let lift: (NoopChipLift) -> Void

    static let side: CGFloat = 96

    var body: some View {
        let all = counter.chips(now: now, given: NoopChipMarks().given(counter, now: now))
        let earned = latest.map { Array(all.suffix($0)) } ?? all
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: NoopSpace.xs, alignment: .top), count: 3), spacing: NoopSpace.l) {
            ForEach(earned) { e in well(NoopChipShown(e, counter: counter, plan: plan)) }
            // After a start again the chips once earned are still here, so nothing is missing until a new one is ahead.
            if ahead, !all.contains(where: { $0.chip.days == SoberMath.next(since: counter.since, now: now) }) { next }
        }
        .padding(.vertical, NoopSpace.l).padding(.horizontal, NoopSpace.s)
        .modifier(NoopChipField())
    }

    private func well(_ shown: NoopChipShown) -> some View {
        VStack(spacing: NoopSpace.xs) {
            // The reader says where the well stands at the moment of the tap.
            GeometryReader { place in
                Button {
                    lift(NoopChipLift(chip: shown, from: place.frame(in: .global)))
                } label: {
                    ZStack {
                        NoopChipWell(size: Self.side)
                        NoopChipStill(chip: shown.chip, size: Self.side)
                            .opacity(out?.chip == shown ? 0 : 1)
                    }
                    .contentShape(Circle())
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityLabel(Text(verbatim: NoopChipText.name(shown.chip) + ", " + NoopChipText.made(shown.chip)))
                .accessibilityHint("Takes the chip out")
                .accessibilityIdentifier("chip-well")
            }
            .frame(width: Self.side, height: Self.side)
            caption(NoopChipText.name(shown.chip), detail: NoopSoberText.since(shown.earned), dim: false)
        }
    }

    private var next: some View {
        let chip = SoberChip(days: SoberMath.next(since: counter.since, now: now))
        return VStack(spacing: NoopSpace.xs) {
            NoopChipWell(size: Self.side)
            caption(NoopChipText.name(chip), detail: NoopChipText.ahead(chip, since: counter.since, now: now), dim: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func caption(_ title: String, detail: String, dim: Bool) -> some View {
        VStack(spacing: 1) {
            Text(verbatim: title)
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(dim ? NoopHTMLColor.copy : NoopHTMLColor.ink)
                .lineLimit(1).minimumScaleFactor(0.8)
            Text(verbatim: detail)
                .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy)
                .monospacedDigit().multilineTextAlignment(.center)
                .lineLimit(2).minimumScaleFactor(0.85)
        }
    }
}

/// Every chip of one counter, over the page. A chip is lifted out over the sheet itself.
struct NoopChipCaseSheet: View {
    let counter: DetoxLog.State
    let plan: SoberPlan?
    let now: Int
    @State private var lift: NoopChipLift?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                Text(verbatim: String(localized: "Every line on a chip is a day. From two years on, stones count the years: a small one is a year, a large one is ten."))
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                NoopChipCase(counter: counter, plan: plan, now: now, out: lift) { lift = $0 }
            }
            .padding(.horizontal, NoopSpace.l).padding(.bottom, NoopSpace.xl)
        }
        .scrollIndicators(.hidden)
        .noopPageSheetHeader("Your chips")
        .background(NoopCanvasFill())
        .noopChipStage($lift)
    }
}
#endif
