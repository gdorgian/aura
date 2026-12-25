#if os(iOS)
import SwiftUI
import PhotosUI

/// Paste a recipe or give a photo of it, and it becomes the recipe's name, servings and ingredients
/// (24 Dec 2026). Nothing is saved here: the recipe sheet shows every line to check first.
struct NoopRecipeImportSheet: View {
    let onRead: (RecipeAI.Reading) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var picked: PhotosPickerItem?
    @State private var taking = false
    @State private var reading: Task<Void, Never>?
    @State private var failure: String?
    @State private var canSee = false
    @FocusState private var typing: Bool

    private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: NoopSpace.m) {
                Text("Your own AI provider reads it. You see every ingredient and number before you save.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                TextField("", text: $text, prompt: Text("Paste or type the recipe").foregroundStyle(NoopQuietInk()), axis: .vertical)
                    .lineLimit(6...14)
                    .focused($typing)
                    .font(NoopHTMLFont.sans(NoopType.subhead)).foregroundStyle(NoopHTMLColor.ink)
                    .padding(NoopSpace.cardPadding)
                    .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                    .accessibilityLabel("Recipe text")
                if canSee {
                    HStack(spacing: NoopSpace.xs) {
                        Button { typing = false; taking = true } label: { NoopRecipeAddTile(title: "Take a photo", symbol: "camera.fill") }
                            .buttonStyle(NoopHTMLPressStyle())
                        PhotosPicker(selection: $picked, matching: .images) { NoopRecipeAddTile(title: "Choose a photo", symbol: "photo") }
                            .buttonStyle(NoopHTMLPressStyle())
                    }
                    .disabled(reading != nil)
                }
                if let failure {
                    Text(failure).font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.warm)
                        .fixedSize(horizontal: false, vertical: true)
                }
                NoopActionButton(title: reading == nil ? "Read the recipe" : "Reading the recipe…", enabled: reading == nil && words.count >= 10) {
                    typing = false
                    let words = words
                    run { try await RecipeAI.read(text: words) }
                }
            }
            .padding(.horizontal, NoopSpace.l).padding(.top, NoopSpace.s).padding(.bottom, NoopSpace.xxl)
        }
        .scrollDismissesKeyboard(.interactively)
        .noopSheetHeader {
            NoopSheetHeader(title: "Import a recipe", closeLabel: "Cancel") { dismiss() }
        }
        .background(NoopCanvasFill())
        .preferredColorScheme(.dark)
        .noopAnimation(NoopMotion.reveal, value: failure)
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil
            run {
                guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else { throw FoodAI.Failure.unreadable }
                return try await read(image)
            }
        }
        .fullScreenCover(isPresented: $taking) {
            NoopFoodCamera(canPhotograph: true, startMode: .photo) { result in
                taking = false
                if case .photo(let image) = result { run { try await read(image) } }
            }
        }
        .onAppear { canSee = FoodAI.canPhotograph }
        .onDisappear { if !taking { reading?.cancel() } }
    }

    private func read(_ image: UIImage) async throws -> RecipeAI.Reading {
        guard let jpeg = NoopFoodAISheet.jpeg(image) else { throw FoodAI.Failure.unreadable }
        return try await RecipeAI.read(jpeg: jpeg)
    }

    private func run(_ job: @escaping @MainActor () async throws -> RecipeAI.Reading) {
        guard reading == nil else { return }
        failure = nil
        reading = Task { @MainActor in
            defer { reading = nil }
            do {
                let read = try await job()
                guard !Task.isCancelled else { return }
                NoopHaptics.play(.save)
                onRead(read)
                dismiss()
            } catch {
                guard !Task.isCancelled else { return }
                let f = error as? FoodAI.Failure ?? .network
                failure = f == .unreadable ? String(localized: "No recipe found there. Try a clearer photo, or paste the text.") : f.message
            }
        }
    }
}
#endif
