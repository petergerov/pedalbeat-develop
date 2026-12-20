import Foundation
import AudioToolbox

// Three clocks on each chord change, from the same Basic Pitch run the detector hears:
//   t_notes   the new chord's notes are there
//   t_stable  they stay there for two model runs
//   t_chord   the detector locks the right chord
// Also the model's onset head, which the plugin computes and does not read.
//
//   swiftc -O -import-objc-header Core/PedalBeat-Bridging-Header.h -I Core -I ThirdParty/onnxruntime/include \
//     Core/*.swift Core/*/*.swift Tools/NoteClock/main.swift build/songpack-tool/SolititoORT.o \
//     -L ThirdParty/onnxruntime/lib -lonnxruntime -lc++ -Xlinker -rpath -Xlinker $PWD/ThirdParty/onnxruntime/lib \
//     -o build/noteclock
//
//   ./build/noteclock tmp/BeatBudyTest.wav [labels.txt] [--live] [--latfile=path] [--trace]
//   ./build/noteclock --batch=<list.txt> [--limit=N] [--live] [--latfile=path]
//
// labels.txt: "start end chord" per line, as ChordEval. Without it, BeatBudyTest's labels.
// A GuitarSet wav finds its note labels in ../annotation/<name>.jams when that file exists.
// --live feeds audio in real time on the worker thread; otherwise the model runs inline.
// Predict, song chords and learning stay off: this measures the detector alone.

let sr = 44100.0
let block = 512
let noteGate: Float = 0.30
let peakGate: Float = 0.25
let rivalMargin: Float = 0.10
struct Segment { var start: Double; var end: Double; var chord: LiveChord }
struct NoteEvent { var time: Double; var duration: Double; var midi: Int }

struct Frame {
    var t: Double
    var notes: [Float]
    var onsets: [Float]
    var locked: LiveChord?
}

struct ChangeRow {
    var file: String
    var index: Int
    var chord: String
    var prev: String
    var labelStart: Double
    var t0: Double
    var t0FromOnset: Bool
    var strum: Bool
    var tNotes: Double?
    var tThird: Double?
    var tStable: Double?
    var tChord: Double?
    var tPlayed: Double?
    var tPlayedAll: Double?
    var tOnset: Double?
    var attackCount: Int
    var thirdPlayed: Bool
    var tHeard: Double?
    var tOracle: Double?
    var heardWrong: Bool
    var oracleWrong: Bool
    var thirdSoundingAt200: Bool
    var tCareful: Double?
    var carefulEarly: Bool
    var carefulWrong: Bool
    var tOpen: Double?
    var openEarly: Bool
    var openWrong: Bool
    var tWide: Double?
    var wideEarly: Bool
    var wideWrong: Bool
    var recall100: Double
    var recall200: Double
    var midiRecall100: Double?
    var midiRecall200: Double?
    var chromaComplete100: Bool
    var chromaComplete200: Bool
    var fifthMissing: Bool
    var wrongBefore: Bool
    var notesHeard: Bool
}

func option(_ name: String) -> String? {
    CommandLine.arguments.first { $0.hasPrefix("--\(name)=") }.map { String($0.dropFirst(name.count + 3)) }
}

func readLabels(_ path: String) -> [Segment] {
    let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
    return text.split(separator: "\n").compactMap { line in
        let f = line.split(separator: " ")
        guard f.count == 3, let a = Double(f[0]), let b = Double(f[1]), let c = LiveChord(name: String(f[2])) else { return nil }
        return Segment(start: a, end: b, chord: c)
    }
}

func loadWAV(_ path: String) -> [Float] {
    var file: ExtAudioFileRef?
    guard ExtAudioFileOpenURL(URL(fileURLWithPath: path) as CFURL, &file) == noErr, let file else {
        fputs("cannot open \(path)\n", stderr); return []
    }
    defer { ExtAudioFileDispose(file) }
    var asbd = AudioStreamBasicDescription(
        mSampleRate: 44100, mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
        mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
    ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout.size(ofValue: asbd)), &asbd)
    var out: [Float] = []
    let n = 4096
    let buf = UnsafeMutablePointer<Float>.allocate(capacity: n)
    defer { buf.deallocate() }
    while true {
        var frames = UInt32(n)
        var abl = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(n * 4), mData: buf))
        guard ExtAudioFileRead(file, &frames, &abl) == noErr, frames > 0 else { break }
        out.append(contentsOf: UnsafeBufferPointer(start: buf, count: Int(frames)))
    }
    return out
}

func beatBudyLabels() -> [Segment] {
    [(0.2, 7.2, "Am"), (7.9, 12.1, "G"), (12.2, 16.9, "F"), (17.0, 19.5, "E"), (19.7, 24.0, "Am"),
     (24.9, 26.4, "Am"), (29.4, 31.2, "G"), (31.5, 36.0, "F"), (36.3, 41.4, "E")].compactMap {
        guard let c = LiveChord(name: $0.2) else { return nil }
        return Segment(start: $0.0, end: $0.1, chord: c)
    }
}

func guitarSetNotes(forWAV path: String) -> [NoteEvent] {
    let url = URL(fileURLWithPath: path)
    let stem = url.deletingPathExtension().lastPathComponent
        .replacingOccurrences(of: "_mic", with: "")
        .replacingOccurrences(of: "_mix", with: "")
    let beside = url.deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("annotation").appendingPathComponent(stem + ".jams")
    let shared = URL(fileURLWithPath: "../pedalbeat-data/datasets/guitarset/annotation/\(stem).jams")
    let jams = FileManager.default.fileExists(atPath: beside.path) ? beside : shared
    guard let data = try? Data(contentsOf: jams),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let anns = root["annotations"] as? [[String: Any]] else { return [] }
    var notes: [NoteEvent] = []
    for ann in anns where (ann["namespace"] as? String) == "note_midi" {
        guard let rows = ann["data"] as? [[String: Any]] else { continue }
        for row in rows {
            guard let t = row["time"] as? Double, let d = row["duration"] as? Double else { continue }
            let value: Double
            if let v = row["value"] as? Double { value = v }
            else if let v = row["value"] as? Int { value = Double(v) }
            else { continue }
            notes.append(NoteEvent(time: t, duration: d, midi: Int(value.rounded())))
        }
    }
    return notes
}

/// Short-time RMS, 10 ms hops.
func rmsHops(_ audio: [Float]) -> [Float] {
    let hop = 441
    var out: [Float] = []
    var i = 0
    while i < audio.count {
        let n = min(hop, audio.count - i)
        var s: Float = 0
        for k in 0..<n { s += audio[i + k] * audio[i + k] }
        out.append(sqrtf(s / Float(n)))
        i += hop
    }
    return out
}

/// Strongest RMS rise in `[from, to]`. Nil when nothing rises like a strum.
func energyOnset(from: Double, to: Double, notBefore: Double, rms: [Float], audioCount: Int) -> Double? {
    let hop = 441.0 / sr
    let loT = max(notBefore, from)
    let lo = max(1, Int((loT / hop).rounded(.down)))
    let hi = min(rms.count - 1, Int((to / hop).rounded(.up)))
    guard hi > lo else { return nil }
    var best = lo
    var bestRise: Float = 0
    for h in lo...hi {
        let rise = rms[h] - rms[max(0, h - 3)]
        if rise > bestRise { bestRise = rise; best = h }
    }
    let floor = max(0.012, rms[max(0, best - 8)] * 1.8)
    guard bestRise >= 0.012 && rms[best] >= floor else { return nil }
    var h = best
    while h > lo && rms[h - 1] > rms[best] * 0.45 && rms[h] - rms[h - 1] > 0 { h -= 1 }
    return min(Double(audioCount) / sr, Double(h) * hop)
}

/// Start of a chord change. GuitarSet note onsets win when they sit near the label.
/// Otherwise the strum next to the label; a wider look back only when that neighbourhood is quiet
/// (BeatBudyTest labels trail the strum, GuitarSet restrums the same chord every beat).
func changeStart(label: Double, notBefore: Double, rms: [Float], audioCount: Int, notes: [NoteEvent]) -> (t: Double, fromOnset: Bool, strum: Bool) {
    // The chord's own attack: note onsets next to the label, not an earlier note still inside a wide window.
    let near = notes.map(\.time).filter { $0 >= max(notBefore, label - 0.12) && $0 <= label + 0.18 }
    if let first = near.min() { return (first, true, true) }
    if let t = energyOnset(from: label - 0.22, to: label + 0.28, notBefore: notBefore, rms: rms, audioCount: audioCount) {
        return (t, true, true)
    }
    if let t = energyOnset(from: label - 0.90, to: label + 0.28, notBefore: notBefore, rms: rms, audioCount: audioCount) {
        return (t, true, true)
    }
    return (label, false, false)
}

/// A new attack on the model's onset head: a peak that rises out of the sustain, not the sustain level itself.
func onsetAttack(_ frames: [Frame], from t0: Double, until: Double) -> Double? {
    var prev: Float = 0
    var seen = false
    for f in frames where f.t >= t0 - 0.12 && f.t < until {
        let peak = f.onsets.max() ?? 0
        if seen && peak >= 0.40 && peak - prev >= 0.15 { return f.t }
        prev = peak
        seen = true
    }
    return nil
}

/// Unsmoothed chord from the notes heard now. No song prior, no confirmation.
func chordFromPeaks(_ peaks: [Float]) -> LiveChord? {
    guard peaks.max() ?? 0 >= noteGate else { return nil }
    var best = 0
    var bestScore: Float = -.infinity
    var second: Float = -.infinity
    for c in 0..<24 {
        let r = c % 12, minor = c >= 12
        let third = (r + (minor ? 3 : 4)) % 12
        let rival = (r + (minor ? 4 : 3)) % 12
        let fifth = (r + 7) % 12
        var outside: Float = 0
        for i in 0..<12 where i != r && i != third && i != fifth { outside += peaks[i] }
        let colour = peaks[(r + 10) % 12] + peaks[(r + 11) % 12] + peaks[(r + 9) % 12]
        let score = peaks[r] + 0.9 * peaks[third] + 0.7 * peaks[fifth]
            - 0.8 * peaks[rival] - 0.35 * (outside - colour) - 0.15 * colour
        if score > bestScore { second = bestScore; bestScore = score; best = c }
        else if score > second { second = score }
    }
    guard peaks[best % 12] >= noteGate, bestScore >= second + 0.08 else { return nil }
    return LiveChord(root: best % 12, minor: best >= 12)
}

func heardPeaks(_ notes: [Float]) -> [Float] {
    (0..<12).map { pitchClassPeak(notes, $0) }
}

/// A clear name: root and its own third heard, rival third quieter, wide margin to the runner-up.
func clearChord(_ notes: [Float]) -> LiveChord? {
    let peaks = heardPeaks(notes)
    guard let named = chordFromPeaks(peaks) else { return nil }
    let third = (named.root + (named.minor ? 3 : 4)) % 12
    let rival = (named.root + (named.minor ? 4 : 3)) % 12
    guard peaks[named.root] >= noteGate, peaks[third] >= noteGate, peaks[rival] <= peaks[third] - rivalMargin else { return nil }
    // Re-score the margin with the stricter gate used for the early lock.
    var best: Float = -.infinity
    var second: Float = -.infinity
    for c in 0..<24 {
        let r = c % 12, minor = c >= 12
        let th = (r + (minor ? 3 : 4)) % 12
        let rv = (r + (minor ? 4 : 3)) % 12
        let fifth = (r + 7) % 12
        var outside: Float = 0
        for i in 0..<12 where i != r && i != th && i != fifth { outside += peaks[i] }
        let colour = peaks[(r + 10) % 12] + peaks[(r + 11) % 12] + peaks[(r + 9) % 12]
        let score = peaks[r] + 0.9 * peaks[th] + 0.7 * peaks[fifth]
            - 0.8 * peaks[rv] - 0.35 * (outside - colour) - 0.15 * colour
        if score > best { second = best; best = score }
        else if score > second { second = score }
    }
    guard best >= second + 0.20 else { return nil }
    return named
}

/// Frame name with its lead over the runner-up. Same score as `chordFromPeaks`, no third gate.
func namedMargin(_ peaks: [Float]) -> (chord: LiveChord, margin: Float)? {
    guard peaks.max() ?? 0 >= noteGate else { return nil }
    var best = 0
    var bestScore: Float = -.infinity
    var second: Float = -.infinity
    for c in 0..<24 {
        let r = c % 12, minor = c >= 12
        let third = (r + (minor ? 3 : 4)) % 12
        let rival = (r + (minor ? 4 : 3)) % 12
        let fifth = (r + 7) % 12
        var outside: Float = 0
        for i in 0..<12 where i != r && i != third && i != fifth { outside += peaks[i] }
        let colour = peaks[(r + 10) % 12] + peaks[(r + 11) % 12] + peaks[(r + 9) % 12]
        let score = peaks[r] + 0.9 * peaks[third] + 0.7 * peaks[fifth]
            - 0.8 * peaks[rival] - 0.35 * (outside - colour) - 0.15 * colour
        if score > bestScore { second = bestScore; bestScore = score; best = c }
        else if score > second { second = score }
    }
    guard peaks[best % 12] >= noteGate else { return nil }
    return (LiveChord(root: best % 12, minor: best >= 12), bestScore - second)
}

/// Early name without looking at the label: the frame name held, or a fresh attack.
func considerEarly(_ named: LiveChord?, held: inout LiveChord?, run: inout Int, attack: Bool,
                   target: LiveChord, previous: LiveChord?, at time: Double,
                   namedAt: inout Double?, wrong: inout Bool) {
    guard namedAt == nil else { return }
    if sameChord(named, held) { run += 1 }
    else { held = named; run = named == nil ? 0 : 1 }
    guard let named, run >= 2 || attack else { return }
    if sameChord(named, target) { namedAt = time }
    else if !sameChord(named, previous) { wrong = true }
}

func onsetRising(_ frames: [Frame], at index: Int) -> Bool {
    guard index > 0 else { return false }
    let peak = frames[index].onsets.max() ?? 0
    let prev = frames[index - 1].onsets.max() ?? 0
    return peak >= 0.40 && peak - prev >= 0.15
}

/// Pitch classes still sounding in the GuitarSet note labels at time `t`.
func oraclePeaks(_ events: [NoteEvent], at t: Double) -> [Float] {
    var peaks = [Float](repeating: 0, count: 12)
    for e in events where e.time <= t && e.time + e.duration >= t {
        peaks[e.midi % 12] = 1
    }
    return peaks
}

func sameChord(_ a: LiveChord?, _ b: LiveChord?) -> Bool {
    guard let a, let b else { return false }
    return a.root == b.root && a.minor == b.minor
}

func pitchClassPeak(_ notes: [Float], _ pc: Int) -> Float {
    var peak: Float = 0
    for p in 0..<notes.count {
        let midi = p + BasicPitchEngine.lowestMIDI
        if midi % 12 == pc { peak = max(peak, notes[p]) }
    }
    return peak
}

func framePeak(_ notes: [Float]) -> Float { notes.max() ?? 0 }

/// Root and the right third heard, rival third clearly lower, at most one foreign pitch class.
func chromaComplete(_ notes: [Float], chord: LiveChord) -> (ok: Bool, fifth: Bool) {
    guard framePeak(notes) > peakGate else { return (false, false) }
    let third = (chord.root + (chord.minor ? 3 : 4)) % 12
    let rival = (chord.root + (chord.minor ? 4 : 3)) % 12
    let fifth = (chord.root + 7) % 12
    let rootA = pitchClassPeak(notes, chord.root)
    let thirdA = pitchClassPeak(notes, third)
    let rivalA = pitchClassPeak(notes, rival)
    guard rootA >= noteGate, thirdA >= noteGate, rivalA <= thirdA - rivalMargin else { return (false, pitchClassPeak(notes, fifth) >= noteGate) }
    let colour: Set<Int> = [chord.root, third, fifth, (chord.root + 9) % 12, (chord.root + 10) % 12, (chord.root + 11) % 12]
    var foreign = 0
    for pc in 0..<12 where !colour.contains(pc) && pitchClassPeak(notes, pc) >= noteGate { foreign += 1 }
    return (foreign <= 1, pitchClassPeak(notes, fifth) >= noteGate)
}

func chordToneRecall(_ notes: [Float], chord: LiveChord) -> Double {
    let tones = [chord.root, (chord.root + (chord.minor ? 3 : 4)) % 12, (chord.root + 7) % 12]
    let hit = tones.filter { pitchClassPeak(notes, $0) >= noteGate }.count
    return Double(hit) / 3
}

/// Notes struck for this change, not tones still ringing from the chord before.
func attackNotes(_ events: [NoteEvent], t0: Double) -> [NoteEvent] {
    events.filter { $0.time >= t0 - 0.05 && $0.time <= t0 + 0.18 }
}

func playedRecall(_ notes: [Float], attack: [NoteEvent]) -> Double? {
    guard !attack.isEmpty else { return nil }
    var hit = 0
    for e in attack {
        let idx = e.midi - BasicPitchEngine.lowestMIDI
        if idx >= 0 && idx < notes.count && notes[idx] >= noteGate { hit += 1 }
    }
    return Double(hit) / Double(attack.count)
}

func midiRecall(_ notes: [Float], events: [NoteEvent], t0: Double, at t: Double) -> Double? {
    let sounding = attackNotes(events, t0: t0).filter { $0.time + $0.duration >= t }
    return playedRecall(notes, attack: sounding)
}

func frame(at t: Double, in frames: [Frame]) -> Frame? {
    var best: Frame?
    for f in frames where f.t <= t + 1e-6 { best = f }
    return best
}

func median(_ xs: [Double]) -> Double {
    guard !xs.isEmpty else { return .nan }
    let s = xs.sorted()
    let m = s.count / 2
    return s.count % 2 == 0 ? 0.5 * (s[m - 1] + s[m]) : s[m]
}

func percentile(_ xs: [Double], _ p: Double) -> Double {
    guard !xs.isEmpty else { return .nan }
    let s = xs.sorted()
    let i = min(s.count - 1, max(0, Int((Double(s.count - 1) * p).rounded())))
    return s[i]
}

func fmt(_ x: Double?) -> String {
    guard let x, x.isFinite else { return "" }
    return String(format: "%.3f", x)
}

/// GuitarSet's beats (`beat_position`): time, place in the bar (0 = the downbeat), beats in the bar. --beats.
func guitarSetBeats(forWAV path: String) -> [(time: Double, inBar: Int, bar: Int)] {
    let url = URL(fileURLWithPath: path)
    let stem = url.deletingPathExtension().lastPathComponent
        .replacingOccurrences(of: "_mic", with: "")
        .replacingOccurrences(of: "_mix", with: "")
    let jams = URL(fileURLWithPath: "../pedalbeat-data/datasets/guitarset/annotation/\(stem).jams")
    guard let data = try? Data(contentsOf: jams),
          let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let anns = root["annotations"] as? [[String: Any]] else { return [] }
    var beats: [(time: Double, inBar: Int, bar: Int)] = []
    for ann in anns where (ann["namespace"] as? String) == "beat_position" {
        guard let rows = ann["data"] as? [[String: Any]] else { continue }
        for row in rows {
            guard let t = row["time"] as? Double, let v = row["value"] as? [String: Any],
                  let p = v["position"] as? Int, let n = v["num_beats"] as? Int else { continue }
            beats.append((t, p - 1, n))
        }
    }
    return beats.sorted { $0.time < $1.time }
}

/// The detector's place in the bar at `time` (the audio's end), from annotated beats, as Bass Follow's beat clock.
func beatPlace(at time: Double, beats: [(time: Double, inBar: Int, bar: Int)], from k: inout Int) -> Int {
    while k + 1 < beats.count && beats[k + 1].time <= time { k += 1 }
    guard k < beats.count, beats[k].time <= time else { return 0 }
    let len = k + 1 < beats.count ? beats[k + 1].time - beats[k].time : (k > 0 ? beats[k].time - beats[k - 1].time : 0)
    guard len > 0, time - beats[k].time < 2 * len else { return 0 }
    return ChordDetector.beatPlace(beatInBar: beats[k].inBar, barBeats: beats[k].bar,
                                   sinceBeat: time - beats[k].time - BassFollow.heardLagSeconds, beatSeconds: len)
}

func prime(_ det: ChordDetector, live: Bool) {
    det.setSampleRate(sr)
    det.chordTimbre = .basicPitch
    let silence = [Float](repeating: 0, count: block)
    let deadline = Date().addingTimeInterval(12)
    while !det.isBasicPitchActive && Date() < deadline {
        silence.withUnsafeBufferPointer { _ = det.process(left: $0.baseAddress!, right: nil, frames: block) }
        if live { usleep(5_000) }
    }
    det.reset()
    det.chordTimbre = .basicPitch
}

func runClip(path: String, segments: [Segment], live: Bool, trace: Bool) -> [ChangeRow] {
    let audio = loadWAV(path)
    guard !audio.isEmpty, segments.count >= 1 else { return [] }
    let notesTruth = guitarSetNotes(forWAV: path)
    let rms = rmsHops(audio)
    let det = ChordDetector(offline: !live)
    prime(det, live: live)
    let beats = useBeats ? guitarSetBeats(forWAV: path) : []
    var beatIndex = 0

    let noteBuf = UnsafeMutablePointer<Float>.allocate(capacity: BasicPitchEngine.pitches)
    let onsetBuf = UnsafeMutablePointer<Float>.allocate(capacity: BasicPitchEngine.pitches)
    noteBuf.initialize(repeating: 0, count: BasicPitchEngine.pitches)
    onsetBuf.initialize(repeating: 0, count: BasicPitchEngine.pitches)
    defer { noteBuf.deallocate(); onsetBuf.deallocate() }

    var frames: [Frame] = []
    var lastSeq = 0
    var i = 0
    let tPlay = Date()
    while i + block <= audio.count {
        if !beats.isEmpty { det.beatPlace = beatPlace(at: Double(i + block) / sr, beats: beats, from: &beatIndex) }
        audio.withUnsafeBufferPointer { _ = det.process(left: $0.baseAddress! + i, right: nil, frames: block) }
        i += block
        let seq = det.copyBasicPitchActivations(notes: noteBuf, onsets: onsetBuf)
        if seq != 0 && seq != lastSeq {
            lastSeq = seq
            let notes = Array(UnsafeBufferPointer(start: noteBuf, count: BasicPitchEngine.pitches))
            let onsets = Array(UnsafeBufferPointer(start: onsetBuf, count: BasicPitchEngine.pitches))
            frames.append(Frame(t: Double(i) / sr, notes: notes, onsets: onsets, locked: det.lockedChord))
            if trace {
                let heard = frames.last?.locked?.name ?? "—"
                print(String(format: "  %6.2f  lock %-4@  peak %.2f  onset %.2f", Double(i) / sr, heard, framePeak(notes), onsets.max() ?? 0))
            }
        }
        if live {
            let wait = tPlay.addingTimeInterval(Double(i) / sr).timeIntervalSinceNow
            if wait > 0 { usleep(UInt32(wait * 1_000_000)) }
        }
    }

    var rows: [ChangeRow] = []
    var prevName = "—"
    var prevChord: LiveChord?
    var prevStart = 0.0
    for (index, seg) in segments.enumerated() {
        let same = prevChord.map { $0.root == seg.chord.root && $0.minor == seg.chord.minor } ?? false
        defer { prevChord = seg.chord; prevName = seg.chord.name; prevStart = seg.start }
        if same { continue }

        let start = changeStart(label: seg.start, notBefore: index == 0 ? 0 : prevStart + 0.25,
                                rms: rms, audioCount: audio.count, notes: notesTruth)
        let t0 = start.t
        let until = seg.end

        var tNotes: Double?
        var tThird: Double?
        var tStable: Double?
        var pendingStable: Double?
        var tOnset: Double?
        var tChord: Double?
        var tPlayed: Double?
        var tPlayedAll: Double?
        var wrongBefore = false
        var tHeard: Double?
        var tOracle: Double?
        var heardWrong = false
        var oracleWrong = false
        var tCareful: Double?
        var carefulWrong = false
        var clearPrev: LiveChord?
        var clearRun = 0
        var tOpen: Double?
        var openWrong = false
        var openPrev: LiveChord?
        var openRun = 0
        var tWide: Double?
        var wideWrong = false
        var widePrev: LiveChord?
        var wideRun = 0
        let attack = attackNotes(notesTruth, t0: t0)
        let thirdPC = (seg.chord.root + (seg.chord.minor ? 3 : 4)) % 12
        let thirdPlayed = attack.contains { $0.midi % 12 == thirdPC }
        var fifthMissing = false
        var notesHeard = false

        for (frameIndex, f) in frames.enumerated() where f.t >= t0 && f.t < until {
            if let recall = playedRecall(f.notes, attack: attack) {
                if tPlayed == nil && recall >= 0.75 { tPlayed = f.t }
                if tPlayedAll == nil && recall >= 0.999 { tPlayedAll = f.t }
            }
            if tThird == nil && framePeak(f.notes) > peakGate && pitchClassPeak(f.notes, thirdPC) >= noteGate {
                tThird = f.t
            }
            let complete = chromaComplete(f.notes, chord: seg.chord)
            if complete.ok {
                notesHeard = true
                if tNotes == nil {
                    tNotes = f.t
                    fifthMissing = !complete.fifth
                }
                if pendingStable == nil { pendingStable = f.t }
                else if tStable == nil { tStable = f.t }
            } else {
                pendingStable = nil
            }
            if let locked = f.locked {
                let right = locked.root == seg.chord.root && locked.minor == seg.chord.minor
                if right {
                    if tChord == nil { tChord = f.t }
                } else if tChord == nil {
                    let held = prevChord.map { locked.root == $0.root && locked.minor == $0.minor } ?? false
                    if !held { wrongBefore = true }
                }
            }
            // First name from the notes of this frame, including tones that are still ringing.
            if tHeard == nil || !heardWrong {
                let named = chordFromPeaks(heardPeaks(f.notes))
                if sameChord(named, seg.chord) {
                    if tHeard == nil { tHeard = f.t }
                } else if tHeard == nil, let named, !sameChord(named, prevChord) {
                    heardWrong = true
                }
            }
            if !notesTruth.isEmpty && (tOracle == nil || !oracleWrong) {
                let named = chordFromPeaks(oraclePeaks(notesTruth, at: f.t))
                if sameChord(named, seg.chord) {
                    if tOracle == nil { tOracle = f.t }
                } else if tOracle == nil, let named, !sameChord(named, prevChord) {
                    oracleWrong = true
                }
            }
            // Cautious early name: clear third, and either a second agreeing frame or a fresh attack.
            if tCareful == nil {
                let clear = clearChord(f.notes)
                if sameChord(clear, clearPrev) { clearRun += 1 }
                else { clearPrev = clear; clearRun = clear == nil ? 0 : 1 }
                let attackClear = onsetRising(frames, at: frameIndex)
                if let clear, clearRun >= 2 || attackClear {
                    if sameChord(clear, seg.chord) { tCareful = f.t }
                    else if !sameChord(clear, prevChord) { carefulWrong = true }
                }
            }
            // The earlier observation did not require the third: root and a lead over the runner-up.
            let attackClear = onsetRising(frames, at: frameIndex)
            let heard = namedMargin(heardPeaks(f.notes))
            let openName = (heard?.margin ?? -1) >= 0.08 ? heard?.chord : nil
            let wideName = (heard?.margin ?? -1) >= 0.20 ? heard?.chord : nil
            considerEarly(openName, held: &openPrev, run: &openRun, attack: attackClear,
                          target: seg.chord, previous: prevChord, at: f.t, namedAt: &tOpen, wrong: &openWrong)
            considerEarly(wideName, held: &widePrev, run: &wideRun, attack: attackClear,
                          target: seg.chord, previous: prevChord, at: f.t, namedAt: &tWide, wrong: &wideWrong)
        }

        tOnset = onsetAttack(frames, from: t0, until: until)

        func snap(_ dt: Double) -> Frame? { frame(at: t0 + dt, in: frames) }
        let f100 = snap(0.100)
        let f200 = snap(0.200)
        let recall100 = f100.map { chordToneRecall($0.notes, chord: seg.chord) } ?? -1
        let recall200 = f200.map { chordToneRecall($0.notes, chord: seg.chord) } ?? -1
        let midi100 = f100.flatMap { midiRecall($0.notes, events: notesTruth, t0: t0, at: t0 + 0.100) }
        let midi200 = f200.flatMap { midiRecall($0.notes, events: notesTruth, t0: t0, at: t0 + 0.200) }
        let thirdSoundingAt200 = !notesTruth.isEmpty && oraclePeaks(notesTruth, at: t0 + 0.200)[thirdPC] > 0

        rows.append(ChangeRow(
            file: URL(fileURLWithPath: path).lastPathComponent,
            index: index, chord: seg.chord.name, prev: prevName,
            labelStart: seg.start, t0: t0, t0FromOnset: start.fromOnset, strum: start.strum,
            tNotes: tNotes.map { $0 - t0 }, tThird: tThird.map { $0 - t0 }, tStable: tStable.map { $0 - t0 },
            tChord: tChord.map { $0 - t0 },
            tPlayed: tPlayed.map { $0 - t0 }, tPlayedAll: tPlayedAll.map { $0 - t0 },
            tOnset: tOnset.map { $0 - t0 },
            attackCount: attack.count, thirdPlayed: thirdPlayed,
            tHeard: tHeard.map { $0 - t0 }, tOracle: tOracle.map { $0 - t0 },
            heardWrong: heardWrong, oracleWrong: oracleWrong, thirdSoundingAt200: thirdSoundingAt200,
            tCareful: tCareful.map { $0 - t0 },
            carefulEarly: {
                guard let careful = tCareful else { return false }
                guard let locked = tChord else { return true }
                return careful + 0.02 < locked
            }(),
            carefulWrong: carefulWrong,
            tOpen: tOpen.map { $0 - t0 },
            openEarly: {
                guard let open = tOpen else { return false }
                guard let locked = tChord else { return true }
                return open + 0.02 < locked
            }(),
            openWrong: openWrong,
            tWide: tWide.map { $0 - t0 },
            wideEarly: {
                guard let wide = tWide else { return false }
                guard let locked = tChord else { return true }
                return wide + 0.02 < locked
            }(),
            wideWrong: wideWrong,
            recall100: recall100, recall200: recall200,
            midiRecall100: midi100, midiRecall200: midi200,
            chromaComplete100: f100.map { chromaComplete($0.notes, chord: seg.chord).ok } ?? false,
            chromaComplete200: f200.map { chromaComplete($0.notes, chord: seg.chord).ok } ?? false,
            fifthMissing: fifthMissing, wrongBefore: wrongBefore, notesHeard: notesHeard
        ))
    }
    return rows
}

func writeLatFile(_ path: String, rows: [ChangeRow]) {
    var lines = ["file index prev chord label t0 t0onset strum tPlayed tPlayedAll tHeard tOracle tThird tNotes tStable tChord tOnset attack thirdPlayed thirdRing recall100 recall200 midi100 midi200 complete100 complete200 fifthMissing wrongBefore heardWrong oracleWrong notesHeard tCareful carefulWrong tOpen openWrong tWide wideWrong"]
    for r in rows {
        lines.append([
            r.file, "\(r.index)", r.prev, r.chord,
            String(format: "%.3f", r.labelStart), String(format: "%.3f", r.t0),
            r.t0FromOnset ? "1" : "0", r.strum ? "1" : "0",
            fmt(r.tPlayed), fmt(r.tPlayedAll), fmt(r.tHeard), fmt(r.tOracle),
            fmt(r.tThird), fmt(r.tNotes), fmt(r.tStable), fmt(r.tChord), fmt(r.tOnset),
            "\(r.attackCount)", r.thirdPlayed ? "1" : "0", r.thirdSoundingAt200 ? "1" : "0",
            r.recall100 < 0 ? "" : String(format: "%.2f", r.recall100),
            r.recall200 < 0 ? "" : String(format: "%.2f", r.recall200),
            r.midiRecall100.map { String(format: "%.2f", $0) } ?? "",
            r.midiRecall200.map { String(format: "%.2f", $0) } ?? "",
            r.chromaComplete100 ? "1" : "0", r.chromaComplete200 ? "1" : "0",
            r.fifthMissing ? "1" : "0", r.wrongBefore ? "1" : "0",
            r.heardWrong ? "1" : "0", r.oracleWrong ? "1" : "0", r.notesHeard ? "1" : "0",
            fmt(r.tCareful), r.carefulWrong ? "1" : "0",
            fmt(r.tOpen), r.openWrong ? "1" : "0",
            fmt(r.tWide), r.wideWrong ? "1" : "0",
        ].joined(separator: " "))
    }
    try? lines.joined(separator: "\n").appending("\n").write(toFile: path, atomically: true, encoding: .utf8)
}

func summarize(_ rows: [ChangeRow], live: Bool) {
    let strummed = rows.filter(\.strum)
    let use = strummed.isEmpty ? rows : strummed
    func vals(_ kp: (ChangeRow) -> Double?) -> [Double] { use.compactMap(kp) }
    let notes = vals(\.tNotes)
    let third = vals(\.tThird)
    let stable = vals(\.tStable)
    let chord = vals(\.tChord)
    let played = vals(\.tPlayed)
    let playedAll = vals(\.tPlayedAll)
    let heard = vals(\.tHeard)
    let oracle = vals(\.tOracle)
    let onset = vals(\.tOnset)
    let afterNotes = use.compactMap { row -> Double? in
        guard let c = row.tChord, let p = row.tPlayed else { return nil }
        return c - p
    }
    let decide = use.compactMap { row -> Double? in
        guard let c = row.tChord, let s = row.tStable else { return nil }
        return c - s
    }
    let notesComplete = use.filter(\.notesHeard).count
    let locked = use.filter { $0.tChord != nil }.count
    let wrong = use.filter(\.wrongBefore).count
    print(String(format: "%@  %d changes, %d with a strum, live %@",
                 live ? "live" : "offline", rows.count, strummed.count, live ? "yes" : "no"))
    print(String(format: "  t_third   median %@  p90 %@   (%d)", fmt(median(third)), fmt(percentile(third, 0.9)), third.count))
    print(String(format: "  t_notes   median %@  p90 %@   (%d heard)", fmt(median(notes)), fmt(percentile(notes, 0.9)), notes.count))
    print(String(format: "  t_stable  median %@  p90 %@   (%d)", fmt(median(stable)), fmt(percentile(stable, 0.9)), stable.count))
    print(String(format: "  t_played  median %@  p90 %@   (%d, 75%% of the struck notes)", fmt(median(played)), fmt(percentile(played, 0.9)), played.count))
    print(String(format: "  t_all     median %@  p90 %@   (%d, every struck note)", fmt(median(playedAll)), fmt(percentile(playedAll, 0.9)), playedAll.count))
    print(String(format: "  t_heard   median %@  p90 %@   (%d, notes of this frame, no confirm)", fmt(median(heard)), fmt(percentile(heard, 0.9)), heard.count))
    print(String(format: "  t_oracle  median %@  p90 %@   (%d, labeled notes still sounding)", fmt(median(oracle)), fmt(percentile(oracle, 0.9)), oracle.count))
    print(String(format: "  t_chord   median %@  p90 %@   (%d locked)", fmt(median(chord)), fmt(percentile(chord, 0.9)), locked))
    print(String(format: "  after     median %@  p90 %@   (t_chord − t_played, %d)", fmt(median(afterNotes)), fmt(percentile(afterNotes, 0.9)), afterNotes.count))
    print(String(format: "  t_onset   median %@  p90 %@   (%d)", fmt(median(onset)), fmt(percentile(onset, 0.9)), onset.count))
    print(String(format: "  decide    median %@  p90 %@   (t_chord − t_stable, %d)", fmt(median(decide)), fmt(percentile(decide, 0.9)), decide.count))
    let r100 = use.map(\.recall100).filter { $0 >= 0 }
    let r200 = use.map(\.recall200).filter { $0 >= 0 }
    print(String(format: "  chord-tone recall  +100 ms %.2f   +200 ms %.2f",
                 r100.isEmpty ? 0 : r100.reduce(0, +) / Double(r100.count),
                 r200.isEmpty ? 0 : r200.reduce(0, +) / Double(r200.count)))
    let midi = use.compactMap(\.midiRecall200)
    if !midi.isEmpty {
        print(String(format: "  GuitarSet note recall +200 ms %.2f  (%d changes)", midi.reduce(0, +) / Double(midi.count), midi.count))
    }
    print(String(format: "  notes never complete %d/%d   wrong lock before the right one %d/%d",
                 use.count - notesComplete, use.count, wrong, use.count))

    // Decision rule from the measurement protocol, on strummed changes.
    let stableMed = median(stable)
    let decideMed = median(decide)
    let playedMed = median(played)
    let afterMed = median(afterNotes)
    let thirdMissing = use.filter { $0.attackCount > 0 && !$0.thirdPlayed }.count
    let withAttack = use.filter { $0.attackCount > 0 }.count
    if withAttack > 0 {
        print(String(format: "  labeled third not among the struck notes  %d/%d", thirdMissing, withAttack))
        print(String(format: "  labeled third still sounding at +200 ms  %d/%d",
                     use.filter(\.thirdSoundingAt200).count, use.count))
        print(String(format: "  heard-note name wrong before the label  %d/%d",
                     use.filter(\.heardWrong).count, use.count))
        print(String(format: "  sounding-label name wrong before the label  %d/%d",
                     use.filter(\.oracleWrong).count, use.count))
    }
    let careful = vals(\.tCareful)
    let policy = use.compactMap { row -> Double? in
        switch (row.tCareful, row.tChord) {
        case let (c?, l?): return min(c, l)
        case let (c?, nil): return c
        case let (nil, l?): return l
        default: return nil
        }
    }
    print(String(format: "  t_careful median %@  p90 %@   (%d clear early names)", fmt(median(careful)), fmt(percentile(careful, 0.9)), careful.count))
    print(String(format: "  policy    median %@  p90 %@   (%d, careful else today's lock)", fmt(median(policy)), fmt(percentile(policy, 0.9)), policy.count))
    print(String(format: "  careful earlier than today's lock  %d/%d", use.filter(\.carefulEarly).count, use.count))
    print(String(format: "  careful name wrong before the label  %d/%d", use.filter(\.carefulWrong).count, use.count))
    print(String(format: "  today's lock wrong before the label  %d/%d", use.filter(\.wrongBefore).count, use.count))
    let policyWrong = use.filter { row in
        if row.carefulWrong { return true }
        if row.tCareful != nil { return false }
        return row.wrongBefore
    }.count
    print(String(format: "  policy wrong before the label  %d/%d", policyWrong, use.count))
    func earlyPolicy(_ time: (ChangeRow) -> Double?, wrong: (ChangeRow) -> Bool) -> (times: [Double], wrong: Int, earlier: Int) {
        let times = use.compactMap { row -> Double? in
            switch (time(row), row.tChord) {
            case let (e?, l?): return min(e, l)
            case let (e?, nil): return e
            case let (nil, l?): return l
            default: return nil
            }
        }
        let wrongCount = use.filter { row in
            if wrong(row) { return true }
            if time(row) != nil { return false }
            return row.wrongBefore
        }.count
        let earlier = use.filter { row in
            guard let early = time(row) else { return false }
            guard let locked = row.tChord else { return true }
            return early + 0.02 < locked
        }.count
        return (times, wrongCount, earlier)
    }
    let open = vals(\.tOpen)
    let openPolicy = earlyPolicy(\.tOpen, wrong: \.openWrong)
    print(String(format: "  t_open    median %@  p90 %@   (%d names, margin 0.08, no third gate)", fmt(median(open)), fmt(percentile(open, 0.9)), open.count))
    print(String(format: "  openpol   median %@  p90 %@   (%d, open else today's lock)", fmt(median(openPolicy.times)), fmt(percentile(openPolicy.times, 0.9)), openPolicy.times.count))
    print(String(format: "  open earlier than today's lock  %d/%d", openPolicy.earlier, use.count))
    print(String(format: "  open name wrong before the label  %d/%d", use.filter(\.openWrong).count, use.count))
    print(String(format: "  open policy wrong before the label  %d/%d", openPolicy.wrong, use.count))
    let wide = vals(\.tWide)
    let widePolicy = earlyPolicy(\.tWide, wrong: \.wideWrong)
    print(String(format: "  t_wide    median %@  p90 %@   (%d names, margin 0.20, no third gate)", fmt(median(wide)), fmt(percentile(wide, 0.9)), wide.count))
    print(String(format: "  widepol   median %@  p90 %@   (%d, wide else today's lock)", fmt(median(widePolicy.times)), fmt(percentile(widePolicy.times, 0.9)), widePolicy.times.count))
    print(String(format: "  wide earlier than today's lock  %d/%d", widePolicy.earlier, use.count))
    print(String(format: "  wide name wrong before the label  %d/%d", use.filter(\.wideWrong).count, use.count))
    print(String(format: "  wide policy wrong before the label  %d/%d", widePolicy.wrong, use.count))
    if playedMed.isFinite && afterMed.isFinite {
        if playedMed <= 0.25 && afterMed >= 0.15 {
            print("  reading: struck notes early, chord lock waits — the decision, not the note tracker")
        } else if playedMed >= 0.35 {
            print("  reading: the struck notes themselves are late")
        } else {
            print("  reading: notes and lock are close — look at the changes where the lock still trails")
        }
    } else if stableMed.isFinite && decideMed.isFinite {
        if stableMed <= 0.12 && decideMed >= 0.08 {
            print("  reading: notes early, lock waits — onsets and confirmation, no new model")
        } else if stableMed >= 0.20 {
            print("  reading: the strict chord-note rule is late — check whether the played notes themselves are late")
        } else {
            print("  reading: between the thresholds — look at +200 ms recall and wrong locks before changing the model")
        }
    }
}

let live = CommandLine.arguments.contains("--live")
// --beats: GuitarSet's annotated beats as Bass Follow's beat clock (the beat confirmation, docs/bass-follow.md 7.11);
// --beatconf=0|1 (on by default, needs --beats), --beatsteps=bonus,penalty, --onsetrun=seconds (off by default; e.g. 0.08).
let useBeats = CommandLine.arguments.contains("--beats")
if let v = option("beatconf").flatMap(Int.init) { ChordDetector.beatTuning.on = v != 0 }
if let v = option("onsetrun").flatMap(Double.init) { ChordDetector.onsetRunDelay = v }
if let b = option("beatsteps")?.split(separator: ",").compactMap({ Int($0) }), b.count == 2 {
    ChordDetector.beatTuning.bonus = b[0]; ChordDetector.beatTuning.penalty = b[1]
}
let trace = CommandLine.arguments.contains("--trace")
if let v = option("confirm-onset").flatMap(Int.init) { ChordDetector.basicPitchTuning.confirmOnset = v }
if let v = option("confirm-sustain").flatMap(Int.init) { ChordDetector.basicPitchTuning.confirmSustain = v }
if let v = option("novelty").flatMap(Double.init) { ChordDetector.basicPitchTuning.novelty = Float(v) }
if let v = option("fastconf").flatMap(Double.init) { ChordDetector.basicPitchTuning.fastConfidence = Float(v) }
var all: [ChangeRow] = []

if let list = option("batch") {
    let rows = ((try? String(contentsOfFile: list, encoding: .utf8)) ?? "").split(separator: "\n")
        .map { $0.split(separator: " ").map(String.init) }.filter { $0.count == 2 }
    let limit = option("limit").flatMap(Int.init) ?? rows.count
    for (k, row) in rows.prefix(limit).enumerated() {
        let segs = readLabels(row[1])
        let got = runClip(path: row[0], segments: segs, live: live, trace: false)
        all += got
        fputs("  \(k + 1) of \(min(limit, rows.count))  \(URL(fileURLWithPath: row[0]).lastPathComponent)  \(got.count) changes\n", stderr)
    }
} else {
    let args = CommandLine.arguments.filter { !$0.hasPrefix("--") }
    guard args.count >= 2 else {
        fputs("usage: noteclock <wav> [labels.txt] [--live] [--latfile=path] [--trace] | --batch=<list.txt>\n", stderr)
        exit(1)
    }
    var segs = args.count >= 3 ? readLabels(args[2]) : []
    if segs.isEmpty { segs = beatBudyLabels() }
    all = runClip(path: args[1], segments: segs, live: live, trace: trace)
}

if let path = option("latfile") { writeLatFile(path, rows: all) }
summarize(all, live: live)
if trace || option("batch") == nil {
    for r in all {
        print(String(format: "  %-4@ → %-4@  t0 %.2f  third %@  notes %@  stable %@  chord %@  onset %@  recall200 %.2f%@",
                     r.prev, r.chord, r.t0, fmt(r.tThird), fmt(r.tNotes), fmt(r.tStable), fmt(r.tChord), fmt(r.tOnset), r.recall200,
                     r.strum ? "" : "  (no strum)"))
    }
}
