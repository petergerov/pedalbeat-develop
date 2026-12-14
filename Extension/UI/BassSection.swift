import SwiftUI

// MARK: - State

/// The bass track's settings as the UI shows them: master switch, level, mute, tone, and Bass
/// Follow (beta). Mirrors the AU parameters; `send` writes a change back to the parameter tree.
@MainActor
@Observable
final class BassControls {
    private(set) var isOn = false
    private(set) var volume: Double = 0.8
    private(set) var muted = false
    /// The bass sound (`DrumEngine.bassKitIndex`): a synth character, or from `BassKit.count` on a sampled kit.
    private(set) var kitIndex = BassKit.electricJazz.rawValue
    /// The sampled bass kits by index (set from the kit list).
    var sampledKits: [(index: Int, name: String)] = []
    var kitName: String {
        BassKit(rawValue: kitIndex)?.name ?? sampledKits.first { $0.index == kitIndex }?.name ?? "Sampled Bass"
    }
    private(set) var follow = false
    /// Bass Follow player's root: 0 = Auto, 1…12 = C…B (`ParamAddress.followKey`).
    private(set) var followKey = 0
    /// Bass Follow changes the bass on the beats the song's chord chart predicts.
    private(set) var predict = true
    /// Bass Follow's Chord Check: also listens for the chart's expected chords (`ChordVerifier`).
    private(set) var chordCheck = false
    /// The bass line: Auto, Simple or Advanced (`BassLineChoice`), per song.
    private(set) var bassLine = BassLineChoice.auto
    /// When a chord heard becomes the bass's: at once (Instant) or on the beat (`ChordCommitGrid`).
    private(set) var timing = ChordCommitGrid.instant

    /// Writes a parameter (set by the view model once it can observe the tree).
    @ObservationIgnored var send: (ParamAddress, Double) -> Void = { _, _ in }

    func pull(from engine: DrumEngine) {
        isOn = engine.parameter(.bassOn) >= 0.5
        volume = Double(engine.parameter(.bassVolume))
        muted = engine.parameter(.bassMute) >= 0.5
        kitIndex = Int(engine.parameter(.bassKit).rounded())
        follow = engine.parameter(.bassFollow) >= 0.5
        followKey = Int(engine.parameter(.followKey))
        predict = engine.parameter(.followPredict) >= 0.5
        chordCheck = engine.parameter(.followChordCheck) >= 0.5
        bassLine = BassLineChoice(rawValue: Int(engine.parameter(.bassLine))) ?? .auto
        timing = ChordCommitGrid(rawValue: Int(engine.parameter(.chordCommitGrid).rounded())) ?? .instant
    }

    func setBassLine(_ c: BassLineChoice) {
        bassLine = c
        send(.bassLine, Double(c.rawValue))
    }

    /// The engine brought back another song's choice.
    func noteBassLine(_ c: BassLineChoice) { if bassLine != c { bassLine = c } }

    func setPredict(_ on: Bool) {
        predict = on
        send(.followPredict, on ? 1 : 0)
    }

    func setChordCheck(_ on: Bool) {
        chordCheck = on
        send(.followChordCheck, on ? 1 : 0)
    }

    func setTiming(_ g: ChordCommitGrid) {
        timing = g
        send(.chordCommitGrid, Double(g.rawValue))
    }

    func setFollowKey(_ k: Int) {
        followKey = k
        send(.followKey, Double(k))
    }

    /// The engine changed the root itself (played root learned, another song selected).
    func noteFollowKey(_ k: Int) { if followKey != k { followKey = k } }

    /// Off = drums only. Bass Follow goes off with it (the engine does the same).
    func setOn(_ on: Bool) {
        isOn = on
        send(.bassOn, on ? 1 : 0)
        if !on { follow = false }
    }

    func setVolume(_ v: Double) {
        volume = min(max(v, 0), 1.5)
        send(.bassVolume, volume)
    }

    func setMuted(_ m: Bool) {
        muted = m
        send(.bassMute, m ? 1 : 0)
    }

    /// Mixer fader: shows 0 while muted, and raising it unmutes.
    var faderLevel: Double { muted ? 0 : volume }
    func setFaderLevel(_ v: Double) {
        if muted && v > 0.001 { setMuted(false) }
        setVolume(v)
    }

    func selectKit(_ index: Int) {
        kitIndex = index
        send(.bassKit, Double(index))
    }

    func setFollow(_ on: Bool) {
        follow = on && isOn
        send(.bassFollow, follow ? 1 : 0)
    }

    /// What the bass plays for the song, in one line (under the Bass title).
    /// - Parameters:
    ///   - songHasBass: the selected song has a bass line (nil: no song).
    ///   - simpleLine: the engine plays the Simple line rather than the song's own.
    func summary(songHasBass: Bool?, simpleLine: Bool) -> String {
        guard isOn else { return "Off: drums only, no bass sound or MIDI" }
        if songHasBass == false { return "This song has no bass line" }
        var parts = [simpleLine ? "Simple line" : "Song bass line", kitName,
                     muted ? "Muted (MIDI only)" : "\(Int((volume * 100).rounded()))%"]
        if follow { parts.append(predict ? "Follows your chords, predicting" : "Follows your chords") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Section

/// Master bass switch and, unfolded, the controls that apply when the bass is on.
struct BassSection: View {
    let bass: BassControls
    @ObservedObject var model: PedalViewModel
    @AppStorage("bassSectionExpanded") private var expanded = true
    /// The finer controls (bass line, Predict, Chord Check, root, the full input check), folded by default.
    @AppStorage("bassAdvancedShown") private var advanced = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            BassHeader(bass: bass, expanded: $expanded)
            // What plays (the engine picks Simple or the song's line: read it like the Bass Line menu), and on the
            // right, under the help button, which bass plays it.
            HStack(alignment: .center, spacing: 8) {
                // The summary takes what the menu leaves and wraps (on an iPhone it pushed the menu off the screen).
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    SummaryLine(text: bass.summary(songHasBass: model.currentSong?.hasBass,
                                                   simpleLine: model.engine.playsSimpleBass),
                                active: bass.isOn && model.currentSong?.hasBass != false)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if bass.isOn && expanded { BassKitMenu(bass: bass, model: model).fixedSize() }
            }
            if bass.isOn && expanded {
                // At a glance: whether it follows the guitar (the level is in the speaker's mini mixer at the top).
                // The rest under Advanced.
                BassFollowRow(bass: bass)
                if bass.follow {
                    // The input check only when something is missing; once the guitar is heard, one line.
                    FollowStatusLine(model: model)
                }
                AdvancedDisclosure(shown: $advanced)
                if advanced {
                    VStack(alignment: .leading, spacing: 8) {
                        BassLineRow(bass: bass, engine: model.engine)
                        if bass.follow {
                            FollowOptionsRow(bass: bass)
                            FollowTimingRow(bass: bass)
                            // Where the song is (section, its chords in order, the lock state) is in the display
                            // above, under the parts (`SongPositionView`).
                            FollowRootRow(engine: model.engine, bass: bass, selectedSong: model.selectedSong)
                            // The full input check (once the guitar is heard; until then it shows above).
                            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                                if model.followCheck().ready { FollowCheckView(model: model) }
                            }
                        }
                    }
                    .transition(.opacity)
                }
            }
        }
        .font(.caption)
        .toggleStyle(.switch)
        .controlSize(.mini)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panelHi.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct BassHeader: View {
    let bass: BassControls
    @Binding var expanded: Bool

    var body: some View {
        HStack(spacing: 12) {
            // Turned on, the section opens (its controls show).
            Toggle(isOn: Binding(get: { bass.isOn }, set: {
                bass.setOn($0)
                if $0 { withAnimation(.easeInOut(duration: 0.15)) { expanded = true } }
            })) {
                Text("Bass").font(.caption.weight(.bold)).foregroundStyle(Theme.dim)
            }
            .fixedSize()
            .help("Play the bass line with the drums. Off = drums only (no bass audio or MIDI).")
            .accessibilityLabel("Bass")
            Spacer(minLength: 4)
            if bass.isOn {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
                } label: {
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(expanded ? 0 : -90))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                        .touchTarget()
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.dim)
                .help(expanded ? "Fold the bass controls" : "Show the bass controls")
                .accessibilityLabel(expanded ? "Fold the bass controls" : "Show the bass controls")
            }
            CardHelpButton(topic: "Bass") { CardHelpText(help: .bass) }
        }
    }
}

/// Bass Follow: an experimental extra, so it sits in its own row with a Beta mark. Just the switch: Predict and Chord
/// Check are under Advanced (`FollowOptionsRow`).
private struct BassFollowRow: View {
    let bass: BassControls

    var body: some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(get: { bass.follow }, set: { bass.setFollow($0) })) {
                HStack(spacing: 6) {
                    Text("Follows my guitar")
                    BetaBadge()
                }
            }
            .fixedSize()
            .help("Bass Follow (beta): the bass moves to the chords you play, and plays on when you stop. Guitar audio: PedalBeat Drums FX on the guitar channel, or Side Chain to your guitar track. Keyboard chords by MIDI also work (Settings › Keyboard Chords).")
            .accessibilityLabel("Bass follows my guitar, beta")
            Spacer(minLength: 0)
        }
    }
}

/// Advanced: Predict and Chord Check.
private struct FollowOptionsRow: View {
    let bass: BassControls

    var body: some View {
        HStack(spacing: 10) {
            Toggle("Predict", isOn: Binding(get: { bass.predict }, set: { bass.setPredict($0) }))
                .accessibilityLabel("Predict chords")
                .fixedSize()
                .help("Reads the song's chord chart along with your playing: once its predictions come true, the bass changes on the predicted beat itself, without waiting to hear the new chord. A wrong guess is corrected at once. Stop playing and the bass plays on: the part to its end, then again while the drums stay in it; Next Part on the pedal takes it to that part.")
            Toggle("Chord Check", isOn: Binding(get: { bass.chordCheck }, set: { bass.setChordCheck($0) }))
                .accessibilityLabel("Chord Check")
                .fixedSize()
                .help("A second way to listen (to compare): besides recognising any chord, it checks whether the chord the song's chart expects now, or next, sounds, by its tones and their overtones. A next chord heard clearly changes the bass sooner; while the current chord sounds, a misheard one is ignored. Needs a song with chords. After guitarist.tools (MIT).")
            Spacer(minLength: 0)
        }
    }
}

/// Advanced: when a chord heard becomes the bass's. Instant (the default) changes the bass the moment the chord is sure,
/// also in the middle of a note; the others wait for a beat (steadier when single notes or a melody are played).
private struct FollowTimingRow: View {
    let bass: BassControls
    private let choices: [ChordCommitGrid] = [.instant, .everyBeat, .strongBeats, .bar]

    var body: some View {
        HStack(spacing: 8) {
            Text("Bass changes").foregroundStyle(Theme.dim)
            Menu {
                ForEach(choices, id: \.rawValue) { g in
                    Button { bass.setTiming(g) } label: {
                        if g == bass.timing { Label(Self.title(g), systemImage: "checkmark") } else { Text(Self.title(g)) }
                    }
                }
            } label: {
                Text(Self.title(bass.timing)).menuAccessibility("Bass changes", value: Self.title(bass.timing))
            }
            .menuStyle(.button)
            .buttonStyle(PanelButtonStyle())
            .fixedSize()
            .help("When the bass takes a chord you play: Instantly (the fastest: the moment the chord is sure, a note already sounding moves to it), on the next beat, on beats 1 and 3, or on the bar. The later, the steadier when you play single notes or a melody.")
            Spacer(minLength: 0)
        }
    }

    static func title(_ g: ChordCommitGrid) -> String {
        switch g {
        case .instant: "Instantly"
        case .everyBeat: "On the beat"
        case .strongBeats: "On beats 1 and 3"
        case .bar: "On the bar"
        }
    }
}

/// Advanced: Simple or the song's bass line.
private struct BassLineRow: View {
    let bass: BassControls
    let engine: DrumEngine

    var body: some View {
        HStack(spacing: 8) {
            Text("Bass line").foregroundStyle(Theme.dim)
            BassLineMenu(bass: bass, engine: engine)
            Spacer(minLength: 0)
        }
    }
}

/// "Advanced ›": shows or folds the finer bass controls.
private struct AdvancedDisclosure: View {
    @Binding var shown: Bool

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) { shown.toggle() }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "chevron.right")
                    .rotationEffect(.degrees(shown ? 90 : 0))
                Text("Advanced")
            }
            .foregroundStyle(Theme.dim)
            .contentShape(Rectangle())
            .touchTarget()
        }
        .buttonStyle(.plain)
        .help(shown ? "Hide the finer bass controls" : "Bass line, Predict, Chord Check, the song's key, the input check")
        .accessibilityLabel(shown ? "Hide advanced bass controls" : "Show advanced bass controls")
    }
}

/// Bass Follow on: one line while the guitar is heard; the input check (what is missing, How to Connect) when not.
private struct FollowStatusLine: View {
    @ObservedObject var model: PedalViewModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            if model.followCheck().ready {
                Label("Hears your guitar", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.lcdText)
                    .font(.caption)
            } else {
                FollowCheckView(model: model)
            }
        }
        LearnedChordsLine(engine: model.engine)
    }
}

/// A song without a chord chart: Bass Follow learns its chords as they are played (`ChordMemory`). Until a progression
/// comes again, "Learning your chords"; then the chord it learned to expect next, in how many beats, and how sure.
private struct LearnedChordsLine: View {
    let engine: DrumEngine

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            if engine.followLearning && engine.status.state != .stopped {
                HStack(spacing: 4) {
                    Image(systemName: "repeat")
                    if let p = engine.followPrediction {
                        Text("Learned → \(p.next)" + (p.inBeats > 0 ? " in \(p.inBeats)" : ""))
                        Text(p.trust >= 50 ? "· likely" : "· guess").foregroundStyle(Theme.dim)
                    } else {
                        Text("Learning your chords").foregroundStyle(Theme.dim)
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(Theme.lcdText.opacity(0.85))
                .lineLimit(1)
                .help("This song has no chord chart, so Bass Follow learns the chords as you play them. When a progression comes again, it expects the next chord and takes it the moment you play it. Likely: its last guesses came true.")
            }
        }
    }
}

struct BetaBadge: View {
    var body: some View {
        Text("BETA")
            .font(.system(size: Theme.small(9), weight: .bold, design: .rounded))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .foregroundStyle(Theme.accent)
            .overlay(Capsule().stroke(Theme.accent.opacity(0.7), lineWidth: 1))
            .help("Experimental: chord detection can be wrong or late, especially with distorted guitar.")
    }
}

/// The bass line of the song: Auto (Advanced when the song brings its chords and has a line of its
/// own, else Simple), Simple or Advanced. Kept per song.
private struct BassLineMenu: View {
    let bass: BassControls
    let engine: DrumEngine

    var body: some View {
        Menu {
            ForEach(BassLineChoice.allCases, id: \.rawValue) { c in
                Button { bass.setBassLine(c) } label: {
                    if c == bass.bassLine { Label(title(c), systemImage: "checkmark") } else { Text(title(c)) }
                }
            }
        } label: {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let simple = engine.playsSimpleBass
                let choice = BassLineChoice(rawValue: Int(engine.parameter(.bassLine))) ?? .auto
                HStack(spacing: 4) {
                    Image(systemName: simple ? "minus" : "waveform.path")
                    Text((simple ? "Simple" : "Song Bass Line") + (choice == .auto ? " (auto)" : "")).lineLimit(1)
                }
                .touchTarget()
                .menuAccessibility("Bass line", value: (simple ? "Simple" : "Song Bass Line") + (choice == .auto ? ", auto" : ""))
                .onChange(of: choice, initial: true) { _, c in bass.noteBassLine(c) }
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .help("Song Bass Line: the song's own bass line (from its original MIDI, or your import), following your chords by scale degree, with the prediction. Simple: a plain line from the groove. Auto plays the song's bass line, except with Bass Follow on for a song without its chords: then Simple. Kept per song.")
    }

    private func title(_ c: BassLineChoice) -> String {
        switch c {
        case .auto: "Auto (the song's bass line; Simple when following a song without its chords)"
        case .simple: "Simple — a plain line from the groove"
        case .advanced: "Song Bass Line — the song's own line"
        }
    }
}

// MARK: - Song chords

/// The song shown: the playing one, else the selected one.
func shownSong(_ engine: DrumEngine, selected: Int) -> Int {
    let status = engine.status
    return status.state != .stopped && status.song >= 0 ? status.song : selected
}


/// The root the player plays the song in: a menu (Auto, or C…B) and Learn (play it once).
private struct FollowRootRow: View {
    let engine: DrumEngine
    let bass: BassControls
    let selectedSong: Int

    var body: some View {
        let info = SongChords(store: engine.store, song: shownSong(engine, selected: selectedSong), shift: 0)
        HStack(spacing: 10) {
            Text("Root").foregroundStyle(Theme.dim)
            Menu {
                Button { set(0) } label: { item("Auto (from the chords you play)", selected: bass.followKey == 0) }
                Divider()
                ForEach(0..<12, id: \.self) { pc in
                    Button { set(pc + 1) } label: { item(name(pc, info), selected: bass.followKey == pc + 1) }
                }
            } label: {
                Text(bass.followKey == 0 ? "Auto" : LiveChord(root: bass.followKey - 1, minor: info?.minorKey ?? false).name)
                    .lineLimit(1)
                    .frame(minWidth: 50, alignment: .leading)
                    .touchTarget()
                    .menuAccessibility("Root", value: bass.followKey == 0 ? "Auto" : LiveChord(root: bass.followKey - 1).name)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            .help("The root you play the song in, kept for the song. Auto learns it from your chords (capo, other key); set it if you know it.")
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let learning = engine.isLearningFollowKey
                Button {
                    engine.learnFollowKey(!learning)
                } label: {
                    Label(learning ? "Play the root…" : "Learn", systemImage: "ear").touchTarget()
                }
                .buttonStyle(.plain)
                .foregroundStyle(learning ? Theme.accent : Theme.lcdText)
                .help("Play the song's root once (a note or the chord, guitar or MIDI): Bass Follow takes the key from it. Click again to cancel.")
            }
            if let info {
                Text("Song key \(info.songKey)").font(.caption2).foregroundStyle(Theme.dim)
            }
            Spacer(minLength: 0)
        }
    }

    /// The key and the semitones from the song's key, e.g. "Am (−2)".
    private func name(_ pc: Int, _ info: SongChords?) -> String {
        guard let info else { return LiveChord(root: pc).name }
        let d = ((pc - info.tonic) % 12 + 12) % 12
        let signed = d > 6 ? d - 12 : d
        let key = LiveChord(root: pc, minor: info.minorKey).name
        return signed == 0 ? "\(key) (song key)" : "\(key) (\(signed > 0 ? "+" : "−")\(abs(signed)))"
    }

    @ViewBuilder private func item(_ title: String, selected: Bool) -> some View {
        if selected { Label(title, systemImage: "checkmark") } else { Text(title) }
    }

    private func set(_ value: Int) {
        engine.learnFollowKey(false)
        bass.setFollowKey(value)   // through the AU parameter: the host and the project see it
    }
}

/// Semitones the player is above the song's written key: the root set for it, else the one learned.
func playerShift(_ engine: DrumEngine, song: Int) -> Int {
    let key = Int(engine.parameter(.followKey))
    guard key > 0, let tonic = SongChords(store: engine.store, song: song, shift: 0)?.tonic else { return engine.followKeyShift }
    return key - 1 - tonic
}

/// A chart chord in the player's key ("–" for none).
func chordName(_ st: ChordStep, shift: Int) -> String {
    guard st.root >= 0 else { return "–" }
    var moved = st
    moved.root = Int8((((Int(st.root) + shift) % 12) + 12) % 12)
    return moved.name
}

/// The chords of each bar of a chart (in order, a chord held on into the next bar shown again there).
func barChords(_ steps: [ChordStep], beatsPerBar: Int, shift: Int) -> [[String]] {
    var beats: [String] = []
    for st in steps { beats += Array(repeating: chordName(st, shift: shift), count: Int(st.beats)) }
    return stride(from: 0, to: beats.count, by: max(1, beatsPerBar)).map { start in
        var bar: [String] = []
        for name in beats[start..<min(start + beatsPerBar, beats.count)] where bar.last != name { bar.append(name) }
        return bar
    }
}

/// The kind of a section: "Verse 2" → "Verse", "Chorus" → "Chorus".
func sectionKind(_ name: String) -> String {
    String(name.split(separator: " ").first ?? Substring(name))
}

/// The shortest run of bars that repeats through all of them (4 bars of a 16-bar verse that plays its
/// progression four times), and how often it plays.
func progressionCycle(_ bars: [[String]]) -> (bars: [[String]], times: Int) {
    guard !bars.isEmpty else { return (bars, 1) }
    for p in 1...bars.count where bars.indices.allSatisfy({ bars[$0] == bars[$0 % p] }) {
        return (Array(bars[0..<p]), (bars.count + p - 1) / p)
    }
    return (bars, 1)
}

/// The chart's next chord and how far the prediction is trusted: "→ F in 2 · locked".
struct PredictionBadge: View {
    let next: String
    let inBeats: Int
    let trust: Int
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "arrow.right")
            Text("\(next) in \(inBeats)")
            Text(trust >= 100 ? "· locked" : trust >= 50 ? "· likely" : "· listening")
                .foregroundStyle(trust >= 100 ? Theme.accent : Theme.dim)
        }
        .font(.caption2.monospacedDigit())
        .foregroundStyle(Theme.lcdText.opacity(0.85))
        .padding(.leading, 6)
        .help("The next chord in the song's chart and in how many beats it comes. Locked: the bass changes on that beat by itself and may walk into it (Bass Ahead); likely / listening: it only helps the chord detection until its predictions come true.")
    }
}

/// Bass Ahead lock state when there is no next-chord badge yet (or beside the song chords): Listening, Locked, or
/// Plays on (locked while you are not playing: the bass plays the song on by itself).
struct FollowLockBadge: View {
    let locked: Bool
    var playsOn = false
    var body: some View {
        Text(playsOn ? "Plays on" : locked ? "Locked" : "Listening")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .foregroundStyle(locked ? Theme.lcd : Theme.dim)
            .background(playsOn ? Theme.lcdText.opacity(0.85) : locked ? Theme.accent.opacity(0.85) : Theme.lcdText.opacity(0.12),
                        in: Capsule())
            .help(playsOn
                  ? "Bass Ahead: you stopped playing — the bass plays the song on by itself: the part to its end, then again while the drums stay in it; Next Part on the pedal moves it on. Play again and it listens."
                  : locked
                  ? "Bass Ahead: the chart is locked — the bass changes on predicted beats and approaches the next chord. Stop playing and it plays on."
                  : "Bass Ahead: still listening — the bass follows what it hears until the chart predictions come true.")
            .accessibilityLabel(playsOn ? "Bass Follow plays on" : locked ? "Bass Follow locked" : "Bass Follow listening")
    }
}

// MARK: - Menus

struct BassKitMenu: View {
    let bass: BassControls
    @ObservedObject var model: PedalViewModel

    var body: some View {
        Menu {
            // Sampled basses (real instruments, with their noises and slides) first; the synth ones after.
            if !bass.sampledKits.isEmpty {
                Section("Installed") {
                    ForEach(bass.sampledKits, id: \.index) { k in item(k.index, k.name) }
                }
            }
            KitDownloadSection(model: model, bass: true)
            // Synthesized basses are off for now (`BassKit.offered`): only while no sampled one is there.
            if BassKit.offered || bass.sampledKits.isEmpty {
                Section("Synthesized") {
                    ForEach(BassKit.allCases, id: \.rawValue) { k in item(k.rawValue, k.name) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "music.note")
                Text(bass.kitName).lineLimit(1)
                if let p = model.downloadProgress(bass: true) {
                    Text("\(Int(p * 100)) %").font(.caption.monospacedDigit()).foregroundStyle(Theme.dim)
                }
            }
            .menuAccessibility("Bass sound", value: bass.kitName)
        }
        .menuStyle(.button)
        .buttonStyle(PanelButtonStyle())
        .frame(maxWidth: 220)
        .help("Bass tone for songs with a bass line: real basses with their string noises, staccato and slides (Get More Basses downloads the others).")
        .task { await model.loadKitCatalog() }
    }

    private func item(_ index: Int, _ name: String) -> some View {
        Button { bass.selectKit(index) } label: {
            if index == bass.kitIndex { Label(name, systemImage: "checkmark") } else { Text(name) }
        }
    }
}

