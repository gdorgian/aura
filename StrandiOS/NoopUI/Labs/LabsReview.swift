import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import StrandImport
import StrandDesign
import WhoopStore

struct NoopLabReview: View {
    var navigation: NoopNavigation
    @Bindable var draft: NoopLabReviewDraft
    @Environment(Repository.self) private var repo
    @State private var errorID: String?
    @State private var keyboardUp = false
    @State private var saving = false
    @State private var saveError: String?
    @State private var isChoosingSource = false
    @State private var photoSource: NoopLabPhotoSource?
    @State private var viewerTarget: NoopLabViewerTarget?
    @State private var docKind = NoopLabReports.kinds[0]
    @State private var docTitle = ""
    @State private var docNote = ""

    var body: some View {
        NoopScreen(bottomInset: 196, topInset: 56) {
            VStack(alignment: .leading, spacing: 0) {
                reviewHeader
                VStack(alignment: .leading, spacing: 12) {
                    if let image = draft.image {
                        NoopLabImageCard(
                            image: image,
                            state: draft.state,
                            filename: draft.filename,
                            reportDate: draft.captionDate,
                            readBy: draft.readBy?.displayName,
                            retake: { isChoosingSource = true },
                            open: { viewerTarget = NoopLabViewerTarget(rect: nil) }
                        )
                    }

                    if draft.state == .read || (draft.state == .nothingLegible && !draft.isManual) {
                        reportDateRow
                    }
                    if draft.state == .nothingLegible, !draft.isManual {
                        documentCard
                    }

                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            NoopSectionLabel("Nothing is stored yet", color: Color(hex: 0xF3C888)); Spacer()
                            Text(reviewPill.noopLocalized.noopCaps)
                                .font(NoopHTMLFont.sans(9, weight: .semibold))
                                .noopCapsTracking(1.08)
                                .foregroundStyle(Color(hex: 0xF3C888))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .stroke(Color(hex: 0xF3C888).opacity(0.45), lineWidth: 0.5)
                                )
                        }
                        Text(reviewTitle.noopLocalized)
                            .font(NoopHTMLFont.outfit(25, weight: .light))
                            .tracking(-0.75)
                            .lineSpacing(NoopSpecType.lineSpacing(size: 25, cssLineHeight: 1.24, face: NoopSpecType.Face.outfitLight))
                        Text(reviewInstructions.noopLocalized)
                            .font(NoopHTMLFont.sans(12.5))
                            .foregroundStyle(NoopHTMLColor.copy)
                            .lineSpacing(NoopSpecType.lineSpacing(size: 12.5, cssLineHeight: 1.6, face: NoopSpecType.Face.sansRegular))
                        if draft.state == .askingConsent, let provider = draft.consentProvider {
                            HStack(spacing: 8) {
                                Button("Read on this phone") { Task { await draft.answerConsent(send: false) } }
                                    .buttonStyle(NoopOCRActionStyle())
                                Button(String(localized: "Send to \(provider.displayName)")) { Task { await draft.answerConsent(send: true) } }
                                    .buttonStyle(NoopOCRActionStyle(primary: true))
                            }
                            .frame(height: 44)
                            .padding(.top, 6)
                        }
                    }
                    if draft.leftOut > 0 {
                        Text("Left out: \(draft.leftOut) results. The report does not say clearly if they are blood or urine. You can add them by hand.")
                            .font(NoopHTMLFont.sans(12.5))
                            .foregroundStyle(Color(hex: 0xF3C888))
                            .lineSpacing(3)
                    }
                    if let saveError {
                        Text(saveError.noopLocalized)
                            .font(NoopHTMLFont.sans(11.5))
                            .foregroundStyle(NoopPageInk(NoopHTMLColor.red))
                            .lineSpacing(3)
                    }

                    VStack(spacing: NoopSpace.cardGap) {
                        ForEach(Array($draft.candidates.enumerated()), id: \.element.id) { index, $candidate in
                            NoopOCRCandidateCard(
                                candidate: $candidate,
                                image: draft.pages.indices.contains(candidate.page) ? draft.pages[candidate.page] : draft.image,
                                reportDate: draft.captionDate,
                                isManual: draft.isManual,
                                error: errorID == candidate.id ? (candidate.isWord ? "Enter a result." : "Enter a numeric value.") : nil,
                                openSource: { rect in viewerTarget = NoopLabViewerTarget(rect: rect, page: candidate.page) },
                                beginEditing: { beginEditing(candidateID: candidate.id) }
                            ) {
                                if validate(candidate) {
                                    candidate.status = .corrected
                                    candidate.editing = false
                                    errorID = nil
                                } else {
                                    errorID = candidate.id
                                }
                            }
                            .transition(.opacity)
                            .animation(.linear(duration: 0.16).delay(Double(index) * 0.024), value: draft.candidates.count)
                        }
                    }
                }
                .padding(.top, 6)
            }
        }
        // A value's number pad has no return key: a drag on the page closes it.
        .scrollDismissesKeyboard(.interactively)
        // Keep the fixed action bar out of the scroll view's layout calculation. As a ZStack
        // sibling its intrinsic width expands the root and the bar overhangs the screen —
        // the same trap Act 7's composer documents.
        .overlay(alignment: .bottom) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(confirmedCount == 0 ? String(localized: "Nothing confirmed yet") : String(localized: "\(confirmedCount) results will be stored"))
                        .font(NoopHTMLFont.sans(12.5, weight: .semibold))
                    Text(reviewNote.noopLocalized).font(NoopHTMLFont.sans(11)).foregroundStyle(NoopHTMLColor.copy)
                }
                Spacer()
                Button(saving ? "Saving…" : "Save") { Task { await save() } }
                    .font(NoopHTMLFont.sans(13, weight: .semibold))
                    .foregroundStyle(confirmedCount > 0 ? AnyShapeStyle(NoopActionFill(NoopAccent(fill: NoopHTMLColor.warm, ink: Color(hex: 0x1E1405)), ink: true)) : AnyShapeStyle(NoopQuietInk()))
                    .padding(.horizontal, 20).frame(height: 40)
                    .background(confirmedCount > 0 ? AnyShapeStyle(NoopActionFill(NoopAccent(fill: NoopHTMLColor.warm, ink: Color(hex: 0x1E1405)))) : AnyShapeStyle(Color.white.opacity(0.07)), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .disabled(confirmedCount == 0 || saving)
            }
            .padding(.horizontal, NoopSpace.cardPadding).frame(height: 64)
            // A clear edge: an opaque fill, a brighter hairline and a deeper shadow, so the bar reads as
            // its own layer over the cards it floats across.
            .background(Color(hex: 0x1B211F), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).stroke(Color.white.opacity(0.2), lineWidth: 1))
            .shadow(color: .black.opacity(0.7), radius: 18, y: 6)
            .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
            .padding(.horizontal, 14).padding(.bottom, 92)
            // Riding up on the keyboard it covered the "Use this value" button of the row being
            // typed; it steps aside while a value is typed and returns with the keyboard's close.
            .opacity(keyboardUp ? 0 : 1)
            .allowsHitTesting(!keyboardUp)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardUp = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardUp = false
        }
        .noopLabPhotoDoor(
            isChoosingSource: $isChoosingSource,
            source: $photoSource,
            title: retakeDoorTitle,
            onPhoto: acceptRetake
        )
        .fullScreenCover(item: $viewerTarget) { target in
            if let image = draft.pages.indices.contains(target.page) ? draft.pages[target.page] : draft.image {
                NoopLabImageViewer(image: image, focusRect: target.rect) {
                    viewerTarget = nil
                }
            }
        }
        .onAppear(perform: ensureValidArrival)
    }

    private var reviewHeader: some View {
        HStack(spacing: 12) {
            NoopBackButton(action: leaveWithoutSaving)
            .accessibilityLabel("Biomarkers")
            NoopBackTitle("Biomarkers")
            Spacer()
        }
        .padding(.horizontal, -2)
        .padding(.bottom, 6)
    }

    /// From a photo every value starts filled in: the person checks the list, fixes or leaves out what
    /// is wrong, and one Save stores the rest. Typed rows count only once filled in.
    private var confirmedCount: Int { draft.candidates.filter(isStored).count }
    private func isStored(_ candidate: NoopOCRCandidate) -> Bool {
        candidate.status == .confirmed || candidate.status == .corrected
            || (!draft.isManual && candidate.status == .pending)
    }
    private var discardedCount: Int { draft.candidates.filter { $0.status == .discarded }.count }
    private var pendingCount: Int { draft.candidates.filter { $0.status == .pending }.count }

    private var retakeDoorTitle: String {
        guard confirmedCount > 0 else { return String(localized: "Replace report photo") }
        let word = confirmedCount.noopSpelled(["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"])
        return String(localized: "This clears the \(word) you have checked.")
    }

    private var reviewPill: String {
        if draft.isManual { return "entered, not measured" }
        return switch draft.state {
        case .askingConsent: "your choice"
        case .reading: draft.readingWith == nil ? "reading locally" : "reading with Svea's model"
        case .nothingLegible: "nothing read"
        case .empty, .read: draft.readBy == nil ? "read, not measured" : "read by Svea's model"
        }
    }

    private var reviewTitle: String {
        if draft.isManual {
            return "Type the results your sheet has."
        }
        return switch draft.state {
        case .askingConsent:
            String(localized: "Read this report with \(draft.consentProvider?.displayName ?? "Svea's model")?")
        case .reading:
            draft.readingWith.map { String(localized: "\($0.displayName) is reading the report.") } ?? "Reading the report on this phone."
        case .nothingLegible:
            "Nothing readable on this report."
        case .empty:
            "Choose a report photo to begin."
        case .read:
            String(localized: "\(candidateCountWord.noopLocalized) results read. Check them, then save.")
        }
    }

    private var candidateCountWord: String {
        let count = draft.candidates.count
        return switch count {
        case 0: "No"
        case 1: "One"
        case 2: "Two"
        case 3: "Three"
        case 4: "Four"
        case 5: "Five"
        case 6: "Six"
        case 7: "Seven"
        case 8: "Eight"
        case 9: "Nine"
        default: "\(count)"
        }
    }

    private var reviewInstructions: String {
        if draft.isManual {
            return "Every row is optional. One left empty is not stored."
        }
        let fellBack = draft.aiFellBack ? String(localized: "Svea's model could not read it, so this phone did. ") : ""
        return switch draft.state {
        case .askingConsent:
            String(localized: "The photo goes to \(draft.consentProvider?.displayName ?? "your AI provider") with everything on it, your name and ID included. Free plans may keep what is sent. On this phone nothing leaves, but Greek text reads poorly.")
        case .reading:
            draft.readingWith.map { String(localized: "Sent to \($0.displayName).") } ?? "Nothing is uploaded."
        case .nothingLegible:
            fellBack + String(localized: "Try a sharper photo or the PDF. A scan or ECG with no table can be kept as a document below.")
        case .empty:
            "Nothing is uploaded or stored before you confirm it."
        case .read:
            draft.readBy.map { String(localized: "Read by \($0.displayName). Free plans may keep what is sent.") }
                ?? fellBack + String(localized: "Read on this phone. Nothing was uploaded.")
        }
    }

    /// A report with no table of results (an X-ray, an ECG, a DEXA scan) is kept as pages with a title.
    private var documentCard: some View {
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            Text("Keep it as a document")
                .font(NoopHTMLFont.sans(14, weight: .semibold))
            Text("Its pages stay with this date under Reports.")
                .font(NoopHTMLFont.sans(11.5)).foregroundStyle(NoopHTMLColor.copy)
            Picker("Kind", selection: $docKind) {
                ForEach(NoopLabReports.kinds, id: \.self) { Text($0.noopLocalized).tag($0) }
            }
            .pickerStyle(.segmented)
            TextField(docKind.noopLocalized, text: $docTitle)
                .font(NoopHTMLFont.sans(14))
                .padding(.horizontal, NoopSpace.s).frame(height: 44)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
            TextField("What it found (optional)", text: $docNote, axis: .vertical)
                .font(NoopHTMLFont.sans(14))
                .lineLimit(2...5)
                .padding(NoopSpace.s)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
            Button { Task { await saveDocument() } } label: {
                Text(saving ? "Saving…" : "Keep the report")
                    .font(NoopHTMLFont.sans(14, weight: .semibold))
                    .foregroundStyle(NoopActionFill(NoopAccent(fill: NoopHTMLColor.warm, ink: NoopHTMLColor.warmInk), ink: true))
                    .frame(maxWidth: .infinity).frame(height: 46)
                    .background(NoopActionFill(NoopAccent(fill: NoopHTMLColor.warm, ink: NoopHTMLColor.warmInk)), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
            }
            .buttonStyle(NoopHTMLPressStyle())
            .disabled(saving)
        }
        .padding(NoopSpace.cardPadding)
        .noopPageCard(NoopRadius.card)
    }

    @MainActor
    private func saveDocument() async {
        guard let day = draft.reportDay else {
            saveError = "Pick the report date above first."
            return
        }
        saving = true
        let title = docTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            // A report of its own: another report of the same date keeps its pages and note.
            let report = NoopLabReports.newFolder()
            for page in draft.pages { try NoopLabReports.savePage(page, day: day, report: report) }
            try NoopLabReports.saveInfo(.init(kind: docKind, title: title.isEmpty ? docKind : title,
                                              note: docNote.trimmingCharacters(in: .whitespacesAndNewlines)), day: day, report: report)
            try NoopLabReports.saveMarkers([], day: day, report: report)
            await repo.refresh()
            NotificationCenter.default.post(name: .noopLabsChanged, object: nil)
            draft.scrub()
            if navigation.route == .review { navigation.reset(to: .labs) }
        } catch {
            saveError = "Couldn’t keep this report on the phone."
        }
        saving = false
    }

    /// The date every saved row carries. The read fills it in; the person can change it, and must
    /// pick one when the page printed none.
    private var reportDateRow: some View {
        let missing = draft.reportDay == nil
        return HStack(spacing: NoopSpace.s) {
            Image(systemName: missing ? "calendar.badge.exclamationmark" : "calendar")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(NoopHTMLColor.warm)
                .frame(width: 34, height: 34)
                .background(NoopHTMLColor.warm.opacity(0.12), in: Circle())
                .contentTransition(.symbolEffect(.replace))
            VStack(alignment: .leading, spacing: 2) {
                Text("Report date")
                    .font(NoopHTMLFont.sans(12.5, weight: .semibold))
                Text(missing ? "Not found on the page · pick it" : (draft.isManual ? "The day of the test" : "Read from the page · change it if wrong"))
                    .font(NoopHTMLFont.sans(11))
                    .foregroundStyle(missing ? Color(hex: 0xF3C888) : NoopHTMLColor.copy)
            }
            Spacer(minLength: 0)
            DatePicker("Report date", selection: reportDateBinding, in: ...Date(), displayedComponents: .date)
                .labelsHidden()
                .datePickerStyle(.compact)
                .tint(NoopHTMLColor.warm)
                .opacity(missing ? 0.55 : 1)
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .padding(.vertical, 10)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
                .stroke(missing ? NoopHTMLColor.warm.opacity(0.45) : NoopHTMLColor.border, lineWidth: missing ? 1 : 0.5)
        )
        .noopAnimation(NoopMotion.swap, value: missing)
    }

    private var reportDateBinding: Binding<Date> {
        Binding(
            get: {
                guard let day = draft.reportDay, let date = Self.localDay.date(from: day) else { return Date() }
                return date
            },
            set: { draft.reportDay = Self.localDay.string(from: $0) }
        )
    }

    private static let localDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()


    private var reviewNote: String {
        if confirmedCount == 0 {
            // A photo review counts what is left to check, as the design's bar does; only the
            // typed form, which has no rows to check, explains Save instead.
            if !draft.isManual, pendingCount > 0 {
                return String(localized: "\(pendingCount) still to check · \(discardedCount) discarded")
            }
            return draft.isManual
                ? String(localized: "Type a value and use it — Save does nothing until then")
                : String(localized: "Confirm or fix a row — Save does nothing until then")
        }
        if pendingCount > 0 {
            return draft.isManual
                ? String(localized: "\(pendingCount) not filled in · Save keeps only what you typed")
                : String(localized: "Check each against the page · fix or leave out what is wrong")
        }
        if let date = draft.captionDate {
            return String(localized: "\(discardedCount) discarded · the rest dated \(date)")
        }
        return String(localized: "\(discardedCount) discarded")
    }

    private func validate(_ candidate: NoopOCRCandidate) -> Bool {
        let text = candidate.draftValue.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        if candidate.isWord { return !text.isEmpty }
        guard let value = Double(text) else {
            return false
        }
        return value.isFinite
    }

    private func beginEditing(candidateID: String) {
        for index in draft.candidates.indices {
            draft.candidates[index].editing = false
        }
        guard let index = draft.candidates.firstIndex(where: { $0.id == candidateID }) else { return }
        draft.candidates[index].draftValue = draft.isManual ? "" : draft.candidates[index].value
        draft.candidates[index].editing = true
        errorID = nil
    }

    @MainActor
    private func save() async {
        guard confirmedCount > 0, !saving else { return }
        saving = true
        saveError = nil
        let confirmed = draft.candidates.filter(isStored)
        guard let day = draft.reportDay else {
            saving = false
            saveError = "No report date was found on the page. Pick it in Report date above, then save."
            return
        }
        guard let store = await repo.storeHandle() else {
            saving = false
            saveError = "Couldn’t open the local Lab Book. Nothing was saved."
            return
        }

        let epoch = LabBookFormat.noonEpoch(day)
        let rows = confirmed.compactMap { candidate -> LabMarkerRow? in
            let definition = markerDefinition(for: candidate)
            let rawValue = (candidate.status == .corrected ? candidate.draftValue : candidate.value)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let definition else { return nil }
            // A result printed as a limit ("<0.6") is stored as its bound, with the sign kept in the text.
            let limit = rawValue.first.map { "<>≤≥".contains($0) } ?? false
            let number = limit ? rawValue.dropFirst().trimmingCharacters(in: .whitespaces) : rawValue
            let value = Double(number.replacingOccurrences(of: ",", with: "."))
            guard value != nil || (candidate.isWord && !rawValue.isEmpty) else { return nil }
            return LabMarkerRow(
                id: "\(definition.key)-\(epoch)-\(UUID().uuidString.prefix(8))",
                deviceId: repo.deviceId,
                markerKey: definition.key,
                category: candidate.isWord ? LabMarkerCategory.other.rawValue : definition.category.rawValue,
                day: day,
                takenAt: epoch,
                value: candidate.isWord ? nil : value,
                valueText: candidate.isWord || limit ? rawValue : nil,
                unit: candidate.unit,
                source: draft.isManual ? "manual" : LabReportTextImport.sourceId,
                note: draft.isManual
                    ? "Entered manually by the user."
                    : (candidate.status == .corrected ? "Corrected by the user after an on-device document read." : nil),
                referenceText: candidate.referenceText
            )
        }
        guard rows.count == confirmed.count else {
            saving = false
            saveError = "One confirmed row could not be read as a known marker and numeric value. Nothing was saved."
            return
        }

        for candidate in confirmed where candidate.fasting != true { NoopLabBook.rememberName(candidate.name, for: candidate.markerKey) }
        do {
            try await store.upsertLabMarkers(rows)
            // A report of its own, listing its results, so deleting another report of the date leaves them.
            let report = NoopLabReports.newFolder()
            try? NoopLabReports.saveMarkers(rows.map(\.id), day: day, report: report)
            if !draft.isManual {
                // The readings are saved either way; a page that fails to write only loses the copy.
                for page in draft.pages { try? NoopLabReports.savePage(page, day: day, report: report) }
            } else {
                NoopLabReports.markTyped(day: day, report: report)
            }
            await repo.refresh()
            NotificationCenter.default.post(name: .noopLabsChanged, object: nil)
            draft.scrub()
            if navigation.route == .review { navigation.reset(to: .labs) }
        } catch {
            saveError = "Couldn’t save these readings to the local Lab Book. Nothing was changed."
        }
        saving = false
    }

    private func markerDefinition(for candidate: NoopOCRCandidate) -> MarkerDefinition? {
        if candidate.asksFasting, candidate.fasting == true { return MarkerCatalog.definition(for: "fasting_glucose") }
        if let definition = MarkerCatalog.definition(for: candidate.markerKey) {
            return definition
        }
        // Any other row a report printed is kept under its printed name.
        if candidate.markerKey.hasPrefix("custom_"), !["custom_apob", "custom_creatine_kinase"].contains(candidate.markerKey) {
            return MarkerCatalog.custom(key: candidate.markerKey, displayName: candidate.name, unit: candidate.unit)
        }
        switch candidate.markerKey {
        case "custom_apob":
            return MarkerCatalog.custom(
                key: candidate.markerKey,
                displayName: candidate.name,
                unit: candidate.unit,
                decimals: 2
            )
        case "custom_creatine_kinase":
            return MarkerCatalog.custom(
                key: candidate.markerKey,
                displayName: candidate.name,
                unit: candidate.unit,
                decimals: 0
            )
        default:
            return nil
        }
    }

    private func ensureValidArrival() {
        if draft.origin == nil || (!draft.isManual && draft.image == nil) {
            navigation.reset(to: .labs)
        }
    }

    private func leaveWithoutSaving() {
        // A photographed report stays waiting on Labs; its card's Discard drops it.
        if draft.isManual { draft.scrub() }
        errorID = nil
        saveError = nil
        navigation.reset(to: .labs)
    }

    private func acceptRetake(_ photos: [NoopPickedLabPhoto]) {
        guard draft.begin(photos) else { return }
        errorID = nil
        saveError = nil
        Task { await draft.read(photos.map(\.data)) }
    }
}

struct NoopLabViewerTarget: Identifiable {
    let id = UUID()
    let rect: CGRect?
    var page = 0
}

struct NoopLabImageCard: View {
    let image: UIImage
    let state: NoopLabReviewDraft.ReadState
    let filename: String
    let reportDate: String?
    var readBy: String? = nil
    let retake: () -> Void
    let open: () -> Void

    var body: some View {
        ZStack {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(maxWidth: .infinity)
                .frame(height: 132)
                .blur(radius: state == .nothingLegible ? 2.4 : 0)
                .clipped()

            if state == .nothingLegible {
                Color(hex: 0x040605, alpha: 0.42)
            }

            if state == .reading {
                NoopAnimatedTimeline(minimumInterval: 1.0 / 30.0) { timeline in
                    GeometryReader { proxy in
                        let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
                        LinearGradient(
                            colors: [Color.white.opacity(0.03), Color.white.opacity(0.09), Color.white.opacity(0.03)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: proxy.size.width * 1.7)
                        .offset(x: -proxy.size.width * 0.7 + proxy.size.width * CGFloat(phase) * 1.7)
                    }
                }
                Text("READING THE PAGE")
                    .font(NoopHTMLFont.sans(10.5, weight: .semibold))
                    .noopCapsTracking(1.05)
                    .foregroundStyle(Color(hex: 0x6C7570))
            } else {
                VStack {
                    Spacer()
                    LinearGradient(
                        colors: [Color(hex: 0x040605, alpha: 0), Color(hex: 0x040605, alpha: 0.90)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 52)
                }

                HStack(spacing: 10) {
                    Text(state == .nothingLegible ? "Nothing legible on this one" : caption)
                        .font(NoopHTMLFont.sans(10.5))
                        .foregroundStyle(state == .nothingLegible ? Color(hex: 0xF3C888) : NoopHTMLColor.inkSoft)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    Button("Retake", action: retake)
                        .font(NoopHTMLFont.sans(11, weight: .semibold))
                        .foregroundStyle(Color(hex: 0xF6DCB4))
                        .buttonStyle(NoopPlainHitStyle())
                }
                .padding(.leading, 12)
                .padding(.trailing, 10)
                .padding(.bottom, 9)
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .frame(height: 132)
        .background(Color(hex: 0x101413))
        .clipShape(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
                .stroke(state == .nothingLegible ? NoopHTMLColor.warm.opacity(0.28) : Color.white.opacity(0.09), lineWidth: 0.5)
        }
        .contentShape(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .noopPressableCard(open)
        .disabled(state == .reading)
        .accessibilityAction(named: Text("Retake")) { if state != .reading { retake() } }
    }

    private var caption: String {
        ([filename] + (reportDate.map { [$0] } ?? []) + [readBy.map { String(localized: "read by \($0)") } ?? "read on this phone"])
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}

struct NoopLabSourceStrip: View {
    let image: UIImage
    let rect: CGRect

    var body: some View {
        GeometryReader { proxy in
            let crop = padded(rect)
            let imageWidth = max(1, image.size.width)
            let imageHeight = max(1, image.size.height)
            let scale = proxy.size.height / max(1, crop.height * imageHeight)
            let renderedWidth = imageWidth * scale
            let renderedHeight = imageHeight * scale
            let rawX = proxy.size.width - crop.maxX * renderedWidth
            let rawY = -crop.minY * renderedHeight
            let x = min(0, max(proxy.size.width - renderedWidth, rawX))
            let y = min(0, max(proxy.size.height - renderedHeight, rawY))

            Image(uiImage: image)
                .resizable()
                .frame(width: renderedWidth, height: renderedHeight)
                .offset(x: x, y: y)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 132, height: 26)
        .background(Color(hex: 0x0C0E0D))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(Color.white.opacity(0.10), lineWidth: 1)
        }
    }

    private func padded(_ source: CGRect) -> CGRect {
        let amount = source.height * 0.35
        let expanded = source.insetBy(dx: -amount, dy: -amount)
        return expanded.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }
}

struct NoopLabImageViewer: View {
    let image: UIImage
    let focusRect: CGRect?
    /// Off when the screen around it draws its own way out (a kept report's header).
    var showsClose = true
    let close: () -> Void
    @State private var committedScale: CGFloat = 1
    @State private var liveMagnification: CGFloat = 1
    @State private var committedOffset: CGSize = .zero
    @State private var liveDrag: CGSize = .zero

    var body: some View {
        GeometryReader { proxy in
            let safeWidth = max(1, proxy.size.width)
            let safeHeight = max(1, proxy.size.height)
            let imageAspect = max(0.001, image.size.width / max(1, image.size.height))
            let viewportAspect = safeWidth / safeHeight
            let fittedSize = imageAspect > viewportAspect
                ? CGSize(width: safeWidth, height: safeWidth / imageAspect)
                : CGSize(width: safeHeight * imageAspect, height: safeHeight)
            let focus = paddedFocusRect
            let focusScale = focus.map {
                min(8, max(1, min(
                    (safeWidth - 40) / max(1, $0.width * fittedSize.width),
                    (safeHeight - 110) / max(1, $0.height * fittedSize.height)
                )))
            } ?? 1
            let scale = min(10, max(1, focusScale * committedScale * liveMagnification))
            let focusOffset = focus.map {
                CGSize(
                    width: (0.5 - $0.midX) * fittedSize.width * scale,
                    height: (0.5 - $0.midY) * fittedSize.height * scale
                )
            } ?? .zero

            ZStack(alignment: .topTrailing) {
                Color(hex: 0x050706).ignoresSafeArea()
                Image(uiImage: image)
                    .resizable()
                    .frame(width: fittedSize.width, height: fittedSize.height)
                    .scaleEffect(scale)
                    .offset(
                        x: focusOffset.width + committedOffset.width + liveDrag.width,
                        y: focusOffset.height + committedOffset.height + liveDrag.height
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        MagnifyGesture()
                            .onChanged { liveMagnification = $0.magnification }
                            .onEnded {
                                committedScale = min(10 / focusScale, max(1 / focusScale, committedScale * $0.magnification))
                                liveMagnification = 1
                            }
                    )
                    .simultaneousGesture(
                        DragGesture()
                            .onChanged { liveDrag = $0.translation }
                            .onEnded {
                                committedOffset.width += $0.translation.width
                                committedOffset.height += $0.translation.height
                                liveDrag = .zero
                            },
                        // At full size there is nothing to pan, so a swipe is left to turn the page.
                        including: scale > 1.01 ? .all : .subviews
                    )

                if showsClose {
                    NoopCloseButton(action: close)
                        .padding(.top, 54)
                        .padding(.trailing, 18)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var paddedFocusRect: CGRect? {
        guard let focusRect else { return nil }
        let amount = focusRect.height * 0.35
        return focusRect.insetBy(dx: -amount, dy: -amount)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }
}

struct NoopOCRCandidateCard: View {
    @Binding var candidate: NoopOCRCandidate
    let image: UIImage?
    let reportDate: String?
    let isManual: Bool
    let error: String?
    let openSource: (CGRect) -> Void
    let beginEditing: () -> Void
    let saveCorrection: () -> Void
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(candidate.shownName.noopLocalized)
                        .font(NoopHTMLFont.sans(13.5))
                        .lineLimit(2)
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(candidate.shownValue.noopLocalized)
                            .font(NoopHTMLFont.outfit(30, weight: .light))
                            .tracking(-0.9)
                            .monospacedDigit()
                            .foregroundStyle(candidate.shownValue == "—" ? Color(hex: 0x3F4744) : NoopHTMLColor.ink)
                        Text(candidate.shownUnit.noopLocalized)
                            .font(NoopHTMLFont.sans(11.5))
                            .foregroundStyle(NoopQuietInk())
                    }
                    if isManual {
                        Text(candidate.status == .corrected
                            ? "typed in by you — there is no page to check it against"
                            : "not filled in")
                            .font(NoopHTMLFont.sans(11))
                            .foregroundStyle(NoopQuietInk())
                            .lineSpacing(3)
                    }
                    if !isManual, let range = candidate.referenceText {
                        Text("lab range \(range)")
                            .font(NoopHTMLFont.sans(11))
                            .foregroundStyle(NoopQuietInk())
                    }
                    if !isManual && candidate.lowConfidence {
                        Text((candidate.confidence == "matched by its range" ? "Check this: matched by its range"
                              : candidate.confidence == "new marker" ? "Check this: new marker" : "Check this").noopLocalized)
                            .font(NoopHTMLFont.sans(11, weight: .semibold))
                            .foregroundStyle(Color(hex: 0xF3C888))
                            .padding(.horizontal, 7)
                            .frame(minHeight: 22)
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color(hex: 0xF3C888).opacity(0.45), lineWidth: 0.5))
                    } else if !isManual {
                        Text("clear read")
                            .font(NoopHTMLFont.sans(11))
                            .foregroundStyle(NoopQuietInk())
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if !isManual {
                    VStack(alignment: .trailing, spacing: 5) {
                        if let image, let rect = candidate.sourceRect {
                            Button { openSource(rect) } label: {
                                NoopLabSourceStrip(image: image, rect: rect)
                            }
                            .buttonStyle(NoopPlainHitStyle())
                            Text("FROM THE PAGE")
                                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                                .noopCapsTracking(0.95)
                                .foregroundStyle(NoopQuietInk())
                        } else {
                            Text(candidate.raw.noopLocalized)
                                .font(.system(size: NoopType.eyebrow, weight: .semibold, design: .monospaced))
                                .foregroundStyle(NoopHTMLColor.inkSoft)
                                .lineLimit(1).minimumScaleFactor(0.85)
                                .truncationMode(.middle)
                                .padding(.horizontal, 8)
                                .frame(width: 132).frame(minHeight: 26)
                                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.white.opacity(0.09), lineWidth: 0.5))
                            Text("AS READ")
                                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                                .noopCapsTracking(0.95)
                                .foregroundStyle(NoopQuietInk())
                        }
                    }
                    .frame(width: 132)
                }
            }

            if candidate.asksFasting && !isManual && candidate.status != .discarded {
                HStack(spacing: 7) {
                    Text("Fasting test?")
                        .font(NoopHTMLFont.sans(12))
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Yes") { candidate.fasting = true }
                        .buttonStyle(NoopOCRActionStyle(primary: candidate.fasting == true))
                    Button("No") { candidate.fasting = false }
                        .buttonStyle(NoopOCRActionStyle(primary: candidate.fasting == false))
                }
            }

            if candidate.editing {
                VStack(alignment: .leading, spacing: 10) {
                    Text(isManual ? "Type the value from your sheet" : "Correct the value")
                        .font(NoopHTMLFont.sans(10, weight: .semibold))
                        .noopCapsTracking(1.2)
                        .textCase(String.noopHasCaps ? .uppercase : nil)
                        .foregroundStyle(Color(hex: 0xF3C888))
                    HStack(spacing: 8) {
                        TextField(
                            isManual ? "e.g. \(candidate.example ?? "")" : candidate.value,
                            text: $candidate.draftValue
                        )
                        .keyboardType(.decimalPad)
                        .focused($fieldFocused)
                        // "Type it in" opens the field ready to type; a second tap was needed.
                        .onAppear { fieldFocused = true }
                        Text(candidate.unit.noopLocalized)
                            .font(NoopHTMLFont.sans(12))
                            .foregroundStyle(NoopQuietInk())
                    }
                    Text(editNote.noopLocalized)
                        .font(NoopHTMLFont.sans(11))
                        .foregroundStyle(NoopQuietInk())
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                    if let error { Text(error.noopLocalized).font(NoopHTMLFont.sans(11)).foregroundStyle(NoopHTMLColor.red) }
                    HStack(spacing: 7) {
                        Button("Use this value", action: saveCorrection)
                            .buttonStyle(NoopOCRActionStyle(primary: true, enabled: hasDraftValue))
                            .disabled(!hasDraftValue)
                        Button("Cancel") { candidate.editing = false }.buttonStyle(NoopOCRActionStyle())
                    }
                }
                .textFieldStyle(NoopOCRTextFieldStyle())
                .padding(.horizontal, 13)
                .padding(.vertical, 12)
                .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous)
                        .stroke(Color(hex: 0xF2B45C).opacity(0.32), lineWidth: 0.5)
                )
            } else if candidate.status == .pending {
                if isManual {
                    HStack(spacing: 7) {
                        Button("Type it in", action: beginEditing)
                            .buttonStyle(NoopOCRActionStyle(primary: true))
                            .frame(maxWidth: .infinity)
                        Button("Leave it out") { candidate.status = .discarded }
                            .buttonStyle(NoopOCRActionStyle())
                            .frame(maxWidth: .infinity)
                    }
                } else {
                    GeometryReader { proxy in
                        let unit = max(0, proxy.size.width - 14) / 3.3
                        HStack(spacing: 7) {
                            Button("Confirm") { candidate.status = .confirmed }
                                .buttonStyle(NoopOCRActionStyle(primary: true))
                                .frame(width: unit * 1.3)
                            Button("Fix", action: beginEditing)
                                .buttonStyle(NoopOCRActionStyle())
                                .frame(width: unit)
                            Button("Discard") { candidate.status = .discarded }
                                .buttonStyle(NoopOCRActionStyle())
                                .frame(width: unit)
                        }
                    }
                    .frame(height: 40)
                }
            } else {
                HStack {
                    Text(candidate.status.message(
                        reportDate: reportDate,
                        isManual: isManual,
                        value: candidate.shownValue,
                        unit: candidate.unit
                    ))
                        .font(NoopHTMLFont.sans(12))
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                    Spacer()
                    Button("Undo") { candidate.status = .pending }
                        .font(NoopHTMLFont.sans(11.5, weight: .semibold))
                        .foregroundStyle(Color(hex: 0xF6DCB4))
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.09), lineWidth: 0.5))
            }
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .padding(.top, 15)
        .padding(.bottom, 16)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous)
                .stroke(candidate.lowConfidence && !isManual ? Color(hex: 0xF3C888).opacity(0.34) : Color.white.opacity(0.07), lineWidth: 0.5)
        )
    }

    private var hasDraftValue: Bool {
        !candidate.draftValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var editNote: String {
        if isManual {
            return "Nothing is filled in for you and there is no page to check it against, so the row is stored as entered rather than read. Leave it out and nothing is stored."
        }
        let read = candidate.readToken ?? (candidate.raw.isEmpty ? candidate.value : candidate.raw)
        return String(localized: "Read as “\(read)”. What you type replaces it, and the row is stored as corrected — not as read.")
    }
}
