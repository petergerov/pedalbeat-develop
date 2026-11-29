import SwiftUI

// MARK: - State

/// The bass track's settings as the UI shows them: master switch, level, mute, tone, and Bass
/// Follow (beta). Mirrors the AU parameters; `send` writes a change back to the parameter tree.
@MainActor
@Observable
final class BassControls {
    private(set) var isOn = true
    private(set) var volume: Double = 0.8
    private(set) var muted = false
    private(set) var kit: BassKit = .electricJazz
    private(set) var follow = false
    private(set) var timbre: ChordTimbre = .mixed
    private(set) var commitGrid: ChordCommitGrid = .strongBeats
    /// Bass Follow player's root: 0 = Auto, 1…12 = C…B (`ParamAddress.followKey`).
    private(set) var followKey = 0
    /// Bass Follow changes the bass on the beats the song's chord chart predicts.
    private(set) var predict = true

    /// Writes a parameter (set by the view model once it can observe the tree).
    @ObservationIgnored var send: (ParamAddress, Double) -> Void = { _, _ in }

    func pull(from engine: DrumEngine) {
        isOn = engine.parameter(.bassOn) >= 0.5
        volume = Double(engine.parameter(.bassVolume))
        muted = engine.parameter(.bassMute) >= 0.5
        kit = BassKit(rawValue: Int(engine.parameter(.bassKit).rounded())) ?? .electricJazz
        follow = engine.parameter(.bassFollow) >= 0.5
        timbre = ChordTimbre(rawValue: Int(engine.parameter(.chordTimbre).rounded())) ?? .mixed
        commitGrid = ChordCommitGrid(rawValue: Int(engine.parameter(.chordCommitGrid).rounded())) ?? .strongBeats
        followKey = Int(engine.parameter(.followKey))
        predict = engine.parameter(.followPredict) >= 0.5
    }

    func setPredict(_ on: Bool) {
        predict = on
        send(.followPredict, on ? 1 : 0)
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

    func selectKit(_ k: BassKit) {
        kit = k
        send(.bassKit, Double(k.rawValue))
    }

    func setFollow(_ on: Bool) {
        follow = on && isOn
        send(.bassFollow, follow ? 1 : 0)
    }

    func selectTimbre(_ t: ChordTimbre) {
        timbre = t
        send(.chordTimbre, Double(t.rawValue))
    }

    func selectCommitGrid(_ g: ChordCommitGrid) {
        commitGrid = g
        send(.chordCommitGrid, Double(g.rawValue))
    }

    /// One line for the folded section.
    var summary: String {
        var parts = [kit.name, muted ? "Muted" : "\(Int(volume * 100))%"]
        if follow { parts.append("Follow") }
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
            if bass.isOn && expanded {
                BassLevelRow(bass: bass)
                BassFollowRow(bass: bass)
                if bass.follow {
                    TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                        SongChordsView(engine: model.engine, bass: bass, selectedSong: model.selectedSong)
                    }
                    FollowRootRow(engine: model.engine, bass: bass, selectedSong: model.selectedSong)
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
            Toggle(isOn: Binding(get: { bass.isOn }, set: { bass.setOn($0) })) {
                Text("Bass").font(.caption.weight(.bold)).foregroundStyle(Theme.dim)
            }
            .fixedSize()
            .help("Play the bass line with the drums. Off = drums only (no bass audio or MIDI).")
            if bass.isOn && !expanded {
                Text(bass.summary)
                    .font(.caption2)
                    .foregroundStyle(Theme.lcdText.opacity(0.8))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if bass.isOn {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
                } label: {
                    Image(systemName: "chevron.down")
                        .rotationEffect(.degrees(expanded ? 0 : -90))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.dim)
                .help(expanded ? "Fold the bass controls" : "Show the bass controls")
            }
        }
    }
}

private struct BassLevelRow: View {
    let bass: BassControls

    var body: some View {
        HStack(spacing: 14) {
            HStack(alignment: .bottom, spacing: 6) {
                LabeledSlider(title: "Level", value: Binding(get: { bass.volume }, set: { bass.setVolume($0) }),
                              range: 0...1.5, format: { bass.muted ? "Muted" : "\(Int($0 * 100))%" })
                    .opacity(bass.muted ? 0.5 : 1)
                Button { bass.setMuted(!bass.muted) } label: {
                    Image(systemName: bass.muted ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 18)
                }
                .buttonStyle(.plain)
                .foregroundStyle(bass.muted ? Theme.accent : Theme.dim)
                .help(bass.muted ? "Unmute the bass" : "Mute the bass (its notes still go out on MIDI channel 2)")
            }
            .frame(maxWidth: 260)
            .help("Level of the bass line in songs that have one")
            BassKitMenu(bass: bass)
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
            .help("Beta. Transposes the bass to the chords you play. Guitar audio: PedalBeat Drums FX on the guitar channel, or Side Chain to your guitar track. MIDI chords (any channel except 10) also work.")
            ChordTimbreMenu(bass: bass)
                .opacity(bass.follow ? 1 : 0.45)
                .disabled(!bass.follow)
            ChordCommitGridMenu(bass: bass)
                .opacity(bass.follow ? 1 : 0.45)
                .disabled(!bass.follow)
            Toggle("Predict", isOn: Binding(get: { bass.predict }, set: { bass.setPredict($0) }))
                .fixedSize()
                .opacity(bass.follow ? 1 : 0.45)
                .disabled(!bass.follow)
                .help("Reads the song's chord chart along with your playing: once its predictions come true, the bass changes on the predicted beat itself, without waiting to hear the new chord. A wrong guess is corrected at once.")
            Spacer(minLength: 0)
        }
    }
}

struct BetaBadge: View {
    var body: some View {
        Text("BETA")
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .foregroundStyle(Theme.accent)
            .overlay(Capsule().stroke(Theme.accent.opacity(0.7), lineWidth: 1))
            .help("Experimental: chord detection can be wrong or late, especially with distorted guitar.")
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
                        ForEach(info.chords, id: \.self) { name in
                            ChordChip(name: name, lit: status.bassFollow && status.followChord == name,
                                      next: next.map { name == $0.next || name + "5" == $0.next } ?? false)
                        }
                        Text("in \(info.playedKey)").font(.caption2).foregroundStyle(Theme.dim).padding(.leading, 4)
                        if let next {
                            PredictionBadge(next: next.next, inBeats: next.inBeats, trust: next.trust)
                        }
                        if status.state != .stopped, let sec = engine.followSection {
                            Text("\(sec.name) · \(sec.bar)/\(sec.bars)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(Theme.dim)
                                .padding(.leading, 6)
                                .help("Where in the song (its form from the original MIDI) you are, and the bar in that section")
                        }
                    }
                }
            } else {
                Text("None for this song: Bass Follow listens for any chord")
                    .font(.caption2).foregroundStyle(Theme.dim)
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
                    Label(learning ? "Play the root…" : "Learn", systemImage: "ear")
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

/// The chart's next chord and how far the prediction is trusted: "→ F in 2 · sure".
private struct PredictionBadge: View {
    let next: String
    let inBeats: Int
    let trust: Int
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "arrow.right")
            Text("\(next) in \(inBeats)")
            Text(trust >= 100 ? "· sure" : trust >= 50 ? "· likely" : "· listening")
                .foregroundStyle(trust >= 100 ? Theme.accent : Theme.dim)
        }
        .font(.caption2.monospacedDigit())
        .foregroundStyle(Theme.lcdText.opacity(0.85))
        .padding(.leading, 6)
        .help("The next chord in the song's chart and in how many beats it comes. Sure: the bass changes on that beat by itself (Predict on); likely / listening: it only helps the chord detection until its predictions come true.")
    }
}

// MARK: - Menus

struct BassKitMenu: View {
    let bass: BassControls

    var body: some View {
        Menu {
            ForEach(BassKit.allCases, id: \.rawValue) { k in
                Button { bass.selectKit(k) } label: {
                    if k == bass.kit { Label(k.name, systemImage: "checkmark") } else { Text(k.name) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "music.note")
                Text(bass.kit.name).lineLimit(1)
            }
        }
        .menuStyle(.button)
        .buttonStyle(PanelButtonStyle())
        .frame(maxWidth: 220)
        .help("Bass tone for songs with a bass line")
    }
}

private struct ChordTimbreMenu: View {
    let bass: BassControls

    var body: some View {
        Menu {
            ForEach(ChordTimbre.allCases, id: \.rawValue) { t in
                Button { bass.selectTimbre(t) } label: {
                    if t == bass.timbre { Label(t.name, systemImage: "checkmark") } else { Text(t.name) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "waveform")
                Text(bass.timbre.name).lineLimit(1)
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .help("Chord model for audio Bass Follow: Mixed, Guitar, Keys, Voice, or Solitito Guitar (MIT ONNX)")
    }
}

private struct ChordCommitGridMenu: View {
    let bass: BassControls

    var body: some View {
        Menu {
            ForEach(ChordCommitGrid.allCases, id: \.rawValue) { g in
                Button { bass.selectCommitGrid(g) } label: {
                    if g == bass.commitGrid { Label(g.name, systemImage: "checkmark") } else { Text(g.name) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "metronome")
                Text(bass.commitGrid.name).lineLimit(1)
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .help("When Bass Follow may change the bass chord: every beat, strong beats (1+3; a chord the song plays a lot also on 2 and 4), or only on the bar")
    }
}
