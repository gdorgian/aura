#if os(iOS)
import SwiftUI

/// The button held for three seconds to lock the bar, as `NoopSoberHold` is: the breath rises under the hand and letting
/// go takes it all back. This one is the page's main button and fills from the left while it is held. With VoiceOver or
/// Switch Control it is a button and one question.
struct NoopYearBarHold: View {
    /// Held right now; the page around it follows.
    @Binding var holding: Bool
    /// Each twelfth of the hold, 1 to 12.
    let month: (Int) -> Void
    let done: () -> Void
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl
    @Environment(\.scenePhase) private var scenePhase
    @State private var asking = false
    @State private var months: Task<Void, Never>?

    static let seconds = 3.0
    private static let height: CGFloat = 56

    var body: some View {
        Group {
            if voiceOver || switchControl {
                NoopActionButton(title: "Lock it in", systemImage: "lock.fill") { asking = true }
            } else {
                face
                    .contentShape(Capsule())
                    .onLongPressGesture(minimumDuration: Self.seconds, maximumDistance: 60) {
                        finish()
                    } onPressingChanged: { press($0) }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Lock it in")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { asking = true }
            }
        }
        .onDisappear { letGo() }
        .task { if NoopYearBarDemo.holds { press(true) } }
        .onChange(of: scenePhase) { _, phase in if phase != .active { letGo() } }
        .confirmationDialog("Lock this in for the year?", isPresented: $asking, titleVisibility: .visible) {
            Button("Lock it in") { finish() }
        }
    }

    private var face: some View {
        ZStack {
            Capsule().fill(holding ? Color(hex: 0x4A3823) : NoopHTMLColor.warm)
            Rectangle().fill(NoopHTMLColor.warm)
                .scaleEffect(x: holding ? 1 : 0, anchor: .leading)
                .clipShape(Capsule())
                // Reduce Motion keeps this one: it shows how long is left to hold.
                .animation(holding ? .linear(duration: Self.seconds) : NoopMotion.fade, value: holding)
                .opacity(holding ? 1 : 0)
            Capsule().strokeBorder(NoopHTMLColor.warm, lineWidth: 1.5)
            HStack(spacing: NoopSpace.xs) {
                Image(systemName: "lock.fill").font(.system(size: 16, weight: .semibold))
                if !holding {
                    Text("Hold to lock it in").font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                        .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.8)
                }
            }
            .foregroundStyle(NoopHTMLColor.warmInk)
            .padding(.horizontal, NoopSpace.l)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
    }

    private func press(_ down: Bool) {
        guard down else { return letGo() }
        holding = true
        NoopHaptics.breath(inhale: true, seconds: Self.seconds)
        months?.cancel()
        months = Task { @MainActor in
            for i in 1...12 {
                try? await Task.sleep(for: .seconds(Self.seconds / 12))
                guard !Task.isCancelled else { return }
                month(i)
                // The last one gives way to the hit of the lock.
                if i < 12 { NoopHaptics.detent(strength: Float(i) / 12) }
            }
        }
    }

    private func letGo() {
        months?.cancel()
        months = nil
        NoopHaptics.stopBreath()
        if holding { holding = false }
    }

    private func finish() {
        letGo()
        NoopHaptics.play(.barLocked)
        done()
    }
}
#endif
