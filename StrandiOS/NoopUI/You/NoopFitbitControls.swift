#if os(iOS)
import SwiftUI
import StrandDesign

/// Fitbit controls: the Fitbit with its battery, how it reaches Aura, its part in the alarm and its buzz. With no Fitbit
/// known it says what connecting gives, then shows only the sign-in.
struct NoopFitbitControlsPage: View {
    let navigation: NoopNavigation
    @Environment(AppModel.self) private var model
    private let google = GoogleHealthLink.shared
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop

    var body: some View {
        // Read so the page turns into the Fitbit's own once a sign-in finds one (`GoogleHealthLink.carriesFitbit`).
        let state = google.state
        let known = NoopStraps.hasFitbit || FitbitAirLink.available
        NoopScreen(topInset: 56, columns: true) {
            NoopSpreadStack(spacing: NoopSpace.cardGap) {
                NoopBackHeader(label: navigation.previousScreenTitle ?? "You", title: "Fitbit controls") { navigation.back(or: .youPage) }
                    .padding(.bottom, -NoopSpace.xs)
                if known {
                    NoopFitbitHero()
                    if state == .needsSignIn { NoopFitbitSignIn(repo: model.repo) }
                } else {
                    Text("Sign in with the Google account your Fitbit uses. Aura then brings in its nights, heart rate, HRV and steps, and keeps them on this iPhone.")
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, NoopSpace.xs)
                }
            } content: {
                if known {
                    NoopFitbitFacts(openAlarm: { navigation.push(.alarm) }, openLink: { navigation.push(.fitbitLink) })
                }
                // Signed out, or signed in for less than Aura reads now: the way in stands on the page itself.
                if !known || state == .signedOut || (state == .connected && google.needsMoreAccess) {
                    NoopGoogleHealthCard(repo: model.repo).noopThemeCards(theme, .body, neon: .vitals)
                }
                if known {
                    NoopFitbitDetailsRow(repo: model.repo)
                } else {
                    // Live heart rate needs no Google account.
                    NoopActionButton(title: "Find my Fitbit over Bluetooth", variant: .secondary, size: .medium) {
                        navigation.push(.fitbitLink)
                    }
                }
            }
        }
    }
}

/// Fitbit controls › Bluetooth: is it connected, and what comes from it.
struct NoopFitbitLinkPage: View {
    let navigation: NoopNavigation

    var body: some View {
        NoopScreen(topInset: 56, columns: true) {
            NoopSpreadStack(spacing: 14) {
                NoopBackHeader(label: navigation.previousScreenTitle ?? "Fitbit controls") { navigation.back(or: .fitbit) }
                    .padding(.bottom, -NoopSpace.xs)
                NoopFitbitLinkFacts()
            }
        }
    }
}

/// The Fitbit in its battery ring. A tap asks the Fitbit itself for its battery when Aura can reach it.
private struct NoopFitbitHero: View {
    private let google = GoogleHealthLink.shared
    private let fitbit = FitbitLiveLink.shared
    private let air = FitbitAirLink.shared
    @AppStorage(Repository.fitbitModelKey) private var model = ""

    var body: some View {
        // Both write the battery to settings just before they change, so reading them keeps it current.
        let _ = google.lastSync
        let _ = air.status
        let state = NoopYouFitbitState.resolve(link: fitbit.link, streaming: fitbit.streaming, google: google.state)
        let battery = FitbitAirLink.battery
        let name = model.isEmpty ? "Fitbit" : model
        let asks = FitbitAirLink.available && fitbit.bluetoothSwitch
        Button {
            NoopHaptics.play(.tick)
            air.readBattery()
        } label: {
            NoopDeviceHero(name: name, status: fitbit.streaming ? String(localized: "Sending live heart rate now") : state.title,
                           statusColor: state.color, dot: state.dot, percent: battery?.level, charging: battery?.charging == true, live: true) {
                if let picture = NoopStrapPicture.Model.fitbit(named: name) {
                    NoopStrapPicture(model: picture, width: 92, weave: .worn)
                } else {
                    NoopSettingsTile(symbol: NoopSettingsGlyph.fitbit.rawValue, tint: NoopSettingsColor.tileBlue, size: 56)
                }
            } line: {
                TimelineView(.everyMinute) { context in Text(verbatim: line(battery, now: context.date)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .allowsHitTesting(asks && !air.isBusy)
        .accessibilityHint(asks ? Text("Checks the battery on your Fitbit") : Text(verbatim: ""))
    }

    private func line(_ battery: FitbitAirLink.Battery?, now: Date) -> String {
        if air.status == .working(.battery) { return String(localized: "Checking\u{2026}") }
        guard let battery else { return String(localized: "Battery not known") }
        return battery.at.map { String(localized: "Read \(NoopYouAgo.text($0, now: now))") } ?? String(localized: "at last sync")
    }
}

/// Google's sign-in ran out: what is wrong, and the one button that ends it.
private struct NoopFitbitSignIn: View {
    let repo: Repository
    private let link = GoogleHealthLink.shared

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopYouWarning(title: String(localized: "Google needs you to sign in again"), detail: link.lastError)
            NoopActionButton(title: link.isBusy ? "Working…" : "Sign in with Google", enabled: !link.isBusy) {
                NoopHaptics.play(.tick)
                Task { await link.connect(repo: repo) }
            }
            .environment(\.noopAccent, NoopAccent(fill: NoopYouGold.ink, ink: NoopYouGold.onGold))
        }
    }
}

/// How the Fitbit reaches Aura, its part in the alarm, its firmware, and its buzz.
private struct NoopFitbitFacts: View {
    let openAlarm: () -> Void
    let openLink: () -> Void
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    private let google = GoogleHealthLink.shared
    private let fitbit = FitbitLiveLink.shared
    private let air = FitbitAirLink.shared

    var body: some View {
        // A Google sync writes the tracker's last sync just before `lastSync`.
        let _ = google.lastSync
        VStack(spacing: 0) {
            fact("Bluetooth", linkValue, dot: fitbit.link == .connected, action: openLink)
            line
            TimelineView(.everyMinute) { context in
                fact("Synced to Google", google.trackerLastSync.map { NoopYouAgo.text($0, now: context.date) } ?? String(localized: "Not yet"))
            }
            line
            fact("Buzzes for the alarm", FitbitAlarm.plannedWake.map { AppClock.hourMinute($0) } ?? String(localized: "Not buzzing"), action: openAlarm)
            if let firmware = FitbitLiveLink.firmware {
                line
                fact("Firmware", firmware)
            }
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .modifier(NoopStackSurface(radius: NoopRadius.panel))
        .noopThemeCards(theme, .body, neon: .vitals)
        if FitbitAirLink.available, fitbit.bluetoothSwitch {
            Button {
                NoopHaptics.play(.tick)
                air.buzz()
            } label: {
                NoopStrapQuietLabel(title: air.status == .working(.buzz) ? "Buzzing…" : "Buzz my Fitbit", ink: NoopHTMLColor.ink) {
                    Image(systemName: air.status == .working(.buzz) ? "wave.3.right" : "bell")
                }
            }
            .buttonStyle(NoopHTMLPressStyle())
            .disabled(air.isBusy)
        }
        if let note {
            Text(verbatim: note.text)
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(note.failed ? NoopYouColor.low : NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, NoopSpace.xs)
        }
    }

    /// The Bluetooth link in a word or two; its page says the rest.
    private var linkValue: String {
        switch fitbit.link {
        case .connected: String(localized: "Connected")
        case .looking: String(localized: "Looking…")
        case .off, .denied, .radioOff: String(localized: "Off")
        case .new, .missed: String(localized: "Not found yet")
        case .away: String(localized: "Not connected")
        }
    }

    private var note: (text: String, failed: Bool)? {
        switch air.status {
        case .done(.buzz): (String(localized: "Sent. You should feel one pulse."), false)
        case .failed(let why): (why, true)
        default: nil
        }
    }

    private var line: some View { Rectangle().fill(NoopHTMLColor.border).frame(height: 0.5) }

    @ViewBuilder private func fact(_ title: String, _ value: String, dot: Bool = false, action: (() -> Void)? = nil) -> some View {
        let row = HStack(spacing: NoopSpace.xs) {
            Text(title.noopLocalized).foregroundStyle(NoopHTMLColor.ink).multilineTextAlignment(.leading)
            Spacer(minLength: NoopSpace.xs)
            if dot { Circle().fill(NoopYouColor.dot).frame(width: 7, height: 7).accessibilityHidden(true) }
            Text(verbatim: value).monospacedDigit().foregroundStyle(NoopHTMLColor.copy).multilineTextAlignment(.trailing)
            if action != nil { NoopChevron() }
        }
        .font(NoopHTMLFont.sans(NoopType.footnote))
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: 54)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        if let action {
            Button(action: action) { row }.buttonStyle(NoopHTMLPressStyle())
        } else {
            row
        }
    }
}

/// Details: the two ways the Fitbit reaches Aura, each with its switch, and the Google account.
private struct NoopFitbitDetailsRow: View {
    let repo: Repository
    @State private var open = false

    var body: some View {
        NoopStrapLinkRow(title: "Details") { open = true }
            .sheet(isPresented: $open) {
                ScrollView {
                    VStack(alignment: .leading, spacing: NoopSpace.s) {
                        NoopSectionLabel("Connections")
                        NoopFitbitConnections()
                        NoopSectionLabel("Google account").padding(.top, NoopSpace.xs)
                        NoopGoogleHealthCard(repo: repo)
                        Text("Signing out of Google stops new Fitbit days. The days Aura has stay on this iPhone.")
                            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, NoopSpace.xs)
                    }
                    .padding(.horizontal, NoopSpace.l).padding(.top, NoopSpace.xs).padding(.bottom, NoopSpace.xl)
                }
                .noopSheetHeader { NoopSheetHeader(title: "Details") { open = false } }
                .noopSheet()
            }
    }
}

extension FitbitLiveLink.Link {
    /// Keys of the app's own texts, shown through `noopLocalized`. `strap`: a strap is connected and has the heart rate.
    func title(strap: Bool) -> String {
        switch self {
        case .off: "Bluetooth is off for your Fitbit"
        case .new: "Find your Fitbit"
        case .looking: "Looking for your Fitbit"
        case .missed: "No Fitbit found"
        case .denied: "Bluetooth is off for Aura"
        case .radioOff: "Bluetooth is off on this iPhone"
        case .away: strap ? "Your strap has the heart rate" : "Your Fitbit is out of reach"
        case .connected: "Connected"
        }
    }

    func detail(strap: Bool) -> String {
        switch self {
        case .off: "Nights, HRV and steps still arrive through Google."
        case .new: "Aura looks for it nearby. It stays paired with the Google Health app."
        case .looking: "Keep it on your wrist and near this iPhone. This takes up to 30 seconds."
        case .missed: "Wear it, keep it near this iPhone and look again. Aura was tried with the Fitbit Air; another model may not share its heart rate."
        case .denied: "Turn it on for Aura in the iPhone's Settings."
        case .radioOff: "Turn it on in Control Center. Aura connects by itself."
        case .away: strap ? "Aura still reaches your Fitbit for a buzz or its battery when the strap is off your wrist."
            : "Aura connects by itself when it is near."
        case .connected: strap ? "Found. Your strap keeps the heart rate while it is connected." : "Aura reads your heart rate from it now."
        }
    }

    var tint: Color {
        switch self {
        case .connected: NoopHTMLColor.green
        case .looking, .new: NoopHTMLColor.blueLight
        case .missed, .denied, .radioOff: NoopHTMLColor.warm
        case .off, .away: NoopHTMLColor.copy
        }
    }

    var symbol: String {
        switch self {
        case .connected: "checkmark"
        case .looking, .new: "dot.radiowaves.left.and.right"
        case .away: "applewatch.slash"
        case .off, .denied, .radioOff, .missed: "exclamationmark"
        }
    }
}

/// What the Bluetooth link gives. Its switch is in the Fitbit's Details.
private struct NoopFitbitLinkFacts: View {
    private let fitbit = FitbitLiveLink.shared
    @Environment(LiveState.self) private var live
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    var body: some View {
        let link = fitbit.link
        let strap = live.connected
        NoopHTMLCard(radius: NoopRadius.card, padding: NoopSpace.cardPadding) {
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                HStack(alignment: .top, spacing: NoopSpace.s) {
                    NoopIconDisc(symbol: link.symbol, color: link.tint, size: 36)
                    VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                        Text(link.title(strap: strap).noopLocalized)
                            .font(NoopHTMLFont.sans(NoopType.body, weight: .semibold))
                        Text(link.detail(strap: strap).noopLocalized)
                            .font(NoopHTMLFont.sans(NoopType.caption))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                switch link {
                case .off:
                    NoopActionButton(title: "Turn on and look", size: .medium) { look() }
                case .new:
                    NoopActionButton(title: "Find my Fitbit", size: .medium) { look() }
                case .missed, .away:
                    NoopActionButton(title: "Look again", variant: .secondary, size: .medium) { look() }
                case .denied:
                    NoopActionButton(title: "Open Settings", variant: .secondary, size: .medium) {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                case .looking, .radioOff, .connected: EmptyView()
                }
            }
        }
        .animation(NoopMotion.reveal, value: link)
        // The alarm may buzz on the Fitbit from now on: plan it again.
        .onChange(of: fitbit.connected) { _, on in if on { model.applySmartAlarm() } }
        NoopSectionLabel("What Bluetooth gives you")
        NoopHTMLCard(radius: NoopSettingsRow.cardRadius, padding: 0) {
            VStack(spacing: 0) {
                row("Live heart rate", "About once a second, while Aura is open or a workout runs.",
                    symbol: NoopSettingsGlyph.heart.rawValue, tint: NoopSettingsColor.tileBlue,
                    value: fitbit.streaming ? live.heartRate.map { String(localized: "\($0) bpm") } : nil)
                line
                row("Buzz", "One pulse for your alarm, workouts, timers, breathing and medicines.",
                    symbol: NoopSettingsGlyph.buzz.rawValue, tint: NoopSettingsColor.tileBlue)
                line
                row("Battery and firmware", "Read from the Fitbit when you ask.",
                    symbol: NoopSettingsGlyph.battery.rawValue, tint: NoopSettingsColor.tileBlue, value: FitbitLiveLink.firmware)
                line
                row("Nights, HRV and steps", "These come from Google, not over Bluetooth.",
                    symbol: NoopSettingsGlyph.cloud.rawValue, tint: NoopSettingsColor.tileGreen)
            }
            .padding(.horizontal, NoopSpace.cardPadding)
        }
    }

    private func look() {
        NoopHaptics.play(.tick)
        fitbit.find()
    }

    private var line: some View {
        Divider().overlay(NoopHTMLColor.border).padding(.leading, NoopSettingsRow.separatorInset)
    }

    private func row(_ title: String, _ detail: String, symbol: String, tint: Color, value: String? = nil) -> some View {
        HStack(spacing: NoopSettingsRow.spacing) {
            NoopSettingsTile(symbol: symbol, tint: tint)
            VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                NoopRowTitle(text: title)
                NoopRowDetail(text: detail)
            }
            Spacer(minLength: NoopSpace.xs)
            if let value {
                Text(verbatim: value)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .monospacedDigit()
                    .foregroundStyle(NoopQuietInk())
            }
        }
        .padding(.vertical, NoopSettingsRow.verticalPadding)
        .frame(minHeight: NoopSettingsRow.minHeight)
        .accessibilityElement(children: .combine)
    }
}

/// How Aura reaches the Fitbit: Bluetooth and Google Health, each a Settings row with its own
/// switch. The strap note shows only to someone with a strap who still has Bluetooth on.
struct NoopFitbitConnections: View {
    private let live = FitbitLiveLink.shared
    private let google = GoogleHealthLink.shared
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopHTMLCard(radius: NoopSettingsRow.cardRadius, padding: 0) {
                VStack(spacing: 0) {
                    row("Bluetooth", detail: "Live heart rate and alarm buzz",
                        symbol: NoopSettingsGlyph.broadcast.rawValue, tint: NoopSettingsColor.tileBlue,
                        isOn: live.bluetoothSwitch) {
                        live.setBluetooth(!live.bluetoothSwitch)
                        // The phone alarm rings later, or not at all, while the Fitbit buzzes: plan it again.
                        model.applySmartAlarm()
                    }
                    Divider().overlay(NoopHTMLColor.border).padding(.leading, NoopSettingsRow.separatorInset)
                    row("Google Health", detail: "Nights, HRV and steps",
                        symbol: NoopSettingsGlyph.cloud.rawValue, tint: NoopSettingsColor.tileGreen,
                        isOn: google.enabledSwitch) { google.setEnabled(!google.enabledSwitch) }
                }
                .padding(.horizontal, NoopSpace.cardPadding)
            }
            if FitbitLiveLink.strapHasConnected && live.bluetoothSwitch {
                Text("Your strap already measures heart rate. Bluetooth off keeps your phone cooler.")
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, NoopSpace.xs)
            }
        }
    }

    private func row(_ title: String, detail: String, symbol: String, tint: Color, isOn: Bool,
                     flip: @escaping () -> Void) -> some View {
        HStack(spacing: NoopSettingsRow.spacing) {
            NoopSettingsTile(symbol: symbol, tint: tint)
            VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                NoopRowTitle(text: title)
                NoopRowDetail(text: detail)
            }
            Spacer(minLength: NoopSpace.xs)
            NoopA5TintToggle(isOn: isOn, tint: NoopSettingsColor.on, label: title) {
                NoopHaptics.play(.tick)
                flip()
            }
        }
        .padding(.vertical, NoopSettingsRow.verticalPadding)
        .frame(minHeight: NoopSettingsRow.minHeight)
    }
}
#endif
