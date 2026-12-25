#if os(iOS)
import StrandAnalytics
import StrandImport
import StrandDesign
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications
import WhoopStore

struct NoopDataScreen: View {
    @AppStorage(SveaBackupBundle.optInKey) private var includeSvea = false
    @AppStorage(BackupProgressPhotos.optInKey) private var includeProgressPhotos = false
    @AppStorage(BackupLabReports.optInKey) private var includeLabReports = BackupLabReports.includedByDefault
    @AppStorage(BackupScaleKeys.optInKey) private var includeScaleKeys = true
    var navigation: NoopNavigation
    @Environment(AppModel.self) private var model
    @Environment(Repository.self) private var repo
    private let flow = NoopDataFlow.shared
    @State private var connectedServices: Set<String> = ["Apple Health"]
    @State private var autoBackupOn = FolderBackup.autoEnabled
    @State private var keepCount = FolderBackup.keepCount
    @State private var folderLabel = FolderBackup.folderLabel()
    @State private var folderBusy = false
    @State private var catalogOpen = false

    private static let blush = Color(hex: 0xE08A9B)
    private static let blushLight = Color(hex: 0xF6D3DA)
    private static let blushInk = Color(hex: 0x201013)
    /// rgb(139,149,143) — the handoff's sub-copy and section-label grey inside the phone.
    private static let dim = Color(hex: 0x8B958F)

    var body: some View {
        Group {
            switch navigation.route {
            case .importHistory: importScreen
            case .reading: reading
            case .imported: imported
            case .rejected: rejected
            case .backup: backupScreen
            // `.data` (What Aura records) opens Your data in navigation and never reaches this page.
            default: EmptyView()
            }
        }
        .noopPageTopics()
        .task(id: repo.refreshSeq) {
            await flow.loadStored(repo: repo)
        }
        .sheet(isPresented: $catalogOpen) {
            NoopImportCatalogSheet()
                .noopSheet([.medium, .large])
                // Outside the sheet style, so its glass takes Your data's colour too.
                .noopPageAccent(.yourData)
        }
        // `--noop-auto-shots` only: the walk opens and closes the sheet by name.
        .onReceive(NoopAutoScroll.shotSheets) { catalogOpen = $0 == "import-catalog" }
        .alert(flow.notice?.title ?? "", isPresented: Binding(
            get: { flow.notice != nil },
            set: { if !$0 { flow.notice = nil } }
        )) {
            if flow.noticeOffersStorage {
                Button("Open Storage") { flow.notice = nil; navigation.enter(.storage, from: .settingsData) }
            }
            Button("OK") { flow.notice = nil }
        } message: {
            Text(flow.notice?.message ?? "")
        }
        .alert(flow.restoreAsks ? "Add this backup, or replace?" : flow.restoreMerges ? "Add this history?" : "Replace everything on this phone?",
               isPresented: Binding(get: { flow.confirmRestore != nil }, set: { if !$0 { flow.confirmRestore = nil } })) {
            if flow.restoreAsks {
                Button("Add to what is here") { flow.restoreChosen(merge: true) }
                Button("Replace everything", role: .destructive) { flow.restoreChosen(merge: false) }
            } else if flow.restoreMerges {
                Button("Add") { flow.restoreConfirmed() }
            } else {
                Button("Restore", role: .destructive) { flow.restoreConfirmed() }
            }
            Button("Cancel", role: .cancel) { flow.dropPendingRestore() }
        } message: {
            Text(flow.confirmRestore ?? "")
        }
        .alert("This backup is larger than usual", isPresented: Binding(
            get: { flow.oversizeRestore != nil },
            set: { if !$0 { flow.oversizeRestore = nil } }
        )) {
            Button("Restore anyway") { flow.restoreOversizeBackup() }
            Button("Cancel", role: .cancel) { flow.dropOversizeBackup() }
        } message: {
            Text(flow.oversizeRestore ?? "")
        }
    }

    // MARK: 1 · The door in, and 5 · the door out

    private var importScreen: some View {
        NoopScreen(topInset: 56, columns: true) {
            // A split window (the iPhone Duo open): the way in and what is stored before the fold, kept in view, the
            // brands and what Aura reads after it. With the whole hub before the fold, its list outran the other
            // side, which scrolled away and sat empty (Duo review, 17 Dec 2026).
            NoopSplitSwitch {
                NoopSpreadStack(spacing: 0) {
                    importBack
                    NoopImportHub(part: .wayIn)
                    storedSection
                } content: {
                    NoopImportHub(part: .brands)
                    readsSection
                    scoresNote
                }
            } single: {
                VStack(alignment: .leading, spacing: 0) {
                    importBack
                    NoopImportHub()
                    storedSection
                    readsSection
                    scoresNote
                }
            }
        }
    }

    private var importBack: some View {
        NoopBackHeader(label: "Your data") { navigation.back(or: .settingsData) }
            .padding(.horizontal, -2)
            .padding(.bottom, 3)
    }

    private var storedSection: some View {
        section("Stored on this phone") {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    figure(storedDays, "days")
                    figure(storedSleeps, "sleeps")
                    Spacer(minLength: 0)
                }
                Text(storedSpan.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .monospacedDigit()
                    .foregroundStyle(NoopQuietInk())
            }
            .padding(.vertical, 15)
            .padding(.horizontal, NoopSpace.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .noopPageCard()
        }
        .padding(.top, 18)
    }

    private var readsSection: some View {
        section(
            "What it can read",
            note: "A renamed or re-zipped export still routes correctly — it is read by content, not by filename."
        ) {
            Button { catalogOpen = true } label: {
                rowsCard([
                    RowModel(title: "Wearable exports",
                             note: "Every app in the list above",
                             trailing: .chevron, padding: 13),
                    RowModel(title: "Single files",
                             note: "Workouts, nutrition, lab markers, lifting",
                             trailing: .chevron, padding: 13)
                ])
            }
            .buttonStyle(NoopHTMLPressStyle())
        }
        .padding(.top, 18)
    }

    private var scoresNote: some View {
        Text("Your scores stay yours. Aura recomputes Rest, Recovery and Strain from the raw heart rate, variability and sleep it finds. A brand’s own score is kept for reference and never shown as one of yours — so your numbers here will not match your old app’s.")
            .font(NoopHTMLFont.sans(NoopType.caption))
            .foregroundStyle(Self.dim)
            .lineSpacing(3.5)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 16)
    }

    /// One drop target, drawn in the screen's own hue so it reads as the way in rather than as
    /// another card. Radius 28 and a full-weight border are the handoff's — this is the only
    /// panel on the surface that is not the standard 22/0.5 card.
    private var storedDays: String {
        return flow.stored.map { NoopDataFormat.count($0.days) } ?? "\u{2014}"
    }

    private var storedSleeps: String {
        return flow.stored.map { NoopDataFormat.count($0.sleeps) } ?? "\u{2014}"
    }

    private var storedSpan: String {
        if flow.storedUnavailable { return "The record on this phone could not be opened" }
        guard let stored = flow.stored else { return "Counting what is stored\u{2026}" }
        guard let first = stored.first.flatMap(NoopDataFormat.day),
              let last = stored.last.flatMap(NoopDataFormat.day) else { return "Nothing stored yet" }
        return "\(first) \u{2014} \(last)"
    }

    private func figure(_ value: String, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(value.noopLocalized)
                .font(NoopHTMLFont.outfit200(26))
                .tracking(-0.78)
                .monospacedDigit()
                .foregroundStyle(NoopHTMLColor.ink)
            Text(unit.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.caption))
                .foregroundStyle(NoopHTMLColor.copy)
        }
    }

    // MARK: 5 · The door out

    /// Nothing backed up, or the newest backup over a week old: the hero turns warm, the one place on the page
    /// where a missed backup shows.
    private var backupStale: Bool {
        let last = Self.lastBackupMs
        return last == 0 || Date().timeIntervalSince1970 * 1000 - Double(last) > 7 * 86_400_000
    }

    /// The page's answer first, after the lab review's pages:
    /// when the last backup was, where it went, and the one thing to do, on a wash of the data pages' blush.
    private var hero: some View {
        let tone = backupStale ? NoopHTMLColor.warm : Self.blush
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    NoopSectionLabel("Last backup", color: tone.opacity(0.85))
                    Text(snapshotAge.noopLocalized)
                        .font(NoopHTMLFont.outfit(NoopType.title1, weight: .light))
                        .tracking(-0.6)
                        .foregroundStyle(NoopHTMLColor.ink)
                        .contentTransition(.opacity)
                    Text(snapshotPlace.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                schedulePill
            }
            HStack(spacing: 8) {
                NoopCanonicalGlyph(name: .clock, size: 13, color: NoopHTMLColor.faint)
                Text(snapshotNext.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(Self.dim)
            }
            .padding(.top, 14)
            NoopActionButton(title: folderBusy || flow.backupBusy ? "Backing up\u{2026}" : "Back up now", systemImage: "arrow.up.doc.fill",
                             enabled: !folderBusy && !flow.backupBusy) {
                if FolderBackup.hasFolder { backUpToFolderNow() } else { flow.exportBackup(repo: repo) }
            }
            .noopPageAccent(NoopAccent(fill: tone, ink: Self.blushInk))
            .padding(.top, 18)
        }
        .modifier(NoopToneCard(tone: tone, strength: 0.2, radius: 24))
    }

    // MARK: What a backup carries

    /// Each the wearer's own choice, and off by default except lab reports: these are personal, and backups get shared.
    /// Each in the colour of the part of Aura it comes from.
    private var sveaBackupSection: some View {
        section("What goes in",
                note: "These are personal, so leave them off if you share your backups. Your API key is never included.",
                noteColor: Self.dim) {
            NoopDiscCard {
                NoopDiscRow(symbol: "sparkles", tint: NoopHTMLColor.night, title: "Svea", detail: "Chats, plans, goals and memories.") {
                    Toggle("Svea", isOn: $includeSvea).labelsHidden().tint(NoopHTMLColor.night)
                }
                NoopDiscDivider()
                NoopDiscRow(symbol: "photo.fill", tint: NoopHTMLColor.blush, title: "Progress photos", detail: "Makes each backup larger, as every photo goes in.") {
                    Toggle("Progress photos", isOn: $includeProgressPhotos).labelsHidden().tint(NoopHTMLColor.blush)
                }
                NoopDiscDivider()
                NoopDiscRow(symbol: "drop.fill", tint: NoopHTMLColor.red, title: "Lab reports", detail: "The photographed pages. Your results are always in.") {
                    Toggle("Lab reports", isOn: $includeLabReports).labelsHidden().tint(NoopHTMLColor.red)
                }
                NoopDiscDivider()
                NoopDiscRow(symbol: "scalemass.fill", tint: NoopHTMLColor.aqua, title: "Scale keys", detail: "So your smart scale works again after a reinstall.") {
                    Toggle("Scale keys", isOn: $includeScaleKeys).labelsHidden().tint(NoopHTMLColor.aqua)
                }
            }
        }
    }

    // MARK: Automatic backup

    /// The daily snapshot to a folder the wearer chooses (Files, iCloud Drive, another cloud's folder), or to
    /// Aura's own folder, keeping the newest few. It runs when Aura opens, at most once a day.
    private var automaticSection: some View {
        let cloud = Color(hex: 0x4FB8E8)
        return section("Automatic backup",
                       note: "A snapshot a day, taken when Aura opens. Choose a place in iCloud Drive so your backups survive a reinstall: Aura makes its backups folder there. Older ones beyond the number kept are removed, oldest first.",
                       noteColor: Self.dim) {
            NoopDiscCard {
                NoopDiscRow(symbol: "calendar.badge.clock", tint: Self.blush, title: "Back up every day",
                          detail: folderLabel == nil ? "Choose a folder first." : "When Aura opens, once a day.") {
                    Toggle("Back up every day", isOn: Binding(get: { autoBackupOn && folderLabel != nil },
                                                              set: { on in autoBackupOn = on; FolderBackup.autoEnabled = on }))
                        .labelsHidden().tint(Self.blush)
                        .disabled(folderLabel == nil)
                }
                .opacity(folderLabel == nil ? 0.6 : 1)
                NoopDiscDivider()
                NoopDiscRow(symbol: "folder.fill", tint: cloud, title: "Folder",
                          detail: FolderBackup.isPhoneOnly ? "On this phone only. Deleting Aura deletes these backups." : (folderLabel ?? "None chosen"),
                          detailColor: FolderBackup.isPhoneOnly ? NoopHTMLColor.warm : folderLabel == nil ? NoopHTMLColor.faint : NoopHTMLColor.copy) {
                    NoopCapsuleAction(title: folderBusy ? "Choosing\u{2026}" : FolderBackup.isPhoneOnly ? "Move to iCloud" : folderLabel == nil ? "Choose" : "Change",
                              tint: cloud, action: chooseFolder)
                        .disabled(folderBusy)
                }
                if FolderBackup.isPhoneOnly {
                    NoopDiscDivider()
                    NoopDiscRow(symbol: "icloud.and.arrow.up", tint: cloud, title: "Save a copy to iCloud Drive",
                              detail: FolderBackup.lastCopy.map { String(localized: "Last copy \(NoopDataFormat.age(sinceMs: Int($0.timeIntervalSince1970 * 1000)))") }
                                ?? "Works when choosing a folder doesn't. Do it every week.") {
                        NoopCapsuleAction(title: "Save", tint: cloud) { flow.exportBackup(repo: repo) }
                            .disabled(flow.backupBusy)
                    }
                }
                if !FolderBackup.useInternalFolder {
                    NoopDiscDivider()
                    NoopDiscRow(symbol: "iphone", tint: NoopHTMLColor.copy, title: "Use Aura's own folder",
                              detail: "Only if choosing a folder doesn't work. These backups are deleted with the app.") {
                        NoopCapsuleAction(title: "Use", tint: NoopHTMLColor.copy) {
                            if FolderBackup.useNoopFolder() != nil { folderLabel = FolderBackup.folderLabel() }
                        }
                    }
                }
                NoopDiscDivider()
                NoopDiscRow(symbol: "square.stack.3d.up.fill", tint: NoopHTMLColor.green, title: String(localized: "backup.keep", defaultValue: "Keep", comment: "How many backups to keep"), detail: nil) {
                    Menu {
                        Picker("Keep", selection: Binding(get: { keepCount }, set: { keepCount = $0; FolderBackup.keepCount = $0 })) {
                            ForEach(FolderBackup.keepOptions, id: \.self) { Text($0 == 1 ? String(localized: "The newest only") : String(localized: "The newest \($0)")).tag($0) }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(keepCount == 1 ? String(localized: "The newest only") : String(localized: "The newest \(keepCount)")).lineLimit(1).minimumScaleFactor(0.8)
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                        }
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.green)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(NoopHTMLColor.green.opacity(0.14), in: Capsule())
                    }
                }
            }
        }
    }

    private func chooseFolder() {
        folderBusy = true
        Task {
            defer { folderBusy = false }
            let wasPhoneOnly = FolderBackup.isPhoneOnly
            if await FolderBackup.pickFolder() != nil {
                folderLabel = FolderBackup.folderLabel()
                if wasPhoneOnly, !FolderBackup.isPhoneOnly {
                    flow.notice = ("Backups moved", String(localized: "Your backups now go to \(folderLabel ?? String(localized: "the folder you chose")), and the ones already made were copied there."))
                }
            } else if FolderBackup.useInternalFolder {
                flow.notice = ("No place chosen",
                               "Pick a place in Files, such as iCloud Drive, and tap Move: Aura puts its backups folder there. Save a copy to iCloud Drive also works.")
            } else {
                flow.notice = ("No place chosen",
                               "Your backups stay where they were. To change it, pick a place in Files and tap Move.")
            }
        }
    }

    private func backUpToFolderNow() {
        folderBusy = true
        Task {
            defer { folderBusy = false }
            flow.notifyFolderBackup(await FolderBackup.backupNow(checkpoint: { await repo.checkpointForBackup() }))
        }
    }

    // MARK: For support

    /// What to send when something looks wrong: the strap log, and the decoded sensor data behind the scores.

    private var backupScreen: some View {
        // A split window (the iPhone Duo open): the last backup before the fold, kept in view, how backups are made
        // and what goes in after it.
        NoopScreen(topInset: 56, columns: true) {
            NoopSpreadStack(spacing: 24) {
                NoopBackHeader(label: "Your data", title: "Backups") { navigation.back(or: .settingsData) }
                    .padding(.horizontal, -2)
                    .padding(.bottom, 3 - 24)
                hero
            } content: {
                automaticSection
                // Saving, restoring, the sleep report and the readable copy live on Your data now, one place for
                // each; this page keeps how backups are made and what goes in them.
                sveaBackupSection
            }
        }
    }

    /// The newest backup of either kind, as the backup reminder counts it: an automatic folder
    /// snapshot or a .noopbak taken by hand. Your data's Backups row reads it too.
    static var lastBackupMs: Int {
        let export = Int(UserDefaults.standard.double(forKey: DataBackup.lastExportKey) * 1000)
        return max(FolderBackup.lastBackupMs, export)
    }

    private var snapshotAge: String {
        let last = Self.lastBackupMs
        return last > 0 ? NoopDataFormat.age(sinceMs: last) : "None yet"
    }

    private var snapshotPlace: String {
        if let folder = FolderBackup.folderLabel() { return folder }
        return Self.lastBackupMs > 0 ? "Saved by hand \u{00B7} no backup folder chosen" : "No backup folder chosen"
    }

    private var snapshotNext: String {
        guard FolderBackup.autoEnabled, FolderBackup.hasFolder else {
            return "Automatic snapshots are off"
        }
        return String(localized: "Next a day after the last, keeping the last \(FolderBackup.keepCount)")
    }

    private var scheduleWord: String {
        return FolderBackup.autoEnabled && FolderBackup.hasFolder ? "Daily" : "Manual"
    }

    private var schedulePill: some View {
        HStack(spacing: 6) {
            Circle().fill(Self.blush.opacity(0.75)).frame(width: 5, height: 5)
            Text(scheduleWord.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold))
                .noopCapsTracking(0.63)
                .foregroundStyle(Self.blushLight)
        }
        .padding(.horizontal, 9)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Self.blush.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Self.blush.opacity(0.3), lineWidth: 0.5))
    }

    // MARK: 2 · Reading

    private var reading: some View { liveReading }

    // An Apple Health export says how long it is, so its read shows a percentage; the others show a dash and a
    // moving bar. No importer counts before it finishes, and the frame says so rather than making counts up.
    private var liveReading: some View {
        let current: NoopDataFlow.Reading? = { if case .reading(let r) = flow.phase { return r }; return nil }()
        let fraction: Double? = { if current != nil, case .reading(let f) = flow.importStep { return f }; return nil }()
        return NoopScreen(topInset: 56, columns: true) {
            // A split window (the iPhone Duo open): cut once, where the two sides come out most even.
            NoopSpreadStack(spacing: 18) {
                NoopScreenHeader(current.map { ($0.fileName as NSString).deletingPathExtension } ?? "No file", eyebrow: "Reading")
                    .lineLimit(1)
                    .padding(.bottom, -18)

                VStack(alignment: .leading, spacing: 13) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(fraction?.formatted(.percent.precision(.fractionLength(0))) ?? "\u{2014}")
                            .font(NoopHTMLFont.outfit200(44))
                            .tracking(-1.76)
                            .monospacedDigit()
                            .foregroundStyle(NoopHTMLColor.ink)
                        Spacer(minLength: 8)
                        if let current {
                            Text(current.fileSize.map { "\(current.fileName) \u{00B7} \(NoopDataFormat.bytes($0))" } ?? current.fileName)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(NoopQuietInk())
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .frame(height: 44)

                    liveReadingBar(running: current != nil, fraction: fraction)

                    Text(current == nil
                         ? "No read is running. Choose a file from the drop target to start one."
                         : flow.importStep == .saving
                         ? "Saving what was read."
                         : "Reading it locally and writing only records the importer can identify. Nothing leaves this phone.")
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopHTMLColor.copy)
                        .lineSpacing(3.5)
                        .fixedSize(horizontal: false, vertical: true)
                }

                section("Found so far") {
                    rowsCard([
                        RowModel(title: "Counts arrive when the read finishes", trailing: .value("\u{2014}", NoopHTMLColor.faint), padding: 12)
                    ])
                }

                VStack(alignment: .leading, spacing: 10) {
                    if current == nil {
                        Button { navigation.replace(with: .importHistory) } label: {
                            Text("Choose a file")
                                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium))
                                .foregroundStyle(NoopHTMLColor.inkSoft)
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 47)
                                .overlay(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
                        }
                        .buttonStyle(NoopHTMLPressStyle())
                    }
                    if flow.canStopImport {
                        NoopActionButton(title: "Stop", variant: .secondary, size: .medium) { flow.stopImport() }
                    }
                    Text(flow.importStep == .saving && current != nil
                         ? "The file is read. Saving it takes a moment and cannot be stopped."
                         : "Nothing is saved until the whole file is read. If you stop, nothing from this file is saved, and you can choose it again later.")
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(NoopQuietInk())
                        .lineSpacing(3.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Fills to the fraction when there is one. Without one a short segment travels the track while the importer
    /// is working, and the track sits empty when nothing is.
    private func liveReadingBar(running: Bool, fraction: Double?) -> some View {
        NoopAnimatedTimeline(minimumInterval: 1.0 / 30.0, paused: !running || fraction != nil) { timeline in
            GeometryReader { proxy in
                let t = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.8) / 1.8
                let segment = proxy.size.width * 0.28
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.06))
                    if let fraction {
                        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Self.blush)
                            .frame(width: proxy.size.width * fraction)
                    } else if running {
                        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Self.blush)
                            .frame(width: segment)
                            .offset(x: (proxy.size.width + segment) * t - segment)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .frame(height: 12)
        }
    }

    // MARK: 3 · What was written

    private var imported: some View {
        if case .imported(let written) = flow.phase { return AnyView(liveImported(written)) }
        return AnyView(noResult(eyebrow: "Imported", title: "Nothing has been imported"))
    }

    // MARK: 4 · The wrong file — the one screen that earns amber

    private var rejected: some View {
        if case .rejected(let refused) = flow.phase { return AnyView(liveRejected(refused)) }
        return AnyView(noResult(eyebrow: "Nothing was written", title: "No file has been refused"))
    }

    // MARK: 3 and 4, bound to the importer's result

    private func liveImported(_ written: NoopDataFlow.Written) -> some View {
        let summary = written.summary
        let dayCount = summary.countsByCategory["days"] ?? summary.countsByCategory["cycles"]
        let span: String? = {
            guard let first = summary.earliest, let last = summary.latest else { return nil }
            return "\(NoopDataFormat.date(first)) \u{2014} \(NoopDataFormat.date(last))"
        }()
        var rows = summary.countsByCategory
            .sorted { $0.key < $1.key }
            .map { RowModel(title: NoopDataFormat.category($0.key), trailing: .value(NoopDataFormat.count($0.value), NoopHTMLColor.ink), padding: 12) }
        if summary.skippedSpans > 0 {
            rows.append(RowModel(title: "Unreadable stretches", titleColor: Self.dim, note: "skipped, not guessed",
                                 trailing: .value(NoopDataFormat.count(summary.skippedSpans), NoopHTMLColor.faint), padding: 12))
        }
        if rows.isEmpty {
            rows = [RowModel(title: "Records", trailing: .value(NoopDataFormat.count(summary.recordCount), NoopHTMLColor.ink), padding: 12)]
        }
        return NoopScreen(topInset: 56, columns: true) {
            // A split window (the iPhone Duo open): cut once, where the two sides come out most even.
            NoopSpreadStack(spacing: 18) {
                NoopScreenHeader(NoopDataFormat.headline(summary), eyebrow: String(localized: "Imported \u{00B7} \(written.source)"))
                    .padding(.bottom, -18)

                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(NoopDataFormat.count(dayCount ?? summary.recordCount))
                                .font(NoopHTMLFont.outfit200(44))
                                .tracking(-1.76)
                                .monospacedDigit()
                                .foregroundStyle(NoopHTMLColor.ink)
                            Text(dayCount == nil ? String(localized: "data.records", defaultValue: "records", comment: "Count unit: stored data rows, not personal records") : String(localized: "days"))
                                .font(NoopHTMLFont.sans(NoopType.subhead))
                                .foregroundStyle(NoopHTMLColor.copy)
                        }
                        Text(span ?? "The file carried no dates")
                            .font(NoopHTMLFont.sans(NoopType.caption))
                            .monospacedDigit()
                            .foregroundStyle(Self.dim)
                    }
                    Spacer(minLength: 8)
                    ZStack {
                        Circle().fill(Self.blush.opacity(0.13))
                            .overlay(Circle().strokeBorder(Self.blush.opacity(0.3), lineWidth: 0.5))
                        NoopCanonicalGlyph(name: .check, size: 16, color: Self.blush)
                    }
                    .frame(width: 35, height: 35)
                    .padding(.top, 10)
                }

                section(
                    "By category",
                    note: "Only what the export carried was written. What it did not carry stays blank rather than becoming a zero — a missing night and a bad night should never look alike."
                ) {
                    rowsCard(rows)
                }

                resultActions
            }
        }
    }

    private var resultActions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                flow.finishFlow()
                navigation.reset(to: .data)
            } label: {
                Text("Done")
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                    .foregroundStyle(Self.blushInk)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 46)
                    .background(Self.blush.opacity(0.92), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
            }
            .buttonStyle(NoopHTMLPressStyle())

            Button {
                flow.finishFlow()
                navigation.replace(with: .importHistory)
            } label: {
                Text("Import something else")
                    .font(NoopHTMLFont.sans(NoopType.footnote, weight: .medium))
                    .foregroundStyle(NoopHTMLColor.inkSoft)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 47)
                    .overlay(RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
            }
            .buttonStyle(NoopHTMLPressStyle())

            Text("Only measures supported by what the file actually carried can be calculated. Missing inputs stay blank.")
            .font(NoopHTMLFont.sans(NoopType.caption))
            .foregroundStyle(Self.dim)
            .lineSpacing(3.5)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func liveRejected(_ refused: NoopDataFlow.Refused) -> some View {
        NoopScreen(topInset: 56, columns: true) {
            // A split window (the iPhone Duo open): cut once, where the two sides come out most even.
            NoopSpreadStack(spacing: 18) {
                NoopScreenHeader("This file could not be used", eyebrow: "Nothing was written")
                    .padding(.bottom, -18)

                VStack(alignment: .leading, spacing: 11) {
                    HStack(spacing: 10) {
                        ZStack {
                            Circle().fill(NoopHTMLColor.warm.opacity(0.14))
                            NoopCanonicalGlyph(name: .file, size: 16, color: NoopHTMLColor.warm)
                        }
                        .frame(width: 30, height: 30)
                        Text(refused.fileName.noopLocalized)
                            .font(.system(size: 12.5, design: .monospaced))
                            .foregroundStyle(NoopHTMLColor.warm)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(refused.reason.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.footnote))
                        .foregroundStyle(NoopHTMLColor.inkSoft)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                    if let shape = refused.shape {
                        // The file's layout, never its values: enough to teach Aura a brand's new format.
                        ShareLink(item: shape, subject: Text("Aura export layout"),
                                  message: Text("Aura could not read \(refused.fileName). This is its layout only, with no values.")) {
                            Label("Send its layout", systemImage: "square.and.arrow.up")
                                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                                .foregroundStyle(NoopHTMLColor.warm)
                        }
                        .accessibilityHint("Shares the names of the file's columns and parts, with none of your data")
                    }
                }
                .padding(.vertical, 16)
                .padding(.horizontal, 17)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(NoopHTMLColor.warm.opacity(0.08)))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(NoopHTMLColor.warm.opacity(0.26), lineWidth: 0.5))

                // The importers report why a file failed, not which file of a set to send instead, so
                // the specific fixes are not guessed. The reference list is what can honestly be offered.
                section("The way out") {
                    Button { catalogOpen = true } label: {
                        rowsCard([
                            RowModel(title: "See what it can read",
                                     note: "Each app, and the export to ask it for.",
                                     noteColor: Self.dim, noteSize: 11.5, trailing: .chevron, padding: 14)
                        ])
                    }
                    .buttonStyle(NoopHTMLPressStyle())
                }

                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        flow.finishFlow()
                        navigation.replace(with: .importHistory)
                    } label: {
                        Text("Choose another file")
                            .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                            .foregroundStyle(Self.blushInk)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 46)
                            .background(Self.blush.opacity(0.92), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
                    }
                    .buttonStyle(NoopHTMLPressStyle())

                    Text(untouchedLine.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.caption))
                        .foregroundStyle(Self.dim)
                        .lineSpacing(3.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var untouchedLine: String {
        let lead = flow.stored.map { String(localized: "Your \(NoopDataFormat.count($0.days)) stored days are untouched.") } ?? String(localized: "What is stored is untouched.")
        return lead + " " + String(localized: "A rejected file changes nothing — it is read, judged and dropped.")
    }

    /// A result route reached with no result behind it (a relaunch, or a direct route) says so.
    private func noResult(eyebrow: String, title: String) -> some View {
        NoopScreen(topInset: 56, columns: true) {
            // A split window (the iPhone Duo open): cut once, where the two sides come out most even.
            NoopSpreadStack(spacing: 18) {
                NoopScreenHeader(title, eyebrow: eyebrow)
                    .padding(.bottom, -18)
                Text("There is no finished read on this launch to show. Results are not kept once you leave them.")
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                resultActions
            }
        }
    }

    // MARK: The surface's vocabulary
    //
    // A section is a 10/600 label ABOVE its card and an optional note BELOW it — never inside.

    private func section<Content: View>(
        _ title: String,
        note: String? = nil,
        noteColor: Color = NoopHTMLColor.faint,
        noteView: AnyView? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            NoopSectionLabel(title, color: Self.dim)
            content()
            if let noteView {
                noteView
            } else if let note {
                Text(note.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(noteColor)
                    .lineSpacing(3.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, -1)
            }
        }
    }

    private enum RowTrailing {
        case none
        case chevron
        case value(String, Color)
        case glyph(NoopCanonicalGlyphName, Color, CGFloat)
    }

    private struct RowModel {
        var id: String = ""
        var title: String
        var titleColor: Color = NoopHTMLColor.inkSoft
        var note: String = ""
        var noteColor: Color = NoopHTMLColor.faint
        var noteSize: CGFloat = 11
        var leading: NoopCanonicalGlyphName? = nil
        var trailing: RowTrailing = .none
        var padding: CGFloat = 12
    }

    /// The handoff's list card: padded 4/16, one hairline between rows and none after the last.
    private func rowsCard(_ rows: [RowModel], onTap: ((String) -> Void)? = nil) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if let onTap {
                    Button { onTap(row.id) } label: { listRow(row).contentShape(Rectangle()) }
                        .buttonStyle(NoopHTMLPressStyle())
                        .disabled(flow.backupBusy)
                } else {
                    listRow(row)
                }
                if index < rows.count - 1 {
                    Rectangle()
                        .fill(NoopHTMLColor.border)
                        .frame(height: 0.5)
                }
            }
        }
        .padding(.horizontal, NoopSpace.cardPadding)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .noopPageCard()
    }

    @ViewBuilder
    private func listRow(_ row: RowModel) -> some View {
        HStack(alignment: row.note.isEmpty ? .firstTextBaseline : .center, spacing: 11) {
            if let leading = row.leading {
                NoopCanonicalGlyph(name: leading, size: 18, color: Self.blush)
                    .frame(width: 20)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(row.title.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(row.titleColor)
                if !row.note.isEmpty {
                    Text(row.note.noopLocalized)
                        .font(NoopHTMLFont.sans(row.noteSize))
                        .foregroundStyle(row.noteColor)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            switch row.trailing {
            case .none:
                EmptyView()
            case .chevron:
                NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
            case let .value(text, color):
                Text(text.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(color)
            case let .glyph(name, color, size):
                NoopCanonicalGlyph(name: name, size: size, color: color)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, row.padding)
    }
}
#endif
