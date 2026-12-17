import Foundation
import CryptoKit

/// Local Ultimate Guitar section names for known MIDI files (`Tools/ug-forms`).
///
/// Developer data only: the sheets stay outside the repo; this file holds hashes and exact section
/// names/starts so an import of the same MIDI bytes gets the sheet's form 1:1. Nothing of it ships
/// in the app or the song packs (docs/song-form-lab.md, docs/rights.md).
public enum SongForms {
    public static let fileExtension = "pbforms"
    public static let magic = "PBFORMS1"

    public struct Section: Codable, Sendable, Equatable {
        public var startTick: Int
        public var name: String
        public init(startTick: Int, name: String) { self.startTick = startTick; self.name = name }
    }

    public struct Entry: Codable, Sendable, Equatable {
        public var hash: String
        public var artist: String?
        public var title: String?
        public var sections: [Section]
        public var quality: Double
        public init(hash: String, artist: String? = nil, title: String? = nil, sections: [Section], quality: Double) {
            self.hash = hash; self.artist = artist; self.title = title; self.sections = sections; self.quality = quality
        }
    }

    public struct File: Codable, Sendable, Equatable {
        public var version: Int
        public var entries: [Entry]
        public init(version: Int = 1, entries: [Entry]) { self.version = version; self.entries = entries }
    }

    /// SHA-256 of the MIDI bytes, lowercase hex.
    public static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Decodes a `.pbforms` file (JSON with a short magic header line, or plain JSON).
    public static func decode(_ data: Data) throws -> File {
        if let text = String(data: data, encoding: .utf8), text.hasPrefix(magic) {
            let body = text.drop(while: { $0 != "\n" }).dropFirst()
            return try JSONDecoder().decode(File.self, from: Data(body.utf8))
        }
        return try JSONDecoder().decode(File.self, from: data)
    }

    public static func encode(_ file: File) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let body = try enc.encode(file)
        return Data((magic + "\n").utf8) + body
    }

    /// Lookup by MIDI hash. Nil when unknown or the entry has fewer than two sections.
    public static func reference(in file: File, for data: Data) -> MIDISongSplitter.FormReference? {
        let h = hash(data)
        guard let e = file.entries.first(where: { $0.hash == h }), e.sections.count >= 2 else { return nil }
        return .init(sections: e.sections.map { ($0.startTick, $0.name) })
    }
}
