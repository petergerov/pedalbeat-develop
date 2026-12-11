import Foundation

// The song folders of the MIDI Songs pack, cut by the app's own MIDISongSplitter (docs/song-pack.md): replaces
// extract_drums.py and laneextract. Tools/SongPack then packs the folder as before.
//
//   songpacksplit <midi-songs dir> <out dir> [<folder of own songs>…]
//
// Own songs (e.g. pedalbeat-data/cakewalk): .cwp projects (through CWP2MIDI) and .mid files named "Artist - Title",
// a third version of the song in the Songs tab ("own songs › Artist", next to bb and MIDI). Artist and title are
// spelled as in the song index when the song is there (typos, CCR / SRV, a missing dash), so the row is the same.
//
// Reads <midi-songs>/midi_songs_available.json (title, artist, file) and writes into <out>:
//   drum_songs/<Artist>/<Title>/                Intro, Groove A…, fills, Transition, Ending (drums and bass) + song.json
//   own_songs/<Artist>/<Title>/                 the own songs, the same way
//   shaker_songs/ tambourine_songs/ clap_songs/<Artist>/<Title>/   the percussion layers + song.json
//                                               (own songs': …/own songs/<Artist>/<Title>/)
//   songpack_report.md
// Each song.json holds the layout with chords, form, key (bassRoot) and bass scales.

func clean(_ s: String) -> String {
    let bad = CharacterSet(charactersIn: "\\/:*?\"<>|")
    let replaced = s.unicodeScalars.map { bad.contains($0) ? " " : String($0) }.joined()
    let collapsed = replaced.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    let trimmed = collapsed.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
    return trimmed.isEmpty ? "Unknown" : trimmed
}

func write(_ files: [SongLibrary.ImportedFile], name: String, genre: String, layout: MIDISongImporter.SongLayout, to dir: URL) throws {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for f in files { try f.data.write(to: dir.appendingPathComponent(f.name), options: .atomic) }
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    try enc.encode(SongLibrary.SongFile(name: name, genre: genre, layout: layout))
        .write(to: dir.appendingPathComponent(SongLibrary.songFileName), options: .atomic)
}

/// A percussion layer's layout: its sections that have its notes. A part without them keeps its place (the layer
/// rests there, `PercussionData.make`), so part i of the layer plays with part i of the drums.
func percussionLayout(_ l: MIDISongImporter.SongLayout, files: Set<String>) -> MIDISongImporter.SongLayout? {
    let parts = l.parts.map { MIDISongImporter.SongLayout.Part(main: $0.main, fills: $0.fills.filter(files.contains)) }
    guard l.parts.contains(where: { files.contains($0.main) }) else { return nil }
    var out = MIDISongImporter.SongLayout(parts: parts)
    out.intro = l.intro.flatMap { files.contains($0) ? $0 : nil }
    out.transition = l.transition.flatMap { files.contains($0) ? $0 : nil }
    out.outro = l.outro.flatMap { files.contains($0) ? $0 : nil }
    return out
}

/// Edit distance ratio 0…1 of two normalised strings.
func alike(_ a: String, _ b: String) -> Double {
    let x = Array(a), y = Array(b)
    guard !x.isEmpty || !y.isEmpty else { return 1 }
    var prev = Array(0...y.count), cur = [Int](repeating: 0, count: y.count + 1)
    for i in 1...max(x.count, 1) where !x.isEmpty {
        cur[0] = i
        for j in 1...max(y.count, 1) where !y.isEmpty {
            cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
        }
        swap(&prev, &cur)
    }
    return 1 - Double(prev[y.count]) / Double(max(x.count, y.count))
}

/// "Artist - Title (note)" → artist (nil without a dash) and title without the note.
func parseName(_ file: String) -> (artist: String?, title: String) {
    var base = (file as NSString).deletingPathExtension.replacingOccurrences(of: "_", with: " ")
    if let r = base.range(of: #"\s*\([^)]*\)\s*$"#, options: .regularExpression) { base.removeSubrange(r) }
    if let r = base.range(of: #"\s*-\s*"#, options: .regularExpression), r.lowerBound > base.startIndex {
        return (String(base[..<r.lowerBound]).trimmingCharacters(in: .whitespaces),
                String(base[r.upperBound...]).trimmingCharacters(in: .whitespaces))
    }
    return (nil, base.trimmingCharacters(in: .whitespaces))
}

/// The song index's entry for a file's artist and title: the same or a nearly same title (typos), the artist alike
/// (or none given: then the best-known spelling of that title).
func indexEntry(artist: String?, title: String) -> (entry: SongIndex.Entry, score: Double)? {
    func squash(_ s: String) -> String { SongIndex.normalize(s).replacingOccurrences(of: " ", with: "") }
    let t = squash(title), a = artist.map(SongIndex.normalize)
    var best: (SongIndex.Entry, Double)?
    for e in SongIndex.entries {
        let ts = alike(squash(e.title), t)
        guard ts >= 0.8 else { continue }
        let artistScore: Double
        if let a {
            let ea = SongIndex.normalize(e.artist)
            let initials = String(ea.split(separator: " ").filter { $0 != "the" }.compactMap(\.first))
            let sa = a.replacingOccurrences(of: " ", with: ""), sea = ea.replacingOccurrences(of: " ", with: "")
            // The same, contained ("eagles" / "the eagles"), its initials ("ccr", "srv") or nearly the same.
            artistScore = sea.contains(sa) || sa.contains(sea) || initials == sa ? 1 : alike(sea, sa)
            guard artistScore >= 0.6 else { continue }
        } else { artistScore = 0.5 }
        let score = ts + artistScore
        if best == nil || score > best!.1 { best = (e, score) }
    }
    return best
}

/// The index entry for a file name: "Artist - Title", or without a dash every split of its words into artist and
/// title ("Rolling Stones Brownsugar"), the best match wins.
func indexEntry(forFile name: String) -> SongIndex.Entry? {
    let parsed = parseName(name)
    if parsed.artist != nil { return indexEntry(artist: parsed.artist, title: parsed.title)?.entry }
    let words = parsed.title.split(separator: " ").map(String.init)
    var best = indexEntry(artist: nil, title: parsed.title)
    for k in stride(from: 1, to: words.count, by: 1) {
        if let m = indexEntry(artist: words[..<k].joined(separator: " "), title: words[k...].joined(separator: " ")),
           m.score > (best?.score ?? 0) { best = m }
    }
    return best?.entry
}

let args = CommandLine.arguments
func option(_ name: String) -> String? {
    args.first { $0.hasPrefix("--\(name)=") }.map { String($0.dropFirst(name.count + 3)) }
}
let positional = args.dropFirst().filter { !$0.hasPrefix("--") }
guard positional.count >= 2 else {
    print("usage: songpacksplit <midi-songs dir> <out dir> [<folder of own songs>…] [--names=Title,Title]")
    exit(2)
}
let src = URL(fileURLWithPath: positional[0]), out = URL(fileURLWithPath: positional[1])
/// Bass Ahead: re-parse only these titles (comma-separated, case-insensitive).
let nameFilter = option("names").map { Set($0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }) }
guard let listData = try? Data(contentsOf: src.appendingPathComponent("midi_songs_available.json")),
      let json = try? JSONSerialization.jsonObject(with: listData) as? [String: Any],
      var songs = json["songs"] as? [[String: Any]] else {
    print("can't read \(src.path)/midi_songs_available.json"); exit(1)
}
// Own songs: artist and title as in the index when the song is there.
var ownNotes: [String] = []
var ownData: [String: Data] = [:]
var ownSongs: [[String: Any]] = []
for dir in positional.dropFirst(2) {
    let url = URL(fileURLWithPath: dir)
    // MIDI files before Cakewalk projects: a song exported from Cakewalk as MIDI (drums and percussion on channel 10,
    // as the player set it up) wins over its project, which PedalBeat reads without its drum maps.
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted { a, b in
        let ca = (a as NSString).pathExtension.lowercased() == "cwp", cb = (b as NSString).pathExtension.lowercased() == "cwp"
        return ca != cb ? !ca : a < b
    }
    for name in names {
        let ext = (name as NSString).pathExtension.lowercased()
        guard ["cwp", "mid", "midi"].contains(ext) else {
            if !name.hasPrefix(".") { ownNotes.append("\(name): not a Cakewalk project or MIDI file") }
            continue
        }
        guard let raw = try? Data(contentsOf: url.appendingPathComponent(name)) else { continue }
        let midi = ext == "cwp" ? CWP2MIDI.convert(raw) : raw
        guard let midi else { ownNotes.append("\(name): no MIDI tracks"); continue }
        let parsed = parseName(name)
        let entry = indexEntry(forFile: name)
        let artist = entry?.artist ?? parsed.artist ?? "Unknown", title = entry?.title ?? parsed.title
        if entry == nil { ownNotes.append("\(name): not in the song index: a row of its own (\(artist) / \(title))") }
        let key = "own:" + name
        ownData[key] = midi
        ownSongs.append(["title": title, "artist": artist, "midi_file": key, "own": true,
                         "source": ext == "cwp" ? "cakewalk" : "own midi"])
    }
}
songs = ownSongs + songs
let fm = FileManager.default
for folder in ["drum_songs", "own_songs", "Own Songs"] + PercussionInstrument.allCases.map(\.folder) {
    try? fm.removeItem(at: out.appendingPathComponent(folder))
}

var written = 0, skipped: [String] = [], seen = Set<String>()
var index: [[String: Any]] = []
var parts: [Int: Int] = [:], fills = 0, intro = 0, ending = 0, transition = 0, bass = 0, keyed = 0
var layers: [String: Int] = [:]
for s in songs {
    guard let title = s["title"] as? String, let artist = s["artist"] as? String, let rel = s["midi_file"] as? String else { continue }
    if let nameFilter, !nameFilter.contains(title.lowercased()) { continue }
    let isOwn = s["own"] as? Bool ?? false
    let folder = clean(artist) + "/" + clean(title)
    let pack = isOwn ? SongIndex.ownSongsPack : SongIndex.songDrumsPack
    let drumFolder = isOwn ? "own_songs" : "drum_songs"
    // One MIDI per song and version (the first own file of a song wins: a .mid export over its .cwp project).
    guard seen.insert(drumFolder + "/" + SongIndex.songKey(artist: artist, title: title)).inserted else { continue }
    guard let data = ownData[rel] ?? (try? Data(contentsOf: src.appendingPathComponent(rel))),
          let r = MIDISongSplitter.split(data, name: "\(artist) - \(title).mid") else { skipped.append("\(artist) - \(title)"); continue }
    do {
        try write(r.files, name: title, genre: "\(pack) › \(artist)", layout: r.layout,
                  to: out.appendingPathComponent("\(drumFolder)/\(folder)"))
        if let form = r.layout.form {
            print("form \(artist) - \(title): " + form.map(\.name).joined(separator: " · "))
        }
        for inst in r.percussion {
            // The files with this instrument's notes (shaker: also maracas, as PercussionData reads them).
            let voices: Set<UInt8> = inst == .shaker ? [UInt8(Drum.shaker.rawValue), UInt8(Drum.maracas.rawValue)]
                                                     : [UInt8(inst.drum.rawValue)]
            let names = Set(r.percussionFiles.filter { f in
                (try? MIDIDrumFile(data: f.data, name: f.name))?.events.contains { voices.contains($0.drum) } ?? false
            }.map(\.name))
            guard let l = percussionLayout(r.layout, files: names) else { continue }
            let used = Set([l.intro, l.transition, l.outro].compactMap { $0 } + l.parts.flatMap { [$0.main] + $0.fills })
            // An own song's layer: "shaker songs › own songs › Artist" (its link key keeps "own songs").
            try write(r.percussionFiles.filter { used.contains($0.name) }, name: title,
                      genre: isOwn ? "\(inst.pack) › \(pack) › \(artist)" : "\(inst.pack) › \(artist)",
                      layout: l, to: out.appendingPathComponent(isOwn ? "\(inst.folder)/own songs/\(folder)" : "\(inst.folder)/\(folder)"))
            layers[inst.name, default: 0] += 1
        }
    } catch {
        skipped.append("\(artist) - \(title): \(error)"); continue
    }
    written += 1
    let sum = r.summary
    index.append(["artist": artist, "title": title, "folder": "\(drumFolder)/\(folder)", "bpm": Int(sum.tempo.rounded()),
                  "time_signature": sum.signature, "parts": sum.parts, "fills": sum.fills, "intro": sum.intro,
                  "ending": sum.ending, "transition": sum.transition, "bass": sum.bass, "key": sum.key ?? "",
                  "percussion": sum.percussion.map(\.name), "source": s["source"] as? String ?? ""])
    parts[sum.parts, default: 0] += 1
    fills += sum.fills
    if sum.intro { intro += 1 }
    if sum.ending { ending += 1 }
    if sum.transition { transition += 1 }
    if sum.bass { bass += 1 }
    if sum.key != nil { keyed += 1 }
}

let report = [
    "# MIDI Songs: cut by MIDISongSplitter", "",
    "\(written) songs written, \(skipped.count) without usable drums.", "",
    "- Parts per song: " + parts.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: ", "),
    "- Fills: \(fills) (\(String(format: "%.1f", Double(fills) / Double(max(written, 1)))) per song)",
    "- Intro \(intro), ending \(ending), transition \(transition), bass \(bass), key \(keyed)",
    "- Percussion layers: " + layers.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "), "",
    "- Own songs (Cakewalk projects, MIDI files): \(ownSongs.count)", "",
    "## Own songs", "", ] + ownSongs.map { "- \(($0["midi_file"] as? String ?? "").dropFirst(4)) → \($0["artist"] ?? "") / \($0["title"] ?? "")" }
    + ["", "## Notes", ""] + ownNotes.map { "- \($0)" } + ["", "## Not split", ""] + skipped.map { "- \($0)" }
// drum_songs/index.json, as extract_drums.py wrote it (and a little more): one entry per song.
if let data = try? JSONSerialization.data(withJSONObject: index, options: [.prettyPrinted, .sortedKeys]) {
    try? data.write(to: out.appendingPathComponent("drum_songs/index.json"))
}
try? (report.joined(separator: "\n") + "\n").write(to: out.appendingPathComponent("songpack_report.md"), atomically: true, encoding: .utf8)
print(report.prefix(8).joined(separator: "\n"))
