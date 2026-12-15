import Foundation

// Builds the song charts (Core/SongCharts.swift) from the song folders Tools/build-songpack.sh cuts from the MIDIs
// (pedalbeat-data/build/songpack, drum_songs/<Artist>/<Title>/): per song only facts, no notes. Its tempo and meter,
// the key's root, the chord shares, each part's chords, the form, and the PedalBeat groove the Songs tab plays it
// with (the song index's match: same meter, subdivision and swing). Songs without a form or part chords, not in the
// index, or whose groove has another meter are left out. Then every chart is played once through
// `SongLibrary.chartSong` as a check.
//
//   songcharts <songpack_dir> <out.json>

let args = CommandLine.arguments
guard args.count == 3 else {
    print("usage: songcharts <songpack_dir> <out.json>")
    exit(2)
}
let root = URL(fileURLWithPath: args[1]).standardizedFileURL
let outURL = URL(fileURLWithPath: args[2])

var entries: [MIDIFolderImport.Entry] = []
let base = root.pathComponents.count
guard let en = FileManager.default.enumerator(at: root.appendingPathComponent(SongIndex.songDrumsPack.replacingOccurrences(of: " ", with: "_")),
                                              includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
    print("can't read \(root.path)/drum_songs")
    exit(1)
}
for case let f as URL in en where ["mid", "midi"].contains(f.pathExtension.lowercased())
    || f.lastPathComponent.lowercased() == SongLibrary.songFileName {
    guard let d = try? Data(contentsOf: f) else { continue }
    entries.append(.init(path: Array(f.standardizedFileURL.pathComponents.dropFirst(base)), data: d))
}
let plan = MIDIFolderImport.plan(entries)

let engine = DrumEngine()
let library = SongLibrary(store: engine.store)
let index = Dictionary(SongIndex.entries.map { (SongIndex.songKey(artist: $0.artist, title: $0.title), $0) },
                       uniquingKeysWith: { a, _ in a })
func rounded(_ v: Float) -> Float { (v * 1000).rounded() / 1000 }

var charts: [SongChart] = []
var noChart = 0, notInIndex = 0, noGroove = 0, otherMeter = 0, unread = 0
var meterPairs: [String: Int] = [:]
var stretched = 0
var regrooved: [String: Int] = [:]
for g in plan.groups {
    let parts = g.genre.components(separatedBy: " › ")
    guard parts.count >= 2, SongIndex.normalize(parts[0]) == SongIndex.normalize(SongIndex.songDrumsPack) else { continue }
    let artist = parts.dropFirst().joined(separator: " ")
    let files = g.files.compactMap { try? MIDIDrumFile(data: $0.data, name: $0.name) }
    guard let layout = g.layout ?? MIDISongImporter.layout(for: files),
          let song = MIDISongImporter.makeSong(name: g.name, files: files, layout: layout, key: "chart/\(artist)/\(g.name)",
                                               genre: g.genre) else { unread += 1; continue }
    guard !song.form.isEmpty, song.parts.contains(where: { !$0.chords.isEmpty }) else { noChart += 1; continue }
    guard let entry = index[SongIndex.songKey(artist: artist, title: g.name)] else { notInIndex += 1; continue }
    guard let preferred = library.song(for: entry.target) else { noGroove += 1; continue }
    // The groove must play the song's bar (`SongCharts.fits`: the same ticks, or the same meter with other ticks,
    // stretched). The index's match first; when its meter differs (a waltz matched to a 4/4 groove), PedalBeat's own
    // groove in the song's meter: of the same genre if there is one, nearest in tempo.
    func fits(_ info: SongInfo) -> Bool {
        let r = engine.store.songs[info.id]
        return SongCharts.fits(grooveBar: Int(r.barTicks), grooveBeat: Int(r.beatTicks), grooveMeter: info.timeSignature,
                               songBar: song.barTicks, songBeat: song.beatTicks, songMeter: song.timeSignature)
    }
    var groove = preferred
    if !fits(preferred) {
        let candidates = library.songs.filter { !$0.isUser && fits($0) }
        guard let pick = candidates.min(by: {
            ($0.genre == preferred.genre ? 0 : 1, abs($0.tempo - song.tempo)) < ($1.genre == preferred.genre ? 0 : 1, abs($1.tempo - song.tempo))
        }) else {
            otherMeter += 1
            meterPairs["\(song.timeSignature) (\(song.barTicks)/\(song.beatTicks)) → \(preferred.timeSignature)", default: 0] += 1
            print("  no own groove in \(song.timeSignature): \(artist) / \(g.name)")
            continue
        }
        groove = pick
        regrooved[pick.genre, default: 0] += 1
    }
    let g = engine.store.songs[groove.id]
    let sameTicks = Int(g.barTicks) == song.barTicks && Int(g.beatTicks) == song.beatTicks
    if !sameTicks { stretched += 1 }
    // Same ticks: the groove's meter names the bar (a 4/4 song with triplets plays as the 12/8 shuffle it is).
    charts.append(SongChart(
        artist: entry.artist, title: entry.title, bpm: (song.tempo * 10).rounded() / 10,
        timeSignature: sameTicks ? groove.timeSignature : song.timeSignature, barTicks: song.barTicks, beatTicks: song.beatTicks,
        root: song.bassRootPitchClass, profile: song.chordProfile.map(rounded),
        parts: song.parts.map { ChordStep.encode($0.chords) },
        form: song.form.map { SongChart.Section(name: $0.name, part: $0.part, chords: ChordStep.encode($0.chords)) },
        grooveGenre: groove.genre, groove: groove.name.components(separatedBy: " · ").last ?? groove.name))
}
charts.sort { ($0.artist.lowercased(), $0.title.lowercased()) < ($1.artist.lowercased(), $1.title.lowercased()) }
let data = try SongCharts.encode(charts)
try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
try data.write(to: outURL, options: .atomic)

// Check: every chart plays (its groove, a bass line along its chords in every part, its form).
let back = try SongCharts.decode(Data(contentsOf: outURL))
var built = 0, withBass = 0, problems: [String] = []
for c in back {
    guard let info = library.chartSong(c) else {
        let g = library.song(for: c.target)
        let d = g.map { engine.store.songs[$0.id] }
        problems.append("\(c.artist) / \(c.title): no song (chart \(c.timeSignature) \(c.barTicks)/\(c.beatTicks), groove \(c.groove) "
                        + "\(g?.timeSignature ?? "?") \(d.map { "\($0.barTicks)/\($0.beatTicks)" } ?? "?"))")
        continue
    }
    built += 1
    let parts = Int(engine.store.songs[info.id].partCount)
    let lines = (0..<parts).filter { engine.store.bassPattern(engine.store.bass(song: info.id, part: $0)) != nil }.count
    if lines == parts { withBass += 1 } else { problems.append("\(c.artist) / \(c.title): \(lines) of \(parts) parts with bass") }
    if engine.store.form(song: info.id).isEmpty { problems.append("\(c.artist) / \(c.title): no form") }
}
print("""
Song charts \(outURL.path)
  \(String(format: "%.2f", Double(data.count) / 1_000_000)) MB, \(charts.count) charts from \(plan.groups.count) song folders \
(left out: \(noChart) without a chart, \(notInIndex) not in the song index, \(noGroove) without their groove, \
\(otherMeter) with another meter, \(unread) unreadable; \(stretched) with the groove stretched to the song's bar, \(regrooved.values.reduce(0, +)) with another own groove in the song's meter: \(regrooved.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")))
  played back: \(built) of \(back.count), \(withBass) with a bass line in every part
""")
for p in problems.prefix(20) { print("  - \(p)") }
for (k, v) in meterPairs.sorted(by: { $0.value > $1.value }).prefix(12) { print("  meter \(k): \(v)") }
exit(built == back.count && problems.isEmpty ? 0 : 1)
