import Foundation
import ZIPFoundation

/// The layout of an export Aura could not read, with none of its values: the files it holds, each CSV's
/// columns and row count, each JSON's keys, each XML's element names. A tester can send this safely, and it is
/// enough to teach a reader a layout it has not seen.
public enum ExportShape {
    /// How much of one file is read to learn its layout.
    static let sampleBytes = 2 * 1_048_576
    static let maxFiles = 60

    /// Describes a file, a folder or a zip (looked into without unpacking it). `name` is the file's name as the
    /// wearer chose it; the URL is often Aura's own temporary copy.
    public static func describe(_ url: URL, name: String? = nil) -> String {
        var lines = ["Aura export layout (names and counts only, no values)", ""]
        var isFolder: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
        if isFolder.boolValue {
            let files = (FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey])?
                .compactMap { $0 as? URL } ?? []).filter { !$0.hasDirectoryPath }
            lines.append("\(name.map { "\($0): " } ?? "")folder with \(files.count) files")
            for file in files.prefix(maxFiles) {
                let relative = file.path.replacingOccurrences(of: url.path + "/", with: "")
                let data = (try? FileHandle(forReadingFrom: file)).flatMap { try? $0.read(upToCount: sampleBytes) } ?? Data()
                lines += entry(relative, size: (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? data.count, sample: data)
            }
        } else if let archive = try? Archive(url: url, accessMode: .read) {
            let files = archive.filter { $0.type == .file }
            lines.append("\(name.map { "\($0): " } ?? "")zip with \(files.count) files")
            for item in files.prefix(maxFiles) {
                var data = Data()
                _ = try? archive.extract(item, bufferSize: 64 * 1024, skipCRC32: true) { chunk in
                    if data.count < sampleBytes { data.append(chunk) }
                }
                lines += entry(item.path, size: Int(item.uncompressedSize), sample: data)
            }
        } else {
            let data = (try? FileHandle(forReadingFrom: url)).flatMap { try? $0.read(upToCount: sampleBytes) } ?? Data()
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? data.count
            lines += entry(name ?? url.lastPathComponent, size: size, sample: data)
        }
        return lines.joined(separator: "\n")
    }

    static func entry(_ name: String, size: Int, sample: Data) -> [String] {
        var out = ["", "• \(name) (\(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)))"]
        let lower = name.lowercased()
        if lower.hasSuffix(".csv") || lower.hasSuffix(".tsv") {
            out += csv(sample, separator: lower.hasSuffix(".tsv") ? "\t" : nil, whole: sample.count >= size)
        } else if lower.hasSuffix(".json") {
            out += json(sample)
        } else if lower.hasSuffix(".xml") || lower.hasSuffix(".gpx") || lower.hasSuffix(".tcx") {
            out += xml(sample)
        }
        return out
    }

    /// The header line and how many rows follow; the separator is guessed from the header.
    static func csv(_ data: Data, separator: Character?, whole: Bool) -> [String] {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return [] }
        let rows = text.split(whereSeparator: \.isNewline)
        guard let header = rows.first else { return ["  empty"] }
        func occurrences(_ mark: Character) -> Int { header.filter { $0 == mark }.count }
        let sep = separator ?? ([",", ";", "\t"] as [Character]).max { occurrences($0) < occurrences($1) } ?? ","
        let columns = header.split(separator: sep, omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")) }
        return ["  columns: " + columns.joined(separator: " | "),
                "  rows: \(rows.count - 1)\(whole ? "" : "+ (counted in the first part)")"]
    }

    /// Key names, nested two levels, with array lengths; never a value.
    static func json(_ data: Data) -> [String] {
        guard let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return ["  JSON larger than the part read, or not JSON"]
        }
        var out: [String] = []
        func walk(_ value: Any, _ path: String, _ depth: Int) {
            if let dict = value as? [String: Any] {
                out.append("  \(path.isEmpty ? "{}" : path): keys " + dict.keys.sorted().joined(separator: ", "))
                if depth < 2 { for key in dict.keys.sorted() { walk(dict[key]!, path.isEmpty ? key : "\(path).\(key)", depth + 1) } }
            } else if let array = value as? [Any] {
                out.append("  \(path.isEmpty ? "[]" : path): \(array.count) items")
                if depth < 2, let first = array.first { walk(first, path + "[0]", depth + 1) }
            }
        }
        walk(object, "", 0)
        return Array(out.prefix(40))
    }

    /// Element names and how often each appears in the part read.
    static func xml(_ data: Data) -> [String] {
        final class Counter: NSObject, XMLParserDelegate {
            var counts: [String: Int] = [:]
            var order: [String] = []
            func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                        qualifiedName: String?, attributes: [String: String] = [:]) {
                if counts[name] == nil { order.append(name) }
                counts[name, default: 0] += 1
            }
        }
        let counter = Counter()
        let parser = XMLParser(data: data)
        parser.delegate = counter
        parser.parse()
        return counter.order.prefix(30).map { "  <\($0)> × \(counter.counts[$0]!)" }
    }
}
