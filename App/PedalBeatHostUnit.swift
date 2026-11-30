import AVFoundation
import AudioToolbox

/// PedalBeat Drums wrapped as an effect, in this app's process only, so the standalone host can feed
/// its Side Chain. AVAudioEngine refuses any audio into an instrument node (an upstream connection
/// throws at start), but an effect node takes inputs. The wrapper has PedalBeat's buses (Input and
/// Side Chain in, every output) and renders PedalBeat, handing its input pulls to the engine.
/// MIDI, parameters and the editor go to PedalBeat itself (`inner`).
final class PedalBeatHostUnit: AUAudioUnit {
    static let description = AudioComponentDescription(
        componentType: kAudioUnitType_MusicEffect,
        componentSubType: fourCC("pdbh"),
        componentManufacturer: fourCC("PdBt"),
        // Sandbox Safe: a sandboxed app's AVAudioUnit.instantiate finds no other component (-3000).
        componentFlags: AudioComponentFlags.sandboxSafe.rawValue, componentFlagsMask: 0)

    /// The PedalBeat Drums instance being wrapped (AU registration can't pass it to `init`).
    private static var pending: AUAudioUnit?
    private static var registered = false

    /// Wraps `inner` in an AVAudioUnit for the engine (nil if that fails).
    static func instantiate(wrapping inner: AUAudioUnit, completion: @escaping (AVAudioUnit?) -> Void) {
        if !registered {
            AUAudioUnit.registerSubclass(PedalBeatHostUnit.self, as: description,
                                         name: "PedalBeat: PedalBeat Drums (app)", version: 1)
            registered = true
        }
        pending = inner
        AVAudioUnit.instantiate(with: description, options: []) { unit, _ in
            pending = nil
            completion(unit)
        }
    }

    let inner: AUAudioUnit
    private var _inputBusses: AUAudioUnitBusArray!
    private var _outputBusses: AUAudioUnitBusArray!
    private let innerRender: AURenderBlock
    private let pull = PullForwarder()

    /// The engine's pull block of the current render call, for PedalBeat's input pulls.
    private final class PullForwarder {
        var block: AURenderPullInputBlock?
    }

    override init(componentDescription: AudioComponentDescription,
                  options: AudioComponentInstantiationOptions = []) throws {
        guard let inner = Self.pending else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(kAudioUnitErr_FailedInitialization)) }
        self.inner = inner
        // Hosts take the render block before allocating render resources.
        innerRender = inner.renderBlock
        try super.init(componentDescription: componentDescription, options: options)
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        func bus(_ name: String?) throws -> AUAudioUnitBus {
            let b = try AUAudioUnitBus(format: format)
            b.maximumChannelCount = 2
            b.name = name
            return b
        }
        let inputs = inner.inputBusses
        _inputBusses = AUAudioUnitBusArray(audioUnit: self, busType: .input,
                                           busses: try (0..<inputs.count).map { try bus(inputs[$0].name) })
        let outputs = inner.outputBusses
        _outputBusses = AUAudioUnitBusArray(audioUnit: self, busType: .output,
                                            busses: try (0..<outputs.count).map { try bus(outputs[$0].name) })
        maximumFramesToRender = inner.maximumFramesToRender
    }

    override var inputBusses: AUAudioUnitBusArray { _inputBusses }
    override var outputBusses: AUAudioUnitBusArray { _outputBusses }

    override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        inner.maximumFramesToRender = maximumFramesToRender
        for i in 0..<min(_outputBusses.count, inner.outputBusses.count) {
            try inner.outputBusses[i].setFormat(_outputBusses[i].format)
        }
        for i in 0..<min(_inputBusses.count, inner.inputBusses.count) {
            try inner.inputBusses[i].setFormat(_inputBusses[i].format)
        }
        try inner.allocateRenderResources()
    }

    override func deallocateRenderResources() {
        inner.deallocateRenderResources()
        super.deallocateRenderResources()
    }

    override var internalRenderBlock: AUInternalRenderBlock {
        let render = innerRender, pull = pull
        let innerPull: AURenderPullInputBlock = { flags, timestamp, frames, bus, buffers in
            guard let block = pull.block else { return kAudioUnitErr_NoConnection }
            return block(flags, timestamp, frames, bus, buffers)
        }
        return { flags, timestamp, frames, outputBus, buffers, _, pullInput in
            pull.block = pullInput
            return render(flags, timestamp, frames, outputBus, buffers, innerPull)
        }
    }
}
