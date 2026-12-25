import SwiftUI

/// Why the widgets are empty and how to fix it, per install tool (4 Nov 2026). Opened by tapping a
/// widget that cannot reach the app, and from Settings › Widgets. The widgets need an App Group: shared
/// storage the signer must grant to both the app and its widget. Tools that sign with one profile for
/// every app (a "wildcard" profile) cannot grant one.
struct NoopWidgetHelpSheet: View {
    let close: () -> Void
    @State private var status = WidgetSnapshot.storageStatus()
    @State private var copied = false

    private struct Tool: Identifiable {
        let name: String
        let works: Bool
        let steps: String
        var id: String { name }
    }

    private static let tools: [Tool] = [
        Tool(name: "SideStore or AltStore", works: true,
             steps: "Install the .ipa through SideStore or AltStore. They create the shared storage for your own Apple ID, free accounts included. Widgets work."),
        Tool(name: "Sideloadly", works: true,
             steps: "Sign in with your Apple ID instead of importing a certificate, and leave app extensions in. Sideloadly then creates the shared storage."),
        Tool(name: "Xcode", works: true,
             steps: "Build with your own developer account. Xcode registers the App Group for you."),
        Tool(name: "KravaSign", works: false,
             steps: "KravaSign signs with its own certificate. If it offers an App Groups or \u{201C}keep extensions\u{201D} option, turn it on and sign again. Without it, widgets can\u{2019}t reach the app; use SideStore or AltStore for widgets."),
        Tool(name: "Feather or ESign", works: false,
             steps: "With a bought certificate they usually sign with a wildcard profile, which can\u{2019}t carry shared storage. Use a profile made for Aura with App Groups switched on, if your certificate seller offers one, or install with SideStore or AltStore."),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.cardGap) {
                Text(headline.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)

                NoopLabeledSection(title: "By install tool", topGap: NoopSpace.s) {
                    VStack(spacing: 0) {
                        ForEach(Array(Self.tools.enumerated()), id: \.element.id) { i, tool in
                            if i > 0 { Divider().overlay(NoopHTMLColor.border) }
                            HStack(alignment: .top, spacing: NoopSpace.s) {
                                Image(systemName: tool.works ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(tool.works ? NoopHTMLColor.green : NoopHTMLColor.warm)
                                    .padding(.top, 2)
                                    .accessibilityLabel(tool.works ? "Widgets work" : "Widgets may not work")
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(tool.name.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium))
                                        .foregroundStyle(NoopHTMLColor.ink)
                                    Text(tool.steps.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption))
                                        .foregroundStyle(NoopHTMLColor.copy)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, NoopSpace.s)
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .padding(.horizontal, NoopSpace.cardPadding)
                    .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                }

                Text("After reinstalling, open Aura once, then remove the widget and add it again.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)

                NoopLabeledSection(title: "Details", topGap: NoopSpace.s) {
                    VStack(alignment: .leading, spacing: NoopSpace.xs) {
                        ForEach(WidgetSnapshot.storageDetails, id: \.self) { line in
                            Text(line.noopLocalized).font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(NoopHTMLColor.copy)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                        Button {
                            UIPasteboard.general.string = WidgetSnapshot.storageDetails.joined(separator: "\n")
                            NoopHaptics.play(.tick)
                            copied = true
                        } label: {
                            Label(copied ? String(localized: "Copied") : String(localized: "Copy details"), systemImage: copied ? "checkmark" : "doc.on.doc")
                                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.blueLight)
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.plain)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, NoopSpace.cardPadding)
                    .padding(.top, NoopSpace.s)
                    .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                }
                Text("Send these lines with a bug report if widgets still can\u{2019}t reach the app. They hold only storage names.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        .noopSheetHeader { NoopSheetHeader(title: "Widgets", close: close) }
        .onAppear { status = WidgetSnapshot.storageStatus() }
    }

    private var headline: String {
        switch status {
        case .connected:
            "Widgets are connected and reading Aura\u{2019}s data."
        case .noWidgetRead:
            "No widget has read the app yet. If one stays empty, the tool that installed Aura may not have given it shared storage."
        case .notShared:
            "Widgets can\u{2019}t reach the app: the tool that installed Aura gave it no shared storage (an App Group), so the widget can\u{2019}t read what the app saves. Reinstalling with a tool that keeps it fixes this."
        }
    }
}
