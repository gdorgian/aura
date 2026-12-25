#if os(iOS)
import StrandAnalytics
import SwiftUI

/// Strap controls: the strap with its battery, what it needs from you, its battery week, and sync, find and disconnect.
/// Opened from the strap's row on You, from Settings › Strap, and by every link that names the strap.
struct NoopStrapControlsPage: View {
    let navigation: NoopNavigation
    @Environment(AppModel.self) private var model
    @Environment(LiveState.self) private var live
    @Environment(NoopLiveGlance.self) private var glance
    @AppStorage(NoopTheme.key) private var theme = NoopHeroFamily.noop
    /// The last take-off and the last charge, from the store.
    @State private var wear: WearStreak.Reading?
    @State private var lastCharged: String?

    private let demo = NoopStrapDemo.current

    var body: some View {
        let strap = NoopYouStrap.current(model)
        let connected = demo.map { $0 != .off } ?? live.connected
        NoopScreen(topInset: 56, columns: true) {
            // Open, the iPhone Duo keeps the strap and its buttons before the fold and its facts after it.
            NoopSpreadStack(spacing: NoopSpace.cardGap) {
                NoopBackHeader(label: navigation.previousScreenTitle ?? "You", title: "Strap controls") { navigation.back(or: .youPage) }
                    .padding(.bottom, -NoopSpace.xs)
                if let strap {
                    NoopYouStrapReader { state, left, _, _ in
                        VStack(spacing: NoopSpace.cardGap) {
                            hero(strap, state: state, left: left)
                            if state.link == .radioOff || state.link == .radioDenied {
                                NoopYouWarning(title: state.title, detail: state.link == .radioOff ? String(localized: "Turn it on in Control Center.")
                                               : String(localized: "Aura needs it to reach your strap."))
                            } else if let problem = state.problem {
                                NoopYouWarning(title: problem.title, detail: problem.detail)
                            }
                            if demo == nil, live.broadcastFlag.asks { NoopBroadcastQuestion() }
                        }
                        .noopAnimation(NoopMotion.swap, value: state)
                    }
                    NoopSplitSwitch { NoopStrapButtons(connected: connected).noopThemeCards(theme, .body, neon: .vitals) } single: { EmptyView() }
                } else {
                    Text("No strap paired").font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                        .padding(.horizontal, NoopSpace.xxs)
                    NoopActionButton(title: "Pair a strap", systemImage: "plus") { navigation.push(.pair) }
                }
            } content: {
                NoopStrapBatteryWeekCard(demo: demo).noopThemeCards(theme, .body, neon: .vitals)
                NoopYouRow {
                    // How long since it was last taken off, stepping each minute.
                    TimelineView(.everyMinute) { context in
                        NoopStrapTile(title: "On wrist", value: !connected ? "\u{2014}" : demo != nil ? NoopStrapDemo.onWrist : onWrist(at: context.date))
                    }
                    NoopStrapLastSyncTile(demo: demo)
                }
                .noopThemeCards(theme, .body, neon: .vitals)
                // In one column the buttons stand under the tiles.
                if strap != nil { NoopSplitSwitch { EmptyView() } single: { NoopStrapButtons(connected: connected).noopThemeCards(theme, .body, neon: .vitals) } }
                VStack(spacing: 0) {
                    NoopStrapDetailsRow(demo: demo, connected: connected, lastCharged: lastCharged)
                    NoopStrapLinkRow(title: "Strap settings") {
                        // From Settings › Strap this page is one step in: go back to it, not round again.
                        if navigation.path.dropLast().last == .settingsStrap { navigation.back() } else { navigation.push(.settingsStrap) }
                    }
                }
                if connected {
                    NoopActionButton(title: "Disconnect", variant: .plain, size: .medium) {
                        if demo == nil { model.ble.disconnect() }
                    }
                }
            }
            // New wrist events and charge readings arrive with each sync.
            .noopFrontTask(id: "\(live.worn)-\(live.lastSyncedAt ?? 0)") {
                wear = await model.repo.wearStreak()
                lastCharged = NoopStrapFact.lastCharged(await model.repo.lastCharge())
                if demo == nil { await NoopStrapBatteryStore.shared.reload(model.repo, ratedHours: live.batteryRatedHours) }
            }
        }
    }

    private func hero(_ strap: NoopYouStrap, state: NoopYouStrapState, left: NoopYouLastBattery?) -> some View {
        NoopDeviceHero(name: strap.name, status: state.title, statusColor: state.color,
                       dot: state.linked && !state.low && state.link != .heartRateOnly ? NoopYouColor.dot : state.linked ? nil : NoopYouColor.quiet,
                       percent: state.linked ? demo.map(\.battery) ?? glance.batteryPercent : left?.percent,
                       charging: state.link == .charging || state.link == .full, live: state.linked) {
            NoopStrapPicture(model: strap.picture, width: 92, weave: .worn)
        } line: {
            NoopStrapBatteryLine(demo: demo, state: state, percent: state.linked ? demo.map(\.battery) ?? glance.batteryPercent : left?.percent)
        }
    }

    /// "1d 5h" on the wrist since the last take-off; "No" off it; "Yes" until the events are read or when
    /// they lag the live state (a take-off the next sync has not brought in yet).
    private func onWrist(at date: Date) -> String {
        guard live.worn else { return "No" }
        let now = Int(date.timeIntervalSince1970)
        switch wear {
        case .wornSince(let ts)?: return WearStreak.label(seconds: now - ts)
        case .noTakeOffSince(let ts)?: return "\(max(1, (now - ts) / 86_400))d+"
        case .offNow?, nil: return "Yes"
        }
    }
}

/// A device's picture inside its battery ring, with its name, state and percent beside it: Strap controls and Fitbit controls.
struct NoopDeviceHero<Picture: View, Line: View>: View {
    let name: String
    let status: String
    let statusColor: Color
    let dot: Color?
    let percent: Int?
    let charging: Bool
    /// False for a reading the device left before it went away: the ring turns grey.
    let live: Bool
    @ViewBuilder let picture: Picture
    @ViewBuilder let line: Line

    private static var side: CGFloat { 150 }

    var body: some View {
        NoopYouRow(spacing: NoopSpace.l) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.08), lineWidth: 9).padding(4.5)
                NoopDialTicks().stroke(Color.white.opacity(0.2), lineWidth: 1).padding(16)
                if let percent, percent > 0 {
                    Circle().trim(from: 0, to: CGFloat(min(100, percent)) / 100)
                        .stroke(LinearGradient(colors: colors(percent), startPoint: .trailing, endPoint: .leading),
                                style: StrokeStyle(lineWidth: 9, lineCap: .round))
                        .rotationEffect(.degrees(-90)).padding(4.5)
                }
                picture
            }
            .frame(width: Self.side, height: Self.side)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: NoopSpace.xxs) {
                Text(verbatim: name.noopLocalized).font(NoopHTMLFont.outfit(NoopType.title3, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    .accessibilityAddTraits(.isHeader)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if let dot { Circle().fill(dot).frame(width: 7, height: 7).accessibilityHidden(true) }
                    Text(verbatim: status).foregroundStyle(statusColor).contentTransition(.opacity)
                }
                .font(NoopHTMLFont.sans(NoopType.footnote))
                HStack(spacing: 6) {
                    Text(verbatim: percent.map { (Double($0) / 100).formatted(.percent.precision(.fractionLength(0)).locale(AppClock.activeLocale)) } ?? "—")
                        .font(NoopHTMLFont.outfit(NoopType.title1, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
                    if charging { Image(systemName: "bolt.fill").font(.system(size: 17, weight: .semibold)).foregroundStyle(NoopYouColor.good).accessibilityLabel("Charging") }
                }
                line.font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
            .monospacedDigit().minimumScaleFactor(0.8).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, NoopSpace.xs)
        .accessibilityElement(children: .combine)
    }

    private func colors(_ percent: Int) -> [Color] {
        if !live { return [Color(hex: 0xA5ABAF), Color(hex: 0x6E767C)] }
        if !charging, percent < 20 { return [NoopYouColor.low, NoopHTMLColor.red] }
        return [Color(hex: 0x7FE3A8), Color(hex: 0x3A9DBB)]
    }
}

/// Under the percent: how long is left, when a charge ends, or that the reading is an old one.
private struct NoopStrapBatteryLine: View {
    let demo: NoopStrapDemo?
    let state: NoopYouStrapState
    let percent: Int?
    @Environment(LiveState.self) private var live
    private let store = NoopStrapBatteryStore.shared

    var body: some View {
        if let words { Text(verbatim: words) }
    }

    private var words: String? {
        guard percent != nil else { return state.linked ? String(localized: "Checking the battery") : String(localized: "Battery not known") }
        guard state.linked else { return String(localized: "at last sync") }
        if state.low { return String(localized: "Charge tonight") }
        switch state.link {
        case .full: return nil
        case .charging:
            let samples = demo?.week.recent ?? store.week?.recent ?? []
            let merged = (samples.map { (ts: $0.ts, soc: $0.soc) } + (demo == nil ? live.batterySamples : [])).sorted { $0.ts < $1.ts }
            return NoopStrapPower.fullAt(samples: merged).map { String(localized: "Full by \(AppClock.hourMinute($0))") }
        default:
            let hours = demo != nil ? demo?.week.lastsHours.map { $0 * Double(percent ?? 0) / 100 } : live.batteryEstimate?.remainingHours
            return hours.map { String(localized: "\(BatteryEstimator.localizedLabel(hours: $0)) left") }
        }
    }
}

/// Sync (or Reconnect) and Buzz to find, side by side.
private struct NoopStrapButtons: View {
    let connected: Bool
    @Environment(AppModel.self) private var model
    @State private var buzzing = false
    @State private var taps = 0

    var body: some View {
        let demo = NoopStrapDemo.current
        NoopYouStrapReader { state, _, _, reconnect in
            // A strap that will not pair gets Reconnect, as its text says, though its open link is up.
            NoopStrapSyncButton(connected: connected && !(state.problem?.asksToReconnect ?? false), looking: state.link == .looking,
                                sync: { if demo == nil { model.ble.syncNow() } }, reconnect: reconnect) { buzz(demo) }
        }
        // A second tap starts the three seconds again instead of ending them early.
        .task(id: taps) {
            guard taps > 0, (try? await Task.sleep(for: .seconds(3))) != nil else { return }
            buzzing = false
        }
    }

    private func buzz(_ demo: NoopStrapDemo?) -> some View {
        Button {
            NoopHaptics.play(.tick)
            if demo == nil { model.ble.buzzStrapOnce() }
            buzzing = true
            taps += 1
        } label: {
            NoopStrapQuietLabel(title: buzzing ? "Buzzing…" : "Buzz to find", ink: connected ? NoopHTMLColor.ink : NoopHTMLColor.faint) {
                Image(systemName: buzzing ? "wave.3.right" : "bell").contentTransition(.symbolEffect(.replace))
            }
        }
        .buttonStyle(NoopHTMLPressStyle())
        .disabled(!connected)
        .noopAnimation(NoopMotion.swap, value: buzzing)
    }
}

/// A plain row with an arrow at the foot of a device's page.
struct NoopStrapLinkRow: View {
    let title: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: NoopSpace.s) {
                Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Spacer(minLength: NoopSpace.xs)
                NoopChevron()
            }
            .padding(.horizontal, NoopSpace.cardPadding)
            .frame(minHeight: NoopControlSize.medium.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
    }
}

extension StrapProblem {
    /// Its text ends with "tap Reconnect".
    var asksToReconnect: Bool {
        switch self {
        case .refusesToPair, .pairingPaused, .handshakeOff, .handshakeUnanswered, .pairingReset, .whoop4Refused: true
        case .behind, .historyHeld: false
        }
    }
}
/// Sixty dial ticks round a circle, every fifth longer.
struct NoopDialTicks: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY), r = min(rect.width, rect.height) / 2
        for i in 0..<60 {
            let a = Double(i) / 60 * 2 * .pi - .pi / 2
            let length: CGFloat = i % 5 == 0 ? 6 : 3
            path.move(to: CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a)))
            path.addLine(to: CGPoint(x: c.x + (r - length) * cos(a), y: c.y + (r - length) * sin(a)))
        }
        return path
    }
}

#endif
