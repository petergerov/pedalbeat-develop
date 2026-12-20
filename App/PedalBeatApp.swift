import SwiftUI
import CoreAudioKit
import AVFoundation

@main
struct PedalBeatApp: App {
    @StateObject private var host = HostModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView(host: host)
                .onAppear { host.load() }
                #if os(macOS)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    host.saveInserts()
                }
                #endif
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { host.saveInserts() }
        }
        #if os(macOS)
        .defaultSize(width: 1000, height: 720)
        #endif
    }
}

struct ContentView: View {
    @ObservedObject var host: HostModel
    @State private var showAudio = false

    /// MIDI in, Audio…, Audio Mixer, Feedback: with their names, or as icons.
    private func bottomBar(labels: Bool) -> some View {
        HStack {
            Image(systemName: "pianokeys")
            Text(host.midiSources.isEmpty ? (labels ? "No MIDI inputs" : "No MIDI") : "MIDI in: " + host.midiSources.joined(separator: ", "))
                .lineLimit(1)
            Spacer(minLength: 8)
            Group {
                Button {
                    host.refreshDevices()
                    showAudio = true
                } label: {
                    Label(host.audio.inputChannels.map { "Side Chain: \($0.name)" } ?? "Audio…",
                          systemImage: "waveform")
                }
                .buttonStyle(.borderless)
                .help("Audio interface and the Side Chain input for Follow my guitar")
                .fixedSize()
                Button {
                    host.openMixer()
                } label: {
                    Label("Audio Mixer", systemImage: "slider.horizontal.below.square.and.square.filled")
                }
                .buttonStyle(.borderless)
                .help("Drums, Percussion, Bass and your audio inputs, with plugins, Reverb and Delay")
                .fixedSize()
                FeedbackButton().fixedSize()
            }
            .labelStyle(DynamicLabel(text: labels))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let vc = host.viewController {
                // The audio mixer takes PedalBeat's place in the window (Back returns); PedalBeat's view stays loaded.
                ZStack {
                    AUViewRepresentable(viewController: vc)
                        .opacity(host.showMixer ? 0 : 1)
                        .allowsHitTesting(!host.showMixer)
                    if host.showMixer {
                        MixerView(host: host) { host.showMixer = false }
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: host.showMixer)
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(host.message).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            // Narrow (an iPhone): the buttons as icons, so the row fits.
            ViewThatFits(in: .horizontal) {
                bottomBar(labels: true)
                bottomBar(labels: false)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12).padding(.vertical, 6)
        }
        .background(Color(red: 0.07, green: 0.075, blue: 0.085))
        .preferredColorScheme(.dark)
        .task {
            // PEDALBEAT_OPEN_MIXER=1 (environment) opens the mixer after launch, to look at it in tests.
            guard ProcessInfo.processInfo.environment["PEDALBEAT_OPEN_MIXER"] != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            host.openMixer()
            host.sendPedal(note: 0)   // and play, so the meters move
            // PEDALBEAT_TEST_SPLIT=1 splits the kick and the snare off the drums.
            if ProcessInfo.processInfo.environment["PEDALBEAT_TEST_SPLIT"] != nil {
                host.setSplit(.kick, true)
                host.setSplit(.snare, true)
            }
            // PEDALBEAT_TEST_INPUT=1 also adds an input strip on In 1 (the microphone in the simulator).
            if ProcessInfo.processInfo.environment["PEDALBEAT_TEST_INPUT"] != nil, host.mixer.audioInputs.isEmpty {
                host.addInput(name: "Guitar", channels: InputChannels(first: 0, stereo: false))
            }
        }
        .sheet(isPresented: $showAudio) {
            AudioSettingsView(host: host)
        }
        .alert("Audio", isPresented: Binding(
            get: { host.audioError != nil && !showAudio },
            set: { if !$0 { host.audioError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(host.audioError ?? "")
        }
        .alert("Plugin", isPresented: Binding(
            get: { host.pluginError != nil },
            set: { if !$0 { host.pluginError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(host.pluginError ?? "")
        }
    }
}

/// The standalone app's audio: interfaces (macOS) and the Side Chain input for Bass Follow. Inputs to hear are
/// strips in the mixer.
struct AudioSettingsView: View {
    @ObservedObject var host: HostModel
    @Environment(\.dismiss) private var dismiss
    @State private var showSideChainHelp = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Audio").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Form {
                #if os(macOS)
                Section("Output") {
                    Picker("Interface", selection: binding(\.outputDevice)) {
                        Text("System Default").tag(String?.none)
                        ForEach(host.audioDevices.filter { $0.outputs > 0 }) { d in
                            Text(d.name).tag(String?.some(d.uid))
                        }
                    }
                }
                #endif
                Section {
                    InputInterfacePicker(host: host)
                    Picker("Channel", selection: binding(\.inputChannels)) {
                        Text("Off").tag(InputChannels?.none)
                        ForEach(InputChannels.choices(count: host.inputChannelCount), id: \.self) { c in
                            Text(c.name).tag(InputChannels?.some(c))
                        }
                    }
                    .disabled(!host.sideChainAvailable)
                    LabeledContent("Level") {
                        InputLevelBar(level: host.inputLevel)
                            .frame(width: 160, height: 8)
                    }
                    .opacity(host.audio.inputChannels == nil ? 0.4 : 1)
                } header: {
                    HStack {
                        Text("Side Chain (Follow my guitar)")
                        Spacer()
                        HelpButton(isPresented: $showSideChainHelp) {
                            Text("Plug your guitar or bass into the interface and choose its channel: Follow my guitar hears it like a DAW's Side Chain (GTR · SC on PedalBeat's display).\n\nTo hear it (or vocals, another instrument) through PedalBeat, add an input strip in the Audio Mixer; leave that out if the interface monitors the input itself, since monitoring through the computer adds latency.\n\nThe interface is the same for the Side Chain and all input strips.")
                                .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        }
                        .textCase(nil)
                    }
                }
                if !host.sideChainAvailable {
                    Text("The Side Chain input couldn't be set up in this app, so PedalBeat runs without it.")
                        .foregroundStyle(.orange).font(.caption)
                }
                if let error = host.audioError {
                    Text(error).foregroundStyle(.orange).font(.caption)
                }
            }
            .formStyle(.grouped)
        }
        .padding(20)
        #if os(macOS)
        .frame(width: 520, height: 520)
        #endif
        .task {
            host.refreshDevices()
            host.startInputMeter()
        }
        .onDisappear { host.stopInputMeter() }
    }

    private func binding<T>(_ path: WritableKeyPath<AudioSettings, T>) -> Binding<T> {
        Binding(get: { host.audio[keyPath: path] },
                set: { value in
                    var a = host.audio
                    a[keyPath: path] = value
                    host.setAudio(a)
                })
    }
}

private struct InputLevelBar: View {
    let level: Float
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule().fill(level > 0.95 ? Color.red : Color.green)
                    .frame(width: g.size.width * CGFloat(min(1, sqrt(max(0, level)))))
            }
        }
    }
}

/// A plugin's editor: its own view in a sheet.
struct PluginEditorView: View {
    let editor: PluginEditor
    var onDone: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(editor.title).font(.headline)
                Spacer()
                Button("Done", action: onDone).keyboardShortcut(.defaultAction)
            }
            .padding(12)
            #if os(macOS)
            AUViewRepresentable(viewController: editor.viewController)
                .frame(minWidth: size.width, minHeight: size.height)
            #else
            AUViewRepresentable(viewController: editor.viewController)
            #endif
        }
    }

    private var size: CGSize {
        let s = editor.viewController.preferredContentSize
        return CGSize(width: s.width > 50 ? s.width : 560, height: s.height > 50 ? s.height : 380)
    }
}

struct EffectPickerView: View {
    let effects: [AVAudioUnitComponent]
    var onPick: (AVAudioUnitComponent) -> Void
    var onCancel: () -> Void
    @State private var filter = ""

    private var filtered: [AVAudioUnitComponent] {
        let q = filter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return effects }
        return effects.filter {
            $0.name.lowercased().contains(q) || $0.manufacturerName.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Choose Effect").font(.headline)
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
            }
            TextField("Filter…", text: $filter)
                .textFieldStyle(.roundedBorder)
            List(Array(filtered.enumerated()), id: \.offset) { _, c in
                Button {
                    onPick(c)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.name)
                        Text(c.manufacturerName).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        #if os(macOS)
        .frame(width: 420, height: 480)
        #endif
    }
}

#if os(macOS)
struct AUViewRepresentable: NSViewControllerRepresentable {
    let viewController: HostViewController
    func makeNSViewController(context: Context) -> HostViewController { viewController }
    func updateNSViewController(_ vc: HostViewController, context: Context) {}
}
#else
struct AUViewRepresentable: UIViewControllerRepresentable {
    let viewController: HostViewController
    func makeUIViewController(context: Context) -> HostViewController { viewController }
    func updateUIViewController(_ vc: HostViewController, context: Context) {}
}
#endif

/// The interface the audio input comes from: one for the Side Chain and every input strip (AVAudioEngine has one
/// input). On a Mac the interfaces with inputs; on iOS the inputs iOS offers (built-in, USB interface, headset …).
struct InputInterfacePicker: View {
    @ObservedObject var host: HostModel

    var body: some View {
        let choices = host.inputInterfaces
        if choices.isEmpty {
            LabeledContent("Interface", value: host.inputName)
        } else {
            Picker("Interface", selection: Binding(get: { host.audio.inputDevice }, set: { host.setInputInterface($0) })) {
                Text("System Default").tag(String?.none)
                ForEach(choices) { Text($0.name).tag(String?.some($0.id)) }
            }
        }
    }
}

/// A label with its title, or its icon alone (the bottom bar on an iPhone).
private struct DynamicLabel: LabelStyle {
    let text: Bool
    func makeBody(configuration: Configuration) -> some View {
        if text { Label(configuration) } else { configuration.icon }
    }
}
