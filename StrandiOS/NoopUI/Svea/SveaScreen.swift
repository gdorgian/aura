import Biscuit
import Combine
import StrandDesign
import SwiftUI

struct NoopAct7Screens: View {
    var navigation: NoopNavigation
    @Environment(AICoachEngine.self) private var coach
    @AppStorage(NoopAISwitches.companionKey) private var companionOn = false

    var body: some View {
        screens
            #if DEBUG
            .task {
                if CommandLine.arguments.contains("--svea-demo") { coach.seedDemoChat() }
                if CommandLine.arguments.contains("--svea-demo-long") { coach.seedLongDemoChats() }
            }
            #endif
    }

    /// Debug demos show the chat without a model, so its screens can be checked with no key.
    private static var demo: Bool {
        #if DEBUG
        CommandLine.arguments.contains("--svea-demo") || CommandLine.arguments.contains("--svea-demo-long")
        #else
        false
        #endif
    }

    @ViewBuilder private var screens: some View {
        switch navigation.route {
        case .coach:
            if !companionOn {
                NoopSveaOff(navigation: navigation)
            } else if coach.isConfigured || Self.demo {
                NoopSveaCoach(navigation: navigation)
            } else {
                NoopSveaGate(navigation: navigation)
            }
        case .setup: NoopSveaSetup(navigation: navigation)
        case .consent: NoopSveaConsent(navigation: navigation)
        case .memory: NoopSveaMemory(navigation: navigation)
        default: NoopSveaCoach(navigation: navigation)
        }
    }
}
