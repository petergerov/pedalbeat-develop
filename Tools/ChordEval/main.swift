import Foundation
import AudioToolbox

// Measures Bass Follow chord detection on labeled recordings: how much of the time the locked chord
// is right, how long it takes to follow each chord change, and how often it jumps to a wrong chord —
// per chord model (`ChordTimbre`), with and without the song chord prior (the song's chords = the
// labels' chords).
//
//   swiftc -O -import-objc-header Core/PedalBeat-Bridging-Header.h -I Core -I ThirdParty/onnxruntime/include \
//     Core/*.swift Core/*/*.swift Tools/ChordEval/main.swift build/songpack-tool/SolititoORT.o \
//     -L ThirdParty/onnxruntime/lib -lonnxruntime -lc++ -Xlinker -rpath -Xlinker $PWD/ThirdParty/onnxruntime/lib \
//     -o build/chordeval
//
//   ./build/chordeval tmp/BeatBudyTest.wav [labels.txt] [--solitito] [--shift=N] [--profile=C,F,G]
//   ./build/chordeval --batch=<list.txt> [--limit=N] [--timbres=guitar,mixed,solititoGuitar]
//
// labels.txt: one "start end chord" per line (seconds, e.g. "0.2 7.2 Am"); without it, the labels of
// BeatBudyTest.wav (Am G F E). list.txt: one "<wav> <labels.txt>" per line (GuitarSet:
// Tools/ChordEval/guitarset_labels.py). The model front ends (Solitito, Basic Pitch) run inline.
// --lag=N / --avg=N: Basic Pitch frames before the window's end that are used, and how many.
// Single-file robustness checks: --shift=N (the song written N semitones higher than played),
// --profile=C,F,G (the song's chords are these instead).

struct Segment { var start: Double; var end: Double; var chord: LiveChord }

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

/// Mono float audio at 44.1 kHz.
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

let sr = 44100.0

/// One labeled clip: its audio, chords, and the song prior made from them.
struct Clip {
    var audio: [Float]
    var segments: [Segment]
    var profile: [Float]
    var tonic: LiveChord
    init(audio: [Float], segments: [Segment], profileChords: [LiveChord]? = nil, shift: Int = 0) {
        self.audio = audio
        self.segments = segments
        var p = [Float](repeating: 0, count: 24)
        if let list = profileChords {
            for c in list { p[c.index] += 1 }
        } else {
            for s in segments { p[s.chord.index] += Float(s.end - s.start) }
        }
        var t = profileChords?.first ?? segments.first!.chord   // the first chord is taken as the key
        if shift != 0 {
            var shifted = [Float](repeating: 0, count: 24)
            for i in 0..<24 { shifted[((i % 12 + shift) % 12 + 12) % 12 + (i >= 12 ? 12 : 0)] = p[i] }
            p = shifted
            t = LiveChord(root: t.root + shift, minor: t.minor)
        }
        profile = p
        tonic = t
    }
}

struct EvalResult {
    var right = 0.0, total = 0.0          // seconds of labeled time with the right chord / all
    var latencies: [Double] = []          // per segment: seconds until the right chord
    var wrongJumps = 0                    // changes to a wrong chord after it was right
    var changes = 0
    var shift = 0
    var accuracy: Double { total > 0 ? right / total : 0 }
    var meanLatency: Double { latencies.isEmpty ? 0 : latencies.reduce(0, +) / Double(latencies.count) }
    mutating func add(_ o: EvalResult) {
        right += o.right; total += o.total; latencies += o.latencies; wrongJumps += o.wrongJumps; changes += o.changes
    }
}

func evaluate(_ clip: Clip, _ timbre: ChordTimbre, prior: Bool, trace: Bool = false) -> EvalResult {
    let det = ChordDetector(offline: true)   // model front ends inline: no real-time waiting
    det.setSampleRate(sr)
    det.chordTimbre = timbre
    det.songRoot = clip.tonic.root
    det.preferMinorKey = clip.tonic.minor
    if prior { clip.profile.withUnsafeBufferPointer { det.setSongChords($0) } }
    let block = 512
    var timeline: [(t: Double, chord: LiveChord?)] = []
    var current: LiveChord?
    var i = 0
    let pace = false
    if pace {   // let the model load before the clip starts
        let silence = [Float](repeating: 0, count: block)
        let until = Date().addingTimeInterval(4)
        while Date() < until { silence.withUnsafeBufferPointer { _ = det.process(left: $0.baseAddress!, right: nil, frames: block) }; usleep(11_000) }
        det.reset()
        det.chordTimbre = timbre
        if prior { clip.profile.withUnsafeBufferPointer { det.setSongChords($0) } }
    }
    let t0 = Date()
    while i + block <= clip.audio.count {
        let c = clip.audio.withUnsafeBufferPointer { det.process(left: $0.baseAddress! + i, right: nil, frames: block) }
        if let c {
            if trace, current.map({ $0.root != c.root || $0.minor != c.minor }) ?? true {
                print(String(format: "  %6.2f s  %-4@ shift %d fit %.2f", Double(i) / sr, c.name, det.songShift, det.songFit))
            }
            current = c
        }
        timeline.append((Double(i + block) / sr, current))
        i += block
        if pace {
            let wait = t0.addingTimeInterval(Double(i) / sr).timeIntervalSinceNow
            if wait > 0 { usleep(UInt32(wait * 1e6)) }
        }
    }
    func same(_ a: LiveChord?, _ b: LiveChord) -> Bool { a.map { $0.root == b.root && $0.minor == b.minor } ?? false }
    var r = EvalResult()
    let dt = Double(block) / sr
    for seg in clip.segments {
        var first: Double?
        var prev: LiveChord?
        for (t, c) in timeline where t >= seg.start && t < seg.end {
            r.total += dt
            if same(c, seg.chord) { r.right += dt; if first == nil { first = t - seg.start } }
            // A change inside the segment to anything but its chord, once it was right = a wrong jump.
            if let p = prev, let c, !(p.root == c.root && p.minor == c.minor) {
                r.changes += 1
                if first != nil && !same(c, seg.chord) { r.wrongJumps += 1 }
            }
            prev = c
        }
        r.latencies.append(first ?? (seg.end - seg.start))
    }
    r.shift = det.songShift
    return r
}

func timbre(named n: String) -> ChordTimbre? { ChordTimbre.allCases.first { "\($0)" == n } }
if let n = option("lag").flatMap(Int.init) { BasicPitchEngine.lagFrames = n }
if let n = option("avg").flatMap(Int.init) { BasicPitchEngine.averageFrames = n }
// --bp=onset=0.8,sustain=0.5,confirmOnset=2,confirmSustain=3,margin=0.35,temp=10: Basic Pitch tuning.
for item in (option("bp") ?? "").split(separator: ",") {
    let kv = item.split(separator: "=")
    guard kv.count == 2, let v = Double(kv[1]) else { continue }
    switch kv[0] {
    case "onset": ChordDetector.basicPitchTuning.onsetBlend = Float(v)
    case "sustain": ChordDetector.basicPitchTuning.sustainBlend = Float(v)
    case "confirmOnset": ChordDetector.basicPitchTuning.confirmOnset = Int(v)
    case "confirmSustain": ChordDetector.basicPitchTuning.confirmSustain = Int(v)
    case "margin": ChordDetector.basicPitchTuning.sustainMargin = Float(v)
    case "temp": ChordDetector.basicPitchTuning.temperature = Float(v)
    case "novelty": ChordDetector.basicPitchTuning.novelty = Float(v)
    default: fputs("unknown --bp setting \(kv[0])\n", stderr)
    }
}
// --prior-only: only the runs with the song prior (the setting Bass Follow plays with).
let priors: [Bool] = CommandLine.arguments.contains("--prior-only") ? [true] : [false, true]

if let list = option("batch") {
    // Batch: every recording of the list, results summed per model and prior.
    let rows = ((try? String(contentsOfFile: list, encoding: .utf8)) ?? "").split(separator: "\n").map { $0.split(separator: " ").map(String.init) }
        .filter { $0.count == 2 }
    let limit = option("limit").flatMap(Int.init) ?? rows.count
    let picked = Array(rows.prefix(limit))
    let timbres = option("timbres").map { $0.split(separator: ",").compactMap { timbre(named: String($0)) } } ?? [.guitar, .mixed]
    var sums: [String: EvalResult] = [:]
    var seconds = 0.0
    for (k, row) in picked.enumerated() {
        let segs = readLabels(row[1])
        let audio = loadWAV(row[0])
        guard !segs.isEmpty, !audio.isEmpty else { continue }
        seconds += Double(audio.count) / sr
        let clip = Clip(audio: audio, segments: segs)
        for t in timbres {
            for prior in priors { sums["\(t) \(prior ? "prior" : "     ")", default: EvalResult()].add(evaluate(clip, t, prior: prior)) }
        }
        if (k + 1) % 20 == 0 { fputs("  \(k + 1) of \(picked.count)\n", stderr) }
    }
    print(String(format: "%d recordings, %.1f min", picked.count, seconds / 60))
    for t in timbres {
        for prior in priors {
            let r = sums["\(t) \(prior ? "prior" : "     ")"] ?? EvalResult()
            print(String(format: "%-16@ %@  accuracy %5.1f%%  mean latency %.2f s  wrong jumps %4.1f/min  changes %5.1f/min",
                         "\(t)", prior ? "prior" : "     ", r.accuracy * 100, r.meanLatency,
                         Double(r.wrongJumps) / (seconds / 60), Double(r.changes) / (seconds / 60)))
        }
    }
    exit(0)
}

// Single file.
let args = CommandLine.arguments.filter { !$0.hasPrefix("--") }
guard args.count >= 2 else { fputs("usage: chordeval <wav> [labels.txt] [--solitito] | --batch=<list.txt>\n", stderr); exit(1) }
var segments = args.count >= 3 ? readLabels(args[2]) : []
if segments.isEmpty {
    for (a, b, c) in [(0.2, 7.2, "Am"), (7.9, 12.1, "G"), (12.2, 16.9, "F"), (17.0, 19.5, "E"), (19.7, 24.0, "Am"),
                      (24.9, 26.4, "Am"), (29.4, 31.2, "G"), (31.5, 36.0, "F"), (36.3, 41.4, "E")] {
        segments.append(Segment(start: a, end: b, chord: LiveChord(name: c)!))
    }
}
let clip = Clip(audio: loadWAV(args[1]), segments: segments,
                profileChords: option("profile").map { $0.split(separator: ",").compactMap { LiveChord(name: String($0)) } },
                shift: option("shift").flatMap(Int.init) ?? 0)
let timbres = option("timbres").map { $0.split(separator: ",").compactMap { timbre(named: String($0)) } }
    ?? (CommandLine.arguments.contains("--solitito") ? [.guitar, .mixed, .solititoGuitar] : [.guitar, .mixed])
print("segments: \(segments.map { $0.chord.name }.joined(separator: " ")), \(String(format: "%.1f", Double(clip.audio.count) / sr)) s")
for t in timbres {
    for prior in [false, true] {
        let r = evaluate(clip, t, prior: prior, trace: prior && ProcessInfo.processInfo.environment["CHORDEVAL_TRACE"] != nil)
        let lat = r.latencies.map { String(format: "%.2f", $0) }.joined(separator: " ")
        print(String(format: "%-16@ %@  accuracy %5.1f%%  mean latency %.2f s  wrong jumps %2d  changes in segments %2d  shift %d   [%@]",
                     "\(t)", prior ? "prior" : "     ", r.accuracy * 100, r.meanLatency, r.wrongJumps, r.changes, r.shift, lat))
    }
}
