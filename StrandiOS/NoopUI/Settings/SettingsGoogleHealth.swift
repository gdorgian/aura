import SwiftUI
import StrandDesign

/// Devices › Fitbit: the Fitbit's Google Health link (`GoogleHealthLink`), its sign-in and state. Without a Google client it
/// shows the guide that makes one (`NoopGoogleSetupGuide`): every wearer uses their own.
struct NoopGoogleHealthCard: View {
    let repo: Repository
    private let link = GoogleHealthLink.shared
    /// The wearer's own Google client, watched here: `GoogleHealthLink.isConfigured` reads it from UserDefaults, so
    /// pasting or forgetting one swaps the guide and the link card.
    @AppStorage(GoogleHealthLink.ownClientIdKey) private var ownClientIdSeen: String?
    private let green = Color(hex: 0x30D158)
    private static let relative = RelativeDateTimeFormatter()

    var body: some View {
        let _ = ownClientIdSeen
        if GoogleHealthLink.isConfigured {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                linkCard
                if GoogleHealthLink.ownClientId != nil, link.state == .signedOut, !link.isBusy {
                    Button("Use another Google client") {
                        NoopHaptics.play(.tick)
                        link.setOwnClientId(nil)
                    }
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                    .foregroundStyle(NoopQuietInk())
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: NoopControlSize.small.height)
                }
            }
        } else {
            NoopGoogleSetupGuide { id in link.setOwnClientId(id) }
        }
    }

    private var linkCard: some View {
        NoopHTMLCard(radius: NoopRadius.card, padding: NoopSpace.cardPadding) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Fitbit through Google Health").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    Text(statusLine)
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(link.state == .needsSignIn ? Color(hex: 0xFFB340) : NoopHTMLColor.faint)
                }
                Text(link.needsMoreAccess
                     ? "Sign in again to bring your Fitbit\u{2019}s nights, heart rate, steps and battery from Google too. Until then they come through Apple Health."
                     : "Brings your Fitbit\u{2019}s nights, heart rate, HRV, skin temperature, SpO\u{2082}, breathing, steps, workouts and battery from Google, so Aura needs no strap. Sign in to the Google Health app first.")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    NoopHaptics.play(.tick)
                    Task {
                        switch link.state {
                        case .connected where link.needsMoreAccess: await link.connect(repo: repo)
                        case .connected: link.disconnect()
                        case .signedOut, .needsSignIn: await link.connect(repo: repo)
                        }
                    }
                } label: {
                    let connected = link.state == .connected && !link.needsMoreAccess
                    Text(link.isBusy ? "Working…" : connected ? "Sign out of Google"
                         : link.state == .signedOut ? "Connect Google Health" : "Sign in again")
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(connected ? NoopHTMLColor.inkSoft : Color(hex: 0x8FE3B4))
                        .frame(maxWidth: .infinity).frame(minHeight: NoopControlSize.medium.height)
                        .background(connected ? Color.white.opacity(0.07) : green.opacity(0.13),
                                    in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous)
                            .stroke(connected ? Color.white.opacity(0.08) : green.opacity(0.36), lineWidth: 0.5))
                }
                .buttonStyle(NoopHTMLPressStyle())
                .disabled(link.isBusy)
                if link.state == .connected, link.needsMoreAccess, !link.isBusy {
                    Button("Sign out of Google") { NoopHaptics.play(.tick); link.disconnect() }
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(NoopQuietInk())
                        .frame(maxWidth: .infinity)
                }
                if let error = link.lastError {
                    Text(error)
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(Color(hex: 0xFF9F8A))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var statusLine: String {
        switch link.state {
        case .signedOut: return String(localized: "Not connected")
        case .needsSignIn: return String(localized: "Sign in again. Google ends a test client\u{2019}s sign-in after a week.")
        case .connected:
            guard let last = link.lastSync else { return String(localized: "Connected") }
            return String(localized: "Synced \(Self.relative.localizedString(for: last, relativeTo: Date()))")
        }
    }
}

/// The steps that make a wearer's own Google client for the Google Health API (developers.google.com/health/setup),
/// and the field its client ID goes into. Google lets a client in Testing mode sign in only its listed test users,
/// for a week at a time, so the wearer lists their own account and signs in again when Aura asks.
struct NoopGoogleSetupGuide: View {
    let save: (String) -> Void
    @State private var draft = ""
    @State private var copied = false

    private static let steps: [(LocalizedStringKey, LocalizedStringKey)] = [
        ("Make a project", "On a computer, open console.cloud.google.com and sign in with the Google account your Fitbit uses. Create a new project; any name works."),
        ("Turn on the Google Health API", "APIs & Services › Library: search for Google Health API, open it and tap Enable."),
        ("Describe your app", "Google Auth Platform › Branding: name it Aura and pick your email. Audience: External, then add your own Google account under Test users."),
        ("Allow what Aura reads", "Data Access › Add or remove scopes: filter for Google Health API and tick the four read-only ones: health metrics and measurements, sleep, activity and fitness, and settings. Save."),
        ("Make an iOS client", "Clients › Create client › iOS. Paste the bundle ID below, create it, and copy the Client ID it shows."),
    ]

    private var bundleId: String { Bundle.main.bundleIdentifier ?? "" }
    private var valid: Bool { GoogleHealthLink.isValidClientId(draft.trimmingCharacters(in: .whitespacesAndNewlines)) }

    var body: some View {
        NoopHTMLCard(radius: NoopRadius.card, padding: NoopSpace.cardPadding) {
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                    Text("Set up your Google link").font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text("Aura reads your Fitbit\u{2019}s nights, heart rate, HRV and steps from Google with a link you own. It takes about ten minutes on a computer, once.")
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: NoopSpace.s) {
                        Text("\(index + 1)")
                            .font(NoopHTMLFont.sans(NoopType.caption, weight: .bold)).monospacedDigit()
                            .foregroundStyle(NoopHTMLColor.blueLight)
                            .frame(width: 26, height: 26)
                            .background(NoopHTMLColor.blueLight.opacity(0.14), in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(step.0).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.ink)
                            Text(step.1).font(NoopHTMLFont.sans(NoopType.caption))
                                .foregroundStyle(NoopHTMLColor.copy)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                Button {
                    UIPasteboard.general.string = bundleId
                    NoopHaptics.play(.tick)
                    copied = true
                } label: {
                    HStack(spacing: NoopSpace.xs) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Bundle ID").font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                                .foregroundStyle(NoopQuietInk())
                            Text(bundleId).font(.system(size: 12.5, design: .monospaced))
                                .foregroundStyle(NoopHTMLColor.inkSoft)
                                .lineLimit(1).truncationMode(.middle)
                        }
                        Spacer(minLength: 0)
                        Text(copied ? "Copied" : "Copy").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.blueLight)
                            .contentTransition(.opacity)
                    }
                    .padding(.horizontal, NoopSpace.s)
                    .frame(minHeight: NoopControlSize.medium.height)
                    .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                }
                .buttonStyle(NoopHTMLPressStyle())
                .accessibilityLabel("Copy bundle ID \(bundleId)")
                VStack(alignment: .leading, spacing: NoopSpace.xs) {
                    Text("6. Paste your Client ID").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                    TextField("123456789-abc.apps.googleusercontent.com", text: $draft)
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .padding(.horizontal, NoopSpace.s)
                        .frame(minHeight: NoopControlSize.medium.height)
                        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous)
                            .stroke(Color.white.opacity(0.1), lineWidth: 0.5))
                    if !draft.isEmpty, !valid {
                        Text("A client ID ends in .apps.googleusercontent.com.")
                            .font(NoopHTMLFont.sans(NoopType.caption))
                            .foregroundStyle(NoopHTMLColor.amber)
                    }
                }
                NoopActionButton(title: "Save", variant: .primary, size: .medium, enabled: valid) {
                    NoopHaptics.play(.tick)
                    save(draft.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                Text("Google keeps a test link signed in for a week. When it ends, Aura asks you to sign in again.")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .noopAnimation(NoopMotion.reveal, value: copied)
    }
}
