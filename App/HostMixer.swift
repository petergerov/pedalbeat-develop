import AVFoundation

// The standalone app's mixer (app only; the plug-in in a DAW, AUM or Loopy is unchanged). docs/standalone-mixer.md.
//
//   PedalBeat Main / Percussion / Bass ─┐
//   Audio inputs (guitar, vocals, …) ───┴► sum ► plugins ► pan ► fader ─┬──────────────► Master ► plugins ► fader ► out
//                                                                        └ sends ► Bus sum ► plugins ► fader ┘  (any number of buses)
//
// PedalBeat's outputs are fixed strips: Drums (the kit, output Main), Percussion (tambourine, clap, shaker, maracas)
// and Bass. Audio inputs and buses are strips the user adds, as many as wanted. A source strip sends to any bus with a
// send of its own (added with +); a bus starts as a reverb, a tempo delay or empty.

/// What a strip plays.
enum StripKind: Codable, Equatable {
    /// One of PedalBeat's outputs (by bus name: Main, Percussion, Bass).
    case pedalBeat(String)
    /// Interface input channel(s) (`InputChannels`).
    case audioInput(InputChannels)
    /// A send bus (an effect return): its plugins get what the sources send.
    case bus
    case master
}

/// An instrument that can be split off its group onto a strip of its own (PedalBeat's output of that name).
enum SplitPart: String, CaseIterable, Codable, Identifiable {
    case kick = "Kick", snare = "Snare"
    case shaker = "Shaker", tambourine = "Tambourine", clap = "Clap", maracas = "Maracas"

    var id: String { rawValue }
    /// Its strip's id.
    var channelID: String { "pb." + rawValue.lowercased() }
    /// The group it comes from (PedalBeat's output): "Main" (the drums) or "Percussion".
    var group: String { self == .kick || self == .snare ? "Main" : "Percussion" }
    static let drums: [SplitPart] = [.kick, .snare]
    static let percussion: [SplitPart] = [.shaker, .tambourine, .clap, .maracas]
}

/// A source strip's send to a bus, after its fader.
struct MixerSend: Codable, Equatable, Identifiable {
    /// The bus's strip id.
    var bus: String
    /// 0…1.
    var level: Float = 0.25
    var id: String { bus }
}

/// One strip's controls.
struct StripSettings: Codable, Equatable {
    /// Fader position 0…1: gain = 2·p² (0.707 = 0 dB, 1 = +6 dB, 0 = off).
    var fader: Float = 0.7071
    /// −1 (left) … 1 (right).
    var pan: Float = 0
    var mute = false
    var solo = false

    var gain: Float { 2 * fader * fader }
    /// The fader as dB ("−∞" at the bottom).
    var dBText: String {
        guard gain > 0.0001 else { return "−∞" }
        let db = 20 * log10(gain)
        return abs(db) < 0.05 ? "0.0" : String(format: "%+.1f", db)
    }
}

/// A strip of the mixer.
struct MixerChannel: Codable, Identifiable, Equatable {
    /// Fixed for PedalBeat's strips, the returns and Master; "in.<uuid>" for an audio input.
    var id: String
    var name: String
    var kind: StripKind
    var settings = StripSettings()
    /// A source strip's sends (`MixerSend`), in the order they were added.
    var sends: [MixerSend] = []
    /// A bus's Apple delay follows the song's tempo in these beats (`DelayNote`, off: its own time).
    var delayNote: DelayNote = .off

    /// Plugin slots per strip.
    static let slots = 6

    var isBus: Bool { kind == .bus }
    var isMaster: Bool { kind == .master }
    /// Has sends and solo: PedalBeat's strips and the audio inputs.
    var isSource: Bool {
        switch kind {
        case .pedalBeat, .audioInput: true
        default: false
        }
    }
    var isAudioInput: Bool {
        if case .audioInput = kind { return true }
        return false
    }
    var inputChannels: InputChannels? {
        if case .audioInput(let c) = kind { return c }
        return nil
    }
    var busName: String? {
        if case .pedalBeat(let n) = kind { return n }
        return nil
    }

    var detail: String {
        switch kind {
        case .pedalBeat("Main"): "The kit"
        case .pedalBeat("Percussion"): "Shakers, claps"
        case .pedalBeat("Bass"): "The bass"
        case .pedalBeat(let name): SplitPart(rawValue: name)?.group == "Main" ? "From the kit" : "From percussion"
        case .audioInput(let c): c.name
        case .bus: delayNote == .off ? "Bus" : delayNote.shortName
        case .master: "Output"
        }
    }

    func send(to bus: String) -> MixerSend? { sends.first { $0.bus == bus } }

    static let drumsID = "pb.main", percussionID = "pb.percussion", bassID = "pb.bass"
    static let reverbID = "bus.reverb", delayID = "bus.delay", masterID = "master"
}

/// The Delay return's time, in beats of the song's tempo (`off`: the delay's own time).
enum DelayNote: String, Codable, CaseIterable, Identifiable {
    case off, quarter, dottedEighth, eighth, tripletQuarter, sixteenth

    var id: String { rawValue }
    var name: String {
        switch self {
        case .off: "Free (the delay's own time)"
        case .quarter: "1/4"
        case .dottedEighth: "1/8 dotted"
        case .eighth: "1/8"
        case .tripletQuarter: "1/4 triplet"
        case .sixteenth: "1/16"
        }
    }
    var shortName: String { self == .off ? "Free" : name }
    var beats: Double? {
        switch self {
        case .off: nil
        case .quarter: 1
        case .dottedEighth: 0.75
        case .eighth: 0.5
        case .tripletQuarter: 2.0 / 3
        case .sixteenth: 0.25
        }
    }
}

/// What a new bus starts with.
enum BusTemplate: String, CaseIterable, Identifiable {
    case reverb, delay, empty
    var id: String { rawValue }
    var name: String {
        switch self {
        case .reverb: "Reverb"
        case .delay: "Delay"
        case .empty: "Empty"
        }
    }
    var symbol: String {
        switch self {
        case .reverb: "dot.radiowaves.left.and.right"
        case .delay: "repeat"
        case .empty: "square.dashed"
        }
    }
}

/// The mixer's strips and settings, kept across launches.
struct MixerSettings: Codable, Equatable {
    var channels: [MixerChannel] = MixerSettings.defaultChannels

    static var defaultChannels: [MixerChannel] {
        // A little room on the kit and the percussion from the start; the bass stays dry.
        var drums = MixerChannel(id: MixerChannel.drumsID, name: "Drums", kind: .pedalBeat("Main"))
        drums.sends = [MixerSend(bus: MixerChannel.reverbID, level: 0.12)]
        var perc = MixerChannel(id: MixerChannel.percussionID, name: "Percussion", kind: .pedalBeat("Percussion"))
        perc.sends = [MixerSend(bus: MixerChannel.reverbID, level: 0.2)]
        var delay = MixerChannel(id: MixerChannel.delayID, name: "Delay", kind: .bus)
        delay.delayNote = .dottedEighth
        return [drums, perc,
                MixerChannel(id: MixerChannel.bassID, name: "Bass", kind: .pedalBeat("Bass")),
                MixerChannel(id: MixerChannel.reverbID, name: "Reverb", kind: .bus),
                delay,
                MixerChannel(id: MixerChannel.masterID, name: "Master", kind: .master)]
    }

    /// Display order: PedalBeat (Drums with its split instruments, Percussion with its, Bass), the audio inputs, the
    /// buses, Master.
    var ordered: [MixerChannel] {
        let pb = ["Main", "Kick", "Snare", "Percussion", "Shaker", "Tambourine", "Clap", "Maracas", "Bass"]
        func rank(_ c: MixerChannel) -> Int {
            switch c.kind {
            case .pedalBeat(let name): pb.firstIndex(of: name) ?? pb.count
            case .audioInput: 100
            case .bus: 200
            case .master: 300
            }
        }
        return channels.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    func isSplit(_ part: SplitPart) -> Bool { channel(part.channelID) != nil }

    /// Splits an instrument off its group onto a strip of its own, or puts it back.
    mutating func setSplit(_ part: SplitPart, _ on: Bool) {
        if on, !isSplit(part) {
            channels.append(MixerChannel(id: part.channelID, name: part.rawValue, kind: .pedalBeat(part.rawValue)))
        } else if !on {
            channels.removeAll { $0.id == part.channelID }
        }
    }

    var audioInputs: [MixerChannel] { channels.filter(\.isAudioInput) }
    var buses: [MixerChannel] { channels.filter(\.isBus) }
    var soloActive: Bool { channels.contains { $0.isSource && $0.settings.solo } }

    func channel(_ id: String) -> MixerChannel? { channels.first { $0.id == id } }

    /// A strip is heard: not muted, and not silenced by another strip's solo (buses and Master are solo-safe).
    func isAudible(_ c: MixerChannel) -> Bool {
        !c.settings.mute && !(c.isSource && soloActive && !c.settings.solo)
    }

    /// Adds an audio input strip; returns its id.
    @discardableResult
    mutating func addInput(name: String, channels input: InputChannels) -> String {
        let id = "in." + UUID().uuidString
        channels.append(MixerChannel(id: id, name: name, kind: .audioInput(input)))
        return id
    }

    /// Adds a bus; returns its id.
    @discardableResult
    mutating func addBus(name: String, delayNote: DelayNote = .off) -> String {
        let id = "bus." + UUID().uuidString
        var bus = MixerChannel(id: id, name: name, kind: .bus)
        bus.delayNote = delayNote
        channels.append(bus)
        return id
    }

    /// Removes a bus and every send to it.
    mutating func removeBus(_ id: String) {
        channels.removeAll { $0.id == id && $0.isBus }
        for i in channels.indices { channels[i].sends.removeAll { $0.bus == id } }
    }

    private static let key = "host.mixer.v2"
    static func load() -> MixerSettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              var m = try? JSONDecoder().decode(MixerSettings.self, from: data) else { return MixerSettings() }
        // Fixed strips a newer version added.
        for c in defaultChannels where m.channel(c.id) == nil { m.channels.append(c) }
        return m
    }
    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

/// A strip's engine nodes: `sum` (its source, the sends into a return, or the strips into Master; converts an
/// interface's rate), the inserts, `input` (pan, into `output`) and `output` (fader; for a source strip it also
/// feeds the sends, each at its own level).
final class StripNodes {
    let sum = AVAudioMixerNode()
    let input = AVAudioMixerNode()
    let output = AVAudioMixerNode()
    var all: [AVAudioNode] { [sum, input, output] }
    /// For each send: the input bus of that bus strip's `sum` this strip's output reaches (set with the graph).
    var sendBuses: [String: AVAudioNodeBus] = [:]
}

/// Apple's built-in effects a reverb or delay bus starts with: AUReverb2 and AUDelay (both on macOS and iOS).
enum DefaultReturnEffect {
    static func component(for template: BusTemplate) -> AVAudioUnitComponent? {
        let sub: String
        switch template {
        case .reverb: sub = "rvb2"
        case .delay: sub = "dely"
        case .empty: return nil
        }
        let desc = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: fourCC(sub),
                                             componentManufacturer: kAudioUnitManufacturer_Apple,
                                             componentFlags: 0, componentFlagsMask: 0)
        return AVAudioUnitComponentManager.shared().components(matching: desc).first
    }

    /// A bus plays only the effect: Apple's reverb and delay 100 % wet (the dry sound is already in Master).
    static func prepare(_ au: AUAudioUnit) {
        let d = au.componentDescription
        guard d.componentManufacturer == kAudioUnitManufacturer_Apple, let tree = au.parameterTree else { return }
        func set(_ address: AudioUnitParameterID, _ value: AUValue) {
            tree.parameter(withAddress: AUParameterAddress(address))?.value = value
        }
        if d.componentSubType == fourCC("rvb2") {
            set(kReverb2Param_DryWetMix, 100)
            set(kReverb2Param_DecayTimeAt0Hz, 1.6)
            set(kReverb2Param_DecayTimeAtNyquist, 0.9)
        } else if d.componentSubType == fourCC("dely") {
            set(kDelayParam_WetDryMix, 100)
            set(kDelayParam_Feedback, 30)
            set(kDelayParam_LopassCutoff, 6000)
        }
    }

    /// Apple's delay: its time follows the song's tempo (`DelayNote`).
    static func isAppleDelay(_ au: AUAudioUnit) -> Bool {
        au.componentDescription.componentManufacturer == kAudioUnitManufacturer_Apple
            && au.componentDescription.componentSubType == fourCC("dely")
    }
}
