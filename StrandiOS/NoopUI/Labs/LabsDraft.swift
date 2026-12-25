import SwiftUI
import UIKit
import PhotosUI
import PDFKit
import UniformTypeIdentifiers
import StrandImport
import StrandDesign
import WhoopStore

@MainActor
@Observable
final class NoopLabReviewDraft {
    enum Origin: Equatable {
        case photo
        case manual
    }

    enum ReadState: Equatable {
        case empty
        /// Svea's model could read it, but the person has not yet said the photo may leave the phone.
        case askingConsent
        case reading
        case read
        case nothingLegible
    }

    var image: UIImage?
    /// Every page of the report, in order; `image` is the first.
    var pages: [UIImage] = []
    var filename = ""
    var reportDay: String?
    var state: ReadState = .empty
    var candidates: [NoopOCRCandidate] = []
    var origin: Origin?
    /// The provider that read the page, or nil when the phone read it.
    var readBy: AIProvider?
    /// The AI was asked and could not read the page, so the phone read it instead.
    var aiFellBack = false
    /// Results left out because the report does not say whether they are blood or urine.
    var leftOut = 0
    /// The provider reading the page right now.
    var readingWith: AIProvider?
    /// The provider the consent question is about.
    var consentProvider: AIProvider?
    @ObservationIgnored private var pendingPages: [Data] = []
    /// Text a PDF carries for each page, when it has any: read directly, so Greek and small print need no OCR.
    @ObservationIgnored private var pdfText: [String?] = []

    @ObservationIgnored private var generation = UUID()

    var isManual: Bool { origin == .manual }

    func begin(_ photo: NoopPickedLabPhoto) -> Bool { begin([photo]) }

    // MARK: Reading in the background (27 Nov 2026)
    //
    // A report reads while the person goes on with anything else; its pages are kept on disk until it is
    // saved or dropped, so closing the app mid-read loses nothing and the read starts again next launch.

    /// When the read started, for "added 12 seconds ago".
    var startedAt: Date?

    static var pendingFolder: URL {
        URL.applicationSupportDirectory.appending(path: "LabPending", directoryHint: .isDirectory)
    }

    private static func keepPending(_ photos: [NoopPickedLabPhoto]) {
        let fm = FileManager.default
        try? fm.removeItem(at: pendingFolder)
        try? fm.createDirectory(at: pendingFolder, withIntermediateDirectories: true)
        for (i, p) in photos.enumerated() {
            try? p.data.write(to: pendingFolder.appending(path: String(format: "%02d.jpg", i)), options: .completeFileProtection)
        }
        try? (photos.first?.filename ?? "").write(to: pendingFolder.appending(path: "name.txt"), atomically: true, encoding: .utf8)
    }

    private static func dropPending() { try? FileManager.default.removeItem(at: pendingFolder) }

    /// A read left unfinished when the app closed: start it again. True when there was one.
    @discardableResult
    func resumePending() async -> Bool {
        guard origin == nil else { return false }
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(at: Self.pendingFolder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "jpg" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        let datas = files.compactMap { try? Data(contentsOf: $0) }
        guard !datas.isEmpty else { return false }
        let name = (try? String(contentsOf: Self.pendingFolder.appending(path: "name.txt"), encoding: .utf8)) ?? ""
        guard begin(datas.map { NoopPickedLabPhoto(data: $0, filename: name) }) else { return false }
        await read(datas)
        return true
    }

    /// Starts a read of one report from its pages, in the order given.
    func begin(_ photos: [NoopPickedLabPhoto]) -> Bool {
        let images = photos.compactMap { UIImage(data: $0.data) }
        guard !images.isEmpty else { return false }
        generation = UUID()
        pages = images
        image = images[0]
        pdfText = []
        origin = .photo
        startedAt = Date()
        Self.keepPending(photos)
        let first = photos[0].filename.trimmingCharacters(in: .whitespacesAndNewlines)
        filename = images.count == 1 ? first : String(localized: "\(images.count) pages")
        reportDay = nil
        candidates = []
        leftOut = 0
        state = .reading
        return true
    }

    /// Starts a read of a PDF: each page drawn as an image to keep, and its text when the PDF has some.
    func begin(pdf: PDFDocument, filename: String) -> [Data]? {
        var images: [UIImage] = []
        var texts: [String?] = []
        for index in 0..<min(pdf.pageCount, 20) {
            guard let page = pdf.page(at: index) else { continue }
            let box = page.bounds(for: .mediaBox)
            let scale = 2000 / max(box.width, box.height, 1)
            images.append(page.thumbnail(of: CGSize(width: box.width * scale, height: box.height * scale), for: .mediaBox))
            let text = page.string?.trimmingCharacters(in: .whitespacesAndNewlines)
            texts.append(text?.isEmpty == false ? text : nil)
        }
        let datas = images.compactMap { $0.jpegData(compressionQuality: 0.85) }
        guard !datas.isEmpty, begin(datas.map { NoopPickedLabPhoto(data: $0, filename: filename) }) else { return nil }
        self.filename = filename
        pdfText = texts
        return datas
    }

    /// Starts the honest no-photo route. Every field is empty; the examples live only in each
    /// text field's placeholder and can therefore never be mistaken for a result or saved.
    func beginManual(at date: Date = Date()) {
        generation = UUID()
        image = nil
        origin = .manual
        pages = []
        filename = ""
        reportDay = Self.manualDayFormatter.string(from: date)
        candidates = NoopOCRCandidate.manualFields
        leftOut = 0
        state = .read
    }

    /// Reads the photo: with Svea's model when one that sees is on (asking first, once per provider),
    /// else on the phone.
    func read(_ data: Data) async { await read([data]) }

    /// Reads every page: a PDF's own text first, then Svea's model when one that sees is on (asking
    /// first, once per provider), else the phone.
    func read(_ data: [Data]) async {
        readBy = nil
        aiFellBack = false
        if !pdfText.isEmpty, pdfText.allSatisfy({ $0 != nil }), readPDFText() { return }
        if let provider = NoopLabAI.provider {
            guard NoopLabAI.hasConsent(provider) else {
                pendingPages = data
                consentProvider = provider
                state = .askingConsent
                return
            }
            await readWithAI(data, provider: provider)
            return
        }
        await readOnPhone(data)
    }

    /// The answer to the consent question: send it to the model, or read it on the phone this time.
    func answerConsent(send: Bool) async {
        guard !pendingPages.isEmpty, let provider = consentProvider else { return }
        let data = pendingPages
        pendingPages = []
        consentProvider = nil
        state = .reading
        if send {
            NoopLabAI.giveConsent(provider)
            await readWithAI(data, provider: provider)
        } else {
            await readOnPhone(data)
        }
    }

    private func readWithAI(_ data: [Data], provider: AIProvider) async {
        let activeGeneration = generation
        state = .reading
        readingWith = provider
        var found: [NoopOCRCandidate] = []
        var day: String?
        var leftOut = 0
        for (page, pageData) in data.enumerated() {
            guard let read = await NoopLabAI.read(pageData), activeGeneration == generation else { continue }
            day = day ?? read.day
            let result = LabReportReader.readPage(rows: read.rows, specimens: read.specimens)
            leftOut += result.leftOut
            found += result.results.map { row in
                var candidate = NoopOCRCandidate(
                    id: "ai-\(page)-\(row.rowIndex)-\(row.markerKey)",
                    markerKey: row.markerKey,
                    category: row.category,
                    name: Self.name(row.displayName, urine: row.inUrineSection),
                    value: row.valueText,
                    unit: row.unit,
                    raw: read.rows[row.rowIndex],
                    confidence: row.match == .printed ? "new marker" : "clear read",
                    lowConfidence: row.match == .printed,
                    sourceRect: nil
                )
                candidate.referenceText = row.referenceText
                candidate.asksFasting = row.asksFasting
                candidate.page = page
                return candidate
            }
            found += Self.words(result.words, rows: read.rows, page: page, prefix: "ai")
        }
        readingWith = nil
        guard activeGeneration == generation else { return }
        guard !found.isEmpty else {
            aiFellBack = true
            await readOnPhone(data)
            return
        }
        readBy = provider
        self.leftOut = leftOut
        reportDay = day
        candidates = Self.firstOfEach(found)
        state = .read
    }

    private func readOnPhone(_ data: [Data]) async {
        let activeGeneration = generation
        state = .reading
        var found: [NoopOCRCandidate] = []
        var day: String?
        var leftOut = 0
        var specimen = LabSpecimen.blood
        for (page, pageData) in data.enumerated() {
            guard let lines = try? await LabReportImageTextExtractor.observations(from: pageData) else {
                // The page that could not be read may have started a urine section.
                specimen = .unclear
                continue
            }
            guard activeGeneration == generation else { return }
            day = day ?? Self.reportDay(in: lines.map(\.text))
            let read = Self.candidates(from: lines, startingIn: specimen)
            leftOut += read.leftOut
            specimen = read.nextPage
            found += read.candidates.map { candidate in
                var candidate = candidate
                candidate.page = page
                return candidate
            }
        }
        guard activeGeneration == generation else { return }
        self.leftOut = leftOut
        reportDay = day
        candidates = Self.firstOfEach(found)
        state = candidates.isEmpty ? .nothingLegible : .read
    }

    /// A PDF that carries its text is read from it directly. False when the text gave no results.
    private func readPDFText() -> Bool {
        var found: [NoopOCRCandidate] = []
        var day: String?
        var leftOut = 0
        var specimen = LabSpecimen.blood
        for (page, text) in pdfText.enumerated() {
            guard let text else { continue }
            let rows = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            day = day ?? Self.reportDay(in: rows)
            let result = LabReportReader.readPage(rows: rows, startingIn: specimen)
            leftOut += result.leftOut
            specimen = result.nextPage
            found += result.results.map { row in
                var candidate = NoopOCRCandidate(
                    id: "pdf-\(page)-\(row.rowIndex)-\(row.markerKey)",
                    markerKey: row.markerKey,
                    category: row.category,
                    name: Self.name(row.displayName, urine: row.inUrineSection),
                    value: row.valueText,
                    unit: row.unit,
                    raw: rows[row.rowIndex],
                    confidence: row.match == .name ? "clear read" : (row.match == .range ? "matched by its range" : "new marker"),
                    lowConfidence: row.match != .name,
                    sourceRect: nil
                )
                candidate.referenceText = row.referenceText
                candidate.asksFasting = row.asksFasting
                candidate.page = page
                return candidate
            }
            found += Self.words(result.words, rows: rows, page: page, prefix: "pdf")
        }
        guard !found.isEmpty else { return false }
        self.leftOut = leftOut
        reportDay = day
        candidates = Self.firstOfEach(found)
        state = .read
        return true
    }

    /// A result read under a urine heading says so in its name.
    private static func name(_ printed: String, urine: Bool) -> String {
        urine ? String(localized: "\(printed) (urine)") : printed
    }

    /// Rows whose result is a word, as candidates kept as text.
    private static func words(_ words: [LabWordResult], rows: [String], page: Int, prefix: String) -> [NoopOCRCandidate] {
        words.map { word in
            var candidate = NoopOCRCandidate(
                id: "\(prefix)-\(page)-\(word.rowIndex)-\(word.markerKey)",
                markerKey: word.markerKey,
                category: .other,
                name: name(word.displayName, urine: word.inUrineSection),
                value: word.word,
                unit: "",
                raw: rows[word.rowIndex],
                confidence: "result in words",
                lowConfidence: false,
                sourceRect: nil
            )
            candidate.referenceText = word.referenceText
            candidate.page = page
            candidate.isWord = true
            return candidate
        }
    }

    /// A marker printed on two pages (a summary page, a repeat) is kept once, as first read.
    private static func firstOfEach(_ candidates: [NoopOCRCandidate]) -> [NoopOCRCandidate] {
        var seen = Set<String>()
        return candidates.filter { seen.insert($0.markerKey).inserted }
    }

    func scrub() {
        Self.dropPending()
        startedAt = nil
        generation = UUID()
        readBy = nil
        aiFellBack = false
        consentProvider = nil
        pendingPages = []
        pdfText = []
        image = nil
        pages = []
        origin = nil
        filename = ""
        reportDay = nil
        candidates = []
        leftOut = 0
        state = .empty
    }

    var captionDate: String? {
        guard let reportDay, let date = Self.dayFormatter.date(from: reportDay) else { return nil }
        return Self.captionFormatter.string(from: date)
    }

    /// Rebuilds the report's table rows from where each line sat, then reads marker, value, unit and
    /// the laboratory's range from every row (`LabReportReader`). A row matched only by its range, or
    /// kept under its printed name, is marked to check.
    private static func candidates(
        from lines: [LabReportImageTextExtractor.RecognizedLine], startingIn specimen: LabSpecimen
    ) -> (candidates: [NoopOCRCandidate], leftOut: Int, nextPage: LabSpecimen) {
        let textLines = lines.map {
            LabTextLine(text: $0.text, minX: $0.boundingBox.minX, minY: $0.boundingBox.minY, maxY: $0.boundingBox.maxY)
        }
        let rows = LabReportReader.groupedRows(from: textLines)
        let read = LabReportReader.readPage(rows: rows.map(\.text), startingIn: specimen)
        let words = Self.words(read.words, rows: rows.map(\.text), page: 0, prefix: "ocr")
        let numeric = read.results.map { found -> NoopOCRCandidate in
            let cells = rows[found.rowIndex].lines.map { lines[$0] }
            // The strip shows the cell the value was printed in, falling back to the whole row.
            let valueCell = cells.first { $0.text.contains(found.valueText) }
            let box = valueCell?.boundingBox ?? cells.map(\.boundingBox).reduce(CGRect.null) { $0.union($1) }
            let topLeftRect = CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
            let unclear = cells.contains { $0.confidence < 0.75 }
            let label: String
            switch found.match {
            case .name: label = unclear ? "check this" : "clear read"
            case .range: label = "matched by its range"
            case .printed: label = "new marker"
            }
            var candidate = NoopOCRCandidate(
                id: "\(found.rowIndex)-\(found.markerKey)",
                markerKey: found.markerKey,
                category: found.category,
                name: name(found.displayName, urine: found.inUrineSection),
                value: found.valueText,
                unit: found.unit,
                raw: rows[found.rowIndex].text,
                confidence: label,
                lowConfidence: unclear || found.match != .name,
                sourceRect: topLeftRect
            )
            candidate.referenceText = found.referenceText
            candidate.asksFasting = found.asksFasting
            return candidate
        }
        return (numeric + words, read.leftOut, read.nextPage)
    }

    private static func reportDay(in lines: [String]) -> String? {
        let text = lines.joined(separator: " ")
        let patterns = [
            "(?i)\\b[0-3]?[0-9]\\s+(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:tember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\\s+(?:19|20)[0-9]{2}\\b",
            "\\b(?:19|20)[0-9]{2}-[01][0-9]-[0-3][0-9]\\b",
            // 23/11/2026, 23.11.2026, 23-11-2026: day first, as most of the world prints it.
            "\\b[0-3]?[0-9][/.-][01]?[0-9][/.-](?:19|20)[0-9]{2}\\b"
        ]
        for pattern in patterns {
            guard let range = text.range(of: pattern, options: .regularExpression) else { continue }
            let token = String(text[range])
            if let day = numericDay(token) { return day }
            for formatter in reportDateFormatters {
                if let date = formatter.date(from: token) { return dayFormatter.string(from: date) }
            }
        }
        return nil
    }

    /// "23/11/2026" → "2026-11-23". Day first, unless the first number cannot be a day's month
    /// partner (13 or more in second place means the report is month first).
    private static func numericDay(_ token: String) -> String? {
        let parts = token.split(whereSeparator: { "/.-".contains($0) }).compactMap { Int($0) }
        guard parts.count == 3, parts[2] >= 1900 else { return nil }
        var (day, month) = (parts[0], parts[1])
        if month > 12, day <= 12 { swap(&day, &month) }
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        var components = DateComponents()
        components.year = parts[2]; components.month = month; components.day = day
        guard let date = Calendar(identifier: .gregorian).date(from: components),
              Calendar(identifier: .gregorian).component(.day, from: date) == day else { return nil }
        return String(format: "%04d-%02d-%02d", parts[2], month, day)
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        return formatter
    }()

    private static let manualDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let captionFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = AppClock.activeLocale
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.setLocalizedDateFormatFromTemplate("d MMMM")
        return formatter
    }()

    private static let reportDateFormatters: [DateFormatter] = ["d MMMM yyyy", "d MMM yyyy", "yyyy-MM-dd"].map { format in
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = format
        formatter.isLenient = false
        return formatter
    }
}

// MARK: - Report pages

/// The original pages of each report, kept on this phone beside the readings they gave.
/// One folder per report inside its date's folder ("yyyy-MM-dd/<id>"), one JPEG per page, and the ids of its own
/// results, so two reports of one date keep their own pages, note and results (`LabReportFolders`).
enum NoopLabReports {
    struct Report: Identifiable, Equatable {
        let day: String
        /// Its own folder: an id, or `legacy` for a date's pages kept before 12.3.1.
        let folder: String
        let pages: [URL]
        /// What the person called a report with no table of results (an X-ray, an ECG).
        var info: Info? = nil
        /// The ids of its own results; nil for a `legacy` report, which owns its date's results no other lists.
        var markers: [String]? = nil
        var id: String { "\(day)/\(folder)" }
    }

    /// Which report owns a result, from the reports Labs already loaded: the one that lists it, else its date's
    /// `legacy` report. Built once per load and read for every marker, so no marker scans the folders.
    struct Owners {
        private var listed: [String: Report] = [:]
        private var legacy: [String: Report] = [:]

        init(_ reports: [Report]) {
            for report in reports {
                if let markers = report.markers {
                    for id in markers { listed[id] = report }
                } else if legacy[report.day] == nil {
                    legacy[report.day] = report
                }
            }
        }

        func report(id: String, day: String) -> Report? { listed[id] ?? legacy[day] }
    }

    /// A document report's kind, title and note, kept beside its pages as `info.json`.
    struct Info: Codable, Equatable {
        var kind: String
        var title: String
        var note: String
    }

    static let kinds = ["Imaging", "ECG", "DEXA scan", "Other"]

    /// A new report's folder name.
    static func newFolder() -> String { UUID().uuidString }

    private static func reportFolder(day: String, report: String) -> URL {
        root.appending(path: day, directoryHint: .isDirectory).appending(path: report, directoryHint: .isDirectory)
    }

    /// A name the person gave a report (Rename), kept apart from a document's info so a blood report stays one.
    /// Keyed by report; a `legacy` report keeps the key of its date, which names given before 12.3.1 used.
    private static let titlesKey = "labs.reportTitles"
    private static func titleKey(day: String, folder: String) -> String {
        folder == LabReportFolders.legacyId ? day : "\(day)/\(folder)"
    }
    static func setTitle(_ title: String, report: Report) {
        var all = UserDefaults.standard.dictionary(forKey: titlesKey) as? [String: String] ?? [:]
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        all[titleKey(day: report.day, folder: report.folder)] = trimmed.isEmpty ? nil : trimmed
        UserDefaults.standard.set(all, forKey: titlesKey)
    }
    static func displayTitle(_ report: Report) -> String {
        (UserDefaults.standard.dictionary(forKey: titlesKey) as? [String: String])?[titleKey(day: report.day, folder: report.folder)]
            ?? report.info?.title ?? title(report.day)
    }

    static func saveInfo(_ info: Info, day: String, report: String) throws {
        let folder = reportFolder(day: day, report: report)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(info).write(to: folder.appending(path: "info.json"), options: [.atomic, .completeFileProtection])
    }

    /// The ids of the results a report holds (none for a document report).
    static func saveMarkers(_ ids: [String], day: String, report: String) throws {
        let folder = reportFolder(day: day, report: report)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(ids).write(to: folder.appending(path: LabReportFolders.markersFile),
                                            options: [.atomic, .completeFileProtection])
    }

    static var root: URL {
        URL.applicationSupportDirectory.appending(path: "LabReports", directoryHint: .isDirectory)
    }

    static func savePage(_ image: UIImage, day: String, report: String) throws {
        guard let data = image.jpegData(compressionQuality: 0.85) else { return }
        let fm = FileManager.default
        let folder = reportFolder(day: day, report: report)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var stamp = Int(Date().timeIntervalSince1970 * 1000)
        while fm.fileExists(atPath: folder.appending(path: "\(stamp).jpg").path(percentEncoded: false)) { stamp += 1 }
        let name = "\(stamp).jpg"
        try data.write(to: folder.appending(path: name), options: [.atomic, .completeFileProtection])
    }

    /// "23 November 2026", from the folder's day key.
    static func title(_ day: String) -> String {
        guard let date = dayKey.date(from: day) else { return day }
        return display.string(from: date)
    }

    private static let dayKey: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let display: DateFormatter = {
        let f = DateFormatter()
        f.locale = AppClock.activeLocale
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.setLocalizedDateFormatFromTemplate("d MMMM yyyy")
        return f
    }()

    /// The results a report holds: the ones it lists, or for a `legacy` report its date's results that no other
    /// report of that date lists.
    static func rows(of report: Report, store: WhoopStore) async throws -> [LabMarkerRow] {
        var rows: [LabMarkerRow] = []
        for category in [LabMarkerCategory.bloodPanel, .other] {
            // Every device's own rows, so deleting or re-dating a report reaches each one it holds: read as the Lab
            // Book reads them, a result saved under two devices kept its second row and came back.
            rows += try await store.labMarkerRows(category: category.rawValue)
        }
        let claimed = report.markers == nil
            ? LabReportFolders.claimed(dayFolder: root.appending(path: report.day, directoryHint: .isDirectory), except: report.folder)
            : []
        return LabReportFolders.owned(rows, day: report.day, markers: report.markers, claimed: claimed)
    }

    /// Deletes a report: its own results and its pages. Another report of the same date keeps its own.
    static func delete(_ report: Report, store: WhoopStore) async throws {
        for row in try await rows(of: report, store: store) {
            try await store.deleteLabMarker(id: row.id)
        }
        try? FileManager.default.removeItem(at: reportFolder(day: report.day, report: report.folder))
        removeIfEmpty(day: report.day)
    }

    /// Re-dates a report: its own results and its folder move to `newDay`, with a name given with Rename.
    static func move(_ report: Report, to newDay: String, store: WhoopStore) async throws {
        guard newDay != report.day else { return }
        let old = try await rows(of: report, store: store)
        let epoch = LabBookFormat.noonEpoch(newDay)
        let moved = old.map { row in
            var row = row
            row.id = "\(row.markerKey)-\(epoch)-\(UUID().uuidString.prefix(8))"
            row.day = newDay
            row.takenAt = epoch
            return row
        }
        try await store.upsertLabMarkers(moved)
        for row in old { try await store.deleteLabMarker(id: row.id) }
        // A `legacy` report gets an id of its own: on its new date it lists the results it took along.
        let fm = FileManager.default
        var name = report.folder
        if name == LabReportFolders.legacyId || fm.fileExists(atPath: reportFolder(day: newDay, report: name).path(percentEncoded: false)) {
            name = newFolder()
        }
        try? fm.createDirectory(at: root.appending(path: newDay, directoryHint: .isDirectory), withIntermediateDirectories: true)
        try? fm.moveItem(at: reportFolder(day: report.day, report: report.folder), to: reportFolder(day: newDay, report: name))
        try? saveMarkers(moved.map(\.id), day: newDay, report: name)
        removeIfEmpty(day: report.day)
        var titles = UserDefaults.standard.dictionary(forKey: titlesKey) as? [String: String] ?? [:]
        if let title = titles.removeValue(forKey: titleKey(day: report.day, folder: report.folder)) {
            titles[titleKey(day: newDay, folder: name)] = title
            UserDefaults.standard.set(titles, forKey: titlesKey)
        }
    }

    /// Removes one page, and its report's folder once no page is left. A report that lists results keeps its
    /// folder, so its results stay its own and never pass to the date's `legacy` report.
    static func deletePage(_ page: URL) {
        let fm = FileManager.default
        try? fm.removeItem(at: page)
        let folder = page.deletingLastPathComponent()
        if LabReportFolders.markers(in: folder)?.isEmpty == false { return }
        if !((try? fm.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []).contains(where: { $0.hasSuffix(".jpg") }) {
            try? fm.removeItem(at: folder)
            removeIfEmpty(day: folder.deletingLastPathComponent().lastPathComponent)
        }
    }

    /// A date's folder goes once its last report has.
    private static func removeIfEmpty(day: String) {
        let folder = root.appending(path: day, directoryHint: .isDirectory)
        if ((try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []).isEmpty {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// Newest report first; pages in the order they were added.
    /// Results typed in by hand have no pages; this file keeps their report listed, so it can be
    /// edited, renamed, re-dated or deleted like a photographed one.
    private static let typedMarker = "typed"
    static func markTyped(day: String, report: String) {
        let folder = reportFolder(day: day, report: report)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: folder.appending(path: typedMarker).path(percentEncoded: false), contents: nil)
    }

    /// Pages kept before 12.3.1, one folder per date, move into their date's `legacy` report once per launch, off
    /// the main actor. Until the move has ended `all()` lists nothing, so no screen reads a folder half moved.
    nonisolated(unsafe) private static var migrated = false
    @MainActor private static var migration: Task<Bool, Never>?

    /// Waits for the move. A failed one (a full disk) is tried again on the next call; the files it did not move
    /// stay where they were.
    @MainActor static func ready() async {
        if migrated { return }
        let task = migration ?? Task.detached(priority: .userInitiated) { (try? LabReportFolders.migrate(root: root)) != nil }
        migration = task
        if await task.value { migrated = true } else { migration = nil }
    }

    static func all() -> [Report] {
        guard migrated else {
            Task { @MainActor in await ready() }
            return []
        }
        let fm = FileManager.default
        let days = (try? fm.contentsOfDirectory(atPath: root.path(percentEncoded: false))) ?? []
        return days.sorted(by: >).flatMap { day -> [Report] in
            let dayFolder = root.appending(path: day, directoryHint: .isDirectory)
            let reports = ((try? fm.contentsOfDirectory(at: dayFolder, includingPropertiesForKeys: [.creationDateKey])) ?? [])
                .filter { LabReportFolders.isReportFolder($0.lastPathComponent) }
            return reports.compactMap { folder -> (Date, Report)? in
                let pages = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                    .filter { $0.pathExtension == "jpg" }
                    .sorted { $0.lastPathComponent < $1.lastPathComponent }
                let info = (try? Data(contentsOf: folder.appending(path: "info.json"))).flatMap { try? JSONDecoder().decode(Info.self, from: $0) }
                let typed = fm.fileExists(atPath: folder.appending(path: typedMarker).path(percentEncoded: false))
                let markers = LabReportFolders.markers(in: folder)
                // A report that lists results stays listed after its last page goes.
                guard !pages.isEmpty || typed || markers?.isEmpty == false else { return nil }
                let made = (try? folder.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
                return (made, Report(day: day, folder: folder.lastPathComponent, pages: pages, info: info,
                                     markers: markers))
            }
            .sorted { $0.0 > $1.0 }
            .map(\.1)
        }
    }
}

extension Notification.Name {
    /// Lab results or reports were saved; Biomarkers reloads.
    static let noopLabsChanged = Notification.Name("noop.labs.changed")
}
