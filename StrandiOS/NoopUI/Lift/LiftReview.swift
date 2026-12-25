#if os(iOS)
import SwiftUI
import StrandFitness
import StrandAnalytics
import UniformTypeIdentifiers
import Security
import WhoopStore
import StrandImport
import StrandTraining

// MARK: - lift-review

struct NoopLiftReviewScreen: View {
    var navigation: NoopNavigation
    let flow: NoopLiftFlowModel
    @Environment(Repository.self) private var repo
    @State private var committing = false
    /// Set when the review shows inside the import sheet: back goes to the file choice, done closes the sheet.
    var inSheet: (back: () -> Void, close: () -> Void)? = nil


    private var result: LiftingImportResult? {
        if let result = flow.importResult { return result }
        return nil
    }

    /// The full-screen page in the Programs flow, or a scrolling sheet body under a pinned close button.
    @ViewBuilder
    private func page<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if let inSheet {
            ScrollView { content().padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 28) }
                .noopSheetHeader { NoopSheetHeader(title: "Import", close: inSheet.close) }
                .background(NoopCanvasFill())
        } else {
            NoopScreen(bottomInset: 40, topInset: 58, columns: true) { content() }
        }
    }

    var body: some View {
        page {
            // A split window (the iPhone Duo open): cut once, where the two sides come out most even.
            NoopSpreadStack(spacing: 14) {
                if inSheet == nil {
                    NoopLiftSheetHeader(label: "Import", trailing: nil) { navigation.back(or: .liftImport) }
                }
                if flow.importCommitted {
                    committed
                } else if let result, result.sessionCount > 0 {
                    NoopLiftTitle(title: "What the file contains",
                                  subtitle: "Nothing has been added yet. This is the complete summary the file reader can defend.")
                    summary(result)
                    newest(result)
                    if let choices = flow.hevyChoices {
                        NoopHevyCountCard(choices: Binding(get: { choices }, set: { flow.hevyChoices = $0 }))
                            .disabled(committing)
                        Text("Sessions already in your record keep the way they were counted.")
                            .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy.opacity(0.82))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if result.skipped > 0 { skipped(result) }
                    VStack(spacing: 4) {
                        NoopLiftActionButton(title: committing ? "Adding…" : String(localized: "Add \(result.sessionCount) sessions"),
                                             disabled: committing) {
                            Task {
                                committing = true
                                _ = await flow.commitImport(repo: repo)
                            
                                committing = false
                            }
                        }
                        Button("Not now") { if let inSheet { inSheet.back() } else { navigation.back(or: .liftLibrary) } }
                            .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy.opacity(0.82))
                            .buttonStyle(NoopPlainHitStyle()).frame(maxWidth: .infinity).frame(height: 46)
                    }
                    Text("Adding uses the dates in the file. Running the same import twice does not double a session already in your record.")
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy.opacity(0.82))
                        .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                } else {
                    nothingRead
                }
            }
        }
    }

    private func summary(_ result: LiftingImportResult) -> some View {
        VStack(spacing: 0) {
            summaryRow("Sessions read", sub: dateSpan(result), value: "\(result.sessionCount)", first: true)
            summaryRow("Exercises matched to the catalogue",
                       sub: "the current importer does not expose a defensible count",
                       value: "—")
            summaryRow("Names kept as the file wrote them",
                       sub: "no match count is available from this export summary",
                       value: "—")
            if flow.hevyChoices?.contains(.warmupsCount) != true {
                summaryRow("Warm-up sets folded away",
                           sub: "excluded by the parser; source count is not exposed",
                           value: "—")
            }
        }
        .padding(.horizontal, NoopSpace.cardPadding).padding(.vertical, 6)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
    }

    private func summaryRow(_ title: String, sub: String, value: String, first: Bool = false) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.ink)
                Text(sub.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy.opacity(0.82))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Text(value.noopLocalized).font(NoopHTMLFont.outfit(NoopType.title3, weight: .regular)).foregroundStyle(NoopHTMLColor.blueLight)
        }
        .frame(minHeight: 52).padding(.vertical, 6)
        .overlay(alignment: .top) { if !first { Rectangle().fill(Color.white.opacity(0.055)).frame(height: 0.5) } }
    }

    private func newest(_ result: LiftingImportResult) -> some View {
        let recent = Array(result.sessions.suffix(5).reversed())
        return VStack(alignment: .leading, spacing: 10) {
            HStack { NoopSectionLabel("The newest of them"); Spacer()
                Text("from the file").font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy.opacity(0.82)) }
            ForEach(Array(recent.enumerated()), id: \.offset) { index, item in
                HStack(spacing: 11) {
                    Text(item.start.noopLiftDay).font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy.opacity(0.82)).frame(width: 52, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title?.isEmpty == false ? item.title! : "Untitled")
                            .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.ink)
                        Text("\(String(localized: "\(item.exerciseCount) exercises")) · \(String(localized: "\(item.setCount) working sets"))" + (item.durationS.map { String(localized: " · \(Int($0 / 60)) min") } ?? ""))
                            .font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopHTMLColor.copy.opacity(0.82))
                    }
                    Spacer()
                    Text("from the file")
                        .font(NoopHTMLFont.sans(NoopType.eyebrow, weight: .semibold)).foregroundStyle(NoopHTMLColor.copy)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .padding(.vertical, 10)
                .overlay(alignment: .top) { if index > 0 { Rectangle().fill(Color.white.opacity(0.055)).frame(height: 0.5) } }
            }
            if flow.hevyChoices == nil {
                Text("There is nothing to tick here. Each session comes in whole, with every set the file lists, warm-ups marked as warm-ups.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy.opacity(0.82))
                    .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16).background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
    }

    private func skipped(_ result: LiftingImportResult) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Some rows could not become sessions")
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
            HStack { Text("No readable date or no countable set")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                Spacer(); Text("\(result.skipped)").font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink) }
            Text("A skipped row stays in the file; it is never half-added to your record.")
                .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy).lineSpacing(3)
        }
        .padding(16).background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous).strokeBorder(NoopHTMLColor.border, lineWidth: 0.5))
    }

    private var committed: some View {
        VStack(alignment: .leading, spacing: 14) {
            NoopLiftTitle(title: "Added to your record", subtitle: "The file is unchanged and remains where you left it.")
            HStack(alignment: .top, spacing: 11) {
                NoopCanonicalGlyph(name: .check, size: 19, color: Color(hex: 0x6FBF7F))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Sessions added").font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(Color(hex: 0xA8E0B0))
                    Text("They are in your record, dated when they happened. Everything that reads your history can use them now.")
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft).lineSpacing(3)
                }
            }
            .padding(16).background(Color(hex: 0x6FBF7F).opacity(0.08), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous).strokeBorder(Color(hex: 0x6FBF7F).opacity(0.22), lineWidth: 0.5))
            NoopLiftActionButton(title: inSheet == nil ? "Back to programs" : "Done") {
                if let inSheet { inSheet.close() } else { navigation.replace(with: .liftLibrary) }
            }
        }
    }

    private var nothingRead: some View {
        VStack(alignment: .leading, spacing: 14) {
            NoopLiftTitle(title: "Nothing was read",
                          subtitle: "Nothing was written, nothing changed, and the file is exactly as it was handed over.")
            NoopHTMLCard {
                Text("Choose a Hevy, Strong, FitNotes or OpenGym CSV export, or a Liftosaur JSON export. A screenshot or summary cannot supply the individual sessions this import needs.")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.inkSoft)
                    .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            }
            NoopLiftActionButton(title: "Choose another file", accent: false) {
                if let inSheet { inSheet.back() } else { navigation.back(or: .liftImport) }
            }
        }
    }

    private func dateSpan(_ result: LiftingImportResult) -> String {
        guard let first = result.earliest, let last = result.latest else { return "dates unavailable" }
        if Calendar.current.isDate(first, inSameDayAs: last) { return first.formatted(date: .abbreviated, time: .omitted) }
        return String(localized: "\(first.formatted(date: .abbreviated, time: .omitted)) to \(last.formatted(date: .abbreviated, time: .omitted))")
    }

}
#endif
