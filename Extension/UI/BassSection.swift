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

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            BassHeader(bass: bass, expanded: $expanded)
            // The engine picks Simple or the song's line (Auto, Bass Follow): read it like the Bass Line menu.
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                SummaryLine(text: bass.summary(songHasBass: model.currentSong?.hasBass,
                                               simpleLine: model.engine.playsSimpleBass),
                            active: bass.isOn && model.currentSong?.hasBass != false)
            }
            if bass.isOn && expanded {
                BassLevelRow(bass: bass, model: model)
                BassFollowRow(bass: bass)
                if bass.follow {
                    FollowCheckView(model: model)
                    // `now` makes each tick a new input: with only the (same) engine and song, SwiftUI would
                    // skip the body and the view would stand still.
                    TimelineView(.periodic(from: .now, by: 0.25)) { t in
                        SongChordsView(engine: model.engine, bass: bass, selectedSong: model.selectedSong, now: t.date)
                    }
                    FollowRootRow(engine: model.engine, bass: bass, selectedSong: model.selectedSong)
                    TimelineView(.periodic(from: .now, by: 0.2)) { t in
                        SongMapView(engine: model.engine, selectedSong: model.selectedSong, now: t.date)
                    }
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

private struct BassLevelRow: View {
    let bass: BassControls
    @ObservedObject var model: PedalViewModel
    private var engine: DrumEngine { model.engine }

    var body: some View {
        HStack(spacing: 14) {
            HStack(alignment: .bottom, spacing: 6) {
                LabeledSlider(title: "Level", value: Binding(get: { bass.volume }, set: { bass.setVolume($0) }),
                              range: 0...1.5, format: { bass.muted ? "Muted" : "\(Int($0 * 100))%" })
                    .opacity(bass.muted ? 0.5 : 1)
                Button { bass.setMuted(!bass.muted) } label: {
                    Image(systemName: bass.muted ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 18).touchTarget()
                }
                .buttonStyle(.plain)
                .foregroundStyle(bass.muted ? Theme.accent : Theme.dim)
                .help(bass.muted ? "Unmute the bass" : "Mute the bass (its notes still go out on MIDI)")
                .accessibilityLabel(bass.muted ? "Unmute bass" : "Mute bass")
            }
            .frame(maxWidth: 260)
            .help("Level of the bass line in songs that have one")
            BassKitMenu(bass: bass, model: model)
            BassLineMenu(bass: bass, engine: engine)
            Spacer(minLength: 0)
        }
    }
}

/// Bass Follow: an experimental extra, so it sits in its own row with a Beta mark.
private struct BassFollowRow: View {
    let bass: BassControls

    var body: some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(get: { bass.follow }, set: { bass.setFollow($0) })) {
                HStack(spacing: 6) {
                    Text("Bass Follow")
                    BetaBadge()
                }
            }
            .fixedSize()
            .help("Beta. Transposes the bass to the chords you play. Guitar audio: PedalBeat Drums FX on the guitar channel, or Side Chain to your guitar track. Keyboard chords by MIDI also work (Settings › Keyboard Chords).")
            .accessibilityLabel("Bass Follow, beta")
            Toggle("Predict", isOn: Binding(get: { bass.predict }, set: { bass.setPredict($0) }))
                .accessibilityLabel("Predict chords")
                .fixedSize()
                .opacity(bass.follow ? 1 : 0.45)
                .disabled(!bass.follow)
                .help("Reads the song's chord chart along with your playing: once its predictions come true, the bass changes on the predicted beat itself, without waiting to hear the new chord. A wrong guess is corrected at once.")
            Toggle("Chord Check", isOn: Binding(get: { bass.chordCheck }, set: { bass.setChordCheck($0) }))
                .accessibilityLabel("Chord Check")
                .fixedSize()
                .opacity(bass.follow ? 1 : 0.45)
                .disabled(!bass.follow)
                .help("A second way to listen (to compare): besides recognising any chord, it checks whether the chord the song's chart expects now, or next, sounds, by its tones and their overtones. A next chord heard clearly changes the bass sooner; while the current chord sounds, a misheard one is ignored. Needs a song with chords. After guitarist.tools (MIT).")
            Spacer(minLength: 0)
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
private func shownSong(_ engine: DrumEngine, selected: Int) -> Int {
    let status = engine.status
    return status.state != .stopped && status.song >= 0 ? status.song : selected
}

/// The song's chords in the player's key, the one heard now lit (refreshed by its TimelineView).
private struct SongChordsView: View {
    let engine: DrumEngine
    let bass: BassControls
    let selectedSong: Int
    /// The timeline's tick: refreshes the view.
    let now: Date

    var body: some View {
        let status = engine.status
        let song = shownSong(engine, selected: selectedSong)
        let key = Int(engine.parameter(.followKey))          // 0 = Auto, 1…12 = C…B
        let base = SongChords(store: engine.store, song: song, shift: 0)
        let shift = key > 0 ? (key - 1) - (base?.tonic ?? 0) : engine.followKeyShift
        let info = SongChords(store: engine.store, song: song, shift: shift)
        HStack(spacing: 6) {
            Text("Song chords").foregroundStyle(Theme.dim)
            if let info, !info.chords.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        let next = status.state != .stopped ? engine.followPrediction : nil
                        if status.state != .stopped && status.bassFollow {
                            FollowLockBadge(locked: status.followLocked)
                        }
                        ForEach(info.chords, id: \.self) { name in
                            ChordChip(name: name, lit: status.bassFollow && status.followChord == name,
                                      next: next.map { name == $0.next || name + "5" == $0.next } ?? false)
                        }
                        Text("in \(info.playedKey)").font(.caption2).foregroundStyle(Theme.dim).padding(.leading, 4)
                        if let next {
                            PredictionBadge(next: next.next, inBeats: next.inBeats, trust: next.trust)
                        }
                    }
                }
            } else {
                HStack(spacing: 6) {
                    if status.state != .stopped && status.bassFollow {
                        FollowLockBadge(locked: status.followLocked)
                    }
                    Text("None for this song: Bass Follow listens for any chord")
                        .font(.caption2).foregroundStyle(Theme.dim)
                }
            }
            Spacer(minLength: 0)
        }
        .help("The chords of the song (from its original MIDI, most played first), in the key you play. Bass Follow prefers them; the one it hears now is lit.")
        .onChange(of: key, initial: true) { _, k in bass.noteFollowKey(k) }
    }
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
private func playerShift(_ engine: DrumEngine, song: Int) -> Int {
    let key = Int(engine.parameter(.followKey))
    guard key > 0, let tonic = SongChords(store: engine.store, song: song, shift: 0)?.tonic else { return engine.followKeyShift }
    return key - 1 - tonic
}

/// A chart chord in the player's key ("–" for none).
private func chordName(_ st: ChordStep, shift: Int) -> String {
    guard st.root >= 0 else { return "–" }
    var moved = st
    moved.root = Int8((((Int(st.root) + shift) % 12) + 12) % 12)
    return moved.name
}

/// The chords of each bar of a chart (in order, a chord held on into the next bar shown again there).
private func barChords(_ steps: [ChordStep], beatsPerBar: Int, shift: Int) -> [[String]] {
    var beats: [String] = []
    for st in steps { beats += Array(repeating: chordName(st, shift: shift), count: Int(st.beats)) }
    return stride(from: 0, to: beats.count, by: max(1, beatsPerBar)).map { start in
        var bar: [String] = []
        for name in beats[start..<min(start + beatsPerBar, beats.count)] where bar.last != name { bar.append(name) }
        return bar
    }
}

/// The kind of a section: "Verse 2" → "Verse", "Chorus" → "Chorus".
private func sectionKind(_ name: String) -> String {
    String(name.split(separator: " ").first ?? Substring(name))
}

/// The shortest run of bars that repeats through all of them (4 bars of a 16-bar verse that plays its
/// progression four times), and how often it plays.
private func progressionCycle(_ bars: [[String]]) -> (bars: [[String]], times: Int) {
    guard !bars.isEmpty else { return (bars, 1) }
    for p in 1...bars.count where bars.indices.allSatisfy({ bars[$0] == bars[$0 % p] }) {
        return (Array(bars[0..<p]), (bars.count + p - 1) / p)
    }
    return (bars, 1)
}

/// Bass Follow's map of the song: the kinds of sections it has (Intro, Verse, Chorus …, each once, in the
/// order they first come), the one being played lit; below, the chord progression of that section (one
/// round of it), the bar being played and the chord sounding lit. While the position is not known yet:
/// the progression of the part being played, the chord sounding lit wherever it is.
private struct SongMapView: View {
    let engine: DrumEngine
    let selectedSong: Int
    /// The timeline's tick: refreshes the view.
    let now: Date

    var body: some View {
        let status = engine.status
        let song = shownSong(engine, selected: selectedSong)
        let pos = engine.followChartPosition
        let known = status.state != .stopped && status.bassFollow && pos.beat >= 0
        let heard = status.bassFollow && status.state != .stopped ? status.followChord : ""
        let sounding = heard == "—" ? "" : heard
        let shift = playerShift(engine, song: song)
        let bpb = max(1, pos.beatsPerBar)
        let form = engine.songForm(song)
        let part = status.state != .stopped ? max(status.part, 0) : 0
        VStack(alignment: .leading, spacing: 6) {
            let starts = form.reduce(into: [0]) { $0.append($0.last! + $1.beats) }
            let current = known && pos.songForm ? form.indices.last { starts[$0] <= pos.beat } : nil
            if !form.isEmpty {
                SectionKindStrip(form: form, current: current.map { sectionKind(form[$0].name) })
            }
            if let i = current {
                let cycle = progressionCycle(barChords(form[i].chords, beatsPerBar: bpb, shift: shift))
                let bar = (pos.beat - starts[i]) / bpb
                BarGrid(title: sectionKind(form[i].name), bars: cycle.bars, times: cycle.times,
                        current: bar % max(cycle.bars.count, 1), sounding: sounding)
            } else {
                let steps = Array(engine.store.partChords(song: song, part: part))
                if !steps.isEmpty {
                    let cycle = progressionCycle(barChords(steps, beatsPerBar: bpb, shift: shift))
                    let bar = known && !pos.songForm ? (pos.beat / bpb) % max(cycle.bars.count, 1) : nil
                    BarGrid(title: "Part \(Character(UnicodeScalar(65 + part)!))", bars: cycle.bars,
                            times: cycle.times, current: bar, sounding: sounding)
                }
            }
        }
    }
}

/// The kinds of sections of the song, each once: Intro · Verse · Chorus · Bridge · Instrumental · Outro.
private struct SectionKindStrip: View {
    let kinds: [(name: String, part: Int, count: Int)]
    let current: String?

    init(form: [SongSection], current: String?) {
        var kinds: [(name: String, part: Int, count: Int)] = []
        for s in form {
            let k = sectionKind(s.name)
            if let i = kinds.firstIndex(where: { $0.name == k }) { kinds[i].count += 1 }
            else { kinds.append((k, s.part, 1)) }
        }
        self.kinds = kinds
        self.current = current
    }

    var body: some View {
        HStack(spacing: 3) {
            ForEach(kinds.indices, id: \.self) { i in
                let lit = kinds[i].name == current
                Text(kinds[i].name)
                    .font(.caption2.weight(lit ? .bold : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(lit ? Theme.lcd : Theme.lcdText.opacity(0.85))
                    .background(lit ? Theme.accent : Theme.lcdText.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                    .help("\(kinds[i].name): \(kinds[i].count)× in the song")
            }
        }
    }
}

/// One round of a progression in bars with their chords; the bar being played lit, the chord sounding
/// marked (in the bar being played, or anywhere while the position is not known).
private struct BarGrid: View {
    let title: String
    let bars: [[String]]
    let times: Int
    let current: Int?
    let sounding: String

    var body: some View {
        let inCurrentBar = current.map { bars.indices.contains($0) && bars[$0].contains(sounding) } ?? false
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(title + (times > 1 ? " ×\(times)" : "") + (current.map { " · bar \($0 + 1) of \(bars.count)" } ?? ""))
                    .foregroundStyle(Theme.dim)
                if !sounding.isEmpty {
                    Text("hearing \(sounding)").fontWeight(.semibold).foregroundStyle(Theme.accent)
                }
            }
            .font(.caption2.monospacedDigit())
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 56), spacing: 4)], alignment: .leading, spacing: 4) {
                ForEach(bars.indices, id: \.self) { i in
                    let lit = i == current
                    HStack(spacing: 2) {
                        ForEach(bars[i].indices, id: \.self) { k in
                            let name = bars[i][k]
                            // In the bar being played; if it is not there (position still a guess, or
                            // the playing is ahead), wherever it is in the progression.
                            let playing = !sounding.isEmpty && name == sounding && (lit || !inCurrentBar)
                            Text(name)
                                .font(.caption.monospaced().weight(playing ? .bold : .regular))
                                .padding(.horizontal, 3)
                                .foregroundStyle(playing ? Theme.lcd : Theme.lcdText.opacity(name == "–" ? 0.4 : 0.9))
                                .background(playing ? Theme.accent : .clear, in: RoundedRectangle(cornerRadius: 3))
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, minHeight: 20)
                    .background(Theme.lcdText.opacity(lit ? 0.30 : 0.08), in: RoundedRectangle(cornerRadius: 3))
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Theme.lcdText, lineWidth: lit ? 1 : 0))
                }
            }
        }
        .help("The chord progression of the section being played (one round of it), in the key you play; the bar being played is outlined and the chord sounding is lit.")
    }
}

private struct ChordChip: View {
    let name: String
    let lit: Bool
    /// The chord the chart expects next.
    var next = false
    var body: some View {
        Text(name)
            .font(.caption.monospaced().weight(lit ? .bold : .regular))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .foregroundStyle(lit ? Theme.lcd : Theme.lcdText)
            .background(lit ? Theme.lcdText : Theme.lcdText.opacity(0.12), in: Capsule())
            .overlay(Capsule().stroke(Theme.accent, lineWidth: next && !lit ? 1.5 : 0))
    }
}

/// The chart's next chord and how far the prediction is trusted: "→ F in 2 · locked".
private struct PredictionBadge: View {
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

/// Bass Ahead lock state when there is no next-chord badge yet (or beside the song chords).
private struct FollowLockBadge: View {
    let locked: Bool
    var body: some View {
        Text(locked ? "Locked" : "Listening")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .foregroundStyle(locked ? Theme.lcd : Theme.dim)
            .background(locked ? Theme.accent.opacity(0.85) : Theme.lcdText.opacity(0.12), in: Capsule())
            .help(locked
                  ? "Bass Ahead: the chart is locked — the bass changes on predicted beats and approaches the next chord."
                  : "Bass Ahead: still listening — the bass follows what it hears until the chart predictions come true.")
            .accessibilityLabel(locked ? "Bass Follow locked" : "Bass Follow listening")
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

