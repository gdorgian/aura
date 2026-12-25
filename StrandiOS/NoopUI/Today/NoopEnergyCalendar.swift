#if os(iOS)
import EventKit
import StrandAnalytics
import SwiftUI

/// Today's energy peaks and dip in the wearer's calendar, one tap for the day. It asks for the narrowest grant,
/// adding only: iOS then lets Aura read no event, not even its own, so the day already added is remembered here.
enum NoopEnergyCalendar {
    /// The day last added (`Repository.localDayKey`). Rides backups (`BackupAuraState`): the calendar outlives a phone.
    static let dayKey = "noop.energy.calendarDay"
    /// Each block, centred on its time.
    static let length: TimeInterval = 3600

    struct Block: Equatable {
        let title: String
        let start: Date
    }

    enum Outcome { case added, denied, failed }

    /// What is still ahead today.
    static func blocks(_ r: DayAhead.Rhythm, now: Date) -> [Block] {
        let peak = String(localized: "Energy peak"), dip = String(localized: "Energy dip")
        return [(peak, r.morningPeak), (dip, r.dip), (peak, r.eveningPeak)].filter { $0.1 > now }
            .map { Block(title: $0.0, start: $0.1.addingTimeInterval(-length / 2)) }
    }

    /// iOS stops an app that asks without the reason in its Info.plist, so without it there is no button.
    static var available: Bool {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess, .writeOnly: true
        case .restricted: false
        default: Bundle.main.object(forInfoDictionaryKey: "NSCalendarsWriteOnlyAccessUsageDescription") != nil
        }
    }

    /// All of the day's blocks or none.
    @MainActor static func add(_ blocks: [Block]) async -> Outcome {
        let store = EKEventStore()
        let status = EKEventStore.authorizationStatus(for: .event)
        if status != .fullAccess, status != .writeOnly {
            guard (try? await store.requestWriteOnlyAccessToEvents()) == true else { return .denied }
        }
        guard let calendar = store.defaultCalendarForNewEvents else { return .failed }
        do {
            for block in blocks {
                let event = EKEvent(eventStore: store)
                event.calendar = calendar
                event.title = block.title
                event.startDate = block.start
                event.endDate = block.start.addingTimeInterval(length)
                event.availability = .free
                event.notes = String(localized: "Aura's estimate from your usual sleep.")
                try store.save(event, span: .thisEvent, commit: false)
            }
            try store.commit()
            return .added
        } catch {
            return .failed
        }
    }
}

/// The peaks and dip as one line under the Energy chart, and the tap that puts them in the calendar.
struct NoopEnergyRhythmRow: View {
    let rhythm: DayAhead.Rhythm

    @AppStorage(NoopEnergyCalendar.dayKey) private var addedDay = ""
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        let day = Repository.localDayKey(rhythm.dip)
        let blocks = NoopEnergyCalendar.blocks(rhythm, now: Date())
        VStack(alignment: .leading, spacing: NoopSpace.s) {
            Text("By your usual sleep, your body clock peaks around \(NoopEnergyLevel.clock(rhythm.morningPeak)) and \(NoopEnergyLevel.clock(rhythm.eveningPeak)) and dips around \(NoopEnergyLevel.clock(rhythm.dip)).")
                .noopCardFont(.sans(NoopType.footnote)).foregroundStyle(NoopHTMLColor.copy)
                .fixedSize(horizontal: false, vertical: true)
            if addedDay == day {
                note(String(localized: "Today is in your calendar."))
            } else if !blocks.isEmpty, NoopEnergyCalendar.available {
                NoopActionButton(title: "Add to calendar", systemImage: "calendar.badge.plus", variant: .secondary, size: .small,
                                 fullWidth: false, enabled: !busy) { add(blocks, day: day) }
                if let problem { note(problem) }
            }
        }
        .sensoryFeedback(.success, trigger: addedDay) { _, new in new == day }
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).noopCardFont(.sans(NoopType.caption)).foregroundStyle(NoopHTMLColor.copy)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func add(_ blocks: [NoopEnergyCalendar.Block], day: String) {
        guard !busy else { return }
        busy = true
        problem = nil
        Task {
            switch await NoopEnergyCalendar.add(blocks) {
            case .added: UserDefaults.standard.setIfChanged(day, forKey: NoopEnergyCalendar.dayKey)
            case .denied: problem = String(localized: "Aura may not add to your calendar. Allow it in the iPhone's Settings, under Aura.")
            case .failed: problem = String(localized: "Your calendar did not take it. Nothing was added.")
            }
            busy = false
        }
    }
}
#endif
