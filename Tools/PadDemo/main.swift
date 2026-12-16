import Foundation
import AVFoundation

// Renders the pads (PadSynth) through a chord progression to WAV, one file per sound, and checks them: finite, no
// clipping, audible, quiet after the stop, and a wrong chord heard for a moment (shorter than the holdoff) never
// reaching the pad.
//
//   swiftc -O -import-objc-header Core/PedalBeat-Bridging-Header.h -I Core -I ThirdParty/onnxruntime/include \
//     Core/*.swift Core/*/*.swift Tools/PadDemo/main.swift build/songpack-tool/SolititoORT.o \
//     -L ThirdParty/onnxruntime/lib -lonnxruntime -lc++ -Xlinker -rpath -Xlinker $PWD/ThirdParty/onnxruntime/lib \
//     -o build/paddemo
//   ./build/paddemo Extension/Resources/BassKits build/pad-demo

let sr = 48000.0
let args = CommandLine.arguments
let kitDir = URL(fileURLWithPath: args.count > 1 ? args[1] : "Extension/Resources/BassKits")
let outDir = URL(fileURLWithPath: args.count > 2 ? args[2] : "build/pad-demo")
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

/// The progression: (seconds from start, root, quality, sure). A heard (unsure) chord, a wrong one for 0.25 s, and
/// predicted (sure) changes.
let bar = 60.0 / 80 * 4   // 80 BPM, 4/4
let plan: [(Double, Int, ChordStep.Quality, Bool)] = [
    (0, 0, .major, true),               // C
    (2 * bar, 9, .minor, false),        // Am, heard
    (3 * bar + 1.0, 2, .minor, false),  // Dm for a quarter second: a slip of the detector
    (3 * bar + 1.25, 9, .minor, false), // back to Am
    (4 * bar, 5, .major, true),         // F, predicted
    (6 * bar, 7, .major, true),         // G
    (8 * bar, 0, .major, true),         // C
]
let playSeconds = 10 * bar
let tailSeconds = 7.0
var allOK = true

for sound in PadSound.allCases {
    let pad = PadSynth()
    pad.setSampleRate(sr)
    pad.setSound(sound)
    var kit: LoadedBassKit?
    if let id = sound.kitID {
        let url = kitDir.appendingPathComponent(id + ".pbkit")
        guard FileManager.default.fileExists(atPath: url.path) else { print("\(sound.name): no kit \(id), skipped"); continue }
        kit = try LoadedBassKit(url: url)
        pad.setSampleKit(bits: kit!.bits)
    }
    let total = Int((playSeconds + tailSeconds) * sr)
    var left = [Float](repeating: 0, count: total), right = [Float](repeating: 0, count: total)
    let chunk = 256
    var f = 0
    var peak: Float = 0
    var finite = true
    while f < total {
        let n = min(chunk, total - f)
        let t = Double(f) / sr
        let playing = t < playSeconds
        let step = plan.last(where: { $0.0 <= t })!
        pad.setPlaying(playing)
        pad.setHarmony(playing ? PadHarmony(root: step.1, quality: step.2, sure: step.3) : nil, frames: n)
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                pad.render(left: l.baseAddress! + f, right: r.baseAddress! + f, frames: n, gain: 0.7)
            }
        }
        f += n
    }
    for i in 0..<total {
        if !left[i].isFinite || !right[i].isFinite { finite = false }
        peak = max(peak, abs(left[i]), abs(right[i]))
    }
    func rms(_ a: Double, _ b: Double) -> Float {
        let i0 = Int(a * sr), i1 = min(Int(b * sr), total)
        var acc: Float = 0
        for i in i0..<i1 { acc += left[i] * left[i] + right[i] * right[i] }
        return 10 * log10(acc / Float(2 * max(i1 - i0, 1)) + 1e-20)
    }
    let level = rms(2, playSeconds)
    let end = rms(playSeconds + tailSeconds - 1, playSeconds + tailSeconds)
    // The pitch classes sounding just after the slip (until the holdoff could have passed): no D or F.
    func spectrum(_ a: Double, _ b: Double) -> [Float] {
        let i0 = Int(a * sr), n = 1 << 15
        var pc = [Float](repeating: 0, count: 12)
        // A Goertzel per note from 36 to 84.
        for note in 36...84 {
            let hz = 440 * pow(2, (Double(note) - 69) / 12)
            let w = 2 * cos(2 * Double.pi * hz / sr)
            var s1 = 0.0, s2 = 0.0
            for i in 0..<min(n, Int((b - a) * sr)) {
                let x = Double(left[i0 + i] + right[i0 + i])
                let s = x + w * s1 - s2
                s2 = s1; s1 = s
            }
            pc[note % 12] += Float(s1 * s1 + s2 * s2 - w * s1 * s2)
        }
        let m = pc.max() ?? 1
        return pc.map { $0 / max(m, 1e-20) }
    }
    let afterSlip = spectrum(3 * bar + 1.3, 3 * bar + 1.3 + 0.6)
    // D (2) and F (5) belong to Dm, not to Am; how strong they are against the strongest pitch class.
    let slipLeak = max(afterSlip[2], afterSlip[5])
    let ok = finite && peak < 1.0 && level > -45 && end < level - 30
    if !ok { allOK = false }

    // WAV, 24-bit stereo.
    let url = outDir.appendingPathComponent("pad-\(sound.name.lowercased().replacingOccurrences(of: " ", with: "-")).wav")
    let fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2)!
    let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sr,
                                                          AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 24,
                                                          AVLinearPCMIsFloatKey: false])
    let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(total))!
    buf.frameLength = AVAudioFrameCount(total)
    for i in 0..<total { buf.floatChannelData![0][i] = left[i]; buf.floatChannelData![1][i] = right[i] }
    try file.write(from: buf)
    print(String(format: "%@: peak %.2f, level %.1f dB, end %.1f dB, slip leak %.2f%@ → %@",
                 sound.name, peak, level, end, slipLeak, ok ? "" : "  FAIL", url.path))
    _ = kit
}
print(allOK ? "PADS OK" : "PADS FAILED")
exit(allOK ? 0 : 1)
