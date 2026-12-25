import SwiftUI

/// The line under a reply that saved something to memory: what she kept, and Undo for what that reply
/// created. Tapping the words opens the memory page. Facts removed since then drop out, and with none left
/// the line goes.
struct NoopSveaSavedToMemory: View {
    let factIDs: [UUID]
    var navigation: NoopNavigation
    private let memory = CoachMemory.shared
    @Environment(\.noopSveaInSheet) private var inSheet
    @Environment(\.dismiss) private var dismiss
    @State private var undone = 0

    private var facts: [CoachMemory.MemoryFact] {
        factIDs.compactMap { id in memory.facts.first { $0.id == id } }
    }

    var body: some View {
        let facts = facts
        if !facts.isEmpty {
            let undoable = facts.filter(CoachMemory.isUntouchedSinceCreated)
            HStack(spacing: NoopSpace.xs) {
                Button {
                    if inSheet { dismiss(); navigation.pushAfterSveaSheet(.memory) } else { navigation.push(.memory) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "brain")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.night)
                            .accessibilityHidden(true)
                        Text(facts.count == 1
                             ? String(localized: "Saved to memory: \(facts[0].text)")
                             : String(localized: "Saved \(facts.count) things to memory"))
                            .font(NoopHTMLFont.sans(NoopType.caption))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(NoopPlainHitStyle())
                .accessibilityHint("Opens what the coach remembers")

                if !undoable.isEmpty {
                    Button("Undo") {
                        noopWithAnimation(NoopMotion.fade) {
                            for fact in undoable { memory.remove(fact.id) }
                        }
                        undone += 1
                    }
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(NoopHTMLColor.nightLight)
                    .frame(minWidth: 44, minHeight: 32)
                    .buttonStyle(NoopPlainHitStyle())
                    .accessibilityLabel(undoable.count == 1 ? "Undo, forget it" : "Undo, forget them")
                }
            }
            .padding(.horizontal, NoopSpace.xxs)
            .transition(.opacity)
            .sensoryFeedback(.impact(weight: .light), trigger: undone)
        }
    }
}
