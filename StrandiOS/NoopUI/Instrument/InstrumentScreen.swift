#if os(iOS)
import SwiftUI
import UIKit
import StrandAnalytics
import WhoopStore

// MARK: - Act 9 · The instrument

/// The Instrument is entered from Trends; it deliberately does not add a sixth tab. The fixture
/// below is the prototype's deterministic 258-night record and is visible only through the
/// Debug-only `--demo-seed` shell. Release data is supplied by the verified app shell instead.
enum NoopInstrumentLoadState { case waiting, loading, ready, empty, partial, unavailable }

struct NoopAct9Screens: View {
    var navigation: NoopNavigation
    let data: NoopInstrumentData
    var loadState: NoopInstrumentLoadState = .ready
    var retry: (() -> Void)?
    @AppStorage("noop.schedule.kind") private var scheduleKind = "mostly-nights"
    @AppStorage(UnitPrefs.systemKey) private var bodyUnits = UnitSystem.metric.rawValue
    @AppStorage("noop.act9.range") private var rangeRaw = NoopInstrumentRange.thirty.rawValue
    @SceneStorage("noop.act9.end-day") private var endDayRaw = ""
    @Environment(Repository.self) private var repo

    init(navigation: NoopNavigation, data: NoopInstrumentData, loadState: NoopInstrumentLoadState = .ready, retry: (() -> Void)? = nil) {
        self.navigation = navigation
        self.data = data
        self.loadState = loadState
        self.retry = retry
    }

    private var presentedData: NoopInstrumentData {
        let _ = bodyUnits
        return data.adjustedForSchedule(
            isNightWorker: NoopScheduleInference.isNightWorker(kind: scheduleKind)
        )
    }

    private var range: Binding<NoopInstrumentRange> {
        Binding(
            get: {
                if overviewWindow != nil { return .overview }
                let requested = NoopInstrumentRange(rawValue: rangeRaw).flatMap { $0 == .overview ? nil : $0 } ?? .ninety
                return requested.isAvailable(total: presentedData.historyCount) ? requested : .all
            },
            set: {
                if let overviewWindow { endDayRaw = Self.dayKey(overviewWindow.end) }
                navigation.instrumentOverviewWindow = nil
                rangeRaw = $0.rawValue
            }
        )
    }

    private var overviewWindow: NoopInstrumentOverviewWindow? {
        guard let context = navigation.instrumentOverviewWindow, context.deviceId == repo.deviceId else { return nil }
        return context
    }

    private static func dayKey(_ date: Date) -> String {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    private var selectedEnd: Date? {
        if let overviewWindow { return overviewWindow.end }
        guard let first = presentedData.historyDates.compactMap({ $0 }).first,
              let last = presentedData.historyDates.compactMap({ $0 }).last else { return nil }
        let requested = HistoryDateWindow.date(dayKey: endDayRaw) ?? last
        return min(last, max(first, requested))
    }

    private var windowData: NoopInstrumentData {
        if let overviewWindow { return presentedData.between(start: overviewWindow.start, end: overviewWindow.end) }
        return selectedEnd.map { presentedData.ending(on: $0) } ?? presentedData
    }

    private var windowContext: NoopInstrumentWindowContext? {
        let dates = presentedData.historyDates.compactMap { $0 }
        guard let first = dates.first, let last = dates.last, let end = selectedEnd,
              let window = HistoryDateWindow(endingOn: end, dayCount: range.wrappedValue.requestedDayCount,
                                             firstDay: first, calendar: .current) else { return nil }
        return NoopInstrumentWindowContext(first: first, last: last, start: overviewWindow?.start ?? window.start, end: end,
                                            totalDays: presentedData.historyCount,
                                            step: overviewWindow.map { max(1, Calendar.current.dateComponents([.day], from: $0.start, to: $0.end).day.map { $0 + 1 } ?? 1) }
                                                ?? range.wrappedValue.requestedDayCount ?? max(1, dates.count)) { date in
            if let overviewWindow {
                let offset = Calendar.current.dateComponents([.day], from: overviewWindow.end, to: date).day ?? 0
                let start = Calendar.current.date(byAdding: .day, value: offset, to: overviewWindow.start) ?? date
                navigation.instrumentOverviewWindow = .init(start: start, end: date, metricKey: overviewWindow.metricKey,
                                                            weeklySummary: nil, deviceId: overviewWindow.deviceId)
            } else {
                endDayRaw = Calendar.current.isDate(date, inSameDayAs: last) ? "" : Self.dayKey(date)
            }
        }
    }

    var body: some View {
        Group {
            if data.historyCount == 0 && (loadState == .waiting || loadState == .loading || loadState == .unavailable) {
                NoopScreen(topInset: 56) {
                    VStack(alignment: .leading, spacing: 16) {
                        NoopInstrumentBackHeader(label: "Trends") { navigation.back(or: .trends) }
                        Text(loadState == .unavailable ? "History could not be loaded" : "Loading recorded history")
                            .font(NoopHTMLFont.outfit(25)).foregroundStyle(NoopHTMLColor.ink)
                        if loadState == .unavailable {
                            Text("Your saved history has not been changed. Try again to read it.")
                                .font(NoopHTMLFont.sans(13)).foregroundStyle(NoopHTMLColor.copy)
                            Button("Try again") { retry?() }.frame(minHeight: 44).buttonStyle(NoopPlainHitStyle())
                        } else { historySkeleton }
                    }
                }
            } else {
                screens
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if loadState == .partial {
                            HStack(spacing: 12) {
                                Text("Some history could not be refreshed. Available readings are shown.")
                                    .font(NoopHTMLFont.sans(11.5)).foregroundStyle(NoopHTMLColor.warm)
                                    .fixedSize(horizontal: false, vertical: true)
                                Button("Try again") { retry?() }
                                    .font(NoopHTMLFont.sans(12, weight: .semibold))
                                    .frame(minWidth: 44, minHeight: 44).buttonStyle(NoopPlainHitStyle())
                            }
                            .padding(.horizontal, 12).frame(maxWidth: .infinity).background(NoopThemeFill())
                        }
                    }
            }
        }
            .environment(\.noopInstrumentWindow, windowContext)
            .noopPageTopics()
            .onChange(of: repo.deviceId) { _ in
                endDayRaw = ""
                navigation.instrumentOverviewWindow = nil
            }
    }

    /// The shape of the history page while it is read: range chips, a chart card, metric rows.
    private var historySkeleton: some View {
        VStack(alignment: .leading, spacing: NoopSpace.cardGap) {
            HStack(spacing: NoopSpace.xs) {
                ForEach(0..<3, id: \.self) { _ in NoopSkeletonBlock(width: 64, height: 32, radius: 16) }
            }
            NoopSkeletonBlock(height: 200, radius: NoopRadius.panel)
            ForEach(0..<3, id: \.self) { _ in NoopSkeletonBlock(height: 64, radius: NoopRadius.card) }
        }
        .noopSkeleton()
    }

    @ViewBuilder private var screens: some View {
        // All signals and its one-signal sheet were retired: every marker has one
        // sheet, and Trends lists them. Compare stays, opened from Trends.
        switch navigation.route {
        case .instrumentRaw, .instrumentCapture:
            NoopInstrumentRawScreen(navigation: navigation)
        default:
            NoopInstrumentCompareScreen(navigation: navigation, range: range, data: windowData)
        }
    }
}
#endif
