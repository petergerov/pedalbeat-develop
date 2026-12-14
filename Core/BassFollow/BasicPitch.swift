import Foundation
import AVFAudio

/// Spotify Basic Pitch (Apache 2.0, `Extension/Resources/BasicPitch/nmp.onnx`): polyphonic note
/// transcription as Bass Follow's front end. Instead of chroma from filter banks (which takes a string's
/// overtones for chord tones), it hears which notes sound: 88 note activations (MIDI 21…108), from which
/// the detector builds its chroma and bass.
///
/// The model runs on 2 s of 22.05 kHz audio (172 frames of 11.6 ms). Live, it runs every ~0.1 s on the
/// newest 2 s and reports the frames `lagFrames` before the window's end (the very last ones lack the
/// context after them), averaged over `averageFrames`. Measured on BeatBudyTest (not in its training):
/// 91 % of the time right vs 86 % for the chroma models, with fewer wrong changes.
///
/// As with Solitito, the audio thread only copies samples into a lock-free ring (`process`); a worker
/// thread loads the model, resamples, runs it and publishes the activations through atomics.
final class BasicPitchEngine: @unchecked Sendable {
    static let sampleRate: Double = 22_050
    static let windowSamples = 43_844
    static let frames = 172
    static let pitches = 88
    static let lowestMIDI = 21
    /// Frames before the window's end that are reported (≈ 70 ms), and how many are averaged.
    nonisolated(unsafe) static var lagFrames = 4
    nonisolated(unsafe) static var averageFrames = 3
    /// Samples (22.05 kHz) between model runs at least (2205 = 0.1 s); more when the device is slow.
    nonisolated(unsafe) static var minRunEvery = 2205

    private let shared = BasicPitchShared()
    private let inlineWorker: BasicPitchWorker?

    /// Model loaded and running (false until the first `process` loaded it, for good when it is missing).
    var isReady: Bool { shared.state.load(ordering: .acquiring) == BasicPitchShared.ready }
    var predictionCount: Int { shared.predSeq.load(ordering: .acquiring) }

    /// Audio thread: copies the newest note activations (88) when newer than `seq`.
    func latestNotes(after seq: Int, into out: UnsafeMutablePointer<Float>) -> Int? {
        let s = shared.predSeq.load(ordering: .acquiring)
        guard s != seq, s > 0 else { return nil }
        let p = shared.pred + (s & 1) * Self.pitches
        for i in 0..<Self.pitches { out[i] = p[i] }
        guard shared.predSeq.load(ordering: .acquiring) - s < 2 else { return nil }
        return s
    }

    init(threaded: Bool = true) {
        if threaded {
            inlineWorker = nil
            let worker = BasicPitchWorker(shared: shared, adaptive: true)
            let thread = Thread { worker.run() }
            thread.name = "PedalBeat Basic Pitch"
            thread.qualityOfService = .userInitiated
            thread.start()
        } else {
            inlineWorker = BasicPitchWorker(shared: shared, adaptive: false)
        }
    }

    deinit { shared.running.store(false, ordering: .releasing) }

    func setSampleRate(_ sr: Double) {
        shared.hostRate.store(Int(max(sr, 1).rounded()), ordering: .releasing)
        reset()
    }

    /// Realtime-safe: the worker drops its buffered audio on the next step.
    func reset() { shared.generation.wrappingAdd(1, ordering: .releasing) }

    /// Audio thread: host-rate audio. The first call asks the worker to load the model.
    func process(left: UnsafePointer<Float>, right: UnsafePointer<Float>?, frames: Int) {
        guard frames > 0 else { return }
        let state = shared.state.load(ordering: .acquiring)
        if state == BasicPitchShared.idle { shared.state.store(BasicPitchShared.wanted, ordering: .releasing) }
        if state == BasicPitchShared.ready { shared.push(left: left, right: right, frames: frames) }
        if let w = inlineWorker { while w.step() {} }
    }
}

private final class BasicPitchShared: @unchecked Sendable {
    static let idle = 0, wanted = 1, loading = 2, ready = 3, unavailable = 4
    static let capacity = 1 << 18
    let ring: UnsafeMutablePointer<Float>
    /// Newest activations, double-buffered: slot `predSeq & 1` is complete once `predSeq` is stored.
    let pred: UnsafeMutablePointer<Float>
    let predSeq = Atomic<Int>(0)
    let write = Atomic<Int>(0)
    let read = Atomic<Int>(0)
    let hostRate = Atomic<Int>(44_100)
    let generation = Atomic<Int>(0)
    let state = Atomic<Int>(BasicPitchShared.idle)
    let running = Atomic<Bool>(true)

    init() {
        ring = .allocate(capacity: Self.capacity)
        ring.initialize(repeating: 0, count: Self.capacity)
        pred = .allocate(capacity: 2 * BasicPitchEngine.pitches)
        pred.initialize(repeating: 0, count: 2 * BasicPitchEngine.pitches)
    }

    deinit { ring.deallocate(); pred.deallocate() }

    /// Audio thread: never blocks or allocates; drops what does not fit.
    func push(left: UnsafePointer<Float>, right: UnsafePointer<Float>?, frames: Int) {
        let w = write.load(ordering: .relaxed)
        let r = read.load(ordering: .acquiring)
        let n = min(frames, Self.capacity - (w - r))
        guard n > 0 else { return }
        let mask = Self.capacity - 1
        if let right {
            for i in 0..<n { ring[(w + i) & mask] = 0.5 * (left[i] + right[i]) }
        } else {
            for i in 0..<n { ring[(w + i) & mask] = left[i] }
        }
        write.store(w + n, ordering: .releasing)
    }
}

/// Model, resampler and inference: everything that is not realtime-safe.
private final class BasicPitchWorker: @unchecked Sendable {
    typealias E = BasicPitchEngine
    private static let chunk = 4096
    /// Samples (22.05 kHz) between model runs: at least `BasicPitchEngine.minRunEvery`, more when the device is
    /// slow, so it uses at most `maxDuty` of one core.
    private static var minRunEvery: Int { E.minRunEvery }
    private static let maxDuty = 0.4

    private let shared: BasicPitchShared
    private var session: OpaquePointer?
    private var converter: AVAudioConverter?
    private var converterRate = 0
    private var inBuf: AVAudioPCMBuffer?
    private var outBuf: AVAudioPCMBuffer?
    private var lastGeneration = -1
    /// The newest 2 s at 22.05 kHz (ring) and how many samples since the last run.
    private var window = [Float](repeating: 0, count: E.windowSamples)
    private var windowWrite = 0
    private var filled = 0
    private var sinceRun = 0
    private var runEvery = BasicPitchWorker.minRunEvery
    private var linear = [Float](repeating: 0, count: E.windowSamples)
    private var notes = [Float](repeating: 0, count: E.frames * E.pitches)

    /// Live: run less often when the device is slow. Inline (tools, tests): a fixed cadence, so results
    /// do not depend on the machine's load.
    private let adaptive: Bool
    init(shared: BasicPitchShared, adaptive: Bool) { self.shared = shared; self.adaptive = adaptive }
    deinit { if let s = session { basicpitch_ort_destroy(s) } }

    func run() {
        while shared.running.load(ordering: .acquiring) {
            let worked = autoreleasepool { step() }
            if !worked { usleep(shared.state.load(ordering: .relaxed) != BasicPitchShared.ready ? 50_000 : 4_000) }
        }
    }

    func step() -> Bool {
        switch shared.state.load(ordering: .acquiring) {
        case BasicPitchShared.wanted:
            shared.state.store(BasicPitchShared.loading, ordering: .relaxed)
            let ok = loadModel()
            lastGeneration = -1
            shared.state.store(ok ? BasicPitchShared.ready : BasicPitchShared.unavailable, ordering: .releasing)
            return ok
        case BasicPitchShared.ready:
            return drain()
        default:
            return false
        }
    }

    private func loadModel() -> Bool {
        guard let url = Self.modelURL() else { return false }
        session = basicpitch_ort_create(url.path)
        return session != nil
    }

    static func modelURL() -> URL? {
        for b in ResourceBundles.all(BasicPitchWorker.self) {
            if let u = b.url(forResource: "nmp", withExtension: "onnx", subdirectory: "BasicPitch") { return u }
            if let u = b.url(forResource: "nmp", withExtension: "onnx") { return u }
        }
        // Tools and tests: the repo's copy.
        let candidates = [
            URL(fileURLWithPath: "Extension/Resources/BasicPitch/nmp.onnx"),
            URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Extension/Resources/BasicPitch/nmp.onnx"),
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func drain() -> Bool {
        let gen = shared.generation.load(ordering: .acquiring)
        let rate = shared.hostRate.load(ordering: .acquiring)
        if gen != lastGeneration || rate != converterRate {
            lastGeneration = gen
            for i in window.indices { window[i] = 0 }
            windowWrite = 0; filled = 0; sinceRun = 0
            if rate != converterRate { makeConverter(rate: rate) }
            converter?.reset()
            shared.read.store(shared.write.load(ordering: .acquiring), ordering: .releasing)
            return true
        }
        guard let converter, let inBuf, let outBuf,
              let src = inBuf.floatChannelData?[0], let dst = outBuf.floatChannelData?[0] else { return false }
        var r = shared.read.load(ordering: .relaxed)
        let w = shared.write.load(ordering: .acquiring)
        if w - r > rate / 2 { r = w - rate / 4 }      // fell behind: keep the chord current
        let n = min(w - r, Self.chunk)
        guard n > 0 else { return false }
        let mask = BasicPitchShared.capacity - 1
        for i in 0..<n { src[i] = shared.ring[(r + i) & mask] }
        shared.read.store(r + n, ordering: .releasing)
        inBuf.frameLength = AVAudioFrameCount(n)
        var fed = false
        var error: NSError?
        outBuf.frameLength = 0
        _ = converter.convert(to: outBuf, error: &error) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return inBuf
        }
        for i in 0..<Int(outBuf.frameLength) {
            window[windowWrite] = dst[i]
            windowWrite = (windowWrite + 1) % E.windowSamples
            filled = min(filled + 1, E.windowSamples)
            sinceRun += 1
            // Runs from 0.25 s of audio on (the rest of the first window is silence), then every `runEvery`.
            if filled >= Int(0.25 * E.sampleRate) && sinceRun >= runEvery {
                sinceRun = 0
                runModel()
            }
        }
        return true
    }

    private func makeConverter(rate: Int) {
        converterRate = rate
        guard let from = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(rate), channels: 1, interleaved: false),
              let to = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: E.sampleRate, channels: 1, interleaved: false),
              let c = AVAudioConverter(from: from, to: to) else { converter = nil; return }
        c.sampleRateConverterQuality = AVAudioQuality.high.rawValue
        converter = c
        inBuf = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: AVAudioFrameCount(Self.chunk))
        let outCap = Int((Double(Self.chunk) * E.sampleRate / Double(rate)).rounded(.up)) + 256
        outBuf = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: AVAudioFrameCount(outCap))
    }

    private func runModel() {
        guard let session else { return }
        for i in 0..<E.windowSamples { linear[i] = window[(windowWrite + i) % E.windowSamples] }
        let t0 = Date()
        let ok = linear.withUnsafeBufferPointer { a in
            notes.withUnsafeMutableBufferPointer { basicpitch_ort_predict(session, a.baseAddress!, $0.baseAddress!) }
        } == 0
        let took = Date().timeIntervalSince(t0)
        if adaptive { runEvery = max(Self.minRunEvery, Int(took / Self.maxDuty * E.sampleRate)) }
        guard ok else { return }
        // The frames `lagFrames` before the end, averaged.
        let next = shared.predSeq.load(ordering: .relaxed) + 1
        let slot = shared.pred + (next & 1) * E.pitches
        let last = E.frames - 1 - E.lagFrames
        let k = max(1, E.averageFrames)
        for p in 0..<E.pitches {
            var s: Float = 0
            for f in (last - k + 1)...last { s += notes[f * E.pitches + p] }
            slot[p] = s / Float(k)
        }
        shared.predSeq.store(next, ordering: .releasing)
    }
}
