#if os(iOS)
import Combine
import Observation
import StrandAnalytics
import SwiftUI
import WhoopStore

/// The devices you wear, a row each: the strap and the Fitbit, or the way to add one. A row opens its own page.
struct NoopYouDevices: View {
    let navigation: NoopNavigation
    @Environment(AppModel.self) private var model
    private let google = GoogleHealthLink.shared

    var body: some View {
        // A sign-in that finds a Fitbit adds its row (`NoopStraps.hasFitbit` reads settings).
        let _ = google.state
        let strap = NoopYouStrap.current(model)
        let fitbit = NoopStraps.hasFitbit || FitbitAirLink.available
        if let strap { NoopYouStrapRow(navigation: navigation, strap: strap) }
        if fitbit { NoopYouFitbitRow { navigation.push(.fitbit) } }
        if strap == nil, !fitbit {
            NoopYouLinkCard(title: "Add a device", symbol: "plus") { navigation.push(.settingsDevices) }
        }
    }
}

/// The strap the page is about: the one in use, else the paired one.
struct NoopYouStrap: Equatable {
    let id: String
    let name: String
    let picture: NoopStrapPicture.Model

    @MainActor static func current(_ model: AppModel) -> NoopYouStrap? {
        if NoopStrapDemo.current != nil { return .init(id: "demo", name: NoopStrapDemo.strapName, picture: .whoop5) }
        guard let registry = model.deviceRegistry else { return nil }
        let paired = NoopStraps.paired(registry.devices)
        // The active id can still be the unpaired seed while another band is paired: name that band.
        guard let device = paired.first(where: { $0.id == registry.activeDeviceId }) ?? paired.first else { return nil }
        return .init(id: device.id, name: StrapVariant.modelName(of: device), picture: .init(device))
    }
}

/// The wearer's last tap on Reconnect, while the strap is looked for. One for the app: the strap's row, its page and the
/// button itself say the same.
@MainActor
@Observable
final class NoopStrapSearch {
    static let shared = NoopStrapSearch()
    var since: Date?
}

/// Gives its content the strap's state, the battery it left and the moment to count from, redrawn when one of them
/// changes and once a minute. Both the row on You and Strap controls read the strap through this.
struct NoopYouStrapReader<Content: View>: View {
    @ViewBuilder let content: (NoopYouStrapState, NoopYouLastBattery?, Date, _ reconnect: @escaping () -> Void) -> Content
    @Environment(AppModel.self) private var model
    @Environment(LiveState.self) private var live
    @Environment(NoopLiveGlance.self) private var glance
    @State private var radio = NoopYouRadio.on
    private let search = NoopStrapSearch.shared
    @State private var left: NoopYouLastBattery?

    var body: some View {
        let demo = NoopStrapDemo.current
        let connected = demo.map { $0 != .off } ?? live.connected
        let status = demo.map { $0 == .off ? StrapStatus.offline : $0 == .locked ? .needsYou(.historyHeld) : .ready } ?? StrapStatus(live)
        let state = NoopYouStrapState.resolve(
            status: status, connected: connected, syncing: glance.syncing || demo == .syncing,
            syncPercent: NoopSyncProgress.shown?.percent, charging: demo.map(\.charging) ?? glance.charging,
            percent: demo.map(\.battery) ?? glance.batteryPercent, radio: demo == nil ? radio : .on, looking: search.since != nil)
        TimelineView(.everyMinute) { context in
            content(state, left, context.date) {
                guard demo == nil else { return }
                NoopHaptics.play(.tick)
                search.since = Date()
                model.ble.reconnect()
            }
        }
        .onReceive(model.ble.$bluetoothAuthorization.combineLatest(model.ble.$radioStateErrorShown)) { authorization, error in
            let now = NoopYouRadio(authorization: authorization, stateError: error)
            if now != radio { radio = now }
        }
        .onChange(of: connected) { _, on in if on { search.since = nil } }
        // The strap answers within half a minute or it is not near.
        .task(id: search.since) {
            guard let since = search.since, (try? await Task.sleep(for: .seconds(max(0, 30 + since.timeIntervalSinceNow)))) != nil else { return }
            search.since = nil
        }
        .noopFrontTask(id: connected) {
            guard !connected else { return }
            let last = await model.repo.latestBattery()
            left = last.flatMap { reading in
                reading.soc.map { NoopYouLastBattery(percent: Int($0.rounded()), at: Date(timeIntervalSince1970: TimeInterval(reading.ts))) }
            }
        }
    }
}

private struct NoopYouStrapRow: View {
    let navigation: NoopNavigation
    let strap: NoopYouStrap
    @Environment(LiveState.self) private var live
    @Environment(NoopLiveGlance.self) private var glance
    @Environment(\.openURL) private var openURL

    var body: some View {
        NoopYouStrapReader { state, left, now, reconnect in
            let demo = NoopStrapDemo.current
            let percent = state.linked ? demo.map(\.battery) ?? glance.batteryPercent : left?.percent
            let synced = demo != nil ? now.addingTimeInterval(-NoopStrapDemo.lastSyncedAgo)
                : live.lastSyncedAt.map(Date.init(timeIntervalSince1970:))
            NoopYouDeviceCard(
                name: strap.name, status: state.title, statusColor: state.color,
                dot: state.linked && !state.low && state.link != .heartRateOnly ? NoopYouColor.dot : nil,
                line: line(state, left: left, synced: synced, now: now),
                battery: percent, charging: state.link == .charging || state.link == .full, live: state.linked,
                warning: state.problem.map { problem in
                    (problem.title, problem == .historyHeld ? String(localized: "Live heart rate still records.") : nil)
                },
                button: state.reconnects ? ("Reconnect", reconnect)
                    : state.link == .radioDenied ? ("Open Settings", { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } })
                    : nil,
                hint: "Opens Strap controls", open: { navigation.push(.strap) }) {
                NoopStrapPicture(model: strap.picture, width: 41, weave: .worn)
            }
            .noopAnimation(NoopMotion.swap, value: state)
        }
    }

    private func line(_ state: NoopYouStrapState, left: NoopYouLastBattery?, synced: Date?, now: Date) -> String? {
        switch state.link {
        case .radioOff: String(localized: "Turn it on in Control Center.")
        case .radioDenied: String(localized: "Aura needs it to reach your strap.")
        case .disconnected, .looking:
            left.map { String(localized: "\($0.percent)% at last sync · \(NoopYouAgo.text($0.at, now: now))") } ?? String(localized: "Battery not known")
        case .connecting: nil
        case .syncing: synced.map { String(localized: "Last sync · \(NoopYouAgo.day($0, now: now))") }
        // Held history never syncs, so a sync time here would be a claim that is not true.
        case .heartRateOnly: nil
        case .charging, .full, .ready: NoopYouAgo.synced(synced, now: now)
        }
    }
}

private struct NoopYouFitbitRow: View {
    let open: () -> Void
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
        TimelineView(.everyMinute) { context in
            NoopYouDeviceCard(
                name: name, status: state.title, statusColor: state.color, dot: state.dot,
                line: google.trackerLastSync == nil && state == .notConnected ? nil : NoopYouAgo.synced(google.trackerLastSync, now: context.date),
                battery: battery?.level, charging: battery?.charging == true, live: true,
                warning: state == .needsSignIn ? (String(localized: "Google needs you to sign in again"), nil) : nil,
                hint: "Opens your Fitbit's controls", open: open) {
                if let picture = NoopStrapPicture.Model.fitbit(named: name) {
                    NoopStrapPicture(model: picture, width: 41, weave: .worn)
                } else {
                    NoopSettingsTile(symbol: NoopSettingsGlyph.fitbit.rawValue, tint: NoopSettingsColor.tileBlue, size: 36).frame(width: 41)
                }
            }
        }
        .noopAnimation(NoopMotion.swap, value: state)
    }
}

/// One device's row: its picture, name, state and battery; under them what needs the wearer and a button that helps.
private struct NoopYouDeviceCard<Picture: View>: View {
    let name: String
    let status: String
    let statusColor: Color
    let dot: Color?
    let line: String?
    let battery: Int?
    let charging: Bool
    /// False for a reading the strap left before it went away.
    let live: Bool
    let warning: (title: String, detail: String?)?
    var button: (title: String, action: () -> Void)?
    let hint: LocalizedStringKey
    let open: () -> Void
    @ViewBuilder let picture: Picture

    var body: some View {
        VStack(spacing: 0) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: NoopSpace.s) {
                    HStack(spacing: NoopSpace.s) {
                        picture
                        VStack(alignment: .leading, spacing: 2) {
                            // The state goes under the name where both do not fit on one line.
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: NoopSpace.xs) { title; state }
                                VStack(alignment: .leading, spacing: 0) { title; state }
                            }
                            if let line {
                                Text(verbatim: line)
                                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).monospacedDigit()
                                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if live { NoopYouBattery(percent: battery, charging: charging) }
                        NoopChevron()
                    }
                    if let warning { NoopYouWarning(title: warning.title, detail: warning.detail) }
                }
                .padding(.horizontal, NoopSpace.s).padding(.vertical, NoopSpace.s)
                .frame(minHeight: 69)
                .contentShape(Rectangle())
            }
            .buttonStyle(NoopHTMLPressStyle())
            .accessibilityElement(children: .combine)
            .accessibilityHint(hint)
            if let button {
                NoopActionButton(title: button.title, variant: .secondary, size: .medium) { button.action() }
                    .padding(.horizontal, NoopSpace.s).padding(.bottom, NoopSpace.s)
                    .transition(.opacity)
            }
        }
        .modifier(NoopStackSurface(radius: NoopRadius.panel, inset: NoopSpace.s))
    }

    private var title: some View {
        Text(verbatim: name.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
            .lineLimit(1).minimumScaleFactor(0.8)
    }

    private var state: some View {
        HStack(spacing: 5) {
            if let dot { Circle().fill(dot).frame(width: 6, height: 6).accessibilityHidden(true) }
            Text(verbatim: status).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(statusColor).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.8).contentTransition(.opacity)
        }
    }
}

/// The battery as a small filled cell and its percent; a dash while it is not known.
struct NoopYouBattery: View {
    let percent: Int?
    let charging: Bool

    var body: some View {
        let low = !charging && percent.map { $0 < 20 } == true
        let ink = low ? NoopYouColor.low : NoopHTMLColor.ink
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                .strokeBorder((low ? NoopYouColor.low : Color.white).opacity(0.55), lineWidth: 1)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(low ? NoopYouColor.low : NoopYouColor.dot)
                        .frame(width: 18 * CGFloat(min(100, max(0, percent ?? 0))) / 100)
                        .padding(2)
                }
                .overlay { if charging { Image(systemName: "bolt.fill").font(.system(size: 8, weight: .bold)).foregroundStyle(.white) } }
                .frame(width: 22, height: 11)
                .overlay(alignment: .trailing) {
                    Capsule().fill((low ? NoopYouColor.low : Color.white).opacity(0.55)).frame(width: 1.5, height: 4).offset(x: 2.5)
                }
            Text(verbatim: percent.map { (Double($0) / 100).formatted(.percent.precision(.fractionLength(0)).locale(AppClock.activeLocale)) } ?? "—")
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(ink).monospacedDigit()
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(percent.map { String(localized: "Battery \($0) percent") } ?? String(localized: "Battery not known"))
        .accessibilityValue(charging ? Text("Charging") : Text(verbatim: ""))
    }
}

/// What only the wearer can fix, in amber: its title here, its whole text on the device's own page.
struct NoopYouWarning: View {
    let title: String
    var detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: NoopSpace.xs) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopYouColor.warm)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopYouColor.warm)
                if let detail {
                    Text(verbatim: detail).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).lineSpacing(2)
                }
            }
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
        .padding(NoopSpace.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NoopYouColor.warm.opacity(0.1), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
#endif
