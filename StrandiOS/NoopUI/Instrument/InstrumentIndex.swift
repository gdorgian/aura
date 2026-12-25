#if os(iOS)
import SwiftUI
import UIKit
import StrandAnalytics
import WhoopStore

struct NoopInstrumentWindowContext {
    let first: Date
    let last: Date
    let start: Date
    let end: Date
    let totalDays: Int
    let step: Int
    let setEnd: (Date) -> Void
}

struct NoopInstrumentWindowKey: EnvironmentKey {
    static let defaultValue: NoopInstrumentWindowContext? = nil
}

extension EnvironmentValues {
    var noopInstrumentWindow: NoopInstrumentWindowContext? {
        get { self[NoopInstrumentWindowKey.self] }
        set { self[NoopInstrumentWindowKey.self] = newValue }
    }
}

struct NoopInstrumentDateNavigation: View {
    let window: NoopInstrumentWindowContext
    var range: Binding<NoopInstrumentRange>?
    var availableDays = 0
    @State private var choosingDate = false

    private var earlier: Date? { Calendar.current.date(byAdding: .day, value: -window.step, to: window.end).map { max($0, window.first) } }
    private var later: Date? { Calendar.current.date(byAdding: .day, value: window.step, to: window.end).map { min($0, window.last) } }
    private var label: String {
        let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("d MMM y")
        return "\(f.string(from: window.start)) – \(f.string(from: window.end))"
    }

    var body: some View {
        VStack(spacing: 5) {
            if let range {
                HStack(spacing: 2) {
                    footerStep(.left, enabled: window.end > window.first) {
                        if let earlier { window.setEnd(earlier) }
                    }
                    ForEach(NoopInstrumentRange.allCases.filter { $0 != .overview }) { item in
                        Button {
                            noopWithAnimation(NoopMotion.swap) { range.wrappedValue = item }
                        } label: {
                            Text(item.label.noopLocalized).lineLimit(1).minimumScaleFactor(0.8)
                                .font(NoopHTMLFont.sans(12.5, weight: .semibold))
                                .foregroundStyle(item == range.wrappedValue ? NoopHTMLColor.ink : NoopHTMLColor.copy)
                                .frame(maxWidth: .infinity).frame(minHeight: 44)
                                .background(item == range.wrappedValue ? Color.white.opacity(0.09) : .clear, in: Capsule())
                        }
                        .disabled(!item.isAvailable(total: availableDays))
                        .opacity(item.isAvailable(total: availableDays) ? 1 : 0.4)
                        .accessibilityAddTraits(item == range.wrappedValue ? .isSelected : [])
                    }
                    footerStep(.right, enabled: window.end < window.last) {
                        if let later { window.setEnd(later) }
                    }
                }
                .padding(3)
                .background(Color.white.opacity(0.04), in: Capsule())
                Button { choosingDate = true } label: {
                    Label(label, systemImage: "calendar").frame(minHeight: 44)
                }
                .accessibilityLabel("Choose dates, \(label)")
            } else {
                legacyNavigation
            }
        }
        .font(NoopHTMLFont.sans(11.5))
        .foregroundStyle(NoopHTMLColor.copy)
        .buttonStyle(NoopPlainHitStyle())
        .sheet(isPresented: Binding(get: { choosingDate && range == nil }, set: { choosingDate = $0 })) { calendarSheet }
        .navigationDestination(isPresented: Binding(get: { choosingDate && range != nil }, set: { choosingDate = $0 })) {
            calendarSheet.toolbar(.hidden, for: .navigationBar)
        }
    }

    private func footerStep(_ direction: NoopFixedChevron.Direction, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button { noopWithAnimation(NoopMotion.swap) { action() } } label: {
            NoopFixedChevron(direction: direction, color: enabled ? NoopHTMLColor.inkSoft : NoopHTMLColor.chevronDim)
                .frame(width: 34, height: 44)
        }
        .disabled(!enabled)
        .accessibilityLabel(direction == .left ? "Previous date window" : "Next date window")
    }

    private var legacyNavigation: some View {
        HStack(spacing: 4) {
            Button { if let earlier { window.setEnd(earlier) } } label: {
                Image(systemName: "chevron.left").frame(width: 36, height: 44)
            }
            .disabled(window.end <= window.first)
            .accessibilityLabel("Previous date window")
            Spacer(minLength: 0)
            Button { choosingDate = true } label: {
                HStack(spacing: 7) {
                    Image(systemName: "calendar")
                    Text(label.noopLocalized).multilineTextAlignment(.center)
                }
                .frame(minHeight: 44)
            }
            .accessibilityLabel("Choose dates, \(label)")
            Spacer(minLength: 0)
            Button { if let later { window.setEnd(later) } } label: {
                Image(systemName: "chevron.right").frame(width: 36, height: 44)
            }
            .disabled(window.end >= window.last)
            .accessibilityLabel("Next date window")
        }
        .font(NoopHTMLFont.sans(11.5))
        .foregroundStyle(NoopHTMLColor.copy)
        .buttonStyle(NoopPlainHitStyle())
    }

    private var calendarSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Choose dates").font(NoopHTMLFont.sheetTitle)
                Spacer()
                Button("Done") { choosingDate = false }.frame(minWidth: 44, minHeight: 44)
            }
            DatePicker("Period ending", selection: Binding(get: { window.end }, set: window.setEnd),
                       in: window.first...window.last, displayedComponents: .date)
                .datePickerStyle(.graphical)
            Button("Return to latest") { window.setEnd(window.last); choosingDate = false }
                .frame(minHeight: 44)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(NoopHTMLColor.ink)
        .tint(NoopHTMLColor.night)
        .background(NoopCanvasFill())
        .noopSheet()
        .preferredColorScheme(.dark)
    }
}

struct NoopInstrumentRangeControl: View {
    @Environment(\.noopInstrumentWindow) private var dateWindow
    @Binding var range: NoopInstrumentRange
    let worn: Int
    let availableDays: Int
    var chartFooter = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if chartFooter, let dateWindow {
                NoopInstrumentDateNavigation(window: dateWindow, range: $range, availableDays: dateWindow.totalDays)
            } else {
                rangePicker
            }
        }
    }

    private var rangePicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            if range == .overview {
                Text("TRENDS PERIOD")
                    .font(NoopHTMLFont.sans(10, weight: .semibold))
                    .noopCapsTracking(1.2)
                    .foregroundStyle(NoopQuietInk())
            }
            NoopInstrumentRangeTabs(range: $range, availableDays: dateWindow?.totalDays ?? availableDays)
            if let dateWindow { NoopInstrumentDateNavigation(window: dateWindow) }

            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("\(worn)")
                    .font(NoopHTMLFont.outfit(17, weight: .light))
                    .monospacedDigit()
                    .foregroundStyle(NoopHTMLColor.ink)
                Text(note.noopLocalized)
                    .font(NoopHTMLFont.sans(12))
                    .foregroundStyle(Color(hex: 0x7F8A85))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 3)
        }
    }

    private var note: String {
        switch range {
        case .overview:
            "recorded days within the dates opened from Trends"
        case .all:
            String(localized: "recorded days across \(availableDays) calendar days")
        case .year:
            if range.isAvailable(total: availableDays) {
                "recorded days in this 365-day window"
            } else {
                "recorded days in the available history"
            }
        case .thirty, .ninety, .halfYear:
            String(localized: "recorded days in this \(range.requestedDayCount ?? availableDays)-day window")
        }
    }
}

struct NoopInstrumentRangeTabs: View {
    @Binding var range: NoopInstrumentRange
    let availableDays: Int

    var body: some View {
        HStack(spacing: 0) {
            ForEach(NoopInstrumentRange.allCases.filter { $0 != .overview }) { item in
                Button {
                    guard item.isAvailable(total: availableDays) else { return }
                    noopWithAnimation(NoopMotion.swap) { range = item }
                } label: {
                    Text(item.label.noopLocalized)
                        .font(NoopHTMLFont.sans(12.5, weight: .semibold))
                        .foregroundStyle(item == range ? Color(hex: 0xC6CEE8) : item.isAvailable(total: availableDays) ? NoopHTMLColor.copy : NoopHTMLColor.ink.opacity(0.38))
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 38)
                        .background(item == range ? NoopHTMLColor.night.opacity(0.20) : .clear, in: RoundedRectangle(cornerRadius: NoopRadius.control, style: .continuous))
                }
                .buttonStyle(NoopHTMLPressStyle())
                .disabled(!item.isAvailable(total: availableDays))
                .accessibilityAddTraits(item == range ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: NoopRadius.control + 3, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: NoopRadius.control + 3, style: .continuous).stroke(Color.white.opacity(0.07), lineWidth: 0.5))
    }
}

struct NoopInstrumentBackHeader: View {
    @Environment(\.noopBackLabel) private var actualParent
    let label: String
    let action: () -> Void

    init(label: String, action: @escaping () -> Void) {
        self.label = label
        self.action = action
    }

    var body: some View {
        HStack(spacing: 12) {
            NoopBackButton(action: action)
            .accessibilityLabel("Back to \(actualParent ?? label)")
            NoopBackTitle(actualParent ?? label)
            Spacer()
        }
        .padding(.horizontal, -2)
        .padding(.bottom, 16)
    }
}
#endif
