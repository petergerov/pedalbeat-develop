import AVFAudio
import Foundation

/// A kit being edited (Kit Editor): for every drum where its sound comes from, and its level, pan and tuning.
/// Starts as a copy of a sampled drum kit; `KitComposer` turns it into a kit (to preview it, or to save it as a new
/// one). The kit it started from stays as it is.
public struct KitDraft: Sendable, Equatable {
    public struct Voice: Sendable, Equatable {
        public enum Source: Sendable, Equatable {
            /// Silent in this kit (the synthesized fallback plays it, as for any drum a kit lacks).
            case off
            /// A drum of an installed kit: its velocity layers and round robins (the kit started from, or another).
            case kit(id: String, drum: String)
            /// An audio file (WAV, AIFF, CAF, MP3, M4A): one sample for every velocity.
            case sample(url: URL, name: String)
        }
        public var source: Source
        /// Level (0…4 = +12 dB; a kit's own level may be above 1), pan (−1…1), tuning in semitones (−12…+12).
        public var volume: Float = 1
        public var pan: Float = 0
        public var pitch: Float = 0

        public init(source: Source, volume: Float = 1, pan: Float = 0, pitch: Float = 0) {
            self.source = source; self.volume = volume; self.pan = pan; self.pitch = pitch
        }
    }

    public var name: String
    /// The kit it started from: its sample rate, category and fallback.
    public let base: KitManifest
    /// By `Drum.key`; a drum missing here is off.
    public var voices: [String: Voice]

    /// A copy of `base`: every drum from itself, with its level, pan and tuning.
    public init(base: KitManifest) {
        self.base = base
        name = base.name
        var v: [String: Voice] = [:]
        for d in Drum.allCases {
            guard let map = base.drums[d.key] else { continue }
            v[d.key] = Voice(source: .kit(id: base.id, drum: d.key), volume: map.volume, pan: map.pan, pitch: map.pitch ?? 0)
        }
        voices = v
    }

    public func voice(_ drum: Drum) -> Voice { voices[drum.key] ?? Voice(source: .off) }

    public static func == (a: KitDraft, b: KitDraft) -> Bool {
        a.name == b.name && a.base.id == b.base.id && a.voices == b.voices
    }
}

public enum KitComposerError: LocalizedError {
    case noKit(String)
    case noAudio(String)
    case nothingPlays

    public var errorDescription: String? {
        switch self {
        case .noKit(let id): "The kit \(id) isn't installed."
        case .noAudio(let name): "\(name) has no audio PedalBeat can read."
        case .nothingPlays: "The kit has no sounds."
        }
    }
}

/// Decoded kits and audio files, kept between compositions (the Kit Editor composes on every change).
public final class KitAudioCache: @unchecked Sendable {
    private let lock = NSLock()
    private var kits: [String: (manifest: KitManifest, audio: UnsafeMutableBufferPointer<Int16>)] = [:]
    private var files: [URL: [Int16]] = [:]

    public init() {}
    deinit { for k in kits.values { k.audio.deallocate() } }

    func kit(_ id: String, url: URL) throws -> (manifest: KitManifest, audio: UnsafeMutableBufferPointer<Int16>) {
        if let k = lock.withLock({ kits[id] }) { return k }
        let m = try KitFile.readManifest(url: url)
        let k = (manifest: m, audio: try KitFile.readAudio(url: url, manifest: m))
        lock.withLock {
            if let old = kits[id] { old.audio.deallocate() }
            kits[id] = k
        }
        return k
    }

    func file(_ url: URL, load: () throws -> [Int16]) rethrows -> [Int16] {
        if let f = lock.withLock({ files[url] }) { return f }
        let f = try load()
        lock.withLock { files[url] = f }
        return f
    }
}

/// Builds a kit from a `KitDraft`: the samples of every drum copied into one audio stream at the starting kit's
/// sample rate (other rates converted), its map with the draft's level, pan and tuning. Audio files become one
/// layer (stereo, the starting kit's rate, their peak at −1 dBFS, at most 8 s).
public enum KitComposer {
    /// The longest an audio file may play (a drum hit; longer files are cut, with a short fade).
    static let maxSampleSeconds = 8.0

    /// `kitURL`: the file of an installed kit by id. `id`: the new kit's id (a preview needs one of its own).
    public static func compose(_ draft: KitDraft, id: String, cache: KitAudioCache = KitAudioCache(),
                               kitURL: (String) -> URL?) throws -> (KitManifest, [Int16]) {
        let rate = draft.base.sampleRate
        var audio: [Int16] = []
        var drums: [String: KitManifest.DrumMap] = [:]
        var used: [String: KitManifest] = [:]      // kits whose samples are in it, for the credits
        var files: [String] = []

        func kit(_ id: String) throws -> (manifest: KitManifest, audio: UnsafeMutableBufferPointer<Int16>) {
            guard let url = kitURL(id) else { throw KitComposerError.noKit(id) }
            return try cache.kit(id, url: url)
        }
        /// Appends interleaved stereo frames (converted to `rate`); returns their region.
        func append(_ frames: UnsafeBufferPointer<Int16>, from sourceRate: Double, gain: Float) -> KitManifest.Region {
            let start = audio.count / 2
            if abs(sourceRate - rate) < 0.5 {
                audio.append(contentsOf: frames)
            } else {
                audio.append(contentsOf: resample(frames, by: rate / sourceRate))
            }
            return KitManifest.Region(start: start, length: audio.count / 2 - start, gain: gain)
        }

        for d in Drum.allCases {
            guard let v = draft.voices[d.key] else { continue }
            var map: KitManifest.DrumMap
            switch v.source {
            case .off:
                continue
            case .kit(let id, let drum):
                let k = try kit(id)
                guard let src = k.manifest.drums[drum] else { continue }
                used[id] = k.manifest
                map = copy(src, from: k, append: append)
                // The shaker's back strokes go with it.
                if d == .shaker, drum == Drum.shaker.key, let up = k.manifest.drums[KitManifest.shakerUpKey] {
                    drums[KitManifest.shakerUpKey] = copy(up, from: k, append: append)
                }
            case .sample(let url, let name):
                let frames = try cache.file(url) { try load(url, name: name, rate: rate) }
                let region = frames.withUnsafeBufferPointer { append($0, from: rate, gain: 1) }
                map = KitManifest.DrumMap(layers: [KitManifest.Layer(hiVelocity: 127, regions: [region])])
                files.append("\(d.displayName): \(name)")
            }
            map.volume = min(max(v.volume, 0), 4)
            map.pan = min(max(v.pan, -1), 1)
            map.pitch = abs(v.pitch) < 0.01 ? nil : min(max(v.pitch, -12), 12)
            drums[d.key] = map
        }
        guard !drums.isEmpty, !audio.isEmpty else { throw KitComposerError.nothingPlays }

        // Credits: the kits its samples come from (their licenses), and the user's own files.
        let kits = used.values.sorted { $0.name < $1.name }
        let licenses = Set(kits.map(\.license))
        let license = files.isEmpty && licenses.count == 1 ? licenses.first! : "Mixed: see notes"
        var notes = kits.map { "\($0.name): \($0.author), \($0.license), \($0.source)" }
        notes += files.map { "Own sample — \($0)" }
        let author = "Own kit" + (kits.isEmpty ? "" : " (samples from " + kits.map(\.name).joined(separator: ", ") + ")")
        let manifest = KitManifest(id: id, name: draft.name, category: draft.base.category, author: author, license: license,
                                   source: kits.map(\.source).joined(separator: " "), notes: notes.joined(separator: "\n"),
                                   sampleRate: rate, frames: audio.count / 2, fallbackSynthKit: draft.base.fallbackSynthKit,
                                   suggestFor: draft.base.suggestFor, drums: drums)
        return (manifest, audio)
    }

    /// A drum's map with its regions copied into the new audio.
    private static func copy(_ src: KitManifest.DrumMap,
                             from k: (manifest: KitManifest, audio: UnsafeMutableBufferPointer<Int16>),
                             append: (UnsafeBufferPointer<Int16>, Double, Float) -> KitManifest.Region) -> KitManifest.DrumMap {
        var map = src
        map.layers = src.layers.map { layer in
            KitManifest.Layer(hiVelocity: layer.hiVelocity, regions: layer.regions.compactMap { r in
                guard r.start >= 0, r.length > 0, r.start + r.length <= k.manifest.frames else { return nil }
                let slice = UnsafeBufferPointer(rebasing: k.audio[(r.start * 2)..<((r.start + r.length) * 2)])
                return append(slice, k.manifest.sampleRate, r.gain)
            })
        }.filter { !$0.regions.isEmpty }
        return map
    }

    /// Stereo frames changed in length by `ratio` (linear interpolation; drum samples between 44.1 and 48 kHz).
    static func resample(_ frames: UnsafeBufferPointer<Int16>, by ratio: Double) -> [Int16] {
        let n = frames.count / 2
        guard n > 1, ratio > 0 else { return Array(frames) }
        let out = max(1, Int((Double(n) * ratio).rounded()))
        var res = [Int16](repeating: 0, count: out * 2)
        for i in 0..<out {
            let pos = Double(i) / ratio
            let a = min(Int(pos), n - 1), b = min(a + 1, n - 1)
            let t = Float(pos - Double(a))
            for c in 0..<2 {
                let v = Float(frames[a * 2 + c]) * (1 - t) + Float(frames[b * 2 + c]) * t
                res[i * 2 + c] = Int16(max(-32768, min(32767, v.rounded())))
            }
        }
        return res
    }

    /// An audio file as interleaved stereo Int16 at `rate`, its peak at −1 dBFS, at most `maxSampleSeconds`.
    static func load(_ url: URL, name: String, rate: Double) throws -> [Int16] {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let file = try? AVAudioFile(forReading: url), file.length > 0,
              let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: false),
              let converter = AVAudioConverter(from: file.processingFormat, to: target) else { throw KitComposerError.noAudio(name) }
        let maxFrames = AVAudioFrameCount(maxSampleSeconds * rate)
        let inFrames = AVAudioFrameCount(min(Double(file.length), maxSampleSeconds * file.processingFormat.sampleRate))
        guard let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: inFrames),
              (try? file.read(into: input, frameCount: inFrames)) != nil,
              let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: maxFrames + 4096) else {
            throw KitComposerError.noAudio(name)
        }
        // A mono file plays on both sides (the converter's channel map does it for 1 → 2).
        if file.processingFormat.channelCount == 1 { converter.channelMap = [0, 0] }
        var fed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if fed { status.pointee = .endOfStream; return nil }
            fed = true
            status.pointee = .haveData
            return input
        }
        guard error == nil, output.frameLength > 0, let l = output.floatChannelData?[0], let r = output.floatChannelData?[1] else {
            throw KitComposerError.noAudio(name)
        }
        let n = Int(min(output.frameLength, maxFrames))
        var peak: Float = 0
        for i in 0..<n { peak = max(peak, abs(l[i]), abs(r[i])) }
        guard peak > 1e-5 else { throw KitComposerError.noAudio(name) }
        let gain = 0.891 / peak * 32767                     // −1 dBFS
        let fade = min(n, Int(0.01 * rate))                 // a cut file ends without a click
        var out = [Int16](repeating: 0, count: n * 2)
        for i in 0..<n {
            let f: Float = (Double(file.length) > maxSampleSeconds * file.processingFormat.sampleRate && i >= n - fade)
                ? Float(n - i) / Float(fade) : 1
            out[i * 2] = Int16(max(-32768, min(32767, (l[i] * gain * f).rounded())))
            out[i * 2 + 1] = Int16(max(-32768, min(32767, (r[i] * gain * f).rounded())))
        }
        return out
    }
}
