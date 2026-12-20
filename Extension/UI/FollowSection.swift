import SwiftUI

/// Follow My Guitar (beta, docs/bass-follow.md): the chords played move the bass and the pads. Its own card above
/// both: the switch, what it hears, and under Advanced Predict, Chord Check and the root. The engine follows while the
/// bass or the pads play (`DrumEngine.applyBassAndFollow`).
struct FollowSection: View {
    let bass: BassControls
    @ObservedObject var model: PedalViewModel
    /// Predict, Chord Check and the root, folded by default.
    @AppStorage("followAdvancedShown") private var advanced = false

    /// The bass or the pads play: something follows.
    private var hasFollower: Bool { bass.isOn || model.padOn }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FollowHeader(bass: bass)
            SummaryLine(text: summary, active: bass.follow && hasFollower)
                .frame(maxWidth: .infinity, alignment: .leading)
            if bass.follow && hasFollower {
                // The input check only when something is missing; once the guitar is heard, one line.
                FollowStatusLine(model: model)
                AdvancedDisclosure(shown: $advanced, about: "Predict, Chord Check, the root you play the song in")
                if advanced {
                    VStack(alignment: .leading, spacing: 8) {
                        FollowOptionsRow(bass: bass)
                        // Where the song is (section, its chords in order, the lock state) is in the display above,
                        // under the parts (`SongPositionView`).
                        FollowRootRow(engine: model.engine, bass: bass, selectedSong: model.selectedSong)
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

    private var summary: String {
        guard bass.follow else { return "Off: the bass and the pads play the song's chords" }
        let who: String
        switch (bass.isOn, model.padOn) {
        case (true, true): who = "The bass and the pads follow your chords"
        case (true, false): who = "The bass follows your chords"
        case (false, true): who = "The pads follow your chords"
        case (false, false): return "Turn on Bass or Pads below: they follow your chords"
        }
        return bass.predict ? who + ", predicting" : who
    }
}

private struct FollowHeader: View {
    let bass: BassControls

    var body: some View {
        HStack(spacing: 12) {
            Toggle(isOn: Binding(get: { bass.follow }, set: { bass.setFollow($0) })) {
                HStack(spacing: 6) {
                    Text("Follow my guitar").font(.caption.weight(.bold)).foregroundStyle(Theme.dim)
                    BetaBadge()
                }
            }
            .fixedSize()
            .help("The bass and the pads move to the chords you play, and play on when you stop. Guitar audio: PedalBeat Drums FX on the guitar channel, or Side Chain to your guitar track. Keyboard chords by MIDI also work (Settings › Keyboard Chords).")
            .accessibilityLabel("Follow my guitar, beta")
            Spacer(minLength: 4)
            CardHelpButton(topic: "Follow my guitar") { CardHelpText(help: .follow) }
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

/// Bass Follow on: one line, what it hears or the first thing missing; the whole input check (each step, How to
/// Connect) only when asked for, in a floating window.
private struct FollowStatusLine: View {
    @ObservedObject var model: PedalViewModel
    @State private var showCheck = false

    var body: some View {
        HStack(spacing: 8) {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                let check = model.followCheck()
                if check.ready {
                    Label("Hears your guitar", systemImage: FollowCheck.Mark.ok.symbol)
                        .foregroundStyle(FollowCheck.Mark.ok.color)
                } else if let issue = check.items.first(where: { $0.mark == .fail || $0.mark == .warn })
                            ?? check.items.last {
                    Label(issue.title, systemImage: issue.mark.symbol)
                        .foregroundStyle(issue.mark.color)
                }
            }
            .font(.caption)
            .lineLimit(1)
            Button("Input check…") { showCheck = true }
                .font(.caption)
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
                .help("Whether the guitar reaches PedalBeat, step by step, and How to Connect for your host.")
                .popover(isPresented: $showCheck) {
                    FollowCheckView(model: model)
                        .frame(width: 440)
                        .padding(8)
                        .presentationCompactAdaptation(.popover)
                }
            Spacer(minLength: 0)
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
                .help("This song has no chord chart, so PedalBeat learns the chords as you play them. When a progression comes again, it expects the next chord and takes it the moment you play it. Likely: its last guesses came true.")
            }
        }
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
                .help("Play the song's root once (a note or the chord, guitar or MIDI): PedalBeat takes the key from it. Click again to cancel.")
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

