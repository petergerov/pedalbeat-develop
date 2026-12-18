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

/// One insert slot of a mixer strip (`MixerChannel`): a real AU / AUv3 effect.
struct InsertSlot: Identifiable {
    /// "<strip id>#<position>".
    let id: String
    let channel: String
    let position: Int
    var name: String = "Empty"
    var manufacturer: String = ""
    var component: AVAudioUnitComponent?
    var bypassed = false
    /// The plugin is loaded (it can be edited).
    var loaded = false

    init(channel: String, position: Int) {
        self.channel = channel
        self.position = position
        id = "\(channel)#\(position)"
    }
}

/// A plugin's own editor, open in the app.
struct PluginEditor: Identifiable {
    let id: String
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
    /// The mixer's strips and settings (`MixerSettings`); every change is saved and heard at once.
    @Published private(set) var mixer = MixerSettings.load()
    /// Each strip's insert slots.
    @Published var inserts: [InsertSlot] = []
    /// The audio mixer is shown in place of PedalBeat's view.
    @Published var showMixer = false
    /// The line to PedalBeat (`PedalBeatHostChannel`): its Audio Mixer button opens the mixer here.
    private var hostChannel: AUMessageChannel?
    /// Each strip's peak level (after its fader) while the mixer is open.
    @Published private(set) var levels: [String: Float] = [:]
    @Published var availableEffects: [AVAudioUnitComponent] = []
    private var effectListObserver: NSObjectProtocol?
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
    private var insertUnits: [String: AVAudioUnit] = [:]
    /// Plugins and strip nodes taken out of the mixer; detached after the graph is rewired so playback keeps running.
    private var retiredUnits: [AVAudioUnit] = []
    private var retiredStripNodes: [StripNodes] = []
    /// Each strip's nodes (`StripNodes`), by strip id.
    private var stripNodes: [String: StripNodes] = [:]
    /// The interface's channels onto the input strips and the Side Chain (`HostInputSplitter`).
    private var splitter: AVAudioUnit?
    /// Splitter output → PedalBeat's Side Chain (input bus 1), converted to the engine's rate.
    private let inputMixer = AVAudioMixerNode()
    private var metersOn = false
    private var tempoTimer: Timer?
    private var lastDelaySeconds: AUValue = -1
    /// The Side Chain is connected (interface → splitter → input mixer → PedalBeat).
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
    /// The plugins and their settings, kept across launches (v2: the four channels of the plugin list before the mixer).
    private static let insertsKey = "host.inserts.v3"
    private static let oldInsertsKey = "host.inserts.v2"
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
        // The iPad app on a Mac (Designed for iPad) too: the plug-in loads out of process there, but its remote view
        // stays empty (a black window, TestFlight 1.0.0 (3) on macOS 27).
        if inApp || ProcessInfo.processInfo.environment["PEDALBEAT_IN_APP"] != nil
            || ProcessInfo.processInfo.isiOSAppOnMac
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
        engine.attach(inputMixer)
        migrateMonitor()
        syncSlots()
        separateChannels()
        selectDevices()
        rebuildGraph()
        startTempoFollow()
        HostInputSplitter.instantiate { [weak self] unit in
            Task { @MainActor in
                guard let self, let unit else { return }
                self.engine.attach(unit)
                self.splitter = unit
                if self.needsInput { self.rebuildGraph() }
            }
        }
        do {
            try engine.start()
        } catch {
            message = "Audio engine failed to start: \(error.localizedDescription)"
            Self.log.error("Engine didn't start: \(error.localizedDescription, privacy: .public)")
        }
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                               queue: .main) { [weak self] _ in
            Task { @MainActor in self?.engineConfigurationChanged() }
        }
        if needsInput { Task { await checkInputAccess() } }
        connectHostChannel(inner)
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
        for node in [unit, silence, inputMixer] as [AVAudioNode] {
            engine.disconnectNodeInput(node)
            engine.disconnectNodeOutput(node)
            engine.detach(node)
        }
        for (_, n) in stripNodes { for node in n.all { engine.disconnectNodeInput(node); engine.disconnectNodeOutput(node) } }
        for (_, u) in insertUnits { engine.disconnectNodeOutput(u) }
        detachRetired()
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
        // Plugins installed or registered later (iOS scans AUv3 extensions lazily) update the list.
        if effectListObserver == nil {
            effectListObserver = NotificationCenter.default.addObserver(
                forName: AVAudioUnitComponentManager.registrationsChangedNotification, object: nil, queue: .main
            ) { [weak self] _ in Task { @MainActor in self?.refreshEffectList() } }
        }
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

    /// Loads `component` into `slot` (nil empties it); `state` and `bypassed` restore a saved plugin. `prepare`
    /// sets a new plugin up (e.g. the returns' Apple reverb and delay 100 % wet).
    func setInsert(slot: String, component: AVAudioUnitComponent?, state: [String: Any]? = nil, bypassed: Bool = false,
                   prepare: ((AUAudioUnit) -> Void)? = nil) {
        guard let index = inserts.firstIndex(where: { $0.id == slot }) else { return }
        pluginError = nil
        if editor?.id == slot { editor = nil }
        // Keep the old unit attached until the graph is rewired, so the engine need not stop.
        if let old = insertUnits[slot] {
            retiredUnits.append(old)
            insertUnits[slot] = nil
        }
        inserts[index].component = component
        inserts[index].name = component?.name ?? "Empty"
        inserts[index].manufacturer = component?.manufacturerName ?? ""
        inserts[index].bypassed = bypassed
        inserts[index].loaded = false
        guard let component else {
            rebuildGraph()
            saveInserts()
            return
        }
        #if os(macOS)
        // Apple's own effects in process; third-party plugins in a process of their own.
        let options: AudioComponentInstantiationOptions =
            component.audioComponentDescription.componentManufacturer == kAudioUnitManufacturer_Apple ? [] : .loadOutOfProcess
        #else
        let options: AudioComponentInstantiationOptions = []
        #endif
        AVAudioUnit.instantiate(with: component.audioComponentDescription, options: options) { [weak self] avUnit, error in
            Task { @MainActor in
                guard let self, let index = self.inserts.firstIndex(where: { $0.id == slot }),
                      self.inserts[index].component === component else { return }
                guard let avUnit else {
                    self.pluginError = "\(component.name): \(error?.localizedDescription ?? "couldn’t be loaded.")"
                    self.inserts[index].component = nil
                    self.inserts[index].name = "Empty"
                    self.inserts[index].manufacturer = ""
                    self.rebuildGraph()
                    self.saveInserts()
                    return
                }
                if let state { avUnit.auAudioUnit.fullState = state } else { prepare?(avUnit.auAudioUnit) }
                avUnit.auAudioUnit.shouldBypassEffect = bypassed
                self.engine.attach(avUnit)
                self.insertUnits[slot] = avUnit
                self.inserts[index].loaded = true
                self.lastDelaySeconds = -1
                self.rebuildGraph()
                self.saveInserts()
            }
        }
    }

    /// Bypass: the plugin stays loaded with its settings but lets the sound through.
    func setBypassed(slot: String, _ bypassed: Bool) {
        guard let index = inserts.firstIndex(where: { $0.id == slot }) else { return }
        inserts[index].bypassed = bypassed
        insertUnits[slot]?.auAudioUnit.shouldBypassEffect = bypassed
        saveInserts()
    }

    /// Opens the plugin's own editor (or a generic one for a plugin without).
    func openEditor(slot: String) {
        guard let au = insertUnits[slot]?.auAudioUnit, let s = inserts.first(where: { $0.id == slot }) else { return }
        let title = "\(mixer.channel(s.channel)?.name ?? "") · \(s.name)"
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

    func clearInsert(slot: String) { setInsert(slot: slot, component: nil) }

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
        mixer.save()
    }

    private func savedEntry(_ slot: String) -> [String: Any]? {
        (UserDefaults.standard.array(forKey: Self.insertsKey) as? [[String: Any]])?.first { $0["slot"] as? String == slot }
    }

    /// The saved plugins (v2: the plugin list before the mixer, Drums / Percussion / Bass / Master with two slots
    /// each, onto the same strips); without any, the returns start with Apple's reverb and delay.
    private func restoreInserts() {
        var list = UserDefaults.standard.array(forKey: Self.insertsKey) as? [[String: Any]]
        if list == nil, let old = UserDefaults.standard.array(forKey: Self.oldInsertsKey) as? [[String: Any]] {
            let strips = [MixerChannel.drumsID, MixerChannel.percussionID, MixerChannel.bassID, MixerChannel.masterID]
            list = old.compactMap { e in
                guard let slot = e["slot"] as? Int, strips.indices.contains(slot / 2) else { return nil }
                var e = e
                e["slot"] = "\(strips[slot / 2])#\(slot % 2)"
                return e
            }
        }
        let mgr = AVAudioUnitComponentManager.shared()
        for entry in list ?? [] {
            guard let slot = entry["slot"] as? String, inserts.contains(where: { $0.id == slot }),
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
        // The default Reverb and Delay buses get Apple's reverb and delay once (removed later, they stay removed).
        let doneKey = "host.defaultBuses.v1"
        if !UserDefaults.standard.bool(forKey: doneKey) {
            for (id, template) in [(MixerChannel.reverbID, BusTemplate.reverb), (MixerChannel.delayID, .delay)] {
                guard mixer.channel(id) != nil, !inserts.contains(where: { $0.channel == id && $0.component != nil }),
                      let component = DefaultReturnEffect.component(for: template) else { continue }
                setInsert(slot: "\(id)#0", component: component, prepare: DefaultReturnEffect.prepare)
            }
            UserDefaults.standard.set(true, forKey: doneKey)
        }
    }

    /// One slot list per strip: new strips get empty slots, a removed strip's plugins go.
    private func syncSlots() {
        let ids = Set(mixer.channels.map(\.id))
        for slot in inserts where !ids.contains(slot.channel) {
            if let u = insertUnits[slot.id] { retiredUnits.append(u); insertUnits[slot.id] = nil }
        }
        inserts.removeAll { !ids.contains($0.channel) }
        for c in mixer.channels where !inserts.contains(where: { $0.channel == c.id }) {
            inserts += (0..<MixerChannel.slots).map { InsertSlot(channel: c.id, position: $0) }
        }
        for (id, n) in stripNodes where !ids.contains(id) {
            if metersOn { n.output.removeTap(onBus: 0) }
            retiredStripNodes.append(n)
            stripNodes[id] = nil
        }
        for c in mixer.channels where stripNodes[c.id] == nil {
            let n = StripNodes()
            for node in n.all { engine.attach(node) }
            stripNodes[c.id] = n
        }
    }

    /// Percussion, Bass and every split instrument on their own outputs, so each strip gets only its part; an
    /// instrument put back plays in its group again. (PedalBeat's own Main / Own switches show this.)
    private func separateChannels() {
        guard let au = pedalBeat,
              let p = au.parameterTree?.allParameters.first(where: { $0.identifier == "ownOutputs" }) else { return }
        var mask = Int(p.value)
        for name in ["Percussion", "Bass"] {
            if let b = busIndex(name) { mask |= 1 << b }
        }
        for part in SplitPart.allCases {
            guard let b = busIndex(part.rawValue) else { continue }
            if mixer.isSplit(part) { mask |= 1 << b } else { mask &= ~(1 << b) }
        }
        p.value = AUValue(mask)
    }

    /// Splits an instrument off the drums or the percussion onto a strip of its own (with its plugins and sends),
    /// or puts it back (its strip and plugins go).
    func setSplit(_ part: SplitPart, _ on: Bool) {
        guard mixer.isSplit(part) != on else { return }
        if !on { for slot in inserts where slot.channel == part.channelID && editor?.id == slot.id { editor = nil } }
        mixer.setSplit(part, on)
        mixer.save()
        syncSlots()
        separateChannels()
        rebuildGraph()
        if !on { saveInserts() }
    }

    /// PedalBeat's output bus number with this name.
    private func busIndex(_ name: String) -> Int? {
        guard let buses = unit?.auAudioUnit.outputBusses else { return nil }
        return (0..<buses.count).first { buses[$0].name == name }
    }

    // MARK: Mixer

    func openMixer() {
        refreshEffectList()
        refreshDevices()
        showMixer = true
    }

    /// Tells PedalBeat it runs in this app (its Audio Mixer button shows) and takes its "open the mixer" back.
    private func connectHostChannel(_ au: AUAudioUnit) {
        let channel = au.messageChannel(for: "com.pedalbeat.host")
        // A real Objective-C block: CoreAudio calls it from its XPC queue when PedalBeat's Audio Mixer button is
        // tapped (a plain Swift closure handed over by key-value coding arrives as nothing, and that crashed).
        let call: @convention(block) ([AnyHashable: Any]) -> [AnyHashable: Any] = { [weak self] message in
            if message["openAudioMixer"] != nil { Task { @MainActor in self?.openMixer() } }
            return [:]
        }
        guard let object = channel as? NSObject, object.responds(to: NSSelectorFromString("setCallHostBlock:")) else {
            Self.log.error("PedalBeat's host channel takes no call-host block; the Audio Mixer button won't show")
            return
        }
        object.setValue(call, forKey: "callHostBlock")
        // Only once the block is there: PedalBeat then shows its Audio Mixer button.
        _ = channel.callAudioUnit?(["standaloneMixer": true])
        hostChannel = channel
    }

    /// Changes one strip's controls (fader, pan, mute, solo, sends): heard at once, no rebuild.
    func setStrip(_ id: String, _ change: (inout StripSettings) -> Void) {
        guard let i = mixer.channels.firstIndex(where: { $0.id == id }) else { return }
        change(&mixer.channels[i].settings)
        applyMixer()
        mixer.save()
    }

    /// A bus's Apple delay follows the song's tempo in `note` beats (off: its own time).
    func setDelayNote(_ bus: String, _ note: DelayNote) {
        guard let i = mixer.channels.firstIndex(where: { $0.id == bus && $0.isBus }) else { return }
        mixer.channels[i].delayNote = note
        lastDelaySeconds = -1
        mixer.save()
        followTempo()
    }

    /// The first empty plugin slot of a strip (nil: all full).
    func freeSlot(_ channel: String) -> String? {
        inserts.filter { $0.channel == channel && $0.component == nil }.min { $0.position < $1.position }?.id
    }

    /// Adds a bus, set up from `template` (Apple's reverb, Apple's delay at a dotted eighth, or empty).
    func addBus(_ template: BusTemplate) {
        let count = mixer.buses.filter { $0.name.hasPrefix(template.name) }.count
        let name = template == .empty ? "Bus \(mixer.buses.count + 1)" : (count == 0 ? template.name : "\(template.name) \(count + 1)")
        let id = mixer.addBus(name: name, delayNote: template == .delay ? .dottedEighth : .off)
        mixer.save()
        syncSlots()
        rebuildGraph()
        if let component = DefaultReturnEffect.component(for: template) {
            setInsert(slot: "\(id)#0", component: component, prepare: DefaultReturnEffect.prepare)
        }
    }

    func removeBus(_ id: String) {
        guard mixer.channel(id)?.isBus == true else { return }
        for slot in inserts where slot.channel == id && editor?.id == slot.id { editor = nil }
        mixer.removeBus(id)
        mixer.save()
        syncSlots()
        rebuildGraph()
        saveInserts()
    }

    /// A send from a source strip to a bus (a new send starts at 25 %).
    func addSend(from source: String, to bus: String) {
        guard let i = mixer.channels.firstIndex(where: { $0.id == source && $0.isSource }),
              mixer.channel(bus)?.isBus == true, mixer.channels[i].send(to: bus) == nil else { return }
        mixer.channels[i].sends.append(MixerSend(bus: bus))
        mixer.save()
        rebuildGraph()
    }

    func removeSend(from source: String, to bus: String) {
        guard let i = mixer.channels.firstIndex(where: { $0.id == source }) else { return }
        mixer.channels[i].sends.removeAll { $0.bus == bus }
        mixer.save()
        rebuildGraph()
    }

    func setSend(from source: String, to bus: String, level: Float) {
        guard let i = mixer.channels.firstIndex(where: { $0.id == source }),
              let k = mixer.channels[i].sends.firstIndex(where: { $0.bus == bus }) else { return }
        mixer.channels[i].sends[k].level = min(max(level, 0), 1)
        applyMixer()
        mixer.save()
    }

    /// Adds an audio input strip on `channels` of the interface (e.g. the guitar on In 1, vocals on In 2).
    func addInput(name: String, channels: InputChannels) {
        mixer.addInput(name: name, channels: channels)
        mixer.save()
        syncSlots()
        selectDevices()
        rebuildGraph()
        Task { await checkInputAccess() }
    }

    func removeInput(_ id: String) {
        guard mixer.channel(id)?.isAudioInput == true else { return }
        for slot in inserts where slot.channel == id && editor?.id == slot.id { editor = nil }
        mixer.channels.removeAll { $0.id == id }
        mixer.save()
        syncSlots()
        rebuildGraph()
        saveInserts()
    }

    /// Renames an input or a bus (PedalBeat's strips and Master keep their names).
    func rename(_ id: String, to name: String) {
        guard let i = mixer.channels.firstIndex(where: { $0.id == id }),
              mixer.channels[i].isAudioInput || mixer.channels[i].isBus else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty { mixer.channels[i].name = clean }
        mixer.save()
    }

    func setInputChannels(_ id: String, _ channels: InputChannels) {
        guard let i = mixer.channels.firstIndex(where: { $0.id == id }), mixer.channels[i].isAudioInput else { return }
        mixer.channels[i].kind = .audioInput(channels)
        mixer.save()
        routeSplitter()
    }

    /// The audio input is used: an input strip, or the Side Chain.
    var needsInput: Bool { audio.inputChannels != nil || !mixer.audioInputs.isEmpty }

    /// Faders, pans, mutes / solos and send levels onto the nodes.
    private func applyMixer() {
        for c in mixer.channels {
            guard let n = stripNodes[c.id] else { continue }
            n.output.outputVolume = mixer.isAudible(c) ? c.settings.gain : 0
            n.input.pan = c.settings.pan
            for send in c.sends {
                guard let sum = stripNodes[send.bus]?.sum, let b = n.sendBuses[send.bus] else { continue }
                n.output.destination(forMixer: sum, bus: b)?.volume = send.level
            }
        }
    }

    /// The level meters, while the mixer is shown (a tap on every strip's output).
    func setMeters(_ on: Bool) {
        guard on != metersOn else { return }
        metersOn = on
        if on { installMeters() } else { removeMeters() }
    }

    private func installMeters() {
        for (id, n) in stripNodes {
            n.output.installTap(onBus: 0, bufferSize: 2048, format: nil) { [weak self] buffer, _ in
                guard let data = buffer.floatChannelData else { return }
                var peak: Float = 0
                for c in 0..<Int(buffer.format.channelCount) {
                    for i in 0..<Int(buffer.frameLength) { peak = max(peak, abs(data[c][i])) }
                }
                Task { @MainActor in
                    guard let self else { return }
                    let old = self.levels[id] ?? 0
                    self.levels[id] = max(peak, old * 0.7)
                }
            }
        }
    }

    private func removeMeters() {
        for (_, n) in stripNodes { n.output.removeTap(onBus: 0) }
        levels = [:]
    }

    /// The Delay return's Apple delay follows the song's tempo (`DelayNote`), checked a few times a second.
    private func startTempoFollow() {
        guard tempoTimer == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.followTempo() }
        }
        RunLoop.main.add(timer, forMode: .common)
        tempoTimer = timer
    }

    private func followTempo() {
        guard let tempo = pedalBeat?.parameterTree?.allParameters.first(where: { $0.identifier == "tempo" })?.value,
              tempo > 0 else { return }
        // Changed tempo (or a changed bus): set every tempo bus's Apple delays.
        let key = AUValue(tempo) + AUValue(mixer.buses.count) * 1000 + AUValue(insertUnits.count) * 100_000
        guard abs(key - lastDelaySeconds) > 0.0005 else { return }
        lastDelaySeconds = key
        for bus in mixer.buses {
            guard let beats = bus.delayNote.beats else { continue }
            let seconds = AUValue(min(max(60 / Double(tempo) * beats, 0.01), 2))
            for slot in inserts where slot.channel == bus.id {
                guard let au = insertUnits[slot.id]?.auAudioUnit, DefaultReturnEffect.isAppleDelay(au) else { continue }
                au.parameterTree?.parameter(withAddress: AUParameterAddress(kDelayParam_DelayTime))?.value = seconds
            }
        }
    }

    /// The splitter's outputs: 0 the Side Chain, then one per input strip (in the mixer's order).
    private func routeSplitter() {
        guard let s = splitter?.auAudioUnit as? HostInputSplitter else { return }
        s.clearRoutes()
        s.route(output: 0, to: audio.inputChannels)
        for (k, c) in mixer.audioInputs.prefix(HostInputSplitter.outputCount - 1).enumerated() {
            s.route(output: k + 1, to: c.inputChannels)
        }
    }

    /// An earlier version's Monitor switch (the Side Chain heard through PedalBeat) becomes an input strip.
    private func migrateMonitor() {
        guard audio.monitor, let channels = audio.inputChannels, mixer.audioInputs.isEmpty else { return }
        mixer.addInput(name: "Guitar", channels: channels)
        mixer.save()
        audio.monitor = false
        audio.save()
    }

    /// Every strip: its source → sum → inserts → pan → fader → Master (and the sends into the returns); Master →
    /// the main mixer → output. The interface's input goes through the splitter onto the input strips and the
    /// Side Chain.
    private func rebuildGraph() {
        guard let unit else { return }
        // Rewire while the engine keeps running. `stop()` releases the hardware and the song drops out.
        let wasRunning = engine.isRunning
        ignoreConfigChangesUntil = Date().addingTimeInterval(0.6)
        let meter = metering, strips = metersOn
        stopInputMeter()
        if strips { removeMeters() }

        engine.disconnectNodeOutput(unit)
        for (_, n) in stripNodes {
            for node in n.all { engine.disconnectNodeInput(node); engine.disconnectNodeOutput(node) }
            n.sendBuses = [:]
        }
        for (_, u) in insertUnits {
            engine.disconnectNodeInput(u)
            engine.disconnectNodeOutput(u)
        }
        for u in retiredUnits {
            engine.disconnectNodeInput(u)
            engine.disconnectNodeOutput(u)
        }
        if let splitter { engine.disconnectNodeInput(splitter); engine.disconnectNodeOutput(splitter) }
        engine.disconnectNodeOutput(inputMixer)
        engine.disconnectNodeOutput(silence)
        if inputConnected { engine.disconnectNodeInput(inputMixer) }
        inputConnected = false

        let format = engine.outputNode.inputFormat(forBus: 0)
        guard let stereo = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate > 0 ? format.sampleRate : 48000,
                                         channels: 2),
              let master = stripNodes[MixerChannel.masterID] else {
            detachRetired()
            return
        }

        /// `n.sum` through the strip's inserts into `n.input`, then `n.input` into `n.output`.
        func chain(_ id: String, _ n: StripNodes) {
            var last: AVAudioNode = n.sum
            for slot in inserts where slot.channel == id {
                if let fx = insertUnits[slot.id] {
                    engine.connect(last, to: fx, fromBus: 0, toBus: 0, format: stereo)
                    last = fx
                }
            }
            engine.connect(last, to: n.input, fromBus: 0, toBus: 0, format: stereo)
            engine.connect(n.input, to: n.output, fromBus: 0, toBus: 0, format: stereo)
        }

        // PedalBeat's outputs into their strips (with one output, all of it on Drums).
        for c in mixer.channels {
            guard let name = c.busName, let n = stripNodes[c.id] else { continue }
            let bus = unit.numberOfOutputs > 1 ? busIndex(name) : (name == "Main" ? 0 : nil)
            if let bus { engine.connect(unit, to: n.sum, fromBus: bus, toBus: 0, format: stereo) }
        }
        // The interface: input node → splitter → input strips and the Side Chain.
        connectInputs(stereo: stereo)

        for c in mixer.ordered {
            guard let n = stripNodes[c.id] else { continue }
            chain(c.id, n)
            if c.isMaster {
                engine.connect(n.output, to: engine.mainMixerNode, fromBus: 0,
                               toBus: engine.mainMixerNode.nextAvailableInputBus, format: stereo)
            } else if c.isBus {
                engine.connect(n.output, to: master.sum, fromBus: 0, toBus: master.sum.nextAvailableInputBus, format: stereo)
            } else {
                // To Master, and to each bus it sends to (the send level is that connection's volume).
                var points = [AVAudioConnectionPoint(node: master.sum, bus: master.sum.nextAvailableInputBus)]
                for send in c.sends {
                    guard let b = stripNodes[send.bus], mixer.channel(send.bus)?.isBus == true else { continue }
                    let bus = b.sum.nextAvailableInputBus
                    n.sendBuses[send.bus] = bus
                    points.append(AVAudioConnectionPoint(node: b.sum, bus: bus))
                }
                engine.connect(n.output, to: points, fromBus: 0, format: stereo)
            }
        }
        applyMixer()
        if meter { startInputMeter() }
        if strips { installMeters() }
        detachRetired()

        if wasRunning, !engine.isRunning {
            do { try engine.start() }
            catch {
                pluginError = error.localizedDescription
                Self.log.error("Engine didn't restart after rebuilding the mixer: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Detach plugins and strips that left the mixer, after the running graph no longer uses them.
    private func detachRetired() {
        for u in retiredUnits {
            engine.disconnectNodeInput(u)
            engine.disconnectNodeOutput(u)
            engine.detach(u)
        }
        retiredUnits.removeAll()
        for n in retiredStripNodes {
            for node in n.all {
                engine.disconnectNodeInput(node)
                engine.disconnectNodeOutput(node)
                engine.detach(node)
            }
        }
        retiredStripNodes.removeAll()
    }

    // MARK: Audio interfaces and the Side Chain (standalone host only)

    func refreshDevices() {
        #if os(macOS)
        audioDevices = AudioIO.devices()
        #endif
        inputChannelCount = currentInputChannelCount()
    }

    /// What the audio input can come from: interfaces with inputs (macOS) or iOS's inputs (built-in, USB, headset …;
    /// iOS lists them only while the app records, i.e. with an input strip or the Side Chain on).
    var inputInterfaces: [InputInterface] {
        #if os(macOS)
        audioDevices.filter { $0.inputs > 0 }.map { InputInterface(id: $0.uid, name: "\($0.name) (\($0.inputs) in)") }
        #else
        (AVAudioSession.sharedInstance().availableInputs ?? []).map { InputInterface(id: $0.uid, name: $0.portName) }
        #endif
    }

    /// The input interface for the Side Chain and every input strip (nil: the system's).
    func setInputInterface(_ uid: String?) {
        var a = audio
        a.inputDevice = uid
        setAudio(a)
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
        if needsInput {
            try? session.setCategory(.playAndRecord, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
            try? session.setActive(true)
            // The chosen input (USB interface, headset, built-in …), else iOS's choice.
            let port = audio.inputDevice.flatMap { uid in session.availableInputs?.first { $0.uid == uid } }
            try? session.setPreferredInput(port)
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
        let inputDevice = needsInput ? audio.inputDevice : nil
        if (needsInput && inputDevice != nil) || inputDeviceSet,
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

    /// Interface input → splitter → the input strips (their `sum`) and, through the input mixer, PedalBeat's Side
    /// Chain. Without any use of the input, PedalBeat's input gets silence (the engine renders an effect only when
    /// a source feeds it).
    private func connectInputs(stereo: AVAudioFormat) {
        guard let unit else { return }
        if sideChainAvailable { engine.connect(silence, to: unit, fromBus: 0, toBus: 0, format: stereo) }
        guard needsInput, let splitter else { return }
        let input = engine.inputNode
        let hardware = input.inputFormat(forBus: 0)
        let count = Int(hardware.channelCount)
        guard count > 0, hardware.sampleRate > 0 else {
            audioError = "No audio input on \(inputName)."
            return
        }
        // Channels past this interface's inputs fall back to In 1.
        if let c = audio.inputChannels, c.first + c.channelCount > count {
            audio.inputChannels = InputChannels(first: 0, stereo: false)
            audio.save()
        }
        for c in mixer.audioInputs {
            if let ch = c.inputChannels, ch.first + ch.channelCount > count,
               let i = mixer.channels.firstIndex(where: { $0.id == c.id }) {
                mixer.channels[i].kind = .audioInput(InputChannels(first: 0, stereo: false))
            }
        }
        let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | UInt32(count))
        let all = count <= 2
            ? AVAudioFormat(standardFormatWithSampleRate: hardware.sampleRate, channels: AVAudioChannelCount(count))
            : layout.map { AVAudioFormat(standardFormatWithSampleRate: hardware.sampleRate, channelLayout: $0) }
        guard let all, let pair = AVAudioFormat(standardFormatWithSampleRate: hardware.sampleRate, channels: 2) else { return }
        engine.connect(input, to: splitter, fromBus: 0, toBus: 0, format: all)
        routeSplitter()
        if sideChainAvailable, audio.inputChannels != nil, unit.numberOfInputs > 1 {
            engine.connect(splitter, to: inputMixer, fromBus: 0, toBus: 0, format: pair)
            engine.connect(inputMixer, to: unit, fromBus: 0, toBus: 1, format: stereo)
            inputConnected = true   // the Side Chain (its level meter taps the input mixer)
        }
        for (k, c) in mixer.audioInputs.prefix(HostInputSplitter.outputCount - 1).enumerated() {
            guard let n = stripNodes[c.id] else { continue }
            engine.connect(splitter, to: n.sum, fromBus: AVAudioNodeBus(k + 1), toBus: 0, format: pair)
        }
    }

    /// A pedal command to PedalBeat (MIDI note `note`, as in MIDI Settings: 0 = pedal tap).
    func sendPedal(note: UInt8) {
        guard let schedule = pedalBeat?.scheduleMIDIEventBlock else { return }
        var on: (UInt8, UInt8, UInt8) = (0x90, note, 100)
        withUnsafeBytes(of: &on) { schedule(AUEventSampleTimeImmediate, 0, 3, $0.bindMemory(to: UInt8.self).baseAddress!) }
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
