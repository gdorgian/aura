import AppIntents
import SwiftUI
import WidgetKit

// The next alarm on the Lock Screen and in Control Center. Reads `WidgetAlarm`, which Aura writes each
// time it arms the alarm. Taps open the alarm page.

struct AlarmEntry: TimelineEntry {
    let date: Date
    let alarm: WidgetAlarm?
}

struct AlarmProvider: TimelineProvider {
    func placeholder(in context: Context) -> AlarmEntry {
        AlarmEntry(date: Date(), alarm: WidgetAlarm(next: Date().addingTimeInterval(8 * 3600), phoneAt: nil, skipped: nil))
    }

    func getSnapshot(in context: Context, completion: @escaping (AlarmEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : AlarmEntry(date: Date(), alarm: WidgetAlarm.load()))
    }

    /// One entry now, and one just after the alarm so a past time never sits on the Lock Screen. Aura
    /// rewrites the next one when it re-arms.
    func getTimeline(in context: Context, completion: @escaping (Timeline<AlarmEntry>) -> Void) {
        let now = Date()
        let alarm = WidgetAlarm.load()
        var entries = [AlarmEntry(date: now, alarm: alarm)]
        if let next = alarm?.next, next > now {
            entries.append(AlarmEntry(date: next.addingTimeInterval(60),
                                      alarm: WidgetAlarm(next: nil, phoneAt: nil, skipped: nil)))
        }
        completion(Timeline(entries: entries, policy: .never))
    }
}

struct AlarmWidget: Widget {
    static let kind = WidgetAlarm.kind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: AlarmProvider()) { entry in
            AlarmWidgetView(entry: entry)
                .containerBackground(for: .widget) { Color.clear }
                .widgetURL(WidgetLink(route: "alarm", parent: "tonight").url)
        }
        .configurationDisplayName("Alarm")
        .description("When your next alarm goes off.")
        .supportedFamilies([.accessoryInline, .accessoryRectangular, .accessoryCircular])
    }
}

struct AlarmWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: AlarmEntry

    private var next: Date? {
        guard let next = entry.alarm?.next, next > entry.date else { return nil }
        return next
    }

    var body: some View {
        switch family {
        case .accessoryInline: inline
        case .accessoryCircular: circular
        default: rectangular
        }
    }

    private var inline: some View {
        if let next {
            Label("\(WidgetAlarm.day(next, now: entry.date)) \(next.formatted(date: .omitted, time: .shortened))",
                  systemImage: "alarm.fill")
        } else {
            Label("Alarm off", systemImage: "alarm")
        }
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: next == nil ? "alarm" : "alarm.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .widgetAccentable()
                Text(next.map { $0.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute()) } ?? "Off")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.7)
            }
        }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: next == nil ? "alarm" : "alarm.fill")
                    .widgetAccentable()
                Text(next.map { WidgetAlarm.day($0, now: entry.date) } ?? String(localized: "Alarm"))
            }
            .font(.system(size: 12, weight: .semibold))
            if let next {
                Text(next.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 26, weight: .light, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.7)
                if let phone = entry.alarm?.phoneAt, phone > next {
                    Text("Phone at \(phone.formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Off")
                    .font(.system(size: 26, weight: .light, design: .rounded))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

@available(iOS 18.0, *)
struct AlarmControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: WidgetAlarm.controlKind) {
            let next = WidgetAlarm.load()?.next.flatMap { $0 > Date() ? $0 : nil }
            ControlWidgetButton(action: OpenAlarmIntent()) {
                Label {
                    Text("Alarm")
                    Text(next.map { "\(WidgetAlarm.day($0)) \($0.formatted(date: .omitted, time: .shortened))" }
                         ?? String(localized: "Off"))
                } icon: {
                    Image(systemName: next == nil ? "alarm" : "alarm.fill")
                }
            }
        }
        .displayName("Alarm")
        .description("Your next alarm. Tap to change it.")
    }
}
