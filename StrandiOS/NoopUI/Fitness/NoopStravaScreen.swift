#if os(iOS)
import SwiftUI
import WhoopStore

/// Strava: connect with the wearer's own API application, then sessions logged here go to Strava with the
/// strap's heart rate, and Strava's activities arrive here with their map. The sibling of `NoopHevyScreen`,
/// and laid out the same way.
struct NoopStravaScreen: View {
    @Environment(AppModel.self) private var model
    @Bindable private var strava = StravaSync.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var clientId = ""
    @State private var clientSecret = ""
    @State private var connected = StravaSync.shared.isConnected
    @State private var confirmingDisconnect = false
    @State private var finishedPulse = 0
    @FocusState private var focused: Field?

    private enum Field { case id, secret }
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    private var accent: Color { NoopAccent.page(.of(NoopHTMLColor.amber), theme).words }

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
            NoopSheetHeader(title: "Strava") { dismiss() }
        }
        .scrollDismissesKeyboard(.interactively)
        .background(NoopCanvasFill())
        .noopPageAccent(.of(NoopHTMLColor.amber))
        .sensoryFeedback(.success, trigger: finishedPulse)
        .onChange(of: strava.phase) { _, phase in if case .done = phase { finishedPulse += 1 } }
        .confirmationDialog("Disconnect Strava?", isPresented: $confirmingDisconnect, titleVisibility: .visible) {
            Button("Keep the activities already here") { disconnect(remove: false) }
            Button("Remove them too", role: .destructive) { disconnect(remove: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Aura forgets the sign-in and the application. Nothing on Strava changes.")
        }
    }

    // MARK: - Hero

    private var hero: some View {
        VStack(spacing: NoopSpace.m) {
            HStack(spacing: 0) {
                disc(symbol: "figure.run", label: "Strava")
                NoopHevyLink(active: strava.isBusy, joined: connected, color: accent)
                    .frame(height: 20)
                disc(symbol: "waveform.path.ecg", label: "Aura")
            }
            VStack(spacing: 6) {
                Text(connected ? "Strava and Aura, in step" : "Strava and Aura, both ways")
                    .font(NoopHTMLFont.outfit(NoopType.title2))
                    .tracking(-0.6)
                    .foregroundStyle(NoopHTMLColor.ink)
                    .multilineTextAlignment(.center)
                Text(connected
                     ? "Sessions you finish here reach Strava. Strava's activities arrive here with their map."
                     : "Your sessions go to Strava. Your Strava activities come here with their map.")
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
                // The upload carries a strap's heart rate only.
                if !NoopStraps.fitbitOnly(model.deviceRegistry?.devices ?? []) {
                    bullet("heart.fill", "Strap heart rate, every second", "Strava shows the full curve, your zones and the effort.")
                }
                bullet("map", "Strava's activities, with their map", "Runs and rides from the last month, then each new one, with route and kilometre splits.")
                bullet("checkmark.seal", "Never twice", "Each session goes up once, and what Aura sent never comes back as a copy.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(NoopSpace.m)
            .noopPageCard(NoopRadius.card)

            steps

            VStack(alignment: .leading, spacing: NoopSpace.xs) {
                NoopSectionLabel("Your Strava application")
                credentialField("number", String(localized: "Client ID"), text: $clientId, field: .id, secure: false)
                credentialField("key.fill", "Client Secret", text: $clientSecret, field: .secret, secure: true)
            }

            status
            NoopActionButton(title: strava.isBusy ? "Connecting…" : "Connect with Strava", systemImage: "link",
                             enabled: !clientId.trimmingCharacters(in: .whitespaces).isEmpty
                                && !clientSecret.trimmingCharacters(in: .whitespaces).isEmpty && !strava.isBusy,
                             action: connect)
            Text("Both stay in this phone's Keychain. Aura talks to Strava only to send and read activities, and never to anyone else.")
                .font(NoopHTMLFont.sans(NoopType.eyebrow))
                .foregroundStyle(NoopQuietInk())
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Making the application is the one step Noop Aura cannot do for the wearer, so it is spelled out.
    private var steps: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopSectionLabel("Once, on strava.com")
            step(1, "Open strava.com/settings/api and create an application.")
            step(2, "Any name and website will do. Set Authorization Callback Domain to localhost.")
            step(3, "Copy the Client ID and Client Secret into the boxes below.")
            Button {
                if let url = URL(string: "https://www.strava.com/settings/api") { openURL(url) }
            } label: {
                Text("Open strava.com/settings/api  ↗")
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                    .foregroundStyle(accent)
            }
            .buttonStyle(NoopPlainHitStyle())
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

    private func credentialField(_ symbol: String, _ placeholder: String, text: Binding<String>,
                                 field: Field, secure: Bool) -> some View {
        HStack(spacing: NoopSpace.s) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(focused == field ? AnyShapeStyle(accent) : AnyShapeStyle(NoopQuietInk(.muted)))
                .frame(width: 18)
            Group {
                if secure { SecureField(placeholder, text: text) } else { TextField(placeholder, text: text).keyboardType(.numberPad) }
            }
            .font(NoopHTMLFont.sans(NoopType.subhead))
            .foregroundStyle(NoopHTMLColor.ink)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($focused, equals: field)
            .submitLabel(field == .id ? .next : .go)
            .onSubmit { if field == .id { focused = .secret } else { connect() } }
        }
        .padding(.horizontal, NoopSpace.m)
        .frame(height: 52)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous)
            .strokeBorder(focused == field ? accent.opacity(0.45) : NoopHTMLColor.border, lineWidth: 0.5))
        .noopAnimation(NoopMotion.swap, value: focused)
    }

    private func bullet(_ symbol: String, _ title: String, _ line: String) -> some View {
        HStack(alignment: .top, spacing: NoopSpace.s) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Text(line.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Connected

    private var connectedBody: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(strava.account ?? "Strava")
                            .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.ink)
                        Text(syncedLine.noopLocalized)
                            .font(NoopHTMLFont.sans(NoopType.caption))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .contentTransition(.opacity)
                    }
                    Spacer()
                    count(strava.receivedCount, "in")
                    count(strava.sentCount, "sent")
                }
                status
                NoopActionButton(title: strava.isBusy ? "Syncing…" : "Sync now", systemImage: "arrow.triangle.2.circlepath",
                                 variant: .secondary, size: .medium, enabled: !strava.isBusy) {
                    Task { await strava.sync(repo: model.repo) }
                }
            }
            .padding(NoopSpace.m)
            .noopPageCard(NoopRadius.card)

            NoopToggleRow(title: "Send sessions automatically",
                          subtitle: "Each session you finish from now on, once, at the next sync. Sessions from Apple Health or a file are never sent.",
                          isOn: $strava.sendSessions)
                .padding(.vertical, NoopSpace.xs)
                .padding(.horizontal, NoopSpace.m)
                .noopPageCard(NoopRadius.card)

            NoopActionButton(title: "Disconnect Strava", variant: .destructive, size: .medium) { confirmingDisconnect = true }
                .padding(.top, NoopSpace.xs)
        }
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    private var syncedLine: String {
        guard let last = strava.lastSync else { return "Not synced yet" }
        let ago = last.timeIntervalSinceNow > -60 ? "just now" : last.formatted(.relative(presentation: .named))
        return String(localized: "Synced \(ago)")
    }

    private func count(_ value: Int, _ label: String) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text("\(value)")
                .font(NoopHTMLFont.outfit(NoopType.title2, weight: .light))
                .foregroundStyle(NoopHTMLColor.ink)
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(value)))
                .noopAnimation(.snappy, value: value)
            Text(label.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopQuietInk())
        }
        .frame(minWidth: 44, alignment: .trailing)
    }

    // MARK: - Status

    @ViewBuilder private var status: some View {
        switch strava.phase {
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

    private func disconnect(remove: Bool) {
        Task {
            await strava.disconnect(removeReceived: remove, repo: model.repo)
            noopWithAnimation(NoopMotion.glide) { connected = false }
        }
    }

    private func connect() {
        focused = nil
        Task {
            if await strava.connect(clientId: clientId, clientSecret: clientSecret, repo: model.repo) {
                clientId = ""
                clientSecret = ""
                noopWithAnimation(NoopMotion.glide) { connected = true }
            }
        }
    }
}
#endif
