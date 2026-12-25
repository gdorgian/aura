import SwiftUI
import StrandDesign

// The one way history comes in, drawn the same in onboarding and in Settings.
//
// Plain status words ("Arrives by email"), one calm list with one action, and each step shown as it happens.
// States: nothing yet, picking, reading a queue, some read, some refused, a Noop backup restored.

/// One place history can come from, and how a person gets the file out of it.
struct NoopImportSource: Identifiable, Equatable {
    enum Mark: Equatable { case asset(String) }

    let id: String
    let name: String
    /// Our own system icon, for a brand with no free mark (WHOOP's may never ship here).
    let symbol: String
    /// A brand mark: from Simple Icons (CC0), or drawn here for Oura, Withings, Zepp and Polar.
    var mark: Mark? = nil
    /// Said on the row: how long getting the file takes.
    let wait: String
    let steps: [String]
    var link: (title: String, url: String)?
    /// Said plainly when the file does not arrive straight away.
    var heads: String?

    static func == (a: NoopImportSource, b: NoopImportSource) -> Bool { a.id == b.id }

    static let all: [NoopImportSource] = [
        .init(id: "whoop", name: "WHOOP", symbol: "waveform.path.ecg", wait: "Ready in a few minutes",
              steps: ["Open the WHOOP app and go to More.", "Tap App Settings, then Data Export.", "Save the zip it sends you to Files."]),
        .init(id: "apple", name: "Apple Health", symbol: "heart.fill", wait: "Ready in a few minutes",
              steps: ["Open the Health app and tap your picture.", "Tap Export All Health Data.", "Save the zip to Files."],
              heads: "If you allowed Apple Health earlier, new data already flows in. The export brings your older years."),
        .init(id: "google", name: "Google Health or Fitbit", symbol: "chart.bar.fill", mark: .asset("import-google"), wait: "Ready in minutes to hours",
              steps: ["Open Google Takeout.", "Tap Deselect all, then tick Google Health or Fitbit.", "Create the export and download the zip from the email.", "Save every zip to Files, then choose them all here."],
              link: ("Open Google Takeout", "https://takeout.google.com")),
        .init(id: "garmin", name: "Garmin", symbol: "triangle.fill", mark: .asset("import-garmin"), wait: "Arrives by email, within days",
              steps: ["Open Garmin's data page and sign in.", "Tap Request Data Export.", "Save the zip from the email to Files."],
              link: ("Open Garmin", "https://www.garmin.com/account/datamanagement/exportdata/")),
        .init(id: "oura", name: "Oura", symbol: "circle.circle", mark: .asset("import-oura"), wait: String(localized: "Ready in minutes to hours"),
              steps: ["Open your Oura account page.", "Tap Export Data and choose JSON.", "Save the file to Files."],
              link: ("Open Oura", "https://cloud.ouraring.com/account/export")),
        .init(id: "mi", name: "Mi Fitness or Mi Band", symbol: "capsule.fill", mark: .asset("import-xiaomi"), wait: "Arrives by email, up to 15 days",
              steps: ["Open your Xiaomi account website and sign in.", "Open privacy, then ask for your Mi Fitness data.", "Wait for Xiaomi's email, which can take up to 15 days.", "Save the file to Files, then choose it here. Aura asks for the password from Xiaomi's email."],
              link: ("Open Xiaomi account", "https://account.xiaomi.com"),
              heads: "Xiaomi only hands this over from its website, and it takes up to 15 days. Carry on for now. You can bring it in from Settings later."),
        .init(id: "samsung", name: "Samsung Health", symbol: "s.circle.fill", mark: .asset("import-samsung"), wait: "Ready in a few minutes",
              steps: ["Open Samsung Health on your Android phone.", "Open Settings, then Download personal data.", "Send the folder or zip to this iPhone's Files."]),
        .init(id: "withings", name: "Withings", symbol: "scalemass.fill", mark: .asset("import-withings"), wait: "Arrives by email, soon after",
              steps: ["Open the Withings app and tap your profile.", "Open Settings, then Export All Health Data.", "Tap Start my archive and save the zip from the email."]),
        .init(id: "zepp", name: "Zepp or Amazfit", symbol: "applewatch", mark: .asset("import-zepp"), wait: "Arrives by email, within days",
              steps: ["Open the Zepp app and go to Profile.", "Open Settings, then Export Data.", "Save the zip to Files."]),
        .init(id: "polar", name: "Polar", symbol: "snowflake", mark: .asset("import-polar"), wait: "Arrives by email, within days",
              steps: ["Open your Polar account page.", "Tap Download your data, then Download.", "Save the zip from the email to Files."],
              link: ("Open Polar", "https://account.polar.com"),
              heads: "Polar's export holds your workouts. It leaves out activity and sleep."),
        .init(id: "strava", name: "Strava", symbol: "figure.run", mark: .asset("import-strava"), wait: "Arrives by email, within hours",
              steps: ["Open Strava's account download page.", "Tap Request Your Archive.", "Save the zip from the email to Files."],
              link: ("Open Strava", "https://www.strava.com/athlete/delete_your_account"),
              heads: "That page also offers deleting your account. Only tap Request Your Archive."),
    ]
}

struct NoopImportHub: View {
    @Environment(AppModel.self) private var model
    private let flow = NoopDataFlow.shared
    /// Onboarding has no parent screen to show the restore alerts, so it asks this view to.
    var showsAlerts = false
    /// Which part this one draws: the whole hub, or one side of it on a split window (the iPhone Duo open), where
    /// the way in stands before the fold and the brands' list after it.
    var part = Part.all
    @State private var guide: NoopImportSource?
    @State private var password = ""

    enum Part { case all, wayIn, brands }

    /// The part that owns the read's feedback and its password question, so a split hub asks once.
    private var ownsRead: Bool { part != .brands }

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.m) {
            if !flow.restoredNeedsReopen {
                if part != .brands {
                    noopCard
                    queue
                    chooseButton
                    NoopImportsCard(flow: flow)
                }
                if part != .wayIn {
                    VStack(spacing: 0) {
                        ForEach(Array(NoopImportSource.all.enumerated()), id: \.element.id) { index, source in
                            sourceRow(source)
                            if index < NoopImportSource.all.count - 1 {
                                Divider().overlay(NoopHTMLColor.border).padding(.leading, 66)
                            }
                        }
                    }
                    .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                }
            }
        }
        .animation(OnboardingMotion.morph, value: flow.batch)
        .sensoryFeedback(.success, trigger: flow.batch.filter(\.isDone).count) { [ownsRead] old, new in ownsRead && new > old }
        .sensoryFeedback(.error, trigger: flow.batch.filter(\.isRefused).count) { [ownsRead] old, new in ownsRead && new > old }
        .sheet(item: $guide) { source in
            NoopImportGuideSheet(source: source) { chooseFiles() }
                .noopPageAccent(.yourData)
                // One line opens every brand, each its own height.
                .noopFloatingSheet(height: 420, key: "import-guide-\(source.id)")
        }
        // `--noop-auto-shots` only: the walk opens a brand's steps by name (`import-step-whoop`), as a row's tap does.
        .onReceive(NoopAutoScroll.shotSheets) { name in
            guard part != .wayIn else { return }
            guide = NoopImportSource.all.first { "import-step-\($0.id)" == name }
        }
        .modifier(NoopImportAlerts(active: showsAlerts))
        // Leaving this screen removes the question, so the queue must not wait on it.
        .onDisappear {
            guard ownsRead else { return }
            flow.hubIsShowing = false
            if flow.passwordRequest != nil { flow.answerPassword(nil) }
        }
        .onAppear { if ownsRead { flow.hubIsShowing = true } }
        .alert(flow.passwordRequest?.wasWrong == true ? "That password did not work" : "This file has a password",
               isPresented: Binding(get: { ownsRead && flow.passwordRequest != nil }, set: { _ in })) {
            SecureField("Password", text: $password)
            Button("Unlock") {
                flow.answerPassword(password.trimmingCharacters(in: .whitespacesAndNewlines))
                password = ""
            }
            Button("Skip", role: .cancel) {
                flow.answerPassword(nil)
                password = ""
            }
        } message: {
            Text(flow.passwordRequest?.wasWrong == true
                 ? "Check it against the email and paste it again."
                 : "It came in a separate email with your file. Paste it here.")
        }
    }

    private func chooseFiles() {
        Task { @MainActor in
            let picked = await DocumentPicker.importFiles(NoopDataFlow.importTypes)
            await flow.readAll(picked, model: model)
        }
    }

    // MARK: Parts

    private var noopCard: some View {
        // The one Restore: a phone with a record is asked add or replace.
        Button { flow.restoreBackupAsking(hasData: !model.repo.days.isEmpty) } label: {
            HStack(spacing: 14) {
                tile("arrow.triangle.2.circlepath", tint: NoopHTMLColor.blueLight)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Coming from Noop?")
                        .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text("Choose your backup file. If this phone already has a record, you choose: add to it, or replace it.")
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if flow.backupBusy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(NoopQuietInk())
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(NoopHTMLColor.blue.opacity(0.1), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(NoopHTMLColor.blue.opacity(0.3), lineWidth: 0.5))
        }
        .buttonStyle(NoopHTMLPressStyle())
        .disabled(flow.backupBusy || flow.isReading)
        .accessibilityHint("Adds your backup's history to this phone")
    }

    private var chooseButton: some View {
        Button { chooseFiles() } label: {
            Label(flow.batch.isEmpty ? "I have my files or folders, choose them" : "Add more files", systemImage: "doc.badge.plus")
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                .foregroundStyle(NoopHTMLColor.ink)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
        }
        .buttonStyle(NoopHTMLPressStyle())
    }

    @ViewBuilder
    private var queue: some View {
        if !flow.batch.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(flow.batch) { item in
                    HStack(alignment: .top, spacing: 12) {
                        Group {
                            switch item.state {
                            case .waiting:
                                Image(systemName: "circle.dotted").foregroundStyle(NoopQuietInk())
                            case .reading:
                                ProgressView().tint(NoopHTMLColor.blueLight)
                            case .done:
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(NoopHTMLColor.green)
                            case .refused:
                                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(NoopHTMLColor.warm)
                            case .stopped:
                                Image(systemName: "stop.circle").foregroundStyle(NoopQuietInk())
                            }
                        }
                        .font(.system(size: 19))
                        .frame(width: 24, height: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title.noopLocalized)
                                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.ink)
                                .lineLimit(1).minimumScaleFactor(0.85)
                                .truncationMode(.middle)
                            Text((item.state == .reading ? flow.readingLine : item.detail).noopLocalized)
                                .font(NoopHTMLFont.sans(NoopType.caption))
                                .foregroundStyle(NoopHTMLColor.copy)
                                .monospacedDigit()
                                .fixedSize(horizontal: false, vertical: true)
                            if let shape = item.shape {
                                // The file's layout, never its values: enough to teach Aura a brand's new format.
                                ShareLink(item: shape, subject: Text("Aura export layout"),
                                          message: Text("Aura could not read \(item.title). This is its layout only, with no values.")) {
                                    Label("Send its layout", systemImage: "square.and.arrow.up")
                                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                                        .foregroundStyle(NoopHTMLColor.blueLight)
                                }
                                .padding(.top, 4)
                                .accessibilityHint("Shares the names of the file's columns and parts, with none of your data")
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                    .transition(.opacity.combined(with: .offset(y: 6)))
                }
                if flow.batch.contains(where: { $0.state == .reading || $0.state == .waiting }) {
                    Divider().overlay(NoopHTMLColor.border)
                    Text("You can carry on. Aura tells you when everything is ready.")
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                    if flow.canStopImport {
                        NoopActionButton(title: "Stop", variant: .secondary, size: .medium) { flow.stopImport() }
                            .accessibilityHint("Nothing from the file being read is saved. Files already finished stay.")
                    }
                }
                if let stored = flow.stored, flow.batch.contains(where: \.isDone), !flow.isReading {
                    Divider().overlay(NoopHTMLColor.border)
                    Text("\(NoopDataFormat.count(stored.days)) days and \(NoopDataFormat.count(stored.sleeps)) nights ready. Overlaps are merged.")
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.green)
                        .contentTransition(.numericText(value: Double(stored.days)))
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        }
    }

    private func sourceRow(_ source: NoopImportSource) -> some View {
        Button { guide = source } label: {
            HStack(spacing: 14) {
                tile(source.symbol, mark: source.mark, tint: NoopHTMLColor.ink)
                VStack(alignment: .leading, spacing: 2) {
                    Text(source.name.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                    Text(source.wait.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopQuietInk())
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(NoopQuietInk())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopPlainHitStyle())
        .accessibilityHint("Shows how to get this file")
    }

    /// Every source sits in the same tile, in one colour, so a mix of marks reads as one set.
    private func tile(_ symbol: String, mark: NoopImportSource.Mark? = nil, tint: Color) -> some View {
        Group {
            switch mark {
            case .asset(let name):
                Image(name).resizable().renderingMode(.template).scaledToFit().padding(4)
            case nil:
                Image(systemName: symbol).font(.system(size: 18, weight: .medium))
            }
        }
        .foregroundStyle(tint)
        .frame(width: 40, height: 40)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
        .accessibilityHidden(true)
    }
}

// MARK: - The steps for one source

/// Your data's own colour, the one its controls wear in Settings, for the import sheets' actions.
extension NoopAccent {
    static var yourData: NoopAccent { .of(NoopSettingsPage.data.tint) }
}

/// A short floating sheet as tall as its steps, with the actions right under them.
private struct NoopImportGuideSheet: View {
    let source: NoopImportSource
    let choose: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: NoopSpace.l) {
            NoopSheetHeader(title: source.name) { dismiss() }
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                ForEach(Array(source.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: NoopSpace.s) {
                        Text("\(index + 1)")
                            .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(NoopHTMLColor.ink)
                            .frame(width: 26, height: 26)
                            .background(Color.white.opacity(0.08), in: Circle())
                        Text(step.noopLocalized)
                            .font(NoopHTMLFont.sans(NoopType.footnote))
                            .foregroundStyle(NoopHTMLColor.inkSoft)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 3)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if let heads = source.heads {
                Text(heads.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopHTMLColor.warm)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Label("Your file is read on this iPhone and goes nowhere else.", systemImage: "lock.fill")
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopQuietInk())
            VStack(spacing: NoopSpace.xs) {
                if let link = source.link, let url = URL(string: link.url) {
                    NoopActionButton(title: link.title) { openURL(url) }
                    NoopActionButton(title: "I have the file, choose it", variant: .secondary) { dismiss(); choose() }
                } else {
                    NoopActionButton(title: "I have the file, choose it") { dismiss(); choose() }
                }
            }
            .padding(.top, NoopSpace.xxs)
        }
        .padding(.horizontal, NoopSpace.gutter)
        .padding(.top, NoopSpace.l)
        .padding(.bottom, NoopSpace.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Restore questions, for a host with none of its own

/// The restore's questions and notices, for a page that starts one: onboarding's import hub and Your data.
struct NoopImportAlerts: ViewModifier {
    let active: Bool
    var openStorage: (() -> Void)? = nil
    private let flow = NoopDataFlow.shared

    func body(content: Content) -> some View {
        if active {
            content
                .alert(flow.notice?.title ?? "", isPresented: Binding(
                    get: { flow.notice != nil }, set: { if !$0 { flow.notice = nil } })) {
                    if flow.noticeOffersStorage, let openStorage {
                        Button("Open Storage") { flow.notice = nil; openStorage() }
                    }
                    Button("OK", role: .cancel) { flow.notice = nil }
                } message: { Text(flow.notice?.message ?? "") }
                .alert(flow.restoreAsks ? "Add this backup, or replace?" : flow.restoreMerges ? "Add this history?" : "Replace everything on this phone?",
                       isPresented: Binding(get: { flow.confirmRestore != nil }, set: { if !$0 { flow.dropPendingRestore() } })) {
                    Button("Cancel", role: .cancel) { flow.dropPendingRestore() }
                    if flow.restoreAsks {
                        Button("Add to what is here") { flow.restoreChosen(merge: true) }
                        Button("Replace everything", role: .destructive) { flow.restoreChosen(merge: false) }
                    } else if flow.restoreMerges {
                        Button("Add") { flow.restoreConfirmed() }
                    } else {
                        Button("Restore", role: .destructive) { flow.restoreConfirmed() }
                    }
                } message: { Text(flow.confirmRestore ?? "") }
                .alert("This backup is larger than usual", isPresented: Binding(
                    get: { flow.oversizeRestore != nil }, set: { if !$0 { flow.dropOversizeBackup() } })) {
                    Button("Cancel", role: .cancel) { flow.dropOversizeBackup() }
                    Button("Restore anyway", role: .destructive) { flow.restoreOversizeBackup() }
                } message: { Text(flow.oversizeRestore ?? "") }
        } else {
            content
        }
    }
}
