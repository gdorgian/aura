import Foundation

// MARK: - One WHOOP MG ECG reading, as a pure state machine
//
// Ported from OpenStrap Edge (MIT, Copyright (c) 2026 OpenStrap), `lib/ecg/ecg_policy.dart` and
// `lib/ecg/ecg_models.dart` at 71b7761b; the licence notice is in NOTICE. One `LabradorR17` packet in, a
// new state plus what the app must do out. No clock, no Bluetooth, no storage.
//
// After START the strap streams empty packets until the fingers touch the clasp. The reading's window
// opens at the first packet with contact and a progress above 0 (not 255), clears when contact is lost or
// progress goes backwards, and ends at the strap's terminal packet (progress 100 or classifier state 2),
// about 30 s of signal later.
//
// The category is the STRAP'S result: its result code plus a heart rate through a fixed table. Nothing
// here classifies the waveform.

/// The strap's result in the words the app shows, from its result code plus a heart rate. The raw values
/// are what a saved reading stores.
public enum EcgCategory: String, Equatable, Sendable, CaseIterable {
    case unreadable
    case sinusRhythm
    case lowHeartRate
    case possibleAfib
    case afibHighHeartRate
    case highHeartRate
    case highHeartRateNoAfib
    case inconclusive

    /// The result-plus-heart-rate table. An unknown code, or a known code outside its heart-rate range,
    /// is unreadable.
    public static func from(result: UInt8, heartRate hr: Int) -> EcgCategory {
        switch result {
        case 1: return (51...99).contains(hr) ? .sinusRhythm : .unreadable
        case 3: return hr <= 50 ? .lowHeartRate : .unreadable
        case 4:
            if (51...99).contains(hr) { return .possibleAfib }
            if (100...150).contains(hr) { return .afibHighHeartRate }
            if (151...200).contains(hr) { return .highHeartRate }
            return .unreadable
        case 5:
            if (100...150).contains(hr) { return .highHeartRateNoAfib }
            if (151...200).contains(hr) { return .highHeartRate }
            return .unreadable
        case 6: return .inconclusive
        default: return .unreadable
        }
    }
}

/// One entry of a reading's window: a packet the window took, or the one empty placeholder put in where
/// the sequence jumped (one per jump, however many packets were missed).
public struct EcgWindowPacket: Equatable, Sendable {
    public let sequence: UInt32
    public let strapSeconds: UInt32?
    public let subseconds: UInt16?
    public let samples: [Int16]
    public let isPlaceholder: Bool

    public init(_ packet: LabradorR17) {
        sequence = packet.sequence
        strapSeconds = packet.strapSeconds
        subseconds = packet.subseconds
        samples = packet.samples
        isPlaceholder = false
    }

    public static func placeholder(sequence: UInt32) -> EcgWindowPacket {
        EcgWindowPacket(sequence: sequence)
    }

    private init(sequence: UInt32) {
        self.sequence = sequence
        strapSeconds = nil
        subseconds = nil
        samples = []
        isPlaceholder = true
    }
}

/// How a reading ended.
public enum EcgReadingEnd: String, Equatable, Sendable {
    /// A result worth saving.
    case completed
    /// The strap could not read it; the unreadable mask says why. Not saved.
    case unreadable
    /// Inconclusive on the first try: offer one retry. Not saved.
    case inconclusiveOfferRetry
    /// Inconclusive on the retry: saved as inconclusive.
    case inconclusiveFinal
}

/// The strap's verdict at the terminal packet. `liveCategory` uses the live heart rate, which decides the
/// end; `savedCategory` uses the final average heart rate, which a saved reading carries.
public struct EcgReadingOutcome: Equatable, Sendable {
    public let end: EcgReadingEnd
    public let liveCategory: EcgCategory
    public let savedCategory: EcgCategory
    public let terminal: LabradorR17
}

public enum EcgReadingPhase: String, Equatable, Sendable {
    case waiting, active, contactLost, done
}

/// What the app must do after a packet, in order.
public enum EcgReadingEffect: Equatable, Sendable {
    /// Send the restart list (abort history, then generation restart). Only for the strap's explicit
    /// restart signal, never for an ordinary contact loss.
    case sendRestart
    /// The reading failed; the window is gone.
    case fail(reason: String)
    /// The reading reached its terminal packet.
    case finished(EcgReadingOutcome)
}

/// The whole memory of one reading. Every step returns a new value.
public struct EcgReadingSession: Equatable, Sendable {
    public private(set) var phase: EcgReadingPhase = .waiting
    /// The window so far, placeholders included, in order.
    public private(set) var window: [EcgWindowPacket] = []
    /// Contact losses during an active window, counted once per loss. The third ends the reading.
    public private(set) var interruptions = 0
    /// 1 on the single inconclusive retry, which makes a second inconclusive final.
    public let retriesUsed: Int
    /// The last packet the window took. Sequence gaps and progress regressions are judged against it.
    private var previous: LabradorR17?

    public static let maxInterruptions = 3

    public init(retriesUsed: Int = 0) {
        self.retriesUsed = retriesUsed
    }

    /// Samples in the window, placeholders excluded.
    public var sampleCount: Int { window.reduce(0) { $0 + $1.samples.count } }
    /// Placeholders in the window.
    public var missingSegments: Int { window.filter(\.isPlaceholder).count }

    /// One packet through the state machine.
    public func reduce(_ packet: LabradorR17) -> (session: EcgReadingSession, effects: [EcgReadingEffect]) {
        var next = self
        switch phase {
        case .done:
            // The strap repeats its terminal packet; a repeat is not part of the result.
            return (self, [])

        case .waiting:
            guard Self.opensWindow(packet) else { return (self, []) }
            next.window = []
            next.previous = nil
            next.append(packet)
            next.phase = .active
            return (next, [])

        case .active:
            let lost = !packet.presence || packet.progress.raw == 0
                || (previous.map { packet.progress.raw < $0.progress.raw } ?? false)
            if lost {
                next.phase = .contactLost
                next.window = []
                next.previous = nil
                next.interruptions += 1
                return (next, [])
            }
            if packet.isTerminal { return next.finish(packet) }
            if packet.isInvalid {
                next.phase = .done
                next.window = []
                next.previous = nil
                return (next, [.fail(reason: "progress_255")])
            }
            if packet.flags.currentStateOne {
                next.append(packet)
                return (next, [])
            }
            // Valid, not going backwards, not terminal, contact on, state-one flag clear: the strap asks
            // for a restart. Only the unfinished window goes; interruptions and the retry stay.
            next.window = []
            next.previous = nil
            return (next, [.sendRestart])

        case .contactLost:
            if Self.opensWindow(packet) {
                next.append(packet)
                next.phase = .active
                return (next, [])
            }
            if packet.isInvalid || interruptions >= Self.maxInterruptions {
                next.phase = .done
                next.window = []
                next.previous = nil
                return (next, [.fail(reason: packet.isInvalid ? "progress_255" : "interruptions")])
            }
            return (self, [])
        }
    }

    private static func opensWindow(_ p: LabradorR17) -> Bool {
        p.presence && p.progress.raw > 0 && p.progress.raw != 255
    }

    /// Add `packet`, with one placeholder first when the sequence jumped.
    private mutating func append(_ packet: LabradorR17) {
        if let prev = previous, packet.sequence != prev.sequence &+ 1 {
            window.append(.placeholder(sequence: prev.sequence &+ 1))
        }
        window.append(EcgWindowPacket(packet))
        previous = packet
    }

    private func finish(_ packet: LabradorR17) -> (session: EcgReadingSession, effects: [EcgReadingEffect]) {
        let live = EcgCategory.from(result: packet.arrhythmiaCheckResultRaw, heartRate: Int(packet.liveHR))
        let saved = EcgCategory.from(result: packet.arrhythmiaCheckResultRaw, heartRate: Int(packet.averageHR))
        var next = self
        next.phase = .done
        let end: EcgReadingEnd
        if live == .unreadable {
            end = .unreadable
            next.window = []
        } else if live == .inconclusive && retriesUsed == 0 {
            end = .inconclusiveOfferRetry
            next.window = []
        } else {
            end = live == .inconclusive ? .inconclusiveFinal : .completed
            next.append(packet)
        }
        next.previous = packet
        return (next, [.finished(EcgReadingOutcome(end: end, liveCategory: live, savedCategory: saved,
                                                   terminal: packet))])
    }
}
