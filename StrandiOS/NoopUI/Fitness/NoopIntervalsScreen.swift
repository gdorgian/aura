#if os(iOS)
import SwiftUI

/// Intervals.icu: paste the wearer's own API key, then sessions logged here go there as FIT files with the
/// strap's heart rate, the route, power and cadence. The sibling of `NoopStravaScreen`, laid out the same
/// way, with one key in place of an application and a sign-in.
struct NoopIntervalsScreen: View {
    @Environment(AppModel.self) private var model
    @Bindable private var intervals = IntervalsSync.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var key = ""
    @State private var connected = IntervalsSync.shared.isConnected
    @State private var confirmingDisconnect = false
    @State private var finishedPulse = 0
    @FocusState private var focused: Bool

    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    private var accent: Color { NoopAccent.page(.of(NoopHTMLColor.blue), theme).words }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.l) {
                hero
                if connected { connectedBody } else { connectBody }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        .noopSheetHeader {
            NoopSheetHeader(title: "Intervals.icu") { dismiss() }
        }
        .scrollDismissesKeyboard(.interactively)
        .background(NoopCanvasFill())
        .noopPageAccent(.of(NoopHTMLColor.blue))
        .onAppear { intervals.clearStatus() }
        .sensoryFeedback(.success, trigger: finishedPulse)
        .onChange(of: intervals.phase) { _, phase in if case .done = phase { finishedPulse += 1 } }
        .confirmationDialog("Disconnect Intervals.icu?", isPresented: $confirmingDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) {
                intervals.disconnect()
                noopWithAnimation(NoopMotion.glide) { connected = false }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Aura forgets the key. Nothing on Intervals.icu changes.")
        }
    }

    // MARK: - Hero

    private var hero: some View {
        VStack(spacing: NoopSpace.m) {
            HStack(spacing: 0) {
                disc(symbol: "chart.xyaxis.line", label: "Intervals.icu")
                NoopHevyLink(active: intervals.isBusy, joined: connected, color: accent)
                    .frame(height: 20)
                disc(symbol: "waveform.path.ecg", label: "Aura")
            }
            VStack(spacing: 6) {
                Text(connected ? "Sessions go to Intervals.icu" : "Your sessions, on Intervals.icu")
                    .font(NoopHTMLFont.outfit(NoopType.title2))
                    .tracking(-0.6)
                    .foregroundStyle(NoopHTMLColor.ink)
                    .multilineTextAlignment(.center)
                Text("Each session goes as a FIT file with the route, and with heart rate, power and cadence where they are available.")
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, NoopSpace.xs)
    }

    private func disc(symbol: String, label: String) -> some View {
        VStack(spacing: NoopSpace.xs) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(connected ? accent : NoopHTMLColor.inkSoft)
                .frame(width: 72, height: 72)
                .background(Color.white.opacity(0.06), in: Circle())
                .overlay(Circle().strokeBorder(connected ? accent.opacity(0.35) : NoopHTMLColor.borderStrong, lineWidth: 0.5))
                .noopAnimation(NoopMotion.swap, value: connected)
            Text(label.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                .foregroundStyle(NoopHTMLColor.copy)
        }
    }

    // MARK: - Not connected

    private var connectBody: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                NoopSectionLabel("Once, on intervals.icu")
                step(1, "Open Settings on intervals.icu and scroll to Developer Settings.")
                step(2, "Copy the API key into the box below.")
                Button {
                    if let url = URL(string: "https://intervals.icu/settings") { openURL(url) }
                } label: {
                    Text("Open intervals.icu/settings  ↗")
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                        .foregroundStyle(accent)
                }
                .buttonStyle(NoopPlainHitStyle())
            }

            VStack(alignment: .leading, spacing: NoopSpace.xs) {
                NoopSectionLabel("Your API key")
                HStack(spacing: NoopSpace.s) {
                    Image(systemName: "key.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(focused ? AnyShapeStyle(accent) : AnyShapeStyle(NoopQuietInk(.muted)))
                        .frame(width: 18)
                    SecureField("API key", text: $key)
                        .font(NoopHTMLFont.sans(NoopType.subhead))
                        .foregroundStyle(NoopHTMLColor.ink)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focused)
                        .submitLabel(.go)
                        .onSubmit(connect)
                }
                .padding(.horizontal, NoopSpace.m)
                .frame(height: 52)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous)
                    .strokeBorder(focused ? accent.opacity(0.45) : NoopHTMLColor.border, lineWidth: 0.5))
                .noopAnimation(NoopMotion.swap, value: focused)
            }

            status
            NoopActionButton(title: intervals.isBusy ? "Checking…" : "Connect", systemImage: "link",
                             enabled: !key.trimmingCharacters(in: .whitespaces).isEmpty && !intervals.isBusy,
                             action: connect)
            Text("The key stays in this phone's Keychain. Aura sends it only to intervals.icu, and only to upload sessions.")
                .font(NoopHTMLFont.sans(NoopType.eyebrow))
                .foregroundStyle(NoopQuietInk())
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func step(_ n: Int, _ line: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: NoopSpace.s) {
            Text("\(n)")
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                .foregroundStyle(accent)
                .monospacedDigit()
                .frame(width: 16, alignment: .leading)
            Text(line.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Connected

    private var connectedBody: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(intervals.account ?? "Intervals.icu")
                            .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.ink)
                        Text(syncedLine.noopLocalized)
                            .font(NoopHTMLFont.sans(NoopType.caption))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .contentTransition(.opacity)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("\(intervals.sentCount)")
                            .font(NoopHTMLFont.outfit(NoopType.title2, weight: .light))
                            .foregroundStyle(NoopHTMLColor.ink)
                            .monospacedDigit()
                            .contentTransition(.numericText(value: Double(intervals.sentCount)))
                            .noopAnimation(.snappy, value: intervals.sentCount)
                        Text("sent")
                            .font(NoopHTMLFont.sans(NoopType.caption))
                            .foregroundStyle(NoopQuietInk())
                    }
                    .frame(minWidth: 44, alignment: .trailing)
                }
                status
                NoopActionButton(title: intervals.isBusy ? "Sending…" : "Send now", systemImage: "arrow.up.circle",
                                 variant: .secondary, size: .medium, enabled: !intervals.isBusy) {
                    Task { await intervals.sync(repo: model.repo) }
                }
            }
            .padding(NoopSpace.m)
            .noopPageCard(NoopRadius.card)

            NoopToggleRow(title: "Send sessions automatically",
                          subtitle: "Each session you finish from now on, once, at the next sync. Sessions from Apple Health or a file are never sent.",
                          isOn: $intervals.sendSessions)
                .padding(.vertical, NoopSpace.xs)
                .padding(.horizontal, NoopSpace.m)
                .noopPageCard(NoopRadius.card)

            NoopActionButton(title: "Disconnect Intervals.icu", variant: .destructive, size: .medium) { confirmingDisconnect = true }
                .padding(.top, NoopSpace.xs)
        }
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    private var syncedLine: String {
        guard let last = intervals.lastSync else { return "Not synced yet" }
        let ago = last.timeIntervalSinceNow > -60 ? "just now" : last.formatted(.relative(presentation: .named))
        return String(localized: "Synced \(ago)")
    }

    // MARK: - Status

    @ViewBuilder private var status: some View {
        switch intervals.phase {
        case .idle: EmptyView()
        case .working(let line):
            HStack(spacing: NoopSpace.xs) {
                ProgressView().controlSize(.small).tint(accent)
                Text(line.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .contentTransition(.opacity)
            }
            .noopAnimation(NoopMotion.swap, value: line)
        case .done(let line):
            Label(line, systemImage: "checkmark.circle.fill")
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                .foregroundStyle(accent)
                .transition(.opacity)
        case .failed(let line):
            Label(line, systemImage: "exclamationmark.triangle.fill")
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopPageInk(NoopHTMLColor.red))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func connect() {
        focused = false
        Task {
            if await intervals.connect(key: key) {
                key = ""
                noopWithAnimation(NoopMotion.glide) { connected = true }
            }
        }
    }
}
#endif
