import Biscuit
import Combine
import StrandDesign
import SwiftUI

// MARK: - Consent

struct NoopSveaConsent: View {
    var navigation: NoopNavigation
    @Environment(AICoachEngine.self) private var coach
    @AppStorage("noop.schedule.kind") private var scheduleKind = "mostly-nights"
    @AppStorage("noop.html.svea-grant-count") private var grantCount = 5
    @AppStorage("noop.html.svea-granted-purpose-ids") private var savedGrantIDs = ""
    @AppStorage("noop.html.svea-proactive") private var proactive = "Never"
    @AppStorage("noop.svea.backgroundProactiveEnabled") private var backgroundProactiveEnabled = false
    @State private var showDeepConfirmation = false
    @State private var grants: [String: Bool] = NoopSveaConsent.personal

    var body: some View {
        ZStack {
            NoopSveaScrollScreen(bottomInset: 130) {
                VStack(spacing: 0) {
                    NoopSveaRouteHeader(label: "Provider and key") {
                        if navigation.canGoBack { navigation.back() } else { navigation.reset(to: .setup) }
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        NoopSveaRouteTitle("What it may read")
                        flowCard
                        grantsCard
                        promptCard
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 5)
                }
            }

            if showDeepConfirmation {
                NoopBottomSheet(
                    title: "Allow sensitive journal access?",
                    dismiss: { showDeepConfirmation = false }
                ) {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("This permits mood, medication, cycle information and anything you marked private to enter what the coach sends its provider. It remains excluded unless you confirm here.")
                            .font(NoopHTMLFont.sans(13))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .noopSveaLineBox(fontSize: 13, ratio: 1.55)
                        Button("Allow sensitive access") {
                            grants["tender"] = true
                            persistGrants()
                            showDeepConfirmation = false
                        }
                        .buttonStyle(NoopHTMLButtonStyle(kind: .primary, fullWidth: true))
                        Button("Not now") { showDeepConfirmation = false }
                            .buttonStyle(NoopHTMLButtonStyle(kind: .quiet, fullWidth: true))
                    }
                }
            }
        }
        .task {
            let loaded = SveaDataGrants.load()
            for grant in allGrants {
                grants[grant.id] = SveaDataGrant(rawValue: grant.id).map { loaded.allows($0) } ?? false
            }
            grantCount = loaded.allowed.count
            savedGrantIDs = loaded.canonicalValue
        }
    }

    private var flowCard: some View {
        NoopSveaGradientCard(
            tint: NoopHTMLColor.blue,
            startOpacity: 0.10,
            endOpacity: 0.02,
            angle: 158,
            borderOpacity: 0.24,
            radius: 24,
            horizontalPadding: 16,
            topPadding: 16,
            bottomPadding: 16
        ) {
            VStack(alignment: .leading, spacing: 12) {
                NoopSveaFlowRow(
                    color: NoopHTMLColor.blue,
                    title: "Kept locally",
                    detail: "If you add a key, Aura stores it in the iPhone keychain and sends it to your chosen provider for authentication. Raw sensor samples are not attached to requests."
                )
                NoopSveaFlowRow(
                    color: NoopHTMLColor.night,
                    title: "When a request runs",
                    detail: (proactive == "Never"
                            ? "Your question, recent conversation and permitted context may be sent when you ask. No proactive brief is scheduled."
                            : "Your question, recent conversation and permitted context may be sent. Enabled proactive briefs may also contact the provider in the background.")
                )
                NoopSveaFlowRow(
                    color: NoopHTMLColor.muted,
                    title: "Excluded by Aura",
                    detail: "Aura does not add ungranted data categories. Anything you type into a question can still be sent."
                )
            }
        }
    }

    private var grantsCard: some View {
        NoopSveaPlainCard(radius: 24, horizontalPadding: 16, topPadding: 16, bottomPadding: 6) {
            VStack(alignment: .leading, spacing: 0) {
                NoopSveaEyebrow("Turn off anything you like")
                    .padding(.bottom, 4)

                ForEach(Array(allGrants.enumerated()), id: \.offset) { index, grant in
                    HStack(alignment: .top, spacing: 13) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 7) {
                                Text(grant.title.noopLocalized)
                                    .font(NoopHTMLFont.sans(13.5))
                                    .foregroundStyle(NoopHTMLColor.ink)
                                if grant.id == "tender" {
                                    Text("ITS OWN DECISION")
                                        .font(NoopHTMLFont.sans(9, weight: .semibold))
                                        .noopCapsTracking(0.9)
                                        .foregroundStyle(Color(hex: 0xF3C888))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(Color(hex: 0xF3C888, alpha: 0.40), lineWidth: 0.5))
                                }
                            }
                            Text(grant.detail.noopLocalized)
                                .font(NoopHTMLFont.sans(11.5))
                                .foregroundStyle(Color(hex: 0x7F8A85))
                                .noopSveaLineBox(fontSize: 11.5, ratio: 1.5)
                            if grants[grant.id] != true {
                                Text("Off — \(grant.loss)")
                                    .font(NoopHTMLFont.sans(11.5))
                                    .foregroundStyle(Color(hex: 0xC9D0EE))
                                    .noopSveaLineBox(fontSize: 11.5, ratio: 1.5)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        NoopSveaToggle(
                            isOn: grants[grant.id] == true,
                            tint: grant.id == "tender" ? Color(hex: 0xF3C888, alpha: 0.90) : NoopHTMLColor.night
                        ) {
                            toggleGrant(grant.id)
                        }
                        .padding(.top, 2)
                    }
                    .padding(.vertical, 14)
                    .padding(.top, index > 0 ? 1 : 0)
                    .overlay(alignment: .top) {
                        if index > 0 { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1) }
                    }
                }
            }
        }
    }

    private var promptCard: some View {
        NoopSveaPlainCard(radius: 24, horizontalPadding: 16, topPadding: 16, bottomPadding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                NoopSveaEyebrow("What it may include")
                VStack(alignment: .leading, spacing: 6) {
                    promptLine(String(localized: "Sleep and recovery: recent timing and stages"), grant: "sleep")
                    promptLine(String(localized: "Strain and workouts: recent sessions"), grant: "effort")
                    promptLine(String(localized: "Vitals: available pulse and other readings"), grant: "vitals")
                    promptLine(String(localized: "Journal: non-sensitive entries"), grant: "journal")
                    promptLine(String(localized: "Sensitive journal entries"), grant: "tender")
                    promptLine(String(localized: "Age estimates, when available"), grant: "ages")
                    promptLine(String(localized: "Recorded lab results"), grant: "labs")
                    promptLine(String(localized: "Body: weight, body fat and VO₂ max"), grant: "body")
                    promptLine(String(localized: "Calendar: event times and titles"), grant: "calendar")
                    Text("Your question and some recent conversation may also be included.")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                        .noopSveaLineBox(fontSize: 11.5, ratio: 1.6)
                
                }
                .padding(13)
                .background(NoopHTMLColor.canvas.opacity(0.60), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous).stroke(Color.white.opacity(0.09), lineWidth: 0.5))
                Text("Struck-through categories are not added by Aura. This is a guide, not an exact request preview: the request is assembled when you ask or an enabled brief runs, and can also include app instructions and permitted tool definitions. Opening this page sends nothing.")
                    .font(NoopHTMLFont.sans(11))
                    .foregroundStyle(Color(hex: 0x7F8A85))
                    .noopSveaLineBox(fontSize: 11, ratio: 1.55)
            }
        }
    }

    private static let personal = ["sleep": true, "effort": true, "vitals": true, "journal": true, "tender": false, "ages": true, "labs": false, "body": false, "calendar": false]

    private var allGrants: [NoopSveaGrant] {
        return [
            .init(id: "sleep", title: "Sleep and recovery", detail: "available timing, stages and recent sleep records", loss: "Aura adds no sleep context to requests"),
            .init(id: "effort", title: "Strain and workouts", detail: "recorded sessions and available strain data", loss: "Aura adds no workout context to requests"),
            .init(id: "vitals", title: "Vitals and trends", detail: "available HRV, pulse, respiration and temperature readings", loss: "Aura adds no vitals context to requests"),
            .init(id: "journal", title: "Journal — behaviour", detail: "non-sensitive entries you recorded", loss: "Aura adds no non-sensitive journal entries"),
            .init(id: "tender", title: "Journal — sensitive topics", detail: "entries you marked private, such as mood or medication", loss: "Aura adds no sensitive journal entries"),
            .init(id: "ages", title: "Body age and estimates", detail: "available age estimates and their context", loss: "Aura adds no age estimates"),
            .init(id: "labs", title: "Lab results", detail: "results you entered in the lab book", loss: "Aura adds no lab results"),
            .init(id: "body", title: "Body and fitness", detail: "weight, body fat, lean mass and VO₂ max", loss: "Aura adds no body measurements"),
            .init(id: "calendar", title: "Calendar", detail: "your events' times and titles, and a block it adds when you tap Add",
                  loss: "The coach does not see your calendar")
        ]
    }

    private func toggleGrant(_ id: String) {
        if id == "tender", grants[id] != true {
            showDeepConfirmation = true
            return
        }
        // The calendar switch asks iOS first, and stays off when access is refused.
        if id == "calendar", grants[id] != true {
            Task { @MainActor in
                guard await SveaCalendar.requestAccess() else { return }
                grants[id] = true
                persistGrants()
            }
            return
        }
        grants[id, default: false].toggle()
        persistGrants()
    }

    private func persistGrants() {
        let typed = Set(grants.compactMap { key, enabled in
            enabled ? SveaDataGrant(rawValue: key) : nil
        })
        let policy = SveaDataGrants(allowed: typed)
        policy.save()
        grantCount = typed.count
        savedGrantIDs = policy.canonicalValue
        coach.dataConsent = !typed.isEmpty

        if typed.isEmpty {
            backgroundProactiveEnabled = false
            SveaProactiveBackgroundTask.updateSchedule(enabled: false)
        } else if proactive != "Never" {
            backgroundProactiveEnabled = true
            SveaProactiveBackgroundTask.updateSchedule(enabled: true)
        }
    }

    /// `text` arrives translated.
    private func promptLine(_ text: String, grant: String) -> some View {
        Text(text)
            .font(.system(size: 11.5, design: .monospaced))
            .foregroundStyle(grants[grant] == true ? NoopHTMLColor.inkSoft : Color(hex: 0x4E5653))
            .strikethrough(grants[grant] != true)
            .noopSveaLineBox(fontSize: 11.5, ratio: 1.6)
    }
}
