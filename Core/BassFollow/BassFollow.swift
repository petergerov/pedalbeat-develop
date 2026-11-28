import Foundation

/// Bass Follow (beta): transposes the written bass line to the chords played live, from MIDI
/// chord notes (any channel but 10) or guitar audio on the AU input.
///
/// The one type the rest of PedalBeat talks to: `ChordFollower`, `ChordDetector`, the chord
/// models and Solitito stay behind it. The engine feeds it audio, MIDI and its settings; the
/// sequencer asks it for the transposition and applies pending chords on the beat.
final class BassFollow: @unchecked Sendable {
    /// Internal parts. Only the engine tests and tools (RenderTest, ChordProbe) reach in here;
    /// everything else goes through the methods below.
    let follower = ChordFollower()
    let detector = ChordDetector()
    private let on = AtomicInt(0)
    // Root learning: the UI arms it, the next note (MIDI) or ~¼ s of steady sound (audio) gives the root.
    private let learnArmed = AtomicInt(0)
    private let learnedRoot = AtomicInt(-1)
    private var learnFrames = 0
    private var learnSampleRate: Double = 44100
    /// A song was loaded (its chords reset the detector): the engine applies the player's root again.
    private let songLoaded = AtomicInt(0)

    // MARK: Settings (any thread)

    var isOn: Bool { on.value != 0 }

    /// Off forgets the held and pending chords, so the bass plays as written again.
    func setOn(_ isOn: Bool) {
        on.value = isOn ? 1 : 0
        follower.enabled = isOn
        if !isOn { follower.reset() }
    }

    /// Chord model for guitar audio.
    var timbre: ChordTimbre {
        get { detector.chordTimbre }
        set { detector.chordTimbre = newValue }
    }

    /// When pending chords may become the sounding bass harmony (default: strong beats).
    var commitGrid: ChordCommitGrid {
        get { follower.commitGrid }
        set { follower.commitGrid = newValue }
    }

    func setSampleRate(_ rate: Double) {
        learnSampleRate = rate
        detector.setSampleRate(rate)
    }

    // MARK: Player's root

    /// UI: the next note or chord played sets the player's root (cancelled by calling it again).
    func armRootLearn(_ on: Bool = true) {
        learnFrames = 0
        learnArmed.value = on ? 1 : 0
    }
    /// UI: waiting for the root to be played.
    var isLearningRoot: Bool { learnArmed.value != 0 }

    /// Engine (audio thread): the root just learned, once.
    func takeLearnedRoot() -> Int? {
        let r = learnedRoot.value
        guard r >= 0 else { return nil }
        learnedRoot.value = -1
        return r
    }

    /// Engine (audio thread): true once after a song was loaded.
    func takeSongLoaded() -> Bool {
        guard songLoaded.value != 0 else { return false }
        songLoaded.value = 0
        return true
    }

    /// The root the player plays the song in (pitch class), nil = learned from the chords played.
    func setPlayedRoot(_ pc: Int?) {
        detector.setFixedShift(pc.map { $0 - follower.songRoot })
    }

    /// Semitones the player is above the song's written key (set, or learned), for the UI.
    var playedShift: Int { detector.publishedSongShift }

    private func learn(_ pc: Int) {
        learnedRoot.value = ((pc % 12) + 12) % 12
        learnArmed.value = 0
    }

    // MARK: Input (audio thread)

    /// Guitar audio. Always updates the input meter; when on, a detected chord becomes pending.
    func feedAudio(left: UnsafePointer<Float>, right: UnsafePointer<Float>?, frames: Int) {
        detector.songRoot = follower.songRoot
        let chord = detector.process(left: left, right: right, frames: frames)
        if learnArmed.value != 0 {
            // ~¼ s of steady sound, then the root it plays.
            if detector.inputLevel > 0.03, let pc = detector.currentRootEstimate {
                learnFrames += frames
                if Double(learnFrames) >= 0.25 * learnSampleRate { learn(pc) }
            } else {
                learnFrames = 0
            }
        }
        guard isOn, let chord else { return }
        // Solitito reports ~once per 0.1 s; chroma path ~once per 23 ms hop. With the song's chord
        // profile, a chord the song plays a lot needs one confirmation less (and may change on any
        // beat under Strong Beats), one the song never plays one more.
        var confirm = detector.isSolititoActive ? 2 : 4
        let weight = detector.songWeight(chord)
        if let w = weight { if w >= 0.25 { confirm -= 1 } else if w < 0.02 { confirm += 1 } }
        follower.slowConfirmCount = max(1, confirm)
        follower.setLiveChord(chord, inSong: (weight ?? 0) >= 0.25)
    }

    /// A MIDI note message (status without channel, note, velocity). Returns true when it was
    /// taken as a chord note, i.e. Bass Follow is on and it is not on the drum channel.
    func takeMIDINote(command: UInt8, channel: UInt8, note: UInt8, velocity: UInt8) -> Bool {
        guard isOn, channel != 9 else { return false }
        if command == 0x90 && velocity > 0 && learnArmed.value != 0 { learn(Int(note)); return true }
        if command == 0x90 && velocity > 0 { follower.noteOn(note); return true }
        if command == 0x80 || (command == 0x90 && velocity == 0) { follower.noteOff(note); return true }
        return false
    }

    // MARK: Status (UI)

    /// Guitar input level 0…1.
    var inputLevel: Float { detector.inputLevel }
    /// The chord the bass follows (e.g. "Am"), or "—".
    var chordName: String { follower.displayName }

    // MARK: Sequencer (audio thread)

    /// Pitch class the song's bass line is written in.
    func setSongRoot(_ root: Int) {
        follower.songRoot = root
        detector.songRoot = root
    }

    /// The song's chord profile (`SongData.chordProfile`; empty = none). Audio thread, no allocation.
    func setSongChords(_ profile: UnsafeBufferPointer<Float>) {
        detector.setSongChords(profile)
        songLoaded.value = 1
    }

    /// True while chords should be applied on beat lines.
    var followsBeats: Bool { follower.enabled }

    /// Applies the pending chord on an allowed beat, or immediately when `force` (playback start).
    func applyOnBeat(beatInBar: Int = 0, beatsPerBar: Int = 4, force: Bool = false) {
        follower.applyQuantized(beatInBar: beatInBar, beatsPerBar: beatsPerBar, force: force)
    }

    /// A written bass note moved to the current chord, in its scale (`BassScale`).
    func transposed(_ note: UInt8, scale: BassScale = .unknown) -> UInt8 { follower.followed(note, scale: scale) }
}
