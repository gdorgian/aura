import Foundation
import SwiftUI
import UIKit
import UserNotifications
import PhotosUI
import AVFoundation
import StrandAnalytics
import StrandDesign
import WhoopStore

// MARK: Everything logged

extension NoopAct5Screens {
    var historyScreen: some View {
        let days = filteredHistory
        // A split window (the iPhone Duo open): the filters, the month and the two newest days before the fold,
        // kept in view, the older days after it. The filters and the month alone left the lower half of that side
        // empty (Duo review, 17 Dec 2026); the older days stay lazy.
        let beside = window.panes(margin: NoopSpace.gutter) == nil ? 0 : 2
        return NoopScreen(topInset: 56, columns: true) {
            NoopSpreadStack(spacing: 13) {
                act5BackHeader("Nutrition") { navigation.back(or: .nutrition) }
                pageCopy("Sessions, sleeps and every coffee, in one list. This is where the + button's taps end up.")
                    .padding(.bottom, 6)

                HStack(spacing: 6) {
                    ForEach(["All", "Sessions", "Sleep", "Logs"], id: \.self) { filter in
                        Button { historyFilter = filter } label: {
                            Text(filter.noopLocalized)
                                .font(NoopHTMLFont.sans(NoopType.caption, weight: .medium))
                                .foregroundStyle(historyFilter == filter ? Self.blushLight : NoopHTMLColor.copy)
                                .padding(.horizontal, 13)
                                .frame(minHeight: 40)
                                .background(historyFilter == filter ? Self.blush.opacity(0.18) : Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous).stroke(historyFilter == filter ? Self.blush.opacity(0.4) : Color.white.opacity(0.07), lineWidth: 0.5))
                        }
                        .buttonStyle(NoopPlainHitStyle())
                    }
                }

                HStack(spacing: 9) {
                    historyMetricTile("\(history.monthSessions)", label: String(localized: "sessions in \(history.monthName.noopLocalized)"))
                    historyMetricTile(NoopRestRecord.duration(Double(history.monthMovingMin)), label: "moving")
                    historyMetricTile(history.monthStrain.map(noopStrainShort) ?? "—", label: "avg strain")
                }

                if beside > 0, !days.isEmpty {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(days.prefix(beside)) { historyDay($0) }
                    }
                    .padding(.top, 3)
                }
            } content: {
                // Lazy: 60 days of rows were all built on open; only the days in sight are built now (9 Dec 2026).
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(days.dropFirst(beside)) { historyDay($0) }
                }

                // An empty list says how to fill it; once anything is logged, the note says how it is ordered.
                if history.loaded && liveHistoryDays.isEmpty {
                    Text("Nothing logged yet. Tap + to log a workout, a coffee or a measurement.")
                        .font(NoopHTMLFont.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy).lineSpacing(4).padding(.horizontal, 2)
                } else {
                    Text("Grouped by day, newest first. Sleeps sit in the same list as sessions because they are the same kind of fact about your week.")
                        .font(NoopHTMLFont.sans(NoopType.caption)).foregroundStyle(NoopQuietInk()).lineSpacing(4).padding(.horizontal, 2)
                }
            }
        }
    }

    /// One day of the list: its name and summary over its rows.
    private func historyDay(_ day: NoopA5HistoryDay) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(day.day.noopLocalized).font(NoopHTMLFont.sans(NoopType.caption, weight: .semibold)).foregroundStyle(NoopHTMLColor.inkSoft)
                Spacer()
                Text(day.summary.noopLocalized).font(NoopHTMLFont.sans(NoopType.eyebrow)).foregroundStyle(NoopQuietInk())
            }
            .padding(.horizontal, 2)
            dividedCard {
                VStack(spacing: 0) {
                    ForEach(Array(day.items.enumerated()), id: \.offset) { index, item in
                        historyRow(item)
                        if index < day.items.count - 1 { Divider().overlay(NoopHTMLColor.border) }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    /// Change 4. A session row with an identity opens its record; a sleep row opens the night.
    /// Everything else is inert, and only rows that navigate carry a chevron.
    @ViewBuilder
    func historyRow(_ item: NoopA5HistoryItem) -> some View {
        let glyphTint: Color = item.kind == .log
            ? Color(hex: 0x7F8A85)
            : item.kind == .sleep ? Self.lavender : NoopHTMLColor.blue
        Button {
            if item.kind == .sleep {
                if let date = item.date {
                    // Open the night itself on Rest, which reads it in full.
                    let back = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: date),
                                                               to: Calendar.current.startOfDay(for: Date())).day ?? 0
                    navigation.selectedRestDay = max(0, back)
                    navigation.reset(to: .rest)
                }
            } else if let start = item.sessionStart {
                navigation.openSession(startTs: start)
            }
        } label: {
            HStack(spacing: 12) {
                Group {
                    switch item.icon {
                    case .glyph(let name): NoopCanonicalGlyph(name: name, size: 18, color: glyphTint)
                    case .sport(let sport): NoopSportIcon(sport: sport, size: 16, color: glyphTint)
                    }
                }
                .frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.footnote, weight: item.kind == .log ? .regular : .semibold))
                        .foregroundStyle(item.kind == .log ? NoopHTMLColor.inkSoft : NoopHTMLColor.ink)
                    Text(item.detail.noopLocalized)
                        .font(NoopHTMLFont.sans(NoopType.eyebrow))
                        .foregroundStyle(NoopQuietInk())
                }
                Spacer()
                Text(item.value.noopLocalized)
                    .font(NoopHTMLFont.sans(NoopType.caption))
                    .foregroundStyle(NoopQuietInk())
                if item.opensSomething {
                    NoopFixedChevron(direction: .right, color: NoopHTMLColor.chevronDim)
                }
            }
            .frame(minHeight: 55)
            .contentShape(Rectangle())
        }
        .buttonStyle(NoopHTMLPressStyle())
        .disabled(!item.opensSomething)
    }

    /// The measured list in the prototype's row shapes. A session row opens that session's page.
    var liveHistoryDays: [NoopA5HistoryDay] {
        (history.days ?? []).map { day in
            NoopA5HistoryDay(day: day.label, summary: "", items: day.entries.map { e in
                switch e.kind {
                case .session:
                    NoopA5HistoryItem(kind: .session, name: e.name, detail: e.detail, value: e.value,
                                      icon: .sport(e.sport ?? e.name),
                                      sessionStart: Int(e.date.timeIntervalSince1970))
                case .sleep:
                    NoopA5HistoryItem(kind: .sleep, name: e.name, detail: e.detail, value: e.value, icon: .glyph(.bed),
                                      date: e.date)
                case .log:
                    NoopA5HistoryItem(kind: .log, name: e.name, detail: e.detail, value: e.value, icon: .glyph(.check))
                }
            })
        }
    }

    var filteredHistory: [NoopA5HistoryDay] {
        (liveHistoryDays).compactMap { day in
            let items = day.items.filter { item in
                historyFilter == "All" ||
                    (historyFilter == "Sessions" && item.kind == .session) ||
                    (historyFilter == "Sleep" && item.kind == .sleep) ||
                    (historyFilter == "Logs" && item.kind == .log)
            }
            guard !items.isEmpty else { return nil }
            let sessions = items.filter { $0.kind == .session }.count
            let sleeps = items.filter { $0.kind == .sleep }.count
            let logs = items.filter { $0.kind == .log }.count
            var parts: [String] = []
            if sessions > 0 { parts.append(sessions == 1 ? String(localized: "1 session") : String(localized: "\(sessions) sessions")) }
            if sleeps > 0 { parts.append(sleeps == 1 ? String(localized: "sleep") : String(localized: "\(sleeps) sleeps")) }
            if logs > 0 { parts.append(logs == 1 ? String(localized: "1 log") : String(localized: "\(logs) logs")) }
            return NoopA5HistoryDay(day: day.day, summary: parts.joined(separator: " · "), items: items)
        }
    }

    func historyMetricTile(_ value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value.noopLocalized)
                .font(NoopHTMLFont.outfit(NoopType.title3, weight: .light))
                .tracking(-0.6)
                .monospacedDigit()
            Text(label.noopLocalized)
                .font(NoopHTMLFont.sans(NoopType.eyebrow))
                .foregroundStyle(NoopQuietInk())
        }
        .padding(.horizontal, 14)
        .padding(.top, 13)
        .frame(maxWidth: .infinity, minHeight: 79, maxHeight: 79, alignment: .topLeading)
        .background(NoopThemeFill(), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(NoopHTMLColor.border, lineWidth: 0.5))
    }
}

enum NoopA5HistoryKind: Equatable { case session, sleep, log }

struct NoopA5HistoryItem {
    let kind: NoopA5HistoryKind
    let name: String
    let detail: String
    let value: String
    /// Sleep and log rows draw Aura's line icon; a session row draws its sport's figure, as Fitness does.
    enum Icon { case glyph(NoopCanonicalGlyphName), sport(String) }
    let icon: Icon
    /// Change 4. Written when the session is logged. A row without one has no record to open, keeps
    /// no chevron, and does nothing — the honest state for anything logged before this existed.
    /// Sleep rows carry no workout and open the night instead.
    /// When the session started, so its row opens the session's own page.
    var sessionStart: Int? = nil
    /// When the night ended, so a sleep row can open that night on Rest.
    var date: Date? = nil

    var opensSomething: Bool { kind == .sleep || sessionStart != nil }
}

struct NoopA5HistoryDay: Identifiable {
    /// The day's label is one per calendar day. A fresh UUID gave every day a new identity on each
    /// redraw, so the lazy list threw away the days it had built and measured (9 Dec 2026).
    var id: String { day }
    let day: String
    let summary: String
    let items: [NoopA5HistoryItem]
}
