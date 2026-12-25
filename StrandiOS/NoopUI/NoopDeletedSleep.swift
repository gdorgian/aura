import SwiftUI

/// Sleep the wearer deleted (3 Nov 2026). A deleted night is kept out of re-detection; this is where it
/// comes back, recomputed from the strap's raw data while the phone still holds it.
struct NoopDeletedSleepScreen: View {
    let repo: Repository
    let reanalyze: () async -> Void
    let close: () -> Void
    @State private var windows: [(start: Int, end: Int)] = []
    @State private var working: Int?
    @State private var marks: [NotSleepMarks.Mark] = []
    @State private var loaded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Aura won't detect these again. Bring one back and it is read again from the recorded data, if the phone still has it.")
                    .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                    .fixedSize(horizontal: false, vertical: true)
                if loaded && windows.isEmpty && marks.isEmpty {
                    NoopExerciseEmpty(text: "Sleep you delete, or mark as awake, is listed here so you can bring it back.")
                }
                VStack(spacing: 0) {
                    ForEach(Array(windows.enumerated()), id: \.element.start) { index, window in
                        if index > 0 { Divider().overlay(NoopHTMLColor.border) }
                        row(window)
                    }
                }
                .padding(.horizontal, 14)
                .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                .opacity(windows.isEmpty ? 0 : 1)
                // Time marked "This wasn't sleep" (4 Nov 2026): kept, only hidden; Bring back shows it again.
                if !marks.isEmpty {
                    NoopLabeledSection(title: "Marked as awake") {
                        VStack(spacing: 0) {
                            ForEach(Array(marks.enumerated()), id: \.element.start) { index, mark in
                                if index > 0 { Divider().overlay(NoopHTMLColor.border) }
                                markRow(mark)
                            }
                        }
                        .padding(.horizontal, 14)
                        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: NoopRadius.card, style: .continuous))
                    }
                }
            }
            .padding(.horizontal, NoopSpace.l)
            .padding(.bottom, NoopSpace.xxl)
        }
        .noopSheetHeader { NoopSheetHeader(title: "Deleted sleep", close: close) }
        .task {
            windows = repo.dismissedSleepManagementWindows()
            marks = NotSleepMarks.all().sorted { $0.end > $1.end }
            loaded = true
        }
    }

    private func row(_ window: (start: Int, end: Int)) -> some View {
        let start = Date(timeIntervalSince1970: TimeInterval(window.start))
        let end = Date(timeIntervalSince1970: TimeInterval(window.end))
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(start.formatted(.dateTime.weekday(.wide).day().month()))
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Text("\(start.formatted(date: .omitted, time: .shortened))–\(end.formatted(date: .omitted, time: .shortened))")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
            Spacer()
            NoopActionButton(title: "Bring back", variant: .secondary, size: .small) {
                working = window.start
                NoopHaptics.play(.tick)
                Task {
                    await repo.allowSleepReDetection(startTs: window.start, endTs: window.end)
                    await reanalyze()
                    windows = repo.dismissedSleepManagementWindows()
                    working = nil
                    NoopHaptics.play(.save)
                }
            }
            .disabled(working != nil)
            .opacity(working == window.start ? 0.5 : 1)
        }
        .padding(.vertical, 12)
    }

    private func markRow(_ mark: NotSleepMarks.Mark) -> some View {
        let start = Date(timeIntervalSince1970: TimeInterval(mark.start))
        let end = Date(timeIntervalSince1970: TimeInterval(mark.end))
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(start.formatted(.dateTime.weekday(.wide).day().month()))
                    .font(NoopHTMLFont.sans(NoopType.subhead, weight: .semibold)).foregroundStyle(NoopHTMLColor.ink)
                Text("\(start.formatted(date: .omitted, time: .shortened))–\(end.formatted(date: .omitted, time: .shortened))")
                    .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            }
            Spacer()
            NoopActionButton(title: "Bring back", variant: .secondary, size: .small) {
                working = mark.start
                NoopHaptics.play(.tick)
                Task {
                    await repo.unmarkNotSleep(start: mark.start, end: mark.end)
                    await reanalyze()
                    marks = NotSleepMarks.all().sorted { $0.end > $1.end }
                    working = nil
                    NoopHaptics.play(.save)
                }
            }
            .disabled(working != nil)
            .opacity(working == mark.start ? 0.5 : 1)
        }
        .padding(.vertical, 12)
    }
}
