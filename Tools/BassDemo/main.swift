import Foundation
import AVFoundation

// Renders a bass line through each sampled bass kit (BassSynth with a LoadedBassKit) to WAV, and checks the pitch.
//
//   swiftc -O -import-objc-header Core/PedalBeat-Bridging-Header.h -I Core -I ThirdParty/onnxruntime/include \
//     Core/*.swift Core/*/*.swift Tools/BassDemo/main.swift build/songpack-tool/SolititoORT.o \
//     -L ThirdParty/onnxruntime/lib -lonnxruntime -lc++ -Xlinker -rpath -Xlinker $PWD/ThirdParty/onnxruntime/lib \
//     -o build/bassdemo
//   ./build/bassdemo Extension/Resources/BassKits build/bass-demo

let sr = 48000.0
let args = CommandLine.arguments
let kitDir = URL(fileURLWithPath: args.count > 1 ? args[1] : "Extension/Resources/BassKits")
let outDir = URL(fileURLWithPath: args.count > 2 ? args[2] : "build/bass-demo")
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

/// (beat, MIDI note, length in beats, velocity 0…1): a line with legato steps (slides), short and ghost notes,
/// rests and big position shifts.
let bpm = 96.0
let line: [(Double, UInt8, Double, Float)] = [
    (0, 28, 1.0, 0.9), (1, 28, 0.45, 0.6), (1.5, 31, 0.5, 0.75), (2, 33, 1.0, 0.85), (3, 35, 0.95, 0.8),      // E E G A B
    (4, 36, 2.0, 0.9), (6, 35, 0.25, 0.25), (6.5, 33, 0.5, 0.7), (7, 31, 1.0, 0.8),                           // C (long) ghost A G
    (8, 40, 0.5, 0.85), (8.5, 28, 0.25, 0.3), (9, 40, 0.25, 0.8), (9.5, 43, 0.5, 0.7), (10, 45, 1.5, 0.9),   // octaves, shift
    (12, 33, 1.0, 0.9), (13, 35, 1.0, 0.8), (14, 36, 1.0, 0.85), (15, 38, 1.0, 0.85),                         // walking up, legato
    (16, 40, 4.0, 1.0),                                                                                          // long E
]
let beat = 60 / bpm * sr

func render(_ kit: LoadedBassKit?, notes: [(Double, UInt8, Double, Float)], seconds: Double) -> [Float] {
    let bass = BassSynth()
    bass.setSampleRate(sr)
    bass.setSampleKit(bits: kit.map { Int(bitPattern: $0.raw) } ?? 0)
    let total = Int(seconds * sr), block = 256
    var out = [Float](repeating: 0, count: total * 2)
    var L = [Float](repeating: 0, count: block), R = [Float](repeating: 0, count: block)
    var pos = 0, next = 0
    while pos < total {
        let n = min(block, total - pos)
        while next < notes.count, Int(notes[next].0 * beat) < pos + n {
            let e = notes[next]
            bass.noteOn(e.1, velocity: e.3, delay: Int(e.0 * beat) - pos, length: Int(e.2 * beat))
            next += 1
        }
        for i in 0..<n { L[i] = 0; R[i] = 0 }
        bass.render(left: &L, right: &R, frames: n, gain: 1)
        for i in 0..<n { out[(pos + i) * 2] = L[i]; out[(pos + i) * 2 + 1] = R[i] }
        pos += n
    }
    return out
}

func write(_ samples: [Float], to url: URL) throws {
    let fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
    let frames = samples.count / 2
    let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(frames))!
    buf.frameLength = AVAudioFrameCount(frames)
    for i in 0..<frames { buf.floatChannelData![0][i] = samples[i * 2]; buf.floatChannelData![1][i] = samples[i * 2 + 1] }
    let file = try AVAudioFile(forWriting: url, settings: fmt.settings)
    try file.write(from: buf)
}

/// Fundamental (Hz) of a stretch near `want`, from the spacing of its harmonics (robust for low notes, whose
/// fundamental is weak): the strongest frequency around each of harmonics 2…6 (±4 %), divided by its number,
/// the median of the five.
func f0(_ s: [Float], from: Double, near want: Double) -> Double {
    let n = 65536, a = Int(from * sr)
    let x = (0..<n).map { Double(s[(a + $0) * 2]) * (0.5 - 0.5 * cos(2 * .pi * Double($0) / Double(n))) }
    var est: [Double] = []
    for k in 2...6 {
        var best = 0.0, bestF = 0.0, f = Double(k) * want * 0.96
        while f < Double(k) * want * 1.04 {
            let c = 2 * cos(2 * Double.pi * f / sr)
            var s1 = 0.0, s2 = 0.0
            for v in x { let s0 = v + c * s1 - s2; s2 = s1; s1 = s0 }
            let p = s1 * s1 + s2 * s2 - c * s1 * s2
            if p > best { best = p; bestF = f }
            f += 0.05 * Double(k)
        }
        est.append(bestF / Double(k))
    }
    return est.sorted()[2]
}

let files = ((try? FileManager.default.contentsOfDirectory(at: kitDir, includingPropertiesForKeys: nil)) ?? [])
    .filter { $0.pathExtension == "pbkit" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
var failed = 0
for f in files {
    let kit = try LoadedBassKit(url: f)
    let audio = render(kit, notes: line, seconds: 20 * 60 / bpm + 1.5)
    let peak = audio.map(abs).max() ?? 0
    try write(audio, to: outDir.appendingPathComponent(kit.manifest.id + ".wav"))
    // Pitch: single long notes.
    var report: [String] = []
    for note: UInt8 in [28, 33, 40, 45] {
        let a = render(kit, notes: [(0, note, 8, 0.85)], seconds: 1.8)
        let want = 440 * pow(2, (Double(note) - 69) / 12)
        let hz = f0(a, from: 0.25, near: want)
        let cents = 1200 * log2(hz / want)
        if abs(cents) > 25 { failed += 1 }
        report.append(String(format: "%d: %.2f Hz (%+.0f ct)", note, hz, cents))
    }
    print(String(format: "%@: peak %.2f, %@ → %@", kit.manifest.name, peak, report.joined(separator: ", "),
                 outDir.appendingPathComponent(kit.manifest.id + ".wav").path))
}
try write(render(nil, notes: line, seconds: 20 * 60 / bpm + 1.5), to: outDir.appendingPathComponent("synth-electric-jazz.wav"))
print(failed == 0 ? "PITCH OK" : "\(failed) PITCH FAILURES")
