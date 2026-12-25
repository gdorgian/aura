import Foundation
import SwiftUI
import StrandDesign

// MARK: - Act 1 models

struct Act1Cause {
    let title: String
    let meta: String
    let effect: String
    let good: Bool
    let detail: String
    var hasTemperatureChart = false
}

struct Act1Night {
    let day: String
    let date: String
    let shortDate: String
    let value: Double
    let hours: String
    let window: String
    let verdict: String
    let delta: String
    let reason: String
    let whyHeadline: String
    let whyParagraphOne: String
    let whyParagraphTwo: String
    let axis: [String]
    let warmestLabel: String
    let causes: [Act1Cause]
}

struct Act1Bedtime {
    let time: String
    let length: String
    let note: String
}
