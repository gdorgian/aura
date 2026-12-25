import SwiftUI
import WhoopStore

/// Says so when Aura could not open the record as it was: either it rebuilt it (`StoreRecovery`), or it
/// still cannot open it and nothing is being saved. Never silent: a phone running without its record looks
/// normal while it keeps nothing.
struct StoreRecoveryNotice: ViewModifier {
    @Environment(Repository.self) private var repo
    @State private var notice: (title: String, message: String)?

    func body(content: Content) -> some View {
        content
            .task {
                let opened = await repo.storeHandle() != nil
                guard let path = try? StorePaths.defaultDatabasePath() else { return }
                if let report = StoreRecovery.pending(beside: path) {
                    notice = report.rowsKept == nil
                        ? (String(localized: "Aura started a new record"),
                           String(localized: "Your record could not be opened, so Aura started a new one. The old file is kept on this phone. Everything from now on is saved."))
                        : (String(localized: "Aura rebuilt your record"),
                           String(localized: "Your record was written in a way this version could not open, so Aura rebuilt it and brought your history across. Everything from now on is saved."))
                } else if !opened {
                    notice = (String(localized: "Aura cannot open your record"),
                              String(localized: "Nothing is being saved right now. Close Aura and open it again. If this comes back, shake your phone to send a bug report."))
                }
            }
            .alert(notice?.title ?? "", isPresented: Binding(
                get: { notice != nil }, set: { if !$0 { dismiss() } })) {
                Button("OK", role: .cancel) { dismiss() }
            } message: { Text(notice?.message ?? "") }
    }

    private func dismiss() {
        notice = nil
        if let path = try? StorePaths.defaultDatabasePath() { StoreRecovery.dismiss(beside: path) }
    }
}
