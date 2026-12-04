import AVFoundation
import AudioToolbox

/// Splits the audio interface's input channels onto separate stereo outputs, in this app's process only: one output
/// per audio input strip (guitar, vocals, …) and one for Bass Follow's Side Chain. AVAudioEngine's input node gives
/// all the interface's channels at once and a channel map applies to every connection, so it can't feed strips on
/// different channels; this unit can. Each output takes one channel (on both sides) or a pair (`route`).
///
/// The engine renders the outputs one after another for the same time stamp: the first one pulls the input into
/// the unit's buffers, every one copies its channels from there.
final class HostInputSplitter: AUAudioUnit {
    static let description = AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: fourCC("pbsp"),
        componentManufacturer: fourCC("PdBt"),
        componentFlags: AudioComponentFlags.sandboxSafe.rawValue, componentFlagsMask: 0)
    /// Output 0 is the Side Chain, outputs 1… the input strips.
    static let outputCount = 17
    static let maxInputChannels = 64
    private static var registered = false

    static func instantiate(completion: @escaping (AVAudioUnit?) -> Void) {
        if !registered {
            AUAudioUnit.registerSubclass(HostInputSplitter.self, as: description,
                                         name: "PedalBeat: Input Splitter (app)", version: 1)
            registered = true
        }
        AVAudioUnit.instantiate(with: description, options: []) { unit, _ in completion(unit) }
    }

    /// The render thread's state (a class, so the render block holds it without the unit).
    private final class State {
        /// Per output: first channel (−1: silent) and whether it takes a pair, as [first, stereo] Int32 pairs.
        let route = UnsafeMutablePointer<Int32>.allocate(capacity: HostInputSplitter.outputCount * 2)
        var samples: UnsafeMutablePointer<Float>?
        /// Silence for an output whose host gave no buffer of its own.
        var zeros: UnsafeMutablePointer<Float>?
        var list: UnsafeMutableAudioBufferListPointer?
        var channels = 0
        var maxFrames = 0
        var lastSampleTime: Float64 = -1
        var pulled: OSStatus = noErr
        var failures = 0

        init() { route.initialize(repeating: -1, count: HostInputSplitter.outputCount * 2) }
        deinit { route.deallocate(); free() }

        func free() {
            samples?.deallocate(); samples = nil
            zeros?.deallocate(); zeros = nil
            if let l = list { l.unsafeMutablePointer.deallocate() }
            list = nil
        }
    }

    private let state = State()
    private var _inputBusses: AUAudioUnitBusArray!
    private var _outputBusses: AUAudioUnitBusArray!

    override init(componentDescription: AudioComponentDescription,
                  options: AudioComponentInstantiationOptions = []) throws {
        try super.init(componentDescription: componentDescription, options: options)
        let stereo = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        let input = try AUAudioUnitBus(format: stereo)
        input.maximumChannelCount = AUAudioChannelCount(Self.maxInputChannels)
        input.name = "Interface"
        _inputBusses = AUAudioUnitBusArray(audioUnit: self, busType: .input, busses: [input])
        _outputBusses = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: try (0..<Self.outputCount).map { i in
            let b = try AUAudioUnitBus(format: stereo)
            b.maximumChannelCount = 2
            b.name = i == 0 ? "Side Chain" : "Input \(i)"
            return b
        })
        maximumFramesToRender = 4096
    }

    override var inputBusses: AUAudioUnitBusArray { _inputBusses }
    override var outputBusses: AUAudioUnitBusArray { _outputBusses }

    /// Sets which interface channels `output` carries (nil: silence). Main thread; takes effect at once.
    func route(output: Int, to channels: InputChannels?) {
        guard output >= 0, output < Self.outputCount else { return }
        state.route[output * 2] = Int32(channels?.first ?? -1)
        state.route[output * 2 + 1] = channels?.stereo == true ? 1 : 0
    }

    func clearRoutes() { for i in 0..<Self.outputCount { route(output: i, to: nil) } }


    override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        state.free()
        let channels = Int(_inputBusses[0].format.channelCount)
        let frames = Int(maximumFramesToRender)
        state.channels = channels
        state.maxFrames = frames
        let samples = UnsafeMutablePointer<Float>.allocate(capacity: max(channels, 1) * frames)
        samples.initialize(repeating: 0, count: max(channels, 1) * frames)
        state.samples = samples
        let zeros = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        zeros.initialize(repeating: 0, count: frames)
        state.zeros = zeros
        state.list = AudioBufferList.allocate(maximumBuffers: max(channels, 1))
        state.lastSampleTime = -1
    }

    override func deallocateRenderResources() {
        state.free()
        super.deallocateRenderResources()
    }

    override var internalRenderBlock: AUInternalRenderBlock {
        let state = state
        return { flags, timestamp, frameCount, outputBus, outputData, _, pullInput in
            let frames = Int(frameCount)
            guard let samples = state.samples, let zeros = state.zeros, let list = state.list, frames <= state.maxFrames else {
                state.failures &+= 1
                return kAudioUnitErr_TooManyFramesToProcess
            }
            let channels = state.channels
            // First output of this cycle: pull the interface's channels into the unit's buffers.
            if timestamp.pointee.mSampleTime != state.lastSampleTime {
                state.lastSampleTime = timestamp.pointee.mSampleTime
                for c in 0..<channels {
                    list[c] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(frames * 4),
                                          mData: UnsafeMutableRawPointer(samples + c * state.maxFrames))
                }
                list.unsafeMutablePointer.pointee.mNumberBuffers = UInt32(channels)
                var pullFlags = AudioUnitRenderActionFlags()
                state.pulled = pullInput?(&pullFlags, timestamp, frameCount, 0, list.unsafeMutablePointer)
                    ?? kAudioUnitErr_NoConnection
            }
            let out = UnsafeMutableAudioBufferListPointer(outputData)
            let first = Int(state.route[Int(outputBus) * 2]), stereo = state.route[Int(outputBus) * 2 + 1] == 1
            for ch in 0..<out.count {
                let src = first < 0 ? -1 : first + (stereo ? min(ch, 1) : 0)
                let bytes = UInt32(frames * 4)
                if state.pulled == noErr, src >= 0, src < channels {
                    let from = samples + src * state.maxFrames
                    if let d = out[ch].mData { memcpy(d, from, Int(bytes)) } else { out[ch].mData = UnsafeMutableRawPointer(from) }
                } else if let d = out[ch].mData {
                    memset(d, 0, Int(bytes))
                } else {
                    out[ch].mData = UnsafeMutableRawPointer(zeros)
                }
                out[ch].mDataByteSize = bytes
            }
            _ = flags
            return noErr
        }
    }
}
