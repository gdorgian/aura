import WidgetKit
import SwiftUI

// MARK: - Lock Screen scores
//
// One gallery entry per score, so each is found by its name. The faces live in `Panels/LockScores.swift`,
// which the Debug widget board also draws.

private struct LockScoreConfiguration: WidgetConfiguration {
    let score: LockScore
    let id: NoopWidgetFamilyDefinition.ID
    let description: LocalizedStringKey

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: NoopWidgetFamilyRegistry.family(id).configurationKind, provider: NOOPProvider()) { entry in
            LockScoreView(score: score, snap: entry.snapshot, date: entry.date)
                .noopStorageGate()
                .containerBackground(for: .widget) { Color.clear }
                .widgetURL(score.link.url)
        }
        .configurationDisplayName(NoopWidgetFamilyRegistry.family(id).title)
        .description(description)
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct StrainWidget: Widget {
    static let kind = NoopWidgetFamilyRegistry.family(.strain).configurationKind
    var body: some WidgetConfiguration {
        LockScoreConfiguration(score: .strain, id: .strain, description: "Today's strain on your Lock Screen.")
    }
}

struct RecoveryLockWidget: Widget {
    static let kind = NoopWidgetFamilyRegistry.family(.recoveryLock).configurationKind
    var body: some WidgetConfiguration {
        LockScoreConfiguration(score: .recovery, id: .recoveryLock, description: "This morning's recovery on your Lock Screen.")
    }
}

struct SleepScoreLockWidget: Widget {
    static let kind = NoopWidgetFamilyRegistry.family(.sleepScoreLock).configurationKind
    var body: some WidgetConfiguration {
        LockScoreConfiguration(score: .sleepScore, id: .sleepScoreLock, description: "Last night's sleep score on your Lock Screen.")
    }
}

struct HrvLockWidget: Widget {
    static let kind = NoopWidgetFamilyRegistry.family(.hrvLock).configurationKind
    var body: some WidgetConfiguration {
        LockScoreConfiguration(score: .hrv, id: .hrvLock, description: "Last night's HRV on your Lock Screen.")
    }
}

struct RestingHrLockWidget: Widget {
    static let kind = NoopWidgetFamilyRegistry.family(.restingHrLock).configurationKind
    var body: some WidgetConfiguration {
        LockScoreConfiguration(score: .restingHr, id: .restingHrLock, description: "Your resting heart rate on your Lock Screen.")
    }
}

struct StressLockWidget: Widget {
    static let kind = NoopWidgetFamilyRegistry.family(.stressLock).configurationKind
    var body: some WidgetConfiguration {
        LockScoreConfiguration(score: .stress, id: .stressLock, description: "Today's stress level on your Lock Screen.")
    }
}

struct StrapBatteryLockWidget: Widget {
    static let kind = NoopWidgetFamilyRegistry.family(.strapBatteryLock).configurationKind
    var body: some WidgetConfiguration {
        LockScoreConfiguration(score: .strapBattery, id: .strapBatteryLock, description: "Your wearable's battery on your Lock Screen.")
    }
}

/// The seven Lock Screen scores, nested so the main bundle stays under WidgetKit's entry limit.
struct NOOPLockScoresBundle: WidgetBundle {
    var body: some Widget {
        StrainWidget()
        RecoveryLockWidget()
        SleepScoreLockWidget()
        HrvLockWidget()
        RestingHrLockWidget()
        StressLockWidget()
        StrapBatteryLockWidget()
    }

    static let kinds = [StrainWidget.kind, RecoveryLockWidget.kind, SleepScoreLockWidget.kind, HrvLockWidget.kind,
                        RestingHrLockWidget.kind, StressLockWidget.kind, StrapBatteryLockWidget.kind]
}
