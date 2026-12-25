import SwiftUI
import PhotosUI
import Vision
import VisionKit

// MARK: - Scan a nutrition label
//
// The document camera (or a photo, where there is no camera) gives an image; Vision reads its text on the
// phone; the words are put back into the label's rows by their position; `FoodLabelReader` reads the rows.
// Nothing leaves the phone.

enum NoopLabelText {
    /// The label's rows, top to bottom, each one read left to right.
    static func rows(in image: CGImage) async -> [String] {
        await withCheckedContinuation { done in
            let request = VNRecognizeTextRequest { request, _ in
                let found = (request.results as? [VNRecognizedTextObservation]) ?? []
                done.resume(returning: group(found.compactMap { o in
                    o.topCandidates(1).first.map { (text: $0.string, box: o.boundingBox) }
                }))
            }
            request.recognitionLevel = .accurate
            // Brand names and units are not dictionary words; correction turns "9g" into "9 g" at best.
            request.usesLanguageCorrection = false
            do {
                try VNImageRequestHandler(cgImage: image).perform([request])
            } catch {
                done.resume(returning: [])
            }
        }
    }

    /// Words whose middles sit at the same height are one row. Vision's boxes run bottom-up, 0...1.
    static func group(_ words: [(text: String, box: CGRect)]) -> [String] {
        let sorted = words.sorted { $0.box.midY > $1.box.midY }
        var rows: [[(text: String, box: CGRect)]] = []
        for word in sorted {
            if let last = rows.last?.last,
               abs(last.box.midY - word.box.midY) < max(last.box.height, word.box.height) * 0.6 {
                rows[rows.count - 1].append(word)
            } else {
                rows.append([word])
            }
        }
        return rows.map { $0.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ") }
    }
}

/// The scanner, or the photo picker where the document camera cannot run. Hands back the label's rows.
struct NoopLabelScanButton: View {
    /// A titled pill instead of the round glyph, for the "Not found by barcode" hint.
    var title: String? = nil
    /// A tile in the recipe sheet's "add an ingredient" row.
    var tile = false
    let read: ([String]) -> Void

    @State private var scanning = false
    @State private var photo: PhotosPickerItem?
    @State private var reading = false
    /// The scan button grows into the camera (11 Nov 2026).
    @Namespace private var zoom

    private var canScan: Bool { VNDocumentCameraViewController.isSupported }

    var body: some View {
        Group {
            if canScan {
                Button { scanning = true } label: { glyph }
                    .zoomSource(id: "scan", namespace: zoom)
                    .fullScreenCover(isPresented: $scanning) {
                        NoopDocumentCamera { image in
                            scanning = false
                            if let image { Task { await finish(image) } }
                        }
                        .ignoresSafeArea()
                        .zoomDestination(id: "scan", namespace: zoom)
                    }
            } else {
                PhotosPicker(selection: $photo, matching: .images) { glyph }
                    .onChange(of: photo) { _, item in
                        guard let item else { return }
                        Task {
                            if let data = try? await item.loadTransferable(type: Data.self),
                               let image = UIImage(data: data)?.cgImage { await finish(image) }
                            photo = nil
                        }
                    }
            }
        }
        .buttonStyle(NoopHTMLPressStyle())
        .accessibilityLabel("Scan a nutrition label")
    }

    @ViewBuilder private var glyph: some View {
        if tile {
            NoopRecipeAddTile(title: reading ? "Reading" : "Label", symbol: "text.viewfinder")
        } else if let title {
            HStack(spacing: NoopSpace.xs) {
                if reading { ProgressView().controlSize(.small).tint(NoopHTMLColor.ink) }
                else { Image(systemName: "text.viewfinder").font(.system(size: 16, weight: .semibold)) }
                Text(title.noopLocalized).font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(NoopHTMLColor.ink)
            .padding(.horizontal, NoopSpace.m)
            .frame(minHeight: 44)
            .background(Color.white.opacity(0.07), in: Capsule())
        } else {
            ZStack {
                if reading {
                    ProgressView().controlSize(.small).tint(NoopHTMLColor.ink)
                } else {
                    Image(systemName: "text.viewfinder")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(NoopHTMLColor.ink)
                }
            }
            .frame(width: 40, height: 40)
            .background(Color.white.opacity(0.07), in: Circle())
        }
    }

    private func finish(_ image: CGImage) async {
        reading = true
        let rows = await NoopLabelText.rows(in: image)
        reading = false
        read(rows)
    }
}

/// VisionKit's document camera: it finds the label's edges and straightens it, which reads better than a
/// plain photo. The first page is the label.
private struct NoopDocumentCamera: UIViewControllerRepresentable {
    let done: (CGImage?) -> Void

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let camera = VNDocumentCameraViewController()
        camera.delegate = context.coordinator
        return camera
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let done: (CGImage?) -> Void
        init(done: @escaping (CGImage?) -> Void) { self.done = done }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            done(scan.pageCount > 0 ? scan.imageOfPage(at: 0).cgImage : nil)
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { done(nil) }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            done(nil)
        }
    }
}
