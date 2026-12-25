import Combine
import Foundation
import StrandAnalytics
import StrandDesign
import WhoopStore
import SwiftUI

// MARK: - Act 2 models

struct Act2HeartZone {
    let name: String
    let range: String
    let time: String
    let weight: Int
    let color: Color
}

struct Act2Vital {
    /// `NoopVital.key`.
    let key: String
    let name: String
    let value: String
    let unit: String
    let window: String
    let delta: String
    let plain: String
    let lowLabel: String
    let baselineLabel: String
    let highLabel: String
    let bandStart: CGFloat
    let bandWidth: CGFloat
    let baseline: CGFloat
    let position: CGFloat
    var outside = false
    var deltaIsGood = true
    /// The reading itself, and the day it belongs to ("yyyy-MM-dd").
    var reading: NoopVital? = nil
    var day = ""
}
