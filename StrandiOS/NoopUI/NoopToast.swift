#if os(iOS)
import SwiftUI

/// One toast for the whole app: a short line for what was just saved or logged, with up to two actions
/// (Undo, Change time). Pages call `NoopToastCenter.shared.show(...)`; the shell and every sheet draw it in the
/// same place, so it never differs in style, length or position from page to page. A new toast replaces the
/// one showing.
@MainActor
@Observable
final class NoopToastCenter {
    static let shared = NoopToastCenter()

    struct Action {
        let title: String
        let run: () -> Void
    }

    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let text: String
        let symbol: String?
        let tint: Color?
        let actions: [Action]
        static func == (a: Toast, b: Toast) -> Bool { a.id == b.id }
    }

    private(set) var current: Toast?

    /// Shows `text` for 3.5 s, or 6 s when it offers an action, then hides it. VoiceOver hears it, and
    /// has 20 s to reach an action: 6 s is gone before the cursor gets there.
    func show(_ text: String, symbol: String? = nil, tint: Color? = nil, actions: [Action] = []) {
        let toast = Toast(text: text, symbol: symbol, tint: tint, actions: Array(actions.prefix(2)))
        let voiceOver = UIAccessibility.isVoiceOverRunning
        if voiceOver {
            AccessibilityNotification.Announcement(([text] + toast.actions.map(\.title)).joined(separator: ", ")).post()
        }
        // One tap of feedback here, not in each host: a sheet and the shell both draw the toast.
        NoopHaptics.play(.tick)
        noopWithAnimation(NoopMotion.enterShort) { current = toast }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(actions.isEmpty ? 3.5 : voiceOver ? 20 : 6))
            if current == toast { noopWithAnimation(NoopMotion.enterShort) { current = nil } }
        }
    }

    func dismiss() {
        noopWithAnimation(NoopMotion.enterShort) { current = nil }
    }
}

/// The current toast where it is placed: in the shell's bottom column above the tab bar, or at a sheet's foot.
struct NoopToastSlot: View {
    private let center = NoopToastCenter.shared

    var body: some View {
        if let toast = center.current {
            pill(toast)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .id(toast.id)
        }
    }

    private func pill(_ toast: NoopToastCenter.Toast) -> some View {
        HStack(spacing: NoopSpace.s) {
            if let symbol = toast.symbol {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(toast.tint ?? NoopHTMLColor.ink)
            }
            Text(toast.text)
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
                .lineLimit(2)
            Spacer(minLength: NoopSpace.xs)
            ForEach(Array(toast.actions.enumerated()), id: \.offset) { _, action in
                NoopActionButton(title: action.title, variant: .secondary, size: .small, fullWidth: false) {
                    center.dismiss()
                    action.run()
                }
            }
        }
        .padding(.leading, NoopSpace.m).padding(.trailing, NoopSpace.xs)
        .frame(minHeight: 52)
        // The toast's own colour through the glass when it has one, else the page's accent.
        .noopPopupGlass(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous), tint: toast.tint)
        .accessibilityElement(children: .contain)
    }
}

/// A sheet's toast at its foot; touches outside the pill pass through.
private struct NoopToastHost: ViewModifier {
    let bottom: CGFloat
    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            NoopToastSlot().padding(.horizontal, NoopSpace.gutter).padding(.bottom, bottom)
        }
    }
}

extension View {
    /// Where the app's toast shows in a sheet (the shell places its own above the tab bar).
    func noopToastHost(bottom: CGFloat = 24) -> some View { modifier(NoopToastHost(bottom: bottom)) }
}
#endif
