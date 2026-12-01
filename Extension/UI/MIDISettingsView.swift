import CoreMIDI
import SwiftUI
#if os(iOS)
import CoreAudioKit
#endif

/// MIDI Settings: the user's mappings, and the MIDI that reaches the engine. Learn takes the
/// next press from there, so it works wherever the host routes MIDI to PedalBeat.
@MainActor
final class MIDISettingsModel: ObservableObject {
    let engine: DrumEngine
    @Published var mappings = MIDIMappings.load() {
        didSet { if mappings != oldValue { mappings.save() } }
    }
    /// The action waiting for a press.
    @Published var learning: MIDIAction? {
        didSet { engine.midiMonitor.isLearning = learning != nil }
    }
    @Published private(set) var lastMessage: String?
    private var timer: Timer?

    init(engine: DrumEngine) { self.engine = engine }

    func start() {
        guard timer == nil else { return }
        // PedalBeat in another app may have saved new mappings since this one loaded them.
        engine.setMIDIMappings(mappings)
        engine.midiMonitor.isListening = true
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { return timer.invalidate() }
                self.receive()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        learning = nil
        engine.midiMonitor.isListening = false
        timer?.invalidate()
        timer = nil
    }

    func resetToDefaults() {
        learning = nil
        mappings = .default
    }

    private func receive() {
        for message in engine.midiMonitor.drain() {
            lastMessage = message.summary
            if let action = learning,
               let trigger = MIDITrigger(status: message.status, data1: message.data1, data2: message.data2) {
                mappings.assign(trigger, to: action)
                learning = nil
            }
        }
    }
}

/// CoreMIDI's sources (USB, Bluetooth, network, other apps), listed in Settings.
@MainActor
final class MIDIDevices: ObservableObject {
    static let shared = MIDIDevices()
    @Published private(set) var names: [String] = []
    private var client = MIDIClientRef()

    /// The client lives as long as the process: disposing CoreMIDI's last client can stop its server.
    func start() {
        if client == 0 {
            MIDIClientCreateWithBlock("PedalBeat MIDI Settings" as CFString, &client) { notification in
                guard notification.pointee.messageID == .msgSetupChanged else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { MIDIDevices.shared.refresh() } }
            }
        }
        refresh()
    }

    private func refresh() {
        names = (0..<MIDIGetNumberOfSources()).compactMap { i in
            var name: Unmanaged<CFString>?
            guard MIDIObjectGetStringProperty(MIDIGetSource(i), kMIDIPropertyDisplayName, &name) == noErr else { return nil }
            return name?.takeRetainedValue() as String?
        }
    }
}

/// Settings (the gear at the top): the host (tempo, transport), the pedal and MIDI mappings (Learn), the
/// MIDI devices and MIDI out.
struct MIDISettingsView: View {
    @StateObject private var midi: MIDISettingsModel
    @ObservedObject private var devices = MIDIDevices.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showingProgramChangeInfo = false
    @State private var showingBluetooth = false
    @ObservedObject private var model: PedalViewModel

    init(model: PedalViewModel) {
        self.model = model
        _midi = StateObject(wrappedValue: MIDISettingsModel(engine: model.engine))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Settings").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding([.horizontal, .top], 20)
            Form {
                HostSection(model: model)

                Section {
                    ForEach(MIDIAction.allCases) { actionRow($0) }
                    Toggle(isOn: $midi.mappings.programChangeSelectsSong) {
                        HStack(spacing: 6) {
                            Text("Program Change Selects Song")
                            Button { showingProgramChangeInfo = true } label: { Image(systemName: "info.circle") }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("About Program Change Selects Song")
                                .popover(isPresented: $showingProgramChangeInfo) {
                                    ProgramChangeInfo().presentationCompactAdaptation(.popover)
                                }
                        }
                    }
                } header: {
                    Text("Pedal & MIDI Control")
                } footer: {
                    Text("Tap Learn, then press the pedal, key or button you want to use: a Note, Control Change or Program Change on any channel. That press only makes the assignment; it doesn't trigger anything. A note you assign no longer plays its drum. Swipe a row to clear it (right-click on a Mac).")
                }

                Section {
                    Picker("Chord Channel", selection: $midi.mappings.chordChannel) {
                        Text("All but 10").tag(UInt8?.none)
                        ForEach(MIDIMappings.chordChannels, id: \.self) { Text("Channel \(Int($0) + 1)").tag(UInt8?.some($0)) }
                    }
                } header: {
                    Text("Keyboard Chords (Bass Follow)")
                } footer: {
                    Text(midi.mappings.chordChannel == nil
                         ? "Chords played on a keyboard (or MIDI guitar) move the bass with Bass Follow. Set your keyboard's channel so only it counts."
                         : "Only this channel gives Bass Follow its chords. Everything on it is the keyboard's: its notes don't play drums or press actions, its Program Changes (sound changes) don't select songs.")
                }

                Section {
                    if devices.names.isEmpty {
                        Text("No MIDI devices connected").foregroundStyle(Theme.dim)
                    } else {
                        ForEach(Array(devices.names.enumerated()), id: \.offset) { Text($0.element) }
                    }
                    #if os(iOS)
                    if !ProcessInfo.processInfo.isiOSAppOnMac {
                        Button("Connect Bluetooth MIDI Device") { showingBluetooth = true }
                    }
                    #endif
                    LabeledContent("Last Received", value: midi.lastMessage ?? "Nothing yet")
                } header: {
                    Text("Devices")
                } footer: {
                    Text("PedalBeat responds to the MIDI that reaches the plugin. In Loopy Pro, AUM or a DAW, route your controller to PedalBeat; the PedalBeat app listens to every device.")
                }

                MIDIOutSection(model: model)

                Section {
                    Button("Reset to Defaults") { midi.resetToDefaults() }
                        .disabled(midi.mappings == .default)
                } footer: {
                    Text("Notes 0–9, as listed in Help.")
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 520)
        #endif
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .onAppear { midi.start(); devices.start() }
        .onDisappear { midi.stop() }
        #if os(iOS)
        .sheet(isPresented: $showingBluetooth) { BluetoothMIDISheet() }
        #endif
    }

    private func actionRow(_ action: MIDIAction) -> some View {
        HStack {
            Text(action.title)
            Spacer()
            if midi.learning == action {
                Text("Press a pedal or key…").foregroundStyle(Theme.accent)
            } else {
                Text(midi.mappings.triggers[action]?.title ?? "Not set").foregroundStyle(Theme.dim)
            }
            Button(midi.learning == action ? "Cancel" : "Learn") {
                midi.learning = midi.learning == action ? nil : action
            }
            .buttonStyle(.bordered)
        }
        .swipeActions { clearButton(action) }
        .contextMenu { clearButton(action) }
    }

    @ViewBuilder private func clearButton(_ action: MIDIAction) -> some View {
        if midi.mappings.triggers[action] != nil {
            Button("Clear", role: .destructive) { midi.mappings.triggers[action] = nil }
        }
    }
}

/// What Program Change Selects Song is for, behind the ⓘ next to the switch.
private struct ProgramChangeInfo: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Program Change Selects Song").font(.headline)
                Text("Jump straight to a song: Program Change 0 selects the first song in PedalBeat's list, 1 the second, and so on. With a setlist on (Setlist in the song list), they select the setlist's songs, each at its tempo. While a song plays, the new one takes over at the next bar.")
                Text("Turn it off if your controller or Loopy Pro sends Program Changes for something else, such as plugin presets — otherwise songs change unexpectedly. A Program Change you assign to an action with Learn always does that action.")
                Text("Many devices count from 1: their \"Program 1\" arrives as Program Change 0. Last Received shows what really arrives.")
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)
            .padding()
        }
        .frame(idealWidth: 340, idealHeight: 380)
    }
}

#if os(iOS)
/// The system screen for pairing Bluetooth LE MIDI devices.
private struct BluetoothMIDISheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            BluetoothMIDIView()
                .navigationTitle("Bluetooth MIDI")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
        }
        .preferredColorScheme(.dark)
    }
}

private struct BluetoothMIDIView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> CABTMIDICentralViewController { CABTMIDICentralViewController() }
    func updateUIViewController(_ controller: CABTMIDICentralViewController, context: Context) {}
}
#endif

/// How PedalBeat follows the host: its tempo and its transport. Kept with the project (host parameters).
private struct HostSection: View {
    @ObservedObject var model: PedalViewModel

    var body: some View {
        Section {
            Toggle("Sync Tempo to Host", isOn: Binding(get: { model.hostSync }, set: {
                model.hostSync = $0
                model.set(.hostSync, $0 ? 1 : 0)
            }))
            Toggle("Start / Stop with Host", isOn: Binding(get: { model.followTransport }, set: {
                model.followTransport = $0
                model.set(.followTransport, $0 ? 1 : 0)
            }))
        } header: {
            Text("Host")
        } footer: {
            Text("Sync Tempo to Host: PedalBeat plays at the project tempo of Loopy Pro, AUM or the DAW; off, it plays each song's own tempo (and can send MIDI Clock Out, below). Start / Stop with Host: the host's transport starts and stops PedalBeat. Kept with the project.")
        }
    }
}

/// MIDI out: which channels the drums and the bass go out on, the drum sound mute, MIDI Clock.
/// Kept with the project (host parameters), unlike the mappings above.
private struct MIDIOutSection: View {
    @ObservedObject var model: PedalViewModel

    var body: some View {
        Section {
            channelPicker("Drums", value: model.midiDrumChannel) {
                model.midiDrumChannel = $0
                model.set(.midiDrumChannel, Double($0))
            }
            channelPicker("Bass", value: model.midiBassChannel) {
                model.midiBassChannel = $0
                model.set(.midiBassChannel, Double($0))
            }
            Toggle("Mute Drum Sound", isOn: Binding(get: { model.drumsMute }, set: {
                model.drumsMute = $0
                model.set(.drumsMute, $0 ? 1 : 0)
            }))
            Toggle("MIDI Clock Out", isOn: Binding(get: { model.midiClockOut }, set: {
                model.midiClockOut = $0
                model.set(.midiClockOut, $0 ? 1 : 0)
            }))
            if model.midiClockOut {
                Toggle("Clock Also While Stopped", isOn: Binding(get: { model.midiClockIdle }, set: {
                    model.midiClockIdle = $0
                    model.set(.midiClockIdle, $0 ? 1 : 0)
                }))
                if let status = model.au.clockPortStatus {
                    Text(status).font(.caption).foregroundStyle(Theme.dim)
                }
            }
        } header: {
            Text("MIDI Out")
        } footer: {
            Text("PedalBeat's MIDI out sends every drum hit (GM notes) and the bass line, to play another drum plugin or your own bass synth. In the host, route PedalBeat's MIDI out to that instrument. Mute Drum Sound silences PedalBeat's drums and percussion but keeps their notes; the bass has its own Mute. MIDI Clock Out drives an app that follows it (Loopy Pro: PedalBeat as its clock source); with Clock Also While Stopped it gets a song's tempo as soon as you load the song, and Start / Stop only with the pedal. These settings are kept with the project.")
        }
    }

    private func channelPicker(_ title: String, value: Int, set: @escaping (Int) -> Void) -> some View {
        Picker(title, selection: Binding(get: { value }, set: set)) {
            Text("Off").tag(0)
            ForEach(1...DrumEngine.midiChannelMax, id: \.self) { Text("Channel \($0)").tag($0) }
        }
    }
}
