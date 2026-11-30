import Foundation

// Index entries from PedalBeat's own song MIDI files (docs/song-index.md): for every song with a MIDI file,
// its tempo and meter from the file, and the factory groove whose drums are most like the song's real drums.
//
//   swiftc -O -parse-as-library -import-objc-header Core/PedalBeat-Bridging-Header.h -I Core \
//     -I ThirdParty/onnxruntime/include Core/*.swift Core/*/*.swift Tools/SongIndex/MIDIIndex/main.swift \
//     build/songpack-tool/SolititoORT.o -L ThirdParty/onnxruntime/lib -lonnxruntime -lc++ \
//     -Xlinker -rpath -Xlinker $PWD/ThirdParty/onnxruntime/lib -o build/midiindex
//   ./build/midiindex [<pedalbeat-data>]
//
// Reads <data>/midi-songs/midi_songs_available.json (title, artist, file) and writes
// <data>/song-index/midi-index.tsv: title, artist, bpm, signature, groove genre, groove, similarity, parts, file.
//
// The song's groove: `MIDISongSplitter` cuts the song; the groove it plays longest is compared bar by bar with
// each factory groove of the same meter (the splitter's weighted, timing-tolerant similarity), less a penalty
// for the tempo distance (half and double time allowed).

struct FactoryGroove {
    let genre: String
    let name: String
    let tempo: Double
    let signature: String
    let bars: [[MIDISongSplitter.Hit]]
}

func bars(of file: MIDIDrumFile) -> [[MIDISongSplitter.Hit]] {
    let bar = max(file.barTicks, 1)
    let count = max(1, (file.lengthTicks + bar - 1) / bar)
    var out = [[MIDISongSplitter.Hit]](repeating: [], count: count)
    for e in file.events {
        let i = min(Int(e.tick) / bar, count - 1)
        guard let d = Drum(rawValue: Int(e.drum)) else { continue }
        out[i].append(MIDISongSplitter.Hit(offset: Int(e.tick) - i * bar, gm: Int(d.gmNote), velocity: Int(e.velocity)))
    }
    return out
}

/// The factory grooves: each factory song that is one groove (not "A / B"), its first part.
func factoryGrooves() -> [FactoryGroove] {
    let lib = SongLibrary(store: SongStore())
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pedalbeat-grooves-\(getpid())")
    defer { try? FileManager.default.removeItem(at: tmp) }
    var out: [FactoryGroove] = []
    for s in lib.songs where !s.isUser && !s.name.contains(" / ") {
        let dir = tmp.appendingPathComponent(String(s.id))
        guard (try? lib.exportSong(s, to: dir)) != nil,
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil),
              // The first groove's drums: "Groove A.mid", not its bass file ("Groove A Bass.mid").
              let main = files.filter({ MIDISongImporter.role(for: $0.lastPathComponent) == .main
                                        && !$0.lastPathComponent.lowercased().contains("bass") })
                  .sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).first,
              let data = try? Data(contentsOf: main),
              let file = try? MIDIDrumFile(data: data, name: main.lastPathComponent) else { continue }
        let genre = s.genre.components(separatedBy: " › ").first ?? s.genre
        out.append(FactoryGroove(genre: genre, name: s.name, tempo: s.tempo, signature: s.timeSignature, bars: bars(of: file)))
    }
    return out
}

/// A song's groove reduced to its skeleton: on the 16th grid (triplets for 12/8), kick, snare, rim, hats, ride and
/// toms only (no crash, no percussion), velocities in three steps, at most two bars.
func skeleton(_ bars: [[MIDISongSplitter.Hit]], signature: String) -> [[MIDISongSplitter.Hit]] {
    let grid = signature == "12/8" || signature == "6/8" ? 160 : 120
    let keep: Set<Int> = [35, 36, 37, 38, 40, 42, 44, 46, 51, 53, 59, 41, 43, 45, 47, 48, 50]
    return bars.prefix(2).map { bar in
        var seen = Set<Int>()
        return bar.compactMap { h -> MIDISongSplitter.Hit? in
            guard keep.contains(h.gm) else { return nil }
            let step = Int((Double(h.offset) / Double(grid)).rounded()) * grid
            guard seen.insert(step << 8 | h.gm).inserted else { return nil }
            return MIDISongSplitter.Hit(offset: step, gm: h.gm, velocity: h.velocity >= 100 ? 120 : (h.velocity >= 60 ? 90 : 50))
        }
    }
}

func similarity(_ a: [[MIDISongSplitter.Hit]], _ b: [[MIDISongSplitter.Hit]]) -> Double {
    let n = max(a.count, b.count)
    guard n > 0, !a.isEmpty, !b.isEmpty else { return 0 }
    return (0..<n).reduce(0) { $0 + MIDISongSplitter.Analysis.similarity(a[$1 % a.count], b[$1 % b.count]) } / Double(n)
}

func tempoDistance(_ song: Double, _ groove: Double) -> Double {
    [1.0, 0.5, 2.0].map { abs(log2(song * $0 / groove)) + ($0 == 1 ? 0 : 0.1) }.min()!
}

@main struct MIDIIndex {
    static func main() {
        let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "../pedalbeat-data")
        let listURL = root.appendingPathComponent("midi-songs/midi_songs_available.json")
        guard let listData = try? Data(contentsOf: listURL),
              let json = try? JSONSerialization.jsonObject(with: listData) as? [String: Any],
              let songs = json["songs"] as? [[String: Any]] else {
            print("Can't read \(listURL.path)"); exit(1)
        }
        let grooves = factoryGrooves()
        print("\(grooves.count) factory grooves; \(songs.count) song MIDI files")
        if ProcessInfo.processInfo.environment["MIDIINDEX_DEBUG"] != nil {
            for g in grooves.prefix(3) { print(g.genre, g.name, g.signature, "bars", g.bars.map(\.count), g.bars.first?.prefix(4).map { "\($0.offset):\($0.gm)" } ?? []) }
        }
        var lines = ["# PedalBeat song index from PedalBeat's own MIDI files: tempo and meter from the file, the groove",
                     "# from the song's drums. Columns: title, artist, bpm, signature, groove genre, groove, similarity, parts, file"]
        var done = 0, skipped = 0
        var missing: [(name: String, sig: String, bars: [[MIDISongSplitter.Hit]], info: String)] = []
        var bySim: [Int: Int] = [:]
        for s in songs {
            guard let title = s["title"] as? String, let artist = s["artist"] as? String, let rel = s["midi_file"] as? String,
                  let data = try? Data(contentsOf: root.appendingPathComponent("midi-songs").appendingPathComponent(rel)),
                  let r = MIDISongSplitter.split(data, name: "\(artist) - \(title).mid"),
                  // The groove the song plays longest (not the first: that may be a quiet start).
                  let mainName = r.layout.parts.indices.max(by: { (r.summary.partUse.indices.contains($0) ? r.summary.partUse[$0] : 0)
                      < (r.summary.partUse.indices.contains($1) ? r.summary.partUse[$1] : 0) }).map({ r.layout.parts[$0].main }),
                  let mainData = r.files.first(where: { $0.name == mainName })?.data,
                  let main = try? MIDIDrumFile(data: mainData, name: mainName) else { skipped += 1; continue }
            let songBars = bars(of: main)
            let tempo = r.summary.tempo, sig = r.summary.signature
            let sameMeter = grooves.filter { $0.signature == sig }
            let candidates = sameMeter.isEmpty ? grooves : sameMeter
            let scored = candidates.map { g -> (FactoryGroove, Double, Double) in
                let sim = similarity(songBars, g.bars)
                return (g, sim, sim - 0.5 * tempoDistance(tempo, g.tempo))
            }
            guard let best = scored.max(by: { $0.2 < $1.2 }) else { skipped += 1; continue }
            bySim[Int(best.1 * 10), default: 0] += 1
            if best.1 < 0.6 {
                missing.append(("\(artist) - \(title)", sig, skeleton(songBars, signature: sig),
                                "\(Int(tempo.rounded())) BPM, \(sig); closest: \(best.0.name) (\(String(format: "%.2f", best.1)))"))
            }
            lines.append([title, artist, String(Int(tempo.rounded())), sig, best.0.genre, best.0.name,
                          String(format: "%.2f", best.1), String(r.summary.parts), rel].joined(separator: "\t"))
            done += 1
        }
        let out = root.appendingPathComponent("song-index/midi-index.tsv")
        try? FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? (lines.joined(separator: "\n") + "\n").write(to: out, atomically: true, encoding: .utf8)
        print("\(done) songs, \(skipped) without usable drums → \(out.path)")
        // How many own grooves would cover the songs without a good one: their skeletons in groups (alike ≥ 0.8).
        var groups: [(sig: String, rep: [[MIDISongSplitter.Hit]], songs: [String])] = []
        var info: [String: String] = [:]
        for m in missing {
            info[m.name] = m.info
            if let g = groups.firstIndex(where: { $0.sig == m.sig && similarity($0.rep, m.bars) >= 0.8 }) { groups[g].songs.append(m.name) }
            else { groups.append((m.sig, m.bars, [m.name])) }
        }
        // The songs whose skeleton only 1 or 2 songs share: no common groove would cover them.
        let alone = groups.filter { $0.songs.count < 3 }.flatMap(\.songs).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        let list = ["# Songs (PedalBeat's MIDI files) with no factory groove alike 0.6 and a drum skeleton that fewer than",
                    "# three songs share: \(alone.count) songs. Artist - Title: tempo, meter; the closest factory groove (similarity).",
                    ""] + alone.map { "\($0): \(info[$0] ?? "")" }
        try? (list.joined(separator: "\n") + "\n").write(to: root.appendingPathComponent("song-index/nicht-passende-songs.txt"),
                                                       atomically: true, encoding: .utf8)
        let sizes = groups.map(\.songs.count).sorted(by: >)
        print("songs without a groove alike 0.6: \(missing.count) → \(groups.count) skeleton groups; sizes \(sizes.prefix(25)); groups of 3+: \(sizes.filter { $0 >= 3 }.count) covering \(sizes.filter { $0 >= 3 }.reduce(0, +)) songs")
        print("drum similarity of the chosen groove (tenths):", bySim.sorted { $0.key < $1.key }.map { "\(Double($0.key) / 10)+: \($0.value)" }.joined(separator: ", "))
    }
}
