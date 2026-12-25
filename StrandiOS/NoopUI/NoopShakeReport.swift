#if os(iOS)
import SwiftUI
import MessageUI
import UIKit

/// Shake to report a bug (Roadmap step 4, 4 Nov 2026): a shake captures the screen as it was, then a sheet
/// shows exactly what would be shared (the screenshot, the recent strap log, the app and phone versions) with
/// a note, and opens Mail addressed to Aura or the share sheet. Aura sends nothing itself; the wearer taps Send.
extension Notification.Name {
    static let noopDeviceDidShake = Notification.Name("noop.deviceDidShake")
    /// Open the bug report as a shake does, from a button (the bell's note).
    static let noopOpenBugReport = Notification.Name("noop.openBugReport")
}

extension UIWindow {
    open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        if motion == .motionShake { NotificationCenter.default.post(name: .noopDeviceDidShake, object: nil) }
        super.motionEnded(motion, with: event)
    }
}

/// One report in the making: the screen as it was when the phone was shaken.
struct NoopBugReportDraft: Identifiable {
    let id = UUID()
    let screenshot: UIImage?
    let takenAt = Date()
    /// What the app already knows went wrong, written in for the wearer (a failed update download).
    var note = ""

    /// The key window drawn as it is now, before the sheet covers it.
    @MainActor static func capture(note: String = "") -> NoopBugReportDraft {
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first { $0.isKeyWindow }
        guard let window else { return NoopBugReportDraft(screenshot: nil, note: note) }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        return NoopBugReportDraft(screenshot: image, note: note)
    }
}

struct NoopBugReportSheet: View {
    let draft: NoopBugReportDraft
    /// The strap log as the Diagnostics export writes it; only its last lines are shared.
    let logText: () -> String
    let close: () -> Void

    @State private var note = ""
    @State private var includeScreenshot = true
    @State private var includeLog = true
    @State private var includeIOSReports = true
    @State private var files: [URL] = []
    /// Mail has no account on this phone: Email Aura opened the share sheet instead, and says so.
    @State private var mailMissing = false
    @State private var addressCopied = false
    @FocusState private var noteFocused: Bool

    /// The most recent strap log lines a report carries.
    static let logLines = 400

    /// The log's lines without the strap's own firmware narration ("strap: …", each running over several
    /// lines): it filled a third of a tester's 400 lines and pushed out the disconnect being reported
    /// (3 Dec 2026). A line opening with a time stamp starts an entry; the lines under it belong to it.
    static func withoutStrapConsole(_ text: String) -> [Substring] {
        var skipping = false
        return text.split(separator: "\n", omittingEmptySubsequences: false).filter { line in
            if line.hasPrefix("[") { skipping = line.contains("] strap: ") }
            return !skipping
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.cardGap) {
                Text("What went wrong? A line or two helps. Then email it to Aura, or share it wherever you report bugs.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)

                TextField("What happened, and what you expected", text: $note, axis: .vertical)
                    .lineLimit(3...6)
                    .focused($noteFocused)
                    .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
                    .padding(NoopSpace.cardPadding)
                    .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))

                NoopLabeledSection(title: "What gets shared", topGap: NoopSpace.s) {
                    VStack(spacing: 0) {
                        HStack(alignment: .top, spacing: NoopSpace.s) {
                            if let image = draft.screenshot {
                                Image(uiImage: image).resizable().scaledToFit()
                                    .frame(width: 64)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
                                    .opacity(includeScreenshot ? 1 : 0.35)
                            }
                            Toggle(isOn: $includeScreenshot) {
                                part("Screenshot", "This screen as it was when you shook the phone.")
                            }
                            .disabled(draft.screenshot == nil)
                        }
                        .padding(.vertical, NoopSpace.s)
                        Divider().overlay(NoopHTMLColor.border)
                        Toggle(isOn: $includeLog) {
                            part("Connection log", String(localized: "The last \(Self.logLines) lines: connection, syncs and scoring, with times and readings."))
                        }
                        .padding(.vertical, NoopSpace.s)
                        if Self.iosReportFiles().isEmpty == false {
                            Divider().overlay(NoopHTMLColor.border)
                            Toggle(isOn: $includeIOSReports) {
                                part("iOS freeze and crash reports", "What iOS recorded when Aura froze, crashed or ran hot, with where it was stuck. No health data.")
                            }
                            .padding(.vertical, NoopSpace.s)
                        }
                        Divider().overlay(NoopHTMLColor.border)
                        part("App and phone", String(localized: "Aura \(Self.version), iOS \(UIDevice.current.systemVersion), \(Self.model)."))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, NoopSpace.s)
                    }
                    .tint(NoopHTMLColor.green)
                    .padding(.horizontal, NoopSpace.cardPadding)
                    .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                }

                Label("Aura sends nothing by itself. The report stays on this phone until you pick where it goes, and only what is switched on above goes with it.",
                      systemImage: "lock.fill")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)

                VStack(spacing: NoopSpace.xs) {
                    Button(action: email) {
                        Label("Email Aura", systemImage: "envelope.fill")
                            .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                            .foregroundStyle(NoopActionFill(.blue, ink: true))
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(NoopActionFill(.blue), in: Capsule())
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                    .disabled(files.isEmpty)
                    if mailMissing {
                        Text("Mail isn't set up on this phone, so the share sheet opened instead. Send it to the address below.")
                            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
                            .transition(.opacity)
                    }
                    ShareLink(items: files) {
                        Label("Share report", systemImage: "square.and.arrow.up")
                            .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold))
                            .foregroundStyle(NoopHTMLColor.ink)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(NoopThemeFill(), in: Capsule())
                            .overlay(Capsule().strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
                    }
                    .disabled(files.isEmpty)
                    // The address on the sheet itself, so a wearer whose Mail isn't set up can write from any app.
                    Button(action: copyAddress) {
                        Label(addressCopied ? "Copied \(NoopReportMail.address)" : "Or write to \(NoopReportMail.address)",
                              systemImage: addressCopied ? "checkmark" : "doc.on.doc")
                            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentTransition(.opacity)
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                }
                .padding(.top, NoopSpace.xs)

                Text("Shaking can be turned off for every app in iOS Settings › Accessibility › Touch › Shake to Undo.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk())
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.top, NoopSpace.s)
            .padding(.bottom, NoopSpace.xxl)
        }
        .scrollDismissesKeyboard(.immediately)
        .noopSheetHeader { NoopSheetHeader(title: "Report a bug", close: close) }
        // The files are rebuilt whenever what goes changes, so Share always carries what is shown.
        .onAppear { if note.isEmpty { note = draft.note } }
        .task(id: "\(note)|\(includeScreenshot)|\(includeLog)|\(includeIOSReports)") { files = writeFiles() }
    }

    /// Mail, addressed and filled in with the files attached, so the wearer only taps Send. Without a Mail
    /// account the share sheet opens instead. Nothing is sent by the app itself.
    private func email() {
        NoopHaptics.play(.tick)
        guard MFMailComposeViewController.canSendMail() else {
            withAnimation(NoopMotion.reveal) { mailMissing = true }
            NoopReportMail.share(files)
            return
        }
        let start = note.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let short = start.count > 50 ? String(start.prefix(50)) + "…" : start
        NoopReportMail.compose(subject: String(localized: "Aura \(Self.version) bug") + (short.isEmpty ? "" : ": \(short)"),
                               body: note.isEmpty ? "" : note + "\n", files: files)
    }

    private func copyAddress() {
        UIPasteboard.general.string = NoopReportMail.address
        NoopHaptics.play(.tick)
        withAnimation(NoopMotion.reveal) { addressCopied = true }
    }

    private func part(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .medium)).foregroundStyle(NoopHTMLColor.ink)
            Text(detail.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The report as plain files in a scratch folder: the note with versions, the screenshot, the log tail.
    private func writeFiles() -> [URL] {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("aura-bug-report", isDirectory: true)
        try? fm.removeItem(at: folder)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var urls: [URL] = []
        let stamp = draft.takenAt.formatted(.iso8601)
        let summary = """
        Aura bug report
        When: \(stamp)
        App: Aura \(Self.version)
        Phone: \(Self.model), iOS \(UIDevice.current.systemVersion)

        \(note.isEmpty ? "(no note)" : note)
        """
        let noteURL = folder.appendingPathComponent("report.txt")
        if (try? summary.write(to: noteURL, atomically: true, encoding: .utf8)) != nil { urls.append(noteURL) }
        if includeScreenshot, let png = draft.screenshot?.pngData() {
            let url = folder.appendingPathComponent("screenshot.png")
            if (try? png.write(to: url)) != nil { urls.append(url) }
        }
        if includeLog {
            let tail = Self.withoutStrapConsole(logText()).suffix(Self.logLines).joined(separator: "\n")
            let url = folder.appendingPathComponent("strap-log.txt")
            if (try? tail.write(to: url, atomically: true, encoding: .utf8)) != nil { urls.append(url) }
        }
        // iOS's own MetricKit reports (`NoopMetricReports`), so a freeze or crash arrives with its stack and
        // the wearer is never asked for a second report. One JSON array, oldest first.
        if includeIOSReports {
            let reports = Self.iosReportFiles().compactMap { try? Data(contentsOf: $0) }
            if !reports.isEmpty {
                var joined = Data("[".utf8)
                for (i, data) in reports.enumerated() {
                    if i > 0 { joined.append(Data(",\n".utf8)) }
                    joined.append(data)
                }
                joined.append(Data("]".utf8))
                let url = folder.appendingPathComponent("ios-reports.json")
                if (try? joined.write(to: url)) != nil { urls.append(url) }
            }
        }
        return urls
    }

    /// The saved MetricKit payloads, oldest first (their names start with the kind, then an ISO stamp).
    static func iosReportFiles() -> [URL] {
        guard let folder = NoopMetricReports.folder else { return [] }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent.drop { $0 != "-" } < $1.lastPathComponent.drop { $0 != "-" } }
    }

    static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }

    static var model: String {
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
/// Opens Mail or the share sheet over whatever is presented (the report is itself a sheet).
enum NoopReportMail {
    static let address = "noopaura@proton.me"

    @MainActor private static var presenter: UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        guard var top = scene?.windows.first(where: \.isKeyWindow)?.rootViewController ?? scene?.windows.first?.rootViewController
        else { return nil }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }

    @MainActor static func compose(subject: String, body: String, files: [URL]) {
        let mail = MFMailComposeViewController()
        mail.mailComposeDelegate = Closer.shared
        mail.setToRecipients([address])
        mail.setSubject(subject)
        mail.setMessageBody(body, isHTML: false)
        for url in files {
            guard let data = try? Data(contentsOf: url) else { continue }
            mail.addAttachmentData(data, mimeType: url.pathExtension == "png" ? "image/png" : url.pathExtension == "json" ? "application/json" : "text/plain", fileName: url.lastPathComponent)
        }
        presenter?.present(mail, animated: true)
    }

    /// A feature request by mail: Mail opens addressed to us, with the version and phone
    /// already under the line, so the wearer only writes the idea. Without a Mail account, the default mail
    /// app opens the same draft; with no mail app at all, `noMailApp` runs. Nothing is sent by the app itself.
    @MainActor static func featureRequest(noMailApp: @escaping @MainActor () -> Void) {
        let subject = String(localized: "Aura \(NoopBugReportSheet.version) feature request")
        let body = "\n\n—\nAura \(NoopBugReportSheet.version) · \(NoopBugReportSheet.model) · iOS \(UIDevice.current.systemVersion)\n"
        if MFMailComposeViewController.canSendMail() {
            compose(subject: subject, body: body, files: [])
            return
        }
        var draft = URLComponents()
        draft.scheme = "mailto"
        draft.path = address
        draft.queryItems = [URLQueryItem(name: "subject", value: subject), URLQueryItem(name: "body", value: body)]
        guard let url = draft.url else { noMailApp(); return }
        UIApplication.shared.open(url) { opened in
            if !opened { Task { @MainActor in noMailApp() } }
        }
    }

    @MainActor static func share(_ files: [URL]) {
        guard let presenter else { return }
        let sheet = UIActivityViewController(activityItems: files, applicationActivities: nil)
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = presenter.view
            pop.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 0, height: 0)
            pop.permittedArrowDirections = []
        }
        presenter.present(sheet, animated: true)
    }

    /// Closes Mail when it is sent, saved or cancelled.
    @MainActor private final class Closer: NSObject, MFMailComposeViewControllerDelegate {
        static let shared = Closer()
        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
            controller.dismiss(animated: true)
        }
    }
}
#endif
