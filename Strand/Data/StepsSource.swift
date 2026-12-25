import Foundation
import StrandAnalytics
import WhoopStore

/// Where daily steps come from, one choice every steps reader follows: the Today tile,
/// the steps page, Trends and goals all read `Repository.days`, which the merge fills by this rule, and the
/// steps history asks for its sources by it (`Repository.sourceCandidates`).
/// - automatic: the count of the wearable worn longest that day (`Repository.dayOwners`), else another wearable's,
///   else the phone's (Apple Health), else the 4.0's estimate. On a day the strap kept its history locked, the
///   larger of its count and the phone's (`HeldSteps`). Hours the strap recorded nothing in take the phone's
///   (`stepGapDays`); an hour with both is the strap's.
/// - strap: the wearables' count, as above; never the phone's.
/// - phone: Apple Health's count alone, for a strap that counts arm movement as steps.
enum StepsSource: String, CaseIterable {
    case automatic, strap, phone

    static let key = "steps.source"

    static var current: StepsSource {
        StepsSource(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .automatic
    }

    var title: String {
        switch self {
        case .automatic: String(localized: "Automatic")
        case .strap: String(localized: "Wearable")
        case .phone: String(localized: "Phone")
        }
    }

    var detail: String {
        switch self {
        case .automatic: String(localized: "Your device's count, and your phone's for hours or days your device missed.")
        case .strap: String(localized: "Your device's count only. A day it missed shows no steps.")
        case .phone: String(localized: "Apple Health's count only, if your device counts arm movement as steps.")
        }
    }

    /// `detail` for a wearer whose other wearable counts steps too (`other`: its name, or "your other devices").
    /// A day takes the count of its device (`Repository.dayOwners`, Settings › Sources › Your day), on Today and in the steps
    /// history alike, and the phone's only where no wearable counted.
    func detail(other: String?) -> String {
        guard let other else { return detail }
        switch self {
        case .automatic: return String(localized: "The count from your day's device, which can also be \(other). For hours it missed or a day no device counted, your phone's.")
        case .strap: return String(localized: "The count from your day's device, which can also be \(other). Never your phone's.")
        case .phone: return String(localized: "Apple Health's count, leaving out \(other), if your device counts arm movement as steps.")
        }
    }

    /// The merged days with their steps taken by `source`; `phone` is Apple Health's daily rows, `held` the strap's
    /// locked days (`HeldSteps`) and `gaps` the phone's steps in the hours the strap missed, both without the days
    /// another device owns.
    nonisolated static func apply(_ source: StepsSource, to days: [DailyMetric], phone: [DailyMetric],
                                  held: [String: Double] = [:], gaps: [String: Int] = [:]) -> [DailyMetric] {
        let phoneSteps = Dictionary(phone.compactMap { d in d.steps.flatMap { $0 > 0 ? (d.day, $0) : nil } },
                                    uniquingKeysWith: { _, last in last })
        switch source {
        case .strap:
            return days
        case .automatic:
            return days.map { d in
                let phone = phoneSteps[d.day]
                if (d.steps ?? 0) > 0,
                   HeldSteps.phone(phone.map(Double.init), insteadOf: d.steps.map(Double.init), mark: held[d.day]) == nil {
                    return gaps[d.day].map { d.withSteps((d.steps ?? 0) + $0) } ?? d
                }
                return phone.map(d.withSteps) ?? d
            }
        case .phone:
            return days.map { $0.withSteps(phoneSteps[$0.day]) }
        }
    }
}
