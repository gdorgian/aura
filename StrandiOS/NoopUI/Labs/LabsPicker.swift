import SwiftUI
import UIKit
import PhotosUI
import PDFKit
import UniformTypeIdentifiers
import StrandImport
import StrandDesign
import WhoopStore

// MARK: - Upload start (27 Nov 2026)

/// The top of the picker: a fan of the kinds of record Aura keeps, what can be added, and where it goes.
struct NoopLabUploadHero: View {
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                card("Scan", "waveform.path.ecg.rectangle", lines: ["DEXA", "ECG", "Imaging"])
                    .rotationEffect(.degrees(shown ? 9 : 0)).offset(x: shown ? 84 : 0, y: shown ? 10 : 0)
                card("Notes", "doc.text", lines: ["Doctor's letter", "Discharge", "Follow-up"])
                    .rotationEffect(.degrees(shown ? -9 : 0)).offset(x: shown ? -84 : 0, y: shown ? 10 : 0)
                card("Blood test", "drop.fill", lines: ["Vitamin D  32", "LDL  118", "HbA1c  5.4"], lead: true)
            }
            .frame(height: 150)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text("Add your health records").font(NoopHTMLFont.outfit(24, weight: .light)).foregroundStyle(NoopHTMLColor.ink)
                Text("Photos of each page, or the PDF from your lab").font(NoopHTMLFont.sans(15)).foregroundStyle(NoopHTMLColor.copy)
                // The lock is part of the text, so a wrapped line stays centred with it.
                Text("\(Image(systemName: "lock.fill"))  \(Text(NoopLabAI.provider == nil ? "Read and kept on this phone" : "Kept on this phone; sent to Svea's model only after you say yes"))")
                .font(NoopHTMLFont.sans(13, weight: .medium)).foregroundStyle(NoopQuietInk())
                .multilineTextAlignment(.center)
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.top, 8).padding(.bottom, 6)
        .onAppear {
            if reduceMotion { shown = true } else { withAnimation(.spring(duration: 0.6, bounce: 0.15).delay(0.1)) { shown = true } }
        }
    }

    private func card(_ title: String, _ symbol: String, lines: [String], lead: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(lead ? NoopHTMLColor.warm : NoopHTMLColor.copy)
                Text(title.noopLocalized).font(NoopHTMLFont.sans(12, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
            }
            ForEach(lines, id: \.self) { line in
                Text(line.noopLocalized).font(NoopHTMLFont.sans(10.5)).foregroundStyle(NoopHTMLColor.copy).lineLimit(1)
            }
        }
        .padding(12)
        .frame(width: 118, height: 128, alignment: .topLeading)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(lead ? NoopHTMLColor.warm.opacity(0.5) : NoopHTMLColor.border, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
    }
}

// MARK: - Picker

/// `goal/picker` — photograph the report (`47-act8-goals.md` §8.6).
///
/// The step the build skipped. Every door into the lab-import family lands here: *Add results* on
/// `labs`, the + on either Act 8 root, and Act 5's *A lab result to import* row. Before this screen
/// existed those doors went straight to `review`, which meant handing someone a set of read values
/// for a photograph they had never taken.
///
/// Two things on this screen are load-bearing rather than decorative. The **privacy sentence** sits
/// here because this is where the camera opens — it is a photograph of a person's blood work, and
/// the promise has to be readable at the moment they decide to take it, not in a settings page. And
/// the **by-hand row** is the route that makes `labs` complete with no Vision work at all, which is
/// why `50-wiring.md` can hold `review`'s OCR without holding the act.
struct NoopLabPicker: View {
    var navigation: NoopNavigation
    let draft: NoopLabReviewDraft
    @State private var photoSource: NoopLabPhotoSource?
    @State private var choosingPDF = false


    var body: some View {
        NoopScreen(topInset: NoopSpace.m) {
            VStack(alignment: .leading, spacing: 0) {
                // NoopScreen already frames content at `viewportWidth - 40` with 20 pt of its own
                // horizontal padding, which is the HTML's `padding: 6px 20px 0`. Adding another 20
                // here left 322 pt and the 110 pt tile row wrapped to two columns instead of three.
                VStack(alignment: .leading, spacing: 13) {
                    NoopLabUploadHero()
                    takePhotoButton
                    chooseFromPhotosRow
                    byHandRow
                    footnote
                }
                .padding(.top, 6)
            }
        }
        // The header pinned above the page, as on every sheet, so the page starts just under it.
        .environment(\.noopScreenTopCap, 6)
        .noopSheetHeader { header }
        // No confirmation dialogue here. This screen *is* the source chooser — camera, the tiles,
        // or the by-hand row — so a second sheet asking the same question is the defect the picker
        // was written to remove.
        .sheet(item: $photoSource) { source in
            NoopLabPhotoPicker(source: source) { photos in
                photoSource = nil
                if !photos.isEmpty { accept(photos) }
            }
            .ignoresSafeArea()
            .noopSheetPane()
        }
        .fileImporter(isPresented: $choosingPDF, allowedContentTypes: [.pdf]) { result in
            guard case let .success(url) = result else { return }
            acceptPDF(url)
        }
    }

    private var header: some View {
        NoopSheetHeader(title: "Add results") { navigation.labPickerPresented = false }
    }

    private var takePhotoButton: some View {
        Button {
            photoSource = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .library
        } label: {
            HStack(spacing: 9) {
                NoopCanonicalGlyph(name: .camera, size: 19, color: NoopAccent.page(NoopAccent(fill: NoopHTMLColor.warm, ink: Color(hex: 0x1E1405))).ink)
                Text("Take a photo")
                    .font(NoopHTMLFont.sans(17, weight: .semibold))
                    .foregroundStyle(NoopActionFill(NoopAccent(fill: NoopHTMLColor.warm, ink: Color(hex: 0x1E1405)), ink: true))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(NoopActionFill(NoopAccent(fill: NoopHTMLColor.warm, ink: Color(hex: 0x1E1405))))   // #F2B45C — Act 8 lab chrome, not the attention amber
            )
        }
        .buttonStyle(NoopPlainHitStyle())
    }

    /// Until real PhotoKit thumbnails are bound, production exposes the real library picker
    /// directly instead of drawing the prototype's six invented report tiles and dates.
    private var chooseFromPhotosRow: some View {
        VStack(alignment: .leading, spacing: NoopSpace.headerToCard) {
            Text("Or pick the pages you already have")
                .font(NoopHTMLFont.sans(11, weight: .semibold))
                .noopCapsTracking(1.4)
                .textCase(String.noopHasCaps ? .uppercase : nil)
                .foregroundStyle(Color(hex: 0x6C7570))
                .padding(.horizontal, 2)
            Button { photoSource = .library } label: {
                HStack(spacing: 10) {
                    NoopCanonicalGlyph(name: .file, size: 19, color: NoopHTMLColor.warm)
                    Text("Choose from Photos")
                        .font(NoopHTMLFont.sans(16, weight: .medium))
                    Spacer()
                    NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
                }
                .padding(.horizontal, NoopSpace.cardPadding)
                .frame(height: 54)
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5)
                )
            }
            .buttonStyle(NoopPlainHitStyle())
            Button { choosingPDF = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "doc.richtext")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(NoopHTMLColor.warm)
                        .frame(width: 19)
                    Text("Choose a PDF")
                        .font(NoopHTMLFont.sans(16, weight: .medium))
                    Spacer()
                    NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
                }
                .padding(.horizontal, NoopSpace.cardPadding)
                .frame(height: 54)
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5)
                )
            }
            .buttonStyle(NoopPlainHitStyle())
            .padding(.top, 4)
        }
    }

    private var byHandRow: some View {
        Button {
            draft.beginManual()
            // Review opens on Biomarkers, so its back chevron returns there.
            navigation.labPickerPresented = false
            navigation.reset(to: .labs)
            navigation.push(.review)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Enter results by hand")
                        .font(NoopHTMLFont.sans(16))
                        .foregroundStyle(Color(hex: 0xEDF1EF))
                    Text("The nine main markers. Every row is optional.")
                        .font(NoopHTMLFont.sans(13))
                        .foregroundStyle(NoopQuietInk())
                        .lineSpacing(NoopSpecType.lineSpacing(size: 13, cssLineHeight: 1.45, face: NoopSpecType.Face.sansRegular))
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
            }
            .padding(.horizontal, NoopSpace.cardPadding)
            .padding(.vertical, 15)
            .background(
                RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous)
                    .fill(NoopThemeFill())
                    .overlay(
                        RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5)
                    )
            )
        }
        .buttonStyle(NoopPlainHitStyle())
        .accessibilityLabel("Enter results by hand")
    }

    private var footnote: some View {
        Text("Cancelling here adds nothing.")
            .font(NoopHTMLFont.sans(13))
            .foregroundStyle(NoopQuietInk())
            .lineSpacing(NoopSpecType.lineSpacing(size: 13, cssLineHeight: 1.6, face: NoopSpecType.Face.sansRegular))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
            .padding(.top, 2)
    }

    private func accept(_ photos: [NoopPickedLabPhoto]) {
        guard draft.begin(photos) else { return }
        // Back to the reports while it reads: the report sits at the top as Reading, then
        // Ready for review. Nothing to wait on.
        navigation.labPickerPresented = false
        navigation.reset(to: .labs)
        Task { await draft.read(photos.map(\.data)) }
    }

    private func acceptPDF(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let pdf = PDFDocument(url: url),
              let pages = draft.begin(pdf: pdf, filename: url.lastPathComponent) else { return }
        navigation.labPickerPresented = false
        navigation.reset(to: .labs)
        Task { await draft.read(pages) }
    }
}
