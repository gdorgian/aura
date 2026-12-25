#if os(iOS)
import SwiftUI

// MARK: - Sober: the lock (23 Dec 2026)
//
// "Can someone who holds my phone see this?" With the lock on, the page and its sheets open with Face ID or the passcode,
// and Today and the Timeline say "Sober" with no habit. The page keeps its place under the cover, so opening it again
// goes on where it was. When it locks is `SoberLock`'s to say.

/// Hides what it covers while Sober is locked, or while Aura is in the app switcher.
struct NoopSoberCover: ViewModifier {
    /// The words and the button. A chip in the hand lies over a page that says them already.
    var says = true
    private let lock = SoberLock.shared

    init(says: Bool = true) { self.says = says }

    func body(content: Content) -> some View {
        let hides = lock.hides
        content
            .opacity(hides ? 0 : 1)
            .allowsHitTesting(!hides)
            .accessibilityHidden(hides)
            .overlay { if hides, says { NoopSoberLocked() } }
    }
}

/// The locked page's words.
struct NoopSoberLocked: View {
    var body: some View {
        VStack(spacing: NoopSpace.m) {
            Image(systemName: "lock.fill").font(.system(size: 34, weight: .light)).foregroundStyle(NoopHTMLColor.inkSoft)
                .accessibilityHidden(true)
            Text("Sober is locked")
                .font(NoopHTMLFont.outfit(NoopType.title3, weight: .light)).foregroundStyle(NoopHTMLColor.ink)
                .accessibilityAddTraits(.isHeader)
            NoopActionButton(title: "Unlock", variant: .secondary, fullWidth: false) { SoberLock.shared.unlock() }
        }
        .padding(NoopSpace.l)
    }
}

/// The switch, and what it covers.
struct NoopSoberLockSheet: View {
    @Environment(Repository.self) private var repo
    private let lock = SoberLock.shared
    /// This iPhone has no passcode: the switch says so and stays off.
    @State private var noPasscode = SoberLock.shared.held == .noPasscode

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                NoopDiscCard {
                    NoopToggleRow(title: "Lock Sober", subtitle: "Face ID, Touch ID or your passcode opens it. It locks again when you have been away from Aura for a minute.",
                                  isOn: Binding(get: { lock.shownOn }, set: { on in
                                      Task {
                                          noPasscode = await lock.turn(on, repo: repo) == .noPasscode
                                          if !noPasscode { NoopHaptics.play(.tick) }
                                      }
                                  }))
                        .padding(.vertical, NoopSpace.s)
                }
                if noPasscode {
                    note("This iPhone has no passcode, so there is nothing to lock Sober with. Set one in iOS Settings, then come back.", ink: NoopHTMLColor.ink)
                }
                note("Today and the Timeline then name no habit. Widgets show an empty ring, and Siri and notifications name nothing.")
                note("\u{201C}I have an urge\u{201D} always opens. While Sober is locked it shows no habit, reason or person.")
            }
            .padding(.horizontal, NoopSpace.l).padding(.bottom, NoopSpace.xl)
        }
        .noopAnimation(NoopMotion.reveal, value: noPasscode)
        .noopPageSheetHeader("Lock")
        .noopSheet()
    }

    private func note(_ text: String, ink: Color = NoopHTMLColor.copy) -> some View {
        Text(text.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(ink)
            .fixedSize(horizontal: false, vertical: true)
    }
}
#endif
