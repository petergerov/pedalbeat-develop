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
                if !ProAccess.alwaysPro { ProSection(model: model) }
                FeedbackSection()
                HostSection(model: model)

                Section {
                    ForEach(MIDIAction.allCases) { actionRow($0) }
                    Toggle("Program Change Selects Song", isOn: $midi.mappings.programChangeSelectsSong)
                } header: {
                    SettingsHeader("Pedal & MIDI Control", help: .settingsControl)
                }

                Section {
                    Picker("Chord Channel", selection: $midi.mappings.chordChannel) {
                        Text("All but 10").tag(UInt8?.none)
                        ForEach(MIDIMappings.chordChannels, id: \.self) { Text("Channel \(Int($0) + 1)").tag(UInt8?.some($0)) }
                    }
                } header: {
                    SettingsHeader("Keyboard Chords (Follow my guitar)", help: .settingsChords)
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
                    SettingsHeader("Devices", help: .settingsDevices)
                }

                MIDIOutSection(model: model)

                Section {
                    Button("Reset to Defaults") { midi.resetToDefaults() }
                        .disabled(midi.mappings == .default)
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
            SettingsHeader("Host", help: .settingsHost)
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
            SettingsHeader("MIDI Out", help: .settingsMIDIOut)
        }
    }

    private func channelPicker(_ title: String, value: Int, set: @escaping (Int) -> Void) -> some View {
        Picker(title, selection: Binding(get: { value }, set: set)) {
            Text("Off").tag(0)
            ForEach(1...DrumEngine.midiChannelMax, id: \.self) { Text("Channel \($0)").tag($0) }
        }
    }
}

/// A Settings section's title with its "?" at the right end: the long explanations live there.
private struct SettingsHeader: View {
    let title: String
    let help: CardHelp

    init(_ title: String, help: CardHelp) {
        self.title = title
        self.help = help
    }

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            CardHelpButton(topic: title) { CardHelpText(help: help) }
                .textCase(nil)
        }
    }
}

extension CardHelp {
    static let settingsHost = CardHelp(title: "Host", items: [
        ("Sync Tempo to Host", "PedalBeat plays at the project tempo of Loopy Pro, AUM or the DAW. Off, it plays each song's own tempo (and can send MIDI Clock Out)."),
        ("Start / Stop with Host", "The host's transport starts and stops PedalBeat."),
        ("Kept", "Both are kept with the project."),
    ])

    static let settingsControl = CardHelp(title: "Pedal & MIDI Control", items: [
        ("Learn", "Tap **Learn**, then press the pedal, key or button you want to use: a Note, Control Change or Program Change on any channel. That press only makes the assignment; it doesn't trigger anything."),
        ("Notes", "A note you assign no longer plays its drum."),
        ("Clear", "Swipe a row to clear it (right-click on a Mac). **Reset to Defaults** brings back notes 0–9, as listed in Help."),
        ("Program Change Selects Song", "Program Change 0 selects the first song in PedalBeat's list, 1 the second, and so on. With a setlist on, they select the setlist's songs, each at its tempo. While a song plays, the new one takes over at the next bar."),
        ("When to turn it off", "If your controller or Loopy Pro sends Program Changes for something else, such as plugin presets: otherwise songs change unexpectedly. A Program Change you assign with Learn always does its action."),
        ("Counting from 1", "Many devices count from 1: their \"Program 1\" arrives as Program Change 0. **Last Received** (Devices) shows what really arrives."),
    ])

    static let settingsChords = CardHelp(title: "Keyboard Chords", items: [
        ("Chords", "Chords played on a keyboard (or MIDI guitar) move the bass and the pads with Follow my guitar."),
        ("All but 10", "Every channel except the drums' channel 10 counts."),
        ("One channel", "Set your keyboard's channel so only it counts. Everything on that channel is the keyboard's: its notes don't play drums or press actions, its Program Changes (sound changes) don't select songs."),
    ])

    static let settingsDevices = CardHelp(title: "Devices", items: [
        ("Which MIDI", "PedalBeat responds to the MIDI that reaches the plugin. In Loopy Pro, AUM or a DAW, route your controller to PedalBeat; the PedalBeat app listens to every device."),
        ("Last Received", "The last message that arrived: shows what a pedal or key really sends."),
    ])

    static let settingsMIDIOut = CardHelp(title: "MIDI Out", items: [
        ("Drums and Bass", "Every drum hit (General MIDI notes) and the bass line go out on these channels, to play another drum plugin or your own bass synth. In the host, route PedalBeat's MIDI out to that instrument."),
        ("Mute Drum Sound", "Silences PedalBeat's drums and percussion but keeps their notes; the bass has its own Mute."),
        ("MIDI Clock Out", "Drives an app that follows it (Loopy Pro: PedalBeat as its clock source)."),
        ("Clock Also While Stopped", "The app gets a song's tempo as soon as you load the song; Start / Stop only with the pedal."),
        ("Kept", "These settings are kept with the project."),
    ])
}

/// PedalBeat Pro: owned, the trial's days, or the way to it; Restore Purchases (App Review asks for it in the app).
private struct ProSection: View {
    @ObservedObject var model: PedalViewModel
    /// Its own sheet: Settings is a sheet already, so the main view can't show one over it.
    @State private var showPro = false

    var body: some View {
        let pro = model.pro
        Section {
            HStack {
                Label("PedalBeat Pro", systemImage: "star.circle.fill").foregroundStyle(Theme.accent)
                Spacer()
                Text(pro.purchased ? "Owned" : pro.trialDaysLeft > 0 ? "Trial: \(pro.trialDaysLeft) days left" : "Free")
                    .foregroundStyle(Theme.dim)
            }
            if !pro.purchased {
                Button(pro.canStartTrial ? "Try Pro Free for 7 Days…" : "About Pro…") { pro.message = nil; showPro = true }
                Button("Restore Purchases") { Task { await pro.restore() } }
            }
        } footer: {
            Text("Pro adds your own MIDI songs, setlists, the Kit Editor, export and per-song settings. Playing, the plug-in in other apps and Follow my guitar (beta) are free.")
        }
        .sheet(isPresented: $showPro) { ProView(pro: model.pro, reason: .general) }
    }
}

/// Feedback by mail to pedalbeat@gerov.com. In another app a plug-in may not be allowed to open Mail: the address can
/// be copied, and the PedalBeat app has Feedback in its bottom bar.
private struct FeedbackSection: View {
    @Environment(\.openURL) private var openURL
    @State private var copied = false

    var body: some View {
        Section {
            HStack {
                Label("Feedback", systemImage: "envelope")
                Spacer()
                Button(Feedback.address) {
                    if let url = Feedback.mailURL(host: "Audio Unit") { openURL(url) }
                }
                .buttonStyle(.borderless)
            }
            Button(copied ? "Copied" : "Copy Address") {
                #if os(macOS)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(Feedback.address, forType: .string)
                #else
                UIPasteboard.general.string = Feedback.address
                #endif
                copied = true
            }
        } footer: {
            Text("Ideas, questions, bugs: write to \(Feedback.address). In the PedalBeat app, Feedback at the bottom opens a mail with the details that help.")
        }
    }
}
