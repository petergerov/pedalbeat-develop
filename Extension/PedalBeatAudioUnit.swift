import AudioToolbox
import AVFoundation
import CoreAudioKit
import os

/// What reaches Bass Follow, for the UI and the input log.
public struct InputStatus: Sendable {
    public enum Source: Int, Sendable { case none, sideChain, trackInput }
    public var source: Source
    /// Result of the last Side Chain (bus 1) pull; `nil` when the host passes no pull block.
    public var sideChainResult: OSStatus?
    /// Recent peak 0…1 of the Side Chain and of the track / main input (bus 0).
    public var sideChainLevel: Float
    public var trackLevel: Float
    /// The host answered pulls with pointers to its own memory instead of filling ours.
    public var hostBuffers: Bool
}

/// Pull buffer for one input bus, laid out exactly like the bus format.
/// AURenderPullInputBlock may fill the buffers we pass or replace `mData` with memory the
/// host owns (the out-of-process AUv3 bridge does), so samples are read back through the list.
private final class InputBusBuffer {
    private let pcm: AVAudioPCMBuffer
    private let original: UnsafePointer<AudioBufferList>
    private let list: UnsafeMutablePointer<AudioBufferList>
    private let interleaved: Bool
    private let channels: Int
    private let bytesPerFrame: UInt32
    let summary: String

    init?(bus: AUAudioUnitBus, maxFrames: AUAudioFrameCount) {
        let format = bus.format
        guard format.commonFormat == .pcmFormatFloat32,
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: maxFrames) else { return nil }
        self.pcm = pcm
        original = pcm.audioBufferList
        list = pcm.mutableAudioBufferList
        interleaved = format.isInterleaved
        channels = max(Int(format.channelCount), 1)
        bytesPerFrame = format.streamDescription.pointee.mBytesPerFrame
        summary = "\(channels) ch \(interleaved ? "interleaved" : "deinterleaved")"
            + (bus.isEnabled ? "" : " (disabled)")
    }

    /// Pulls `bus` into planar `left`/`right` (mono goes to both, silence on error).
    func pull(bus: Int, frames: Int, timestamp: UnsafePointer<AudioTimeStamp>, block: AURenderPullInputBlock,
              left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>,
              hostBuffers: inout Bool) -> OSStatus {
        let ours = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: original))
        let abl = UnsafeMutableAudioBufferListPointer(list)
        // The previous pull may have left host pointers in the list.
        list.pointee.mNumberBuffers = original.pointee.mNumberBuffers
        for i in 0..<ours.count {
            abl[i] = AudioBuffer(mNumberChannels: ours[i].mNumberChannels,
                                 mDataByteSize: UInt32(frames) * bytesPerFrame, mData: ours[i].mData)
        }
        var flags = AudioUnitRenderActionFlags()
        let status = block(&flags, timestamp, AUAudioFrameCount(frames), bus, list)
        let count = min(abl.count, ours.count)
        guard status == noErr, count > 0, let first = abl[0].mData else {
            left.update(repeating: 0, count: frames)
            right.update(repeating: 0, count: frames)
            return status
        }
        if first != ours[0].mData { hostBuffers = true }
        if interleaved {
            let src = first.assumingMemoryBound(to: Float.self)
            let second = channels > 1 ? 1 : 0
            for i in 0..<frames {
                left[i] = src[i * channels]
                right[i] = src[i * channels + second]
            }
        } else {
            left.update(from: first.assumingMemoryBound(to: Float.self), count: frames)
            if count > 1, let r = abl[1].mData {
                right.update(from: r.assumingMemoryBound(to: Float.self), count: frames)
            } else {
                right.update(from: left, count: frames)
            }
        }
        return noErr
    }
}

/// AUv3 drum engine. Registered as:
/// - `aumu` instrument (`pdbt`) — Side Chain on input bus 1 (bus 0 as fallback) for Bass Follow
/// - `aumf` music effect (`pdbf`) — strip audio on bus 0 + Logic Side Chain on bus 1
/// MIDI pedal control + MIDI out (drums ch 10, bass ch 2) work in both forms.
public final class PedalBeatAudioUnit: AUAudioUnit, @unchecked Sendable {
    public let engine = DrumEngine()
    public let library: SongLibrary
    public let kits: KitManager
    /// The user's setlists (shared by the app and every host), next to the user library.
    public let setlists = SetlistStore(url: PedalBeatAudioUnit.libraryFolder.appendingPathComponent("setlists.json"))
    /// The setlists in iCloud too, the same on every device (`SetlistCloud`).
    private lazy var setlistCloud = SetlistCloud(store: setlists)
    /// What songs keep for themselves: "Remember for this song" (kits, levels, feel) and their Sounds
    /// (`SongSettingsStore`), next to the user library.
    public let songSettings = SongSettingsStore(url: PedalBeatAudioUnit.libraryFolder.appendingPathComponent("song-settings.json"))
    /// The song the settings were last applied for (store index, -1 = none yet) and its key.
    private var settingsSong = -1
    private var settingsSongKey: String?
    /// Watches for a new song (the pedal, a Program Change or a setlist step change it inside the engine).
    private var songWatch: DispatchSourceTimer?
    /// Above 0 while settings are applied or a project restored: their parameter changes aren't the user's.
    private let settingsQuiet = AtomicInt(0)
    /// A project being restored (-2), then the song it restored (until the watch has taken it, -1 = none): the
    /// project's values win over that song's pin and the general settings.
    private let restoredSong = AtomicInt(-1)
    /// The general settings when the current (unpinned) song was selected: pinning it gives it the changes made
    /// since (set it up, then pin it), and the general settings go back to these.
    private var generalAtArrival: SongSettings?
    /// Called (on the main thread) after a song's settings were applied, e.g. to refresh the UI.
    public var onSongSettingsApplied: (() -> Void)?
    /// The setlist Next / Previous Song follow (nil = the library order). Kept with the project; a new
    /// instance starts with the one used last.
    public var activeSetlistID: UUID? = PedalBeatAudioUnit.lastActiveSetlist {
        didSet {
            guard activeSetlistID != oldValue else { return }
            PedalBeatAudioUnit.lastActiveSetlist = activeSetlistID
            applySetlist()
            onViewStateChange?()
        }
    }
    static let libraryFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("PedalBeat/Library")
    /// Song packs (.pbcp) the user imported: kept here and loaded at every launch, before the built-in ones.
    static let importedSongsFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("PedalBeat/Songs", isDirectory: true)

    /// Imports a song pack (.pbcp): checks it, keeps a copy (replacing one of the same name) and loads its songs.
    /// Songs PedalBeat already has (the built-in pack, an earlier import) stay until the next launch, when the
    /// imported copy loads first and so replaces them. Returns the songs added now and the songs in the pack.
    public func importSongPack(from url: URL) throws -> (added: Int, total: Int, replaces: Bool) {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let contents = try ContentPack.decode(data)
        let folder = Self.importedSongsFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = url.pathExtension.lowercased() == ContentPack.fileExtension ? url.lastPathComponent
            : url.deletingPathExtension().lastPathComponent + "." + ContentPack.fileExtension
        let dest = folder.appendingPathComponent(name)
        let builtInNames = Set(ContentPack.builtInPacks(in: ResourceBundles.all(PedalBeatAudioUnit.self))
            .map(\.lastPathComponent) + ContentPack.installedPacks().map(\.lastPathComponent))
        let replaces = FileManager.default.fileExists(atPath: dest.path) || builtInNames.contains(name)
        if dest.standardizedFileURL != url.standardizedFileURL {
            if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
            try data.write(to: dest, options: .atomic)
        }
        let added = library.loadContentPack(at: dest)
        if added > 0 || !contents.index.isEmpty { library.onChange?() }
        Self.log.notice("Imported song pack \(name, privacy: .public): \(added) of \(contents.songs.count) songs added")
        return (added, contents.songs.count, replaces)
    }
    /// The pads' sampled kit when the pads are on with a sampled sound (Celli, Contrabass), else none.
    static func selectPadKit(engine: DrumEngine, kits: KitManager) {
        let sound = PadSound(rawValue: Int(engine.parameter(.padSound))) ?? .shimmer
        kits.selectPadKit(id: engine.parameter(.padOn) >= 0.5 ? sound.kitID : nil)
    }

    private static let lastSetlistDefaultsKey = "pedalbeat.lastActiveSetlist"
    private static var lastActiveSetlist: UUID? {
        get { UserDefaults.standard.string(forKey: lastSetlistDefaultsKey).flatMap(UUID.init(uuidString:)) }
        set { UserDefaults.standard.set(newValue?.uuidString ?? "", forKey: lastSetlistDefaultsKey) }
    }

    private var outputBuses: [AUAudioUnitBus] = []
    private var _outputBusses: AUAudioUnitBusArray!
    private var mainInputBus: AUAudioUnitBus!
    private var guitarInputBus: AUAudioUnitBus!
    private var _inputBusses: AUAudioUnitBusArray!
    private var _parameterTree: AUParameterTree!
    private var renderFrames = 4096
    /// The MIDI out channels the last render sent on (render thread only).
    fileprivate var midiDrumChannelSent = 10
    /// The virtual MIDI source "PedalBeat Clock" (`MIDIClockPort`): made the first time MIDI Clock Out is turned on
    /// and then kept (the render thread reads it without a lock, so it is set once and never cleared).
    nonisolated(unsafe) fileprivate var clockPort: MIDIClockPort?
    nonisolated(unsafe) fileprivate var renderSampleRate: Double = 48000
    /// For MIDI Settings: whether other apps see the clock port, or why not (nil: not made yet).
    public var clockPortStatus: String? {
        guard let p = clockPort else { return nil }
        return p.isAvailable ? "Other apps (Loopy Pro: Synchronization › MIDI Clock sources) see it as “\(MIDIClockPort.name)”."
            : "The “\(MIDIClockPort.name)” MIDI port couldn't be made here: \(p.error ?? "")."
    }

    /// Makes the clock port once (main thread).
    fileprivate func makeClockPort() {
        guard clockPort == nil else { return }
        clockPort = MIDIClockPort()
    }
    fileprivate var midiBassChannelSent = 2
    /// Side Chain audio for analysis (audio-thread only after allocate).
    private var guitarL: UnsafeMutablePointer<Float>!
    private var guitarR: UnsafeMutablePointer<Float>!
    /// Track / main input (bus 0): Music Effect dry passthrough, and analysis without Side Chain.
    private var trackL: UnsafeMutablePointer<Float>!
    private var trackR: UnsafeMutablePointer<Float>!
    private var mainInput: InputBusBuffer?
    private var sideChainInput: InputBusBuffer?
    /// `true` when loaded as Music Effect (`aumf`).
    private let guitarOnMainInput: Bool
    /// PedalBeat Drums FX (a Music Effect on the guitar track: Bass Follow hears its own input).
    public var isGuitarEffect: Bool { guitarOnMainInput }
    /// Track audio ready to mix under the drums (aumf only).
    private var trackPulledThisCycle = false
    /// A quiet Side Chain keeps priority over the track input for this many frames.
    private var sideChainHold = 0
    private var sideChainHoldFrames = 96000
    private var sideChainPeak: Float = 0
    private var trackPeak: Float = 0
    /// Input diagnostics (audio thread writes, UI and log read).
    private let inSource = AtomicInt(InputStatus.Source.none.rawValue)
    /// `mach_absolute_time` of the last render cycle (0 = never): shows whether the host runs the plugin.
    private let lastRenderTicks = AtomicInt(0)

    /// Seconds since the host last ran the plugin (infinity: not yet). Logic, for one, runs a
    /// software instrument only while its track is selected or playing.
    public var secondsSinceRender: Double {
        let t = UInt64(truncatingIfNeeded: lastRenderTicks.value)
        guard t > 0 else { return .infinity }
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        let now = mach_absolute_time()
        guard now > t else { return 0 }
        return Double(now - t) * Double(tb.numer) / Double(tb.denom) / 1e9
    }
    private let inSideChainResult = AtomicInt(Int(kAudioUnitErr_NoConnection))
    private let inSideChainLevel = AtomicFloat(0)
    private let inTrackLevel = AtomicFloat(0)
    private let inHostBuffers = AtomicInt(0)
    private static let noPullBlock = Int(Int32.min)
    private static let log = Logger(subsystem: "com.pedalbeat.au", category: "input")
    private var inputLogTimer: DispatchSourceTimer?

    public override init(componentDescription: AudioComponentDescription,
                         options: AudioComponentInstantiationOptions = []) throws {
        library = SongLibrary(store: engine.store)
        kits = KitManager(engine: engine, installedDirectory: InstalledContent.kitsFolder)
        kits.ensureBundledLayerKits(from: ResourceBundles.all(PedalBeatAudioUnit.self))
        // The Solitito chord model is downloaded when the Solitito Guitar profile first needs it.
        SolititoModel.onMissing = { SolititoDownload.start() }
        // The sampled drum and bass kit built into the plug-in (Kits/, BassKits/).
        kits.addBundledKits(from: ResourceBundles.all(PedalBeatAudioUnit.self))
        // Songs that ship with PedalBeat (iOS: MIDI Songs and bb Songs built in) or were installed with it
        // (macOS: the MIDI Songs and bb Songs installers); before the user library so edited copies replace them.
        // Song packs the user imported (.pbcp, `importSongPack`) come first, so a newer copy of a pack wins.
        let builtIn = ContentPack.builtInPacks(in: ResourceBundles.all(PedalBeatAudioUnit.self))
        for pack in ContentPack.installedPacks(in: Self.importedSongsFolder) + builtIn + ContentPack.installedPacks() {
            let t0 = Date()
            let n = library.loadContentPack(at: pack)
            Self.log.notice("Song pack \(pack.lastPathComponent, privacy: .public): \(n) songs in \(Int(Date().timeIntervalSince(t0) * 1000)) ms")
        }
        library.useUserLibrary(at: Self.libraryFolder.appendingPathComponent("imports.plist"))
        guitarOnMainInput = componentDescription.componentType == kAudioUnitType_MusicEffect
        engine.multiOut = !guitarOnMainInput
        try super.init(componentDescription: componentDescription, options: options)
        // Audio FX strips rarely get MIDI Start — follow host Play/Stop by default.
        if guitarOnMainInput { engine.setParameter(.followTransport, 1) }

        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        // Music Effect: single stereo out (hosts treat multi-out FX oddly). Instrument: Main, Percussion
        // and Bass, then silent outputs up to `hostOutputCount` (macOS only, for Logic).
        let names: [String] = guitarOnMainInput
            ? [MixBus.main.displayName]
            : MixBus.allCases.map(\.displayName)
                + (MixBus.count..<Self.hostOutputCount).map { "Unused \($0 + 1)" }
        outputBuses = try names.map { name in
            let b = try AUAudioUnitBus(format: format)
            b.maximumChannelCount = 2
            b.name = name
            return b
        }
        _outputBusses = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: outputBuses)

        // Logic connects the plug-in header's Side Chain to input element 1. Music Effect
        // bus 0 is the channel strip's own audio.
        mainInputBus = try AUAudioUnitBus(format: format)
        mainInputBus.maximumChannelCount = 2
        mainInputBus.name = "Input"
        mainInputBus.isEnabled = true
        guitarInputBus = try AUAudioUnitBus(format: format)
        guitarInputBus.maximumChannelCount = 2
        guitarInputBus.name = "Side Chain"
        guitarInputBus.isEnabled = true
        _inputBusses = AUAudioUnitBusArray(audioUnit: self, busType: .input,
                                           busses: [mainInputBus, guitarInputBus])
        maximumFramesToRender = 4096
        _parameterTree = makeParameterTree()
        // Synthesized kits are off: start on a sampled drum kit.
        if let p = parameter(.kit), kits.playable(Int(p.value)) != Int(p.value) { p.value = Float(kits.playable(Int(p.value))) }
        // A new PedalBeat plays a sampled bass (Electric Bass) when the plug-in has one; a project brings its own.
        if let d = kits.defaultBassKitIndex { parameter(.bassKit)?.value = Float(d) }
        loadShakerLanes()
        if let first = library.songs.first { engine.setParameter(.tempo, Float(first.tempo)) }
        engine.setMIDIMappings(.load())
        NotificationCenter.default.addObserver(self, selector: #selector(midiMappingsChanged),
                                               name: MIDIMappings.didChange, object: nil)
        if setlists.setlist(id: activeSetlistID) == nil { activeSetlistID = nil }
        applySetlist()
        // Setlists from another device: the shown ones and the one playing follow; changes here go to iCloud.
        setlists.onChange = { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                if self.setlists.setlist(id: self.activeSetlistID) == nil { self.activeSetlistID = nil }
                self.applySetlist()
                self.onViewStateChange?()
            }
        }
        setlists.onLocalChange = { [weak self] in self?.setlistCloud.localChange() }
        setlistCloud.start()
        startSongWatch()
    }

    // MARK: Song settings ("Remember for this song", Sounds)

    deinit { songWatch?.cancel() }

    private func startSongWatch() {
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + 0.3, repeating: 0.1)
        t.setEventHandler { [weak self] in self?.songMaybeChanged() }
        t.resume()
        songWatch = t
    }

    /// A new song (picked, by the pedal, a Program Change, a setlist step or a restored project): a pinned one
    /// brings back its settings; an unpinned one after a pinned one the general settings; every song its Sounds.
    /// Main thread.
    public func songMaybeChanged() {
        let idx = Int(engine.parameter(.song))
        let restored = restoredSong.value
        if restored == -2 { return }   // a project is being restored: its song and values come in a moment
        if restored >= 0 {
            restoredSong.value = -1
            if restored == idx { takeRestoredSong(idx); return }
        }
        guard idx != settingsSong else { return }
        let oldKey = settingsSongKey
        let key = library.song(at: idx)?.key
        settingsSong = idx
        settingsSongKey = key
        if let key, let s = songSettings.pinned(key) {
            applySettings(s)
        } else if let oldKey, songSettings.isPinned(oldKey), let g = songSettings.general {
            applySettings(g)
        } else if songSettings.general == nil {
            songSettings.setGeneral(captureSettings())
        }
        generalAtArrival = key.map(songSettings.isPinned) == true ? nil : (songSettings.general ?? captureSettings())
        applySounds(key)
        onSongSettingsApplied?()
    }

    /// A project's song with the project's values: they stay (a pinned song's pin is not applied; an unpinned song's
    /// values become the general settings).
    private func takeRestoredSong(_ idx: Int) {
        settingsSong = idx
        settingsSongKey = library.song(at: idx)?.key
        if let key = settingsSongKey, songSettings.isPinned(key) {
            generalAtArrival = nil
        } else {
            let now = captureSettings()
            songSettings.setGeneral(now)
            generalAtArrival = now
        }
        applySounds(settingsSongKey)
        onSongSettingsApplied?()
    }

    /// The user changed a kit, a level or the feel (main thread): a pinned song keeps it, else the general settings.
    private func songSettingChanged() {
        songMaybeChanged()
        guard let key = settingsSongKey else { return }
        if songSettings.isPinned(key) { songSettings.setPinned(key, captureSettings()) }
        else { songSettings.setGeneral(captureSettings()) }
    }

    /// The song playing now has its pin (it keeps what is set now), or not (it takes the general settings).
    public var currentSongPinned: Bool { settingsSongKey.map(songSettings.isPinned) ?? false }

    /// Pins the current song with what is set now, or takes its pin off (back to the general settings). Main thread.
    public func pinCurrentSong(_ on: Bool) {
        songMaybeChanged()
        guard let key = settingsSongKey else { return }
        if on {
            guard !songSettings.isPinned(key) else { return }
            songSettings.setPinned(key, captureSettings())
            // What was changed on this song belongs to it now: the other songs keep what they had.
            if let g = generalAtArrival { songSettings.setGeneral(g) }
            generalAtArrival = nil
        } else {
            guard songSettings.isPinned(key) else { return }
            songSettings.setPinned(key, nil)
            if let g = songSettings.general { applySettings(g) }
            generalAtArrival = songSettings.general
        }
        onSongSettingsApplied?()
    }

    /// The kits, levels and feel as they are now.
    public func captureSettings() -> SongSettings {
        var s = SongSettings()
        let k = Int(engine.parameter(.kit))
        if let inst = kits.installed(at: k) { s.kitID = inst.id } else { s.kitIndex = k }
        let b = Int(engine.parameter(.bassKit))
        if kits.bassKits.indices.contains(b - BassKit.count) { s.bassKitID = kits.bassKits[b - BassKit.count].id }
        else { s.bassKitIndex = b }
        if let c = PercLayerKit(rawValue: Int(engine.parameter(.percKit))) { s.percKit = c.sampleKitID ?? "drum" }
        for (id, a) in SongSettings.valueParams { s.values[id] = engine.parameter(a) }
        return s
    }

    /// Sets the kits, levels and feel of `s` (through the parameters, so the host and the UI see them). A kit that
    /// is gone leaves the current one.
    private func applySettings(_ s: SongSettings) {
        settingsQuiet.value += 1
        defer { settingsQuiet.value -= 1 }
        func set(_ a: ParamAddress, _ v: Float) {
            guard let p = parameter(a) else { return }
            let c = min(max(v, p.minValue), p.maxValue)
            if p.value != c { p.value = c }
        }
        if let id = s.kitID { if let i = kits.index(forID: id) { set(.kit, Float(i)) } }
        else if let i = s.kitIndex { set(.kit, Float(kits.playable(i))) }
        if let id = s.bassKitID { if let i = kits.bassKitIndex(forID: id) { set(.bassKit, Float(i)) } }
        else if let i = s.bassKitIndex { set(.bassKit, Float(i)) }
        if let id = s.percKit {
            let choice: PercLayerKit = id == "drum" ? .drumKit : (PercLayerKit.allCases.first { $0.sampleKitID == id } ?? .drumKit)
            set(.percKit, Float(choice.rawValue))
        }
        for (id, a) in SongSettings.valueParams { if let v = s.values[id] { set(a, v) } }
    }

    /// The song's Sounds (each drum sound's level), or every sound as the song is.
    private func applySounds(_ key: String?) {
        let g = key.flatMap(songSettings.sounds)
        for d in Drum.allCases {
            let v = g.flatMap { $0.indices.contains(d.rawValue) ? $0[d.rawValue] : nil } ?? 1
            engine.setMixGain(drum: d, Float(v))
        }
    }

    // MARK: Setlist

    public var activeSetlist: Setlist? { setlists.setlist(id: activeSetlistID) }

    /// The library song a setlist entry plays (a Songs-tab song with a .BBS beat is built here, as
    /// the Songs tab does). Nil when it is no longer in the library.
    public func song(for entry: SetlistEntry) -> SongInfo? {
        guard let i = library.index(forKeyBuilding: entry.key), let base = library.song(at: i) else { return nil }
        guard let layerKey = entry.layerKey else { return base }
        guard let j = library.index(forKey: layerKey), let layer = library.song(at: j) else { return base }
        return library.beat(base, withBassAndPercussionOf: layer) ?? base
    }

    /// Hands the active setlist to the engine (after a change to it, to the library, or another one
    /// was chosen), so the pedal and MIDI follow it even with the plugin window closed.
    public func applySetlist() {
        let entries = activeSetlist?.entries ?? []
        engine.setSetlist(entries.map { (song(for: $0)?.id ?? -1, $0.tempo) })
    }

    /// MIDI Settings are shared by every project and host, so each instance follows a change.
    @objc private func midiMappingsChanged() { engine.setMIDIMappings(.load()) }

    // MARK: Parameters

    /// Loads the kits of the shaker lanes' sounds (at launch and after a state restore).
    private func loadShakerLanes() {
        for lane in 0..<ShakerStack.laneCount {
            let raw = Int(engine.parameter(ShakerStack.address(lane: lane, .source)))
            kits.selectShakerLane(lane, source: ShakerSource(rawValue: raw) ?? .off)
        }
    }

    /// The bass sounds by index: the synth characters, then the sampled bass kits.
    private var bassKitNames: [String] {
        let sampled = kits.bassKits.map(\.name)
        return BassKit.allCases.map(\.name) + (0..<DrumEngine.maxBassKits).map { i in
            i < sampled.count ? sampled[i] : "Bass Kit \(i + 1)"
        }
    }

    private func makeParameterTree() -> AUParameterTree {
        let rw: AudioUnitParameterOptions = [.flag_IsReadable, .flag_IsWritable]
        func p(_ id: String, _ name: String, _ a: ParamAddress, _ min: Float, _ max: Float,
               _ unit: AudioUnitParameterUnit, strings: [String]? = nil) -> AUParameter {
            AUParameterTree.createParameter(withIdentifier: id, name: name, address: a.rawValue,
                                            min: min, max: max, unit: unit, unitName: nil,
                                            flags: rw, valueStrings: strings, dependentParameters: nil)
        }
        let params: [AUParameter] = [
            p("volume", "Volume", .volume, 0, 1.5, .linearGain),
            p("tempo", "Tempo", .tempo, 30, 300, .BPM),
            p("hostSync", "Sync Tempo to Host", .hostSync, 0, 1, .boolean),
            p("kit", "Drum Kit", .kit, 0, Float(KitManager.maxKits - 1), .indexed),
            p("swing", "Swing", .swing, 0, 100, .percent),
            p("humanize", "Humanize", .humanize, 0, 100, .percent),
            p("song", "Song", .song, 0, 4095, .indexed),
            p("followTransport", "Start/Stop with Host", .followTransport, 0, 1, .boolean),
            p("fillOrder", "Fill Order", .fillOrder, 0, 1, .indexed, strings: ["In Order", "Random"]),
            p("midiClockOut", "MIDI Clock Out", .midiClockOut, 0, 1, .boolean),
            p("midiClockIdle", "MIDI Clock While Stopped", .midiClockIdle, 0, 1, .boolean),
            p("bassOn", "Bass", .bassOn, 0, 1, .boolean),
            p("bassVolume", "Bass Volume", .bassVolume, 0, 1.5, .linearGain),
            p("bassMute", "Mute Bass", .bassMute, 0, 1, .boolean),
            p("bassFollow", "Follow My Guitar (Beta)", .bassFollow, 0, 1, .boolean),
            p("bassKit", "Bass Kit", .bassKit, 0, Float(BassKit.count + DrumEngine.maxBassKits - 1), .indexed,
              strings: bassKitNames),
            // No "Bass Changes" (`chordCommitGrid`) since 14.12.2026: Bass Follow always changes at once (Instant);
            // projects saved with it keep nothing of it.
            p("followPredict", "Follow Predict", .followPredict, 0, 1, .boolean),
            p("followChordCheck", "Follow Chord Check", .followChordCheck, 0, 1, .boolean),
            p("drumsVolume", "Drums Level", .drumsVolume, 0, 1.5, .linearGain),
            p("bassLine", "Bass Line", .bassLine, 0, Float(BassLineChoice.allCases.count - 1), .indexed,
              strings: BassLineChoice.allCases.map(\.name)),
            p("followKey", "Follow Root", .followKey, 0, 12, .indexed,
              strings: ["Auto"] + (0..<12).map { LiveChord(root: $0).name }),
            p("percOn", "Percussion", .percOn, 0, 1, .boolean),
            p("percVolume", "Percussion Volume", .percVolume, 0, 1.5, .linearGain),
            p("percShaker", "Shaker", .percShaker, 0, 1, .boolean),
            p("percTambourine", "Tambourine", .percTambourine, 0, 1, .boolean),
            p("percClap", "Clap", .percClap, 0, 1, .boolean),
            p("percMaracas", "Maracas", .percMaracas, 0, 1, .boolean),
            p("percAuto", "Auto Percussion", .percAuto, 0, 1, .boolean),
            p("percKit", "Percussion Kit", .percKit, 0, Float(PercLayerKit.allCases.count - 1), .indexed,
              strings: PercLayerKit.allCases.map(\.name)),
            p("shakerPocket", "Shaker Pocket", .shakerPocket,
              ShakerStack.pocketRange.lowerBound, ShakerStack.pocketRange.upperBound, .milliseconds),
            p("shakerFeel", "Shaker Feel", .shakerFeel, 0, Float(ShakerFeel.allCases.count - 1), .indexed,
              strings: ShakerFeel.allCases.map(\.name)),
            p("shakerWidth", "Shaker Width", .shakerWidth,
              ShakerStack.widthRange.lowerBound, ShakerStack.widthRange.upperBound, .linearGain),
            p("ownOutputs", "Own Outputs", .ownOutputs, 0, Float(DrumEngine.ownOutputsMax), .generic),
            p("midiDrumChannel", "MIDI Drum Channel", .midiDrumChannel, 0, Float(DrumEngine.midiChannelMax), .indexed,
              strings: Self.midiChannelNames),
            p("midiBassChannel", "MIDI Bass Channel", .midiBassChannel, 0, Float(DrumEngine.midiChannelMax), .indexed,
              strings: Self.midiChannelNames),
            p("drumsMute", "Mute Drums", .drumsMute, 0, 1, .boolean),
            p("padOn", "Pads (Beta)", .padOn, 0, 1, .boolean),
            p("padVolume", "Pads Level", .padVolume, 0, 1.5, .linearGain),
            p("padSound", "Pads Sound", .padSound, 0, Float(PadSound.count - 1), .indexed,
              strings: PadSound.allCases.map(\.name)),
            p("padChange", "Pads Change", .padChange, 0, Float(PadChange.allCases.count - 1), .indexed,
              strings: PadChange.allCases.map(\.name)),
        ] + (0..<ShakerStack.laneCount).flatMap { lane -> [AUParameter] in
            let n = lane + 1
            return [
                p("shakerLane\(n)Source", "Shaker \(n) Sound", ShakerStack.address(lane: lane, .source),
                  0, Float(ShakerSource.allCases.count - 1), .indexed, strings: ShakerSource.allCases.map(\.name)),
                p("shakerLane\(n)Level", "Shaker \(n) Level", ShakerStack.address(lane: lane, .level), 0, 1.5, .linearGain),
                p("shakerLane\(n)Pan", "Shaker \(n) Pan", ShakerStack.address(lane: lane, .pan), -1, 1, .pan),
            ]
        }
        for prm in params {
            if let a = ParamAddress(rawValue: prm.address) { prm.value = engine.parameter(a) }
        }
        let tree = AUParameterTree.createTree(withChildren: params)
        let engine = self.engine
        let library = self.library
        let kits = self.kits
        tree.implementorValueObserver = { [weak self] param, value in
            guard let a = ParamAddress(rawValue: param.address) else { return }
            engine.setParameter(a, value)
            if a == .kit {
                // A synthesized kit (off for now) asked for, e.g. by an old project: the sampled drum kit instead.
                let i = Int(engine.parameter(.kit)), use = kits.playable(i)
                if use != i { engine.setParameter(.kit, Float(use)) }
                kits.select(index: use)
            }
            if a == .bassKit { kits.selectBass(index: Int(engine.parameter(.bassKit))) }
            if a == .padOn || a == .padSound { Self.selectPadKit(engine: engine, kits: kits) }
            if a == .midiClockOut, value >= 0.5 {
                DispatchQueue.main.async { self?.makeClockPort() }
            }
            if a == .percKit {
                let choice = PercLayerKit(rawValue: Int(engine.parameter(.percKit))) ?? .drumKit
                kits.selectPercLayer(choice)
            }
            if a == .followKey {
                // The root holds for every version of the song (its MIDI and bb versions).
                for id in library.versions(ofSong: Int(engine.parameter(.song))) {
                    engine.setFollowRoot(Int(engine.parameter(.followKey)), forSong: id)
                }
            }
            if let (lane, kind) = ShakerStack.lane(of: a), kind == .source {
                kits.selectShakerLane(lane, source: ShakerSource(rawValue: Int(engine.parameter(a))) ?? .off)
            }
            // A new song: its settings at once (the watch would see it within 0.1 s). A kit, level or feel changed
            // by the user (not by applying a song's settings): kept for the song if pinned.
            if a == .song { DispatchQueue.main.async { self?.songMaybeChanged() } }
            if SongSettings.addresses.contains(a), let self, self.settingsQuiet.value == 0 {
                DispatchQueue.main.async { self.songSettingChanged() }
            }
        }
        tree.implementorValueProvider = { param in
            ParamAddress(rawValue: param.address).map { engine.parameter($0) } ?? 0
        }
        tree.implementorStringFromValueCallback = { param, valuePtr in
            let v = valuePtr?.pointee ?? param.value
            switch ParamAddress(rawValue: param.address) {
            case .song: return library.song(at: Int(v.rounded()))?.name ?? "\(Int(v))"
            case .kit: return kits.name(at: Int(v.rounded()))
            case .tempo: return String(format: "%.1f", v)
            case .volume, .bassVolume, .percVolume: return String(format: "%.2f", v)
            case .fillOrder: return v >= 0.5 ? "Random" : "In Order"
            case .bassOn, .percOn, .percShaker, .percTambourine, .percClap, .percMaracas, .percAuto: return v >= 0.5 ? "On" : "Off"
            case .bassKit:
                let i = Int(v.rounded())
                return BassKit(rawValue: i)?.name ?? kits.bassKits.dropFirst(max(i - BassKit.count, 0)).first?.name ?? "Bass"
            case .percKit: return PercLayerKit(rawValue: Int(v.rounded()))?.name ?? "Drum Kit"
            case .shakerFeel: return ShakerFeel(rawValue: Int(v.rounded()))?.name ?? "Grid"
            case .shakerPocket: return String(format: "%+.0f ms", v)
            case .shakerWidth: return "\(Int((v * 100).rounded()))%"
            default: return String(format: "%.0f", v)
            }
        }
        return tree
    }

    public override var parameterTree: AUParameterTree? {
        get { _parameterTree }
        set { /* fixed tree */ }
    }

    public func parameter(_ a: ParamAddress) -> AUParameter? { _parameterTree.parameter(withAddress: a.rawValue) }

    // MARK: View configurations

    /// The smallest plugin window that still works: the Mini view (display, pedal, previous / next song).
    static let minViewSize = CGSize(width: 400, height: 180)

    /// Window sizes a host offers (GarageBand's compact and expanded view, …): any size from
    /// `minViewSize` up, and "any size" (0 × 0). The UI adapts to the size (Mini, Live, Setup; see MainView).
    public override func supportedViewConfigurations(_ available: [AUAudioUnitViewConfiguration]) -> IndexSet {
        var supported = IndexSet()
        for (i, c) in available.enumerated()
        where (c.width == 0 && c.height == 0)
            || (c.width >= Self.minViewSize.width && c.height >= Self.minViewSize.height) {
            supported.insert(i)
        }
        return supported
    }

    // MARK: Busses / capabilities

    /// MIDI out channel choices: Off, then 1…16.
    static let midiChannelNames = ["Off"] + (1...DrumEngine.midiChannelMax).map(String.init)

    /// Stereo outputs of the instrument (see init). Logic for Mac offers AUv3 instruments only
    /// "Multi-Output (25xStereo)" and fails to load one with fewer stereo outputs (tested with three),
    /// so macOS pads up to 25. iOS keeps PedalBeat's own three, so AUM and Loopy Pro list no unused ones.
    #if os(macOS)
    static let hostOutputCount = 25
    #else
    static let hostOutputCount = MixBus.count
    #endif

    public override var outputBusses: AUAudioUnitBusArray { _outputBusses }
    public override var inputBusses: AUAudioUnitBusArray { _inputBusses }
    /// Main in/out only; the Side Chain is the separate input bus 1.
    /// Music Effect (`aumf`): mono or stereo in → stereo out. Instrument (`aumu`): no main in
    /// (or the default stereo input bus) → stereo out.
    public override var channelCapabilities: [NSNumber]? {
        guitarOnMainInput ? [1, 2, 2, 2] : [0, 2, 2, 2]
    }
    /// One MIDI out: the drums (channel 10 by default), the bass (channel 2) and MIDI Clock.
    public override var midiOutputNames: [String] { ["PedalBeat"] }

    public override func allocateRenderResources() throws {
        try super.allocateRenderResources()
        if guitarOnMainInput { engine.resetHostTransportEdge() }
        renderFrames = Int(maximumFramesToRender)
        let rate = outputBuses.first?.format.sampleRate ?? mainInputBus.format.sampleRate
        engine.prepare(sampleRate: rate, maxFrames: renderFrames)
        renderSampleRate = rate
        freeGuitarBuffers()
        guitarL = .allocate(capacity: renderFrames)
        guitarR = .allocate(capacity: renderFrames)
        trackL = .allocate(capacity: renderFrames)
        trackR = .allocate(capacity: renderFrames)
        guitarL.initialize(repeating: 0, count: renderFrames)
        guitarR.initialize(repeating: 0, count: renderFrames)
        trackL.initialize(repeating: 0, count: renderFrames)
        trackR.initialize(repeating: 0, count: renderFrames)
        // Bus formats can't change while render resources are allocated.
        mainInput = InputBusBuffer(bus: mainInputBus, maxFrames: maximumFramesToRender)
        sideChainInput = InputBusBuffer(bus: guitarInputBus, maxFrames: maximumFramesToRender)
        sideChainHoldFrames = Int(rate * 2)
        sideChainHold = 0
        sideChainPeak = 0
        trackPeak = 0
        inHostBuffers.value = 0
        Self.log.notice("""
            \(self.guitarOnMainInput ? "Drums FX" : "Drums", privacy: .public) render resources: \
            \(Int(rate)) Hz, \(self.renderFrames) frames; input bus 0 \
            \(self.mainInput?.summary ?? "unusable format", privacy: .public); Side Chain bus 1 \
            \(self.sideChainInput?.summary ?? "unusable format", privacy: .public)
            """)
        startInputLog()
    }

    public override func deallocateRenderResources() {
        inputLogTimer?.cancel()
        inputLogTimer = nil
        freeGuitarBuffers()
        super.deallocateRenderResources()
    }

    private func freeGuitarBuffers() {
        mainInput = nil
        sideChainInput = nil
        if guitarL != nil { guitarL.deallocate(); guitarL = nil }
        if guitarR != nil { guitarR.deallocate(); guitarR = nil }
        if trackL != nil { trackL.deallocate(); trackL = nil }
        if trackR != nil { trackR.deallocate(); trackR = nil }
    }

    /// Pulls the Side Chain (bus 1) and the track / main input (bus 0) and feeds Bass Follow.
    /// The Side Chain wins whenever it carries audio. Pull errors only mean "no input":
    /// the drums always render.
    private func captureInputs(frames: Int, timestamp: UnsafePointer<AudioTimeStamp>,
                               pullInput: AURenderPullInputBlock?) {
        trackPulledThisCycle = false
        lastRenderTicks.value = Int(truncatingIfNeeded: mach_absolute_time())
        guard let gL = guitarL, let gR = guitarR, let tL = trackL, let tR = trackR else { return }
        guard let pull = pullInput else {
            inSideChainResult.value = Self.noPullBlock
            inSource.value = InputStatus.Source.none.rawValue
            return
        }
        var hostBuffers = false
        var sideStatus = kAudioUnitErr_NoConnection
        if let side = sideChainInput {
            sideStatus = side.pull(bus: 1, frames: frames, timestamp: timestamp, block: pull,
                                   left: gL, right: gR, hostBuffers: &hostBuffers)
        } else {
            gL.update(repeating: 0, count: frames)
            gR.update(repeating: 0, count: frames)
        }
        var mainStatus = kAudioUnitErr_NoConnection
        if let main = mainInput {
            mainStatus = main.pull(bus: 0, frames: frames, timestamp: timestamp, block: pull,
                                   left: tL, right: tR, hostBuffers: &hostBuffers)
        }
        trackPulledThisCycle = guitarOnMainInput && mainStatus == noErr

        let silence: Float = 0.0001
        let sidePeakNow = sideStatus == noErr ? Self.bufferPeak(gL, gR, frames) : 0
        let trackPeakNow = mainStatus == noErr ? Self.bufferPeak(tL, tR, frames) : 0
        sideChainHold = sidePeakNow > silence ? sideChainHoldFrames : max(0, sideChainHold - frames)
        let source: InputStatus.Source
        if sideStatus == noErr && (sidePeakNow > silence || sideChainHold > 0) {
            source = .sideChain
        } else if mainStatus == noErr && trackPeakNow > silence {
            source = .trackInput
        } else {
            source = .none
        }
        if source == .trackInput {
            engine.feedGuitarInput(left: UnsafePointer(tL), right: UnsafePointer(tR), frames: frames)
        } else {
            // Side Chain, or silence so the GTR meter falls back to zero.
            engine.feedGuitarInput(left: UnsafePointer(gL), right: UnsafePointer(gR), frames: frames)
        }

        sideChainPeak = max(sidePeakNow, sideChainPeak * 0.8)
        trackPeak = max(trackPeakNow, trackPeak * 0.8)
        inSource.value = source.rawValue
        inSideChainResult.value = Int(sideStatus)
        inSideChainLevel.value = sideChainPeak
        inTrackLevel.value = trackPeak
        if hostBuffers { inHostBuffers.value = 1 }
    }

    private static func bufferPeak(_ left: UnsafePointer<Float>, _ right: UnsafePointer<Float>, _ frames: Int) -> Float {
        var peak: Float = 0
        for i in 0..<frames {
            peak = max(peak, abs(left[i]), abs(right[i]))
        }
        return peak
    }

    // MARK: Input diagnostics

    public var inputStatus: InputStatus {
        let result = inSideChainResult.value
        return InputStatus(source: InputStatus.Source(rawValue: inSource.value) ?? .none,
                           sideChainResult: result == Self.noPullBlock ? nil : OSStatus(truncatingIfNeeded: result),
                           sideChainLevel: inSideChainLevel.value, trackLevel: inTrackLevel.value,
                           hostBuffers: inHostBuffers.value != 0)
    }

    /// Logs Side Chain / input changes once a second (Console, subsystem com.pedalbeat.au).
    private func startInputLog() {
        inputLogTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        var lastKey = ""
        timer.setEventHandler { [weak self] in
            guard let line = self?.inputLogLine(), line.key != lastKey else { return }
            lastKey = line.key
            PedalBeatAudioUnit.log.notice("\(line.message, privacy: .public)")
        }
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.resume()
        inputLogTimer = timer
    }

    /// `key` changes only on meaningful state changes, not on every level wiggle.
    private func inputLogLine() -> (key: String, message: String) {
        let s = inputStatus
        func db(_ level: Float) -> String { level > 0.0001 ? String(format: "%.0f dBFS", 20 * log10f(level)) : "silent" }
        let side: String
        switch s.sideChainResult {
        case nil: side = "no pull block from host"
        case noErr?: side = "connected, \(db(s.sideChainLevel))"
        case let err?: side = "not connected (\(err))"
        }
        let message = "Side Chain bus 1: \(side); input bus 0: \(db(s.trackLevel)); Bass Follow hears: "
            + ["nothing", "Side Chain", "input bus 0"][s.source.rawValue]
            + (s.hostBuffers ? "; host supplies input buffers" : "")
        let key = "\(s.sideChainResult.map { Int($0) } ?? Self.noPullBlock) \(s.sideChainLevel > 0.0001) "
            + "\(s.trackLevel > 0.0001) \(s.source.rawValue) \(s.hostBuffers)"
        return (key, message)
    }

    // MARK: State

    private let songKey = "pedalbeat.songKey"
    private let importsKey = "pedalbeat.imports"
    private let kitKey = "pedalbeat.kitID"
    private let percKitKey = "pedalbeat.percKitID"
    /// The sampled bass kit by id (its index changes as kits come and go).
    private let bassKitKey = "pedalbeat.bassKitID"
    private let followKeyKey = "pedalbeat.followKey"
    private let bassLineKey = "pedalbeat.bassLine"
    private let liveViewKey = "pedalbeat.liveView"
    /// The active setlist's id ("" = none).
    private let setlistKey = "pedalbeat.setlistID"
    /// Parameter values by identifier. AUAudioUnit's own copy ("data") is a blob tied to the exact
    /// parameter tree: restoring it after a parameter was added or removed throws an Objective-C
    /// exception in `setFullState` and the plugin crashes. So the project keeps them by name instead.
    private let paramsKey = "pedalbeat.params"
    private let auParamsBlobKey = "data"
    private let setupTabKey = "pedalbeat.setupTab"

    /// The plugin window shows the Live view (stage) instead of Setup. Kept with the project.
    public var liveView = false {
        didSet { if liveView != oldValue { onViewStateChange?() } }
    }
    /// The standalone PedalBeat app hosts this instance: it has an audio mixer of its own, which the UI's Audio
    /// Mixer button opens (`openHostMixer`). Set by the app over `PedalBeatHostChannel`.
    public var hostHasMixer = false {
        didSet { if hostHasMixer != oldValue { onViewStateChange?() } }
    }

    /// The channel the standalone app talks over (`AUMessageChannel`, also out of process).
    public static let hostChannelName = "com.pedalbeat.host"
    private lazy var hostChannel = PedalBeatHostChannel(au: self)

    public override func messageChannel(for channelName: String) -> AUMessageChannel {
        channelName == Self.hostChannelName ? hostChannel : super.messageChannel(for: channelName)
    }

    /// Asks the standalone app to show its audio mixer.
    public func openHostMixer() {
        _ = hostChannel.callHostBlock?(["openAudioMixer": true])
    }

    /// Setup's open tab (the UI's `SetupTab` raw value). Kept with the project.
    public var setupTab = 0 {
        didSet { if setupTab != oldValue { onViewStateChange?() } }
    }
    /// Called (on any thread) when `liveView` or `setupTab` changes, e.g. from a restored project.
    public var onViewStateChange: (() -> Void)?

    public override var fullState: [String: Any]? {
        get {
            var state = super.fullState ?? [:]
            state.removeValue(forKey: auParamsBlobKey)
            state[paramsKey] = Dictionary(_parameterTree.allParameters.map { ($0.identifier, $0.value) },
                                          uniquingKeysWith: { a, _ in a })
            if let s = library.song(at: engine.songParam.value) {
                state[songKey] = s.key
                // The user library lives on disk; the project only carries the song it uses
                // (and the percussion layers that play with it).
                if s.isUser {
                    state[importsKey] = library.importsPropertyList(forKey: s.key) + library.percussionPropertyList(for: s)
                }
            }
            if let k = kits.installed(at: Int(engine.parameter(.kit))) { state[kitKey] = k.id }
            let bassIndex = Int(engine.parameter(.bassKit)) - BassKit.count
            if kits.bassKits.indices.contains(bassIndex) { state[bassKitKey] = kits.bassKits[bassIndex].id }
            if let choice = PercLayerKit(rawValue: Int(engine.parameter(.percKit))) {
                state[percKitKey] = choice.sampleKitID ?? "drum"
            }
            state[followKeyKey] = Int(engine.parameter(.followKey))
            state[bassLineKey] = Int(engine.parameter(.bassLine))
            state[liveViewKey] = liveView
            state[setlistKey] = activeSetlistID?.uuidString ?? ""
            state[setupTabKey] = setupTab
            return state
        }
        set {
            // Never hand AUAudioUnit the blob (see `paramsKey`); a project without our values (an early
            // test build) opens with the default parameters rather than crashing.
            // A project's values aren't changes to the song's settings, and they win over its song's pin.
            settingsQuiet.value += 1
            restoredSong.value = -2
            defer {
                restoredSong.value = Int(engine.parameter(.song))
                settingsQuiet.value -= 1
            }
            var base = newValue
            base?.removeValue(forKey: auParamsBlobKey)
            super.fullState = base
            guard let s = newValue else { return }
            if let values = s[paramsKey] as? [String: Any] {
                for p in _parameterTree.allParameters {
                    if let v = (values[p.identifier] as? NSNumber)?.floatValue {
                        p.value = min(max(v, p.minValue), p.maxValue)
                    }
                }
            }
            if let imports = s[importsKey] as? [[String: Any]] { library.restoreImports(imports) }
            if let key = s[songKey] as? String, let idx = library.index(forKeyBuilding: key) {
                parameter(.song)?.value = Float(idx)
            }
            // Sample kits are referenced by id: indices change as kits are added or removed.
            if let id = s[kitKey] as? String {
                parameter(.kit)?.value = Float(kits.index(forID: id) ?? kits.playable(0))
            } else if Int(engine.parameter(.kit)) >= Kits.all.count {
                parameter(.kit)?.value = Float(kits.playable(0))
            } else if kits.playable(Int(engine.parameter(.kit))) != Int(engine.parameter(.kit)) {
                parameter(.kit)?.value = Float(kits.playable(Int(engine.parameter(.kit))))
            }
            if let id = s[bassKitKey] as? String {
                parameter(.bassKit)?.value = Float(kits.bassKitIndex(forID: id) ?? kits.defaultBassKitIndex ?? BassKit.electricJazz.rawValue)
            } else if Int(engine.parameter(.bassKit)) >= BassKit.count {
                parameter(.bassKit)?.value = Float(kits.defaultBassKitIndex ?? BassKit.electricJazz.rawValue)
            }
            if let id = s[percKitKey] as? String {
                let choice: PercLayerKit = id == "drum"
                    ? .drumKit
                    : (PercLayerKit.allCases.first { $0.sampleKitID == id } ?? .drumKit)
                parameter(.percKit)?.value = Float(choice.rawValue)
            }
            loadShakerLanes()
            liveView = s[liveViewKey] as? Bool ?? false
            setupTab = s[setupTabKey] as? Int ?? 0
            // After the song: selecting it set the root back to Auto.
            if let k = s[followKeyKey] as? Int { parameter(.followKey)?.value = Float(k) }
            if let b = s[bassLineKey] as? Int { parameter(.bassLine)?.value = Float(b) }
            if let id = s[setlistKey] as? String {
                let uuid = UUID(uuidString: id)
                activeSetlistID = setlists.setlist(id: uuid) == nil ? nil : uuid
            }
            applySetlist()   // the restored imports may hold setlist songs
        }
    }

    // MARK: Render

    public override var internalRenderBlock: AUInternalRenderBlock {
        let engine = self.engine
        unowned(unsafe) let au = self
        return { _, timestamp, frameCount, busNumber, outputData, eventList, pullInput in
            let frames = Int(frameCount)
            let abl = UnsafeMutableAudioBufferListPointer(outputData)
            guard abl.count >= 1, frames <= engine.maxFrames else { return kAudioUnitErr_TooManyFramesToProcess }

            let start = timestamp.pointee.mSampleTime
            let fresh = engine.isNewRenderCycle(sampleTime: start, frames: frames)
            // Logic Music Effect often uses one interleaved stereo buffer (abl.count == 1).
            let interleaved = abl.count == 1 && abl[0].mNumberChannels >= 2
            if !interleaved {
                if abl[0].mData == nil { abl[0].mData = UnsafeMutableRawPointer(engine.scratchL) }
                if abl.count > 1 && abl[1].mData == nil { abl[1].mData = UnsafeMutableRawPointer(engine.scratchR) }
            }
            guard let hostRaw = abl[0].mData else { return noErr }
            let hostL = hostRaw.assumingMemoryBound(to: Float.self)
            let hostR: UnsafeMutablePointer<Float>? = abl.count > 1
                ? abl[1].mData.map { $0.assumingMemoryBound(to: Float.self) } : nil

            if busNumber == 0 {
                au.captureInputs(frames: frames, timestamp: timestamp, pullInput: pullInput)
            }

            if fresh {
                engine.beginRender()
                var ev = eventList
                while let e = ev {
                    switch e.pointee.head.eventType {
                    case .MIDI, .midiSysEx:
                        let m = e.pointee.MIDI
                        if m.length >= 1 {
                            let off = max(0, min(frames - 1, Int(Double(m.eventSampleTime) - start)))
                            engine.handleMIDI(m.data.0, m.length > 1 ? m.data.1 : 0, m.length > 2 ? m.data.2 : 0, offset: off)
                        }
                    case .parameter, .parameterRamp:
                        let p = e.pointee.parameter
                        if let a = ParamAddress(rawValue: p.parameterAddress) { engine.setParameter(a, p.value) }
                    default: break
                    }
                    ev = UnsafePointer(e.pointee.head.next)
                }
            }

            var hostTempo: Double?
            if let ctx = au.musicalContextBlock {
                var bpm = 0.0
                if ctx(&bpm, nil, nil, nil, nil, nil), bpm > 0 { hostTempo = bpm }
            }
            var hostPlaying: Bool?
            if let tb = au.transportStateBlock {
                var flags = AUHostTransportStateFlags()
                if tb(&flags, nil, nil, nil) { hostPlaying = flags.contains(.moving) }
            }

            let mixTrack = busNumber == 0 && au.guitarOnMainInput && au.trackPulledThisCycle
            if interleaved {
                // Render planar into scratch, mix track audio, then pack LRLR into the host buffer.
                engine.renderBus(Int(busNumber), frames: frames, left: engine.scratchL, right: engine.scratchR,
                                 sampleTime: start, hostTempo: hostTempo, hostPlaying: hostPlaying)
                if mixTrack, let tL = au.trackL, let tR = au.trackR {
                    for i in 0..<frames {
                        engine.scratchL[i] += tL[i]
                        engine.scratchR[i] += tR[i]
                    }
                }
                for i in 0..<frames {
                    hostL[i * 2] = engine.scratchL[i]
                    hostL[i * 2 + 1] = engine.scratchR[i]
                }
            } else if let hr = hostR {
                engine.renderBus(Int(busNumber), frames: frames, left: hostL, right: hr,
                                 sampleTime: start, hostTempo: hostTempo, hostPlaying: hostPlaying)
                if mixTrack, let tL = au.trackL, let tR = au.trackR {
                    for i in 0..<frames {
                        hostL[i] += tL[i]
                        hr[i] += tR[i]
                    }
                }
            } else {
                engine.renderBus(Int(busNumber), frames: frames, left: engine.scratchL, right: engine.scratchR,
                                 sampleTime: start, hostTempo: hostTempo, hostPlaying: hostPlaying)
                if mixTrack, let tL = au.trackL, let tR = au.trackR {
                    for i in 0..<frames {
                        engine.scratchL[i] += tL[i]
                        engine.scratchR[i] += tR[i]
                    }
                }
                for i in 0..<frames { hostL[i] = 0.5 * (engine.scratchL[i] + engine.scratchR[i]) }
            }

            // The clock to every app too (virtual source "PedalBeat Clock"), with the buffer's host time.
            if fresh, let port = au.clockPort {
                let ts = timestamp.pointee
                let hostTime = ts.mFlags.contains(.hostTimeValid) ? ts.mHostTime : mach_absolute_time()
                port.send(hostTime: hostTime, sampleRate: au.renderSampleRate) { emit in engine.forEachClockEvent(emit) }
            }
            if fresh, let out = au.midiOutputEventBlock {
                let lastFrame = frames - 1
                func send(_ offset: Int, _ b0: UInt8, _ b1: UInt8, _ b2: UInt8, length: Int = 3) {
                    var bytes: (UInt8, UInt8, UInt8) = (b0, b1, b2)
                    withUnsafeBytes(of: &bytes) { raw in
                        _ = out(AUEventSampleTime(start) + AUEventSampleTime(min(max(offset, 0), lastFrame)), 0, length,
                                raw.bindMemory(to: UInt8.self).baseAddress!)
                    }
                }
                engine.forEachClockEvent { offset, b0, b1, b2, length in send(offset, b0, b1, b2, length: length) }
                // A channel changed or switched off: All Notes Off on the old one, so nothing hangs there.
                let drumChannel = engine.midiDrumChannel.value, bassChannel = engine.midiBassChannel.value
                if au.midiDrumChannelSent != drumChannel {
                    if au.midiDrumChannelSent > 0 { send(0, 0xB0 | UInt8(au.midiDrumChannelSent - 1), 123, 0) }
                    au.midiDrumChannelSent = drumChannel
                }
                if au.midiBassChannelSent != bassChannel {
                    if au.midiBassChannelSent > 0 { send(0, 0xB0 | UInt8(au.midiBassChannelSent - 1), 123, 0) }
                    au.midiBassChannelSent = bassChannel
                }
                if drumChannel > 0 {
                    let ch = UInt8(drumChannel - 1)
                    engine.forEachOutputEvent { offset, note, vel in
                        send(offset, 0x90 | ch, note, vel)
                        send(lastFrame, 0x80 | ch, note, 0)
                    }
                }
                if bassChannel > 0 {
                    let ch = UInt8(bassChannel - 1)
                    engine.forEachBassOutputEvent { offset, note, vel in
                        send(offset, vel > 0 ? 0x90 | ch : 0x80 | ch, note, vel > 0 ? vel : 0)
                    }
                }
            }
            return noErr
        }
    }
}

/// The standalone app's line to PedalBeat: the app says it has a mixer ("standaloneMixer"), PedalBeat asks it to open
/// it ("openAudioMixer", through `callHostBlock`).
final class PedalBeatHostChannel: NSObject, AUMessageChannel {
    weak var au: PedalBeatAudioUnit?
    var callHostBlock: CallHostBlock?

    init(au: PedalBeatAudioUnit) { self.au = au }

    func callAudioUnit(_ message: [AnyHashable: Any]) -> [AnyHashable: Any] {
        if message["standaloneMixer"] as? Bool == true {
            DispatchQueue.main.async { [weak au] in au?.hostHasMixer = true }
        }
        return ["ok": true]
    }
}
