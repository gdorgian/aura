import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import StrandImport
import StrandDesign
import WhoopStore

struct NoopPickedLabPhoto: Sendable {
    let data: Data
    let filename: String
}

enum NoopLabPhotoSource: String, Identifiable {
    case camera
    case library
    var id: String { rawValue }
}

struct NoopLabPhotoDoor: ViewModifier {
    @Binding var isChoosingSource: Bool
    @Binding var source: NoopLabPhotoSource?
    let title: String
    let onPhoto: ([NoopPickedLabPhoto]) -> Void

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                title,
                isPresented: $isChoosingSource,
                titleVisibility: .visible
            ) {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button("Take a photo") { source = .camera }
                }
                Button("Choose from Photos") { source = .library }
                Button("Cancel", role: .cancel) {}
            }
            .sheet(item: $source) { selectedSource in
                NoopLabPhotoPicker(source: selectedSource) { photos in
                    source = nil
                    if !photos.isEmpty { onPhoto(photos) }
                }
                .ignoresSafeArea()
                .noopSheetPane()
            }
    }
}

extension View {
    func noopLabPhotoDoor(
        isChoosingSource: Binding<Bool>,
        source: Binding<NoopLabPhotoSource?>,
        title: String = "Add lab results",
        onPhoto: @escaping ([NoopPickedLabPhoto]) -> Void
    ) -> some View {
        modifier(NoopLabPhotoDoor(
            isChoosingSource: isChoosingSource,
            source: source,
            title: title,
            onPhoto: onPhoto
        ))
    }
}

/// The camera (one page) or the library (every page of a report at once, in the order picked).
struct NoopLabPhotoPicker: UIViewControllerRepresentable {
    let source: NoopLabPhotoSource
    let completion: ([NoopPickedLabPhoto]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(completion: completion) }

    func makeUIViewController(context: Context) -> UIViewController {
        switch source {
        case .camera:
            let picker = UIImagePickerController()
            picker.sourceType = .camera
            picker.cameraCaptureMode = .photo
            picker.delegate = context.coordinator
            return picker
        case .library:
            var configuration = PHPickerConfiguration(photoLibrary: .shared())
            configuration.filter = .images
            configuration.selectionLimit = 20
            configuration.selection = .ordered
            configuration.preferredAssetRepresentationMode = .current
            let picker = PHPickerViewController(configuration: configuration)
            picker.delegate = context.coordinator
            return picker
        }
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate, PHPickerViewControllerDelegate {
        let completion: ([NoopPickedLabPhoto]) -> Void

        init(completion: @escaping ([NoopPickedLabPhoto]) -> Void) {
            self.completion = completion
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            completion([])
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let url = info[.imageURL] as? URL,
               let data = try? Data(contentsOf: url) {
                completion([NoopPickedLabPhoto(data: data, filename: url.lastPathComponent)])
                return
            }
            guard let image = info[.originalImage] as? UIImage,
                  let data = image.jpegData(compressionQuality: 1) else {
                completion([])
                return
            }
            completion([NoopPickedLabPhoto(data: data, filename: "Camera photo")])
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            guard !results.isEmpty else {
                completion([])
                return
            }
            var loaded = [NoopPickedLabPhoto?](repeating: nil, count: results.count)
            let group = DispatchGroup()
            for (index, result) in results.enumerated() {
                let provider = result.itemProvider
                let suggestedName = provider.suggestedName
                group.enter()
                provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, _ in
                    defer { group.leave() }
                    guard let url, let data = try? Data(contentsOf: url) else { return }
                    let filename = suggestedName.flatMap { $0.isEmpty ? nil : $0 } ?? url.lastPathComponent
                    DispatchQueue.main.async { loaded[index] = NoopPickedLabPhoto(data: data, filename: filename) }
                }
            }
            group.notify(queue: .main) {
                // After the loads' own main-queue writes, which were queued first.
                DispatchQueue.main.async { self.completion(loaded.compactMap { $0 }) }
            }
        }
    }
}
