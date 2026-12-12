import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// A PedalBeat export (`ExportArchive`): setlists, own songs and own kits.
    static let pedalBeatExport = UTType(exportedAs: "com.pedalbeat.export", conformingTo: .data)
}

/// A finished export, handed to the file exporter (the user picks where it goes).
struct ExportFile: FileDocument {
    static var readableContentTypes: [UTType] { [.pedalBeatExport] }
    var data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

/// An export waiting for the user to pick its place: the file and its suggested name.
struct PendingExport: Identifiable {
    let id = UUID()
    var file: ExportFile
    var name: String
}

extension PedalViewModel {
    // MARK: Export

    /// A setlist with the user's own songs it plays (PedalBeat's beats and song packs every PedalBeat has: by name).
    func exportSetlist(_ id: UUID) {
        guard requirePro(.export) else { return }
        guard let list = setlists.first(where: { $0.id == id }) else { return }
        let keys = Set(list.entries.flatMap { [$0.key] + ($0.layerKey.map { [$0] } ?? []) })
        let songs = au.library.songs.filter { $0.isUser && keys.contains($0.key) }
        startExport(name: list.name, setlists: [list], songs: songs, kits: [])
    }

    /// One of the user's own songs (imported, or a factory song edited).
    func exportSong(_ song: SongInfo) {
        guard requirePro(.export) else { return }
        startExport(name: song.name.components(separatedBy: " · ").last ?? song.name, setlists: [], songs: [song], kits: [])
    }

    /// One of the user's own kits (made in the Kit Editor).
    func exportKit(_ kit: KitManager.Installed) {
        guard requirePro(.export) else { return }
        startExport(name: kit.name, setlists: [], songs: [], kits: [kit])
    }

    /// Everything of the user's own: all setlists, own songs and own kits (a backup, or to move to another device).
    func exportAll() {
        guard requirePro(.export) else { return }
        let songs = au.library.visibleSongs.filter(\.isUser)
        let kits = sampleKits.filter(\.isOwnKit)
        let day = Date().formatted(.iso8601.year().month().day())
        startExport(name: "PedalBeat Backup \(day)", setlists: setlists, songs: songs, kits: kits, allSettings: true)
    }

    /// Something of the user's to export: is there any?
    var hasOwnContent: Bool {
        !setlists.isEmpty || au.library.visibleSongs.contains(where: \.isUser) || sampleKits.contains(where: \.isOwnKit)
            || !au.songSettings.pinnedKeys.isEmpty
    }

    /// `allSettings`: every song's own settings (a backup), else those of the exported songs and setlists.
    private func startExport(name: String, setlists: [Setlist], songs: [SongInfo], kits: [KitManager.Installed],
                             allSettings: Bool = false) {
        do {
            var manifest = ExportArchive.Manifest()
            manifest.setlists = setlists
            var files: [(path: String, data: Data)] = []
            for (n, song) in songs.enumerated() {
                let folder = "songs/\(n)"
                // A song that can't be written (a pack song in a setlist) is left to the setlist's reference.
                guard let written = try? au.library.exportFiles(song) else { continue }
                for f in written { files.append(("\(folder)/\(f.name)", f.data)) }
                manifest.songs.append(.init(key: song.key, folder: folder))
            }
            // What the songs keep for themselves (pin, Sounds): the exported ones', and those of a setlist's songs.
            let keys = songs.map(\.key) + setlists.flatMap { $0.entries.map(\.key) }
            let kept = au.songSettings.export(keys: allSettings ? nil : keys)
            if !kept.pinned.isEmpty { manifest.songSettings = kept.pinned }
            if !kept.sounds.isEmpty { manifest.sounds = kept.sounds }
            for kit in kits {
                let name = kit.url.lastPathComponent
                files.append(("kits/\(name)", try Data(contentsOf: kit.url)))
                manifest.kits.append(name)
            }
            files.insert(("manifest.json", try JSONEncoder().encode(manifest)), at: 0)
            pendingExport = PendingExport(file: ExportFile(data: ExportArchive.write(files)), name: name)
        } catch {
            importMessage = "Export failed: \(error.localizedDescription)"
        }
    }

    // MARK: Import

    /// `.pedalbeat` files: their kits installed, songs added under the keys they had (setlists find them), setlists
    /// merged — a setlist already here stays unless the one in the file is newer.
    func importExports(_ urls: [URL]) {
        var kitsIn = 0, songsIn = 0, setlistsIn = 0
        var errors: [String] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let files = try ExportArchive.read(try Data(contentsOf: url))
                guard let json = files.first(where: { $0.path == "manifest.json" })?.data else { throw ExportArchive.ReadError.damaged }
                let manifest = try JSONDecoder().decode(ExportArchive.Manifest.self, from: json)
                // Kits: through the kit import (a temporary file each).
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("pedalbeat-import-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: tmp) }
                var kitURLs: [URL] = []
                for name in manifest.kits {
                    guard let data = files.first(where: { $0.path == "kits/\(name)" })?.data else { continue }
                    let u = tmp.appendingPathComponent((name as NSString).lastPathComponent)
                    try data.write(to: u)
                    kitURLs.append(u)
                }
                if !kitURLs.isEmpty { importKits(kitURLs, selectLast: false); kitsIn += kitURLs.count }
                // Songs, under the keys they had.
                for song in manifest.songs {
                    let prefix = song.folder + "/"
                    let own = files.filter { $0.path.hasPrefix(prefix) }
                        .map { (name: String($0.path.dropFirst(prefix.count)), data: $0.data) }
                    if (try? au.library.importExported(key: song.key, files: own)) != nil { songsIn += 1 }
                }
                // What the songs keep for themselves (their kits by id: installed above).
                au.songSettings.merge(pinned: manifest.songSettings ?? [:], sounds: manifest.sounds ?? [:])
                // Setlists: new ones added, known ones replaced when the file's is newer.
                if !manifest.setlists.isEmpty {
                    au.setlists.update { lists in
                        for s in manifest.setlists {
                            if let i = lists.firstIndex(where: { $0.id == s.id }) {
                                if s.modified > lists[i].modified { lists[i] = s }
                            } else {
                                lists.append(s)
                            }
                        }
                    }
                    setlistsIn += manifest.setlists.count
                }
            } catch {
                errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        reloadSongs()
        pullSetlists()
        var parts: [String] = []
        if setlistsIn > 0 { parts.append(setlistsIn == 1 ? "1 setlist" : "\(setlistsIn) setlists") }
        if songsIn > 0 { parts.append(songsIn == 1 ? "1 song" : "\(songsIn) songs") }
        if kitsIn > 0 { parts.append(kitsIn == 1 ? "1 kit" : "\(kitsIn) kits") }
        if !errors.isEmpty {
            importMessage = (parts.isEmpty ? "" : "Imported \(parts.joined(separator: ", ")). ") + "Failed: " + errors.joined(separator: "; ")
        } else if !parts.isEmpty {
            importMessage = "Imported " + parts.joined(separator: ", ")
        }
    }
}
