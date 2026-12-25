import XCTest
@testable import WhoopProtocol

final class EcgReadingSessionTests: XCTestCase {
    /// A live R17 packet. Defaults are an ordinary active packet: contact on, state-one flag set.
    private func packet(seq: UInt32, progress: UInt8, presence: Bool = true, stateOne: Bool = true,
                        classifierState: UInt8 = 1, result: UInt8 = 0, liveHR: UInt8 = 70, avgHR: UInt8 = 70,
                        samples: Int = 100) -> LabradorR17 {
        let flags: UInt8 = (presence ? 0x08 : 0) | (stateOne ? 0x02 : 0)
        return LabradorR17(packetType: 43, headerSecondary: 0, sequence: seq, strapSeconds: 1000 + seq,
                           subseconds: 0, signalQuality: .unknown, signalQualityRaw: 0,
                           flags: EcgLabradorFlags(raw: flags), arrhythmiaCheckResult: nil,
                           arrhythmiaCheckResultRaw: result, classifierState: classifierState,
                           progress: EcgHeartKeyProgress(raw: progress), unreadable: EcgUnreadableMask(raw: 0),
                           averageHR: avgHR, liveHR: liveHR, variabilityRaw: nil, reserved: 0,
                           sampleCount: UInt16(samples), samples: Array(repeating: Int16(seq), count: samples),
                           tail: [])
    }

    private func run(_ packets: [LabradorR17], retriesUsed: Int = 0)
        -> (EcgReadingSession, [EcgReadingEffect]) {
        var s = EcgReadingSession(retriesUsed: retriesUsed)
        var all: [EcgReadingEffect] = []
        for p in packets {
            let step = s.reduce(p)
            s = step.session
            all += step.effects
        }
        return (s, all)
    }

    func testCategoryTableFollowsResultAndHeartRate() {
        XCTAssertEqual(EcgCategory.from(result: 1, heartRate: 70), .sinusRhythm)
        XCTAssertEqual(EcgCategory.from(result: 1, heartRate: 120), .unreadable)
        XCTAssertEqual(EcgCategory.from(result: 3, heartRate: 45), .lowHeartRate)
        XCTAssertEqual(EcgCategory.from(result: 4, heartRate: 80), .possibleAfib)
        XCTAssertEqual(EcgCategory.from(result: 4, heartRate: 120), .afibHighHeartRate)
        XCTAssertEqual(EcgCategory.from(result: 4, heartRate: 160), .highHeartRate)
        XCTAssertEqual(EcgCategory.from(result: 5, heartRate: 120), .highHeartRateNoAfib)
        XCTAssertEqual(EcgCategory.from(result: 6, heartRate: 70), .inconclusive)
        XCTAssertEqual(EcgCategory.from(result: 0, heartRate: 70), .unreadable)
        XCTAssertEqual(EcgCategory.from(result: 9, heartRate: 70), .unreadable)
    }

    func testEmptyPacketsBeforeContactAreIgnored() {
        let (s, effects) = run([packet(seq: 1, progress: 0, presence: false),
                                packet(seq: 2, progress: 0, presence: true)])
        XCTAssertEqual(s.phase, .waiting)
        XCTAssertTrue(s.window.isEmpty)
        XCTAssertTrue(effects.isEmpty)
    }

    func testACleanReadingFinishesWithTheStrapsResultAndEveryPacket() {
        var packets = (1...29).map { packet(seq: UInt32($0), progress: UInt8($0 * 3)) }
        packets.append(packet(seq: 30, progress: 100, classifierState: 2, result: 1, liveHR: 64, avgHR: 62))
        let (s, effects) = run(packets)
        XCTAssertEqual(s.phase, .done)
        XCTAssertEqual(s.window.count, 30)
        XCTAssertEqual(s.sampleCount, 3000)
        guard case .finished(let outcome)? = effects.last else { return XCTFail("no outcome") }
        XCTAssertEqual(outcome.end, .completed)
        XCTAssertEqual(outcome.savedCategory, .sinusRhythm)
    }

    func testASequenceGapGetsOnePlaceholder() {
        let (s, _) = run([packet(seq: 1, progress: 5), packet(seq: 2, progress: 6), packet(seq: 7, progress: 9)])
        XCTAssertEqual(s.window.map(\.isPlaceholder), [false, false, true, false])
        XCTAssertEqual(s.window[2].sequence, 3)
        XCTAssertEqual(s.missingSegments, 1)
    }

    func testContactLossClearsTheWindowAndCountsOnce() {
        let (s, _) = run([packet(seq: 1, progress: 5), packet(seq: 2, progress: 6),
                          packet(seq: 3, progress: 6, presence: false), packet(seq: 4, progress: 0, presence: false)])
        XCTAssertEqual(s.phase, .contactLost)
        XCTAssertTrue(s.window.isEmpty)
        XCTAssertEqual(s.interruptions, 1)
    }

    func testProgressGoingBackwardsIsAContactLoss() {
        let (s, _) = run([packet(seq: 1, progress: 20), packet(seq: 2, progress: 10)])
        XCTAssertEqual(s.phase, .contactLost)
    }

    func testThirdInterruptionEndsTheReading() {
        var packets: [LabradorR17] = []
        var seq: UInt32 = 0
        for _ in 0..<3 {
            seq += 1; packets.append(packet(seq: seq, progress: 5))
            seq += 1; packets.append(packet(seq: seq, progress: 5, presence: false))
        }
        seq += 1; packets.append(packet(seq: seq, progress: 0, presence: false))
        let (s, effects) = run(packets)
        XCTAssertEqual(s.phase, .done)
        XCTAssertEqual(effects.last, .fail(reason: "interruptions"))
    }

    func testStateOneFlagClearAsksForARestart() {
        let (s, effects) = run([packet(seq: 1, progress: 5), packet(seq: 2, progress: 6, stateOne: false)])
        XCTAssertEqual(effects, [.sendRestart])
        XCTAssertEqual(s.phase, .active)
        XCTAssertTrue(s.window.isEmpty)
    }

    func testProgress255Fails() {
        let (_, effects) = run([packet(seq: 1, progress: 5), packet(seq: 2, progress: 255)])
        XCTAssertEqual(effects, [.fail(reason: "progress_255")])
    }

    func testFirstInconclusiveOffersARetryAndTheSecondIsFinal() {
        let terminal = packet(seq: 2, progress: 100, classifierState: 2, result: 6)
        let (_, first) = run([packet(seq: 1, progress: 50), terminal])
        guard case .finished(let a)? = first.last else { return XCTFail() }
        XCTAssertEqual(a.end, .inconclusiveOfferRetry)
        let (s, second) = run([packet(seq: 1, progress: 50), terminal], retriesUsed: 1)
        guard case .finished(let b)? = second.last else { return XCTFail() }
        XCTAssertEqual(b.end, .inconclusiveFinal)
        XCTAssertEqual(s.window.count, 2)
    }

    func testUnreadableIsNotKept() {
        let (s, effects) = run([packet(seq: 1, progress: 50),
                                packet(seq: 2, progress: 100, classifierState: 2, result: 2)])
        guard case .finished(let o)? = effects.last else { return XCTFail() }
        XCTAssertEqual(o.end, .unreadable)
        XCTAssertTrue(s.window.isEmpty)
    }

    func testARepeatedTerminalPacketChangesNothing() {
        let terminal = packet(seq: 2, progress: 100, classifierState: 2, result: 1)
        let (s, effects) = run([packet(seq: 1, progress: 50), terminal, terminal])
        XCTAssertEqual(effects.count, 1)
        XCTAssertEqual(s.window.count, 2)
    }
}
