import Foundation

/// WHOOP 5.0/MG history lock, read from the strap's own answers. Read only: nothing here asks the strap to
/// unlock, and nothing touches the certificate or an unlock token.
///
/// Facts (OpenHoop provenance, checked on an MG on 50.43.2.0 and a 5.0 on 50.42.1.0; body index + 2 = `pay`
/// index, because `pay` starts at the origin-sequence byte and the body two bytes later):
/// - GET_HELLO (145) with body `[03]` answers a revision-3 block of 111 body bytes. `pay[105]` bit `0x40` is set
///   while the strap holds its history back; bit `0x80` means the lock state is not set up, and bit `0x40` then
///   says nothing (`0x80` is from a written specification, not seen on a strap). The little-endian u32 at
///   `pay[109]` is the seconds left on the strap's vendor certificate, 0 once it ran out.
/// - Revisions 2 and 4 are refused; firmware 50.41.1.0 refuses revision 3 too. A PENDING frame with a zero body
///   comes before the SUCCESS one, so only a SUCCESS reply is read.
/// - A locked strap answers SEND_HISTORICAL_DATA (22) with SUCCESS and the first body byte `0x0b`, then sends no
///   history. A WHOOP 4.0 that offloads fine also answers `0x0b` there (with PENDING), so the byte counts only on
///   a 5/MG, only with SUCCESS, and only beside an offload that brought nothing.
public enum Whoop5HelloLock {
    /// The GET_HELLO body that asks for the revision-3 block. The CLIENT_HELLO that opens the link asks for
    /// revision 1, so a strap that refuses this one has already answered revision 1.
    public static let requestBody: [UInt8] = [3]

    static let success = 1
    static let flagsIndex = 105
    static let certificateIndex = 109
    static let lockedBit: UInt8 = 0x40
    static let notSetUpBit: UInt8 = 0x80
    static let historyRefusedByte: UInt8 = 0x0b

    public enum State: String, Equatable {
        case locked = "LOCKED"
        case unlocked = "UNLOCKED"
        case notSetUp = "NOT_SET_UP"
    }

    public struct Reading: Equatable {
        public let state: State
        public let certificateSecondsLeft: Int
    }

    /// The lock state in a GET_HELLO reply; nil for anything but a revision-3+ SUCCESS block of full length.
    /// - Parameter pay: the COMMAND_RESPONSE payload from frame index 11 (`[origin seq][result][body…]`).
    public static func decode(payload pay: [UInt8]) -> Reading? {
        guard pay.count >= certificateIndex + 4, Int(pay[1]) == success, pay[2] >= 3 else { return nil }
        let flags = pay[flagsIndex]
        let state: State = flags & notSetUpBit != 0 ? .notSetUp : flags & lockedBit != 0 ? .locked : .unlocked
        let seconds = Int(pay[certificateIndex]) | Int(pay[certificateIndex + 1]) << 8
            | Int(pay[certificateIndex + 2]) << 16 | Int(pay[certificateIndex + 3]) << 24
        return Reading(state: state, certificateSecondsLeft: seconds)
    }

    /// True when a 5/MG's SEND_HISTORICAL_DATA reply carries the refusal a locked strap sends.
    /// - Parameter pay: the COMMAND_RESPONSE payload from frame index 11.
    public static func historyRefused(payload pay: [UInt8]) -> Bool {
        pay.count >= 3 && Int(pay[1]) == success && pay[2] == historyRefusedByte
    }
}

/// WHOOP 5.0/MG battery wear, from the strap's fuel gauge (an Onsemi LC709205F, as the strap's console names it).
///
/// Facts (OpenHoop provenance, one MG, 318 reports and one boot):
/// - Event 63 (EXTENDED_BATTERY_INFORMATION), revision 3, 12 payload bytes, sent in the same second as every
///   BATTERY_LEVEL: current i16 @1 and average current i16 @3 in 0.01 mA (negative while the strap runs from
///   its cell), two temperatures u16 @5 and @7 in 0.1 °C, remaining capacity u16 @9 in 0.1 mAh, byte 11 zero.
///   The current matched the console's "strap current N mA"; remaining ÷ state of charge matched the boot
///   "Full Charge Capacity" within 0.2 %. Which sensor each temperature is was not checked on a strap, so they
///   keep their byte positions as names. A 5.0's layout is not known; anything but 12 bytes of revision 3 is nil.
/// - At boot the console prints a "Health Register Value Dump" with State of Health (percent), Full Charge
///   Capacity (mAh) and Cycle Count. The console arrives in ~51-byte chunks that split lines anywhere, so the
///   text is joined before it is read (`ConsoleTail`).
public enum Whoop5BatteryHealth {

    public struct FuelGauge: Equatable {
        public let currentMilliamps: Double
        public let averageCurrentMilliamps: Double
        public let temperatureAtByte5Celsius: Double
        public let temperatureAtByte7Celsius: Double
        public let remainingMilliampHours: Double
    }

    public struct BootReport: Equatable {
        public let stateOfHealthPercent: Int
        public let fullChargeMilliampHours: Double
        public let cycleCount: Int

        public init(stateOfHealthPercent: Int, fullChargeMilliampHours: Double, cycleCount: Int) {
            self.stateOfHealthPercent = stateOfHealthPercent
            self.fullChargeMilliampHours = fullChargeMilliampHours
            self.cycleCount = cycleCount
        }
    }

    static let gaugeLength = 12
    static let gaugeRevision: UInt8 = 3
    /// Above any wrist strap's cell; a bigger figure is a misread.
    static let maxFullChargeMilliampHours = 2_000.0
    /// Below this state of charge, remaining ÷ state of charge is too coarse to estimate the full charge.
    static let minPercentForFullCharge = 20.0
    /// A gauged full charge this close to the boot report counts as the same.
    static let sameCapacityShare = 0.01

    /// Event 63's payload (the bytes after the event header, from frame index 20).
    public static func fuelGauge(payload p: [UInt8]) -> FuelGauge? {
        guard p.count == gaugeLength, p[0] == gaugeRevision else { return nil }
        func u16(_ i: Int) -> Int { Int(p[i]) | Int(p[i + 1]) << 8 }
        func i16(_ i: Int) -> Int { Int(Int16(bitPattern: UInt16(u16(i)))) }
        return FuelGauge(currentMilliamps: Double(i16(1)) / 100,
                         averageCurrentMilliamps: Double(i16(3)) / 100,
                         temperatureAtByte5Celsius: Double(u16(5)) / 10,
                         temperatureAtByte7Celsius: Double(u16(7)) / 10,
                         remainingMilliampHours: Double(u16(9)) / 10)
    }

    private static let bootPattern = try! NSRegularExpression(pattern:
        "State of Health\\s*->\\s*(\\d+)\\s*percent[\\s\\S]{0,200}?"
        + "Full Charge Capacity\\s*->\\s*(\\d+(?:\\.\\d+)?)\\s*mAh[\\s\\S]{0,200}?"
        + "Cycle Count\\s*->\\s*(\\d+)\\s*cycle")

    /// The three figures of the boot health dump, from joined console text; nil when cut short or out of range.
    public static func bootReport(in text: String) -> BootReport? {
        let ns = text as NSString
        guard let m = bootPattern.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              let health = Int(ns.substring(with: m.range(at: 1))),
              let full = Double(ns.substring(with: m.range(at: 2))),
              let cycles = Int(ns.substring(with: m.range(at: 3))),
              (1...100).contains(health), full > 0, full <= maxFullChargeMilliampHours else { return nil }
        return BootReport(stateOfHealthPercent: health, fullChargeMilliampHours: full, cycleCount: cycles)
    }

    /// The cell's full charge now: remaining capacity over state of charge, from the gauge and the
    /// BATTERY_LEVEL of the same second. Nil under 20 % or when the result is not a plausible capacity.
    public static func fullChargeMilliampHours(remaining: Double, percent: Double) -> Double? {
        guard percent >= minPercentForFullCharge, percent <= 100 else { return nil }
        let full = remaining / percent * 100
        return full > 0 && full <= maxFullChargeMilliampHours ? full : nil
    }

    /// Battery health to show. The boot figure, scaled down by how far the gauged full charge has moved from
    /// the boot one since; `estimated` when it was scaled.
    public static func healthPercent(boot: BootReport, gaugedFullCharge: Double?) -> (percent: Int, estimated: Bool) {
        guard let gauged = gaugedFullCharge,
              abs(gauged - boot.fullChargeMilliampHours) > boot.fullChargeMilliampHours * sameCapacityShare else {
            return (boot.stateOfHealthPercent, false)
        }
        let scaled = (Double(boot.stateOfHealthPercent) * gauged / boot.fullChargeMilliampHours).rounded()
        return (min(100, Int(scaled)), true)
    }

    /// The last stretch of console text on one link, joined in arrival order, so a dump split across chunks
    /// reads as one. Bounded; cleared once a dump was read so it is reported once.
    public struct ConsoleTail {
        static let keep = 800
        private var text = ""

        public init() {}

        /// Adds one console chunk; returns the boot report once the dump is complete.
        public mutating func append(_ chunk: String) -> BootReport? {
            text += chunk
            if text.count > Self.keep { text = String(text.suffix(Self.keep)) }
            guard text.contains("cycle"), let report = Whoop5BatteryHealth.bootReport(in: text) else { return nil }
            text = ""
            return report
        }
    }
}
