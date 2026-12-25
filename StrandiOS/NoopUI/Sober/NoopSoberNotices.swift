#if os(iOS)
import SwiftUI
import StrandAnalytics
import UserNotifications

// MARK: - Sober: its notices (23 Dec 2026)
//
// "What will Aura tell me, and who else can read it?" One switch a notice, the times the wearer may set, and "Show
// details" with a plain word on who then sees the habit. The same sheet opens from the Sober page, from Settings, and once
// after the first start. iOS is asked only from here: by its button, or when a switch goes on.

extension NoopSoberText {
    /// "21:30" from a minute of the day, in the phone's own way of writing time.
    static func time(_ minute: Int) -> String {
        (Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date()) ?? Date()).formatted(.dateTime.hour().minute())
    }
}

struct NoopSoberNoticesSheet: View {
    /// Right after a start: its button allows the notices that are on.
    var atStart = false
    let close: () -> Void
    @Environment(Repository.self) private var repo
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var choices = NoopSoberDemo.notices?.choices ?? .current
    /// Nil until iOS has answered.
    @State private var status = NoopSoberDemo.notices?.status
    /// A picture's choices are never saved, and it never asks iOS.
    private let held = NoopSoberDemo.notices != nil
    private var locked: Bool { !held && SoberLock.shared.isOn }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                if !choices.details {
                    note(String(localized: "On the lock screen they do not name your habit, your days or a slip."))
                }
                if status == .denied || (status == .notDetermined && !atStart) { permission }
                NoopDiscCard {
                    row(.hard, "Before your hard hours", "20 minutes before they begin, once Aura learned them or you set them.")
                    line
                    row(.chip, "A chip is waiting", "When a counter reaches one. A chip reached at night waits for the morning.")
                    line
                    row(.after, "The day after a slip", "One note, at ten in the morning.")
                    line
                    row(.planned, "Before a planned time", "When you cut down and set a time for the day: an hour before it.")
                }
                NoopDiscCard {
                    row(.morning, "Morning", "One tap for the day. A short note comes with it in the first week.")
                    if choices.on.contains(.morning) {
                        times("After waking", at: choices.morningAt, usual: 8 * 60) { choices.morningAt = $0; save(SoberNoticeChoices.morningKey, $0) }
                    }
                    line
                    row(.evening, "Evening", "How the day was, an hour before bed.")
                    if choices.on.contains(.evening) {
                        times("Before bed", at: choices.eveningAt, usual: 21 * 60) { choices.eveningAt = $0; save(SoberNoticeChoices.eveningKey, $0) }
                    }
                    line
                    row(.weekly, "Your week", "Sunday at six in the evening.")
                }
                NoopDiscCard {
                    NoopToggleRow(title: "Show details",
                                  subtitle: locked ? "Sober is locked, so they name nothing."
                                      : "They then use words about your habit. Anyone who sees your lock screen, CarPlay or a paired watch can read them.",
                                  isOn: Binding(get: { choices.details }, set: { on in
                                      choices.details = on
                                      if !held { Task { await SoberReminders.showDetails(on, repo: repo) } }
                                  }), enabled: !locked)
                        .padding(.vertical, NoopSpace.s)
                }
                note(String(localized: "At most two a day, at least three hours apart, and none at night. If you do not open Aura for three days, they go quiet."))
                if atStart { answers }
            }
            .padding(.horizontal, NoopSpace.l).padding(.bottom, NoopSpace.xl)
        }
        .noopAnimation(NoopMotion.reveal, value: choices)
        .noopPageSheetHeader("Notifications")
        .noopSheet()
        // Again on the way back from iOS Settings.
        .task(id: scenePhase == .active) { if scenePhase == .active { await readStatus() } }
    }

    // MARK: Permission

    private var permission: some View {
        NoopDiscCard {
            VStack(alignment: .leading, spacing: NoopSpace.s) {
                Text(status == .denied ? "Turned off in iOS Settings" : "iOS has not asked you yet")
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                    .accessibilityAddTraits(.isHeader)
                note(String(localized: "Aura may not send notifications on this iPhone, so none of these arrive."))
                if status == .denied {
                    NoopActionButton(title: "Open iOS Settings", variant: .secondary) { Self.openSettings(openURL) }
                } else {
                    NoopActionButton(title: "Allow notifications", variant: .secondary) { Task { await ask() } }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, NoopSpace.cardPadding)
        }
    }

    static func openSettings(_ openURL: OpenURLAction) {
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
    }

    /// The foot of the sheet after a start.
    @ViewBuilder private var answers: some View {
        if status == .notDetermined, !choices.on.isEmpty {
            NoopActionButton(title: "Allow notifications") {
                Task {
                    await ask()
                    close()
                }
            }
            NoopActionButton(title: "Not now", variant: .plain) { close() }
        } else {
            NoopActionButton(title: "Done") { close() }
        }
    }

    private func ask() async {
        guard !held else { return }
        _ = await AuraNotices.askPermission()
        await readStatus()
        await SoberReminders.plan(repo: repo)
    }

    private func readStatus() async {
        guard !held else { return }
        status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    // MARK: Rows

    private var line: some View { Divider().overlay(NoopHTMLColor.border) }

    private func row(_ kind: SoberNoticePlan.Kind, _ title: String, _ detail: String) -> some View {
        NoopToggleRow(title: title, subtitle: detail, isOn: Binding(get: { choices.on.contains(kind) }, set: { on in
            if on { choices.on.insert(kind) } else { choices.on.remove(kind) }
            guard !held else { return }
            Task {
                await SoberReminders.turn(kind, on, repo: repo)
                if on { await ask() }
            }
        }))
        .padding(.vertical, NoopSpace.s)
    }

    /// Follow the wearer's own nights, or a time they set.
    private func times(_ learned: String, at minute: Int?, usual: Int, set: @escaping (Int?) -> Void) -> some View {
        VStack(spacing: NoopSpace.s) {
            NoopFlowLayout(spacing: NoopSpace.s) {
                NoopChip(title: learned, isOn: minute == nil, size: .medium) { set(nil) }
                NoopChip(title: "Set a time", isOn: minute != nil, size: .medium) { set(minute ?? usual) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let minute {
                NoopFitnessStepper(label: "Time", value: NoopSoberText.time(minute),
                                   decrement: { set((minute + 1_425) % 1_440) }, increment: { set((minute + 15) % 1_440) })
            }
        }
        .sensoryFeedback(.selection, trigger: minute)
        .padding(.bottom, NoopSpace.m)
    }

    private func save(_ key: String, _ minute: Int?) {
        guard !held else { return }
        UserDefaults.standard.setIfChanged(minute, forKey: key)
        Task { await SoberReminders.plan(repo: repo) }
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The page's word on the notice that paused itself (`SoberNoticePlan.pauseAfter`).
struct NoopSoberPausedCard: View {
    let tint: Color
    let resume: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            NoopSectionLabel("Your hard hours", color: NoopHTMLColor.copy)
            Text("Aura paused the notification before them. You can turn it on again any time.")
                .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
                .fixedSize(horizontal: false, vertical: true)
            NoopActionButton(title: "Turn it on again", variant: .secondary) {
                NoopHaptics.play(.save)
                resume()
            }
        }
        .environment(\.noopAccent, NoopAccent(fill: tint, ink: NoopHTMLColor.canvas))
        .noopSoberCard()
    }
}
#endif
