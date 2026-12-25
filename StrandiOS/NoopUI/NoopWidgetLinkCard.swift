import SwiftUI

/// Settings → Widgets: whether the widgets can actually reach the app's data under the signature
/// this copy was installed with. Free SideStore/AltStore installs, paid signing certificates and a
/// developer's own Xcode build each hand out the shared App Group differently, and when it is
/// missing the widgets fail silently; this card turns that into one plain sentence and a fix.
struct NoopWidgetLinkCard: View {
    @State private var status = WidgetSnapshot.storageStatus()
    @State private var help = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Circle()
                .fill(tint)
                .frame(width: 8, height: 8)
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: 2) {
                Text(title.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(NoopHTMLColor.ink)
                Text(detail.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                    .lineSpacing(2.7)
                    .fixedSize(horizontal: false, vertical: true)
                if !isConnected {
                    Button("How to fix it") { help = true }
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.blueLight)
                        .buttonStyle(.plain)
                        .frame(minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(NoopHTMLColor.border, lineWidth: 0.5))
        .accessibilityElement(children: .contain)
        .onAppear { status = WidgetSnapshot.storageStatus() }
        .sheet(isPresented: $help) { NoopWidgetHelpSheet { help = false }.noopSheet() }
    }

    private var isConnected: Bool {
        if case .connected = status { return true }
        return false
    }

    private var tint: Color {
        switch status {
        case .connected: NoopHTMLColor.green
        case .noWidgetRead: NoopHTMLColor.warm
        case .notShared: NoopHTMLColor.red
        }
    }

    private var title: String {
        switch status {
        case .connected: "Widgets are connected"
        case .noWidgetRead: "No widget has read the app yet"
        case .notShared: "Widgets can’t reach the app"
        }
    }

    private var detail: String {
        switch status {
        case .connected(let lastRead):
            return String(localized: "A widget last read Aura’s data \(lastRead.formatted(.relative(presentation: .named))).")
        case .noWidgetRead:
            return "Add one from the Home Screen. If it stays empty, the tool that installed Aura signed the widget without the app’s shared storage."
        case .notShared:
            return "The tool that installed Aura gave it no shared storage (App Group), so widgets can’t read anything."
        }
    }
}
