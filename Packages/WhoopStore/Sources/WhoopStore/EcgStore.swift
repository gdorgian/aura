import Foundation
import GRDB

/// One ECG reading a WHOOP MG took, as the strap reported it. Aura draws the trace and shows the strap's own
/// result; it classifies nothing itself.
public struct EcgReading: Equatable, Identifiable, Sendable {
    public let id: String
    public let start: Date
    public let end: Date
    public let wrist: String
    /// The strap's result as a category name (`sinusRhythm`, `possibleAfib`, `unreadable`, ...).
    public let category: String
    public let averageHr: Int?
    public let sampleCount: Int
    /// "completed" or "inconclusive".
    public let status: String

    /// The trace's rate: 100 samples a second.
    public static let sampleRateHz = 100
}

/// A reading the app just recorded, ready to save.
public struct NewEcgReading: Sendable {
    public struct Packet: Sendable {
        public let sequence: Int
        public let strapSeconds: Int?
        public let strapSubseconds: Int?
        /// Nil for a placeholder where packets went missing.
        public let samples: [Int16]?
        public init(sequence: Int, strapSeconds: Int?, strapSubseconds: Int?, samples: [Int16]?) {
            self.sequence = sequence
            self.strapSeconds = strapSeconds
            self.strapSubseconds = strapSubseconds
            self.samples = samples
        }
    }

    public let id: String
    public let deviceId: String
    public let wrist: String
    public let start: Date
    public let end: Date
    public let strapTerminalTs: Int?
    public let resultCode: Int
    public let category: String
    public let averageHr: Int?
    public let variabilityRaw: Int?
    public let quality: Int?
    public let unreadableMask: Int
    public let interruptions: Int
    public let status: String
    public let packets: [Packet]

    public init(id: String, deviceId: String, wrist: String, start: Date, end: Date, strapTerminalTs: Int?,
                resultCode: Int, category: String, averageHr: Int?, variabilityRaw: Int?, quality: Int?,
                unreadableMask: Int, interruptions: Int, status: String, packets: [Packet]) {
        self.id = id
        self.deviceId = deviceId
        self.wrist = wrist
        self.start = start
        self.end = end
        self.strapTerminalTs = strapTerminalTs
        self.resultCode = resultCode
        self.category = category
        self.averageHr = averageHr
        self.variabilityRaw = variabilityRaw
        self.quality = quality
        self.unreadableMask = unreadableMask
        self.interruptions = interruptions
        self.status = status
        self.packets = packets
    }
}

extension WhoopStore {
    /// Every saved reading, newest first.
    public func ecgReadings() throws -> [EcgReading] {
        try syncRead { db in
            guard try db.tableExists("ecgReading") else { return [] }
            return try Row.fetchAll(db, sql: """
                SELECT id, startTs, endTs, wrist, category, averageHr, sampleCount, status FROM ecgReading
                ORDER BY startTs DESC
                """).map { row in
                    EcgReading(id: row["id"], start: Date(timeIntervalSince1970: TimeInterval(row["startTs"] as Int)),
                               end: Date(timeIntervalSince1970: TimeInterval(row["endTs"] as Int)), wrist: row["wrist"],
                               category: row["category"], averageHr: row["averageHr"], sampleCount: row["sampleCount"],
                               status: row["status"])
                }
        }
    }

    /// A reading's trace in microvolts, in the order the strap sent it, split where packets went missing so a
    /// gap is drawn as a gap and never joined over.
    public func ecgTrace(readingId: String) throws -> [[Int16]] {
        try syncRead { db in
            guard try db.tableExists("ecgReadingPacket") else { return [] }
            var segments: [[Int16]] = [[]]
            for row in try Row.fetchAll(db, sql: """
                SELECT isPlaceholder, samples FROM ecgReadingPacket WHERE readingId = ? ORDER BY position
                """, arguments: [readingId]) {
                if (row["isPlaceholder"] as Int) != 0 {
                    if !(segments.last?.isEmpty ?? true) { segments.append([]) }
                    continue
                }
                segments[segments.count - 1] += Self.decodeEcg(row["samples"] as Data)
            }
            return segments.filter { !$0.isEmpty }
        }
    }

    /// Save one reading and its packets in one transaction. `packets` are in window order; a placeholder
    /// (`samples` nil) marks where packets went missing. Replaces a reading with the same id.
    public func saveEcgReading(_ r: NewEcgReading) throws {
        try syncWrite { db in
            try db.execute(sql: "DELETE FROM ecgReading WHERE id = ?", arguments: [r.id])
            try db.execute(sql: """
                INSERT INTO ecgReading (id, deviceId, wrist, startTs, endTs, strapTerminalTs, resultCode, category,
                    averageHr, variabilityRaw, quality, unreadableMask, interruptions, sampleCount, missingSegments,
                    status)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [r.id, r.deviceId, r.wrist, Int(r.start.timeIntervalSince1970),
                                 Int(r.end.timeIntervalSince1970), r.strapTerminalTs, r.resultCode, r.category,
                                 r.averageHr, r.variabilityRaw, r.quality, r.unreadableMask, r.interruptions,
                                 r.packets.reduce(0) { $0 + ($1.samples?.count ?? 0) },
                                 r.packets.filter { $0.samples == nil }.count, r.status])
            for (position, p) in r.packets.enumerated() {
                try db.execute(sql: """
                    INSERT INTO ecgReadingPacket (readingId, position, sequence, strapSeconds, strapSubseconds,
                        isPlaceholder, samples)
                    VALUES (?, ?, ?, ?, ?, ?, ?)
                    """, arguments: [r.id, position, p.sequence, p.strapSeconds, p.strapSubseconds,
                                     p.samples == nil ? 1 : 0, Self.encodeEcg(p.samples ?? [])])
            }
        }
    }

    /// Delete one reading; its packets go with it.
    public func deleteEcgReading(id: String) throws {
        try syncWrite { db in
            try db.execute(sql: "DELETE FROM ecgReadingPacket WHERE readingId = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM ecgReading WHERE id = ?", arguments: [id])
        }
    }

    static func encodeEcg(_ samples: [Int16]) -> Data {
        var data = Data(capacity: samples.count * 2)
        for s in samples {
            let u = UInt16(bitPattern: s)
            data.append(UInt8(u & 0xFF))
            data.append(UInt8(u >> 8))
        }
        return data
    }

    /// Signed 16-bit little-endian, as the strap sent them.
    static func decodeEcg(_ data: Data) -> [Int16] {
        let bytes = [UInt8](data)
        return stride(from: 0, to: bytes.count - 1, by: 2).map {
            Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8)
        }
    }
}
