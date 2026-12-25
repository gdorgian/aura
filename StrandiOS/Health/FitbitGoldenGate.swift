import Foundation
import CryptoKit
import CommonCrypto

/// Step 7a of the Fitbit work: the pieces of Fitbit's Golden Gate stack that Aura needs to
/// talk to the Air over its tracker channel with the public BOOTSTRAP key. Layers, bottom up: Gattlink (a small
/// reliable stream over two GATT characteristics), plain IPv4/UDP datagrams in that stream, DTLS 1.2 with a
/// pre-shared key (the Air is the client, the phone the server), and CoAP inside DTLS.
///
/// Sources: Fitbit/golden-gate (Apache-2.0, `xp/gattlink/gg_gattlink.c`), a setup capture of our own Air, and
/// ThoreKoritzius/fitbit-air (MIT) for the `/settings` and
/// `/md/606` payloads. Only what the probe uses is here.
nonisolated enum FitbitGoldenGate {
    /// The PSK identity and key every Golden Gate device accepts during setup (public, in Fitbit's repo).
    static let bootstrapIdentity = Data("BOOTSTRAP".utf8)
    static let bootstrapKey = Data([0x81, 0x06, 0x54, 0xE3, 0x36, 0xAD, 0xCA, 0xB0,
                                    0xA0, 0x3C, 0x60, 0xF7, 0x4A, 0xA0, 0xB6, 0xFB])
}

// MARK: - AES-128-CCM (RFC 3610, 16-byte tag, 12-byte nonce), as TLS_PSK_WITH_AES_128_CCM uses it

nonisolated enum FitbitCCM {
    private static func block(_ key: Data, _ input: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 32)
        var moved = 0
        _ = key.withUnsafeBytes { k in
            CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
                    k.baseAddress, key.count, nil, input, 16, &out, out.count, &moved)
        }
        return Array(out[0..<16])
    }

    private static func xor(_ a: [UInt8], _ b: [UInt8]) -> [UInt8] { zip(a, b).map { $0 ^ $1 } }

    private static func padded(_ bytes: [UInt8]) -> [[UInt8]] {
        stride(from: 0, to: bytes.count, by: 16).map { i in
            let chunk = Array(bytes[i..<min(i + 16, bytes.count)])
            return chunk + [UInt8](repeating: 0, count: 16 - chunk.count)
        }
    }

    private static func counter(_ key: Data, _ nonce: [UInt8], _ i: Int) -> [UInt8] {
        block(key, [0x02] + nonce + [UInt8((i >> 16) & 0xff), UInt8((i >> 8) & 0xff), UInt8(i & 0xff)])
    }

    private static func mac(_ key: Data, _ nonce: [UInt8], _ aad: [UInt8], _ msg: [UInt8]) -> [UInt8] {
        let n = msg.count
        var x = block(key, [0x7A] + nonce + [UInt8((n >> 16) & 0xff), UInt8((n >> 8) & 0xff), UInt8(n & 0xff)])
        for chunk in padded([UInt8(aad.count >> 8), UInt8(aad.count & 0xff)] + aad) + padded(msg) {
            x = block(key, xor(x, chunk))
        }
        return x
    }

    private static func ctr(_ key: Data, _ nonce: [UInt8], _ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        for (i, start) in stride(from: 0, to: bytes.count, by: 16).enumerated() {
            let chunk = Array(bytes[start..<min(start + 16, bytes.count)])
            out += xor(chunk, counter(key, nonce, i + 1))
        }
        return out
    }

    static func seal(key: Data, nonce: Data, aad: Data, plain: Data) -> Data {
        let n = [UInt8](nonce), p = [UInt8](plain)
        let tag = xor(mac(key, n, [UInt8](aad), p), counter(key, n, 0))
        return Data(ctr(key, n, p) + tag)
    }

    static func open(key: Data, nonce: Data, aad: Data, sealed: Data) -> Data? {
        guard sealed.count >= 16 else { return nil }
        let n = [UInt8](nonce), s = [UInt8](sealed)
        let plain = ctr(key, n, Array(s[0..<(s.count - 16)]))
        let tag = xor(mac(key, n, [UInt8](aad), plain), counter(key, n, 0))
        return tag == Array(s[(s.count - 16)...]) ? Data(plain) : nil
    }
}

// MARK: - IPv4/UDP datagrams in the Gattlink stream

/// The phone is 169.254.0.2, the Air 169.254.0.3, UDP port 5684 both ways (the setup capture).
nonisolated enum FitbitIP {
    static let phone: [UInt8] = [169, 254, 0, 2]
    static let air: [UInt8] = [169, 254, 0, 3]
    static let port: UInt16 = 5684

    private static func checksum(_ bytes: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        var i = 0
        while i + 1 < bytes.count { sum += UInt32(bytes[i]) << 8 | UInt32(bytes[i + 1]); i += 2 }
        if i < bytes.count { sum += UInt32(bytes[i]) << 8 }
        while sum >> 16 != 0 { sum = (sum & 0xffff) + (sum >> 16) }
        return ~UInt16(sum)
    }

    private static func be16(_ v: UInt16) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 0xff)] }

    /// One UDP datagram from the phone to the Air.
    static func packet(_ payload: Data, id: UInt16) -> Data {
        let udpLen = UInt16(8 + payload.count)
        var udp = be16(port) + be16(port) + be16(udpLen) + [0, 0] + [UInt8](payload)
        var c = checksum(phone + air + [0, 17] + be16(udpLen) + udp)
        if c == 0 { c = 0xffff }
        udp[6] = UInt8(c >> 8); udp[7] = UInt8(c & 0xff)
        var ip: [UInt8] = [0x45, 0x00] + be16(UInt16(20) + udpLen) + be16(id) + [0x00, 0x00, 0xff, 17, 0, 0] + phone + air
        let h = checksum(ip)
        ip[10] = UInt8(h >> 8); ip[11] = UInt8(h & 0xff)
        return Data(ip + udp)
    }

    /// Splits whole IPv4 packets off the front of the stream and returns their UDP payloads.
    static func take(from stream: inout Data) -> [Data] {
        var out: [Data] = []
        while stream.count >= 28 {
            let b = [UInt8](stream.prefix(4))
            guard b[0] == 0x45 else { stream.removeFirst(); continue }
            let total = Int(b[2]) << 8 | Int(b[3])
            guard total >= 28 else { stream.removeFirst(); continue }
            guard stream.count >= total else { break }
            out.append(Data(stream.prefix(total).dropFirst(28)))
            stream.removeFirst(total)
        }
        return out
    }
}

// MARK: - DTLS 1.2 server, PSK with AES-128-CCM and extended master secret

nonisolated final class FitbitDTLSServer {
    enum Event: Equatable {
        case send(Data)              // one UDP payload to the Air
        case refused(String)         // the Air offered an identity we have no key for
        case established(String)
        case app(Data)
        case alert(UInt8, UInt8)
        case failed(String)
    }

    /// The key for an identity, or nil to refuse it.
    var key: (Data) -> Data?

    private(set) var identity: String?
    private var clientHello: Data?
    private var serverFlight: Data?
    private var transcript = Data()
    private var keys: (cKey: Data, cSalt: Data, sKey: Data, sSalt: Data)?
    private var master = Data()
    private var readEpoch: UInt16 = 0
    private var seq0: UInt64 = 0
    private var seq1: UInt64 = 0
    private(set) var established = false
    var randomBytes: (Int) -> Data = { n in Data((0..<n).map { _ in UInt8.random(in: 0...255) }) }

    init(key: @escaping (Data) -> Data?) { self.key = key }

    static func prf(_ secret: Data, _ label: String, _ seed: Data, _ n: Int) -> Data {
        let k = SymmetricKey(data: secret)
        let ls = Data(label.utf8) + seed
        var a = ls, out = Data()
        while out.count < n {
            a = Data(HMAC<SHA256>.authenticationCode(for: a, using: k))
            out += Data(HMAC<SHA256>.authenticationCode(for: a + ls, using: k))
        }
        return out.prefix(n)
    }

    private static func be(_ v: UInt64, _ n: Int) -> Data { Data((0..<n).reversed().map { UInt8((v >> (8 * UInt64($0))) & 0xff) }) }

    private static func record(_ type: UInt8, _ epoch: UInt16, _ seq: UInt64, _ body: Data) -> Data {
        Data([type, 0xfe, 0xfd]) + be(UInt64(epoch), 2) + be(seq, 6) + be(UInt64(body.count), 2) + body
    }

    private static func handshake(_ type: UInt8, _ messageSeq: UInt16, _ body: Data) -> Data {
        Data([type]) + be(UInt64(body.count), 3) + be(UInt64(messageSeq), 2) + be(0, 3) + be(UInt64(body.count), 3) + body
    }

    private func reset() {
        identity = nil; clientHello = nil; serverFlight = nil; transcript = Data(); keys = nil
        readEpoch = 0; seq0 = 0; seq1 = 0; established = false
    }

    private func nextSeq0() -> UInt64 { defer { seq0 += 1 }; return seq0 }

    private func seal(_ type: UInt8, _ plain: Data) -> Data? {
        guard let k = keys else { return nil }
        let seq = seq1; seq1 += 1
        let explicit = Self.be(UInt64(1), 2) + Self.be(seq, 6)
        let aad = explicit + Data([type, 0xfe, 0xfd]) + Self.be(UInt64(plain.count), 2)
        let sealed = FitbitCCM.seal(key: k.sKey, nonce: k.sSalt + explicit, aad: aad, plain: plain)
        return Self.record(type, 1, seq, explicit + sealed)
    }

    private func open(_ type: UInt8, _ epoch: UInt16, _ seq: Data, _ body: Data) -> Data? {
        guard let k = keys, body.count >= 24 else { return nil }
        let explicit = body.prefix(8)
        let sealed = body.dropFirst(8)
        let aad = Self.be(UInt64(epoch), 2) + seq + Data([type, 0xfe, 0xfd]) + Self.be(UInt64(sealed.count - 16), 2)
        return FitbitCCM.open(key: k.cKey, nonce: k.cSalt + explicit, aad: aad, sealed: Data(sealed))
    }

    /// An application record (one CoAP message) to send, once the session is up.
    func send(app: Data) -> Data? { established ? seal(23, app) : nil }

    func receive(_ datagram: Data) -> [Event] {
        var events: [Event] = []
        var d = [UInt8](datagram)
        while d.count >= 13 {
            let type = d[0]
            let epoch = UInt16(d[3]) << 8 | UInt16(d[4])
            let seq = Data(d[5..<11])
            let len = Int(d[11]) << 8 | Int(d[12])
            guard d.count >= 13 + len else { break }
            let body = Data(d[13..<(13 + len)])
            d.removeFirst(13 + len)
            if epoch == 0 {
                switch type {
                case 22: events += handshake(body)
                case 20: readEpoch = 1
                case 21 where body.count >= 2: events.append(.alert(body[0], body[1]))
                default: break
                }
            } else if let plain = open(type, epoch, seq, body) {
                switch type {
                case 22: events += finished(plain)
                case 23: events.append(.app(plain))
                case 21 where plain.count >= 2: events.append(.alert(plain[0], plain[1]))
                default: break
                }
            } else {
                events.append(.failed("a record did not decrypt"))
            }
        }
        return events
    }

    private func handshake(_ msg: Data) -> [Event] {
        guard msg.count >= 12 else { return [] }
        let b = [UInt8](msg)
        let body = Data(b[12...])
        switch b[0] {
        case 1:
            // The same ClientHello again: our flight was lost, send it again.
            if msg == clientHello, let flight = serverFlight { return [.send(flight)] }
            reset()
            guard body.count >= 34 else { return [.failed("short ClientHello")] }
            clientHello = msg
            var random = Self.be(UInt64(Date().timeIntervalSince1970), 4) + randomBytes(28)
            random = random.prefix(32)
            let hello = Data([0xfe, 0xfd]) + random + Data([32]) + randomBytes(32)
                + Data([0xc0, 0xa4, 0x00]) + Data([0x00, 0x09, 0xff, 0x01, 0x00, 0x01, 0x00, 0x00, 0x17, 0x00, 0x00])
            let sh = Self.handshake(2, 0, hello)
            let shd = Self.handshake(14, 1, Data())
            transcript = msg + sh + shd
            let flight = Self.record(22, 0, nextSeq0(), sh) + Self.record(22, 0, nextSeq0(), shd)
            serverFlight = flight
            master = random   // server random kept here until the key exchange
            return [.send(flight)]
        case 16:
            guard clientHello != nil, body.count >= 2 else { return [] }
            let n = Int(body[body.startIndex]) << 8 | Int(body[body.startIndex + 1])
            let id = body.dropFirst(2).prefix(n)
            let name = String(decoding: id, as: UTF8.self)
            guard let psk = key(Data(id)) else {
                let alert = Self.record(21, 0, nextSeq0(), Data([2, 115]))   // fatal, unknown_psk_identity
                reset()
                return [.send(alert), .refused(name)]
            }
            identity = name
            let serverRandom = master
            let clientRandom = clientHello!.subdata(in: 14..<46)
            transcript += msg
            let pre = Self.be(UInt64(psk.count), 2) + Data(count: psk.count) + Self.be(UInt64(psk.count), 2) + psk
            master = Self.prf(pre, "extended master secret", Data(SHA256.hash(data: transcript)), 48)
            let kb = Self.prf(master, "key expansion", serverRandom + clientRandom, 40)
            keys = (kb.subdata(in: 0..<16), kb.subdata(in: 32..<36), kb.subdata(in: 16..<32), kb.subdata(in: 36..<40))
            return []
        default:
            return []
        }
    }

    private func finished(_ msg: Data) -> [Event] {
        guard keys != nil, msg.count == 24, msg.first == 20 else { return [.failed("unexpected handshake message")] }
        let expected = Self.prf(master, "client finished", Data(SHA256.hash(data: transcript)), 12)
        guard msg.suffix(12) == expected else { return [.failed("the Air's Finished did not verify")] }
        transcript += msg
        let verify = Self.prf(master, "server finished", Data(SHA256.hash(data: transcript)), 12)
        let ccs = Self.record(20, 0, nextSeq0(), Data([1]))
        guard let fin = seal(22, Self.handshake(20, 2, verify)) else { return [] }
        established = true
        return [.send(ccs + fin), .established(identity ?? "")]
    }

    #if DEBUG
    /// Tests: derive the session keys from a recorded handshake.
    func replay(clientHello ch: Data, serverHello sh: Data, serverHelloDone shd: Data, nextSeq: UInt64) {
        reset()
        seq0 = nextSeq
        clientHello = ch
        transcript = ch + sh + shd
        master = sh.subdata(in: 14..<46)
    }
    #endif
}

// MARK: - CoAP (RFC 7252), just requests and their answers

nonisolated enum FitbitCoAP {
    struct Message: Equatable {
        var type: UInt8          // 0 CON, 1 NON, 2 ACK, 3 RST
        var code: UInt8          // 0.01 GET = 1, 2.05 = 0x45 …
        var id: UInt16
        var token: Data
        var payload: Data

        /// "2.05", "4.01" …
        var codeText: String { "\(code >> 5).\(String(format: "%02d", code & 0x1f))" }
        var isRequest: Bool { code >= 1 && code <= 31 }
    }

    static let get: UInt8 = 1, post: UInt8 = 2, put: UInt8 = 3

    static func request(_ code: UInt8, path: [String], id: UInt16, token: Data, payload: Data = Data()) -> Data {
        var out = Data([0x40 | UInt8(token.count), code, UInt8(id >> 8), UInt8(id & 0xff)]) + token
        var last = 0
        for segment in path {
            let value = Data(segment.utf8)
            let delta = 11 - last
            last = 11
            out += Data([UInt8(delta << 4) | UInt8(min(value.count, 13))])
            if value.count >= 13 { out += Data([UInt8(value.count - 13)]) }
            out += value
        }
        if !payload.isEmpty { out += Data([0xff]) + payload }
        return out
    }

    /// An empty-payload answer to a request from the Air (4.04 by default), as Google Health gave in the capture.
    static func answer(_ m: Message, code: UInt8 = 0x84) -> Data {
        Data([(m.type == 0 ? 0x60 : 0x50) | UInt8(m.token.count), code, UInt8(m.id >> 8), UInt8(m.id & 0xff)]) + m.token
    }

    static func emptyAck(_ id: UInt16) -> Data { Data([0x60, 0x00, UInt8(id >> 8), UInt8(id & 0xff)]) }

    static func parse(_ data: Data) -> Message? {
        let b = [UInt8](data)
        guard b.count >= 4, b[0] >> 6 == 1 else { return nil }
        let tkl = Int(b[0] & 0x0f)
        guard tkl <= 8, b.count >= 4 + tkl else { return nil }
        var i = 4 + tkl
        var payload = Data()
        while i < b.count {
            if b[i] == 0xff { payload = Data(b[(i + 1)...]); break }
            var delta = Int(b[i] >> 4), len = Int(b[i] & 0x0f)
            i += 1
            for field in [0, 1] {
                var v = field == 0 ? delta : len
                if v == 13 { guard i < b.count else { return nil }; v = Int(b[i]) + 13; i += 1 }
                else if v == 14 { guard i + 1 < b.count else { return nil }; v = (Int(b[i]) << 8 | Int(b[i + 1])) + 269; i += 2 }
                else if v == 15 { return nil }
                if field == 0 { delta = v } else { len = v }
            }
            i += len
            guard i <= b.count else { return nil }
        }
        return Message(type: (b[0] >> 4) & 0x03, code: b[1], id: UInt16(b[2]) << 8 | UInt16(b[3]),
                       token: Data(b[4..<(4 + tkl)]), payload: payload)
    }
}

// MARK: - The Air's resources reachable with the BOOTSTRAP key

nonisolated enum FitbitAirResources {
    /// `PUT /settings` with this body reads the haptics strength.
    static let readHaptics = Data([0x0a, 0x01, 0x01])

    /// The strength in a `/settings` answer: 2 low, 3 high; nil for anything else.
    static func hapticStrength(_ body: Data) -> Int? {
        let b = [UInt8](body)
        guard b.count >= 2, b[b.count - 2] == 0x08, [2, 3].contains(b[b.count - 1]) else { return nil }
        return Int(b[b.count - 1])
    }

    /// One `/settings` body with a haptics entry per strength. `[other, original]` gives one pulse at the
    /// original strength and keeps it (ThoreKoritzius/fitbit-air, tested on firmware 67.20001.253.2).
    static func haptics(_ strengths: [Int]) -> Data {
        Data(strengths.flatMap { [0x0a, 0x04, 0x0a, 0x02, 0x08, UInt8($0)] })
    }

    struct Battery: Equatable { var level: Int?; var millivolts: Int?; var onCharger: Bool? }

    /// `/md/606` device info: field 10 on charger, 12 voltage (mV), 13 level (%). Other fields are skipped.
    static func battery(_ body: Data) -> Battery? {
        let b = [UInt8](body)
        var i = 0
        func varint() -> UInt64? {
            var v: UInt64 = 0
            for shift in stride(from: 0, to: 64, by: 7) {
                guard i < b.count else { return nil }
                let x = b[i]; i += 1
                v |= UInt64(x & 0x7f) << UInt64(shift)
                if x & 0x80 == 0 { return v }
            }
            return nil
        }
        var out = Battery()
        while i < b.count {
            guard let tag = varint() else { return nil }
            let field = tag >> 3
            switch tag & 7 {
            case 0:
                guard let v = varint() else { return nil }
                if field == 10 { out.onCharger = v != 0 }
                if field == 12 { out.millivolts = Int(v) }
                if field == 13 { out.level = Int(v) }
            case 1: i += 8
            case 2: guard let n = varint() else { return nil }; i += Int(n)
            case 5: i += 4
            default: return nil
            }
            guard i <= b.count else { return nil }
        }
        return out
    }
}

// MARK: - Gattlink (Fitbit/golden-gate xp/gattlink/gg_gattlink.c)

/// A reliable byte stream over the tracker channel. Packet byte 0: bit 7 control (0x80 reset request, 0x81 reset
/// complete + min/max version + rx/tx window); otherwise bit 6 = an ack of PSN (low 5 bits) comes first, then a
/// data byte with the PSN (0–31) and the payload.
@MainActor
final class FitbitGattlink {
    enum State { case idle, awaitingSelf, awaitingRemote, ready }

    private(set) var state: State = .idle
    /// Writes one packet to the Air.
    var write: (Data) -> Void = { _ in }
    var maxPacket = 20
    var onReady: () -> Void = {}
    /// The Air asked for a reset. Return false to stay silent (the hand-back).
    var onResetRequest: () -> Bool = { true }
    var onData: (Data) -> Void = { _ in }

    private let window: UInt8 = 8
    private var txWindow: UInt8 = 8
    private var nextPSN: UInt8 = 0
    private var unacked: [(psn: UInt8, data: Data)] = []
    private var outgoing = Data()
    private var expectedPSN: UInt8 = 0
    private var ackPending = false
    private var lastPSN: UInt8 = 0
    private var ackTimer: DispatchWorkItem?
    private var retransmitTimer: DispatchWorkItem?

    func reset() {
        clear()
        state = .awaitingSelf
        write(Data([0x80]))
    }

    func stop() { clear(); state = .idle }

    private func clear() {
        ackTimer?.cancel(); retransmitTimer?.cancel()
        unacked = []; outgoing = Data(); nextPSN = 0; expectedPSN = 0; ackPending = false
    }

    private var resetComplete: Data { Data([0x81, 0x00, 0x00, window, window]) }

    func send(_ data: Data) {
        outgoing += data
        pump()
    }

    func receive(_ packet: Data) {
        let b = [UInt8](packet)
        guard let first = b.first else { return }
        if first & 0x80 != 0 {
            switch first & 0x7f {
            case 0:
                clear()
                guard onResetRequest() else { state = .idle; return }
                state = .awaitingRemote
                write(resetComplete)
            case 1 where state == .awaitingSelf || state == .awaitingRemote:
                if b.count >= 5 { txWindow = min(window, b[3]) }
                if state == .awaitingSelf { write(resetComplete) }
                clear()
                state = .ready
                onReady()
            default: break
            }
            return
        }
        guard state == .ready else { return }
        var i = 0
        if first & 0x40 != 0 {
            acked(first & 0x1f)
            i = 1
        }
        guard i < b.count else { pump(); return }
        let psn = b[i] & 0x1f
        if psn == expectedPSN {
            expectedPSN = (psn + 1) & 0x1f
            lastPSN = psn
            ackPending = true
            onData(Data(b[(i + 1)...]))
        } else {
            ackPending = true   // a resend we already have: ack it again
        }
        scheduleAck()
        pump()
    }

    private func acked(_ psn: UInt8) {
        guard let idx = unacked.firstIndex(where: { $0.psn == psn }) else { return }
        unacked.removeFirst(idx + 1)
        retransmitTimer?.cancel()
        if !unacked.isEmpty { scheduleRetransmit() }
    }

    private func scheduleAck() {
        ackTimer?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.flushAck() }
        ackTimer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: item)
    }

    private func flushAck() {
        guard state == .ready, ackPending else { return }
        ackPending = false
        write(Data([0x40 | lastPSN]))
    }

    private func scheduleRetransmit() {
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.retransmitTimer = nil
            guard self.state == .ready else { return }
            for p in self.unacked { self.write(Data([p.psn]) + p.data) }
            if !self.unacked.isEmpty { self.scheduleRetransmit() }
        }
        retransmitTimer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: item)
    }

    private func pump() {
        guard state == .ready else { return }
        while !outgoing.isEmpty, unacked.count < Int(txWindow) {
            var packet = Data()
            if ackPending { packet.append(0x40 | lastPSN); ackPending = false }
            let room = max(1, maxPacket - packet.count - 1)
            let chunk = outgoing.prefix(room)
            outgoing.removeFirst(chunk.count)
            let psn = nextPSN
            nextPSN = (nextPSN + 1) & 0x1f
            unacked.append((psn, Data(chunk)))
            packet.append(psn)
            packet += chunk
            write(packet)
            if retransmitTimer == nil || retransmitTimer!.isCancelled { scheduleRetransmit() }
        }
    }
}
