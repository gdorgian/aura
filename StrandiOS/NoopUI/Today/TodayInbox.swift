import Combine
import Foundation
import StrandAnalytics
import StrandDesign
import WhoopStore
import SwiftUI

// MARK: - Act 2 graphic components

enum Act2InboxDecision: String {
    case accept, change, decline
}

enum Act2InboxAction {
    case none
    case proposal(planProposalID: UUID?)
    case restore
    case release
    /// A newer Aura build on GitHub: opens its release page.
    case download(URL)
    /// A newer Aura build: opens its notes and download inside the app.
    case update(Int)
    /// The bug-report note: opens the report a shake opens.
    case report
}

struct Act2InboxItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let when: String
    /// When it was written, for the card's foot in Today's stack.
    var date: Date? = nil
    var action: Act2InboxAction = .none
    var decision: Act2InboxDecision? = nil
    var acceptedCopy: String = "Accepted."
    var sourceItemID: UUID? = nil
    var showsUnreadDot = false
    var titleIsBold = false

    var usesActionSpacing: Bool {
        switch action {
        case .none: false
        case .proposal, .restore, .release, .download, .update, .report: true
        }
    }
}

struct Act2InboxGroup: Identifiable {
    let id: String
    let title: String
    let note: String
    let items: [Act2InboxItem]
}
