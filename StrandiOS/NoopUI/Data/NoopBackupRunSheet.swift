#if os(iOS)
import SwiftUI

/// A restore or merge as the sheet shows it, from the first stage until the wearer closes it.
struct NoopBackupRun: Equatable {
    var merge: Bool
    var step: BackupStep = .opening
    var done = false
    var failure: String?

    var running: Bool { !done && failure == nil }
}

/// Holds the sheet at the app's root, so it stays whatever page started the restore.
struct NoopBackupRunHost: View {
    private let flow = NoopDataFlow.shared

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            // Read here, in the body, so a run starting or ending redraws this view.
            .sheet(isPresented: .constant(flow.backupRun != nil)) {
                NoopBackupRunSheet()
                    .interactiveDismissDisabled()
                    // The data pages' colour.
                    .noopPageAccent(NoopAccent(fill: NoopHTMLColor.blush, ink: NoopHTMLColor.blushInk))
            }
    }
}

private struct NoopBackupRunSheet: View {
    private let flow = NoopDataFlow.shared
    @Environment(\.noopAccent) private var accent
    /// The last run shown, so the sheet keeps its words while it slides away.
    @State private var shown = NoopBackupRun(merge: true)
    /// The content's own height: the sheet is as tall as what it says, and scrolls only past a full screen.
    @State private var height: CGFloat = 520

    private var stages: [(step: BackupStep, name: LocalizedStringKey)] {
        [(.opening, "Opening the backup"),
         (.checking, "Checking it"),
         (.savingCopy, "Keeping a copy of this phone's record"),
         shown.merge ? (.adding, "Adding your history") : (.replacing, "Replacing the record"),
         (.settings, "Bringing back goals and settings")]
    }

    private var current: Int { stages.firstIndex { $0.step == shown.step } ?? 0 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                VStack(alignment: .leading, spacing: NoopSpace.xs) {
                    Text(title)
                        .font(NoopHTMLFont.sheetTitle).tracking(-0.4)
                        .foregroundStyle(NoopHTMLColor.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(detail)
                        .font(NoopHTMLFont.sans(NoopType.footnote))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .contentTransition(.opacity)

                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(stages.enumerated()), id: \.offset) { index, stage in
                        row(stage.name, state: state(of: index))
                        if index < stages.count - 1 {
                            Divider().overlay(NoopHTMLColor.border).padding(.leading, 54)
                        }
                    }
                }
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))

                if !shown.running {
                    NoopActionButton(title: shown.done ? "Close Aura" : "Close") {
                        if shown.done { flow.closeToLoadRestore() } else { flow.dismissBackupRun() }
                    }
                    .transition(.opacity.combined(with: .offset(y: 8)))
                }
            }
            .padding(NoopSpace.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .noopSheet([.height(height)])
        .noopAnimation(NoopMotion.settle, value: shown)
        .onChange(of: flow.backupRun, initial: true) { _, run in
            guard let run else { return }
            if run.done, !shown.done {
                NoopHaptics.play(.save)
                AccessibilityNotification.Announcement(String(localized: "Done")).post()
            } else if run.failure != nil, shown.failure == nil {
                NoopHaptics.play(.cancel)
            } else if run.step != shown.step {
                NoopHaptics.play(.tick)
            }
            shown = run
        }
    }

    private var title: LocalizedStringKey {
        if shown.done { return shown.merge ? "Your history is added" : "Your backup is restored" }
        if shown.failure != nil { return shown.merge ? "Nothing was added" : "Nothing was restored" }
        return shown.merge ? "Adding your backup" : "Restoring your backup"
    }

    private var detail: LocalizedStringKey {
        if shown.done {
            return "One last step. Aura has to close to load it. Then open it again from your home screen and everything is there."
        }
        if let failure = shown.failure { return "\(failure)" }
        return "Keep Aura open. A large backup can take several minutes."
    }

    private enum RowState { case waiting, running, done, failed }

    private func state(of index: Int) -> RowState {
        if shown.done || index < current { return .done }
        if index > current { return .waiting }
        return shown.failure == nil ? .running : .failed
    }

    private func row(_ name: LocalizedStringKey, state: RowState) -> some View {
        HStack(spacing: NoopSpace.s) {
            ZStack {
                switch state {
                case .running:
                    ProgressView().tint(accent.fill)
                case .waiting:
                    Image(systemName: "circle").foregroundStyle(NoopQuietInk())
                case .done:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(NoopHTMLColor.green)
                case .failed:
                    Image(systemName: "xmark.circle.fill").foregroundStyle(NoopHTMLColor.warm)
                }
            }
            .font(.system(size: 20, weight: .medium))
            .frame(width: 24, height: 24)
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
            Text(name)
                .font(NoopHTMLFont.sans(NoopType.subhead, weight: state == .running ? .semibold : .regular))
                .foregroundStyle(state == .waiting ? NoopHTMLColor.faint
                                 : state == .running ? accent.fill : NoopHTMLColor.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, NoopSpace.m)
        .padding(.vertical, NoopSpace.s)
        .frame(minHeight: 48)
        .accessibilityElement(children: .combine)
        .accessibilityValue(state == .done ? Text("Done") : state == .running ? Text("In progress")
                            : state == .failed ? Text("Failed") : Text("Waiting"))
    }
}
#endif
