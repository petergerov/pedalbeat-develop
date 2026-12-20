import SwiftUI
import AudioToolbox
import Combine

@MainActor
final class PedalViewModel: ObservableObject {
    let au: PedalBeatAudioUnit
    var engine: DrumEngine { au.engine }

    @Published var songs: [SongInfo] = []
    @Published var selectedSong: Int = 0
    @Published var search = ""
    enum BrowserMode: String, CaseIterable { case beats = "Beats", songs = "Songs", setlist = "Setlist" }
    @Published var browserMode: BrowserMode = .beats
    /// Narrow windows and Live: the beats and songs open over PedalBeat from the left (a tap on the song's title).
    @Published var showSongs = false
    @Published var songSearch = ""
    /// Genre filter in the Songs tab (nil = all).
    @Published var songGenre: String?
    /// Artist (interpret) filter in the Songs tab (nil = all).
    @Published var songArtist: String?
    @Published var expandedGenre: String?
    @Published var tempo: Double = 120
    @Published var volume: Double = 0.8
    @Published var kit: Int = 0
    @Published var swing: Double = 0
    @Published var humanize: Double = 15
    @Published var hostSync = true
    @Published var followTransport = false
    @Published var randomFills = false
    @Published var midiClockOut = false
    /// MIDI Clock Out keeps ticking at the song tempo while stopped (a follower takes the tempo on load).
    @Published var midiClockIdle = true
    /// MIDI out channels (0 = not sent) and the drum sound mute.
    @Published var midiDrumChannel = 10
    @Published var midiBassChannel = 2
    @Published var drumsMute = false
    /// Bass track and Bass Follow (beta) settings, observed by `BassSection` and the mixer.
    let bass = BassControls()
    /// Percussion layers (shaker, tambourine, clap): master switch, level, one switch per instrument.
    @Published var percOn = true
    @Published var percVolume: Double = 1
    /// The kit's level (`ParamAddress.drumsVolume`).
    @Published var drumsVolume: Double = 1
    /// Pads (beta): on/off, level and sound (`ParamAddress.padOn`, `padVolume`, `padSound`).
    @Published var padOn = false
    @Published var padVolume: Double = 0.7
    @Published var padSound: PadSound = .shimmer
    /// How the pads move to a new chord (`ParamAddress.padChange`).
    @Published var padChange: PadChange = .quick
    @Published var percInstruments = [Bool](repeating: true, count: PercussionInstrument.count)
    /// Auto Percussion: beats without percussion of their own play generated layers (default off).
    @Published var percAuto = false
    /// Sample kit for percussion layers (Drum Kit / FreePats / World).
    @Published var percKit: PercLayerKit = .drumKit
    /// Layer kits that are installed and can be selected.
    @Published var availablePercKits: [PercLayerKit] = PercLayerKit.allCases
    /// Shaker stack (`ShakerStack`): per lane its sound, level and pan; pocket (ms), feel and width.
    @Published var shakerSources = ShakerStack.defaultSources
    @Published var shakerLevels = ShakerStack.defaultLevels.map(Double.init)
    @Published var shakerPans = ShakerStack.defaultPans.map(Double.init)
    @Published var shakerPocket = 0.0
    @Published var shakerFeel = ShakerFeel.grid
    @Published var shakerWidth = 1.0
    /// Shaker sounds whose kits are installed.
    @Published var availableShakerSources = ShakerSource.allCases
    /// Imported layers per instrument.
    @Published var percussionCounts: [PercussionInstrument: Int] = [:]
    @Published var importMessage: String?
    /// An export (`ExportImport.swift`) waiting for the user to pick where it goes.
    @Published var pendingExport: PendingExport?
    @Published var kitNames: [String] = Kits.names
    @Published var sampleKits: [KitManager.Installed] = []
    /// Kits that can be downloaded (`KitCatalog`), and the ones downloading now (id → 0…1).
    @Published private(set) var kitCatalog: [KitCatalog.Item] = []
    @Published private(set) var kitDownloads: [String: Double] = [:]
    private var catalogAsked: Date?
    @Published var kitLoading = false
    @Published var showImporter = false
    @Published var showKitManager = false
    @Published var showMIDISettings = false
    /// The standalone app hosts PedalBeat: its audio mixer can be opened from here (`openAudioMixer`).
    @Published var hostHasMixer = false

    func openAudioMixer() { au.openHostMixer() }
    /// Live view (stage) or Setup; kept with the project (`PedalBeatAudioUnit.liveView`).
    @Published var liveView = false {
        didSet { if au.liveView != liveView { au.liveView = liveView } }
    }
    /// Setup's open tab; kept with the project (`PedalBeatAudioUnit.setupTab`).
    @Published var setupTab = SetupTab.drums {
        didSet { if au.setupTab != setupTab.rawValue { au.setupTab = setupTab.rawValue } }
    }
    @Published var mixGains: [Double] = Array(repeating: 1, count: Drum.count)
    /// The current song keeps its kits, levels and feel ("Remember for this song", `SongSettingsStore`).
    @Published var songPinned = false
    /// `ParamAddress.ownOutputs`: the channels on their own output.
    @Published var ownOutputs = 0
    /// False for the Music Effect (one stereo output): no own outputs.
    var hasOwnOutputs: Bool { engine.multiOut }
    @Published var importing = false
    @Published var songEditor: SongEditor?
    /// Open Mix Song sheet (same pattern as Edit Song).
    @Published var songMixer: SongMixer?
    /// The Kit Editor, shown in place of PedalBeat's view (like Mix Song).
    @Published var kitEditor: KitEditor?
    /// The song-index row last loaded (cleared when another song is picked).
    @Published var loadedRow: SongRow?
    var loadedEntry: SongIndex.Entry? { loadedRow?.entry }
    /// Songs tab: only the bb or only the MIDI versions (nil = both).
    @Published var songSource: SongVersion?
    /// Imported .BBS beats by normalized name, for exact song-index matches.
    private var bbsBeats: [String: SongInfo] = [:]
    /// Imported "drum songs": each popular song's own drum pattern, keyed by `SongIndex.songKey`.
    private var songDrums: [String: SongInfo] = [:]
    /// Imported "bb songs": a song's bb version (beat + the song's bass), by `SongIndex.bbSongKey`.
    private var bbSongs: [String: SongInfo] = [:]
    /// The same by artist and title alone (`SongIndex.songKey`): the Songs tab's entries have no beat style since
    /// the song index left the app (15.12.2026).
    private var bbSongsBySong: [String: SongInfo] = [:]
    /// "own songs": the user's own version of a song (e.g. a Cakewalk project), keyed by `SongIndex.songKey`.
    private var ownSongs: [String: SongInfo] = [:]
    /// Songs-tab rows for own songs, and imported bb and MIDI songs, that aren't in the list (the song charts); and
    /// the songs of the bb Songs pack's index (≈, with the bb beat that fits).
    private var ownEntries: [SongIndex.Entry] = []
    /// The bb beat style of each song in the bb Songs pack's index (`SongLibrary.packIndex`), by `SongIndex.songKey`:
    /// also for the song charts, whose entries have none.
    private var packStyles: [String: String] = [:]
    private static let indexKeys = Set(SongIndex.entries.map { SongIndex.songKey(artist: $0.artist, title: $0.title) })
    private var shownKitError: String?

    private var observerToken: AUParameterObserverToken?
    private var tapTimes: [Date] = []
    /// PedalBeat Pro (`ProStore`, docs/app-store.md): its changes redraw what depends on it.
    let pro = ProStore()
    private var proChanges: AnyCancellable?

    init(audioUnit: PedalBeatAudioUnit) {
        au = audioUnit
        bass.send = { [unowned self] address, value in self.set(address, value) }
        reloadSongs()
        pullParameters()
        expandedGenre = currentSong?.genre
        au.library.onChange = { [weak self] in Task { @MainActor in self?.reloadSongs() } }
        reloadKits()
        au.kits.onChange = { [weak self] in Task { @MainActor in self?.reloadKits() } }
        pullViewState()
        au.onViewStateChange = { [weak self] in Task { @MainActor in self?.pullViewState() } }
        // A song's settings applied (picked here, or by the pedal, MIDI, a setlist step): show them.
        au.onSongSettingsApplied = { [weak self] in Task { @MainActor in self?.pullSongSettings() } }
        observerToken = au.parameterTree?.token(byAddingParameterObserver: { [weak self] _, _ in
            Task { @MainActor in self?.pullParameters() }
        })
        loadMix(forKey: currentSong?.key)
        proChanges = pro.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    /// A Pro feature is open (bought, in the trial, or the Mac build); else the Pro sheet explains it.
    func requirePro(_ feature: ProFeature) -> Bool {
        if pro.isPro { return true }
        pro.message = nil
        pro.prompt = feature
        return false
    }

    deinit {
        if let t = observerToken { au.parameterTree?.removeParameterObserver(t) }
    }

    func reloadSongs() {
        au.applySetlist()   // imports added or removed: setlist songs may have come or gone
        songs = au.library.visibleSongs
        var bb: [String: SongInfo] = [:]
        // Imported .BBS beats, or the built-in ones (an import of the same name wins).
        for s in songs where s.genre.hasPrefix(BBSImport.packName + " › ") {
            let k = SongIndex.normalize(s.name)
            if let old = bb[k], old.isUser || !s.isUser { continue }
            bb[k] = s
        }
        bbsBeats = bb
        var drums: [String: SongInfo] = [:]
        for s in songs {
            let parts = s.genre.components(separatedBy: " › ")
            guard parts.count >= 2, SongIndex.normalize(parts[0]) == SongIndex.normalize(SongIndex.songDrumsPack) else { continue }
            let key = SongIndex.songKey(artist: parts.dropFirst().joined(separator: " "), title: s.name)
            // The built-in song pack, unless the user imported (or edited) that song.
            if let old = drums[key], old.isUser || !s.isUser { continue }
            drums[key] = s
        }
        songDrums = drums
        var bbVersions: [String: SongInfo] = [:]
        for s in songs {
            let parts = s.genre.components(separatedBy: " › ")
            guard parts.count >= 2, SongIndex.normalize(parts[0]) == SongIndex.normalize(SongIndex.bbSongsPack) else { continue }
            let (title, beat) = SongIndex.splitBBSongName(s.name)
            let key = SongIndex.bbSongKey(artist: parts.dropFirst().joined(separator: " "), title: title, beat: beat)
            if let old = bbVersions[key], old.isUser || !s.isUser { continue }
            bbVersions[key] = s
        }
        bbSongs = bbVersions
        var bySong: [String: SongInfo] = [:]
        for s in bbVersions.values.sorted(by: { $0.name < $1.name }) {
            let parts = s.genre.components(separatedBy: " › ")
            let key = SongIndex.songKey(artist: parts.dropFirst().joined(separator: " "), title: SongIndex.splitBBSongName(s.name).title)
            if bySong[key] == nil { bySong[key] = s }
        }
        bbSongsBySong = bySong
        var own: [String: SongInfo] = [:]
        var extra: [SongIndex.Entry] = []
        for s in songs {
            let parts = s.genre.components(separatedBy: " › ")
            guard parts.count >= 2, SongIndex.normalize(parts[0]) == SongIndex.normalize(SongIndex.ownSongsPack) else { continue }
            let artist = parts.dropFirst().joined(separator: " › ")
            let key = SongIndex.songKey(artist: artist, title: s.name)
            if let old = own[key], old.isUser || !s.isUser { continue }
            if own[key] == nil, !Self.indexKeys.contains(key) {
                extra.append(SongIndex.entry(id: SongIndex.entries.count + extra.count, title: s.name, artist: artist, bpm: s.tempo.rounded()))
            }
            own[key] = s
        }
        ownSongs = own
        // Imported bb and MIDI songs that aren't in the list: rows of their own too.
        var listed = Self.indexKeys.union(own.keys)
        func addRow(_ key: String, _ s: SongInfo, artist: String, title: String) {
            guard listed.insert(key).inserted else { return }
            extra.append(SongIndex.entry(id: SongIndex.entries.count + extra.count, title: title, artist: artist, bpm: s.tempo.rounded()))
        }
        for (key, s) in drums.sorted(by: { $0.key < $1.key }) where s.isUser {
            addRow(key, s, artist: s.genre.components(separatedBy: " › ").dropFirst().joined(separator: " "), title: s.name)
        }
        for (key, s) in bySong.sorted(by: { $0.key < $1.key }) {
            addRow(key, s, artist: s.genre.components(separatedBy: " › ").dropFirst().joined(separator: " "),
                   title: SongIndex.splitBBSongName(s.name).title)
        }
        // The bb Songs pack's song index: the songs with a bb beat style that fits (an imported bb version of the
        // same song, listed above, keeps its row).
        let packIndex = au.library.packIndex
        packStyles = packIndex.mapValues(\.style)
        for (key, e) in packIndex.sorted(by: { $0.key < $1.key }) where listed.insert(key).inserted {
            extra.append(SongIndex.entry(id: SongIndex.entries.count + extra.count, e))
        }
        ownEntries = extra.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        percussionCounts = au.library.percussionCounts
    }

    /// Live / Setup and Setup's tab from the audio unit (a restored project).
    private func pullViewState() {
        if liveView != au.liveView { liveView = au.liveView }
        if hostHasMixer != au.hostHasMixer { hostHasMixer = au.hostHasMixer }
        pullSetlists()
        let tab = SetupTab(rawValue: au.setupTab) ?? .drums
        if setupTab != tab { setupTab = tab }
    }

    func pullParameters() {
        ownOutputs = Int(engine.parameter(.ownOutputs))
        midiDrumChannel = Int(engine.parameter(.midiDrumChannel))
        midiBassChannel = Int(engine.parameter(.midiBassChannel))
        drumsMute = engine.parameter(.drumsMute) >= 0.5
        tempo = Double(engine.parameter(.tempo))
        volume = Double(engine.parameter(.volume))
        kit = Int(engine.parameter(.kit))
        swing = Double(engine.parameter(.swing))
        humanize = Double(engine.parameter(.humanize))
        hostSync = engine.parameter(.hostSync) >= 0.5
        followTransport = engine.parameter(.followTransport) >= 0.5
        randomFills = engine.parameter(.fillOrder) >= 0.5
        midiClockOut = engine.parameter(.midiClockOut) >= 0.5
        midiClockIdle = engine.parameter(.midiClockIdle) >= 0.5
        bass.pull(from: engine)
        percOn = engine.parameter(.percOn) >= 0.5
        percVolume = Double(engine.parameter(.percVolume))
        drumsVolume = Double(engine.parameter(.drumsVolume))
        padOn = engine.parameter(.padOn) >= 0.5
        padVolume = Double(engine.parameter(.padVolume))
        padSound = PadSound(rawValue: Int(engine.parameter(.padSound))) ?? .shimmer
        padChange = PadChange(rawValue: Int(engine.parameter(.padChange))) ?? .quick
        percInstruments = PercussionInstrument.allCases.map { engine.parameter($0.parameter) >= 0.5 }
        percAuto = engine.parameter(.percAuto) >= 0.5
        percKit = PercLayerKit(rawValue: Int(engine.parameter(.percKit))) ?? .drumKit
        for lane in 0..<ShakerStack.laneCount {
            shakerSources[lane] = ShakerSource(rawValue: Int(engine.parameter(ShakerStack.address(lane: lane, .source)))) ?? .off
            shakerLevels[lane] = Double(engine.parameter(ShakerStack.address(lane: lane, .level)))
            shakerPans[lane] = Double(engine.parameter(ShakerStack.address(lane: lane, .pan)))
        }
        shakerPocket = Double(engine.parameter(.shakerPocket))
        shakerFeel = ShakerFeel(rawValue: Int(engine.parameter(.shakerFeel))) ?? .grid
        shakerWidth = Double(engine.parameter(.shakerWidth))
        selectedSong = Int(engine.parameter(.song))
    }

    // MARK: Setlist

    @Published private(set) var setlists: [Setlist] = []
    @Published private(set) var activeSetlistID: UUID?
    var activeSetlist: Setlist? { setlists.first { $0.id == activeSetlistID } }
    var setlistEntries: [SetlistEntry] { activeSetlist?.entries ?? [] }
    /// Where the gig is in the setlist (the pedal moves it too: read it in a TimelineView).
    var setlistPosition: Int { engine.setlistPosition }

    func pullSetlists() {
        let lists = au.setlists.setlists
        if setlists != lists { setlists = lists }
        if activeSetlistID != au.activeSetlistID { activeSetlistID = au.activeSetlistID }
    }

    /// Plays through `id` (nil: the library order again).
    func activateSetlist(_ id: UUID?) {
        au.activeSetlistID = id
        pullSetlists()
    }

    func newSetlist(named name: String) {
        guard requirePro(.setlists) else { return }
        let list = Setlist(name: Self.cleanName(name, fallback: "Setlist \(setlists.count + 1)"))
        au.setlists.update { $0.append(list) }
        au.activeSetlistID = list.id
        engine.setSetlistPosition(0)
        pullSetlists()
    }

    func renameSetlist(_ id: UUID, to name: String) {
        let clean = Self.cleanName(name, fallback: "")
        guard !clean.isEmpty else { return }
        changeSetlist(id) { $0.name = clean }
    }

    func deleteSetlist(_ id: UUID) {
        if au.activeSetlistID == id { au.activeSetlistID = nil }
        au.setlists.update { $0.removeAll { $0.id == id } }
        au.applySetlist()
        pullSetlists()
    }

    /// Adds what plays now (the selected beat, or the Songs-tab song with its tempo) at the end.
    func addCurrentToSetlist() {
        guard requirePro(.setlists) else { return }
        guard let e = currentSetlistEntry else { return }
        addToSetlist(e)
    }

    func addToSetlist(_ e: SetlistEntry) {
        guard requirePro(.setlists) else { return }
        guard let id = activeSetlistID else { return }
        changeSetlist(id) { $0.entries.append(e) }
    }

    func removeFromSetlist(at offsets: IndexSet) {
        guard let id = activeSetlistID else { return }
        changeSetlist(id) { $0.entries.remove(atOffsets: offsets) }
    }

    func moveInSetlist(from source: IndexSet, to destination: Int) {
        guard let id = activeSetlistID else { return }
        let pos = setlistPosition
        let playingEntry = setlistEntries.indices.contains(pos) ? setlistEntries[pos].id : nil
        changeSetlist(id) { $0.entries.move(fromOffsets: source, toOffset: destination) }
        // The gig stays on the same song.
        if let e = playingEntry, let i = setlistEntries.firstIndex(where: { $0.id == e }) { engine.setSetlistPosition(i) }
    }

    /// Selects setlist song `i` at its tempo; the pedal's Next / Previous Song go on from there.
    func playSetlistEntry(_ i: Int) {
        guard setlistEntries.indices.contains(i) else { return }
        let e = setlistEntries[i]
        guard let song = au.song(for: e) else {
            importMessage = "“\(e.title)” is no longer in the library."
            return
        }
        select(song)
        tempo = min(max(e.tempo, 30), 300)
        set(.tempo, tempo)
        engine.setSetlistPosition(i)
    }

    /// The setlist song `step(delta)` goes to. Off the setlist (a song chosen in Beats or Songs), the
    /// first step goes back to where the gig was.
    private func setlistTarget(_ delta: Int) -> Int? {
        let entries = setlistEntries
        guard !entries.isEmpty else { return nil }
        let i = min(max(setlistPosition, 0), entries.count - 1)
        guard au.song(for: entries[i])?.id == selectedSong else { return i }
        let j = i + delta
        return entries.indices.contains(j) ? j : nil
    }

    /// The setlist song `song` is, when it is the one the gig is at: its title (a Songs-tab song's own,
    /// not its beat's), position and the setlist's length.
    func setlistPlace(of song: SongInfo?) -> (title: String, number: Int, count: Int)? {
        let entries = setlistEntries
        let i = setlistPosition
        guard let song, entries.indices.contains(i), au.song(for: entries[i])?.id == song.id else { return nil }
        return (entries[i].title, i + 1, entries.count)
    }

    /// The setlist entry for what plays now.
    var currentSetlistEntry: SetlistEntry? {
        if let row = loadedRow, let e = setlistEntry(for: row, tempo: tempo) { return e }
        return currentSong.map { setlistEntry(for: $0, tempo: tempo) }
    }

    func setlistEntry(for song: SongInfo, tempo: Double? = nil) -> SetlistEntry {
        let parts = song.name.components(separatedBy: " · ")
        return SetlistEntry(key: song.key, tempo: tempo ?? song.tempo, title: parts.last ?? song.name,
                            subtitle: parts.count > 1 ? parts.dropLast().joined(separator: " · ") : song.genre)
    }

    /// A Songs-tab song as `load` plays it: its beat (with the song's bass and percussion on a .BBS
    /// beat) at the song's tempo.
    func setlistEntry(for row: SongRow, tempo: Double? = nil) -> SetlistEntry? {
        if row.version == .chart {
            guard let c = chart(of: row.entry), let song = au.library.chartSong(c) else { return nil }
            return SetlistEntry(key: song.key, layerKey: nil, tempo: min(max(tempo ?? c.bpm, 30), 300),
                                title: row.entry.title, subtitle: row.entry.artist)
        }
        guard let (beat, _, original, extras) = resolve(row) else { return nil }
        let bpm = tempo ?? (row.version == .own ? beat.tempo
                            : SongIndex.playTempo(indexBPM: row.entry.bpm, drumsTempo: beat.tempo, ownDrums: original))
        return SetlistEntry(key: beat.key, layerKey: original ? nil : extras?.key, tempo: min(max(bpm, 30), 300),
                            title: row.entry.title, subtitle: row.entry.artist)
    }

    private func changeSetlist(_ id: UUID, _ change: (inout Setlist) -> Void) {
        au.setlists.update(id: id, change)
        au.applySetlist()
        pullSetlists()
    }

    private static func cleanName(_ s: String, fallback: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? fallback : String(t.prefix(60))
    }

    // MARK: Percussion

    func setPercussionOn(_ on: Bool) {
        percOn = on
        set(.percOn, on ? 1 : 0)
    }

    func setDrumsVolume(_ v: Double) {
        drumsVolume = min(max(v, 0), 1.5)
        set(.drumsVolume, drumsVolume)
    }

    func setPercussionVolume(_ v: Double) {
        percVolume = min(max(v, 0), 1.5)
        set(.percVolume, percVolume)
    }

    func setAutoPercussion(_ on: Bool) {
        percAuto = on
        set(.percAuto, on ? 1 : 0)
    }

    func setPercKit(_ choice: PercLayerKit) {
        percKit = choice
        set(.percKit, Double(choice.rawValue))
        kitLoading = au.kits.isLoading
    }

    // MARK: Shaker stack

    func setShakerSource(_ lane: Int, _ source: ShakerSource) {
        shakerSources[lane] = source
        set(ShakerStack.address(lane: lane, .source), Double(source.rawValue))
        kitLoading = au.kits.isLoading
    }

    func setShakerLevel(_ lane: Int, _ v: Double) {
        shakerLevels[lane] = min(max(v, 0), 1.5)
        set(ShakerStack.address(lane: lane, .level), shakerLevels[lane])
    }

    func setShakerPan(_ lane: Int, _ v: Double) {
        shakerPans[lane] = min(max(v, -1), 1)
        set(ShakerStack.address(lane: lane, .pan), shakerPans[lane])
    }

    func setShakerPocket(_ ms: Double) {
        shakerPocket = ms.rounded()
        set(.shakerPocket, shakerPocket)
    }

    func setShakerFeel(_ feel: ShakerFeel) {
        shakerFeel = feel
        set(.shakerFeel, Double(feel.rawValue))
    }

    func setShakerWidth(_ v: Double) {
        shakerWidth = v
        set(.shakerWidth, v)
    }

    func setPercussion(_ inst: PercussionInstrument, on: Bool) {
        percInstruments[inst.rawValue] = on
        set(inst.parameter, on ? 1 : 0)
    }

    /// Instruments that play with the selected song: its own layers, else (Auto Percussion) the generated ones.
    var currentPercussion: [PercussionInstrument] {
        guard let s = currentSong else { return [] }
        let own = au.library.percussion(for: s)
        return own.isEmpty && percAuto ? au.library.autoPercussion(for: s) : own
    }
    /// The selected song plays generated percussion.
    var currentPercussionIsAuto: Bool {
        guard let s = currentSong, percAuto else { return false }
        return au.library.percussion(for: s).isEmpty && !au.library.autoPercussion(for: s).isEmpty
    }
    func percussion(for song: SongInfo) -> [PercussionInstrument] { au.library.percussion(for: song) }

    /// Some percussion part plays with the selected song (on, and at least one of its parts switched on).
    var percussionPlays: Bool {
        percOn && currentPercussion.contains { percInstruments[$0.rawValue] }
    }

    /// What percussion plays with the selected song, in one line (under the Percussion title).
    var percussionSummary: String {
        guard percOn else { return "Off: drums only, no percussion sound or MIDI" }
        let here = currentPercussion
        if here.isEmpty {
            if !hasPercussionImports && !percAuto {
                return "None yet: import shaker_songs, tambourine_songs or clap_songs, or switch on Auto"
            }
            return percAuto ? "None for this song, not even with Auto"
                            : "None for this song: switch on Auto to generate parts"
        }
        let on = here.filter { percInstruments[$0.rawValue] }
        guard !on.isEmpty else { return "All of this song's parts are switched off" }
        let names = on.map(\.name).joined(separator: " + ")
        return [currentPercussionIsAuto ? "\(names) (Auto)" : names, percKit.name,
                "\(Int((percVolume * 100).rounded()))%"].joined(separator: " · ")
    }
    var hasPercussionImports: Bool { percussionCounts.values.contains { $0 > 0 } }

    func removePercussion(_ inst: PercussionInstrument) {
        au.library.removePercussion(inst)
        reloadSongs()
    }

    func set(_ a: ParamAddress, _ v: Double) {
        au.parameter(a)?.setValue(AUValue(v), originator: observerToken)
    }

    func isOwnOutput(_ bus: MixBus) -> Bool { bus != .main && (ownOutputs >> bus.rawValue) & 1 == 1 }

    /// Puts a mixer channel on its own output (it leaves the main mix) or back in the main mix.
    func setOwnOutput(_ bus: MixBus, _ own: Bool) {
        guard bus != .main else { return }
        let bit = 1 << bus.rawValue
        ownOutputs = own ? ownOutputs | bit : ownOutputs & ~bit
        set(.ownOutputs, Double(ownOutputs))
    }

    var currentSong: SongInfo? { au.library.song(at: selectedSong) }

    /// A song of the Songs tab, not a beat: from the built-in song pack, or an imported "drum songs" /
    /// "bb songs" folder (a song's MIDI or bb version).
    static func isPackSong(_ s: SongInfo) -> Bool {
        (!s.isUser && s.key.hasPrefix(ContentPack.keyPrefix) && !s.key.hasPrefix(ContentPack.beatKeyPrefix))
            || SongIndex.isDrumSongPack(s.genre.components(separatedBy: " › ").first ?? "")
    }

    var genres: [(String, [SongInfo])] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let beats = songs.filter { !PedalViewModel.isPackSong($0) }
        let filtered = q.isEmpty ? beats : beats.filter { $0.name.lowercased().contains(q) || $0.genre.lowercased().contains(q) }
        var order: [String] = []
        var map: [String: [SongInfo]] = [:]
        for s in filtered {
            if map[s.genre] == nil { order.append(s.genre) }
            map[s.genre, default: []].append(s)
        }
        return order.map { ($0, map[$0]!) }
    }

    // MARK: Actions

    /// Songs tab: popular songs matching search, genre and artist filters.
    var songMatches: [SongIndex.Entry] {
        let q = songSearch.trimmingCharacters(in: .whitespaces)
        let all = SongIndex.entries + ownEntries
        var list = q.isEmpty ? all : SongIndex.search(q, limit: .max, in: all)
        if let g = songGenre { list = list.filter { $0.genre == g } }
        if let a = songArtist { list = list.filter { $0.artist == a } }
        return list
    }

    /// Which version of a song a Songs-tab row plays.
    enum SongVersion: Int, CaseIterable, Hashable {
        /// Its bb beat with the song's bass and percussion on top.
        case bb
        /// Its own drums from the MIDI song, with its bass and percussion.
        case midi
        /// Neither is there: the closest factory groove (≈).
        case similar
        /// The user's own version ("own songs", e.g. a Cakewalk project): its drums, bass and percussion.
        case own
        /// Its chart (`SongChart`, PedalBeat Pro): its chords and form, with its PedalBeat groove and a bass line
        /// along the chords; Bass Follow follows the player through the song.
        case chart

        var label: String {
            switch self {
            case .bb: "bb"
            case .midi: "MIDI"
            case .similar: "Similar groove"
            case .own: "Own"
            case .chart: "Chords"
            }
        }
    }

    /// One row of the Songs tab: a song in one version. A song with both a bb and a MIDI version
    /// has two rows.
    struct SongRow: Identifiable, Hashable {
        let entry: SongIndex.Entry
        let version: SongVersion
        var id: Int { entry.id * 8 + version.rawValue }
    }

    /// The Songs tab's rows: every matching song once per version it has, filtered by `songSource`.
    var songRows: [SongRow] {
        songMatches.flatMap { e in versions(of: e).map { SongRow(entry: e, version: $0) } }
            .filter { songSource == nil || $0.version == songSource }
    }

    /// Number of rows without search and filters.
    func songRows(filtered: Bool) -> Int {
        filtered ? songRows.count : (SongIndex.entries + ownEntries).reduce(0) { $0 + versions(of: $1).count }
    }

    /// Versions of a song: bb (its imported version, or its beat), MIDI (its own drums), Own (the user's own
    /// version), Chords (its chart: plays for everyone, Bass Follow follows it; its song map is Pro); the closest
    /// factory groove only when it has none of them.
    func versions(of entry: SongIndex.Entry) -> [SongVersion] {
        var out: [SongVersion] = []
        let key = SongIndex.songKey(artist: entry.artist, title: entry.title)
        if bbVersion(of: entry) != nil || bbBeat(of: entry) != nil { out.append(.bb) }
        if songDrums[key] != nil { out.append(.midi) }
        if ownSongs[key] != nil { out.append(.own) }
        if au.library.charts[key] != nil { out.append(.chart) }
        return out.isEmpty ? [.similar] : out
    }

    /// The chart of a Songs-tab entry, if PedalBeat has one.
    func chart(of entry: SongIndex.Entry) -> SongChart? { au.library.chart(artist: entry.artist, title: entry.title) }

    /// The bb beat of the song's beat style (its own, or the bb Songs pack's index for it), if it is there.
    private func bbBeat(of entry: SongIndex.Entry) -> SongInfo? {
        let style = entry.style.isEmpty ? packStyles[SongIndex.songKey(artist: entry.artist, title: entry.title)] ?? "" : entry.style
        return style.isEmpty ? nil : bbsBeats[SongIndex.normalize(style)]
    }

    private func bbVersion(of entry: SongIndex.Entry) -> SongInfo? {
        bbSongs[SongIndex.bbSongKey(artist: entry.artist, title: entry.title, beat: entry.style)]
            ?? bbSongsBySong[SongIndex.songKey(artist: entry.artist, title: entry.title)]
    }

    /// Artists offered in the Songs filter (scoped to the selected genre when set); with no genre, also the
    /// artists of own songs that aren't in the index.
    var songFilterArtists: [String] {
        let index = SongIndex.artists(inGenre: songGenre)
        guard songGenre == nil else { return index }
        let known = Set(index)
        var extra: [String] = []
        for e in ownEntries where !known.contains(e.artist) && !extra.contains(e.artist) { extra.append(e.artist) }
        return index + extra.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    var hasBBSBeats: Bool { !bbsBeats.isEmpty || !bbSongs.isEmpty }
    /// Songs with their own drums from a MIDI song pack.
    var hasMIDIVersions: Bool { !songDrums.isEmpty }

    /// What a Songs-tab row plays.
    /// - bb: the imported bb version (a "bb songs" folder), else the .BBS beat of the song's
    ///   style with the song's own bass and percussion on top (`extras`; `load` builds that).
    /// - MIDI: the song's own drum pattern (`original`).
    /// - Similar: the closest factory groove (not `exact`).
    /// Cheap: for list rows.
    func resolve(_ row: SongRow) -> (song: SongInfo, exact: Bool, original: Bool, extras: SongInfo?)? {
        let entry = row.entry
        let own = songDrums[SongIndex.songKey(artist: entry.artist, title: entry.title)]
        switch row.version {
        case .bb:
            if let v = bbVersion(of: entry) { return (v, true, false, nil) }
            return bbBeat(of: entry).map { ($0, true, false, own) }
        case .midi:
            return own.map { ($0, true, true, $0) }
        case .own:
            return ownSongs[SongIndex.songKey(artist: entry.artist, title: entry.title)].map { ($0, true, true, $0) }
        case .similar:
            return au.library.song(for: entry.target).map { ($0, false, false, nil) }
        case .chart:
            // The groove it plays with (the song itself is built when it is loaded).
            return chart(of: entry).flatMap { au.library.song(for: $0.target) }.map { ($0, true, false, nil) }
        }
    }

    /// Loads a song in the row's version, at the song's tempo.
    func load(_ row: SongRow) {
        if row.version == .chart { return loadChart(row) }
        guard let (beat, _, original, extras) = resolve(row) else {
            importMessage = "No groove found for “\(row.entry.title)” (\(row.entry.target.label))."
            return
        }
        // A .BBS beat keeps its parts; the song's own bass and percussion come on top.
        let song = original ? beat : extras.flatMap { au.library.beat(beat, withBassAndPercussionOf: $0) } ?? beat
        select(song)
        loadedRow = row
        tempo = min(max(row.version == .own ? song.tempo   // the user's own project: its tempo
                        : SongIndex.playTempo(indexBPM: row.entry.bpm, drumsTempo: song.tempo, ownDrums: original), 30), 300)
        set(.tempo, tempo)
        if hostSync { hostSync = false; set(.hostSync, 0) }
    }

    /// A song from its chart: its groove, a bass along its chords, its form for Bass Follow, at its tempo (the song
    /// map shows it with Pro).
    private func loadChart(_ row: SongRow) {
        guard let chart = chart(of: row.entry), let song = au.library.chartSong(chart) else {
            importMessage = "No chords found for “\(row.entry.title)”."
            return
        }
        select(song)
        loadedRow = row
        tempo = min(max(chart.bpm, 30), 300)
        set(.tempo, tempo)
        if hostSync { hostSync = false; set(.hostSync, 0) }
    }

    func select(_ song: SongInfo) {
        loadedRow = nil
        selectedSong = song.id
        set(.song, Double(song.id))
        tempo = song.tempo
        set(.tempo, song.tempo)
        loadMix(forKey: song.key)
        // Keep an open Mix Song sheet pointed at the newly selected song.
        if songMixer != nil {
            songMixer = makeMixer(for: song)
        }
    }

    /// The Songs-tab row `delta` from the one playing (nil at either end, or no Songs-tab song playing).
    private func songRowStep(_ delta: Int) -> SongRow? {
        guard let row = loadedRow else { return nil }
        let rows = songRows
        guard let i = rows.firstIndex(of: row), rows.indices.contains(i + delta) else { return nil }
        return rows[i + delta]
    }

    /// The name of the song `step(delta)` would select (nil at either end): the setlist's when one is on.
    func stepTitle(_ delta: Int) -> String? {
        if let j = setlistTarget(delta) { return setlistEntries[j].title }
        if !setlistEntries.isEmpty { return nil }
        if let r = songRowStep(delta) { return r.entry.title }
        if loadedRow != nil { return nil }
        let list = genres.flatMap(\.1)
        guard let i = list.firstIndex(where: { $0.id == selectedSong }) else { return nil }
        let j = i + delta
        return list.indices.contains(j) ? list[j].name.components(separatedBy: " · ").last : nil
    }

    /// Previous / next song: through the active setlist, else the library list.
    func step(_ delta: Int) {
        if !setlistEntries.isEmpty {
            if let j = setlistTarget(delta) { playSetlistEntry(j) }
            return
        }
        // A song of the Songs tab: the songs list (as filtered), not the beats.
        if loadedRow != nil {
            if let r = songRowStep(delta) { load(r) }
            return
        }
        let list = genres.flatMap(\.1)
        guard let i = list.firstIndex(where: { $0.id == selectedSong }) else {
            if let f = list.first { select(f) }
            return
        }
        let j = min(max(i + delta, 0), list.count - 1)
        select(list[j])
        expandedGenre = list[j].genre
    }

    func send(_ c: PedalCommand) { engine.send(c) }
    func gotoPart(_ i: Int) { engine.gotoPart(i) }

    func nudgeTempo(_ d: Double) { setTempo(tempo + d) }

    /// A tempo typed in, 30–300 BPM in whole steps.
    func setTempo(_ bpm: Double) {
        tempo = min(max(bpm.rounded(), 30), 300)
        set(.tempo, tempo)
    }

    func tapTempo() {
        let now = Date()
        tapTimes = tapTimes.filter { now.timeIntervalSince($0) < 2.5 }
        tapTimes.append(now)
        guard tapTimes.count >= 2 else { return }
        let intervals = zip(tapTimes.dropFirst(), tapTimes).map { $0.timeIntervalSince($1) }
        let avg = intervals.reduce(0, +) / Double(intervals.count)
        guard avg > 0 else { return }
        tempo = min(max((60 / avg).rounded(), 30), 300)
        set(.tempo, tempo)
        if hostSync { hostSync = false; set(.hostSync, 0) }
    }

    func resetTempoToSong() {
        if let s = currentSong { tempo = s.tempo; set(.tempo, s.tempo) }
    }

    // MARK: Import

    func importFiles(_ urls: [URL], asOneSong: Bool) {
        var files: [SongLibrary.ImportedFile] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let d = try? Data(contentsOf: url) { files.append(.init(name: url.lastPathComponent, data: d)) }
        }
        guard !files.isEmpty else { importMessage = "Couldn't read the selected files."; return }
        do {
            let added = try au.library.importMIDI(files, asOneSong: asOneSong)
            reloadSongs()
            if let first = added.first {
                select(first)
                expandedGenre = first.genre
            }
            // Whole songs were cut into intro, grooves, fills, ending (MIDISongSplitter): say what came out.
            let split = au.library.lastSplitSummaries
            if added.count == 1, let one = split.first {
                importMessage = "Imported “\(added[0].name)”: \(one.text)"
            } else if added.count == 1 {
                importMessage = "Imported “\(added[0].name)”"
            } else {
                importMessage = "Imported \(added.count) songs" + (split.isEmpty ? "" : " (\(split.count) cut into intro, grooves, fills and ending)")
            }
        } catch {
            importMessage = "Import failed: \(error.localizedDescription)"
        }
    }

    // MARK: Kits

    var kitName: String { kitNames.indices.contains(kit) ? kitNames[kit] : "Kit" }
    var currentKit: KitManager.Installed? { au.kits.installed(at: kit) }

    // MARK: Kit downloads (KitDownloads.swift)

    /// Fetches the download catalog once (again after a minute when that failed, e.g. offline).
    func loadKitCatalog() async {
        guard kitCatalog.isEmpty else { return }
        if let t = catalogAsked, Date().timeIntervalSince(t) < 60 { return }
        catalogAsked = Date()
        do {
            let (data, response) = try await URLSession.shared.data(from: KitCatalog.catalogURL)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return }
            kitCatalog = try JSONDecoder().decode(KitCatalog.self, from: data).kits
        } catch {
            // No connection: the menus just show no Get More section.
        }
    }

    /// The catalog's drum (or bass) kits that aren't installed.
    func downloadableKits(bass: Bool) -> [KitCatalog.Item] {
        let have = Set(sampleKits.map(\.id))
        return kitCatalog.filter { $0.isBass == bass && !have.contains($0.id) }
    }

    /// The progress of a drum (or bass) kit downloading now.
    func downloadProgress(bass: Bool) -> Double? {
        kitCatalog.first { $0.isBass == bass && kitDownloads[$0.id] != nil }.flatMap { kitDownloads[$0.id] }
    }

    /// Downloads `item`, installs it like an imported kit and switches to it.
    func setPadOn(_ on: Bool) { padOn = on; set(.padOn, on ? 1 : 0) }
    func setPadVolume(_ v: Double) { padVolume = min(max(v, 0), 1.5); set(.padVolume, padVolume) }
    func setPadChange(_ c: PadChange) { padChange = c; set(.padChange, Double(c.rawValue)) }
    func setPadSound(_ s: PadSound) {
        padSound = s
        set(.padSound, Double(s.rawValue))
        // A sampled sound whose kit isn't here yet: download it (not as the bass's sound).
        if let id = s.kitID, !au.kits.hasBassKit(id: id), let item = kitCatalog.first(where: { $0.id == id }) {
            downloadKit(item, selectAsBass: false)
        }
    }
    /// The pads' sampled sound needs a kit that isn't installed (and isn't downloading).
    var padKitMissing: Bool {
        guard let id = padSound.kitID else { return false }
        return !au.kits.hasBassKit(id: id) && kitDownloads[id] == nil
    }
    var padKitProgress: Double? { padSound.kitID.flatMap { kitDownloads[$0] } }

    func downloadKit(_ item: KitCatalog.Item) { downloadKit(item, selectAsBass: true) }

    func downloadKit(_ item: KitCatalog.Item, selectAsBass: Bool) {
        guard kitDownloads[item.id] == nil else { return }
        kitDownloads[item.id] = 0
        Task {
            defer { kitDownloads[item.id] = nil }
            do {
                let file = try await KitDownload { p in
                    Task { @MainActor in
                        if self.kitDownloads[item.id] != nil { self.kitDownloads[item.id] = p }
                    }
                }.run(item)
                defer { try? FileManager.default.removeItem(at: file) }
                importKits([file], selectLast: !item.isBass)
                if item.isBass, selectAsBass, let index = au.kits.bassKitIndex(forID: item.id) { bass.selectKit(index) }
            } catch {
                importMessage = "\(item.name) couldn't be downloaded. \(error.localizedDescription)"
            }
        }
    }

    func reloadKits() {
        sampleKits = au.kits.kits
        kitNames = au.kits.allKitNames
        bass.sampledKits = au.kits.bassKits.enumerated().map { (BassKit.count + $0.offset, $0.element.name) }
        availablePercKits = au.kits.availablePercLayerKits
        // A kit the pads' sound needs may have just arrived.
        PedalBeatAudioUnit.selectPadKit(engine: engine, kits: au.kits)
        availableShakerSources = au.kits.availableShakerSources
        kitLoading = au.kits.isLoading
        // The first sampled drum kit arrived (e.g. imported on iOS) while a synthesized one plays: switch to it.
        if au.kits.playable(kit) != kit { selectKit(au.kits.playable(kit)) }
        if let e = au.kits.loadError, e != shownKitError {
            shownKitError = e
            importMessage = "The kit couldn't be loaded. \(e)"
        }
    }

    func selectKit(_ index: Int) {
        kit = index
        set(.kit, Double(index))
        kitLoading = au.kits.isLoading
    }

    // MARK: Kit Editor

    /// Whether the kit playing can be edited (a sampled drum kit).
    var canEditKit: Bool { currentKit?.manifest.isDrumKit == true }

    func editKit() {
        guard requirePro(.kitEditor) else { return }
        guard let k = currentKit, k.manifest.isDrumKit else {
            importMessage = "Pick a sampled drum kit first: the editor starts from it."
            return
        }
        kitEditor = KitEditor(base: k, returnIndex: kit, au: au, kits: sampleKits)
    }

    /// Back without saving: the kit from before plays again.
    func closeKitEditor() {
        guard let e = kitEditor else { return }
        kitEditor = nil
        au.kits.select(index: e.returnIndex)
        selectKit(e.returnIndex)
    }

    /// Saved: the new kit plays.
    func finishKitEditor(selecting index: Int) {
        kitEditor = nil
        reloadKits()
        au.kits.select(index: index)
        selectKit(index)
    }

    // MARK: Mix Song (per-song levels, same entry pattern as Edit Song)

    func mixSong(_ song: SongInfo) {
        select(song)
        songMixer = makeMixer(for: song)
    }

    /// Mixer for `song` with a strip for each voice it plays: its patterns, the accent crash and
    /// kick, and the percussion layers that play with it (own ones, else the generated ones with Auto).
    private func makeMixer(for song: SongInfo) -> SongMixer {
        var voices = au.library.usedDrums(song)
        let own = au.library.percussion(for: song)
        let layers = own.isEmpty && percAuto ? au.library.autoPercussion(for: song) : own
        for inst in layers { voices.insert(inst.drum) }
        return SongMixer(key: song.key, name: song.name,
                         voices: Drum.allCases.filter { voices.contains($0) }, hasBass: song.hasBass)
    }

    /// A song's Sounds (kept in `SongSettingsStore`; the plug-in applies them on every song change).
    func loadMix(forKey key: String?) {
        guard let key, !key.isEmpty else {
            mixGains = Array(repeating: 1, count: Drum.count)
            engine.resetMixGains()
            return
        }
        let store = au.songSettings
        // Sounds kept in this device's settings before 12.12.2026 move to the store (shared, exported).
        if store.sounds(key) == nil, let old = UserDefaults.standard.array(forKey: mixDefaultsKey(key)) as? [Double],
           old.count == Drum.count {
            store.setSounds(key, old)
            UserDefaults.standard.removeObject(forKey: mixDefaultsKey(key))
        }
        if let saved = store.sounds(key), saved.count == Drum.count {
            mixGains = saved
            for d in Drum.allCases { engine.setMixGain(drum: d, Float(saved[d.rawValue])) }
        } else {
            mixGains = Array(repeating: 1, count: Drum.count)
            engine.resetMixGains()
        }
    }

    func setMixGain(_ drum: Drum, _ gain: Double) {
        let g = min(max(gain, 0), 2)
        mixGains[drum.rawValue] = g
        engine.setMixGain(drum: drum, Float(g))
        if let key = songMixer?.key ?? currentSong?.key { au.songSettings.setSounds(key, mixGains) }
    }

    func resetMixGains() {
        mixGains = Array(repeating: 1, count: Drum.count)
        engine.resetMixGains()
        if let key = songMixer?.key ?? currentSong?.key { au.songSettings.setSounds(key, nil) }
    }

    private func mixDefaultsKey(_ songKey: String) -> String {
        "pedalbeat.songMix.\(songKey)"
    }

    // MARK: Remember for this song

    /// Pins the current song with what is set now (its kits, levels and feel come back whenever it is selected),
    /// or takes the pin off (the general settings again).
    func pinSong(_ on: Bool) {
        if on { guard requirePro(.pin) else { return } }   // taking a pin off is always possible
        au.pinCurrentSong(on)
        pullSongSettings()
    }

    /// After a song's settings were applied: the kits, levels, pin and Sounds as they are now.
    func pullSongSettings() {
        pullParameters()
        reloadKits()
        songPinned = au.currentSongPinned
        if let key = currentSong?.key, mixGains != (au.songSettings.sounds(key) ?? Array(repeating: 1, count: Drum.count)) {
            loadMix(forKey: key)
        }
    }

    /// Kit indices shift when kits are added or removed; keep the current one selected.
    private func keepKit(id: String?) {
        guard let id else { return }
        if let idx = au.kits.index(forID: id) { if idx != kit { kit = idx; set(.kit, Double(idx)) } }
        else { selectKit(0) }
    }

    /// `.pbkit` files anywhere in a folder (read while the caller holds the folder's access).
    nonisolated static func kitFiles(in folder: URL) -> [URL] {
        guard let en = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil,
                                                      options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        return en.compactMap { $0 as? URL }.filter { $0.pathExtension.lowercased() == "pbkit" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Whether a folder holds songs to import: MIDI files, song.json or a .BBS SONGS folder.
    nonisolated static func hasSongFiles(in folder: URL) -> Bool {
        if BBSImport.songsFolder(in: folder) != nil { return true }
        guard let en = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil,
                                                      options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return false }
        return en.contains { f in
            guard let f = f as? URL else { return false }
            return ["mid", "midi", "smf"].contains(f.pathExtension.lowercased()) || f.lastPathComponent.lowercased() == SongLibrary.songFileName
        }
    }

    /// `selectLast`: switch to the last imported kit (picking kits); a whole folder of kits keeps the current one.
    func importKits(_ urls: [URL], selectLast: Bool = true) {
        let currentID = currentKit?.id
        var names: [String] = [], errors: [String] = []
        var lastID: String?
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let idx = try au.kits.importKit(from: url)
                if let k = au.kits.installed(at: idx) { names.append(k.name); lastID = k.id }
            } catch {
                errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        keepKit(id: currentID)
        if selectLast, let id = lastID, let idx = au.kits.index(forID: id) { selectKit(idx) }
        reloadKits()
        if !errors.isEmpty {
            importMessage = (names.isEmpty ? "" : "Imported \(names.joined(separator: ", ")). ") + "Failed: " + errors.joined(separator: "; ")
        } else if !names.isEmpty {
            importMessage = names.count == 1 ? "Kit “\(names[0])” installed" : "Installed \(names.count) kits"
        }
    }

    func removeKit(_ k: KitManager.Installed) {
        let currentID = currentKit?.id
        au.kits.remove(id: k.id)
        keepKit(id: currentID == k.id ? nil : currentID)
        if currentID == k.id { selectKit(min(k.manifest.fallbackSynthKit, Kits.all.count - 1)) }
        reloadKits()
    }

    // MARK: Folder import

    nonisolated static func isDirectory(_ url: URL) -> Bool {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    /// Most MIDI files (and song.json files) one folder import reads. Room for the bb Songs
    /// folder (≈ 18 000 files: beats, the songs' bb versions and their percussion) or the MIDI
    /// Songs one (≈ 15 000) with room to spare; each file is at most 4 MB.
    nonisolated static let maxFolderFiles = 40_000

    /// Imports whole folders of MIDI files (e.g. a loop pack). Runs off the main thread;
    /// every pack/style folder becomes a group in the song browser.
    func importFolders(_ urls: [URL]) {
        guard !importing else { return }
        importing = true
        let library = au.library
        Task.detached(priority: .userInitiated) { [weak self] in
            var entries: [MIDIFolderImport.Entry] = []
            var limited = false
            let maxFiles = PedalViewModel.maxFolderFiles
            var bbFailed: [String] = []
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                // A .BBS SD card or project folder: convert its songs.
                if let songsDir = BBSImport.songsFolder(in: url) {
                    let r = BBSImport.entries(songsFolder: songsDir)
                    entries += r.entries
                    bbFailed += r.failed
                    continue
                }
                let root = url.standardizedFileURL
                let baseCount = root.deletingLastPathComponent().pathComponents.count
                guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey],
                                                               options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
                // `allObjects`, not `for … in en`: an enumerator's iterator isn't available in async contexts.
                let files = en.allObjects.compactMap { $0 as? URL }.filter {
                    ["mid", "midi", "smf"].contains($0.pathExtension.lowercased())
                        || $0.lastPathComponent.lowercased() == SongLibrary.songFileName
                }
                for f in files {
                    if entries.count >= maxFiles { limited = true; break }
                    guard let d = try? Data(contentsOf: f), d.count < 4_000_000 else { continue }
                    entries.append(.init(path: Array(f.standardizedFileURL.pathComponents.dropFirst(baseCount)), data: d))
                }
            }
            let result = library.importFolder(entries)
            let found = entries.count
            await self?.finishFolderImport(result, found: found, limited: limited, bbsFailed: bbFailed)
        }
    }

    private func finishFolderImport(_ r: SongLibrary.FolderImportResult, found: Int, limited: Bool, bbsFailed: [String] = []) {
        importing = false
        reloadSongs()
        if let first = r.songs.first {
            select(first)
            expandedGenre = first.genre
        }
        var msg: String
        let layers = PercussionInstrument.allCases.compactMap { i in
            r.percussion[i].map { "\($0) \(i.name.lowercased()) part\($0 == 1 ? "" : "s")" }
        }
        if found == 0 { msg = "No MIDI files found in that folder." }
        else if r.songs.isEmpty && layers.isEmpty { msg = "None of the \(found) MIDI files contained drum notes." }
        else if r.songs.isEmpty { msg = "" }
        else {
            msg = "Imported \(r.songs.count) song\(r.songs.count == 1 ? "" : "s") in \(r.groups.count) group\(r.groups.count == 1 ? "" : "s")"
            msg += r.groups.count <= 4 ? ": " + r.groups.joined(separator: ", ") + "." : "."
        }
        if !layers.isEmpty {
            msg += (msg.isEmpty ? "" : " ") + "Imported percussion: " + layers.joined(separator: ", ")
                + ". They play with the song of the same artist and title from “drum songs”; switch them in the Percussion section."
        }
        if !r.skipped.isEmpty { msg += " Skipped \(r.skipped.count) file\(r.skipped.count == 1 ? "" : "s") without usable drum notes." }
        if limited { msg += " Only the first \(PedalViewModel.maxFolderFiles) files were read." }
        if !bbsFailed.isEmpty {
            msg += " \(bbsFailed.count) .BBS song\(bbsFailed.count == 1 ? "" : "s") couldn't be read: "
                + bbsFailed.prefix(5).joined(separator: ", ") + (bbsFailed.count > 5 ? "…" : "") + "."
        }
        importMessage = msg
    }

    /// Removes every imported song in a browser group.
    func removeGroup(_ genre: String) {
        au.library.hide(genre: genre)
        reloadSongs()
        if expandedGenre == genre { expandedGenre = nil }
    }

    /// Song packs (.pbcp): kept with PedalBeat and loaded now (`PedalBeatAudioUnit.importSongPack`).
    func importSongPacks(_ urls: [URL]) {
        var lines: [String] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let r = try au.importSongPack(from: url)
                var line = "“\(url.deletingPathExtension().lastPathComponent)”: \(r.added) of \(r.total) songs added"
                if r.added < r.total {
                    line += r.replaces
                        ? "; the songs PedalBeat already had are replaced by this pack's versions the next time PedalBeat starts"
                        : "; the others were already there"
                }
                lines.append(line + ".")
            } catch {
                lines.append("“\(url.lastPathComponent)” is not a PedalBeat song pack: \(error.localizedDescription)")
            }
        }
        reloadSongs()
        importMessage = lines.joined(separator: "\n")
    }

    func isUserGroup(_ songs: [SongInfo]) -> Bool { !songs.isEmpty && songs.allSatisfy(\.isUser) }

    /// Routes picked or dropped items: folders -> folder import, .pbkit -> kits, .pbcp -> song packs,
    /// .pbforms -> local section names, MIDI -> songs.
    func importAny(_ urls: [URL], askMode: ([URL]) -> Void) {
        let folders = urls.filter { PedalViewModel.isDirectory($0) }
        // Kits inside a picked folder (e.g. "PedalBeat Kits" next to the installer) install like picked
        // .pbkit files; the folder's songs (if any) import as usual.
        var songFolders: [URL] = []
        for f in folders {
            let scoped = f.startAccessingSecurityScopedResource()
            defer { if scoped { f.stopAccessingSecurityScopedResource() } }
            let kits = PedalViewModel.kitFiles(in: f)
            if !kits.isEmpty { importKits(kits, selectLast: false) }
            if kits.isEmpty || PedalViewModel.hasSongFiles(in: f) { songFolders.append(f) }
        }
        if !songFolders.isEmpty, requirePro(.importMIDI) { importFolders(songFolders) }
        let urls = urls.filter { !folders.contains($0) }
        let kitURLs = urls.filter { $0.pathExtension.lowercased() == "pbkit" }
        let packURLs = urls.filter { $0.pathExtension.lowercased() == ContentPack.fileExtension }
        if !packURLs.isEmpty { importSongPacks(packURLs) }
        let formURLs = urls.filter { $0.pathExtension.lowercased() == SongForms.fileExtension }
        if !formURLs.isEmpty { importSongForms(formURLs) }
        let exports = urls.filter { $0.pathExtension.lowercased() == ExportArchive.fileExtension }
        if !exports.isEmpty, requirePro(.export) { importExports(exports) }
        let midi = urls.filter { ["mid", "midi", "smf", "cwp"].contains($0.pathExtension.lowercased()) }
        if !kitURLs.isEmpty { importKits(kitURLs) }
        guard !midi.isEmpty, requirePro(.importMIDI) else { return }
        if midi.count == 1 { importFiles(midi, asOneSong: true) }
        else { askMode(midi) }
    }

    /// Local Ultimate Guitar section names (`.pbforms`): kept with the user library for later MIDI imports.
    func importSongForms(_ urls: [URL]) {
        var lines: [String] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let n = try au.library.importSongForms(from: url)
                lines.append("“\(url.deletingPathExtension().lastPathComponent)”: \(n) song\(n == 1 ? "" : "s") with section names. Matching MIDI files get those names on the next import.")
            } catch {
                lines.append("“\(url.lastPathComponent)” is not a PedalBeat song forms file: \(error.localizedDescription)")
            }
        }
        importMessage = lines.joined(separator: "\n")
    }

    // MARK: Song editor

    func editSong(_ song: SongInfo) {
        let lib = au.library
        // Factory songs become MIDI files in a draft; it replaces the original only when saved.
        guard let rec = lib.beginEditing(song), let layout = rec.layout ?? lib.automaticLayout(forKey: song.key) else {
            importMessage = "This song can't be edited."
            return
        }
        let editor = SongEditor(key: song.key, name: song.name, layout: layout,
                                files: lib.fileInfo(forKey: song.key), automatic: lib.automaticLayout(forKey: song.key))
        editor.model = self
        songEditor = editor
    }

    /// Plays one file of the song being edited (with its bass line) with the current kit and tempo.
    func previewFile(_ editor: SongEditor, _ name: String) {
        guard let pattern = au.library.previewPattern(forKey: editor.key, file: name) else {
            importMessage = "“\(name)” can't be played."
            return
        }
        editor.previewingFile = name
        let role = editor.info(name)?.role
        engine.preview(pattern: pattern, loop: role == "Groove" || role == "Bass",
                       bass: au.library.previewBassPattern(forKey: editor.key, file: name) ?? -1)
    }

    /// Editor closed (saved, cancelled or swiped away): stop audition, drop an unsaved draft.
    func closeSongEditor(_ editor: SongEditor) {
        stopPreview(editor)
        au.library.cancelEditing(key: editor.key)
    }

    func isEditedFactorySong(_ song: SongInfo) -> Bool { song.isUser && au.library.isEditedFactorySong(key: song.key) }

    func revertToFactory(_ song: SongInfo) {
        let wasSelected = song.id == selectedSong
        guard let factory = au.library.revertToFactory(key: song.key) else { return }
        reloadSongs()
        if wasSelected { select(factory) }
    }

    func stopPreview(_ editor: SongEditor) {
        if editor.previewingFile != nil || engine.status.previewing { engine.stopPreview() }
        editor.previewingFile = nil
    }

    func saveSongEditor(_ editor: SongEditor) {
        do {
            stopPreview(editor)
            let info = try au.library.updateSong(key: editor.key, name: editor.name, layout: editor.layout)
            reloadSongs()
            select(info)
            expandedGenre = info.genre
            songEditor = nil
        } catch {
            importMessage = "Couldn't save the song: \(error.localizedDescription)"
        }
    }

    func remove(_ song: SongInfo) {
        au.library.hide(key: song.key)
        reloadSongs()
    }
}
