// AVFoundation / AudioToolbox types (AVAudioUnitComponent, AUAudioUnit) aren't marked Sendable yet; they are only
// handed from their completion callbacks to the main actor here.
@preconcurrency import AVFoundation
@preconcurrency import AudioToolbox
import CoreAudioKit
import CoreMIDI
import os
import SwiftUI

/// The audio unit's UI as delivered by `requestViewController`. When the extension runs out of
/// process this is a remote view controller, not an `AUViewController`, so keep the base type.
#if os(macOS)
typealias HostViewController = NSViewController
#else
typealias HostViewController = UIViewController
#endif

/// A channel of the standalone host with its own plugin chain: PedalBeat's outputs Main (the drums),
/// Percussion and Bass, then Master, the sum of all of them.
enum HostChannel: Int, CaseIterable, Identifiable {
    case drums, percussion, bass, master
    var id: Int { rawValue }
    var name: String {
        switch self {
        case .drums: "Drums"
        case .percussion: "Percussion"
        case .bass: "Bass"
        case .master: "Master"
        }
    }
    var detail: String {
        switch self {
        case .drums: "The drum kit"
        case .percussion: "Shaker, tambourine, maracas, cowbell"
        case .bass: "The bass"
        case .master: "Everything, after the channels"
        }
    }
    /// PedalBeat's output bus (by name) that feeds this channel (nil: Master, the sum).
    var busName: String? {
        switch self {
        case .drums: "Main"
        case .percussion: "Percussion"
        case .bass: "Bass"
        case .master: nil
        }
    }
    static let slotsPerChannel = 2
}

/// One insert slot in the standalone host. Plugins are real AU / AUv3 effects on a channel
/// (`HostChannel`).
struct InsertSlot: Identifiable {
    let id: Int
    var channel: HostChannel { HostChannel(rawValue: id / HostChannel.slotsPerChannel) ?? .master }
    var position: Int { id % HostChannel.slotsPerChannel }
    var name: String = "Empty"
    var manufacturer: String = ""
    var component: AVAudioUnitComponent?
    var bypassed = false
    /// The plugin is loaded (it can be edited).
    var loaded = false
}

/// A plugin's own editor, open in the app.
struct PluginEditor: Identifiable {
    let id: Int
    let title: String
    let viewController: HostViewController
}

/// Standalone host: loads the PedalBeat AUv3 into an AVAudioEngine, shows its UI
/// and forwards hardware MIDI (e.g. footswitch controllers) to it.
@MainActor
final class HostModel: ObservableObject {
    @Published var viewController: HostViewController?
    @Published var message = "Loading PedalBeat…"
    @Published var midiSources: [String] = []
    @Published var inserts: [InsertSlot] =
        (0..<HostChannel.allCases.count * HostChannel.slotsPerChannel).map { InsertSlot(id: $0) }
    @Published var availableEffects: [AVAudioUnitComponent] = []
    @Published var pluginError: String?
    @Published var editor: PluginEditor?
    /// Audio interfaces, Side Chain channels and monitoring (`AudioSettings`).
    @Published private(set) var audio = AudioSettings.load()
    @Published private(set) var audioDevices: [AudioDevice] = []
    /// Input channels of the Side Chain's interface.
    @Published private(set) var inputChannelCount = 2
    /// The Side Chain's peak level while the Audio settings are open.
    @Published private(set) var inputLevel: Float = 0
    @Published var audioError: String?

    private let engine = AVAudioEngine()
    /// The engine's node: PedalBeat wrapped as an effect (`PedalBeatHostUnit`), or PedalBeat itself.
    private var unit: AVAudioUnit?
    /// PedalBeat Drums: MIDI, parameters and the editor.
    private var pedalBeat: AUAudioUnit?
    /// The wrapper is in place, so the Side Chain can be fed.
    @Published private(set) var sideChainAvailable = false
    /// Silence into the wrapper's Input: the engine renders an effect only when a source feeds it.
    private let silence = AVAudioSourceNode { isSilence, _, _, buffers in
        for b in UnsafeMutableAudioBufferListPointer(buffers) { memset(b.mData, 0, Int(b.mDataByteSize)) }
        isSilence.pointee = true
        return noErr
    }
    private var insertUnits: [Int: AVAudioUnit] = [:]
    /// Sums the channels before the master inserts.
    private let channelSum = AVAudioMixerNode()
    /// Interface input → PedalBeat's Side Chain (input bus 1), converted to the engine's rate.
    private let inputMixer = AVAudioMixerNode()
    /// The input to the speakers when Monitor is on.
    private let monitorMixer = AVAudioMixerNode()
    private var inputConnected = false
    private var metering = false
    private var outputDeviceSet = false
    private var inputDeviceSet = false
    /// Device changes post engine configuration changes; ours are already handled.
    private var ignoreConfigChangesUntil = Date.distantPast
    private var midiClient = MIDIClientRef()
    private var midiPort = MIDIPortRef()
    private var attempts = 0
    private var invalidationObserver: NSObjectProtocol?
    /// The plugins and their settings, kept across launches.
    private static let insertsKey = "host.inserts.v2"
    private static let log = Logger(subsystem: "com.pedalbeat.app", category: "host")

    static let description = AudioComponentDescription(
        componentType: kAudioUnitType_MusicDevice,
        componentSubType: fourCC("pdbt"),
        componentManufacturer: fourCC("PdBt"),
        componentFlags: 0, componentFlagsMask: 0)

    func load() {
        guard unit == nil else { return }
        configureSession()
        refreshEffectList()
        refreshDevices()
        #if os(iOS)
        // iPadOS may not list the app's own plug-in to the app (seen on iPadOS 27: "not registered" while AUM finds
        // it): then PedalBeat runs in the app's process.
        // PEDALBEAT_IN_APP=1 (environment) forces it, to test this way where the plug-in is listed.
        if inApp || ProcessInfo.processInfo.environment["PEDALBEAT_IN_APP"] != nil
            || AVAudioUnitComponentManager.shared().components(matching: Self.description).isEmpty {
            return loadInApp()
        }
        #endif
        AUAudioUnit.instantiate(with: Self.description, options: []) { [weak self] au, error in
            Task { @MainActor in self?.didInstantiatePedalBeat(au, error) }
        }
    }

    #if os(iOS)
    /// PedalBeat in the app's own process (Apple's AUv3 samples host their audio unit this way): the class is
    /// registered for this process only, under a subtype of its own; its resources come from the embedded plug-in
    /// (`ResourceBundles`), its UI from `AudioUnitViewController` directly.
    private static let inAppDescription = AudioComponentDescription(
        componentType: kAudioUnitType_MusicDevice,
        componentSubType: fourCC("pdbi"),
        componentManufacturer: fourCC("PdBt"),
        componentFlags: 0, componentFlagsMask: 0)
    private static var inAppRegistered = false
    /// PedalBeat runs in the app's process.
    private(set) var inApp = false

    private func loadInApp() {
        if !Self.inAppRegistered {
            AUAudioUnit.registerSubclass(PedalBeatAudioUnit.self, as: Self.inAppDescription,
                                         name: "PedalBeat: PedalBeat Drums (in app)", version: 1)
            Self.inAppRegistered = true
        }
        inApp = true
        Self.log.notice("PedalBeat runs in the app's process (the plug-in isn't listed to the app)")
        AUAudioUnit.instantiate(with: Self.inAppDescription, options: []) { [weak self] au, error in
            Task { @MainActor in self?.didInstantiatePedalBeat(au, error) }
        }
    }
    #endif

    /// PedalBeat into the wrapper that takes the Side Chain; without it, PedalBeat on its own.
    private func didInstantiatePedalBeat(_ au: AUAudioUnit?, _ error: Error?) {
        guard let au else { return didInstantiate(nil, inner: nil, error) }
        PedalBeatHostUnit.instantiate(wrapping: au) { [weak self] wrapper in
            Task { @MainActor in
                guard let self else { return }
                if let wrapper { return self.didInstantiate(wrapper, inner: au, nil) }
                AVAudioUnit.instantiate(with: Self.description, options: []) { [weak self] avUnit, error in
                    Task { @MainActor in self?.didInstantiate(avUnit, inner: avUnit?.auAudioUnit, error) }
                }
            }
        }
    }

    private func didInstantiate(_ avUnit: AVAudioUnit?, inner: AUAudioUnit?, _ error: Error?) {
        guard let avUnit, let inner else {
            attempts += 1
            // The extension may still be registering on first launch (on an iPad after an install this can take
            // a while): try for about 20 s, then say why, with the error code.
            #if os(iOS)
            // Not listed after all, or it fails out of process: run it in the app.
            if !inApp && attempts >= 3 { attempts = 0; return loadInApp() }
            #endif
            if attempts < 12 {
                message = "Registering audio unit… (\(attempts))"
                let wait = min(1.0 + Double(attempts) * 0.25, 3)
                DispatchQueue.main.asyncAfter(deadline: .now() + wait) { self.load() }
            } else {
                let found = AVAudioUnitComponentManager.shared().components(matching: Self.description).isEmpty
                    ? "not registered" : "registered"
                let detail = (error as NSError?).map { "\($0.localizedDescription) (\($0.domain) \($0.code))" } ?? "not found"
                message = "Couldn't load the PedalBeat audio unit (\(found)): \(detail). Restart the device after installing, or reinstall."
                Self.log.error("PedalBeat audio unit: \(found, privacy: .public), \(detail, privacy: .public)")
            }
            return
        }
        unit = avUnit
        pedalBeat = inner
        watchPlugInProcess()
        sideChainAvailable = avUnit.auAudioUnit is PedalBeatHostUnit
        engine.attach(avUnit)
        engine.attach(silence)
        engine.attach(channelSum)
        engine.attach(inputMixer)
        engine.attach(monitorMixer)
        separateChannels()
        selectDevices()
        rebuildGraph()
        do {
            try engine.start()
        } catch {
            message = "Audio engine failed to start: \(error.localizedDescription)"
        }
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                               queue: .main) { [weak self] _ in
            Task { @MainActor in self?.engineConfigurationChanged() }
        }
        if audio.inputChannels != nil { Task { await checkInputAccess() } }
        #if os(iOS)
        if inApp, let au = inner as? PedalBeatAudioUnit {
            let vc = AudioUnitViewController()
            vc.audioUnit = au
            viewController = vc
            setupMIDI(inner)
            restoreInserts()
            return
        }
        #endif
        inner.requestViewController { [weak self] vc in
            Task { @MainActor in
                self?.viewController = vc
                if vc == nil { self?.message = "The audio unit has no user interface." }
            }
        }
        setupMIDI(inner)
        restoreInserts()
    }

    // MARK: Plug-in process

    /// PedalBeat's plug-in runs in a process of its own. If that process ends (an installer replaced the app
    /// while it was open, or macOS stopped it), its window stays empty and nothing plays: load it again.
    private func watchPlugInProcess() {
        guard invalidationObserver == nil else { return }
        invalidationObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name(kAudioComponentInstanceInvalidationNotification as String),
            object: nil, queue: .main) { [weak self] note in
            let object = note.object as AnyObject?
            Task { @MainActor in self?.plugInStopped(object) }
        }
    }

    private func plugInStopped(_ object: AnyObject?) {
        guard let unit, let object, object === pedalBeat || object === unit.auAudioUnit else { return }
        message = "PedalBeat's plug-in stopped. Loading it again…"
        viewController = nil
        engine.stop()
        for node in [unit, silence, channelSum, inputMixer, monitorMixer] as [AVAudioNode] {
            engine.disconnectNodeInput(node)
            engine.disconnectNodeOutput(node)
            engine.detach(node)
        }
        inputConnected = false
        if midiPort != 0 { MIDIPortDispose(midiPort); midiPort = 0 }
        if midiClient != 0 { MIDIClientDispose(midiClient); midiClient = 0 }
        self.unit = nil
        pedalBeat = nil
        sideChainAvailable = false
        attempts = 0
        load()
    }

    // MARK: AU / AUv3 inserts (standalone host only)

    func refreshEffectList() {
        let mgr = AVAudioUnitComponentManager.shared()
        var list: [AVAudioUnitComponent] = []
        for type in [kAudioUnitType_Effect, kAudioUnitType_MusicEffect] {
            var desc = AudioComponentDescription()
            desc.componentType = type
            desc.componentSubType = 0
            desc.componentManufacturer = 0
            desc.componentFlags = 0
            desc.componentFlagsMask = 0
            list += mgr.components(matching: desc)
        }
        // Prefer out-of-process-capable units; keep Apple + third-party.
        availableEffects = list
            .filter { !$0.name.isEmpty }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Loads `component` into `slot` (nil empties it); `state` and `bypassed` restore a saved plugin.
    func setInsert(slot: Int, component: AVAudioUnitComponent?, state: [String: Any]? = nil, bypassed: Bool = false) {
        guard inserts.indices.contains(slot) else { return }
        pluginError = nil
        if editor?.id == slot { editor = nil }
        // Tear down previous unit in this slot.
        if let old = insertUnits[slot] {
            engine.disconnectNodeOutput(old)
            engine.detach(old)
            insertUnits[slot] = nil
        }
        inserts[slot].component = component
        inserts[slot].name = component?.name ?? "Empty"
        inserts[slot].manufacturer = component?.manufacturerName ?? ""
        inserts[slot].bypassed = bypassed
        inserts[slot].loaded = false
        guard let component else {
            rebuildGraph()
            saveInserts()
            return
        }
        #if os(macOS)
        let options: AudioComponentInstantiationOptions = .loadOutOfProcess
        #else
        let options: AudioComponentInstantiationOptions = []
        #endif
        AVAudioUnit.instantiate(with: component.audioComponentDescription, options: options) { [weak self] avUnit, error in
            Task { @MainActor in
                guard let self, self.inserts[slot].component === component else { return }
                guard let avUnit else {
                    self.pluginError = "\(component.name): \(error?.localizedDescription ?? "couldn’t be loaded.")"
                    self.inserts[slot].component = nil
                    self.inserts[slot].name = "Empty"
                    self.inserts[slot].manufacturer = ""
                    self.rebuildGraph()
                    self.saveInserts()
                    return
                }
                if let state { avUnit.auAudioUnit.fullState = state }
                avUnit.auAudioUnit.shouldBypassEffect = bypassed
                self.engine.attach(avUnit)
                self.insertUnits[slot] = avUnit
                self.inserts[slot].loaded = true
                self.rebuildGraph()
                self.saveInserts()
            }
        }
    }

    /// Bypass: the plugin stays loaded with its settings but lets the sound through.
    func setBypassed(slot: Int, _ bypassed: Bool) {
        guard inserts.indices.contains(slot) else { return }
        inserts[slot].bypassed = bypassed
        insertUnits[slot]?.auAudioUnit.shouldBypassEffect = bypassed
        saveInserts()
    }

    /// Opens the plugin's own editor (or a generic one for a plugin without).
    func openEditor(slot: Int) {
        guard let au = insertUnits[slot]?.auAudioUnit else { return }
        let title = "\(inserts[slot].channel.name) · \(inserts[slot].name)"
        au.requestViewController { [weak self] vc in
            Task { @MainActor in
                guard let self else { return }
                if let vc {
                    self.editor = PluginEditor(id: slot, title: title, viewController: vc)
                } else {
                    let generic = AUGenericViewController()
                    generic.auAudioUnit = au
                    self.editor = PluginEditor(id: slot, title: title, viewController: generic)
                }
            }
        }
    }

    func closeEditor() {
        editor = nil
        saveInserts()
    }

    /// Saves each plugin with its settings (called on every change and when the app goes away).
    func saveInserts() {
        var list: [[String: Any]] = []
        for slot in inserts {
            guard let c = slot.component else { continue }
            let d = c.audioComponentDescription
            var entry: [String: Any] = ["slot": slot.id, "type": Int(d.componentType), "subType": Int(d.componentSubType),
                                        "manufacturer": Int(d.componentManufacturer), "bypassed": slot.bypassed]
            if let state = insertUnits[slot.id]?.auAudioUnit.fullState,
               let data = try? PropertyListSerialization.data(fromPropertyList: state, format: .binary, options: 0) {
                entry["state"] = data
            } else if let old = savedEntry(slot.id)?["state"] {
                entry["state"] = old   // still loading: keep what was saved
            }
            list.append(entry)
        }
        UserDefaults.standard.set(list, forKey: Self.insertsKey)
    }

    private func savedEntry(_ slot: Int) -> [String: Any]? {
        (UserDefaults.standard.array(forKey: Self.insertsKey) as? [[String: Any]])?.first { $0["slot"] as? Int == slot }
    }

    private func restoreInserts() {
        guard let list = UserDefaults.standard.array(forKey: Self.insertsKey) as? [[String: Any]] else { return }
        let mgr = AVAudioUnitComponentManager.shared()
        for entry in list {
            guard let slot = entry["slot"] as? Int, inserts.indices.contains(slot),
                  let type = entry["type"] as? Int, let sub = entry["subType"] as? Int,
                  let man = entry["manufacturer"] as? Int else { continue }
            let desc = AudioComponentDescription(componentType: OSType(type), componentSubType: OSType(sub),
                                                 componentManufacturer: OSType(man), componentFlags: 0, componentFlagsMask: 0)
            guard let component = mgr.components(matching: desc).first else {
                pluginError = "A saved plugin is no longer installed."
                continue
            }
            let state = (entry["state"] as? Data).flatMap {
                try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any]
            }
            setInsert(slot: slot, component: component, state: state, bypassed: entry["bypassed"] as? Bool ?? false)
        }
    }

    func clearInsert(slot: Int) { setInsert(slot: slot, component: nil) }

    /// Percussion and Bass on their own outputs, so the Drums plugins get only the drums. (The PedalBeat
    /// mixer's Main / Own switches show this; in this app every output is summed either way.)
    private func separateChannels() {
        guard let au = pedalBeat,
              let p = au.parameterTree?.allParameters.first(where: { $0.identifier == "ownOutputs" }) else { return }
        var mask = Int(p.value)
        for name in [HostChannel.percussion, .bass].compactMap(\.busName) {
            if let b = busIndex(name) { mask |= 1 << b }
        }
        p.value = AUValue(mask)
    }

    /// PedalBeat's output bus number with this name.
    private func busIndex(_ name: String) -> Int? {
        guard let buses = unit?.auAudioUnit.outputBusses else { return nil }
        return (0..<buses.count).first { buses[$0].name == name }
    }

    /// Each PedalBeat output → its channel's inserts → channel sum → master inserts → mainMixer →
    /// output. Every output is connected: a channel on its own output plays only there, so the sum is
    /// always the whole mix.
    private func rebuildGraph() {
        guard let unit else { return }
        let wasRunning = engine.isRunning
        if wasRunning { engine.stop() }

        engine.disconnectNodeOutput(unit)
        engine.disconnectNodeInput(channelSum)
        engine.disconnectNodeOutput(channelSum)
        for (_, u) in insertUnits { engine.disconnectNodeOutput(u) }
        let meter = metering
        stopInputMeter()
        engine.disconnectNodeOutput(inputMixer)
        engine.disconnectNodeOutput(monitorMixer)
        engine.disconnectNodeOutput(silence)
        if inputConnected { engine.disconnectNodeInput(inputMixer) }

        let format = engine.outputNode.inputFormat(forBus: 0)
        let stereo = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 2)
            ?? AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)

        /// `node`'s output `bus` through the channel's inserts into the channel sum (`toMain`: the main mixer).
        func chain(_ node: AVAudioNode, bus: AVAudioNodeBus = 0, _ channel: HostChannel, toMain: Bool = false) {
            var last = node, lastBus = bus
            for slot in inserts where slot.channel == channel {
                if let fx = insertUnits[slot.id] {
                    engine.connect(last, to: fx, fromBus: lastBus, toBus: 0, format: stereo)
                    last = fx
                    lastBus = 0
                }
            }
            if toMain {
                engine.connect(last, to: engine.mainMixerNode, fromBus: lastBus, toBus: 0, format: stereo)
            } else {
                engine.connect(last, to: channelSum, fromBus: lastBus, toBus: channelSum.nextAvailableInputBus,
                               format: stereo)
            }
        }

        // Each output through its channel's plugins (with one output: everything as Drums).
        if unit.numberOfOutputs > 1 {
            for channel in HostChannel.allCases {
                if let name = channel.busName, let b = busIndex(name) { chain(unit, bus: b, channel) }
            }
        } else {
            chain(unit, bus: 0, .drums)
        }
        chain(channelSum, .master, toMain: true)
        if let stereo { connectInput(stereo: stereo) }
        if meter { startInputMeter() }

        if wasRunning {
            do { try engine.start() }
            catch { pluginError = error.localizedDescription }
        }
    }

    // MARK: Audio interfaces and the Side Chain (standalone host only)

    func refreshDevices() {
        #if os(macOS)
        audioDevices = AudioIO.devices()
        #endif
        inputChannelCount = currentInputChannelCount()
    }

    /// The interface (macOS) or route (iOS) name the Side Chain listens to.
    var inputName: String {
        #if os(macOS)
        let uid = audio.inputDevice ?? AudioIO.defaultDeviceUID(input: true)
        return audioDevices.first { $0.uid == uid }?.name ?? "System Default"
        #else
        return AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName ?? "Built-in"
        #endif
    }

    /// Applies new audio settings: devices, Side Chain channels, monitoring.
    func setAudio(_ new: AudioSettings) {
        let enablingInput = new.inputChannels != nil && audio.inputChannels == nil
        audio = new
        new.save()
        guard unit != nil else { return }
        applyAudio()
        if enablingInput { Task { await checkInputAccess() } }
    }

    func startInputMeter() {
        guard !metering, inputConnected else { return }
        metering = true
        inputMixer.installTap(onBus: 0, bufferSize: 2048, format: nil) { [weak self] buffer, _ in
            guard let data = buffer.floatChannelData else { return }
            var peak: Float = 0
            for c in 0..<Int(buffer.format.channelCount) {
                for i in 0..<Int(buffer.frameLength) { peak = max(peak, abs(data[c][i])) }
            }
            Task { @MainActor in self?.inputLevel = peak }
        }
    }

    func stopInputMeter() {
        if metering { inputMixer.removeTap(onBus: 0) }
        metering = false
        inputLevel = 0
    }

    private func applyAudio() {
        ignoreConfigChangesUntil = Date().addingTimeInterval(1)
        audioError = nil
        let meter = metering
        stopInputMeter()
        engine.stop()
        configureSession()
        selectDevices()
        refreshDevices()
        rebuildGraph()
        do {
            try engine.start()
        } catch {
            let name = inputName
            if audio.inputDevice != nil || audio.outputDevice != nil {
                // An interface that won't open (in use, unplugged, a closed MacBook's microphone):
                // back to the system's devices so PedalBeat keeps playing.
                audio.inputDevice = nil
                audio.outputDevice = nil
                audio.save()
                applyAudio()
                audioError = "\(name) didn't open (\(error.localizedDescription)); PedalBeat is back on System Default."
            } else {
                audioError = "The audio engine didn't start: \(error.localizedDescription)"
            }
        }
        if meter { startInputMeter() }
    }

    /// The input needs the system's microphone permission.
    private func checkInputAccess() async {
        guard !(await AudioIO.requestInputAccess()) else { return }
        #if os(macOS)
        audioError = "PedalBeat can't hear the audio input. Allow PedalBeat in System Settings › Privacy & Security › Microphone."
        #else
        audioError = "PedalBeat can't hear the audio input. Allow PedalBeat in Settings › Privacy & Security › Microphone."
        #endif
    }

    /// Unplugged / new interfaces, sample rate changes: rebuild and restart.
    private func engineConfigurationChanged() {
        guard unit != nil, Date() > ignoreConfigChangesUntil else { return }
        applyAudio()
    }

    private func configureSession() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        if audio.inputChannels != nil {
            try? session.setCategory(.playAndRecord, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
            try? session.setActive(true)
            try? session.setPreferredInputNumberOfChannels(session.maximumInputNumberOfChannels)
        } else {
            try? session.setCategory(.playback, options: [.mixWithOthers])
            try? session.setActive(true)
        }
        #endif
    }

    /// Points the engine's output and input at the chosen interfaces (macOS; iOS follows the route).
    /// The engine must be stopped.
    private func selectDevices() {
        #if os(macOS)
        if audio.outputDevice != nil || outputDeviceSet,
           let uid = audio.outputDevice ?? AudioIO.defaultDeviceUID(input: false),
           let au = engine.outputNode.audioUnit {
            AudioIO.setDevice(uid: uid, on: au)
            outputDeviceSet = audio.outputDevice != nil
        }
        // The input node only once the Side Chain is used: touching it asks for microphone access.
        // Once set, an unused input goes back to the system default, which the engine can always open.
        let inputDevice = audio.inputChannels != nil ? audio.inputDevice : nil
        if (audio.inputChannels != nil && inputDevice != nil) || inputDeviceSet,
           let uid = inputDevice ?? AudioIO.defaultDeviceUID(input: true),
           let au = engine.inputNode.audioUnit {
            AudioIO.setDevice(uid: uid, on: au)
            inputDeviceSet = inputDevice != nil
        }
        #endif
    }

    private func currentInputChannelCount() -> Int {
        #if os(macOS)
        let uid = audio.inputDevice ?? AudioIO.defaultDeviceUID(input: true)
        return audioDevices.first { $0.uid == uid }?.inputs ?? 2
        #else
        let session = AVAudioSession.sharedInstance()
        return max(session.category == .playAndRecord ? session.inputNumberOfChannels : 2, 1)
        #endif
    }

    /// Interface input → input mixer → PedalBeat's Side Chain (and the monitor to the main mixer).
    private func connectInput(stereo: AVAudioFormat) {
        inputConnected = false
        guard sideChainAvailable, let unit else { return }
        engine.connect(silence, to: unit, fromBus: 0, toBus: 0, format: stereo)
        guard var channels = audio.inputChannels, unit.numberOfInputs > 1 else { return }
        let input = engine.inputNode
        let hardware = input.inputFormat(forBus: 0)
        let count = Int(hardware.channelCount)
        guard count > 0, hardware.sampleRate > 0 else {
            audioError = "No audio input on \(inputName)."
            return
        }
        // Channels past this interface's inputs fall back to In 1.
        if channels.first + channels.channelCount > count {
            channels = InputChannels(first: 0, stereo: false)
            audio.inputChannels = channels
            audio.save()
        }
        // One channel stays mono here; the input mixer puts it in the middle of the Side Chain.
        guard let format = AVAudioFormat(standardFormatWithSampleRate: hardware.sampleRate,
                                         channels: AVAudioChannelCount(channels.channelCount)) else { return }
        engine.connect(input, to: inputMixer, format: format)
        if let au = input.audioUnit { AudioIO.setChannelMap(channels.channelMap, on: au) }
        engine.connect(inputMixer, to: [AVAudioConnectionPoint(node: unit, bus: 1),
                                        AVAudioConnectionPoint(node: monitorMixer, bus: 0)],
                       fromBus: 0, format: stereo)
        engine.connect(monitorMixer, to: engine.mainMixerNode, fromBus: 0,
                       toBus: engine.mainMixerNode.nextAvailableInputBus, format: stereo)
        monitorMixer.outputVolume = audio.monitor ? 1 : 0
        inputConnected = true
    }

    // MARK: Hardware MIDI → AU

    private func setupMIDI(_ au: AUAudioUnit) {
        guard let schedule = au.scheduleMIDIEventBlock else { return }
        var client = MIDIClientRef()
        let status = MIDIClientCreateWithBlock("PedalBeat Host" as CFString, &client) { [weak self] _ in
            Task { @MainActor in self?.connectAllSources() }
        }
        guard status == noErr else { return }
        midiClient = client
        var port = MIDIPortRef()
        MIDIInputPortCreateWithProtocol(client, "Input" as CFString, ._1_0, &port) { eventList, _ in
            for packet in eventList.unsafeSequence() {
                let words = MIDIEventPacket.WordCollection(packet)
                for word in words {
                    // MIDI 1.0 channel voice message in a UMP word (message type 0x2).
                    guard word >> 28 == 0x2 else { continue }
                    var bytes: (UInt8, UInt8, UInt8) = (UInt8(word >> 16 & 0xFF), UInt8(word >> 8 & 0xFF), UInt8(word & 0xFF))
                    withUnsafeBytes(of: &bytes) { raw in
                        schedule(AUEventSampleTimeImmediate, 0, 3, raw.bindMemory(to: UInt8.self).baseAddress!)
                    }
                }
            }
        }
        midiPort = port
        connectAllSources()
    }

    private func connectAllSources() {
        var names: [String] = []
        for i in 0..<MIDIGetNumberOfSources() {
            let src = MIDIGetSource(i)
            MIDIPortConnectSource(midiPort, src, nil)
            var name: Unmanaged<CFString>?
            if MIDIObjectGetStringProperty(src, kMIDIPropertyDisplayName, &name) == noErr, let n = name?.takeRetainedValue() {
                names.append(n as String)
            }
        }
        midiSources = names
    }
}

func fourCC(_ s: String) -> FourCharCode {
    s.utf8.prefix(4).reduce(0) { ($0 << 8) | FourCharCode($1) }
}
