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
    let detector: ChordDetector
    /// Tests and tools: false skips the prediction (no chart following, no expectations).
    var predictionEnabled = true

    /// `offlineModels`: the model front ends run on the caller's thread (tools, tests).
    init(offlineModels: Bool = false) { detector = ChordDetector(offline: offlineModels) }
    private let on = AtomicInt(0)
    // Root learning: the UI arms it, the next note (MIDI) or ~¼ s of steady sound (audio) gives the root.
    private let learnArmed = AtomicInt(0)
    private let learnedRoot = AtomicInt(-1)
    private var learnFrames = 0
    private var learnSampleRate: Double = 44100
    /// A song was loaded (its chords reset the detector): the engine applies the player's root again.
    private let songLoaded = AtomicInt(0)
    // Prediction (`ChordPredictor`): the part being followed, whether the bass may change on predicted
    // beats, and what the UI shows (next chord in the player's key, beats until it, trust in %).
    let predictor = ChordPredictor()
    /// The chord the chart expects now (player's key; root + 12 × quality, -1 none) and whether the
    /// prediction is sure of the chart (it changes the bass on its own): set on every beat.
    private var expectedNowCode = -1
    private var predictionSure = false
    /// Extra confirmations a heard chord needs while the prediction has a chart but is not sure yet
    /// (tuned with Tools/SongFollowEval).
    nonisolated(unsafe) static var unsureExtraConfirm = 0
    /// Confirmations a heard chord needs in the follower when a model front end (Basic Pitch, Solitito) reports it:
    /// the detector has already confirmed it over its own runs (tuned with Tools/SongFollowEval).
    nonisolated(unsafe) static var frameConfirm = 1
    /// The songs (their forms); set by the engine, which owns both (no reference counting on the audio thread).
    unowned(unsafe) var store: SongStore?
    private var predSong = -1, predPart = -1
    /// The section shown in the UI (song mode): index, bar in it (1-based), its bars; -1 none.
    private let sectionPub = AtomicInt(-1), sectionBarPub = AtomicInt(0), sectionBarsPub = AtomicInt(0)
    /// Where in the chart the playing is (chart beat, -1 = not known), which chart (song form or the part
    /// `chartPartPub`'s progression) and its beats per bar, for the UI's overview.
    private let chartBeatPub = AtomicInt(-1), chartSongPub = AtomicInt(0), chartPartPub = AtomicInt(0), chartBarPub = AtomicInt(4)
    private let predictOn = AtomicInt(1)
    // Chord Check (optional, `checksChords`): listens for the chord the chart has now and the next one (`ChordVerifier`).
    let verifier = ChordVerifier()
    private let chordCheckOn = AtomicInt(0)
    /// The next chord the chart expects within two beats (player's key, as `expectedNowCode`), -1 none.
    private var expectedNextCode = -1
    /// Chord Check: the chart's current chord sounds (a different heard chord is then a slip), and in how many
    /// checks in a row the next chord has sounded.
    private var nowHeld = false
    private var nextHeard = 0
    /// Beats in a row nothing was heard (`onPartBeat`).
    private var silentBeatsHeard = 0
    private let nextPub = AtomicInt(-1), nextInPub = AtomicInt(0), trustPub = AtomicInt(0)
    /// 1 when the prediction is sure (`isPredictionSure`), 2 when it is and the player is silent, so the bass plays
    /// on by itself (`isPlayingOn`); UI / tools read this off the audio thread.
    private let lockPub = AtomicInt(0)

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

    /// When pending chords may become the sounding bass harmony (default: Instant).
    var commitGrid: ChordCommitGrid {
        get { follower.commitGrid }
        set { follower.commitGrid = newValue }
    }

    func setSampleRate(_ rate: Double) {
        learnSampleRate = rate
        detector.setSampleRate(rate)
        verifier.sampleRate = rate
    }

    /// Chord Check on: besides the detector, listen for the chart's expected chords (see `ChordVerifier`).
    var checksChords: Bool {
        get { chordCheckOn.value != 0 }
        set {
            if newValue != checksChords { verifier.reset(); nowHeld = false; nextHeard = 0 }
            chordCheckOn.value = newValue ? 1 : 0
        }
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
        publishHeard()
        if learnArmed.value != 0 {
            // ~¼ s of steady sound, then the root it plays.
            if detector.inputLevel > 0.03, let pc = detector.currentRootEstimate {
                learnFrames += frames
                if Double(learnFrames) >= 0.25 * learnSampleRate { learn(pc) }
            } else {
                learnFrames = 0
            }
        }
        if isOn, checksChords { checkExpectedChords(left: left, right: right, frames: frames) }
        // The detector holds its last chord through silence: while nothing sounds, that chord is no news for the
        // bass (with the autopilot it would pull the bass back to the chord from before the stop).
        guard isOn, let chord, detector.inputLevel > 0.02 else { return }
        // Chord Check: the chart's current chord still sounds, so another heard chord is a slip of the detector.
        if checksChords, nowHeld, expectedNowCode >= 0,
           chord.root != expectedNowCode % 12 || (expectedNowCode / 12 != 2 && (expectedNowCode / 12 == 1) != chord.minor) {
            return
        }
        // Solitito reports ~once per 0.1 s; chroma path ~once per 23 ms hop. With the song's chord
        // profile, a chord the song plays a lot needs one confirmation less (and may change on any
        // beat under Strong Beats), one the song never plays one more.
        var confirm = detector.isFrameModelActive ? Self.frameConfirm : 4
        let weight = detector.songWeight(chord)
        if let w = weight { if w >= 0.25 { confirm -= 1 } else if w < 0.02 { confirm += 1 } }
        // While the prediction is sure of the chart, a chord the chart does not have now needs far more
        // confirmation (a detection slip must not undo a right prediction); a player who really leaves the
        // chart soon makes the prediction unsure, and the detector counts as usual again.
        var offChart = false
        if predictionSure, expectedNowCode >= 0 {
            let q = expectedNowCode / 12
            offChart = expectedNowCode % 12 != chord.root || (q != 2 && (q == 1) != chord.minor)
            if offChart { confirm += 5 }
        } else if predictionEnabled, predictor.length > 0 {
            confirm += Self.unsureExtraConfirm
        }
        follower.slowConfirmCount = max(1, confirm)
        // Instant takes a clear change at once: a clear strum, or the chord the chart has now or next.
        let onChart = Self.matches(chord, expectedNowCode) || Self.matches(chord, expectedNextCode)
        follower.setLiveChord(chord, inSong: (weight ?? 0) >= 0.25 && !offChart,
                              clear: detector.lastLockClear || onChart)
    }

    /// `chord` is the chart's chord `code` (root + 12 × quality: 0 major, 1 minor, 2 either; -1 none).
    private static func matches(_ chord: LiveChord, _ code: Int) -> Bool {
        code >= 0 && code % 12 == chord.root && (code / 12 == 2 || (code / 12 == 1) == chord.minor)
    }

    /// Chord Check (audio thread): every ≈ 43 ms, whether the chart's current chord and its next one sound. The
    /// next one heard twice in a row (and more clearly than the current one) becomes the pending chord at once,
    /// so the bass changes on the next beat it may.
    private func checkExpectedChords(left: UnsafePointer<Float>, right: UnsafePointer<Float>?, frames: Int) {
        guard verifier.push(left: left, right: right, frames: frames) else { return }
        guard expectedNowCode >= 0 || expectedNextCode >= 0 else { nowHeld = false; nextHeard = 0; return }
        verifier.analyse()
        let now = verifier.check(expectedNowCode)
        let next = expectedNextCode >= 0 && expectedNextCode != expectedNowCode ? verifier.check(expectedNextCode) : (present: false, strength: Float(0))
        let nextWins = next.present && !(now.present && now.strength >= next.strength)
        nowHeld = now.present && !nextWins
        nextHeard = nextWins ? nextHeard + 1 : 0
        if nextHeard >= 2 {
            let code = expectedNextCode
            follower.slowConfirmCount = 1
            follower.setLiveChord(LiveChord(root: code % 12, minor: code / 12 == 1, confidence: 0.9), inSong: true)
        }
    }

    /// A MIDI note message (status without channel, note, velocity). Returns true when it was
    /// taken as a chord note, i.e. Bass Follow is on and it is not on the drum channel.
    func takeMIDINote(command: UInt8, channel: UInt8, note: UInt8, velocity: UInt8) -> Bool {
        guard isOn, channel != 9 else { return false }
        if command == 0x90 && velocity > 0 && learnArmed.value != 0 { learn(Int(note)); return true }
        if command == 0x90 && velocity > 0 { follower.noteOn(note); publishHeard(); return true }
        if command == 0x80 || (command == 0x90 && velocity == 0) { follower.noteOff(note); publishHeard(); return true }
        return false
    }

    /// What it hears now, before it reaches the bass (audio thread): the guitar's chord, else the MIDI
    /// chord held. For the input check in the UI.
    private func publishHeard() {
        if detector.inputLevel > 0.02, let c = detector.lockedChord {
            heardPub.value = c.root + (c.minor ? 12 : 0); heardSourcePub.value = 1
        } else if let c = follower.midiChord {
            heardPub.value = c.root + (c.minor ? 12 : 0); heardSourcePub.value = 2
        } else {
            heardPub.value = -1; heardSourcePub.value = 0
        }
    }
    private let heardPub = AtomicInt(-1)
    private let heardSourcePub = AtomicInt(0)

    /// UI: the chord heard now (nil: none) and whether it comes from the guitar (else MIDI).
    var heardChord: (chord: LiveChord, fromGuitar: Bool)? {
        let code = heardPub.value, src = heardSourcePub.value
        guard code >= 0, src > 0 else { return nil }
        return (LiveChord(root: code % 12, minor: code >= 12), src == 1)
    }

    // MARK: Prediction

    /// Whether the bass may change on predicted beats (the prediction always helps the detection).
    var predicts: Bool {
        get { predictOn.value != 0 }
        set { predictOn.value = newValue ? 1 : 0 }
    }

    /// Sequencer (audio thread), at the start of part beat `partBeat` of `part` (0 = the part's first beat);
    /// `songBeat` counts the song's beats since it started. With the song's form the prediction follows
    /// the whole song (counted in song beats); else the part's progression (counted from the part's start).
    func onPartBeat(song: Int, part: Int, beat partBeat: Int, songBeat: Int, beatsPerBar: Int,
                    chords: UnsafeBufferPointer<ChordStep>) {
        guard isOn, predictionEnabled else { return }
        let sections = store?.formCount(song: song) ?? 0
        let beat: Int
        if sections > 0, let store {
            beat = songBeat
            if song != predSong || predPart != -2 {
                predSong = song; predPart = -2          // -2: following the song's form
                predictor.loadForm(sections: sections, beatsPerBar: beatsPerBar) { store.formSection(song: song, $0) }
            }
            // A part started with the pedal points at its sections; the song's own start is its start.
            if partBeat == 0 && songBeat > 0 { predictor.partStarted(part, at: songBeat) } else { predictor.setPart(part) }
        } else {
            beat = partBeat
            if song != predSong || part != predPart {
                predSong = song; predPart = part
                predictor.load(chords, beatsPerBar: beatsPerBar)
            } else if partBeat == 0 {
                predictor.reset()
            }
        }
        guard predictor.length > 0 else {
            expectedNowCode = -1; expectedNextCode = -1; predictionSure = false
            detector.setExpectation(now: -1, next: -1, trust: 0)
            nextPub.value = -1; trustPub.value = 0; lockPub.value = 0
            sectionPub.value = -1; chartBeatPub.value = -1
            return
        }
        chartSongPub.value = predictor.songMode ? 1 : 0
        chartPartPub.value = part
        chartBarPub.value = predictor.beatsPerBar
        let shift = detector.songShift
        // What was heard through the last beat: the guitar's chord, else the MIDI chord held.
        let heard = (detector.inputLevel > 0.02 ? detector.lockedChord : nil) ?? follower.midiChord
        // A bar of silence: the detector forgets its chord, so playing again is heard afresh (not as the old chord,
        // which would contradict the chart and unlock the autopilot).
        if heard == nil {
            silentBeatsHeard += 1
            if silentBeatsHeard == max(beatsPerBar, 1) { detector.forgetChord() }
        } else {
            silentBeatsHeard = 0
        }
        let written = heard.map { LiveChord(root: $0.root - shift, minor: $0.minor) }
        if let c = predictor.beat(beat, heard: written), predictOn.value != 0 {
            follower.commitPredicted(LiveChord(root: c.root + shift, minor: c.minor, confidence: c.confidence))
        }
        func played(_ code: Int16) -> Int16 { code < 0 ? -1 : (code / 12) * 12 + Int16((Int(code % 12) + shift) % 12) }
        let now = predictor.code(at: beat), next = predictor.code(at: beat + 1)
        expectedNowCode = Int(played(now))
        predictionSure = predictor.confident && predictOn.value != 0
        lockPub.value = predictionSure ? (predictor.isSilent && predictor.locked ? 2 : 1) : 0
        detector.setExpectation(now: played(now), next: next != now ? played(next) : -1, trust: predictor.trust)
        // The next change for the UI.
        var ahead = 1
        while ahead < 32 && predictor.code(at: beat + ahead) == now { ahead += 1 }
        let upcoming = predictor.code(at: beat + ahead)
        nextPub.value = upcoming == now ? -1 : Int(played(upcoming))
        nextInPub.value = ahead
        // Chord Check listens for the next chord from two beats before it (a player may come in a little early).
        expectedNextCode = upcoming != now && ahead <= 2 ? Int(played(upcoming)) : -1
        trustPub.value = Int(predictor.trust * 100)
        chartBeatPub.value = predictor.trust > 0 ? predictor.chartBeat(at: beat) : -1
        if let s = predictor.section(at: beat), predictor.trust > 0 {
            sectionPub.value = s.index; sectionBarPub.value = s.bar; sectionBarsPub.value = s.bars
        } else {
            sectionPub.value = -1
        }
    }

    /// UI: where in the chart the playing is: the song's form or the part's progression, the chart beat
    /// (-1 = not known yet) and its beats per bar.
    var chartPosition: (songForm: Bool, part: Int, beat: Int, beatsPerBar: Int) {
        (chartSongPub.value != 0, chartPartPub.value, chartBeatPub.value, chartBarPub.value)
    }

    /// UI: the section of the song's form the player is in (index, bar 1-based, bars), nil when unknown.
    var currentSection: (index: Int, bar: Int, bars: Int)? {
        let i = sectionPub.value
        return i >= 0 ? (i, sectionBarPub.value, sectionBarsPub.value) : nil
    }

    /// UI: the next chord the chart expects (player's key; root + 12 × quality, -1 none), in how many
    /// beats, and the trust (0…100; 100 = the bass changes on predicted beats).
    var predictedNext: (code: Int, inBeats: Int, trust: Int) { (nextPub.value, nextInPub.value, trustPub.value) }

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

    /// Instant (sequencer, audio thread): a chord was applied between beats, once; the notes still sounding move to it.
    func takeChangeBetweenBeats() -> Bool { follower.takeChangeBetweenBeats() }

    /// Applies the pending chord on an allowed beat, or immediately when `force` (playback start).
    func applyOnBeat(beatInBar: Int = 0, beatsPerBar: Int = 4, force: Bool = false) {
        follower.applyQuantized(beatInBar: beatInBar, beatsPerBar: beatsPerBar, force: force)
    }

    /// A bass note moved from the chord it was played over (`BassChord`) to the current chord.
    /// Bass Ahead: when the prediction is sure and this is the last beat before the chart's next
    /// chord, root notes walk chromatically into that chord (approach / walk-in).
    func transposed(_ note: UInt8, chord: BassChord? = nil) -> UInt8 {
        let n = follower.followed(note, chord: chord)
        guard predictionSure, nextInPub.value == 1, nextPub.value >= 0,
              let applied = follower.appliedChord else { return n }
        return Self.approach(n, from: applied.root, toward: nextPub.value % 12)
    }

    /// Chromatic approach from below toward `toward`, only when `note` is the current root — keeps
    /// walking / melodic bass lines intact on non-root degrees.
    static func approach(_ note: UInt8, from currentRoot: Int, toward nextRoot: Int) -> UInt8 {
        let pc = Int(note) % 12
        let cur = ((currentRoot % 12) + 12) % 12
        let next = ((nextRoot % 12) + 12) % 12
        guard pc == cur, next != cur else { return note }
        let approachPc = (next + 11) % 12
        let octave = Int(note) - pc
        var out = octave + approachPc
        if out > Int(note) + 6 { out -= 12 }
        if out < Int(note) - 6 { out += 12 }
        return UInt8(min(127, max(0, out)))
    }

    /// UI / tools: prediction is sure of the chart (bass changes on predicted beats; "Locked").
    var isPredictionSure: Bool { lockPub.value != 0 }

    /// UI / tools: locked and the player silent: the bass plays the song on by itself ("Plays on").
    var isPlayingOn: Bool { lockPub.value == 2 }

    /// UI / tools: the chart chord expected now in the player's key (root + 12 × quality), -1 none.
    /// Audio thread / offline tools only (not atomic).
    var expectedChordNow: Int { expectedNowCode }
}
