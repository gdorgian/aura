import SwiftUI

// MARK: - After training
//
// Shown for two hours after a session: how much protein, how long is left, and how much has been eaten
// since. It turns green once the dose is in, then leaves on its own when the window closes.

struct NoopAfterTrainingCard: View {
    let sport: String
    let end: Int
    let dose: Double
    let since: Double
    let add: () -> Void

    private var done: Bool { since >= dose }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let now = Int(context.date.timeIntervalSince1970)
            let left = max(0, AfterTraining.window - (now - end))
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                HStack(spacing: NoopSpace.s) {
                    Image(systemName: done ? "checkmark" : NoopFitnessCardioLive.symbol(for: sport))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(done ? NoopHTMLColor.green : NoopHTMLColor.ink)
                        .frame(width: 36, height: 36)
                        .background(Color.white.opacity(0.08), in: Circle())
                        .contentTransition(.symbolEffect(.replace))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("After training")
                            .noopCardFont(.sans(NoopType.body, weight: .medium))
                            .foregroundStyle(NoopHTMLColor.ink)
                        Text(done ? "\(Int(since.rounded())) g protein since. Done."
                                  : "\(Int(dose))\u{00A0}g protein · \(Self.duration(left)) left")
                            .noopCardFont(.sans(NoopType.footnote))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                    Spacer(minLength: 0)
                    if !done {
                        NoopActionButton(title: "Add", systemImage: "plus", variant: .secondary, size: .small,
                                         fullWidth: false, action: add)
                    }
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.08))
                        Capsule().fill(NoopMacroTone.color(.protein))
                            .frame(width: geo.size.width * min(1, since / dose))
                    }
                }
                .frame(height: 6)
                .noopAnimation(NoopMotion.reveal, value: since)
            }
            .padding(NoopSpace.cardPadding)
            .noopCardGround(NoopHTMLColor.card, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            .accessibilityElement(children: .combine)
        }
        .sensoryFeedback(.success, trigger: done) { old, new in !old && new }
    }

    static func duration(_ seconds: Int) -> String {
        let m = max(1, seconds / 60)
        return m < 60 ? String(localized: "\(m)\u{00A0}min") : String(localized: "\(m / 60)\u{00A0}h\u{00A0}\(m % 60)\u{00A0}min")
    }
}
