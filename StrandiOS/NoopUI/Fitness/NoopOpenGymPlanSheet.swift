#if os(iOS)
import SwiftUI
import StrandDesign
import StrandTraining

/// An OpenGym plan file, read: its routines, all chosen to start with since the wearer picked the file to bring
/// them, and one action that adds the chosen ones to Programs. Laid out like Hevy's routine list.
struct NoopOpenGymPlanSheet: View {
    let plan: OpenGymPlan.Read
    let flow: NoopLiftFlowModel
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var picked: Set<String>
    @State private var adding = false
    @State private var added: Int?

    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    private var accent: Color { NoopAccent.page(.of(NoopHTMLColor.volt), theme).words }

    init(plan: OpenGymPlan.Read, flow: NoopLiftFlowModel) {
        self.plan = plan
        self.flow = flow
        _picked = State(initialValue: Set(plan.routines.map(\.sourceId)))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                VStack(alignment: .leading, spacing: 6) {
                    Text((plan.name ?? String(localized: "OpenGym plan")).noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.title3, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    Text(plan.routines.count == 1 ? String(localized: "1 routine, with its sets as planned. Adding it again replaces its copy.")
                         : String(localized: "\(plan.routines.count) routines, with their sets as planned. Adding one again replaces its copy."))
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                }
                routines
                if plan.leftOut > 0 {
                    Text(plan.leftOut == 1 ? String(localized: "1 exercise is left out: a cardio slot, or one Aura’s catalogue does not have.")
                         : String(localized: "\(plan.leftOut) exercises are left out: cardio slots, or ones Aura’s catalogue does not have."))
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let added {
                    Label(added == 1 ? String(localized: "1 routine added to Programs") : String(localized: "\(added) routines added to Programs"),
                          systemImage: "checkmark.circle.fill")
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium)).foregroundStyle(accent)
                        .transition(.opacity)
                } else {
                    NoopActionButton(title: picked.isEmpty ? String(localized: "Choose routines")
                                     : picked.count == 1 ? String(localized: "Add 1 to Programs") : String(localized: "Add \(picked.count) to Programs"),
                                     systemImage: "plus", size: .medium, enabled: !picked.isEmpty && !adding) {
                        Task {
                            adding = true
                            let n = await flow.addOpenGymRoutines(picked, repo: model.repo)
                            adding = false
                            if n > 0 { noopWithAnimation(NoopMotion.swap) { added = n } }
                            else { flow.importError = "The routines could not be saved. Nothing was added." }
                        }
                    }
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        .noopSheetHeader {
            NoopSheetHeader(title: "OpenGym") { dismiss() }
        }
        .background(NoopCanvasFill())
        .noopPageAccent(.volt)
        .sensoryFeedback(.success, trigger: added)
    }

    private var routines: some View {
        VStack(spacing: 0) {
            ForEach(plan.routines, id: \.sourceId) { r in
                let on = picked.contains(r.sourceId)
                Button {
                    noopWithAnimation(NoopMotion.swap) { if on { picked.remove(r.sourceId) } else { picked.insert(r.sourceId) } }
                } label: {
                    HStack(spacing: NoopSpace.s) {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(on ? AnyShapeStyle(accent) : AnyShapeStyle(NoopQuietInk(.muted)))
                            .contentTransition(.symbolEffect(.replace))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.title.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                            Text(r.lines.prefix(3).map(\.title).joined(separator: ", ")
                                 + (r.lines.count > 3 ? String(localized: " and \(r.lines.count - 3) more") : ""))
                                .font(NoopHTMLFont.sans(NoopType.caption))
                                .foregroundStyle(NoopQuietInk())
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(NoopPlainHitStyle())
                .disabled(added != nil)
                .sensoryFeedback(.selection, trigger: on)
                .accessibilityAddTraits(on ? .isSelected : [])
                if r.sourceId != plan.routines.last?.sourceId { Divider().overlay(NoopHTMLColor.border) }
            }
        }
        .padding(NoopSpace.m)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
    }
}
#endif
