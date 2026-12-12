import Foundation

/// A PedalBeat export (`.pedalbeat`): setlists, the user's own songs and own kits in one file — a backup to bring
/// back on another device, or something to hand a bandmate. Imported, its kits and songs are added, its setlists
/// merged (the newer copy of each wins).
///
/// Inside, files by path (little-endian): "PBEX", version, count, then per file its path (UTF-8), whether it is
/// compressed (LZFSE) and its bytes. The paths:
/// - `manifest.json`: `ExportArchive.Manifest` (what is inside, the setlists);
/// - `songs/<n>/song.json` and the song's MIDI files (as `SongLibrary.exportSong` writes them);
/// - `kits/<name>.pbkit`: a kit file as it is.
public enum ExportArchive {
    public static let fileExtension = "pedalbeat"
    static let magic = Data("PBEX".utf8)
    static let version: UInt32 = 1

    /// What an export holds.
    public struct Manifest: Codable, Sendable {
        public var format = 1
        public var created = Date()
        /// The setlists, as they are.
        public var setlists: [Setlist] = []
        /// The songs: each one's library key (kept on import, so a setlist finds its songs) and folder.
        public var songs: [Song] = []
        /// The kits' file names under `kits/`.
        public var kits: [String] = []
        /// The songs' own settings ("Remember for this song", by song key) and Sounds; nil in exports before
        /// 12.12.2026.
        public var songSettings: [String: SongSettings]?
        public var sounds: [String: [Double]]?

        public struct Song: Codable, Sendable {
            public var key: String
            public var folder: String
            public init(key: String, folder: String) { self.key = key; self.folder = folder }
        }

        public init() {}
    }

    public enum ReadError: LocalizedError {
        case notAnExport, damaged
        public var errorDescription: String? {
            switch self {
            case .notAnExport: "This file is not a PedalBeat export (.pedalbeat)."
            case .damaged: "This PedalBeat export is damaged."
            }
        }
    }

    /// The archive of `files` (path → bytes). Each file is compressed when that makes it smaller.
    public static func write(_ files: [(path: String, data: Data)]) -> Data {
        var out = magic
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
        func u64(_ v: UInt64) { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
        u32(version)
        u32(UInt32(files.count))
        for f in files {
            let path = Data(f.path.utf8)
            u32(UInt32(path.count))
            out.append(path)
            let packed = (try? (f.data as NSData).compressed(using: .lzfse) as Data) ?? f.data
            let compressed = packed.count < f.data.count
            out.append(compressed ? 1 : 0)
            let body = compressed ? packed : f.data
            u64(UInt64(body.count))
            out.append(body)
        }
        return out
    }

    /// The files of an archive (path → bytes).
    public static func read(_ data: Data) throws -> [(path: String, data: Data)] {
        guard data.count >= 12, data.prefix(4) == magic else { throw ReadError.notAnExport }
        var at = data.startIndex + 4
        func take(_ n: Int) throws -> Data {
            guard n >= 0, at + n <= data.endIndex else { throw ReadError.damaged }
            defer { at += n }
            return data[at..<(at + n)]
        }
        func u32() throws -> UInt32 { try take(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian }
        func u64() throws -> UInt64 { try take(8).withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }.littleEndian }
        guard try u32() <= version else { throw ReadError.damaged }
        let count = Int(try u32())
        var files: [(String, Data)] = []
        for _ in 0..<count {
            guard let path = String(data: try take(Int(try u32())), encoding: .utf8) else { throw ReadError.damaged }
            let compressed = try take(1).first == 1
            let size = try u64()
            guard size <= UInt64(data.count) else { throw ReadError.damaged }
            let body = Data(try take(Int(size)))
            let plain = compressed ? try (body as NSData).decompressed(using: .lzfse) as Data : body
            // Only plain relative paths (no "..", no absolute path): an archive cannot write outside its folder.
            guard !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { throw ReadError.damaged }
            files.append((path, plain))
        }
        return files
    }
}
