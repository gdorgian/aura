#if os(iOS)
import Foundation
import StrandAnalytics
import WidgetKit

extension SoberOutside {
    /// What may leave the app of `shown`: the newest counter that runs, whatever else is open or resting.
    @MainActor
    static func of(_ shown: SoberStore.Shown, details: Bool, locked: Bool, now: Date = Date()) -> SoberOutside? {
        if locked { return SoberOutside(locked: true) }
        let at = Int(now.timeIntervalSince1970)
        // The same one whether an urge is open or not: a widget that changed with it would say so.
        guard let front = shown.counters.filter({ $0.since <= at }).max(by: { $0.started < $1.started }) ?? shown.counters.first else { return nil }
        var steps = SoberMath.reached(since: front.since, now: at).suffix(1).map { $0 }
        for _ in 0..<4 {
            let from = steps.last.map { SoberMath.date(of: $0, since: front.since) } ?? front.since
            steps.append(SoberMath.next(since: front.since, now: from))
        }
        return SoberOutside(counter: .init(since: front.since, steps: steps.map {
            .init(days: $0, at: SoberMath.date(of: $0, since: front.since), name: NoopSoberText.milestone($0))
        }, title: details ? front.target.title.noopLocalized : nil))
    }
}

extension SoberStore {
    /// Brings the widgets in line with the counters, the lock and "Show details". Nothing is written before the store was
    /// read, or while a picture's sample is up.
    func publishOutside() {
        guard readable, sample == nil else { return }
        let next = SoberOutside.of(shown, details: UserDefaults.standard.bool(forKey: SoberNoticeChoices.detailsKey), locked: SoberLock.shared.isOn)
        if SoberOutside.save(next) { WidgetCenter.shared.reloadTimelines(ofKind: SoberOutside.kind) }
    }
}
#endif
