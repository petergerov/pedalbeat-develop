import SwiftUI
import UniformTypeIdentifiers

enum Theme {
    static let bg = Color(red: 0.07, green: 0.075, blue: 0.085)
    static let panel = Color(red: 0.12, green: 0.125, blue: 0.14)
    static let panelHi = Color(red: 0.17, green: 0.175, blue: 0.19)
    static let lcd = Color(red: 0.05, green: 0.09, blue: 0.08)
    static let lcdText = Color(red: 0.45, green: 1.0, blue: 0.72)
    static let accent = Color(red: 1.0, green: 0.62, blue: 0.18)
    static let dim = Color.white.opacity(0.55)

    #if os(iOS)
    /// Apple's minimum touch target (44 × 44 pt). On the Mac (pointer) controls stay compact.
    static let touch: CGFloat = 44
    #else
    static let touch: CGFloat = 0
    #endif

    /// A small fixed font size (9–11 pt), 2 pt larger on iOS: readable from a metre away on stage.
    static func small(_ size: CGFloat) -> CGFloat {
        #if os(iOS)
        size + 2
        #else
        size
        #endif
    }
}

extension View {
    /// A menu's label for VoiceOver: one element with the choice as its value (otherwise the Mac lists its
    /// icon and its text as two menu buttons). The name is for iOS; the Mac reads the value and the help.
    func menuAccessibility(_ name: String, value: String) -> some View {
        accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityValue(value)
    }

    /// iOS: at least 44 × 44 pt to tap, the look unchanged (the extra is transparent). macOS: unchanged.
    @ViewBuilder func touchTarget() -> some View {
        #if os(iOS)
        frame(minWidth: Theme.touch, minHeight: Theme.touch).contentShape(Rectangle())
        #else
        self
        #endif
    }
}

/// The plugin's version and build time, shown in the UI (to see which build a host loaded).
enum BuildInfo {
    /// The Audio Unit version (`AudioComponents` version, e.g. 65538 = 1.0.2), as hosts see it.
    static let version: String = {
        let info = Bundle(for: PedalBeatAudioUnit.self).infoDictionary
        let ext = info?["NSExtension"] as? [String: Any]
        let attrs = ext?["NSExtensionAttributes"] as? [String: Any]
        let comps = attrs?["AudioComponents"] as? [[String: Any]]
        guard let v = comps?.first?["version"] as? Int else {
            return info?["CFBundleShortVersionString"] as? String ?? "?"
        }
        return "\(v >> 16).\((v >> 8) & 0xFF).\(v & 0xFF)"
    }()

    /// When the plugin binary was built.
    static let built: String = {
        guard let url = Bundle(for: PedalBeatAudioUnit.self).executableURL,
              let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        else { return "" }
        let f = DateFormatter()
        f.dateFormat = "dd.MM.yyyy HH:mm"
        return f.string(from: date)
    }()

    static let label = "PedalBeat \(version)" + (built.isEmpty ? "" : " · \(built)")
}

struct MainView: View {
    @ObservedObject var model: PedalViewModel
    @State private var pendingURLs: [URL] = []
    @State private var askImportMode = false
    @State private var showHelp = false
    /// The beats and songs column folded away (the top bar's sidebar button), kept between sessions.
    @AppStorage("songBrowserHidden") private var browserHidden = false

    /// The beats and songs over PedalBeat from the left (narrow windows, Live); a chosen song or a tap beside closes it.
    @ViewBuilder private func songsOverlay(width: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            if model.showSongs {
                Color.black.opacity(0.5)
                    .padding(-12)
                    .onTapGesture { model.showSongs = false }
                    .transition(.opacity)
                    .accessibilityLabel("Close the beats and songs")
                SongBrowser(model: model, onImport: { model.showImporter = true })
                    .frame(width: min(360, width * 0.88))
                    .background(Theme.bg, in: RoundedRectangle(cornerRadius: 12))
                    .shadow(color: .black.opacity(0.5), radius: 12, x: 4)
                    .transition(.move(edge: .leading))
            }
        }
        .animation(.easeInOut(duration: 0.22), value: model.showSongs)
        .onChange(of: model.selectedSong) { _, _ in model.showSongs = false }
    }

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 720
            Group {
                if let editor = model.kitEditor {
                    // The Kit Editor too takes PedalBeat's place in the window; Back returns.
                    KitEditorView(editor: editor, model: model)
                        .padding(-12)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                } else if let mixer = model.songMixer {
                    // Mix Song takes PedalBeat's place in the window, like the app's Audio Mixer; Back returns.
                    SongMixerView(mixer: mixer, model: model)
                        .padding(-12)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                } else if geo.size.height < MiniView.maxHeight {
                    MiniView(model: model)
                } else if model.liveView {
                    ZStack(alignment: .leading) {
                        LiveView(model: model, compact: compact, showHelp: $showHelp)
                        songsOverlay(width: geo.size.width)
                    }
                } else if compact {
                    // Never wider than the screen (an iPhone): a row that can't shrink must not push the panel past it.
                    // The beats and songs slide in over it from the left (the top bar's sidebar button), as beside it
                    // on a wider screen; choosing one, or a tap beside them, closes them.
                    ZStack(alignment: .leading) {
                        SetupPanel(model: model, showHelp: $showHelp, compact: true, onImport: { model.showImporter = true },
                                   songsOverlay: $model.showSongs)
                            .frame(width: max(0, geo.size.width - 24))
                        songsOverlay(width: geo.size.width)
                    }
                } else {
                    HStack(spacing: 12) {
                        if !browserHidden {
                            SongBrowser(model: model, onImport: { model.showImporter = true })
                                .frame(width: min(320, geo.size.width * 0.34))
                                .transition(.move(edge: .leading).combined(with: .opacity))
                        }
                        SetupPanel(model: model, showHelp: $showHelp, compact: false, onImport: { model.showImporter = true })
                    }
                    .animation(.easeInOut(duration: 0.2), value: browserHidden)
                    // A tap on the song's title: the column opens.
                    .onChange(of: model.showSongs) { _, open in
                        if open { browserHidden = false; model.showSongs = false }
                    }
                }
            }
            .padding(12)
            .animation(.easeInOut(duration: 0.2), value: model.songMixer?.id)
            .animation(.easeInOut(duration: 0.2), value: model.kitEditor?.id)
        }
        // The on-screen keyboard mustn't change the layout: on an iPad in landscape it left less than MiniView's
        // height, MiniView replaced the song list, and the New Setlist dialog typed into went with it.
        .ignoresSafeArea(.keyboard)
        .overlay(alignment: .bottomTrailing) {
            Text(BuildInfo.label)
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(Theme.dim.opacity(0.7))
                .padding(.trailing, 14).padding(.bottom, 2)
                .allowsHitTesting(false)
        }
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .fileImporter(isPresented: $model.showImporter,
                      allowedContentTypes: [.midi, .cakewalkProject, .pedalBeatKit, .pedalBeatSongPack, .pedalBeatSongForms, .pedalBeatExport, .folder],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result, !urls.isEmpty {
                model.importAny(urls) { pendingURLs = $0; askImportMode = true }
            }
        }
        // An export (setlist, song, kit, everything): the user picks where the .pedalbeat file goes.
        .fileExporter(isPresented: Binding(get: { model.pendingExport != nil }, set: { if !$0 { model.pendingExport = nil } }),
                      document: model.pendingExport?.file, contentType: .pedalBeatExport,
                      defaultFilename: model.pendingExport?.name) { result in
            if case .failure(let error) = result { model.importMessage = "Export failed: \(error.localizedDescription)" }
            model.pendingExport = nil
        }
        .confirmationDialog("Import \(pendingURLs.count) MIDI files", isPresented: $askImportMode) {
            Button("One song (intro / main / fill / outro by file name)") { model.importFiles(pendingURLs, asOneSong: true) }
            Button("Each file as its own song") { model.importFiles(pendingURLs, asOneSong: false) }
            Button("Cancel", role: .cancel) {}
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            loadDropped(providers)
            return true
        }
        .sheet(isPresented: $showHelp) { HelpView(isPresented: $showHelp) }
        .sheet(isPresented: $model.showKitManager) { KitManagerView(model: model) }
        .sheet(isPresented: $model.showMIDISettings) { MIDISettingsView(model: model) }
        .sheet(item: $model.songEditor) { SongEditorView(editor: $0, model: model) }
        // PedalBeat Pro: a Pro feature tried after the trial, or About Pro in Settings.
        .sheet(item: Binding(get: { model.pro.prompt }, set: { model.pro.prompt = $0 })) { ProView(pro: model.pro, reason: $0) }
        .task {
            // PEDALBEAT_OPEN_SONG_MIXER=1 (environment, plug-in in the app's process) opens Mix Song, for tests.
            guard ProcessInfo.processInfo.environment["PEDALBEAT_OPEN_SONG_MIXER"] != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            if let s = model.currentSong { model.mixSong(s) }
        }
        .task {
            // PEDALBEAT_SHOW=live / bass / play, combined with commas (environment, plug-in in the app's process): the Live view and / or
            // a running beat after launch, for screenshots.
            guard let show = ProcessInfo.processInfo.environment["PEDALBEAT_SHOW"] else { return }
            try? await Task.sleep(for: .seconds(3))
            // PEDALBEAT_SONG=<title>: that song first (e.g. one of the song pack, with its form).
            if let title = ProcessInfo.processInfo.environment["PEDALBEAT_SONG"],
               let song = model.au.library.songs.first(where: { $0.name == title }) {
                model.select(song)
            }
            // PEDALBEAT_CHART=<title>: that song of the Songs tab with its chords (a song chart, Pro).
            if let title = ProcessInfo.processInfo.environment["PEDALBEAT_CHART"],
               let entry = SongIndex.entries.first(where: { $0.title == title }) {
                model.load(.init(entry: entry, version: .chart))
            }
            if show.contains("live") { model.liveView = true }
            if show.contains("songs") { model.showSongs = true }   // narrow windows: the beats and songs from the left
            if show.contains("songlist") { model.browserMode = .songs }
            if show.contains("setlistmode") { model.browserMode = .setlist }
            if show.contains("bass") {
                // nofollow: the bass section without Bass Follow (no input check), e.g. for store screenshots.
                model.set(.bassOn, 1); model.set(.bassFollow, show.contains("nofollow") ? 0 : 1)
                model.pullParameters(); model.setupTab = .bass
            }
            if show.contains("play") { model.engine.send(.start) }
        }
        .task {
            // PEDALBEAT_DEMO=<MIDI file> (environment, plug-in in the app's process): the website's import demo.
            // PEDALBEAT_SHOW picks the moment: importer (the file picker open), edit (the song as PedalBeat cut it),
            // play (imported and playing), video (import, the cut song, then played through its parts).
            let env = ProcessInfo.processInfo.environment
            guard let path = env["PEDALBEAT_DEMO"] else { return }
            let show = env["PEDALBEAT_SHOW"] ?? ""
            let video = show.contains("video")
            func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
            await wait(3)
            if show.contains("importer") { model.showImporter = true; return }
            model.importFiles([URL(fileURLWithPath: path)], asOneSong: true)
            if video { await wait(3.5) }
            if show.contains("edit") || video {
                model.importMessage = nil
                await wait(0.5)
                if let s = model.currentSong { model.editSong(s) }
                if !video { return }
                await wait(4.5)
                model.songEditor = nil
                await wait(1)
            }
            if show.contains("play") || video {
                model.importMessage = nil
                model.set(.bassOn, 1); model.pullParameters(); model.setupTab = .bass
                model.engine.send(.start)
                guard video else { return }
                await wait(9); model.engine.send(.transition)
                await wait(9); model.engine.send(.fill)
                await wait(5); model.engine.send(.outro)
            }
        }
        .task {
            // PEDALBEAT_TEST_PIN=1 (environment, plug-in in the app's process): checks "Remember for this song" and
            // prints PINTEST lines (song picked here, and changed inside the engine as the pedal does).
            guard ProcessInfo.processInfo.environment["PEDALBEAT_TEST_PIN"] != nil else { return }
            func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
            await wait(4)
            let songs = Array(model.au.library.visibleSongs.prefix(2))
            guard songs.count == 2 else { print("PINTEST FAIL no songs"); return }
            let (a, b) = (songs[0], songs[1])
            var fails = 0
            // Two basses that are always there: the first sampled one for A, a synthesized one for B.
            let bassA = Double(BassKit.count), bassB = 1.0
            @MainActor func check(_ what: String, swing: Double, level: Double) {
                let s = Double(model.engine.parameter(.swing)), l = Double(model.engine.parameter(.drumsVolume))
                let bk = Double(model.engine.parameter(.bassKit))
                let wantBass = abs(level - 0.5) < 0.01 ? bassB : bassA
                let ok = abs(s - swing) < 0.01 && abs(l - level) < 0.01 && bk == wantBass
                if !ok { fails += 1 }
                print("PINTEST \(ok ? "ok" : "FAIL") \(what): swing \(s) level \(l) bass kit \(bk) (want \(swing) \(level) \(wantBass)) pinned \(model.au.currentSongPinned)")
            }
            model.select(a); await wait(0.4)
            if model.au.currentSongPinned { model.pinSong(false) }
            model.set(.swing, 10); model.set(.drumsVolume, 1); model.set(.bassKit, bassA); await wait(0.4)
            model.select(b); await wait(0.4)
            if model.au.currentSongPinned { model.pinSong(false) }
            model.set(.swing, 40); model.set(.drumsVolume, 0.5); model.set(.bassKit, bassB); await wait(0.4)
            model.pinSong(true); await wait(0.4)
            model.select(a); await wait(0.4); check("A after pinned B (general back)", swing: 10, level: 1)
            model.select(b); await wait(0.4); check("B pinned", swing: 40, level: 0.5)
            model.set(.swing, 55); await wait(0.4)
            model.select(a); await wait(0.4); check("A again", swing: 10, level: 1)
            model.engine.setParameter(.song, Float(b.id)); await wait(0.5); check("B by the engine (pedal)", swing: 55, level: 0.5)
            model.engine.setParameter(.song, Float(a.id)); await wait(0.5); check("A by the engine (pedal)", swing: 10, level: 1)
            model.set(.swing, 20); await wait(0.4)
            model.engine.setParameter(.song, Float(b.id)); await wait(0.5); check("B keeps its own", swing: 55, level: 0.5)
            model.engine.setParameter(.song, Float(a.id)); await wait(0.5); check("general follows changes on A", swing: 20, level: 1)
            model.select(b); await wait(0.4)
            model.pinSong(false); await wait(0.4); check("B unpinned: general", swing: 20, level: 1)
            // A host project restored (Loopy Pro, Logic): its values win over the song's pin.
            model.select(b); await wait(0.4)
            model.set(.swing, 40); model.set(.drumsVolume, 0.5); model.set(.bassKit, bassB); await wait(0.4)
            model.pinSong(true); await wait(0.4)
            let project = model.au.fullState
            model.set(.swing, 60); await wait(0.4)          // the pin changes after the project was saved
            model.select(a); await wait(0.4)
            model.au.fullState = project; await wait(0.6); model.pullParameters()
            check("project restored on pinned B: the project's values", swing: 40, level: 0.5)
            print("PINTEST \(model.au.songSettings.pinned(b.key)?.values["swing"] == 60 ? "ok" : "FAIL") B's pin unchanged by the project")
            model.select(a); await wait(0.4)
            model.select(b); await wait(0.4); check("B picked again: its pin", swing: 60, level: 0.5)
            model.pinSong(false); await wait(0.4)
            print("PINTEST done, \(fails) failures")
        }
        .task {
            // PEDALBEAT_OPEN_KIT_EDITOR=1 (environment, plug-in in the app's process) opens the Kit Editor, for tests.
            guard ProcessInfo.processInfo.environment["PEDALBEAT_OPEN_KIT_EDITOR"] != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            model.editKit()
        }
        .task {
            // PEDALBEAT_TEST_DOWNLOAD=<kit id>[,<kit id>…] downloads those kits after launch, for tests.
            guard let ids = ProcessInfo.processInfo.environment["PEDALBEAT_TEST_DOWNLOAD"] else { return }
            try? await Task.sleep(for: .seconds(3))
            await model.loadKitCatalog()
            for id in ids.split(separator: ",") {
                if id == "solitito" { SolititoDownload.start() }   // the chord model (SolititoModel)
                if let item = model.kitCatalog.first(where: { $0.id == id }) { model.downloadKit(item) }
            }
        }
        .alert(model.importMessage ?? "", isPresented: Binding(get: { model.importMessage != nil },
                                                               set: { if !$0 { model.importMessage = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private func loadDropped(_ providers: [NSItemProvider]) {
        let group = DispatchGroup()
        var urls: [URL] = []
        let lock = NSLock()
        for p in providers {
            group.enter()
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url, ["mid", "midi", "smf", "cwp", "pbkit", "pbcp", "pbforms", "pedalbeat"].contains(url.pathExtension.lowercased())
                    || PedalViewModel.isDirectory(url) {
                    lock.lock(); urls.append(url); lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            guard !urls.isEmpty else { return }
            model.importAny(urls) { pendingURLs = $0; askImportMode = true }
        }
    }
}

// MARK: - Song browser

struct SongBrowser: View {
    @ObservedObject var model: PedalViewModel
    var onImport: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Picker("Song List", selection: $model.browserMode) {
                Label("Beats", systemImage: "square.grid.2x2").tag(PedalViewModel.BrowserMode.beats)
                Label("Songs", systemImage: "music.note.list").tag(PedalViewModel.BrowserMode.songs)
                Label("Setlist", systemImage: "list.number").tag(PedalViewModel.BrowserMode.setlist)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .help("Beats: browse grooves by style. Songs: find a popular song and load a matching beat at its tempo. Setlist: your song order for a gig.")

            switch model.browserMode {
            case .beats: BeatsTab(model: model)
            case .songs: SongsTab(model: model)
            case .setlist: SetlistTab(model: model)
            }

            HStack(spacing: 6) {
                Button(action: onImport) {
                    HStack(spacing: 6) {
                        if model.importing { ProgressView().controlSize(.small) }
                        else { Image(systemName: "square.and.arrow.down") }
                        // Narrow (an iPhone): one word, on one line.
                        ViewThatFits(in: .horizontal) {
                            Text(model.importing ? "Importing…" : "Import MIDI, Folder or Kit…").lineLimit(1)
                            Text(model.importing ? "Importing…" : "Import…").lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(PanelButtonStyle())
                .disabled(model.importing)
                .help("Import MIDI files, a folder, a kit, a song pack or an export")
                // Everything of the user's own in one file: setlists, own songs, own kits.
                Button { model.exportAll() } label: { Image(systemName: "square.and.arrow.up") }
                    .buttonStyle(PanelButtonStyle())
                    .disabled(model.importing || !model.hasOwnContent)
                    .help("Export everything of your own in one file: all setlists, your songs and your kits. A backup, or to move to another device: import it there.")
                    .accessibilityLabel("Export all setlists, songs and kits")
                CardHelpButton(topic: "Import and Export") { CardHelpText(help: .importExport) }
            }
        }
        .padding(10)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct SearchField: View {
    let prompt: String
    @Binding var text: String
    var body: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.dim).accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .accessibilityLabel(prompt)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").touchTarget() }
                    .buttonStyle(.plain).foregroundStyle(Theme.dim)
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(8)
        .background(Theme.panelHi, in: RoundedRectangle(cornerRadius: 8))
    }
}

/// The groove library, grouped by genre.
struct BeatsTab: View {
    @ObservedObject var model: PedalViewModel

    var body: some View {
        SearchField(prompt: "Search beats", text: $model.search)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(model.genres, id: \.0) { genre, songs in
                        let open = !model.search.isEmpty || model.expandedGenre == genre
                        Button {
                            withAnimation(.easeOut(duration: 0.15)) {
                                model.expandedGenre = model.expandedGenre == genre ? nil : genre
                            }
                        } label: {
                            HStack {
                                Image(systemName: open ? "chevron.down" : "chevron.right")
                                    .font(.caption.weight(.bold)).frame(width: 14)
                                GroupTitle(genre: genre, imported: model.isUserGroup(songs))
                                Spacer()
                                Text("\(songs.count)").font(.caption).foregroundStyle(Theme.dim)
                            }
                            .padding(.vertical, 7).padding(.horizontal, 6)
                            .frame(minHeight: Theme.touch)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if model.isUserGroup(songs) {
                                Button("Remove “\(genre)”", role: .destructive) { model.removeGroup(genre) }
                            }
                        }
                        if open {
                            ForEach(songs) { song in
                                SongRow(song: song, selected: song.id == model.selectedSong,
                                        edited: model.isEditedFactorySong(song), percussion: model.percussion(for: song))
                                    .id(song.id)
                                    .onTapGesture { model.select(song) }
                                    .accessibilityAction { model.select(song) }
                                    .contextMenu {
                                        AddToSetlistMenuItem(model: model, entry: model.setlistEntry(for: song))
                                        Button("Edit Song…") { model.editSong(song) }
                                        Button("Sounds…") { model.mixSong(song) }
                                        if song.isUser {
                                            Button { model.exportSong(song) } label: { Label("Export…", systemImage: "square.and.arrow.up") }
                                        }
                                        if model.isEditedFactorySong(song) {
                                            Button("Revert to Factory Version", role: .destructive) { model.revertToFactory(song) }
                                        } else if song.isUser {
                                            Button("Remove from list", role: .destructive) { model.remove(song) }
                                        }
                                    }
                            }
                        }
                    }
                    if model.genres.isEmpty, !model.search.isEmpty {
                        VStack(spacing: 8) {
                            Text("No beats match “\(model.search)”.").foregroundStyle(Theme.dim)
                            Button("Search songs instead") {
                                model.songSearch = model.search
                                model.browserMode = .songs
                            }
                            .buttonStyle(.plain).foregroundStyle(Theme.accent)
                        }
                        .font(.callout)
                        .frame(maxWidth: .infinity).padding(.top, 24)
                    }
                }
            }
            .onAppear { proxy.scrollTo(model.selectedSong, anchor: .center) }
        }
    }
}

/// Popular songs (song index). Tapping one loads it at the song's tempo. A song with a bb
/// version (its beat with the song's bass and percussion) and a MIDI version (its own drums) has a row
/// for each; without either, the closest factory groove plays.
struct SongsTab: View {
    @ObservedObject var model: PedalViewModel
    @State private var pickArtist = false

    var body: some View {
        let matches = model.songRows
        HStack(spacing: 6) {
            SearchField(prompt: "Song title or artist", text: $model.songSearch)
            Menu {
                Picker("Version", selection: $model.songSource) {
                    Text("All versions").tag(PedalViewModel.SongVersion?.none)
                    Text("Chords only").tag(PedalViewModel.SongVersion?.some(.chart))
                    // Only where there are such versions (packs PedalBeat installs or the user imports).
                    if model.hasBBSBeats { Text("bb only").tag(PedalViewModel.SongVersion?.some(.bb)) }
                    if model.hasMIDIVersions { Text("MIDI only").tag(PedalViewModel.SongVersion?.some(.midi)) }
                    Text("Own only").tag(PedalViewModel.SongVersion?.some(.own))
                }
                .pickerStyle(.inline)
                Divider()
                Button("All genres") { model.songGenre = nil }
                Divider()
                ForEach(SongIndex.genres, id: \.self) { g in
                    Button {
                        model.songGenre = g
                        if let a = model.songArtist, !SongIndex.artists(inGenre: g).contains(a) {
                            model.songArtist = nil
                        }
                    } label: {
                        if model.songGenre == g { Label(g, systemImage: "checkmark") } else { Text(g) }
                    }
                }
            } label: {
                Image(systemName: model.songGenre == nil && model.songSource == nil
                  ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    .foregroundStyle(model.songGenre == nil && model.songSource == nil ? Theme.dim : Theme.accent)
                    .touchTarget()
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Filter by version and genre")
            .accessibilityLabel("Filter by version and genre")

            Button { pickArtist = true } label: {
                Image(systemName: model.songArtist == nil ? "person" : "person.fill")
                    .foregroundStyle(model.songArtist == nil ? Theme.dim : Theme.accent)
                    .touchTarget()
            }
            .buttonStyle(.plain)
            .help("Filter by artist")
            .accessibilityLabel("Filter by artist")
            .sheet(isPresented: $pickArtist) {
                ArtistFilterView(artists: model.songFilterArtists, selected: model.songArtist) { artist in
                    model.songArtist = artist
                    pickArtist = false
                }
            }
        }
        HStack {
            Text(summary(matches.count)).font(.caption).foregroundStyle(Theme.dim)
            CardHelpButton(topic: "Songs") { CardHelpText(help: .songCharts) }
            Spacer()
            if let a = model.songArtist {
                Button { model.songArtist = nil } label: { Label(a, systemImage: "xmark").font(.caption).lineLimit(1).touchTarget() }
                    .buttonStyle(.plain).foregroundStyle(Theme.accent)
            }
            if let g = model.songGenre {
                Button { model.songGenre = nil } label: { Label(g, systemImage: "xmark").font(.caption) }
                    .buttonStyle(.plain).foregroundStyle(Theme.accent)
            }
            if let v = model.songSource {
                Button { model.songSource = nil } label: { Label(v.label, systemImage: "xmark").font(.caption) }
                    .buttonStyle(.plain).foregroundStyle(Theme.accent)
            }
        }
        .padding(.horizontal, 4)

        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(matches) { row in
                        let r = model.resolve(row)
                        SongIndexRow(entry: row.entry, version: row.version,
                                     beatName: row.version == .bb ? row.entry.style
                                         : r?.song.name.components(separatedBy: " · ").last ?? row.entry.target.groove,
                                     bpm: row.version == .chart ? model.chart(of: row.entry)?.bpm : nil,
                                     percussion: r.map { model.percussion(for: $0.extras ?? $0.song) } ?? [],
                                     selected: model.loadedRow == row)
                            .id(row.id)
                            .onTapGesture { model.load(row) }
                            .accessibilityAction { model.load(row) }
                            .contextMenu {
                                AddToSetlistMenuItem(model: model, entry: model.setlistEntry(for: row))
                            }
                    }
                    if matches.isEmpty {
                        Text("No songs match.").font(.callout).foregroundStyle(Theme.dim)
                            .frame(maxWidth: .infinity).padding(.top, 24)
                    }
                }
            }
            .onAppear { if let r = model.loadedRow { proxy.scrollTo(r.id, anchor: .center) } }
        }
    }

    private func summary(_ n: Int) -> String {
        let filtered = !model.songSearch.isEmpty || model.songGenre != nil || model.songArtist != nil || model.songSource != nil
        return filtered ? "\(n) of \(model.songRows(filtered: false)) songs" : "\(n) songs"
    }
}

/// Pick an artist (interpret) for the Songs tab filter.
private struct ArtistFilterView: View {
    let artists: [String]
    let selected: String?
    var onPick: (String?) -> Void
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    private var matches: [String] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return artists }
        return artists.filter { $0.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Artist").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            SearchField(prompt: "Filter artists", text: $query)
            Button {
                onPick(nil)
            } label: {
                HStack {
                    Text("All artists")
                    Spacer()
                    if selected == nil { Image(systemName: "checkmark") }
                }
                .padding(.vertical, 6).padding(.horizontal, 8)
                .frame(minHeight: Theme.touch)
                .background(selected == nil ? Theme.accent.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(matches, id: \.self) { name in
                        Button {
                            onPick(name)
                        } label: {
                            HStack {
                                Text(name).lineLimit(1)
                                Spacer()
                                if selected == name { Image(systemName: "checkmark") }
                            }
                            .padding(.vertical, 6).padding(.horizontal, 8)
                            .frame(minHeight: Theme.touch)
                            .background(selected == name ? Theme.accent.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if matches.isEmpty {
                        Text("No artists match.").font(.callout).foregroundStyle(Theme.dim)
                            .frame(maxWidth: .infinity).padding(.top, 24)
                    }
                }
            }
        }
        .padding(16)
        .frame(minWidth: 320, idealWidth: 360, minHeight: 420)
        .background(Theme.bg)
        .preferredColorScheme(.dark)
    }
}

struct SongIndexRow: View {
    let entry: SongIndex.Entry
    let version: PedalViewModel.SongVersion
    /// bb: the beat; similar: the factory groove.
    let beatName: String
    /// The tempo it plays at when not the index's (a chart's).
    var bpm: Double? = nil
    /// Its percussion layers that play along.
    var percussion: [PercussionInstrument] = []
    let selected: Bool
    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(entry.title).lineLimit(1)
                    if !percussion.isEmpty {
                        Image(systemName: "hands.clap").font(.caption2).foregroundStyle(Theme.dim)
                            .help("With \(percussion.map { $0.name.lowercased() }.joined(separator: ", "))")
                    }
                }
                HStack(spacing: 4) {
                    if !entry.artist.isEmpty { Text(entry.artist).lineLimit(1) }
                    Text("·")
                    VersionBadge(version: version)
                    Text(detail)
                        .foregroundStyle(version == .similar ? Theme.dim : Theme.lcdText.opacity(0.8))
                        .lineLimit(1)
                }
                .font(.caption).foregroundStyle(Theme.dim)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 0) {
                Text("\(Int(tempo))").font(.callout.monospacedDigit())
                Text("BPM").font(.system(size: Theme.small(9))).foregroundStyle(Theme.dim)
            }
            .frame(width: 34, alignment: .trailing)
        }
        .padding(.vertical, 5).padding(.horizontal, 8)
        .background(selected ? Theme.accent.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .overlay(alignment: .leading) {
            if selected { RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(width: 3).padding(.vertical, 4) }
        }
        .contentShape(Rectangle())
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(entry.title), \(entry.artist), \(version == .own ? "own version" : detail), \(Int(tempo)) BPM")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private var tempo: Double { bpm ?? entry.bpm }

    private var detail: String {
        switch version {
        case .midi: "original drums"
        case .own: "own song"
        case .chart: "chords · \(beatName)"
        default: beatName
        }
    }

    private var help: String {
        let song = "\(entry.title) — \(entry.artist)"
        switch version {
        case .bb: return "\(song): bb beat “\(beatName)” with the song's bass and percussion, at \(Int(entry.bpm)) BPM"
        case .midi: return "\(song): the song's own drums, bass and percussion from its MIDI file, at \(Int(entry.bpm)) BPM"
        case .similar: return "\(song): similar groove \(entry.target.label) at \(Int(entry.bpm)) BPM (no bb or MIDI version)"
        case .own: return "\(song): your own version, its drums, bass and percussion, at \(Int(entry.bpm)) BPM"
        case .chart: return "\(song): its chords and form with the groove “\(beatName)” and a bass along the chords, at \(Int(tempo)) BPM. Follow my guitar knows what comes next; PedalBeat Pro shows the song map."
        }
    }
}

/// Small tag for a Songs-tab row: BB (bb version), MIDI (own drums), OWN (the user's own version), ♪ (its chords) or ≈
/// (similar groove).
private struct VersionBadge: View {
    let version: PedalViewModel.SongVersion
    var body: some View {
        Text(text)
            .font(.system(size: Theme.small(9), weight: .bold, design: .monospaced))
            .padding(.horizontal, 4).padding(.vertical, 1)
            .foregroundStyle(version == .similar ? Theme.dim : Theme.accent)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(version == .similar ? Theme.dim : Theme.accent, lineWidth: 0.5))
    }
    private var text: String {
        switch version {
        case .bb: "BB"
        case .midi: "MIDI"
        case .similar: "≈"
        case .own: "OWN"
        case .chart: "♪"
        }
    }
}

/// Group header: imported packs show "Pack › Style" as a small pack line above the style.
struct GroupTitle: View {
    let genre: String
    let imported: Bool
    var body: some View {
        let parts = genre.components(separatedBy: " › ")
        HStack(spacing: 6) {
            if imported { Image(systemName: "folder").font(.caption).foregroundStyle(Theme.accent) }
            if parts.count >= 2 {
                VStack(alignment: .leading, spacing: 0) {
                    Text(parts[0]).font(.caption2).foregroundStyle(Theme.dim).lineLimit(1)
                    Text(parts.dropFirst().joined(separator: " › ")).font(.headline).lineLimit(1)
                }
            } else {
                Text(genre).font(.headline).lineLimit(1)
            }
        }
    }
}

struct SongRow: View {
    let song: SongInfo
    let selected: Bool
    var edited = false
    /// Plays imported percussion layers (shaker, tambourine, clap) with its drums.
    var percussion: [PercussionInstrument] = []
    var body: some View {
        HStack(spacing: 8) {
            Text(song.name.components(separatedBy: " · ").last ?? song.name)
                .lineLimit(1)
            if edited {
                Image(systemName: "pencil").font(.caption2).foregroundStyle(Theme.accent)
                    .help("Edited version of a factory song")
            }
            if song.hasBass {
                Image(systemName: "guitars").font(.caption2).foregroundStyle(Theme.dim)
                    .help("Plays a bass line with the drums")
            }
            if !percussion.isEmpty {
                Image(systemName: "hands.clap").font(.caption2).foregroundStyle(Theme.dim)
                    .help("Plays \(percussion.map { $0.name.lowercased() }.joined(separator: ", ")) with the drums")
            }
            Spacer(minLength: 4)
            Text(song.timeSignature).font(.caption2.monospaced()).foregroundStyle(Theme.dim)
            Text("\(Int(song.tempo))").font(.caption.monospacedDigit()).foregroundStyle(Theme.dim)
                .frame(width: 30, alignment: .trailing)
        }
        .padding(.vertical, 6).padding(.leading, 26).padding(.trailing, 6)
        .background(selected ? Theme.accent.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .overlay(alignment: .leading) {
            if selected { RoundedRectangle(cornerRadius: 2).fill(Theme.accent).frame(width: 3).padding(.vertical, 4) }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private var accessibilityText: String {
        var parts = [song.name.components(separatedBy: " · ").last ?? song.name, song.timeSignature, "\(Int(song.tempo)) BPM"]
        if song.hasBass { parts.append("with bass") }
        if !percussion.isEmpty { parts.append("with " + percussion.map { $0.name.lowercased() }.joined(separator: ", ")) }
        if edited { parts.append("edited") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Pedal panel

/// "Remember for this song": pinned, the song brings back its kits, levels and feel whenever it is selected (also
/// by the pedal, MIDI or a setlist); changes made while it is selected are kept for it. Unpinned songs share the
/// general settings.
struct SongPinButton: View {
    @ObservedObject var model: PedalViewModel
    let song: SongInfo

    var body: some View {
        // The shown song's own pin (the view redraws whenever the model changes, e.g. `songPinned`).
        let on = model.au.songSettings.isPinned(song.key)
        Button { model.pinSong(!on) } label: {
            Image(systemName: on ? "pin.fill" : "pin")
                .font(.system(size: 15, weight: .semibold))
                .rotationEffect(.degrees(on ? 0 : 45))
                .foregroundStyle(on ? Theme.accent : Theme.lcdText.opacity(0.45))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
                .touchTarget()
        }
        .buttonStyle(.plain)
        .help(on ? "Remembered for this song: its drum kit, bass, percussion, levels and feel come back whenever it is selected. Click to use the general settings again."
                 : "Remember for this song: keep the drum kit, bass, percussion, levels and feel set now, and bring them back whenever this song is selected.")
        .accessibilityLabel("Remember settings for this song")
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct StatusDisplay: View {
    @ObservedObject var model: PedalViewModel
    let status: EngineStatus
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var narrow: Bool { sizeClass == .compact }
    #else
    private var narrow: Bool { false }
    #endif

    var body: some View {
        let song = model.currentSong
        let playingSong = status.song >= 0 && status.state != .stopped ? model.au.library.song(at: status.song) : nil
        let shown = playingSong ?? song
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(shown?.name.components(separatedBy: " · ").last ?? "—")
                    .font(.system(size: 24, weight: .semibold, design: .monospaced))
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .layoutPriority(1)
                    .onTapGesture { model.showSongs = true }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Opens the beats and songs")
                // The pin is the selected song's (not shown while another song still plays out).
                if let song, shown?.id == song.id { SongPinButton(model: model, song: song) }
                // Narrow (an iPhone): Edit Song here; the row under the display keeps the tempo.
                if narrow, let song, shown?.id == song.id {
                    Button { model.editSong(song) } label: {
                        Image(systemName: "square.and.pencil").font(.system(size: 15)).touchTarget()
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.lcdText.opacity(0.7))
                    .accessibilityLabel("Edit Song")
                }
                Spacer(minLength: 4)
                // Narrow: only its symbol, so the song's name has the room (VoiceOver still reads the state).
                StateBadge(status: status, iconOnly: narrow)
            }
            HStack(spacing: 10) {
                if let e = model.loadedEntry, shown?.id == model.selectedSong {
                    Text("♪ \(e.title)").font(.system(size: 13, weight: .bold, design: .monospaced)).lineLimit(1)
                }
                Text(shown?.genre ?? "").font(.system(size: 13, design: .monospaced))
                Text(shown?.timeSignature ?? "").font(.system(size: 13, design: .monospaced))
                if let playingSong, playingSong.id != model.selectedSong, let next = song {
                    Text("NEXT ▸ \(next.name.components(separatedBy: " · ").last ?? "")")
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(Theme.accent)
                }
                Spacer()
                pendingBadge
            }
            .opacity(0.8)
            HStack(spacing: 6) {
                BeatDots(status: status, size: 14, spacing: 6)
                Spacer()
                if status.bassFollow {
                    // Narrow (an iPhone): the hint goes first, the chord and the level stay.
                    ViewThatFits(in: .horizontal) {
                        followRow(status, hint: true)
                        followRow(status, hint: false)
                    }
                }
                if status.state != .stopped {
                    Text("BAR \(status.bar + 1)/\(max(status.barsInPattern, 1))")
                        .font(.system(size: 13, design: .monospaced))
                }
                LevelMeter(level: status.level, label: "Output level").frame(width: 60, height: 8)
            }
            PartSelector(model: model, status: status)
            // Under the parts: the section playing, the song's timeline, the section's chords in order.
            SongPositionView(model: model, status: status)
        }
        .foregroundStyle(Theme.lcdText)
        .padding(14)
        .background(Theme.lcd, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.lcdText.opacity(0.18)))
    }

    /// FOLLOW, the chord, where the guitar comes from (or why none does), its level.
    private func followRow(_ status: EngineStatus, hint: Bool) -> some View {
        HStack(spacing: 6) {
                    Text("FOLLOW \(followChord(status))")
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(Theme.accent)
                        .fixedSize()
                    let input = model.au.inputStatus
                    if !hint {
                    } else if status.guitarLevel > 0.02 {
                        Text(input.source == .trackInput ? "GTR · IN" : "GTR · SC")
                            .font(.system(size: Theme.small(11), weight: .bold, design: .monospaced))
                            .foregroundStyle(Theme.dim)
                            .help(input.source == .trackInput
                                  ? "Follow my guitar hears this track's own audio."
                                  : "Follow my guitar hears the Side Chain.")
                    } else {
                        Text(noGuitarHint(input))
                            .font(.system(size: Theme.small(11), design: .monospaced))
                            .foregroundStyle(Theme.dim)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .help("Follow my guitar needs guitar audio or MIDI chord notes. Input check… under Follow my guitar (Bass & Pads tab) shows what arrives, with How to Connect for Logic, AUM and Loopy Pro.")
                    }
                    // The guitar's level, also while stopped (tune, check the input).
                    LevelMeter(level: status.guitarLevel, label: "Guitar level", color: Theme.accent)
                        .frame(width: 40, height: 8)
        }
    }

    /// Playing: the chord the bass follows. Stopped: the chord heard now (guitar or MIDI), so it can be checked
    /// before the song starts.
    private func followChord(_ status: EngineStatus) -> String {
        guard status.state == .stopped else { return status.followChord }
        return model.engine.bassFollowHeard?.chord.name ?? "—"
    }

    private func noGuitarHint(_ input: InputStatus) -> String {
        if model.hostHasMixer { return "no GTR · choose an input (Audio…)" }
        return switch input.sideChainResult {
        case nil: "no GTR · host sends no audio"
        case noErr?: "no GTR · Side Chain silent"
        default: "no GTR · no Side Chain"
        }
    }

    @ViewBuilder private var pendingBadge: some View {
        if status.pendingOutro { Text("OUTRO QUEUED").font(.caption.monospaced().bold()).foregroundStyle(.pink) }
        else if status.pendingTransition { Text("TRANSITION QUEUED").font(.caption.monospaced().bold()).foregroundStyle(Theme.accent) }
        else if status.pendingFill { Text("FILL QUEUED").font(.caption.monospaced().bold()).foregroundStyle(Theme.accent) }
    }
}

/// The beats of the bar, the current one lit (the one accented). VoiceOver: "Beat 2 of 4".
struct BeatDots: View {
    let status: EngineStatus
    var size: CGFloat = 14
    var spacing: CGFloat = 6

    var body: some View {
        let count = max(status.beatsPerBar, 1)
        let running = status.state != .stopped && status.state != .paused
        HStack(spacing: spacing) {
            ForEach(0..<count, id: \.self) { b in
                let lit = running && b == status.beat
                Circle()
                    .fill(lit ? (b == 0 ? Theme.accent : Theme.lcdText) : Theme.lcdText.opacity(0.15))
                    .frame(width: size, height: size)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Beat")
        .accessibilityValue(running ? "\(status.beat + 1) of \(count)" : "\(count) beats per bar")
    }
}

struct LevelMeter: View {
    let level: Float
    var label = "Level"
    var color = Theme.lcdText
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.12))
                Capsule().fill(level > 0.95 ? Color.red : color)
                    .frame(width: g.size.width * CGFloat(min(level, 1)))
            }
        }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(level > 0.0005 ? "\(Int((20 * log10(Double(level))).rounded())) dB" : "silent")
    }
}

struct PartSelector: View {
    @ObservedObject var model: PedalViewModel
    let status: EngineStatus
    var body: some View {
        let count = status.state == .stopped ? (model.currentSong?.partCount ?? 1) : max(status.partCount, 1)
        HStack(spacing: 6) {
            Text("PARTS").font(.system(size: Theme.small(11), weight: .bold, design: .monospaced)).opacity(0.6)
            ForEach(0..<count, id: \.self) { i in
                let active = status.state != .stopped && status.part == i
                Button { model.gotoPart(i) } label: {
                    Text("\(i + 1)")
                        .font(.system(size: Theme.touch > 0 ? 17 : 14, weight: .bold, design: .monospaced))
                        .frame(width: max(34, Theme.touch), height: Theme.touch > 0 ? 36 : 24)
                        .background(active ? Theme.lcdText : Theme.lcdText.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                        .foregroundStyle(active ? Theme.lcd : Theme.lcdText)
                        .touchTarget()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Part \(i + 1)\(active ? ", playing" : "")")
                .help("Transition to part \(i + 1)")
            }
            Spacer()
        }
    }
}

/// Setup's top row: the view (Live) on the left, Settings and Help on the right.
struct SetupTopBar: View {
    @ObservedObject var model: PedalViewModel
    @Binding var showHelp: Bool
    /// The beats and songs column beside Setup is hidden (nil: no column beside it, the narrow layout).
    var browserHidden: Binding<Bool>? = nil

    var body: some View {
        // Live and Audio Mixer with their names where the row has room, as icons on an iPhone: the row must never
        // be wider than the screen (it widened the whole panel past the edge).
        ViewThatFits(in: .horizontal) {
            row(labels: true)
            row(labels: false)
        }
    }

    private func row(labels: Bool) -> some View {
        HStack(spacing: 8) {
            if let browserHidden {
                Button { browserHidden.wrappedValue.toggle() } label: { Image(systemName: "sidebar.left") }
                    .buttonStyle(PanelButtonStyle(large: true))
                    .help(browserHidden.wrappedValue ? "Show the beats and songs" : "Hide the beats and songs")
                    .accessibilityLabel(browserHidden.wrappedValue ? "Show the beats and songs" : "Hide the beats and songs")
            }
            Button { model.liveView = true } label: { TopLabel("Live", "music.mic", text: labels).fixedSize() }
                .buttonStyle(PanelButtonStyle(highlight: true, large: true))
                .help("The stage view: song, parts, pedal and tempo, large. Kept with the project.")
                .accessibilityLabel("Live")
            if model.hostHasMixer {
                // The app's mixer: the guitar and vocal inputs, plugins and sends of the whole rig.
                Button { model.openAudioMixer() } label: {
                    TopLabel("Audio Mixer", "slider.horizontal.below.square.and.square.filled", text: labels).fixedSize()
                }
                .buttonStyle(PanelButtonStyle(large: true, emphasis: true))
                .help("The app's audio mixer: plugins, sends, inputs for guitar and vocals")
                .accessibilityLabel("Audio Mixer")
            }
            Spacer(minLength: 4)
            MasterVolume(model: model)
            SettingsButtons(model: model, showHelp: $showHelp)
        }
    }
}

/// Settings (gear) and Help (?), at the top of Setup and Live: icon and text, icons only when narrow.
struct SettingsButtons: View {
    @ObservedObject var model: PedalViewModel
    @Binding var showHelp: Bool

    var body: some View {
        ViewThatFits(in: .horizontal) {
            buttons(text: true)
            buttons(text: false)
        }
    }

    private func buttons(text: Bool) -> some View {
        HStack(spacing: 6) {
            Button { model.showMIDISettings = true } label: { TopLabel("Settings", "gearshape.fill", text: text) }
                .help("Settings: host tempo and transport, pedals and MIDI (Learn), MIDI out")
                .accessibilityLabel("Settings")
            Button { showHelp = true } label: { TopLabel("Help", "questionmark.circle.fill", text: text) }
                .help("How the pedal, MIDI and Follow my guitar work")
                .accessibilityLabel("Help")
        }
        .buttonStyle(PanelButtonStyle(large: true))
        .fixedSize()
    }
}

/// A top-row button's label: icon and text, or the icon alone where the row is narrow.
struct TopLabel: View {
    let title: String
    let symbol: String
    var text = true
    init(_ title: String, _ symbol: String, text: Bool = true) {
        self.title = title; self.symbol = symbol; self.text = text
    }

    var body: some View {
        if text { Label(title, systemImage: symbol) } else { Image(systemName: symbol) }
    }
}

extension UTType {
    /// Cakewalk SONAR / Cakewalk by BandLab project: its MIDI is imported (`CWP2MIDI`). A hidden feature: the
    /// picker and drag and drop take it, the UI doesn't mention it.
    static let cakewalkProject = UTType(filenameExtension: "cwp", conformingTo: .data) ?? .data

    /// PedalBeat drum kit (.pbkit): a CAF file with an embedded kit manifest.
    static let pedalBeatKit = UTType(exportedAs: "com.pedalbeat.kit", conformingTo: .data)
    /// PedalBeat song pack (.pbcp): songs with their bass and percussion (`ContentPack`).
    static let pedalBeatSongPack = UTType(exportedAs: "com.pedalbeat.songpack", conformingTo: .data)
    /// Local Ultimate Guitar section names for known MIDI hashes (`SongForms`).
    static let pedalBeatSongForms = UTType(exportedAs: "com.pedalbeat.songforms", conformingTo: .data)
}

struct KitMenu: View {
    @ObservedObject var model: PedalViewModel
    var body: some View {
        Menu {
            let drumKits = model.sampleKits.filter { $0.manifest.isDrumKit }
            // Synthesized kits are off for now (`Kits.offered`); they show only while no sampled drum kit is there.
            if Kits.offered || drumKits.isEmpty {
                Section("Synthesized") {
                    ForEach(0..<Kits.all.count, id: \.self) { i in kitButton(i, Kits.names[i]) }
                }
            }
            // Your own kits (made in the Kit Editor) first, then the ones on this device (built in, downloaded,
            // installed or imported), then the ones to download.
            let own = drumKits.filter(\.isOwnKit)
            let installed = drumKits.filter { !$0.isOwnKit }
            if !own.isEmpty {
                Section("My Kits") {
                    ForEach(own, id: \.id) { k in sampledButton(k) }
                }
            }
            if !installed.isEmpty {
                Section("Installed") {
                    ForEach(installed, id: \.id) { k in sampledButton(k) }
                }
            }
            KitDownloadSection(model: model, bass: false)
            Divider()
            Button { model.editKit() } label: { Label("Edit Kit…", systemImage: "slider.horizontal.2.square") }
                .disabled(!model.canEditKit)
            Button { model.showImporter = true } label: { Label("Import Kit…", systemImage: "square.and.arrow.down") }
            Button { model.showKitManager = true } label: { Label("Manage Kits…", systemImage: "info.circle") }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "circle.grid.cross")
                Text(model.kitName).lineLimit(1)
                if let p = model.downloadProgress(bass: false) {
                    Text("\(Int(p * 100)) %").font(.caption.monospacedDigit()).foregroundStyle(Theme.dim)
                } else if model.kitLoading {
                    ProgressView().controlSize(.small)
                }
            }
            .menuAccessibility("Drum kit", value: model.kitName)
        }
        .menuStyle(.button)
        .buttonStyle(PanelButtonStyle())
        .frame(maxWidth: 200)
        .help("Drum kit: your own kits, the installed ones, and more to download under Get More Kits.")
        .task { await model.loadKitCatalog() }
    }

    private func kitButton(_ index: Int, _ name: String) -> some View {
        Button { model.selectKit(index) } label: {
            if index == model.kit { Label(name, systemImage: "checkmark") } else { Text(name) }
        }
    }

    @ViewBuilder private func sampledButton(_ k: KitManager.Installed) -> some View {
        if let idx = model.sampleKits.firstIndex(where: { $0.id == k.id }) {
            kitButton(Kits.all.count + idx, k.name)
        }
    }
}

extension KitManager.Installed {
    /// A kit made in the Kit Editor (`KitEditor`: id "user.…", with the user's kits).
    var isOwnKit: Bool { removable && id.hasPrefix("user.") }
}

/// Mix Song session — mirrors `SongEditor` as the sheet identity for Mix Song.
@MainActor
final class SongMixer: Identifiable {
    let id = UUID()
    let key: String
    let name: String
    /// Drum voices the song plays (its patterns, accent crash and kick, percussion layers), in kit order.
    let voices: [Drum]
    /// The song has a bass line.
    let hasBass: Bool
    init(key: String, name: String, voices: [Drum], hasBass: Bool) {
        self.key = key; self.name = name; self.voices = voices; self.hasBass = hasBass
    }
}

/// Console mixer for one song (opened like Edit Song).
struct SongMixerView: View {
    let mixer: SongMixer
    @ObservedObject var model: PedalViewModel
    /// The faders take the height the window gives them.
    @State private var faderHeight: CGFloat = 220

    private let stripWidth: CGFloat = 78

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { model.songMixer = nil } label: {
                    Label("Back", systemImage: "chevron.left")
                        .font(.headline)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Color.white.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Back to PedalBeat")
                Text("Sounds").font(.title2.bold())
                VStack(alignment: .leading, spacing: 1) {
                    Text(mixer.name).font(.title3).lineLimit(1)
                    Text("kept with this song").font(.caption).foregroundStyle(Theme.dim)
                }
                .foregroundStyle(Theme.dim)
                CardHelpButton(topic: "Sounds") { CardHelpText(help: help) }
                Spacer()
                Text(model.kitName)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Theme.panelHi, in: Capsule())
                if showsBass { BassKitMenu(bass: model.bass, model: model) }
                Button("Edit Kit…") {
                    model.songMixer = nil
                    model.editKit()
                }
                .buttonStyle(PanelButtonStyle())
                .disabled(!model.canEditKit)
                .help("Your own kit from this one: per instrument another kit's sound or your sample, tuning, pan, level")
                Button("Reset") { model.resetMixGains() }
                    .buttonStyle(PanelButtonStyle())
                    .help("All faders back to 0 dB for this song")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .background(Theme.panel)

            TimelineView(.periodic(from: .now, by: 1.0 / 30.0)) { _ in
                ScrollView(.horizontal, showsIndicators: true) {
                    HStack(alignment: .bottom, spacing: 0) {
                        ForEach(Array(mixer.voices.enumerated()), id: \.element.rawValue) { i, drum in
                            let bus = MixBus.forDrum(drum)
                            let group = MixBus.group(drum)
                            if i > 0, MixBus.group(mixer.voices[i - 1]) != group {
                                Rectangle()
                                    .fill(Color.white.opacity(0.12))
                                    .frame(width: 1, height: faderHeight + 110)
                                    .padding(.horizontal, 4)
                            }
                            MixerChannelStrip(
                                title: shortName(drum),
                                bus: group,
                                gain: Binding(
                                    get: { model.mixGains[drum.rawValue] },
                                    set: { model.setMixGain(drum, $0) }
                                ),
                                level: Double(model.engine.channelLevel(drum)),
                                width: stripWidth,
                                faderHeight: faderHeight,
                                output: output(bus)
                            )
                        }
                        if showsBass {
                        Rectangle()
                            .fill(Color.white.opacity(0.18))
                            .frame(width: 1, height: faderHeight + 110)
                            .padding(.horizontal, 6)
                        MixerChannelStrip(
                            title: "BASS",
                            bus: MixBus.bass.displayName,
                            gain: Binding(
                                get: { model.bass.faderLevel },
                                set: { model.bass.setFaderLevel($0) }
                            ),
                            level: Double(model.engine.bassChannelLevel()),
                            width: stripWidth,
                            faderHeight: faderHeight,
                            gainRange: 0...1.5,
                            muted: model.bass.muted,
                            onMuteToggle: { model.bass.setMuted(!model.bass.muted) },
                            output: output(.bass)
                        )
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 16)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                // The strip's parts around the fader (bus, dB, level, mute, name) and the padding take ~200 pt.
                faderHeight = min(max(h - 210, 140), 520)
            }
            .background(
                LinearGradient(
                    colors: [Color(red: 0.09, green: 0.095, blue: 0.11), Color(red: 0.05, green: 0.055, blue: 0.065)],
                    startPoint: .top, endPoint: .bottom)
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg)
        .preferredColorScheme(.dark)
    }

    private var showsBass: Bool { mixer.hasBass && model.bass.isOn }

    /// The channel's output switch: Percussion and Bass (none for the single-output Music Effect).
    private func output(_ bus: MixBus) -> MixerOutputSwitch? {
        guard model.hasOwnOutputs, bus != .main else { return nil }
        return MixerOutputSwitch(bus: bus, own: model.isOwnOutput(bus)) { model.setOwnOutput(bus, $0) }
    }

    /// Behind the "?" next to the title.
    private var help: CardHelp {
        var items: [(lead: String, text: LocalizedStringKey)] = [
            ("Levels", "The levels of the voices this song plays. Double-tap a fader for 0 dB. Drum levels are stored with the song."),
            ("Reset", "All faders back to 0 dB for this song."),
        ]
        if model.hasOwnOutputs {
            items.append(("Main / Own", "PedalBeat has three outputs: Main (the drums), Percussion and Bass. **Own** puts Percussion or Bass on its own output only, for plugins of its own: in a DAW on that output's channel, in the PedalBeat app in its Audio Mixer."))
            items.append(("In Logic", "PedalBeat Drums › Multi-Output; Percussion is on outputs 3–4, Bass on 5–6 (the + on the channel strip adds them)."))
        }
        if mixer.hasBass {
            items.append(("Bass", model.bass.isOn ? "Level, mute, meter and its own output."
                                                  : "Bass is off in the Bass & Pads tab: turn it on there to mix the bass."))
        }
        return CardHelp(title: "Sounds", items: items)
    }

    private func shortName(_ drum: Drum) -> String {
        switch drum {
        case .kick: "KICK"
        case .snare: "SNR"
        case .rim: "RIM"
        case .clap: "CLAP"
        case .hatClosed: "HH C"
        case .hatPedal: "HH P"
        case .hatOpen: "HH O"
        case .ride: "RIDE"
        case .rideBell: "BELL"
        case .crash: "CRSH"
        case .tomHigh: "TOM H"
        case .tomMid: "TOM M"
        case .tomLow: "TOM L"
        case .cowbell: "COW"
        case .shaker: "SHAK"
        case .tambourine: "TAMB"
        case .brushSweep: "SWEEP"
        case .maracas: "MARA"
        }
    }
}

/// One mixer channel: bus tag, level meter + fader, scribble strip.
/// A mixer channel's output: Main, or its own output (`MixBus`: Percussion or Bass).
struct MixerOutputSwitch {
    let bus: MixBus
    let own: Bool
    let set: (Bool) -> Void
}

/// Main / Own toggle above a channel strip.
struct MixerOutputButton: View {
    let output: MixerOutputSwitch

    var body: some View {
        Button { output.set(!output.own) } label: {
            Text(output.own ? "OWN" : "MAIN")
                .font(.system(size: 8, weight: .bold, design: .rounded))
                .tracking(0.6)
                .frame(width: 40, height: 15)
                .foregroundStyle(output.own ? Color.black : Theme.dim)
                .background(output.own ? Theme.accent : Color.white.opacity(0.08), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(output.bus.displayName) output")
        .accessibilityValue(output.own ? "own output" : "main mix")
        .help(output.own
              ? "\(output.bus.displayName) plays only on its own output \"\(output.bus.displayName)\" (not in the main mix). Click for the main mix."
              : "\(output.bus.displayName) plays in the main mix. Click to put it on its own output \"\(output.bus.displayName)\" for plugins.")
    }
}

struct MixerChannelStrip: View {
    let title: String
    let bus: String
    @Binding var gain: Double
    var level: Double = 0   // 0…1 peak meter
    var width: CGFloat = 72
    var faderHeight: CGFloat = 220
    var gainRange: ClosedRange<Double> = 0...2
    var muted: Bool = false
    var onMuteToggle: (() -> Void)? = nil
    var output: MixerOutputSwitch? = nil

    private var gainDbText: String {
        if muted || gain <= 0.0001 { return "−∞" }
        return String(format: "%+.1f", 20 * log10(gain))
    }

    private var levelDbText: String {
        if level <= 0.0005 { return "—" }
        return String(format: "%.0f", 20 * log10(max(level, 0.0001)))
    }

    var body: some View {
        VStack(spacing: 8) {
            Text(bus)
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .tracking(0.6)
                .foregroundStyle(Theme.accent.opacity(0.85))
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            if let output { MixerOutputButton(output: output) }

            Text(gainDbText)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(gain > 1.01 && !muted ? Theme.accent : Color.white.opacity(0.85))
                .frame(height: 16)

            HStack(alignment: .bottom, spacing: 6) {
                ChannelLevelMeter(level: level, height: faderHeight)
                    .frame(width: 12, height: faderHeight)
                VerticalFader(value: $gain, range: gainRange, height: faderHeight,
                              accessibilityName: "\(title) level", accessibilityText: muted ? "muted" : "\(gainDbText) dB")
                    .frame(width: 36, height: faderHeight)
                    .opacity(muted ? 0.45 : 1)
            }

            Text(levelDbText)
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundStyle(level > 0.85 ? Color.red.opacity(0.9) : Theme.dim)
                .frame(height: 12)

            Text(muted ? "MUTE" : (abs(gain - 1) < 0.02 ? "0 dB" : "\(Int((gain * 100).rounded()))%"))
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(muted ? Theme.accent : Theme.dim)

            if let onMuteToggle {
                Button(action: onMuteToggle) {
                    Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .foregroundStyle(muted ? Theme.accent : Theme.dim)
                .help(muted ? "Unmute" : "Mute")
                .accessibilityLabel(muted ? "Unmute \(title)" : "Mute \(title)")
            }

            Text(title)
                .font(.system(size: 10, weight: .heavy, design: .rounded))
                .tracking(0.4)
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 4))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 10)
        .frame(width: width)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color(red: 0.14, green: 0.145, blue: 0.16))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.white.opacity(0.06), lineWidth: 1))
        )
        .padding(.horizontal, 3)
    }
}

/// Vertical LED-style peak meter for a mixer channel (0…1).
struct ChannelLevelMeter: View {
    var level: Double
    var height: CGFloat

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let t = min(max(level, 0), 1)
            ZStack(alignment: .bottom) {
                Capsule()
                    .fill(Color.black.opacity(0.55))
                    .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 1))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.2, green: 0.85, blue: 0.35),
                                Color(red: 0.95, green: 0.85, blue: 0.2),
                                Color(red: 1.0, green: 0.25, blue: 0.2),
                            ],
                            startPoint: .bottom, endPoint: .top)
                    )
                    .frame(height: max(2, CGFloat(t) * h))
                    .padding(1.5)
            }
        }
        .frame(height: height)
    }
}

/// Vertical console fader (0…2 linear gain, unity at mid-ish visually mapped).
struct VerticalFader: View {
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...2
    var height: CGFloat = 220
    /// For VoiceOver: what it sets (the channel) and its value as shown.
    var accessibilityName = "Level"
    var accessibilityText = ""

    private var span: Double { range.upperBound - range.lowerBound }

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let w = geo.size.width
            let t = CGFloat((value - range.lowerBound) / span) // 0…1
            let y = (1 - t) * (h - 18) // thumb top

            ZStack(alignment: .top) {
                // Slot
                Capsule()
                    .fill(Color.black.opacity(0.55))
                    .frame(width: 10)
                    .frame(maxHeight: .infinity)
                    .overlay(
                        Capsule().stroke(Color.white.opacity(0.08), lineWidth: 1)
                    )

                // Fill from bottom up to unity-ish color
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [Theme.accent.opacity(0.3), Theme.accent],
                                startPoint: .bottom, endPoint: .top)
                        )
                        .frame(width: 6, height: max(4, t * (h - 18) + 9))
                }

                // Tick marks (unity ≈ 0.5 of 0…2 → mid)
                ForEach([0.0, 0.25, 0.5, 0.75, 1.0], id: \.self) { mark in
                    let my = (1 - mark) * (h - 18) + 9
                    Rectangle()
                        .fill(Color.white.opacity(mark == 0.5 ? 0.45 : 0.15))
                        .frame(width: mark == 0.5 ? 22 : 14, height: 1)
                        .position(x: w / 2, y: my)
                }

                // Cap / thumb
                RoundedRectangle(cornerRadius: 3)
                    .fill(
                        LinearGradient(
                            colors: [Color(white: 0.75), Color(white: 0.35)],
                            startPoint: .top, endPoint: .bottom)
                    )
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.black.opacity(0.5), lineWidth: 0.5))
                    .frame(width: 28, height: 18)
                    .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                    .offset(y: y)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let y = min(max(g.location.y - 9, 0), h - 18)
                        let nt = 1 - Double(y / (h - 18))
                        value = min(max(range.lowerBound + nt * span, range.lowerBound), range.upperBound)
                    }
            )
            .onTapGesture(count: 2) {
                value = 1 // unity
            }
        }
        .frame(height: height)
        .help("Drag to set level · double-tap for 0 dB")
        .accessibilityElement()
        .accessibilityLabel(accessibilityName)
        .accessibilityValue(accessibilityText)
        .accessibilityAdjustableAction { direction in
            let step = span / 40
            switch direction {
            case .increment: value = min(value + step, range.upperBound)
            case .decrement: value = max(value - step, range.lowerBound)
            @unknown default: break
            }
        }
    }
}

struct KitManagerView: View {
    @ObservedObject var model: PedalViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Drum Kits").font(.title2.bold())
                Spacer()
                if let s = model.currentSong {
                    Button { model.mixSong(s); dismiss() } label: { Label("Sounds…", systemImage: "slider.vertical.3") }
                }
                Button { model.showImporter = true; dismiss() } label: { Label("Import Kit…", systemImage: "square.and.arrow.down") }
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Text("Sampled kits are .pbkit files. Import them here, from the kit menu, or by dragging them onto the plugin. They are stored with the plugin and saved projects refer to them by name.")
                .font(.callout).foregroundStyle(Theme.dim)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if model.sampleKits.isEmpty {
                        Text("No sampled kits installed yet. The five synthesized kits are always available.")
                            .foregroundStyle(Theme.dim).padding(.vertical, 20)
                    }
                    ForEach(model.sampleKits) { k in
                        let m = k.manifest
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(m.name).font(.headline)
                                Text(m.category.capitalized).font(.caption).padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Theme.panelHi, in: Capsule())
                                if model.currentKit?.id == m.id { Text("In use").font(.caption).foregroundStyle(Theme.accent) }
                                Spacer()
                                if k.isOwnKit {
                                    Button { model.exportKit(k) } label: { Image(systemName: "square.and.arrow.up") }
                                        .accessibilityLabel("Export \(k.name)")
                                        .buttonStyle(.borderless)
                                        .help("Export this kit as a file (to keep, or for another device)")
                                }
                                if k.removable {
                                    Button(role: .destructive) { model.removeKit(k) } label: { Image(systemName: "trash") }
                                        .accessibilityLabel("Remove \(k.name)")
                                        .buttonStyle(.borderless)
                                        .help("Remove this kit")
                                } else {
                                    Text("Installed").font(.caption).foregroundStyle(Theme.dim)
                                        .help("Put in place by a PedalBeat installer")
                                }
                            }
                            Text(m.author).font(.subheadline)
                            HStack(spacing: 6) {
                                Text("License: \(m.license)")
                                if let url = URL(string: m.source), !m.source.isEmpty {
                                    Link("Source", destination: url)
                                }
                                Text(String(format: "· %d drums · %.0f MB", m.drums.count, Double(m.frames * 4) / 1e6))
                            }
                            .font(.caption).foregroundStyle(Theme.dim)
                            if !m.notes.isEmpty { Text(m.notes).font(.caption).foregroundStyle(Theme.dim) }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
        }
        .padding(20)
        .frame(minWidth: 460, minHeight: 380)
        .background(Theme.bg)
        .preferredColorScheme(.dark)
    }
}

/// The big footswitch: tap = start / fill / resume, hold = transition, double tap = outro.
struct PedalButton: View {
    @ObservedObject var model: PedalViewModel
    /// The Live view's pedal: larger symbol and labels.
    var large = false
    @State private var pressed = false
    @State private var pressStart: Date?
    @State private var holdFired = false
    @State private var lastTap: Date?

    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [Color(white: pressed ? 0.42 : 0.55), Color(white: 0.2)],
                                     center: .init(x: 0.4, y: 0.35), startRadius: 4, endRadius: 140))
                .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 4))
                .overlay(Circle().inset(by: 10).stroke(Color.white.opacity(0.12), lineWidth: 2))
                .shadow(color: .black.opacity(0.6), radius: pressed ? 2 : 10, y: pressed ? 1 : 6)
            VStack(spacing: large ? 6 : 4) {
                Image(systemName: "shoe.fill").font(.system(size: large ? 40 : 28))
                Text("PEDAL").font(.system(size: large ? 22 : 15, weight: .heavy, design: .rounded))
                TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                    VStack(spacing: 1) {
                        ForEach(hints, id: \.self) { Text($0) }
                    }
                    .font(.system(size: large ? 14 : 10, weight: .medium, design: .rounded))
                    .opacity(0.75)
                }
            }
            .foregroundStyle(.white.opacity(0.85))
            .minimumScaleFactor(0.6)
        }
        .aspectRatio(1, contentMode: .fit)
        .scaleEffect(pressed ? 0.97 : 1)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !pressed else { return }
                    pressed = true
                    holdFired = false
                    let now = Date()
                    pressStart = now
                    // Double tap → outro (the first tap already played a fill).
                    if let last = lastTap, now.timeIntervalSince(last) < 0.35 {
                        model.send(.outro)
                        lastTap = nil
                        holdFired = true
                        return
                    }
                    // Act on press, not release, so fills land in time.
                    model.send(.pedalTap)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        if pressed, let s = pressStart, s == now, !holdFired {
                            holdFired = true
                            model.send(.cancelPending)
                            model.send(.transition)
                        }
                    }
                }
                .onEnded { _ in
                    pressed = false
                    if !holdFired { lastTap = Date() }
                    pressStart = nil
                }
        )
        // The drag gesture doesn't answer VoiceOver: activate = tap, the others as named actions.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pedal")
        .accessibilityHint(hints.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.send(.pedalTap) }
        .accessibilityAction(named: "Next Part") { model.send(.cancelPending); model.send(.transition) }
        .accessibilityAction(named: "Outro") { model.send(.outro) }
    }

    /// What the next press does (see `PedalHint`).
    private var hints: [String] {
        let status = model.engine.status
        let parts = status.state == .stopped ? (model.currentSong?.partCount ?? 1) : status.partCount
        return PedalHint.actions(state: status.state, partCount: parts)
    }
}

/// Master percussion switch (the song's shaker, tambourine and clap layers) and the controls that
/// only apply when it is on. A separate track like the bass, imported from its own folders.
struct PercussionSection: View {
    @ObservedObject var model: PedalViewModel
    var body: some View {
        let here = model.currentPercussion
        VStack(alignment: .leading, spacing: 10) {
            PercussionHeader(model: model, here: here)
            SummaryLine(text: model.percussionSummary, active: model.percOn && model.percussionPlays)
                .help(here.isEmpty
                      ? "Percussion parts play with the song of the same artist and title from an imported “drum_songs” folder."
                      : "What plays with this song's drums")
            if model.percOn && !here.isEmpty {
                PercussionPartsRow(model: model, here: here)
                if here.contains(.shaker) && model.percInstruments[PercussionInstrument.shaker.rawValue] {
                    Divider().overlay(Theme.dim.opacity(0.3))
                    ShakerStackPanel(model: model)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panelHi.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Master switch and what the song has on the left; Auto, the percussion kit and imports on the right. Too narrow for
/// one row (an iPhone: it needs ~440 pt and pushed the whole Setup page wider than the screen): Auto, the kit and the
/// imports go to a second row.
private struct PercussionHeader: View {
    @ObservedObject var model: PedalViewModel
    let here: [PercussionInstrument]
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                master
                Spacer(minLength: 4)
                options
                help
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    master
                    Spacer(minLength: 4)
                    help
                }
                if model.percOn || model.hasPercussionImports {
                    HStack(spacing: 12) { options }
                }
            }
        }
    }

    private var master: some View {
        Toggle(isOn: Binding(get: { model.percOn }, set: { model.setPercussionOn($0) })) {
            Text("Percussion").font(.caption.weight(.bold)).foregroundStyle(Theme.dim)
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .fixedSize()
        .help("Play the song's own shaker, tambourine, maracas and clap with the drums. Off = drums only (no percussion audio or MIDI).")
        .accessibilityLabel("Percussion")
    }

    @ViewBuilder private var options: some View {
        if model.percOn {
            Toggle(isOn: Binding(get: { model.percAuto }, set: { model.setAutoPercussion($0) })) {
                Text("Auto").font(.caption)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .fixedSize()
            .help("Beats without percussion of their own play generated shaker, tambourine, maracas or clap, following their hi-hats and backbeats.")
            .accessibilityLabel("Auto percussion")
            PercKitMenu(model: model)
        }
        if model.hasPercussionImports { PercussionImportsMenu(model: model) }
    }

    private var help: some View {
        CardHelpButton(topic: "Percussion") { CardHelpText(help: .percussion) }
    }
}

/// Level of all layers and a switch for each part the song has.
private struct PercussionPartsRow: View {
    @ObservedObject var model: PedalViewModel
    let here: [PercussionInstrument]
    var body: some View {
        HStack(spacing: 14) {
            // The percussion's level is in the speaker's mini mixer at the top.
            // Only the parts the selected song has (its own layers, or with Auto the generated ones).
            ForEach(PercussionInstrument.allCases.filter(here.contains)) { inst in
                PercussionToggle(model: model, instrument: inst)
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
        .toggleStyle(.switch)
        .controlSize(.mini)
    }
}

/// Shaker stack, collapsed to one line that says what plays: up to three shaker sounds (each with
/// level and pan) in a table, then the timing (feel, pocket) and the stereo width.
private struct ShakerStackPanel: View {
    @ObservedObject var model: PedalViewModel
    @State private var expanded = false
    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                    GridRow {
                        Text("Sound"); Text("Level"); Text("Pan")
                    }
                    .font(.caption2)
                    .foregroundStyle(Theme.dim)
                    ForEach(0..<ShakerStack.laneCount, id: \.self) { lane in
                        ShakerLaneRow(model: model, lane: lane)
                    }
                }
                HStack(alignment: .bottom, spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Feel").font(.caption).foregroundStyle(Theme.dim)
                        Picker("Feel", selection: Binding(get: { model.shakerFeel }, set: { model.setShakerFeel($0) })) {
                            ForEach(ShakerFeel.allCases) { Text($0.name).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                    .help("Grid: on the beat. Push: off-beats a little early, driving. Laid Back: off-beats a little late, relaxed.")
                    LabeledSlider(title: "Pocket", value: Binding(get: { model.shakerPocket }, set: { model.setShakerPocket($0) }),
                                  range: Double(ShakerStack.pocketRange.lowerBound)...Double(ShakerStack.pocketRange.upperBound),
                                  format: Self.pocketText)
                        .frame(maxWidth: 190)
                        .help("Moves the whole shaker earlier (ahead, driving) or later (behind, laid back) against the drums")
                    LabeledSlider(title: "Width", value: Binding(get: { model.shakerWidth }, set: { model.setShakerWidth($0) }),
                                  range: Double(ShakerStack.widthRange.lowerBound)...Double(ShakerStack.widthRange.upperBound),
                                  format: { "\(Int(($0 * 100).rounded()))%" })
                        .frame(maxWidth: 150)
                        .help("Stereo width of the shaker sounds: 0% mono, 100% as recorded")
                    Spacer(minLength: 0)
                }
            }
            .padding(.top, 6)
        } label: {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Text("Shaker").font(.caption.weight(.bold)).foregroundStyle(Theme.dim)
                    Text(summary).font(.caption2).foregroundStyle(Theme.lcdText.opacity(0.8)).lineLimit(1)
                }
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() } }
                Spacer(minLength: 4)
                CardHelpButton(topic: "the shaker settings") { ShakerStackInfo() }
            }
        }
        .font(.caption)
        .tint(Theme.dim)
    }

    /// What plays, in one line: the sounds, and the timing when it is not on the grid.
    private var summary: String {
        let sounds = model.shakerSources.filter { $0 != .off }.map(\.name)
        var parts = [sounds.isEmpty ? "Off" : sounds.joined(separator: " + ")]
        if model.shakerFeel != .grid { parts.append(model.shakerFeel.name) }
        if model.shakerPocket != 0 { parts.append(Self.pocketText(model.shakerPocket)) }
        return parts.joined(separator: " · ")
    }

    static func pocketText(_ v: Double) -> String {
        v == 0 ? "On the grid" : "\(Int(abs(v))) ms \(v < 0 ? "ahead" : "behind")"
    }
}

/// Explains the shaker settings (info button of `ShakerStackPanel`).
private struct ShakerStackInfo: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Shaker").font(.headline)
                Text("Up to three shaker sounds play the song's shaker part together, like a percussionist layering shakers.")
                section("Sound", "What each shaker plays. **Perc Kit** is the shaker of the Percussion Kit menu. **Virtuosity (Strokes)** has real forward and back strokes: forward on the beats (or 8ths), back in between. **Off** silences that shaker.")
                section("Level and Pan", "Volume of each shaker, and where it sits left to right. Panning two shakers apart makes the shaker wider and clearer.")
                section("Feel", "How the in-between notes sit against the drums. The beats themselves always stay on the grid.")
                bullet("Grid", "every note exactly on the beat grid.")
                bullet("Push", "in-between notes a little early: driving, urgent.")
                bullet("Laid Back", "in-between notes a little late: relaxed, behind the beat.")
                section("Pocket", "Moves the whole shaker earlier (ahead: pushes the groove) or later (behind: sits back) against the drums, up to 30 ms. A few milliseconds are enough to change the feel.")
                section("Width", "Stereo width of the shaker sounds: 0% mono, 100% as recorded, more is wider.")
            }
            .font(.subheadline)
            .padding()
        }
        .frame(idealWidth: 360, idealHeight: 440)
    }

    private func section(_ title: String, _ text: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(text)
        }
    }

    private func bullet(_ title: String, _ text: String) -> some View {
        (Text("• \(title): ").fontWeight(.semibold) + Text(text)).padding(.leading, 8)
    }
}

/// One lane of the shaker stack: its sound, and when it is on its level and pan.
private struct ShakerLaneRow: View {
    @ObservedObject var model: PedalViewModel
    let lane: Int
    var body: some View {
        let source = model.shakerSources[lane]
        GridRow {
            Menu {
                ForEach(model.availableShakerSources) { s in
                    Button { model.setShakerSource(lane, s) } label: {
                        if s == source { Label(s.name, systemImage: "checkmark") } else { Text(s.name) }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text("\(lane + 1)").monospacedDigit().foregroundStyle(Theme.dim)
                    Text(source.name).lineLimit(1).foregroundStyle(source == .off ? Theme.dim : Theme.lcdText)
                }
                .font(.caption)
                .frame(width: 150, alignment: .leading)
                .touchTarget()
                .menuAccessibility("Shaker \(lane + 1) sound", value: source.name)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            .help("Sound of shaker \(lane + 1). Perc Kit = the shaker of the Percussion Kit; Virtuosity plays forward and back strokes.")
            if source != .off {
                CompactSlider(value: Binding(get: { model.shakerLevels[lane] }, set: { model.setShakerLevel(lane, $0) }),
                              range: 0...1.5, format: { "\(Int($0 * 100))%" }, name: "Shaker \(lane + 1) level")
                    .frame(width: 150)
                CompactSlider(value: Binding(get: { model.shakerPans[lane] }, set: { model.setShakerPan(lane, $0) }),
                              range: -1...1,
                              format: { v in abs(v) < 0.02 ? "C" : (v < 0 ? "L" : "R") + "\(Int((abs(v) * 100).rounded()))" },
                              name: "Shaker \(lane + 1) pan")
                    .frame(width: 130)
            } else {
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
            }
        }
    }
}

/// Slider with its value on the right, for table rows whose column header names it.
private struct CompactSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let format: (Double) -> String
    /// For VoiceOver.
    var name = ""
    var body: some View {
        HStack(spacing: 6) {
            Slider(value: $value, in: range).tint(Theme.accent).controlSize(.mini)
                .accessibilityLabel(name)
                .accessibilityValue(format(value))
            Text(format(value)).font(.caption.monospacedDigit()).frame(width: 36, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }
}

/// Sample kit for percussion-layer hits (independent of the drum kit).
private struct PercKitMenu: View {
    @ObservedObject var model: PedalViewModel
    var body: some View {
        Menu {
            ForEach(model.availablePercKits) { choice in
                Button {
                    model.setPercKit(choice)
                } label: {
                    if choice == model.percKit {
                        Label(choice.name, systemImage: "checkmark")
                    } else {
                        Text(choice.name)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "waveform")
                Text(model.percKit.name).lineLimit(1)
            }
            .font(.caption)
            .touchTarget()
            .menuAccessibility("Percussion kit", value: model.percKit.name)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .help("Sample kit for shaker, tambourine, clap and maracas layers. Drum Kit = same as the drums; FreePats and World are dedicated layer kits with real hand-perc samples.")
    }
}

private struct PercussionToggle: View {
    @ObservedObject var model: PedalViewModel
    let instrument: PercussionInstrument
    var body: some View {
        Toggle(instrument.name, isOn: Binding(get: { model.percInstruments[instrument.rawValue] },
                                              set: { model.setPercussion(instrument, on: $0) }))
            .help("Play the \(instrument.name.lowercased()) part")
            .accessibilityLabel(instrument.name)
    }
}

/// Imported layers per instrument, with a way to remove them (they are not in the song browser).
private struct PercussionImportsMenu: View {
    @ObservedObject var model: PedalViewModel
    var body: some View {
        Menu {
            ForEach(PercussionInstrument.allCases) { inst in
                let n = model.percussionCounts[inst] ?? 0
                if n > 0 {
                    Button("Remove \(n) imported \(inst.name.lowercased()) part\(n == 1 ? "" : "s")", role: .destructive) {
                        model.removePercussion(inst)
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle").foregroundStyle(Theme.dim).touchTarget()
                .accessibilityLabel("Imported percussion parts")
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(PercussionInstrument.allCases.compactMap { i in
            model.percussionCounts[i].map { "\($0) \(i.name.lowercased())" }
        }.joined(separator: ", ") + " parts imported")
    }
}

struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let format: (Double) -> String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.caption).foregroundStyle(Theme.dim)
                Spacer()
                Text(format(value)).font(.caption.monospacedDigit())
            }
            .accessibilityHidden(true)
            Slider(value: $value, in: range).tint(Theme.accent)
                .accessibilityLabel(title)
                .accessibilityValue(format(value))
        }
    }
}

struct PanelButtonStyle: ButtonStyle {
    var highlight = false
    /// The top rows of Setup and Live: a bigger target and text.
    var large = false
    /// An important button beside a highlighted one (Audio Mixer by Live): accent outline and text, not filled.
    var emphasis = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(large ? .system(size: 15, weight: .semibold) : .callout.weight(.medium))
            .padding(.vertical, large ? 11 : 8).padding(.horizontal, large ? 14 : 10)
            .frame(minHeight: large ? max(42, Theme.touch) : (Theme.touch > 0 ? Theme.touch : nil))
            .background((highlight ? Theme.accent.opacity(configuration.isPressed ? 0.6 : 0.85)
                         : Theme.panelHi.opacity(configuration.isPressed ? 0.6 : 1)),
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.accent, lineWidth: emphasis ? 2 : 0))
            .foregroundStyle(highlight ? Color.black : emphasis ? Theme.accent : Color.white)
            .contentShape(Rectangle())
    }
}

struct HelpView: View {
    @Binding var isPresented: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(BuildInfo.label).font(.caption.monospaced()).foregroundStyle(.secondary)
            Text("Pedal").font(.title2.bold())
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                GridRow { Text("Tap").bold(); Text("Start (plays the intro) · fill while playing · resume when paused") }
                GridRow { Text("Hold").bold(); Text("Transition fill, then the next part") }
                GridRow { Text("Double tap").bold(); Text("Outro and stop") }
            }
            Text("Late presses (less than a beat left in the bar) are queued for the next bar, so fills always land on the downbeat.")
                .font(.callout).foregroundStyle(.secondary)
            Text("Bass").font(.title3.bold())
            Text("The Bass switch turns the bass on or off. Off = no bass (the pads can still play). On unlocks level, mute and kit; the arrow folds them away. In songs with a bass line the bass keeps playing under fills; transitions and the ending use their own line when they have one. Mute silences the synth but still sends the bass on MIDI (channel 2 unless changed in Settings).")
                .font(.callout).foregroundStyle(.secondary)
            Text("Percussion").font(.title3.bold())
            Text("A separate track like the bass: a song's own shaker, tambourine and clap. Import the folders shaker_songs, tambourine_songs and clap_songs (Artist / Title / Groove A.mid …); each part plays with the song of the same artist and title from drum_songs. The Percussion switch turns them all on or off, and each instrument has its own switch. The kit menu next to Auto picks the samples for those layers (Drum Kit, FreePats or World). Fills and transitions play the part's own fill if it has one, otherwise its groove keeps going.")
                .font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 8) { Text("Follow my guitar").font(.title3.bold()); BetaBadge() }
            Text("Experimental. The bass and the pads follow your chords while either is on. Chord detection can be wrong or late, especially with distorted guitar. For guitar audio: PedalBeat Drums FX on the Guitar track, or Side Chain to that track (not to PedalBeat itself). GTR appears when audio arrives. Keyboard chords by MIDI also work (Settings › Keyboard Chords). The check under Follow my guitar (Bass & Pads tab) shows what arrives, with How to Connect per host.")
                .font(.callout).foregroundStyle(.secondary)
            Text("MIDI Control (any channel)").font(.title3.bold())
            Text("These are the defaults. To use your own pedal, key or button, open Settings (the gear at the top) and tap Learn.")
                .font(.callout).foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                ForEach(MIDIAction.allCases) { action in
                    GridRow { Text(MIDIMappings.default.triggers[action]?.title ?? "–"); Text(action.title) }
                }
                GridRow { Text("Program change"); Text("Select song by number: in the setlist when one is on (can be turned off)") }
                GridRow { Text("GM drum notes"); Text("Play the kit live (35–82)") }
                GridRow { Text("Note 88"); Text("Brush sweep (sustained until the next sweep)") }
            }
            .font(.callout.monospaced())
            Text("MIDI Out sends every drum hit on channel 10 (GM notes; brush sweeps on note 88) to drive another drum module, and the bass line on channel 2 for a bass synth. Change the channels, or switch either off, in Settings › MIDI Out; Mute Drum Sound there keeps the notes but silences PedalBeat's own drums. With MIDI Clock Out on, Start/Stop/Continue and 24 PPQN clock leave the same port so Loopy Pro can follow PedalBeat’s tempo (turn Sync Tempo to Host off in Settings).")
                .font(.callout).foregroundStyle(.secondary)
            HStack { Spacer(); Button("Done") { isPresented = false }.keyboardShortcut(.defaultAction) }
        }
        .padding(24)
        .frame(minWidth: 460)
    }
}

/// After the installed kits: the catalog's kits not installed yet (`KitCatalog`), each with its size; picking one
/// downloads, installs and selects it. "Get More Kits" in the Kit menu, "Get More Basses" in the Bass Kit menu.
struct KitDownloadSection: View {
    @ObservedObject var model: PedalViewModel
    let bass: Bool

    var body: some View {
        let items = model.downloadableKits(bass: bass)
        if !items.isEmpty {
            Section(bass ? "Get More Basses" : "Get More Kits") {
                ForEach(items) { item in
                    Button { model.downloadKit(item) } label: {
                        if let p = model.kitDownloads[item.id] {
                            Label("\(item.name) · \(Int(p * 100)) %", systemImage: "arrow.down.circle.dotted")
                        } else {
                            Label("\(item.name) (\(item.sizeText))", systemImage: "arrow.down.circle")
                        }
                    }
                    .disabled(model.kitDownloads[item.id] != nil)
                }
            }
        }
    }
}
