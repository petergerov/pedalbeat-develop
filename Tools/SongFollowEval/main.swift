import Foundation
import AVFoundation
import AudioToolbox

// Bass Follow on whole songs: renders a song's original MIDI (its harmony parts — no drums, no bass —
// on one GM guitar of macOS), plays the song in the engine as live (drums and bass from the song pack,
// the rendered audio into the guitar input from the first groove bar on) and measures how often the
// *bass* plays the song's chord (its form, from the same MIDI), how fast it follows a change and how often
// it jumps to a wrong chord — for the chord models with and without the song's chords and form.
//
//   swiftc -O -import-objc-header Core/PedalBeat-Bridging-Header.h -I Core -I ThirdParty/onnxruntime/include \
//     Core/*.swift Core/*/*.swift Tools/SongFollowEval/main.swift build/songpack-tool/SolititoORT.o \
//     -L ThirdParty/onnxruntime/lib -lonnxruntime -lc++ -Xlinker -rpath -Xlinker $PWD/ThirdParty/onnxruntime/lib \
//     -o build/songfolloweval
//   ./build/songfolloweval --config=full [--songs=12] [--program=25] [--names="Hotel California,Kryptonite"] [--check=comb] [--pedal] [--gaps=8]
//   ./build/songfolloweval --config=full --songs=6 --report   # sure-% + chart-mismatch ranking (Bass Ahead)
//   ./build/songfolloweval --config=full --wav=path.wav --names="Song" --label-form   # real-guitar WAV
//   ./build/songfolloweval --config=full --strum [--program=30]   # only the chart's chords, strummed (no melody)
//
// --config: old (chroma guitar model, no song knowledge), bp (Basic Pitch, none), prior (Basic Pitch + the
// song's chords), full (Basic Pitch + chords + prediction along the song's form), nopredict (as the plug-in with
// Predict off: the prediction helps the detection, but never changes the bass by itself), learn (no chart and no
// chord knowledge, as PedalBeat's beats: Bass Follow learns the chords as they are played, docs/bass-follow.md 7.9;
// --predict=0 as with Predict off, --nomemory without the learning, --nolearnedchords without the chords played
// standing in for the song's, --learnedheld new chords held back, --memcommit the bass changing on a guess by itself,
// --debugmemory prints what is learned and expected). --nochart: any config without the song's charts.
// Timing (Bass Follow speed): --grid=0…3 (Every Beat, Strong Beats, Bar, Instant), --fconfirm=N (follower
// confirmations of a model chord), --dconfirm=onset,sustain (detector runs), --lag=frames --avg=frames (Basic Pitch
// frames reported), --hop=seconds (Basic Pitch run cadence), --novelty=0…2 (how much the notes must change at a
// strum for a quick change), --fastconf=0…1 (a clear change at a strum locks on the first run; above 1 off),
// --instantall (Instant takes every chord at once, not only clear ones), --ort (Basic Pitch on ONNX Runtime, as before
// 14.12.2026, instead of Core ML). "heard" latency: until a bass note of the
// new chord sounds (not only taken over).
// Needs Extension/Resources/Content/SongPack.pbcp and ../pedalbeat-data/midi-songs (midi_map.json, midis/).
// The labels come from the same MIDIs as the audio: this checks recognition and following through real
// song forms, not real guitar playing. Real guitar: see docs/bass-ahead-real-guitar.md.

func option(_ name: String) -> String? {
    CommandLine.arguments.first { $0.hasPrefix("--\(name)=") }.map { String($0.dropFirst(name.count + 3)) }
}
let config = option("config") ?? "full"
let songLimit = option("songs").flatMap(Int.init) ?? 12
let program = UInt8(option("program").flatMap(Int.init) ?? 25)
let sr = 44100.0
if let m = option("fast").flatMap(Float.init) { ChordPredictor.fastMargin = m }
if let c = option("cautious").flatMap(Int.init) { BassFollow.unsureExtraConfirm = c }
if let d = option("decay").flatMap(Float.init) { ChordPredictor.decay = d }
if let m = option("move").flatMap(Float.init) { ChordPredictor.moveMargin = m }
if let c = option("fconfirm").flatMap(Int.init) { BassFollow.frameConfirm = c }
if let d = option("dconfirm")?.split(separator: ",").compactMap({ Int($0) }), d.count == 2 {
    ChordDetector.basicPitchTuning.confirmOnset = d[0]; ChordDetector.basicPitchTuning.confirmSustain = d[1]
}
if let l = option("lag").flatMap(Int.init) { BasicPitchEngine.lagFrames = l }
if let a = option("avg").flatMap(Int.init) { BasicPitchEngine.averageFrames = a }
if let h = option("hop").flatMap(Double.init) { BasicPitchEngine.minRunEvery = Int(h * BasicPitchEngine.sampleRate) }
if let v = option("novelty").flatMap(Float.init) { ChordDetector.basicPitchTuning.novelty = v }
if let v = option("fastconf").flatMap(Float.init) { ChordDetector.basicPitchTuning.fastConfidence = v }
if CommandLine.arguments.contains("--ort") { BasicPitchEngine.onnxRuntime = true }
// Beat confirmation and the run at the strum (docs/bass-follow.md 7.11; the beat on with bonus 1 and penalty 0, the run
// off): --beatconf=0|1, --beatwin=early,late,seconds
// (beats, beats, s), --beatsteps=bonus,penalty, --onsetrun=seconds (below 0: off).
if let v = option("beatconf").flatMap(Int.init) { ChordDetector.beatTuning.on = v != 0 }
if let w = option("beatwin")?.split(separator: ",").compactMap({ Double($0) }), w.count == 3 {
    ChordDetector.beatTuning.early = w[0]; ChordDetector.beatTuning.late = w[1]; ChordDetector.beatTuning.lateSeconds = w[2]
}
if let b = option("beatsteps")?.split(separator: ",").compactMap({ Int($0) }), b.count == 2 {
    ChordDetector.beatTuning.bonus = b[0]; ChordDetector.beatTuning.penalty = b[1]
}
if let v = option("onsetrun").flatMap(Double.init) { ChordDetector.onsetRunDelay = v }
if CommandLine.arguments.contains("--instantall") { ChordFollower.instantTakesAll = true }
if CommandLine.arguments.contains("--debugmemory") { BassFollow.debugMemory = true }
if CommandLine.arguments.contains("--memcommit") { BassFollow.memoryCommits = true }
if CommandLine.arguments.contains("--nolearnedchords") { BassFollow.learnsChords = false }
if CommandLine.arguments.contains("--learnedheld") { ChordDetector.learnedNewNeutral = false }
let dataDir = URL(fileURLWithPath: "../pedalbeat-data/midi-songs")
// --latfile=path: every chord change's latency (taken over, heard, the chord's length) appended, one per line.
let latFile: FileHandle? = option("latfile").flatMap { p in
    if !FileManager.default.fileExists(atPath: p) { FileManager.default.createFile(atPath: p, contents: nil) }
    let h = FileHandle(forWritingAtPath: p); h?.seekToEndOfFile(); return h
}

// MARK: - MIDI file

struct MIDINote { var tick: Int; var channel: Int; var pitch: Int; var velocity: Int; var on: Bool }
struct MIDISong { var division: Int; var tempos: [(tick: Int, usPerQuarter: Int)]; var notes: [MIDINote]; var programs: [Int: Int] }

func parseMIDI(_ data: Data) -> MIDISong? {
    let b = [UInt8](data)
    var p = 0
    func u32() -> Int { defer { p += 4 }; return Int(b[p]) << 24 | Int(b[p + 1]) << 16 | Int(b[p + 2]) << 8 | Int(b[p + 3]) }
    func u16() -> Int { defer { p += 2 }; return Int(b[p]) << 8 | Int(b[p + 1]) }
    func vlq() -> Int { var v = 0; while p < b.count { let c = b[p]; p += 1; v = v << 7 | Int(c & 0x7F); if c & 0x80 == 0 { break } }; return v }
    guard b.count > 14, String(bytes: b[0..<4], encoding: .ascii) == "MThd" else { return nil }
    p = 8
    _ = u16(); let ntracks = u16(); let division = u16()
    guard division & 0x8000 == 0 else { return nil }      // SMPTE time: not supported
    var song = MIDISong(division: division, tempos: [], notes: [], programs: [:])
    for _ in 0..<ntracks {
        guard p + 8 <= b.count, String(bytes: b[p..<p + 4], encoding: .ascii) == "MTrk" else { break }
        p += 4
        let len = u32(), end = min(p + len, b.count)
        var tick = 0, status: UInt8 = 0
        while p < end {
            tick += vlq()
            var s = b[p]
            if s & 0x80 != 0 { p += 1; if s < 0xF0 { status = s } } else { s = status }
            switch s & 0xF0 {
            case 0x80, 0x90:
                let pitch = Int(b[p]), vel = Int(b[p + 1]); p += 2
                song.notes.append(MIDINote(tick: tick, channel: Int(s & 0x0F), pitch: pitch, velocity: vel, on: s & 0xF0 == 0x90 && vel > 0))
            case 0xA0, 0xB0, 0xE0: p += 2
            case 0xC0: song.programs[Int(s & 0x0F)] = Int(b[p]); p += 1
            case 0xD0: p += 1
            default:
                if s == 0xFF {
                    let type = b[p]; p += 1
                    let l = vlq()
                    if type == 0x51 && l == 3 { song.tempos.append((tick, Int(b[p]) << 16 | Int(b[p + 1]) << 8 | Int(b[p + 2]))) }
                    p += l
                } else if s == 0xF0 || s == 0xF7 {
                    p += vlq()
                } else { p = end }
            }
        }
        p = end
    }
    song.tempos.sort { $0.tick < $1.tick }
    if song.tempos.first?.tick != 0 { song.tempos.insert((0, 500_000), at: 0) }
    song.notes.sort { $0.tick < $1.tick }
    return song
}

/// Seconds of a tick on the song's tempo map.
func seconds(_ tick: Int, _ s: MIDISong) -> Double {
    var t = 0.0, last = 0, us = s.tempos[0].usPerQuarter
    for tp in s.tempos.dropFirst() where tp.tick < tick {
        t += Double(tp.tick - last) / Double(s.division) * Double(us) / 1e6
        last = tp.tick; us = tp.usPerQuarter
    }
    return t + Double(tick - last) / Double(s.division) * Double(us) / 1e6
}

/// The channels with the bass line: GM bass programs, else the lowest-sounding melodic channel.
func bassChannels(_ s: MIDISong) -> Set<Int> {
    var out = Set(s.programs.filter { (32...39).contains($0.value) }.map(\.key))
    if out.isEmpty {
        var sum: [Int: (Int, Int)] = [:]
        for n in s.notes where n.on && n.channel != 9 { sum[n.channel, default: (0, 0)].0 += n.pitch; sum[n.channel, default: (0, 0)].1 += 1 }
        if let low = sum.min(by: { Double($0.value.0) / Double($0.value.1) < Double($1.value.0) / Double($1.value.1) }),
           Double(low.value.0) / Double(low.value.1) < 48 { out.insert(low.key) }
    }
    return out
}

// MARK: - Real guitar WAV (Bass Ahead corpus)

func loadWav(_ url: URL) throws -> [Float] {
    let file = try AVAudioFile(forReading: url)
    let fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1)!
    let frames = AVAudioFrameCount(Double(file.length) * sr / file.fileFormat.sampleRate)
    let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: max(frames, 1))!
    if abs(file.fileFormat.sampleRate - sr) < 1 {
        try file.read(into: buf)
    } else {
        // Offline resample via engine converter path: read native, mix to mono float at file rate, then linear.
        let native = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                      frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: native)
        let ch = Int(file.processingFormat.channelCount)
        let n = Int(native.frameLength)
        var mono = [Float](repeating: 0, count: n)
        if let ptrs = native.floatChannelData {
            for i in 0..<n {
                var s: Float = 0
                for c in 0..<ch { s += ptrs[c][i] }
                mono[i] = s / Float(max(ch, 1))
            }
        }
        let outN = Int(Double(n) * sr / file.fileFormat.sampleRate)
        var out = [Float](repeating: 0, count: outN)
        for i in 0..<outN {
            let x = Double(i) * file.fileFormat.sampleRate / sr
            let j = Int(x)
            let f = Float(x - Double(j))
            let a = j < n ? mono[j] : 0
            let b = j + 1 < n ? mono[j + 1] : a
            out[i] = a + (b - a) * f
        }
        let peak = out.reduce(0) { max($0, abs($1)) }
        if peak > 0 { for k in out.indices { out[k] *= 0.5 / peak } }
        return out
    }
    let n = Int(buf.frameLength)
    guard let p = buf.floatChannelData?[0] else { return [] }
    var out = [Float](repeating: 0, count: n)
    for i in 0..<n { out[i] = p[i] }
    let peak = out.reduce(0) { max($0, abs($1)) }
    if peak > 0 { for k in out.indices { out[k] *= 0.5 / peak } }
    return out
}

// MARK: - Render (GM guitar of macOS, offline)

func render(_ s: MIDISong) throws -> [Float] {
    let skip = bassChannels(s).union([9])
    let notes = s.notes.filter { !skip.contains($0.channel) }
    guard let last = notes.last else { return [] }
    let total = Int((seconds(last.tick, s) + 2) * sr)
    let engine = AVAudioEngine()
    let sampler = AVAudioUnitSampler()
    engine.attach(sampler)
    let fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
    engine.connect(sampler, to: engine.mainMixerNode, format: fmt)
    try engine.enableManualRenderingMode(.offline, format: fmt, maximumFrameCount: 512)
    let dls = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")
    try sampler.loadSoundBankInstrument(at: dls, program: program, bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: 0)
    try engine.start()
    let buf = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 512)!
    var out = [Float](); out.reserveCapacity(total)
    var i = 0
    let times = notes.map { Int(seconds($0.tick, s) * sr) }
    var frame = 0
    while frame < total {
        while i < notes.count && times[i] <= frame {
            let n = notes[i]
            if n.on { sampler.startNote(UInt8(n.pitch), withVelocity: UInt8(min(127, n.velocity)), onChannel: 0) }
            else { sampler.stopNote(UInt8(n.pitch), onChannel: 0) }
            i += 1
        }
        let st = try engine.renderOffline(512, to: buf)
        guard st == .success else { break }
        let l = buf.floatChannelData![0], r = buf.floatChannelData![1]
        for k in 0..<Int(buf.frameLength) { out.append(0.5 * (l[k] + r[k])) }
        frame += 512
    }
    engine.stop()
    // Normalize to a guitar input's level.
    let peak = out.reduce(0) { max($0, abs($1)) }
    if peak > 0 { for k in out.indices { out[k] *= 0.5 / peak } }
    return out
}

/// --strum: a rhythm guitar that plays only the chart's chords (no melody, no other parts), strummed on every
/// beat like a barre chord (root on the low strings, fifth, octave, third, …): what Chord Check is meant for.
func renderStrum(_ labels: [(start: Double, end: Double, root: Int, quality: ChordStep.Quality)], beat: Double) throws -> [Float] {
    guard let last = labels.last else { return [] }
    var events: [(t: Double, pitch: Int, vel: Int, on: Bool)] = []
    for l in labels {
        let low = 40 + (l.root - 4 + 12) % 12          // E2 … D#3
        let third = l.quality == .minor ? 15 : 16
        let voicing = l.quality == .power ? [0, 7, 12] : [0, 7, 12, third, 19, 24]
        var t = l.start, k = 0
        while t < l.end - 0.05 {
            let len = min(beat, l.end - t) * 0.92
            for (j, iv) in voicing.enumerated() {
                let at = t + Double(j) * 0.012
                events.append((at, low + iv, k % 2 == 0 ? 96 : 76, true))
                events.append((t + len, low + iv, 0, false))
            }
            t += beat; k += 1
        }
    }
    events.sort { $0.t != $1.t ? $0.t < $1.t : !$0.on && $1.on }
    let total = Int((last.end + 2) * sr)
    let engine = AVAudioEngine()
    let sampler = AVAudioUnitSampler()
    engine.attach(sampler)
    let fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
    engine.connect(sampler, to: engine.mainMixerNode, format: fmt)
    try engine.enableManualRenderingMode(.offline, format: fmt, maximumFrameCount: 512)
    let dls = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")
    try sampler.loadSoundBankInstrument(at: dls, program: program, bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: 0)
    try engine.start()
    let buf = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 512)!
    var out = [Float](); out.reserveCapacity(total)
    var i = 0, frame = 0
    while frame < total {
        while i < events.count && Int(max(0, events[i].t) * sr) <= frame {
            let e = events[i]
            if e.on { sampler.startNote(UInt8(e.pitch), withVelocity: UInt8(e.vel), onChannel: 0) }
            else { sampler.stopNote(UInt8(e.pitch), onChannel: 0) }
            i += 1
        }
        guard try engine.renderOffline(512, to: buf) == .success else { break }
        let l = buf.floatChannelData![0], r = buf.floatChannelData![1]
        for k in 0..<Int(buf.frameLength) { out.append(0.5 * (l[k] + r[k])) }
        frame += 512
    }
    engine.stop()
    let peak = out.reduce(0) { max($0, abs($1)) }
    if peak > 0 { for k in out.indices { out[k] *= 0.5 / peak } }
    return out
}

// MARK: - Songs

struct MapEntry: Decodable { var title: String; var artist: String; var midi_file: String? }
struct MapFile: Decodable { var songs: [MapEntry] }
let mapData = try Data(contentsOf: dataDir.appendingPathComponent("midi_map.json"))
let midiOf = Dictionary(try JSONDecoder().decode(MapFile.self, from: mapData).songs.compactMap { e in
    e.midi_file.map { ("\(e.artist)|\(e.title)".lowercased(), $0) }
}, uniquingKeysWith: { a, _ in a })

// --live: Basic Pitch on its own thread and the audio fed in real time, as in the plug-in.
let live = CommandLine.arguments.contains("--live")
let engine = DrumEngine(offlineModels: !live)
engine.prepare(sampleRate: sr, maxFrames: 512)
let library = SongLibrary(store: engine.store)
guard library.loadContentPack(at: URL(fileURLWithPath: "Extension/Resources/Content/SongPack.pbcp")) > 0 else {
    fputs("no song pack\n", stderr); exit(1)
}
let names = option("names").map { Set($0.split(separator: ",").map { $0.lowercased() }) }
var candidates: [(info: SongInfo, midi: MIDISong, formStart: Int)] = []
for info in library.songs.sorted(by: { $0.id < $1.id }) where info.genre.hasPrefix("drum songs › ") {
    if let names, !names.contains(info.name.lowercased()) { continue }
    let rec = engine.store.songs[info.id]
    guard rec.barTicks == 1920, rec.beatTicks == 480, engine.store.formCount(song: info.id) > 0 else { continue }
    let artist = String(info.genre.dropFirst("drum songs › ".count))
    guard let file = midiOf["\(artist)|\(info.name)".lowercased()],
          let data = try? Data(contentsOf: dataDir.appendingPathComponent(file)), let midi = parseMIDI(data) else { continue }
    // Where the song's form starts in the MIDI (its first groove bar), from the same split the pack was built with.
    guard let split = MIDISongSplitter.split(data, name: (file as NSString).lastPathComponent) else { continue }
    let formStart = split.summary.formStartTick * midi.division / 480
    // One tempo (within 3 %) that the drums play too.
    let bpms = midi.tempos.map { 60e6 / Double($0.usPerQuarter) }
    guard let lo = bpms.min(), let hi = bpms.max(), hi - lo <= max(1, lo * 0.03),
          abs(bpms[0] - Double(rec.tempo)) < 2 else { continue }
    candidates.append((info, midi, formStart))
}
// The same songs in every run: each title once (its first fitting version), by name.
var seenTitles = Set<String>()
candidates = candidates.filter { seenTitles.insert($0.info.name.lowercased()).inserted }
candidates.sort { $0.info.name.lowercased() < $1.info.name.lowercased() }
let step = names == nil ? max(1, candidates.count / songLimit) : 1
let picked = stride(from: 0, to: candidates.count, by: step).map { candidates[$0] }.prefix(songLimit)
fputs("\(candidates.count) songs fit (4/4, one tempo, form, MIDI); measuring \(picked.count)\n", stderr)
if CommandLine.arguments.contains("--list") { for p in picked { print(p.info.name) }; exit(0) }

// MARK: - Run

struct FollowResult {
    var right = 0.0, total = 0.0; var latencies: [Double] = []; var wrong = 0; var seconds = 0.0
    /// Wrong changes by where they came from: [heard, prediction unsure] [heard, prediction sure] [predicted].
    var wrongBy = [0, 0, 0]
    /// Song map: seconds the section kind shown (Verse, Chorus …) was the one played, seconds measured,
    /// changes of the kind shown and of the kind played.
    var kindRight = 0.0, kindTotal = 0.0, kindChanges = 0, trueKindChanges = 0
    /// Bass Ahead: seconds the prediction was sure, and seconds the chart's expected root ≠ label (mismatch).
    var sure = 0.0, chartMismatch = 0.0, scored = 0.0
    /// --gaps: seconds scored while the guitar is silent, and how many of them the bass was right.
    var gapRight = 0.0, gapTotal = 0.0
    var name = ""
    var heardLatencies: [Double] = []
}
let wantReport = CommandLine.arguments.contains("--report") || config == "full"
var sum = FollowResult()
var perSong: [FollowResult] = []
let wavPath = option("wav")
let strum = CommandLine.arguments.contains("--strum")
for (info, midi, formStart) in picked {
    // Labels and rendered audio are relative to the first groove bar (form start).
    let startSeconds = seconds(formStart, midi)
    var audio: [Float]
    if let wavPath {
        // Real guitar: the take should already start at the first groove (see docs/bass-ahead-real-guitar.md).
        audio = try loadWav(URL(fileURLWithPath: wavPath))
    } else if strum {
        audio = [0]   // rendered from the labels below
    } else {
        audio = try render(midi)
        audio = Array(audio[min(Int(max(startSeconds, 0) * sr), audio.count)...])
    }
    guard !audio.isEmpty else { continue }
    // Labels: the form's chords on the song's beats from there (written key; the audio is in it too).
    var labels: [(start: Double, end: Double, root: Int, quality: ChordStep.Quality)] = []
    let form = engine.store.form(song: info.id)
    let kindOf = { (name: String) in String(name.split(separator: " ").first ?? "") }
    var sectionEnds: [(end: Double, kind: String)] = []
    var sectionStarts: [(t: Double, part: Int)] = []   // --pedal, --gaps
    var beat = 0
    for sec in engine.store.form(song: info.id) {
        sectionStarts.append((seconds(formStart + beat * midi.division, midi) - startSeconds, sec.part))
        for st in sec.chords {
            let a = seconds(formStart + beat * midi.division, midi) - startSeconds
            let b = seconds(formStart + (beat + Int(st.beats)) * midi.division, midi) - startSeconds
            if st.root >= 0 { labels.append((a, b, Int(st.root), st.quality)) }
            beat += Int(st.beats)
        }
        sectionEnds.append((seconds(formStart + beat * midi.division, midi) - startSeconds, kindOf(sec.name)))
    }
    if strum && wavPath == nil {
        audio = try renderStrum(labels, beat: Double(midi.tempos[0].usPerQuarter) / 1e6)
        guard !audio.isEmpty else { continue }
    }
    // --start=S: the player comes in S seconds into the song (the drums start from the top).
    // On a bar line, as a player coming in with the drums would (4/4 at the MIDI's tempo).
    let barSeconds = 4 * Double(midi.tempos[0].usPerQuarter) / 1e6
    if let want = option("start").flatMap(Double.init), want > 0,
       case let st = (want / barSeconds).rounded(.down) * barSeconds, Int(st * sr) < audio.count {
        audio = Array(audio[Int(st * sr)...])
        labels = labels.compactMap { $0.end > st ? (max(0, $0.start - st), $0.end - st, $0.root, $0.quality) : nil }
        sectionEnds = sectionEnds.compactMap { $0.end > st ? ($0.end - st, $0.kind) : nil }
        sectionStarts = sectionStarts.map { ($0.t - st, $0.part) }
    }
    // --gaps=N: the player stops for N bars in every second section (from its third bar on): the bass should
    // play on (scored apart as "silence").
    var gaps: [(from: Double, to: Double)] = []
    if let n = option("gaps").flatMap(Int.init), n > 0 {
        for (k, s) in sectionStarts.enumerated() where k % 2 == 1 && s.t >= 0 {
            let from = s.t + 2 * barSeconds, to = from + Double(n) * barSeconds
            guard Int(from * sr) < audio.count else { continue }
            gaps.append((from, to))
            for j in Int(from * sr)..<min(Int(to * sr), audio.count) { audio[j] = 0 }
        }
    }
    // --pedal: the player presses Next Part like a player would: the section's part, its transition fill in the
    // bar before (a part held where the next section has the same part).
    var pedal: [(t: Double, part: Int)] = []
    if CommandLine.arguments.contains("--pedal") {
        var last = 0
        for s in sectionStarts where s.part >= 0 && s.part != last {
            pedal.append((max(0, s.t - barSeconds + 0.01), s.part))
            last = s.part
        }
    }
    let timbre: ChordTimbre = config == "old" ? .guitar : .basicPitch
    engine.send(.stop)
    engine.setParameter(.song, Float(info.id))
    engine.setParameter(.hostSync, 0)
    // The drums at the MIDI's exact tempo: the player plays along with them (no drift between the two).
    engine.setParameter(.tempo, Float(60e6 / Double(midi.tempos[0].usPerQuarter)))
    engine.setParameter(.humanize, 0)
    engine.setParameter(.bassOn, 1)
    engine.setParameter(.bassFollow, 1)
    engine.setParameter(.chordTimbre, Float(timbre.rawValue))
    // learn: a song without a chart or chord knowledge, Bass Follow learning the chords as they are played
    // (ChordMemory); --predict=0 as with Predict off, --nomemory without the learning.
    let learnPredict = option("predict").flatMap(Int.init) ?? 1
    engine.setParameter(.followPredict, config == "full" || (config == "learn" && learnPredict != 0) ? 1 : 0)
    engine.bassFollow.useCharts = config != "learn" && !CommandLine.arguments.contains("--nochart")
    engine.bassFollow.learns = !CommandLine.arguments.contains("--nomemory")
    if let g = option("grid").flatMap(Int.init) { engine.setParameter(.chordCommitGrid, Float(g)) }
    // --check=comb: Chord Check on (ChordVerifier), to compare with the detector alone.
    engine.setParameter(.followChordCheck, option("check") == "comb" ? 1 : 0)
    engine.bassFollow.predictionEnabled = config == "full" || config == "nopredict" || config == "learn"
    let n = 512
    let L = UnsafeMutablePointer<Float>.allocate(capacity: n), R = UnsafeMutablePointer<Float>.allocate(capacity: n)
    let silence = [Float](repeating: 0, count: n)
    func tick(_ input: UnsafePointer<Float>) {
        engine.feedGuitarInput(left: input, right: nil, frames: n)
        engine.beginRender()
        engine.render(frames: n, left: L, right: R, hostTempo: nil, hostPlaying: nil)
    }
    engine.beginRender(); engine.render(frames: n, left: L, right: R, hostTempo: nil, hostPlaying: nil)
    engine.send(.start)
    // The count-in intro: silence until the first groove bar.
    var guardBlocks = 0
    while engine.status.state != .main && guardBlocks < Int(20 * sr) / n {
        silence.withUnsafeBufferPointer { tick($0.baseAddress!) }
        guardBlocks += 1
    }
    if config != "prior" && config != "full" {
        let none = [Float](repeating: 0, count: 24)
        none.withUnsafeBufferPointer { engine.bassFollow.detector.setSongChords($0) }
    }
    // The song: its audio into the guitar input, the bass's chord read every block.
    var timeline: [(t: Double, root: Int, minor: Bool)?] = []
    var noteStarted: [Bool] = []    // a bass note started in this block
    var source: [Int] = []          // 0 heard (prediction unsure), 1 heard (prediction sure), 2 predicted
    var shownKind: [String] = []
    var sureFlags: [Bool] = []
    var expectedRoots: [Int] = []   // chart expected root (−1 none) at each block
    var i = 0
    let startedAt = Date()
    var nextPedal = 0
    while i + n <= audio.count {
        while nextPedal < pedal.count, Double(i) / sr >= pedal[nextPedal].t {
            engine.gotoPart(pedal[nextPedal].part)
            nextPedal += 1
        }
        let notesBefore = engine.sequencer.bassNotesStarted
        audio.withUnsafeBufferPointer { tick($0.baseAddress! + i) }
        noteStarted.append(engine.sequencer.bassNotesStarted != notesBefore)
        if live {
            let due = Double(i + n) / sr - Date().timeIntervalSince(startedAt)
            if due > 0 { usleep(useconds_t(due * 1e6)) }
            if (i / n) % Int(sr / Double(n) * 5) == 0 {
                fputs(String(format: "  %5.1f s  bass %@  heard-chord %@  model runs %d  sure %@  section %@\n",
                             Double(i) / sr, engine.bassFollow.chordName,
                             engine.bassFollow.follower.appliedChord?.name ?? "-",
                             engine.bassFollow.detector.basicPitchRuns,
                             engine.bassFollow.predictor.confident ? "yes" : "no",
                             engine.bassFollow.currentSection.map { "\($0.index) bar \($0.bar)" } ?? "-"), stderr)
            }
        }
        let a = engine.bassFollow.follower.appliedChord
        timeline.append(a.map { (Double(i + n) / sr, $0.root, $0.minor) })
        let sure = engine.bassFollow.isPredictionSure
        source.append(engine.bassFollow.follower.appliedByPrediction ? 2 : sure ? 1 : 0)
        sureFlags.append(sure)
        let exp = engine.bassFollow.expectedChordNow
        expectedRoots.append(exp >= 0 ? exp % 12 : -1)
        shownKind.append(engine.bassFollow.currentSection.map { form.indices.contains($0.index) ? kindOf(form[$0.index].name) : "" } ?? "")
        i += n
    }
    engine.send(.stop)
    L.deallocate(); R.deallocate()
    // Score against the labels.
    var r = FollowResult()
    r.name = info.name
    let dt = Double(n) / sr
    for lab in labels {
        var first: Double?
        var prev: (root: Int, minor: Bool)?
        var k = Int(lab.start / dt)
        while k < timeline.count, Double(k) * dt < lab.end {
            let c = timeline[k]
            let right = c.map { $0.root == lab.root && (lab.quality == .power || $0.minor == (lab.quality == .minor)) } ?? false
            r.total += dt
            r.scored += dt
            if right { r.right += dt; if first == nil { first = Double(k) * dt - lab.start } }
            let t = Double(k) * dt
            if gaps.contains(where: { t >= $0.from && t < $0.to }) { r.gapTotal += dt; if right { r.gapRight += dt } }
            if sureFlags.indices.contains(k), sureFlags[k] { r.sure += dt }
            // Chart mismatch: the form's expected root here is not the label (Bass Ahead chart queue).
            if expectedRoots.indices.contains(k), expectedRoots[k] >= 0, expectedRoots[k] != lab.root {
                r.chartMismatch += dt
            }
            // A change away from the right chord is wrong, unless it is the next chord's change within
            // 150 ms of the label's end (on the change, as heard).
            if let p = prev, let c, (p.root != c.root || p.minor != c.minor), first != nil, !right,
               lab.end - Double(k) * dt > 0.15 { r.wrong += 1; r.wrongBy[source[k]] += 1 }
            prev = c.map { ($0.root, $0.minor) }
            k += 1
        }
        r.latencies.append(first ?? (lab.end - lab.start))
        // Heard: from the first block the right chord is taken over, until a bass note starts while it is.
        var heard: Double?
        if let f = first {
            var k2 = Int((lab.start + f) / dt)
            while k2 < timeline.count, Double(k2) * dt < lab.end {
                let c = timeline[k2]
                let right = c.map { $0.root == lab.root && (lab.quality == .power || $0.minor == (lab.quality == .minor)) } ?? false
                if right && noteStarted.indices.contains(k2) && noteStarted[k2] { heard = Double(k2) * dt - lab.start; break }
                k2 += 1
            }
        }
        r.heardLatencies.append(heard ?? (lab.end - lab.start))
        latFile?.write(Data(String(format: "%.4f %.4f %.4f\n", first ?? (lab.end - lab.start), heard ?? (lab.end - lab.start),
                                   lab.end - lab.start).utf8))
    }
    r.seconds = Double(audio.count) / sr
    // The song map's section kind against the one played (from 10 s on: it has to hear some first).
    var lastShown = "", lastTrue = ""
    for k in shownKind.indices {
        let t = Double(k) * dt
        guard t >= 10, let truth = sectionEnds.first(where: { t < $0.end })?.kind else { continue }
        r.kindTotal += dt
        if shownKind[k] == truth { r.kindRight += dt }
        if !lastShown.isEmpty && shownKind[k] != lastShown { r.kindChanges += 1 }
        if !lastTrue.isEmpty && truth != lastTrue { r.trueKindChanges += 1 }
        lastShown = shownKind[k]; lastTrue = truth
    }
    let surePct = 100 * r.sure / max(r.scored, 1e-9)
    let mismatchPct = 100 * r.chartMismatch / max(r.scored, 1e-9)
    print(String(format: "%-34@ %5.1f%% right  latency %.2f s  heard %.2f s  wrong %4.1f/min  sure %5.1f%%  chart≠ %5.1f%%  section %5.1f%% right, %d changes (%d played)  (%.0f s)", String(info.name.prefix(34)),
                 100 * r.right / max(r.total, 1e-9), r.latencies.reduce(0, +) / Double(max(r.latencies.count, 1)),
                 r.heardLatencies.reduce(0, +) / Double(max(r.heardLatencies.count, 1)),
                 Double(r.wrong) / (r.seconds / 60), surePct, mismatchPct,
                 100 * r.kindRight / max(r.kindTotal, 1e-9), r.kindChanges, r.trueKindChanges, r.seconds))
    if r.gapTotal > 0 {
        print(String(format: "%-34@ silence: bass right %5.1f%% of %.0f s", "", 100 * r.gapRight / r.gapTotal, r.gapTotal))
    }
    perSong.append(r)
    sum.gapRight += r.gapRight; sum.gapTotal += r.gapTotal
    sum.kindRight += r.kindRight; sum.kindTotal += r.kindTotal; sum.kindChanges += r.kindChanges; sum.trueKindChanges += r.trueKindChanges
    sum.right += r.right; sum.total += r.total; sum.latencies += r.latencies; sum.heardLatencies += r.heardLatencies; sum.wrong += r.wrong; sum.seconds += r.seconds
    sum.sure += r.sure; sum.chartMismatch += r.chartMismatch; sum.scored += r.scored
    for j in 0..<3 { sum.wrongBy[j] += r.wrongBy[j] }
}
print(String(format: "== %@: %d songs, %.1f min: bass on the right chord %.1f%%, latency %.2f s, heard %.2f s, wrong changes %.1f/min, sure %.1f%%, chart≠ %.1f%%",
             config, picked.count, sum.seconds / 60, 100 * sum.right / max(sum.total, 1e-9),
             sum.latencies.reduce(0, +) / Double(max(sum.latencies.count, 1)),
             sum.heardLatencies.reduce(0, +) / Double(max(sum.heardLatencies.count, 1)), Double(sum.wrong) / (sum.seconds / 60),
             100 * sum.sure / max(sum.scored, 1e-9), 100 * sum.chartMismatch / max(sum.scored, 1e-9)))
func median(_ v: [Double]) -> Double { let s = v.sorted(); return s.isEmpty ? 0 : s[s.count / 2] }
print(String(format: "   median latency %.2f s, heard %.2f s (%d chord changes)", median(sum.latencies), median(sum.heardLatencies),
             sum.latencies.count))
let perMin = { (x: Int) in Double(x) / (sum.seconds / 60) }
if sum.gapTotal > 0 {
    print(String(format: "   while the guitar is silent (--gaps): bass right %.1f%% of %.0f s", 100 * sum.gapRight / sum.gapTotal, sum.gapTotal))
}
print(String(format: "   song map: section kind right %.1f%% of the time, %.1f changes/min shown (%.1f played)",
             100 * sum.kindRight / max(sum.kindTotal, 1e-9), perMin(sum.kindChanges), perMin(sum.trueKindChanges)))
print(String(format: "   wrong changes by source: heard while the prediction was unsure %.1f/min, heard while it was sure %.1f/min, predicted %.1f/min",
             perMin(sum.wrongBy[0]), perMin(sum.wrongBy[1]), perMin(sum.wrongBy[2])))
if wantReport {
    print("== Bass Ahead chart queue (worst first: low sure-%, high chart≠)")
    let ranked = perSong.sorted {
        let a = $0.sure / max($0.scored, 1e-9) - $0.chartMismatch / max($0.scored, 1e-9)
        let b = $1.sure / max($1.scored, 1e-9) - $1.chartMismatch / max($1.scored, 1e-9)
        return a < b
    }
    for r in ranked {
        print(String(format: "  %-34@ sure %5.1f%%  chart≠ %5.1f%%  bass %5.1f%%  wrong %4.1f/min",
                     String(r.name.prefix(34)),
                     100 * r.sure / max(r.scored, 1e-9),
                     100 * r.chartMismatch / max(r.scored, 1e-9),
                     100 * r.right / max(r.total, 1e-9),
                     Double(r.wrong) / (r.seconds / 60)))
    }
}
