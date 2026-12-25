import SwiftUI
import VisionKit

// MARK: - Scan a barcode
//
// Apple's own scanner reads the code on the phone; only the number is looked up. Where the camera cannot
// scan (no camera access, an older phone, the simulator) the same sheet takes the number typed in.

struct NoopBarcodeScanSheet: View {
    let found: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @FocusState private var typing: Bool

    private var canScan: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }

    var body: some View {
        VStack(spacing: NoopSpace.l) {
            if canScan {
                ZStack {
                    NoopBarcodeScanner { code in finish(code) }
                    RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.85), lineWidth: 2)
                        .frame(width: 260, height: 150)
                        .allowsHitTesting(false)
                }
                .clipShape(RoundedRectangle(cornerRadius: NoopRadius.panel, style: .continuous))
                .frame(maxHeight: 420)
                Text("Hold the barcode inside the frame.")
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(NoopHTMLColor.copy)
            } else {
                Image(systemName: "barcode")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(NoopHTMLColor.inkSoft)
                    .padding(.top, NoopSpace.xl)
                Text("This iPhone can't scan here. Type the number under the barcode.")
                    .font(NoopHTMLFont.sans(NoopType.footnote))
                    .foregroundStyle(NoopHTMLColor.copy)
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: NoopSpace.xs) {
                TextField("", text: $typed, prompt: Text("Barcode number").foregroundStyle(NoopQuietInk()))
                    .keyboardType(.numberPad)
                    .focused($typing)
                    .font(NoopHTMLFont.sans(NoopType.body))
                    .foregroundStyle(NoopHTMLColor.ink)
                    .monospacedDigit()
                    .padding(.horizontal, NoopSpace.s)
                    .frame(minHeight: 52)
                    .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.button, style: .continuous))
                NoopActionButton(title: "Look up", size: .medium, fullWidth: false,
                                 enabled: typed.filter(\.isNumber).count >= 8) { finish(typed.filter(\.isNumber)) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, NoopSpace.l)
        .padding(.top, NoopSpace.s)
        .noopSheetHeader {
            NoopSheetHeader(title: "Scan a barcode", subtitle: "Only the number is looked up", closeLabel: "Cancel") { dismiss() }
        }
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
        .onAppear { if !canScan { typing = true } }
    }

    private func finish(_ code: String) {
        NoopHaptics.play(.tick)
        found(code)
        dismiss()
    }
}

/// VisionKit's live scanner, reporting the first EAN/UPC it recognises, once.
private struct NoopBarcodeScanner: UIViewControllerRepresentable {
    let found: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.ean13, .ean8, .upce, .code128])],
            qualityLevel: .balanced, recognizesMultipleItems: false, isHighFrameRateTrackingEnabled: false,
            isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let found: (String) -> Void
        private var done = false
        init(found: @escaping (String) -> Void) { self.found = found }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !done else { return }
            for item in items {
                if case .barcode(let code) = item, let value = code.payloadStringValue, !value.isEmpty {
                    done = true
                    scanner.stopScanning()
                    found(value)
                    return
                }
            }
        }
    }
}
