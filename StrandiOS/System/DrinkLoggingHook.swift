import Foundation

/// What a one-tap drink log does, wherever it comes from: the Control Center button, the Water widget
/// (`LogDrinkIntent`) and "Log water" through Siri, Shortcuts or the Action button (`LogItemIntent`).
/// Logs the drink, refreshes the widgets, re-plans water reminders and answers with the day so far. With water
/// tracking off it logs nothing and says so.
@MainActor
enum DrinkLoggingHook {
    static func install() {
        DrinkLogging.log = { raw, ml in await log(raw, ml: ml) }
    }

    static func log(_ raw: String, ml: Int?) async -> String {
        // Water tracking off: the Control Center button, the widget's button, Siri and an old reminder's button
        // all end here, and none of them writes.
        guard NoopHydration.on else { return String(localized: "Water tracking is off. Turn it on in Aura's Settings, under Look and feel.") }
        // iOS may have just launched the app to run this; give the model a moment to appear.
        var model = AppModel.shared
        for _ in 0..<40 where model == nil {
            try? await Task.sleep(for: .milliseconds(200))
            model = AppModel.shared
        }
        guard let model else { return String(localized: "Aura isn't ready yet. Open it once, then try again.") }
        let drink = HydrationDrink(rawValue: raw) ?? .water
        let amount = ml ?? (drink == .water ? model.repo.usualGlassMl() : drink.usualSize)
        let logged = await model.repo.logDrink(drink, ml: amount)
        guard logged.entry != nil else { return String(localized: "That didn't save. Open Aura to try again.") }
        let day = NoopCycleDay.day()
        let total = await model.repo.hydrationCountedTotal(day: day)
        let need = await model.repo.hydrationNeed(day: day, sex: model.profile.sex)
        await WidgetPanelsPublisher.publish(from: model, force: true)
        // In the background no view is there to see `hydrationSeq` move, so the reminders re-plan here too.
        await WaterReminders.plan(repo: model.repo, sex: model.profile.sex)
        func litres(_ ml: Double) -> String { (ml / 1000).formatted(.number.precision(.fractionLength(1))) }
        return String(localized: "Logged \(amount) ml \(drink.name.lowercased()). \(litres(total)) of \(litres(need)) L today.")
    }
}
