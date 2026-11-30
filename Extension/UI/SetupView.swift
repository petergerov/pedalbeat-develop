import SwiftUI

/// Setup's tabs. Each control is in the tab it acts on (see docs/ui-ux.md); host and MIDI are in Settings.
enum SetupTab: Int, CaseIterable, Identifiable {
    // Raw values are kept in projects; 0 (an earlier Song tab) opens Drums.
    case drums = 1, bass, percussion
    /// The song list: a tab only in narrow windows (a sidebar otherwise).
    case songs

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .drums: "Drums"
        case .bass: "Bass"
        case .percussion: "Percussion"
        case .songs: "Songs"
        }
    }

    static func shown(compact: Bool) -> [SetupTab] {
        compact ? [.songs, .drums, .bass, .percussion] : [.drums, .bass, .percussion]
    }
}

/// Setup: the top bar, the display, a small transport, then one tab at a time.
struct SetupPanel: View {
    @ObservedObject var model: PedalViewModel
    @Binding var showHelp: Bool
    let compact: Bool
    var onImport: () -> Void

    var body: some View {
        let tabs = SetupTab.shown(compact: compact)
        let tab = tabs.contains(model.setupTab) ? model.setupTab : .drums
        VStack(spacing: 12) {
            SetupTopBar(model: model, showHelp: $showHelp)
            VStack(spacing: 8) {
                TimelineView(.periodic(from: .now, by: 1.0 / 30)) { _ in
                    StatusDisplay(model: model, status: model.engine.status)
                }
                SongBar(model: model)
            }
            TransportBar(model: model)
            Picker("Section", selection: Binding(get: { tab }, set: { model.setupTab = $0 })) {
                ForEach(tabs) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            SetupTabContent(model: model, tab: tab, compact: compact, onImport: onImport)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct SetupTabContent: View {
    @ObservedObject var model: PedalViewModel
    let tab: SetupTab
    let compact: Bool
    var onImport: () -> Void

    var body: some View {
        switch tab {
        case .songs:
            SongBrowser(model: model, onImport: onImport)
        case .drums:
            DrumsTab(model: model, compact: compact)
        case .bass:
            ScrollView { BassSection(bass: model.bass, model: model) }
        case .percussion:
            ScrollView { PercussionSection(model: model) }
        }
    }
}

// MARK: - Transport

/// Previous / next song, the pedal's actions as buttons, and the master volume.
struct TransportBar: View {
    @ObservedObject var model: PedalViewModel

    var body: some View {
        HStack(spacing: 6) {
            button("Prev", "backward.end.fill", help: "Previous song") { model.step(-1) }
            button("Next", "forward.end.fill", help: "Next song") { model.step(1) }
            Divider().frame(height: 30).padding(.horizontal, 2)
            command("Start/Stop", "playpause.fill", .startStop, help: "Start or stop (the intro, then the groove)")
            command("Fill", "sparkles", .fill, help: "A fill (like a pedal tap while playing)")
            command("Next Part", "arrow.right.to.line", .transition, help: "Transition fill, then the next part")
            command("Pause", "pause.fill", .pauseResume, help: "Pause or resume")
            command("Outro", "flag.checkered", .outro, help: "The ending, then stop")
            command("Accent", "burst.fill", .accent, help: "Crash and kick now")
        }
    }

    private func command(_ title: String, _ symbol: String, _ c: PedalCommand, help: String) -> some View {
        button(title, symbol, help: help) { model.send(c) }
    }

    private func button(_ title: String, _ symbol: String, help: String,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 15))
                Text(title).font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(minWidth: 36, maxWidth: .infinity, minHeight: 40)
        }
        .buttonStyle(TransportButtonStyle())
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct TransportButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 6).padding(.vertical, 4)
            .background(Theme.panelHi.opacity(configuration.isPressed ? 0.6 : 1), in: RoundedRectangle(cornerRadius: 8))
            .foregroundStyle(.white)
            .contentShape(Rectangle())
    }
}

// MARK: - Tabs

/// A titled card, the same in every tab.
struct SetupCard<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.caption.weight(.bold)).foregroundStyle(Theme.dim)
            content
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Theme.panelHi.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Cards side by side, or stacked in narrow windows.
private struct CardRow<Content: View>: View {
    let compact: Bool
    @ViewBuilder var content: Content

    var body: some View {
        if compact {
            VStack(spacing: 10) { content }
        } else {
            HStack(alignment: .top, spacing: 10) { content }
        }
    }
}

/// The drums: kit, feel and fills.
private struct DrumsTab: View {
    @ObservedObject var model: PedalViewModel
    let compact: Bool

    var body: some View {
        CardRow(compact: compact) {
            VStack(spacing: 10) {
                SetupCard(title: "Kit") {
                    KitMenu(model: model)
                        .fixedSize()
                    CardNote("The drum sound. The menu also imports and manages kits.")
                }
                SetupCard(title: "Fills") {
                    Toggle("Random order", isOn: Binding(get: { model.randomFills }, set: {
                        model.randomFills = $0
                        model.set(.fillOrder, $0 ? 1 : 0)
                    }))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.caption)
                    CardNote("A part with several fills plays them in order, or at random (never the same twice in a row).")
                }
            }
            SetupCard(title: "Feel") {
                LabeledSlider(title: "Swing",
                              value: Binding(get: { model.swing }, set: { model.swing = $0; model.set(.swing, $0) }),
                              range: 0...100, format: { "\(Int($0))%" })
                LabeledSlider(title: "Humanize",
                              value: Binding(get: { model.humanize }, set: { model.humanize = $0; model.set(.humanize, $0) }),
                              range: 0...100, format: { "\(Int($0))%" })
                CardNote("Swing delays the off-beats. Humanize varies timing and strength a little. Both act on drums and percussion.")
            }
        }
    }
}

/// A short explanation under a card's controls.
private struct CardNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(Theme.dim)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Song bar

/// The song's own controls, always visible under the display: its files, its mix and its tempo.
struct SongBar: View {
    @ObservedObject var model: PedalViewModel

    var body: some View {
        HStack(spacing: 8) {
            if let s = model.currentSong {
                Button { model.editSong(s) } label: { Label("Edit Song", systemImage: "square.and.pencil") }
                    .buttonStyle(PanelButtonStyle())
                    .help("Choose which file plays as intro, groove, fills, transition and ending")
                Button { model.mixSong(s) } label: { Label("Mix Song", systemImage: "slider.vertical.3") }
                    .buttonStyle(PanelButtonStyle())
                    .help("The mixer for this song: per-voice levels and own outputs, stored with the song")
            }
            Spacer(minLength: 8)
            TempoControl(model: model)
        }
        .lineLimit(1)
    }
}

/// Tempo in one row: − BPM +, Tap, back to the song's tempo.
private struct TempoControl: View {
    @ObservedObject var model: PedalViewModel

    var body: some View {
        HStack(spacing: 6) {
            Button { model.nudgeTempo(-1) } label: { Image(systemName: "minus").frame(width: 14) }
                .buttonStyle(PanelButtonStyle())
                .accessibilityLabel("Tempo down")
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                VStack(spacing: 0) {
                    Text("\(Int(model.engine.status.effectiveTempo.rounded()))")
                        .font(.system(size: 22, weight: .bold, design: .monospaced))
                    Text(model.hostSync ? "BPM · HOST" : "BPM")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(Theme.dim)
                }
                .frame(minWidth: 64)
            }
            .help(model.hostSync ? "The host's tempo (Sync Tempo to Host is on in Settings)" : "PedalBeat's tempo")
            Button { model.nudgeTempo(1) } label: { Image(systemName: "plus").frame(width: 14) }
                .buttonStyle(PanelButtonStyle())
                .accessibilityLabel("Tempo up")
            Button { model.tapTempo() } label: { Text("TAP").bold() }
                .buttonStyle(PanelButtonStyle(highlight: true))
                .help("Tap the tempo")
            Button { model.resetTempoToSong() } label: { Image(systemName: "arrow.uturn.backward") }
                .buttonStyle(PanelButtonStyle())
                .help("Back to the song's own tempo")
                .accessibilityLabel("Song tempo")
        }
        .fixedSize()
    }
}

/// Master volume (drums, bass and percussion), in Setup's top bar.
struct MasterVolume: View {
    @ObservedObject var model: PedalViewModel

    var body: some View {
        LabeledSlider(title: "Volume",
                      value: Binding(get: { model.volume }, set: { model.volume = $0; model.set(.volume, $0) }),
                      range: 0...1.5, format: { "\(Int($0 * 100))%" })
            .frame(width: 160)
            .help("Master volume: drums, bass and percussion")
    }
}
