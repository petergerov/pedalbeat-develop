import SwiftUI

/// Setup's tabs. Each control is in the tab it acts on (see docs/ui-ux.md); host and MIDI are in Settings.
enum SetupTab: Int, CaseIterable, Identifiable {
    // Raw values are kept in projects; 0 (an earlier Song tab) opens Drums, and so does Percussion (an earlier tab:
    // the percussion is under Drums since 20.12.2026).
    case drums = 1, bass, percussion
    /// The song list: an earlier tab of narrow windows (they open it from the left now, like the sidebar).
    case songs

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .drums: "Drums"
        case .bass: "Bass & Pads"
        case .percussion: "Percussion"
        case .songs: "Songs"
        }
    }

    /// Drums (the drums and the percussion) and Bass & Pads (Follow my guitar, the bass, the pads).
    static func shown(compact: Bool) -> [SetupTab] {
        [.drums, .bass]
    }
}

/// Setup: the top bar, the display, a small transport, then Drums (with the percussion) and Bass & Pads: side by side
/// when the window is wide enough for both, else with tabs: the chosen tab's section first and the other below it. A
/// narrow window (an iPhone) always uses tabs, and everything under the top bar scrolls as one page: the display and
/// the transport took more than half the screen, the settings scrolled in what was left.
struct SetupPanel: View {
    @ObservedObject var model: PedalViewModel
    @Binding var showHelp: Bool
    let compact: Bool
    var onImport: () -> Void
    /// Narrow windows (an iPhone): the beats and songs open over Setup from the left (MainView).
    var songsOverlay: Binding<Bool>? = nil
    /// The beats and songs column beside Setup folded away (MainView reads the same setting).
    @AppStorage("songBrowserHidden") private var browserHidden = false

    var body: some View {
        let tabs = SetupTab.shown(compact: compact)
        let tab = tabs.contains(model.setupTab) ? model.setupTab : .drums
        VStack(spacing: 12) {
            SetupTopBar(model: model, showHelp: $showHelp, browserHidden: compact
                            ? songsOverlay.map { open in Binding(get: { !open.wrappedValue }, set: { open.wrappedValue = !$0 }) }
                            : $browserHidden)
                .zIndex(1)   // its speaker's drop-down levels lie over the display below
            if compact {
                GeometryReader { geo in
                    ScrollView(.vertical) {
                        VStack(spacing: 12) {
                            displayAndTransport
                            tabbed(tabs, tab, scrolls: false)
                        }
                        // Exactly the visible width: the sections choose their narrow layouts on an iPhone.
                        .frame(width: geo.size.width)
                    }
                }
            } else {
                displayAndTransport
                // Side by side when both sections fit across, else tabs: by the width alone. (Until 14.12.2026 a
                // ViewThatFits chose among all sections, columns and tabs; it measured all three again on every change
                // inside them, a level or a chord, and with Bass Follow on that kept the main thread busy: the app
                // froze.)
                GeometryReader { geo in
                    if geo.size.width >= SetupColumns.minWidth {
                        ScrollView { SetupColumns(model: model) }
                    } else {
                        tabbed(tabs, tab)
                    }
                }
            }
        }
        .padding(12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
    }

    private var displayAndTransport: some View {
        VStack(spacing: 12) {
            VStack(spacing: 8) {
                TimelineView(.periodic(from: .now, by: 1.0 / 30)) { _ in
                    StatusDisplay(model: model, status: model.engine.status)
                }
                SongBar(model: model)
            }
            TransportBar(model: model)
        }
    }

    /// One tab at a time; `scrolls`: the sections scroll under the tabs (else the page around them scrolls).
    private func tabbed(_ tabs: [SetupTab], _ tab: SetupTab, scrolls: Bool = true) -> some View {
        VStack(spacing: 12) {
            Picker("Section", selection: Binding(get: { tab }, set: { model.setupTab = $0 })) {
                ForEach(tabs) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            SetupTabContent(model: model, tab: tab, compact: compact, scrolls: scrolls, onImport: onImport)
                .frame(maxWidth: .infinity, maxHeight: scrolls ? .infinity : nil, alignment: .top)
        }
    }
}

/// A wide window: the two sections side by side, as the tabs group them.
private struct SetupColumns: View {
    @ObservedObject var model: PedalViewModel
    /// The width the two columns need at least (their minimum widths, the divider and the spacing). The percussion's
    /// header row (the switches, the kit menu) needs about 440.
    static let minWidth: CGFloat = 440 + 300 + 2 * 12 + 1

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            DrumsAndPercussion(model: model, compact: true)
                .frame(minWidth: 440, idealWidth: 480, maxWidth: .infinity, alignment: .topLeading)
            Divider()
            BassAndPads(model: model)
                .frame(minWidth: 300, idealWidth: 360, maxWidth: .infinity, alignment: .topLeading)
        }
    }
}

/// The Drums tab: the kit, fills and feel, then the percussion layers. No title of its own: the tab names it, and
/// beside Bass & Pads its cards (Kit & Fills, Feel, Percussion) say what they are.
private struct DrumsAndPercussion: View {
    @ObservedObject var model: PedalViewModel
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            DrumsTab(model: model, compact: compact)
            Divider().padding(.vertical, 4)
            PercussionSection(model: model)
        }
    }
}

/// The Bass & Pads tab: Follow my guitar (it moves both), the bass, the pads.
private struct BassAndPads: View {
    @ObservedObject var model: PedalViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FollowSection(bass: model.bass, model: model)
            BassSection(bass: model.bass, model: model)
            PadSection(model: model)
        }
    }
}

private struct SetupTabContent: View {
    @ObservedObject var model: PedalViewModel
    let tab: SetupTab
    let compact: Bool
    /// Its own scroll view (else the page around it scrolls: an iPhone).
    var scrolls = true
    var onImport: () -> Void

    var body: some View {
        if tab == .songs {
            SongBrowser(model: model, onImport: onImport)
        } else if scrolls {
            GeometryReader { geo in
                ScrollView {
                    sections
                        // Exactly the visible width: the sections choose their narrow layouts on an iPhone (the
                        // scroll view's content had grown wider than the screen).
                        .frame(width: geo.size.width, alignment: .leading)
                }
            }
            // Another tab starts at its section, at the top.
            .id(tab)
        } else {
            sections
        }
    }

    /// The chosen section first, the other below it.
    private var sections: some View {
        let order = [tab] + [SetupTab.drums, .bass].filter { $0 != tab }
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(order.enumerated()), id: \.element) { i, section in
                if i > 0 { Divider() }
                sectionView(section)
            }
        }
    }

    @ViewBuilder private func sectionView(_ section: SetupTab) -> some View {
        switch section {
        case .drums, .percussion: DrumsAndPercussion(model: model, compact: compact)
        case .bass: BassAndPads(model: model)
        case .songs: EmptyView()
        }
    }
}

// MARK: - Transport

/// The pedal's actions as square buttons that grow with the window (previous / next song are in the song bar).
/// Live: only Fill, Next Part, Outro and Accent (the big pedal starts and stops), larger.
struct TransportBar: View {
    @ObservedObject var model: PedalViewModel
    var live = false
    /// Largest side of a button, so wide windows don't get huge tiles.
    static let maxSide: CGFloat = 84
    static let liveMaxSide: CGFloat = 120

    var body: some View {
        let side = live ? Self.liveMaxSide : Self.maxSide
        let count: CGFloat = live ? 4 : 6
        HStack(spacing: live ? 10 : 6) {
            if !live {
                command("Start/Stop", "playpause.fill", .startStop, help: "Start or stop (the intro, then the groove)", side: side)
                command("Pause", "pause.fill", .pauseResume, help: "Pause or resume", side: side)
            }
            command("Fill", "sparkles", .fill, help: "A fill (like a pedal tap while playing)", side: side)
            command("Next Part", "arrow.right.to.line", .transition, help: "Transition fill, then the next part", side: side)
            command("Outro", "flag.checkered", .outro, help: "The ending, then stop", side: side)
            command("Accent", "burst.fill", .accent, help: "Crash and kick now", side: side)
        }
        .frame(maxWidth: side * count + (live ? 10 : 6) * (count - 1))
        .fixedSize(horizontal: false, vertical: true)
    }

    private func command(_ title: String, _ symbol: String, _ c: PedalCommand, help: String, side: CGFloat) -> some View {
        Button { model.send(c) } label: {
            TransportTile(title: title, symbol: symbol, maxSide: side)
        }
        .buttonStyle(TransportButtonStyle())
        .help(help)
        .accessibilityLabel(title)
        .accessibilityHint(help)
    }
}

/// A square: icon and label scale with its side.
private struct TransportTile: View {
    let title: String
    let symbol: String
    var maxSide = TransportBar.maxSide

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .frame(minWidth: max(40, Theme.touch), maxWidth: maxSide)
            .overlay {
                GeometryReader { g in
                    let side = min(g.size.width, g.size.height)
                    VStack(spacing: side * 0.06) {
                        Image(systemName: symbol).font(.system(size: side * 0.3))
                        Text(title)
                            .font(.system(size: max(Theme.small(9), side * 0.14), weight: .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                    .padding(.horizontal, 3)
                    .frame(width: g.size.width, height: g.size.height)
                }
            }
    }
}

private struct TransportButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Theme.panelHi.opacity(configuration.isPressed ? 0.6 : 1), in: RoundedRectangle(cornerRadius: 10))
            .foregroundStyle(.white)
            .contentShape(Rectangle())
    }
}

// MARK: - Tabs

/// A titled card, the same in every tab, with a "?" that explains it.
struct SetupCard<Content: View>: View {
    let title: String
    var help: CardHelp?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(title).font(.caption.weight(.bold)).foregroundStyle(Theme.dim)
                Spacer(minLength: 4)
                if let help { CardHelpButton(topic: title) { CardHelpText(help: help) } }
            }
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
        // Kit & Fills as wide as it needs (kit and fills side by side), Feel beside it, or below when that leaves
        // the sliders too little room.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 10) {
                kitAndFills.fixedSize(horizontal: true, vertical: false)
                // A small ideal width: ViewThatFits measures that (sliders ask for a lot), the row then stretches it.
                feel.frame(minWidth: 110, idealWidth: 110, maxWidth: .infinity)
            }
            VStack(spacing: 10) {
                kitAndFills
                feel
            }
        }
    }

    /// The card's title names both: the kit menu and the fills switch need no labels of their own.
    private var kitAndFills: some View {
        SetupCard(title: "Kit & Fills", help: .kitAndFills) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) {
                    kit
                    Spacer(minLength: 0)
                    fills
                }
                VStack(alignment: .leading, spacing: 10) {
                    kit
                    fills
                }
            }
        }
    }

    private var feel: some View {
            SetupCard(title: "Feel", help: .feel) {
                LabeledSlider(title: "Swing",
                              value: Binding(get: { model.swing }, set: { model.swing = $0; model.set(.swing, $0) }),
                              range: 0...100, format: { "\(Int($0))%" })
                LabeledSlider(title: "Humanize",
                              value: Binding(get: { model.humanize }, set: { model.humanize = $0; model.set(.humanize, $0) }),
                              range: 0...100, format: { "\(Int($0))%" })
            }
    }

    private var kit: some View {
        HStack(spacing: 8) {
            KitMenu(model: model).fixedSize()
            Button { model.editKit() } label: { Label("Edit Kit", systemImage: "slider.horizontal.2.square").fixedSize() }
                .buttonStyle(PanelButtonStyle())
                .disabled(!model.canEditKit)
                .help("Your own kit from this one: per instrument another kit's sound or your sample, tuning, pan, level")
        }
    }

    private var fills: some View {
        Toggle("Random fills", isOn: Binding(get: { model.randomFills }, set: {
            model.randomFills = $0
            model.set(.fillOrder, $0 ? 1 : 0)
        }))
        .toggleStyle(.switch)
        .controlSize(.small)
        .font(.caption)
        .foregroundStyle(Theme.dim)
        .fixedSize()
        .help("On: the fills in random order; off: one after the other")
        .accessibilityLabel("Random fill order")
    }
}

/// What a section plays now, in one line under its title: a light (lit while it plays) and the text.
struct SummaryLine: View {
    let text: String
    let active: Bool

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(active ? Theme.lcdText : Theme.dim.opacity(0.5))
                .frame(width: 6, height: 6)
            Text(text)
                .font(.caption)
                .foregroundStyle(active ? Theme.lcdText.opacity(0.9) : Theme.dim)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Help per card

/// What a card does: a title, then short paragraphs, each with a bold lead.
struct CardHelp {
    let title: String
    let items: [(lead: String, text: LocalizedStringKey)]
}

/// The "?" at the right end of a card's title row: opens that card's help in a popover.
struct CardHelpButton<Content: View>: View {
    let topic: String
    @ViewBuilder var content: Content
    @State private var shown = false

    var body: some View {
        Button { shown = true } label: {
            Image(systemName: "questionmark.circle")
                .font(.system(size: 14))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
                .touchTarget()
        }
        .buttonStyle(.plain)
        .foregroundStyle(shown ? Theme.accent : Theme.dim)
        .help("About \(topic)")
        .accessibilityLabel("About \(topic)")
        .popover(isPresented: $shown) {
            content.presentationCompactAdaptation(.popover)
        }
    }
}

/// The popover's text.
struct CardHelpText: View {
    let help: CardHelp

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(help.title).font(.headline)
                ForEach(help.items.indices, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(help.items[i].lead).font(.subheadline.weight(.semibold))
                        Text(help.items[i].text)
                    }
                }
            }
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
            .padding()
        }
        .frame(width: 340)
        .frame(idealHeight: 380)
        .preferredColorScheme(.dark)
    }
}

extension CardHelp {
    static let importExport = CardHelp(title: "Import and Export", items: [
        ("MIDI songs", "A whole song in one MIDI file becomes a PedalBeat song: intro, grooves with their fills, ending, bass and percussion. Several MIDI files can be one song too."),
        ("Folders", "A whole folder at once, e.g. a loop pack: Pack / Style / Song / sections."),
        ("Kits and packs", "A sampled kit (.pbkit), a song pack (.pbcp), or local section names (.pbforms)."),
        ("Export", "The arrow up saves everything of your own in one .pedalbeat file: setlists, songs and kits. Import it on another device, or keep it as a backup."),
        ("Drag and drop", "You can also drag files onto PedalBeat."),
    ])

    static let songCharts = CardHelp(title: "Songs", items: [
        ("♪ Chords", "Each song with its chords and form, a fitting PedalBeat groove and a bass along the chords. Follow my guitar knows what comes next; PedalBeat Pro shows the song map."),
        ("Tempo", "Each song plays at its own tempo. Add it to a setlist with a long press."),
        ("Where the chords come from", "Worked out from MIDI files, in part from the Lakh MIDI Dataset (Colin Raffel, CC BY 4.0)."),
    ])

    static let kit = CardHelp(title: "Kit", items: [
        ("Drum sound", "The kit the drums play. **Synthesized** kits are built in; **Sampled** kits come from .pbkit files (Import Kit…)."),
        ("Manage Kits", "Lists the imported kits and removes the ones you don't need."),
        ("Single drums", "The level of each sound (kick, snare, hi-hat … shaker, bass) is set per song under the speaker at the top: **Details…** opens **Sounds**."),
        ("Percussion", "Shaker, tambourine and clap layers have their own kit, under Percussion below the drums."),
    ])

    static let fills = CardHelp(title: "Fills", items: [
        ("A fill", "Tap the pedal while a part plays, or **Fill** above. A tap with less than a beat left in the bar waits for the next bar, so the fill always ends on the downbeat."),
        ("The next part", "Hold the pedal, or **Next Part** above: the transition fill, then the next part."),
        ("Random order", "A part with several fills plays them one after another. With Random order on, they come at random, never the same fill twice in a row."),
    ])

    /// The Drums section's combined card.
    static let kitAndFills = CardHelp(title: "Kit & Fills", items: kit.items + fills.items)

    static let feel = CardHelp(title: "Feel", items: [
        ("Swing", "Delays the off-beats for a shuffle feel; 0% is straight. It acts on beats with PedalBeat's swing marks, like the built-in beats. Songs from plain MIDI files keep the feel they were played with."),
        ("Humanize", "Varies each hit a little in strength (up to ±18 %) and timing (up to 10 ms late), like a drummer. 0% plays exactly as written. Accents stay exact."),
        ("What they act on", "The drums and the percussion layers, not the bass. The shaker has its own timing too (Feel, Pocket) under Percussion."),
    ])

    static let bass = CardHelp(title: "Bass", items: [
        ("On / off", "Off = no bass sound and no bass MIDI; the pads can still play. The arrow on the right folds the controls away."),
        ("Level and mute", "Mute silences PedalBeat's bass sound but still sends the notes on MIDI, for your own bass synth (channel in Settings › MIDI Out)."),
        ("Sound", "The menu next to Level picks the bass instrument."),
        ("Bass line", "**Song Bass Line**: the song's own line (from its original MIDI, or your import). **Simple**: a plain line from the groove. **Auto**: the song's line, except with Follow my guitar on for a song without its chords. Kept per song."),
        ("Your chords", "With **Follow my guitar** (the card above) the bass moves to the chords you play."),
    ])

    static let follow = CardHelp(title: "Follow my guitar (Beta)", items: [
        ("What it does", "Moves the bass and the pads to the chords you play, and plays on when you stop. It follows while Bass or Pads is on; with both off it waits."),
        ("Your guitar", "Guitar audio: PedalBeat Drums FX on the guitar's channel, or Side Chain from the guitar track. Keyboard chords by MIDI work too (Settings › Keyboard Chords: the keyboard's channel). PedalBeat hears the chords with Basic Pitch, which works for any instrument (tuned on guitar). **Input check…** shows what arrives."),
        ("Predict", "Reads the song's chord chart along with your playing: once its predictions come true, the bass and the pads change on the predicted beat, without waiting to hear the new chord."),
        ("Chord Check", "A second way to listen: it checks whether the chord the chart expects now, or next, sounds. Needs a song with chords."),
        ("Root", "The key you play the song in. Auto learns it from your chords (capo, another key); with Learn you play the root once."),
    ])

    static let pads = CardHelp(title: "Pads (Beta)", items: [
        ("What they are", "A held harmony under your guitar: an ethereal pad, strings, celli or a deep contrabass. It plays the song's chords, and with Follow my guitar the chords you play. It plays with the bass off too."),
        ("Change: Quick", "The default: the pads take each chord with the bass, all voices in a short crossfade."),
        ("Change: Smooth", "The change is hidden: notes both chords share stay; the others move one voice after another and fade slowly into the new chord. A chord only heard from the guitar (not predicted, not by MIDI) is taken after it has held for a moment, so a wrong guess never reaches the pads, and the third (major or minor) comes in last."),
        ("Sounds", "Shimmer, Glass, Cloud, Warm, Dark Drone and Strings are made in PedalBeat. Celli and Contrabass play real recordings (the Cello Section and Contrabass Arco bass kits, downloaded once)."),
        ("Level", "The slider sets the pads' level in the main mix. They fade in with the song and ring out after it."),
    ])

    static let percussion = CardHelp(title: "Percussion", items: [
        ("On / off", "Turns all percussion layers on or off: shaker, tambourine, maracas and clap. Off = drums only."),
        ("Where the parts come from", "Import the folders shaker_songs, tambourine_songs and clap_songs (Artist / Title / Groove A.mid …); each part plays with the song of the same artist and title. **Auto** makes parts for beats without their own, following their hi-hats and backbeats."),
        ("Kit", "The menu next to Auto picks the samples: Drum Kit (the drums' own), FreePats or World."),
        ("Level and switches", "Level of all layers, and a switch for each part the song has. The ⋯ menu removes imported parts."),
        ("Shaker", "Up to three shaker sounds layered, with their own timing. Open the Shaker row; its ? explains each setting."),
    ])
}

// MARK: - Song bar

/// The song's own controls, always visible under the display: previous / next song, its files, its mix
/// and its tempo. Edit Song and Mix Song show their text where it fits ("Edit Song", "Edit", or only the
/// icon); in very narrow windows the tempo goes to a second row.
struct SongBar: View {
    @ObservedObject var model: PedalViewModel
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var narrow: Bool { sizeClass == .compact }
    #else
    private var narrow: Bool { false }
    #endif

    var body: some View {
        if narrow {
            // An iPhone: one row, previous / next and the tempo. Edit Song is in the display (beside the pin), the
            // song's own tempo on a long press of the number.
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    Button { model.step(-1) } label: { Image(systemName: "backward.end.fill").frame(width: 16) }
                        .accessibilityLabel("Previous song")
                    Button { model.step(1) } label: { Image(systemName: "forward.end.fill").frame(width: 16) }
                        .accessibilityLabel("Next song")
                }
                Spacer(minLength: 4)
                TempoControl(model: model, tight: true)
            }
            .lineLimit(1)
            .buttonStyle(PanelButtonStyle(large: true))
        } else {
            wide
        }
    }

    private var wide: some View {
        ViewThatFits(in: .horizontal) {
            row(.full)
            row(.short)
            row(.icon)
            VStack(alignment: .leading, spacing: 8) {
                songButtons(.icon)
                TempoControl(model: model)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .lineLimit(1)
        .buttonStyle(PanelButtonStyle(large: true))
    }

    private enum LabelStyle { case full, short, icon }

    private func row(_ style: LabelStyle) -> some View {
        HStack(spacing: 8) {
            songButtons(style)
            Spacer(minLength: 8)
            TempoControl(model: model)
        }
    }

    private func songButtons(_ style: LabelStyle) -> some View {
        let text = style != .icon
        let short = style == .short
        return HStack(spacing: 8) {
            HStack(spacing: 2) {
                Button { model.step(-1) } label: { Image(systemName: "backward.end.fill").frame(width: 16) }
                    .help("Previous song (in the setlist when one is on)")
                    .accessibilityLabel("Previous song")
                Button { model.step(1) } label: { Image(systemName: "forward.end.fill").frame(width: 16) }
                    .help("Next song (in the setlist when one is on)")
                    .accessibilityLabel("Next song")
            }
            if let s = model.currentSong {
                Button { model.editSong(s) } label: { TopLabel(short ? "Edit" : "Edit Song", "square.and.pencil", text: text) }
                    .help("Choose which file plays as intro, groove, fills, transition and ending")
                    .accessibilityLabel("Edit Song")
            }
        }
        .fixedSize()
    }
}

/// Tempo in one row: − BPM +, Tap, back to the song's tempo (`tight`: on a long press of the number instead).
private struct TempoControl: View {
    @ObservedObject var model: PedalViewModel
    var tight = false

    var body: some View {
        HStack(spacing: 6) {
            Button { model.nudgeTempo(-1) } label: { Image(systemName: "minus").frame(width: 14) }
                .buttonStyle(PanelButtonStyle(large: true))
                .accessibilityLabel("Tempo down")
            TempoValue(model: model, size: 22, stacked: true)
                .frame(minWidth: tight ? 52 : 64)
                .contextMenu {
                    Button { model.resetTempoToSong() } label: { Label("Song's own tempo", systemImage: "arrow.uturn.backward") }
                }
            Button { model.nudgeTempo(1) } label: { Image(systemName: "plus").frame(width: 14) }
                .buttonStyle(PanelButtonStyle(large: true))
                .accessibilityLabel("Tempo up")
            Button { model.tapTempo() } label: { Text("TAP").bold() }
                .buttonStyle(PanelButtonStyle(highlight: true, large: true))
                .help("Tap the tempo")
            if !tight {
                Button { model.resetTempoToSong() } label: { Image(systemName: "arrow.uturn.backward") }
                    .buttonStyle(PanelButtonStyle(large: true))
                    .help("Back to the song's own tempo")
                    .accessibilityLabel("Song tempo")
            }
        }
        .fixedSize()
    }
}

/// The tempo as a number you can type over: click it, type, Return (or click away). Esc cancels.
/// With Sync Tempo to Host on the host sets the tempo, so it only shows it.
struct TempoValue: View {
    @ObservedObject var model: PedalViewModel
    var size: CGFloat = 22
    /// "BPM" under the number (Setup) or beside it (Live).
    var stacked = true
    @State private var editing = false
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
        layout {
            if editing {
                field
            } else {
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    Text("\(Int(model.engine.status.effectiveTempo.rounded()))")
                        .font(.system(size: size, weight: .bold, design: .monospaced))
                }
            }
            Text(editing ? "BPM ↵" : model.hostSync ? "BPM · HOST" : "BPM")
                .font(.system(size: Theme.small(stacked ? 9 : 11), design: .monospaced))
                .foregroundStyle(editing ? Theme.accent : Theme.dim)
        }
        .fixedSize()
        .contentShape(Rectangle())
        .onTapGesture { if !editing && !model.hostSync { begin() } }
        .accessibilityAction { if !editing && !model.hostSync { begin() } }
        .help(model.hostSync ? "The host's tempo (Sync Tempo to Host is on in Settings)"
                             : "PedalBeat's tempo: click to type a new one")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tempo")
        .accessibilityValue("\(Int(model.engine.status.effectiveTempo.rounded())) BPM\(model.hostSync ? ", from the host" : "")")
        .accessibilityHint(model.hostSync ? "" : "Double-tap to type a tempo")
        .accessibilityAddTraits(model.hostSync ? [] : .isButton)
    }

    private var field: some View {
        TextField("BPM", text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: size, weight: .bold, design: .monospaced))
            .multilineTextAlignment(.center)
            .frame(width: size * 2.6)
            .padding(.horizontal, 2)
            .background(Theme.panelHi, in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.accent, lineWidth: 1))
            #if os(iOS)
            .keyboardType(.numberPad)
            #endif
            .focused($focused)
            .onSubmit(commit)
            #if os(macOS)
            .onExitCommand { editing = false }
            #endif
            .onChange(of: focused) { _, f in if !f && editing { commit() } }
    }

    private func begin() {
        text = "\(Int(model.tempo.rounded()))"
        editing = true
        DispatchQueue.main.async { focused = true }
    }

    private func commit() {
        if let bpm = Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) {
            model.setTempo(bpm)
        }
        editing = false
    }
}

/// Master volume (drums, bass and percussion), in Setup's top bar.
/// The levels behind a speaker: tapped, a small mixer drops down with Drums, Bass and Percussion, each a slider
/// standing up. (The master `volume` stays as a parameter for hosts and MIDI.)
struct MasterVolume: View {
    @ObservedObject var model: PedalViewModel
    @State private var shown = false

    var body: some View {
        Button { shown.toggle() } label: {
            Image(systemName: symbol).frame(width: 24)
        }
        .buttonStyle(PanelButtonStyle(large: true))
        .help("Levels: drums, bass and percussion")
        .accessibilityLabel("Levels")
        .task {
            // PEDALBEAT_SHOW=levels (environment, plug-in in the app's process): the mini mixer open, for screenshots.
            guard ProcessInfo.processInfo.environment["PEDALBEAT_SHOW"]?.contains("levels") == true else { return }
            try? await Task.sleep(for: .seconds(4))
            shown = true
        }
        // A drop-down panel of PedalBeat's own, under the speaker (a popover from a plug-in's view is clipped to the
        // plug-in's area and opened off screen). SetupTopBar sits above the views below it (zIndex).
        .overlay(alignment: .topTrailing) {
            if shown {
                levels
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.panelHi, lineWidth: 1))
                    .shadow(color: .black.opacity(0.5), radius: 14, y: 6)
                    .offset(y: max(42, Theme.touch) + 8)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.easeInOut(duration: 0.15), value: shown)
    }

    private var levels: some View {
            VStack(spacing: 12) {
                HStack(alignment: .bottom, spacing: 18) {
                    LevelStrip(title: "Drums", value: Binding(get: { model.drumsVolume }, set: { model.setDrumsVolume($0) }))
                    LevelStrip(title: "Bass", value: Binding(get: { model.bass.faderLevel }, set: { model.bass.setFaderLevel($0) }),
                               off: !model.bass.isOn ? "Off" : nil)
                    LevelStrip(title: "Percussion", value: Binding(get: { model.percVolume }, set: { model.setPercussionVolume($0) }),
                               off: !model.percOn ? "Off" : nil)
                }
                // Every sound of the song (kick, snare … shaker, bass) and its output, kept with the song.
                if let s = model.currentSong {
                    Button {
                        shown = false
                        model.mixSong(s)
                    } label: { Label("Details…", systemImage: "slider.vertical.3") }
                    .buttonStyle(PanelButtonStyle())
                    .help("Every sound of this song on its own: kick, snare, hi-hat … shaker, bass, and their outputs. Kept with the song.")
                }
            }
            .padding(16)
            .fixedSize()
    }

    /// The drums' level shows on the speaker (the bass and percussion are often off).
    private var symbol: String {
        switch model.drumsVolume * model.volume / 0.8 {
        case ..<0.005: "speaker.slash.fill"
        case ..<0.4: "speaker.wave.1.fill"
        case ..<0.9: "speaker.wave.2.fill"
        default: "speaker.wave.3.fill"
        }
    }
}

/// One channel of the mini mixer: its level on top, the slider, its name. "Off" when that part is switched off.
private struct LevelStrip: View {
    let title: String
    @Binding var value: Double
    var off: String? = nil

    var body: some View {
        VStack(spacing: 8) {
            Text(off ?? "\(Int(value * 100))%")
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(off == nil ? Theme.lcdText : Theme.dim)
            VerticalVolumeSlider(value: $value, range: 0...1.5, label: title)
                .opacity(off == nil ? 1 : 0.4)
                .disabled(off != nil)
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(Theme.dim)
        }
        .frame(width: 76)
    }
}

/// A slider standing up: drag up for louder. A mark at 100 % (above it the level is boosted).
private struct VerticalVolumeSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var label = "Level"

    var body: some View {
        GeometryReader { g in
            let h = g.size.height
            let span = range.upperBound - range.lowerBound
            let fraction = (min(max(value, range.lowerBound), range.upperBound) - range.lowerBound) / span
            let unity = (1 - range.lowerBound) / span
            ZStack(alignment: .bottom) {
                Capsule().fill(Theme.panelHi)
                Capsule().fill(Theme.accent).frame(height: max(6, h * fraction))
                Rectangle().fill(Theme.lcdText.opacity(0.6)).frame(width: 30, height: 1.5)
                    .offset(y: -h * unity)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let f = 1 - min(max(v.location.y / h, 0), 1)
                // Snap to 100 % near it.
                var new = range.lowerBound + f * span
                if abs(new - 1) < 0.03 { new = 1 }
                value = new
            })
        }
        .frame(width: 44, height: 200)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue("\(Int(value * 100)) percent")
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: value = min(range.upperBound, value + 0.05)
            case .decrement: value = max(range.lowerBound, value - 0.05)
            @unknown default: break
            }
        }
    }
}
