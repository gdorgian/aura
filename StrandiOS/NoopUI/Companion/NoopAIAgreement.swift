import SwiftUI

/// What the wearer agrees to before Svea can read anything. Shown once each time the AI companion
/// goes on, so nobody discovers the reach of it afterwards.
struct NoopAIAgreementSheet: View {
    /// Called with the wearer's choice on sensitive topics when they agree.
    let agree: (_ includeSensitive: Bool) -> Void
    let decline: () -> Void
    @State private var includeSensitive = true

    private struct Line {
        let symbol: String, tint: Color, title: String, detail: String
    }

    private let lines = [
        Line(symbol: "square.stack.3d.up", tint: Color(hex: 0xA9B4E0), title: "It reads all your data",
             detail: "Sleep, strain, vitals, workouts, your logs and timeline, what you eat and take, your journal, lab results and ages. That is what lets it connect things."),
        Line(symbol: "arrow.up.forward", tint: NoopHTMLColor.blush, title: "It goes to the company you choose",
             detail: "What it needs for an answer is sent to that company with your key, under its terms. Aura has no server and never sees it."),
        Line(symbol: "iphone", tint: NoopHTMLColor.green, title: "Its memory stays on this phone",
             detail: "Chats and what it remembers live here, so changing company loses nothing. Turn it off and nothing more is sent. What was already sent stays under that company's rules."),
        Line(symbol: "stethoscope", tint: NoopHTMLColor.warm, title: "It is not a doctor",
             detail: "It can spot patterns and can be wrong. For anything worrying, see a clinician.")
    ]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: NoopSpace.xl) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Step 1 of 3")
                            .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                            .foregroundStyle(Color(hex: 0xA9B4E0))
                        Text("Before the AI companion can help, here is what it sees.")
                            .font(NoopHTMLFont.outfit(NoopType.title2, weight: .light))
                            .tracking(-0.8)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                    }
                    .padding(.top, NoopSpace.xl)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("You can ask it things like")
                            .font(NoopHTMLFont.sans(NoopType.caption))
                            .foregroundStyle(Color(hex: 0x7F8A85))
                        ForEach(["Am I getting fat compared to last year?", "Why did I sleep so badly this week?", "Plan my next four weeks around my recovery."], id: \.self) { example in
                            Text(example.noopLocalized)
                                .font(NoopHTMLFont.sans(NoopType.footnote))
                                .foregroundStyle(NoopHTMLColor.inkSoft)
                        }
                    }

                    VStack(alignment: .leading, spacing: NoopSpace.l) {
                        ForEach(lines, id: \.title) { line in
                            HStack(alignment: .top, spacing: 14) {
                                NoopIconDisc(symbol: line.symbol, color: line.tint, size: 38)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(line.title.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                                    Text(line.detail.noopLocalized)
                                        .font(NoopHTMLFont.sans(NoopType.caption))
                                        .foregroundStyle(NoopHTMLColor.inkSoft)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }

                    HStack(spacing: 13) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Include sensitive journal topics")
                                .font(NoopHTMLFont.sans(NoopType.footnote))
                            Text("Things like illness, relationships or substances. You can change this later.")
                                .font(NoopHTMLFont.sans(NoopType.caption))
                                .foregroundStyle(Color(hex: 0x7F8A85))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        NoopA5TintToggle(isOn: includeSensitive, tint: Color(hex: 0xA9B4E0), label: "Include sensitive journal topics") { includeSensitive.toggle() }
                    }
                }
                .padding(.horizontal, NoopSpace.xl)
                .padding(.bottom, NoopSpace.l)
            }
            VStack(spacing: NoopSpace.s) {
                NoopActionButton(title: "Agree and turn on") { agree(includeSensitive) }
                NoopActionButton(title: "Not now", variant: .plain, action: decline)
            }
            .padding(.horizontal, NoopSpace.xl)
            .padding(.vertical, NoopSpace.m)
        }
        .foregroundStyle(NoopHTMLColor.ink)
        .environment(\.noopAccent, .of(NoopHTMLColor.night))
        .presentationBackground { NoopSheetGround { NoopHTMLColor.canvas } }
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        // One side of the fold on a split window: centred, its lines ran across the crease (Duo, 17 Dec 2026).
        .noopSheetPane()
    }
}
