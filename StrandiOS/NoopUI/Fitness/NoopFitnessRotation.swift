#if os(iOS)
import SwiftUI
import StrandTraining

/// A rotation of routines (A → B → C → A …): the next session is the one after the routine done last, however the
/// week went, so a missed Tuesday never leaves the plan behind. Stored as the routines' ids in order.
enum NoopFitnessRotationStore {
    static let key = "fitness.rotation"

    static func decode(_ raw: String) -> [String] { raw.split(separator: "|").map(String.init) }
    static func encode(_ ids: [String]) -> String { ids.joined(separator: "|") }
}

/// Fitness › Routines: the rotation's next routine, one tap to start it.
struct NoopFitnessRotationCard: View {
    let routines: [NoopFitnessSnapshot.Routine]
    let order: [String]
    let next: NoopFitnessSnapshot.Routine
    /// The routine comes from today's calendar plan rather than the rotation's turn.
    var planned = false
    let open: () -> Void
    let start: () -> Void
    let edit: () -> Void

    private var members: [NoopFitnessSnapshot.Routine] {
        order.compactMap { id in routines.first { $0.id == id } }
    }

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 11, weight: .bold))
                    Text(planned ? "Planned for today" : "Next in your rotation").textCase(String.noopHasCaps ? .uppercase : nil)
                        .noopCardFont(.sans(NoopType.eyebrow, weight: .semibold)).noopCapsTracking(1)
                    Spacer()
                    Button(action: edit) {
                        Text("Edit").noopCardFont(.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy)
                            .frame(minWidth: 44, minHeight: 32)
                    }
                    .buttonStyle(NoopPlainHitStyle())
                }
                .foregroundStyle(NoopHTMLColor.volt)
                // The letters, the next one lit, so where the rotation stands reads at a glance.
                HStack(spacing: 6) {
                    ForEach(Array(members.enumerated()), id: \.element.id) { index, r in
                        let isNext = r.id == next.id
                        Text(RoutineRotation.letter(index))
                            .noopCardFont(.sans(NoopType.caption, weight: .bold))
                            .foregroundStyle(isNext ? NoopHTMLColor.canvas : NoopHTMLColor.inkSoft)
                            .frame(width: 28, height: 28)
                            .background(isNext ? NoopHTMLColor.volt : Color.white.opacity(0.07), in: Circle())
                            .accessibilityLabel("\(RoutineRotation.letter(index)), \(r.name)\(isNext ? ", next" : "")")
                        if index < members.count - 1 {
                            Capsule().fill(Color.white.opacity(0.12)).frame(width: 10, height: 2)
                        }
                    }
                }
                .noopAnimation(NoopMotion.swap, value: next.id)
                HStack(alignment: .bottom, spacing: NoopSpace.s) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(next.name.noopLocalized).noopCardFont(.sans(NoopType.title3, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.ink).lineLimit(2)
                            .contentTransition(.opacity)
                        Text("\(String(localized: "\(next.exercises) exercises")) · \(String(localized: "\(next.sets) sets"))")
                            .noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    }
                    Spacer(minLength: 0)
                    Button(action: start) {
                        HStack(spacing: 6) {
                            Image(systemName: "play.fill").font(.system(size: 11, weight: .bold))
                            Text("Start").noopCardFont(.sans(NoopType.subhead, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .foregroundStyle(NoopHTMLColor.canvas)
                        .padding(.horizontal, 18).frame(height: 40)
                        .background(NoopHTMLColor.volt, in: Capsule())
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .accessibilityLabel("Start \(next.name)")
                }
            }
            .padding(NoopSpace.cardPadding)
            .noopCardGround(
                NoopThemeFade([NoopHTMLColor.volt.opacity(0.10)], from: .topLeading, to: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            .noopCardRim(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(NoopHTMLColor.volt.opacity(0.22), lineWidth: 0.5))
        }
        .buttonStyle(NoopHTMLPressStyle())
    }
}

/// Choose the routines that take turns, in order: a tap adds a routine as the next letter, a second tap takes it out.
struct NoopFitnessRotationSheet: View {
    let routines: [NoopFitnessSnapshot.Routine]
    @Environment(\.dismiss) private var dismiss
    @AppStorage(NoopFitnessRotationStore.key) private var stored = ""
    @State private var order: [String] = []
    @State private var feedback = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                Text("Pick routines in the order they take turns. Aura always offers the one after the routine you did last, however the week went.")
                    .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                if routines.count < 2 {
                    Text("A rotation needs two routines or more. Make another routine first.")
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.warm)
                }
                VStack(spacing: 8) {
                    ForEach(routines) { r in row(r) }
                }
                if !order.isEmpty {
                    Button(role: .destructive) {
                        noopWithAnimation(NoopMotion.swap) { order = [] }
                        feedback += 1
                    } label: {
                        Text("Clear the rotation").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.copy).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(NoopPlainHitStyle())
                }
            }
            .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 28)
        }
        .noopSheetHeader {
            NoopSheetHeader(title: "Rotation", close: { dismiss() }) {
                NoopSheetAction(title: "Save", enabled: order.count >= 2 || order.isEmpty) {
                    stored = NoopFitnessRotationStore.encode(order.count >= 2 ? order : [])
                    dismiss()
                }
            }
        }
        .background(NoopCanvasFill())
        .sensoryFeedback(.selection, trigger: feedback)
        .onAppear {
            let ids = Set(routines.map(\.id))
            order = NoopFitnessRotationStore.decode(stored).filter(ids.contains)
        }
    }

    private func row(_ r: NoopFitnessSnapshot.Routine) -> some View {
        let index = order.firstIndex(of: r.id)
        return Button {
            noopWithAnimation(NoopMotion.swap) {
                if let index { order.remove(at: index) } else { order.append(r.id) }
            }
            feedback += 1
        } label: {
            HStack(spacing: 13) {
                ZStack {
                    Circle().fill(index != nil ? NoopHTMLColor.volt : Color.white.opacity(0.06))
                    if let index {
                        Text(RoutineRotation.letter(index)).font(NoopHTMLFont.sans(NoopType.subhead, weight: .bold))
                            .foregroundStyle(NoopHTMLColor.canvas)
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    } else {
                        Image(systemName: "plus").font(.system(size: 12, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy)
                    }
                }
                .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.name.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    Text("\(String(localized: "\(r.exercises) exercises")) · \(String(localized: "\(r.sets) sets"))")
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                }
                Spacer()
            }
            .padding(.horizontal, NoopSpace.cardPadding).padding(.vertical, 12)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
                .strokeBorder(index != nil ? NoopHTMLColor.volt.opacity(0.35) : NoopHTMLColor.border, lineWidth: index != nil ? 1 : 0.5))
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel(index.map { "\(r.name), \(RoutineRotation.letter($0)) in the rotation" } ?? "\(r.name), not in the rotation")
    }
}
#endif
