import Foundation

/// What a capsule tap on the Stacks widget does (`TakeStackItemIntent`): ticks that supplement off in today's
/// log, or back on, through the same store the Stacks card uses, which then republishes the widgets.
@MainActor
enum StacksLoggingHook {
    static func install() {
        StacksLogging.toggle = { id in await toggle(id) }
    }

    static func toggle(_ id: String) async {
        // iOS may have just launched the app to run this; give the model a moment to appear.
        var model = AppModel.shared
        for _ in 0..<40 where model == nil {
            try? await Task.sleep(for: .milliseconds(200))
            model = AppModel.shared
        }
        guard let model else { return }
        let store = NoopStacksStore.shared
        // Read today's log first, so the tap flips what is really there.
        await store.reload(repo: model.repo)
        guard let item = store.items.first(where: { $0.id == id }) else { return }
        await store.toggle(item, repo: model.repo, navigation: nil)
    }
}
