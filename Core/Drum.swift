import Foundation

/// The drum voices of the built-in kit. `brushSweep` is a sustained brush stir
/// that lasts until the next sweep (or two beats) — see `Sampler`.
public enum Drum: Int, CaseIterable, Sendable {
    case kick = 0, snare, rim, clap, hatClosed, hatPedal, hatOpen, ride, rideBell, crash,
         tomHigh, tomMid, tomLow, cowbell, shaker, tambourine, brushSweep,
         /// Appended last so stored patterns keep their voice numbers.
         maracas

    public static let count = 18

    /// General MIDI percussion note used for MIDI output.
    public var gmNote: UInt8 {
        switch self {
        case .kick: 36
        case .snare: 38
        case .rim: 37
        case .clap: 39
        case .hatClosed: 42
        case .hatPedal: 44
        case .hatOpen: 46
        case .ride: 51
        case .rideBell: 53
        case .crash: 49
        case .tomHigh: 48
        case .tomMid: 45
        case .tomLow: 41
        case .cowbell: 56
        case .shaker: 82
        case .tambourine: 54
        case .brushSweep: 88   // no GM equivalent; dedicated note, same for MIDI in and out
        case .maracas: 70
        }
    }

    public var displayName: String {
        switch self {
        case .kick: "Kick"
        case .snare: "Snare"
        case .rim: "Side Stick"
        case .clap: "Clap"
        case .hatClosed: "Hi-Hat Closed"
        case .hatPedal: "Hi-Hat Pedal"
        case .hatOpen: "Hi-Hat Open"
        case .ride: "Ride"
        case .rideBell: "Ride Bell"
        case .crash: "Crash"
        case .tomHigh: "High Tom"
        case .tomMid: "Mid Tom"
        case .tomLow: "Floor Tom"
        case .cowbell: "Cowbell"
        case .shaker: "Shaker"
        case .tambourine: "Tambourine"
        case .brushSweep: "Brush Sweep"
        case .maracas: "Maracas"
        }
    }

    /// Maps an incoming General MIDI percussion note to a kit voice.
    public static func fromGM(_ note: UInt8) -> Drum? {
        switch note {
        case 35, 36: .kick
        case 37, 75, 76, 77: .rim
        case 38, 40: .snare
        case 39: .clap
        case 42: .hatClosed
        case 44: .hatPedal
        case 46: .hatOpen
        case 51, 59: .ride
        case 53: .rideBell
        case 49, 52, 55, 57: .crash
        case 41, 43, 64, 66, 68: .tomLow
        case 45, 47, 62, 63, 65: .tomMid
        case 48, 50, 60, 61, 67: .tomHigh
        case 56: .cowbell
        case 54: .tambourine
        case 69, 82: .shaker      // cabasa, shaker
        case 70: .maracas
        case 88: .brushSweep
        default: nil
        }
    }

    /// Row symbols used by the groove notation in the factory library.
    public static func fromSymbol(_ s: String) -> Drum? {
        switch s {
        case "K": .kick
        case "S": .snare
        case "R": .rim
        case "C": .clap
        case "H": .hatClosed
        case "P": .hatPedal
        case "O": .hatOpen
        case "Y": .ride
        case "B": .rideBell
        case "X": .crash
        case "T1": .tomHigh
        case "T2": .tomMid
        case "T3": .tomLow
        case "W": .cowbell
        case "Z": .shaker
        case "M": .tambourine
        case "SW": .brushSweep
        case "MA": .maracas
        default: nil
        }
    }
}

/// Pulses per quarter note used throughout the sequencer.
public let PPQN = 480

/// PedalBeat's outputs (all stereo): Main (the drums, and every channel not on its own output),
/// Percussion (tambourine, clap, shaker, maracas: the percussion layers' instruments) and Bass; then one output per
/// instrument that can be split off its group (Kick, Snare from the drums; Shaker, Tambourine, Clap, Maracas from
/// the percussion). An instrument on its own output plays only there; else in its group (`route`). Percussion and Bass on
/// their own output (`DrumEngine.ownOutputs`) play only there and leave Main; otherwise only in Main,
/// and their output stays silent. Hosts put plugins on these outputs (nesting AUs inside the AUv3 is
/// not supported).
public enum MixBus: Int, CaseIterable, Sendable {
    case main = 0, percussion, bass
    /// Appended (the first three keep their numbers): single instruments split off their group.
    case kick, snare, shaker, tambourine, clap, maracas

    public static let count = MixBus.allCases.count

    public var displayName: String {
        switch self {
        case .main: "Main"
        case .percussion: "Percussion"
        case .bass: "Bass"
        case .kick: "Kick"
        case .snare: "Snare"
        case .shaker: "Shaker"
        case .tambourine: "Tambourine"
        case .clap: "Clap"
        case .maracas: "Maracas"
        }
    }

    /// The single instrument's output a drum can be split onto (nil: it stays with its group).
    public static func instrument(_ drum: Drum) -> MixBus? {
        switch drum {
        case .kick: .kick
        case .snare, .rim: .snare
        case .shaker: .shaker
        case .tambourine: .tambourine
        case .clap: .clap
        case .maracas: .maracas
        default: nil
        }
    }

    /// The output a voice of drum `index` plays on (`ownMask`: bit n = `MixBus` n on its own output): its own
    /// instrument's output if that is on, else its group's (Percussion) if that is on, else Main (0).
    public static func route(_ index: Int, ownMask: Int, busCount: Int) -> Int {
        let drum = Drum(rawValue: index) ?? .kick
        if let b = instrument(drum)?.rawValue, b < busCount, (ownMask >> b) & 1 == 1 { return b }
        let g = forDrum(drum).rawValue
        return g > 0 && g < busCount && (ownMask >> g) & 1 == 1 ? g : 0
    }

    public static func forDrum(_ drum: Drum) -> MixBus {
        switch drum {
        case .shaker, .tambourine, .maracas, .clap: .percussion
        default: .main
        }
    }

    /// The mixer's group for a drum strip (Kick, Snare, Hats, Toms, Cymbals, Perc).
    public static func group(_ drum: Drum) -> String {
        switch drum {
        case .kick: "Kick"
        case .snare, .rim, .clap: "Snare"
        case .hatClosed, .hatPedal, .hatOpen: "Hats"
        case .tomHigh, .tomMid, .tomLow: "Toms"
        case .ride, .rideBell, .crash: "Cymbals"
        case .shaker, .cowbell, .tambourine, .brushSweep, .maracas: "Perc"
        }
    }

    public static func forDrumIndex(_ index: Int) -> MixBus {
        MixBus.forDrum(Drum(rawValue: index) ?? .kick)
    }
}
