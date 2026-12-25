import SwiftUI

/// One tap and the breath starts, with no page between: the wearer's own pace, or four counts each way. It stands on
/// Stress in the place of "Bring it down".
struct NoopBreathCard: View {
    static let section = NoopPageSection(id: "breath-now", title: "Breathe now", detail: "One tap starts slow breaths", topic: .tools, theme: NoopThemeRecipe.clay.id)

    /// What the tap starts. Without a pace of the wearer's own, "Resonance" is not in the catalog.
    static func breath(pace: Double?) -> String { pace == nil ? "box_4_4_4_4" : "noop.resonance" }

    let hasPace: Bool
    let start: () -> Void

    var body: some View {
        let act = NoopAccent.page(NoopHTMLColor.blue), ink = Color(hex: 0x1A0D06)
        Button(action: start) {
            HStack(spacing: 14) {
                Image(systemName: "wind").font(.system(size: 19, weight: .semibold)).foregroundStyle(ink)
                    .frame(width: 44, height: 44).background(.black.opacity(0.13), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("Feeling a lot right now?").font(.system(.headline, design: .rounded, weight: .bold))
                    Text(hasPace ? "One tap. Slow breaths at your own pace." : "One tap. Four in, four held, four out, four held.")
                        .font(NoopHTMLFont.sans(NoopType.caption))
                }
                .foregroundStyle(ink).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(NoopSpace.m)
            .background(act.fill, in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityElement(children: .combine)
    }
}
