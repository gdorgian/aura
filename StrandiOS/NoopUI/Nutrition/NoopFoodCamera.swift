import SwiftUI
import PhotosUI
import VisionKit

// MARK: - The food camera (9 Nov 2026)
//
// One camera for food, opened from Biscuit, with its modes along the bottom as the system Camera has them:
// Photo (the plate, read by the wearer's AI: only shown when an AI that sees is set up), Barcode (reads itself
// the moment a code is in view) and Label (a nutrition label, read on the phone). Apple's live scanner does the
// looking; nothing leaves the phone except the photo, and only in Photo mode. Where the camera cannot run (no
// access, an older phone, the simulator) a barcode can be typed and a picture imported instead.

enum NoopFoodCameraMode: String, CaseIterable, Identifiable {
    case photo, barcode, label
    var id: String { rawValue }

    var title: String {
        switch self {
        case .photo: "Photo"
        case .barcode: String(localized: "Barcode")
        case .label: String(localized: "Label")
        }
    }

    var hint: String {
        switch self {
        case .photo: String(localized: "Your whole plate in view")
        case .barcode: String(localized: "Barcode inside the frame")
        case .label: String(localized: "Label inside the frame")
        }
    }
}

enum NoopFoodCameraResult {
    case barcode(String)
    case label([String])
    case photo(UIImage)
}

struct NoopFoodCamera: View {
    /// An AI that can see is set up: the Photo mode is offered.
    let canPhotograph: Bool
    /// The mode it opens in (Scan opens on the barcode, Photo on the plate); nil keeps the photo first when it can.
    var startMode: NoopFoodCameraMode? = nil
    let done: (NoopFoodCameraResult) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var mode: NoopFoodCameraMode = .barcode
    @State private var capture = NoopScannerCapture()
    @State private var reading = false
    @State private var imported: PhotosPickerItem?
    @State private var typingCode = false
    @State private var code = ""
    @State private var flash = false

    private var modes: [NoopFoodCameraMode] { canPhotograph ? [.photo, .barcode, .label] : [.barcode, .label] }
    private var canScan: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if canScan {
                NoopLiveScanner(mode: mode, capture: capture) { found in finish(.barcode(found)) }
                    .id(mode)
                    .ignoresSafeArea()
                    .transition(.opacity)
            } else {
                unavailable
            }
            if canScan { frameGuide }
            Color.white.opacity(flash ? 0.7 : 0).ignoresSafeArea().allowsHitTesting(false)
            VStack(spacing: 0) {
                topBar
                Spacer()
                bottomBar
            }
            if reading { readingCover }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .onAppear {
            if let startMode, modes.contains(startMode) { mode = startMode } else if canPhotograph { mode = .photo }
        }
        .onChange(of: imported) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    await use(image)
                }
                imported = nil
            }
        }
        .alert("Enter barcode", isPresented: $typingCode) {
            TextField("Number under the barcode", text: $code).keyboardType(.numberPad)
            Button("Cancel", role: .cancel) { code = "" }
            Button("Look up") {
                let digits = code.filter(\.isNumber)
                code = ""
                if digits.count >= 6 { finish(.barcode(digits)) }
            }
        }
        .sensoryFeedback(.selection, trigger: mode)
    }

    // MARK: Pieces

    private var topBar: some View {
        ZStack {
            Text(mode.hint.noopLocalized).lineLimit(1).minimumScaleFactor(0.8)
                .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(.ultraThinMaterial, in: Capsule())
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .contentTransition(.opacity)
                .id(mode)
                .padding(.horizontal, 56)
            HStack {
            NoopCloseButton { dismiss() }
            Spacer()
            }
        }
        .padding(.horizontal, NoopSpace.l)
        .padding(.top, NoopSpace.s)
    }

    /// Where to aim: a wide frame for a barcode, a tall one for a label, corners only for a plate.
    @ViewBuilder private var frameGuide: some View {
        let size: CGSize = switch mode {
        case .barcode: CGSize(width: 280, height: 150)
        case .label: CGSize(width: 250, height: 360)
        case .photo: CGSize(width: 300, height: 300)
        }
        NoopFrameCorners(dashed: mode == .photo)
            .stroke(Color.white.opacity(0.92), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            .frame(width: size.width, height: size.height)
            .shadow(color: .black.opacity(0.35), radius: 6)
            .allowsHitTesting(false)
            .noopAnimation(reduceMotion ? nil : NoopMotion.glide, value: mode)
            .offset(y: -30)
    }

    private var bottomBar: some View {
        VStack(spacing: NoopSpace.l) {
            modePicker
            HStack {
                // Left: a picture already taken (Photo, Label) or a typed number (Barcode).
                Group {
                    if mode == .barcode {
                        roundButton("number", label: String(localized: "Enter barcode")) { typingCode = true }
                    } else {
                        PhotosPicker(selection: $imported, matching: .images) {
                            roundIcon("photo.on.rectangle")
                        }
                        .accessibilityLabel("Import photo")
                    }
                }
                .frame(maxWidth: .infinity)
                shutter.frame(maxWidth: .infinity)
                Color.clear.frame(width: 52, height: 52).frame(maxWidth: .infinity)
            }
        }
        .padding(.bottom, NoopSpace.xl)
        .padding(.top, NoopSpace.l)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }

    private var modePicker: some View {
        HStack(spacing: 4) {
            ForEach(modes) { m in
                Button { noopWithAnimation(reduceMotion ? nil : NoopMotion.pop) { mode = m } } label: {
                    Text(m.title.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold))
                        .foregroundStyle(mode == m ? Color.black : Color.white.opacity(0.85))
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .background {
                            if mode == m { Capsule().fill(Color.white).matchedGeometryEffect(id: "mode", in: modeSpace) }
                        }
                }
                .buttonStyle(NoopPlainHitStyle())
                .accessibilityAddTraits(mode == m ? .isSelected : [])
            }
        }
        .padding(4)
        .background(.ultraThinMaterial, in: Capsule())
    }

    @Namespace private var modeSpace

    /// Barcode needs no shutter: it reads itself. The space stays, so the bar does not jump between modes.
    private var shutter: some View {
        Button { shoot() } label: {
            ZStack {
                Circle().strokeBorder(Color.white, lineWidth: 4).frame(width: 74, height: 74)
                Circle().fill(Color.white).frame(width: 60, height: 60)
            }
        }
        .buttonStyle(NoopHTMLPressStyle())
        .opacity(mode == .barcode || !canScan ? 0 : 1)
        .disabled(mode == .barcode || !canScan || reading)
        .accessibilityLabel(mode == .photo ? "Take photo" : "Capture label")
    }

    private func roundIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 52, height: 52)
            .background(.ultraThinMaterial, in: Circle())
    }

    private func roundButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { roundIcon(symbol) }
            .buttonStyle(NoopHTMLPressStyle())
            .accessibilityLabel(label)
    }

    private var unavailable: some View {
        VStack(spacing: NoopSpace.s) {
            Image(systemName: "camera.metering.unknown")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(Color.white.opacity(0.7))
            Text("The camera can't run here. Type a barcode, or import a photo.".noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.footnote))
                .foregroundStyle(Color.white.opacity(0.8))
                .multilineTextAlignment(.center)
                .padding(.horizontal, NoopSpace.xxl)
        }
    }

    private var readingCover: some View {
        VStack(spacing: NoopSpace.s) {
            ProgressView().tint(.white)
            Text((mode == .label ? String(localized: "Reading the label…") : String(localized: "One moment…")).noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.footnote, weight: .semibold))
                .foregroundStyle(.white)
        }
        .padding(NoopSpace.l)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
        .transition(.opacity)
    }

    // MARK: Actions

    private func shoot() {
        NoopHaptics.play(.tick)
        noopWithAnimation(NoopMotion.fadeShort) { flash = true }
        Task {
            try? await Task.sleep(for: .milliseconds(90))
            noopWithAnimation(NoopMotion.fadeMid) { flash = false }
            if let image = await capture.photo() { await use(image) }
        }
    }

    private func use(_ image: UIImage) async {
        switch mode {
        case .photo:
            finish(.photo(image))
        case .label, .barcode:
            guard let cg = image.cgImage else { return }
            noopWithAnimation(NoopMotion.fade) { reading = true }
            let rows = await NoopLabelText.rows(in: cg)
            noopWithAnimation(NoopMotion.fade) { reading = false }
            finish(.label(rows))
        }
    }

    private func finish(_ result: NoopFoodCameraResult) {
        NoopHaptics.play(.save)
        dismiss()
        // After the cover has gone, so what opens next does not open under it.
        NoopSheetExit.then { done(result) }
    }
}

/// Corner brackets of a frame; dashed draws only short corners, solid draws them longer.
private struct NoopFrameCorners: Shape {
    var dashed: Bool
    func path(in r: CGRect) -> Path {
        let len = min(r.width, r.height) * (dashed ? 0.14 : 0.2), rad: CGFloat = 18
        var p = Path()
        for (corner, dx, dy) in [(CGPoint(x: r.minX, y: r.minY), 1.0, 1.0), (CGPoint(x: r.maxX, y: r.minY), -1.0, 1.0),
                                 (CGPoint(x: r.maxX, y: r.maxY), -1.0, -1.0), (CGPoint(x: r.minX, y: r.maxY), 1.0, -1.0)] {
            p.move(to: CGPoint(x: corner.x, y: corner.y + dy * len))
            p.addLine(to: CGPoint(x: corner.x, y: corner.y + dy * rad))
            p.addQuadCurve(to: CGPoint(x: corner.x + dx * rad, y: corner.y), control: corner)
            p.addLine(to: CGPoint(x: corner.x + dx * len, y: corner.y))
        }
        return p
    }
}

/// Lets the SwiftUI side ask the live scanner for a still photo.
@MainActor final class NoopScannerCapture {
    weak var scanner: DataScannerViewController?
    func photo() async -> UIImage? { try? await scanner?.capturePhoto() }
}

/// Apple's live scanner: barcodes in Barcode mode (the first one read finishes), text in Label and Photo mode
/// (only to keep the camera running at its best focus; the shutter takes the picture).
private struct NoopLiveScanner: UIViewControllerRepresentable {
    let mode: NoopFoodCameraMode
    let capture: NoopScannerCapture
    let found: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let types: Set<DataScannerViewController.RecognizedDataType> = mode == .barcode ? [.barcode()] : [.text()]
        let scanner = DataScannerViewController(recognizedDataTypes: types, qualityLevel: .accurate,
                                                recognizesMultipleItems: false, isHighFrameRateTrackingEnabled: false,
                                                isPinchToZoomEnabled: true, isGuidanceEnabled: false,
                                                isHighlightingEnabled: mode == .barcode)
        scanner.delegate = context.coordinator
        capture.scanner = scanner
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(mode: mode, found: found) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let mode: NoopFoodCameraMode
        let found: (String) -> Void
        private var done = false
        init(mode: NoopFoodCameraMode, found: @escaping (String) -> Void) { self.mode = mode; self.found = found }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            guard mode == .barcode, !done else { return }
            for item in items {
                if case .barcode(let code) = item, let value = code.payloadStringValue, !value.isEmpty {
                    done = true
                    found(value)
                    return
                }
            }
        }
    }
}
