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
    @State private var showPlugins = false
    @State private var showAudio = false

    var body: some View {
        VStack(spacing: 0) {
            if let vc = host.viewController {
                AUViewRepresentable(viewController: vc)
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(host.message).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack {
                Image(systemName: "pianokeys")
                Text(host.midiSources.isEmpty ? "No MIDI inputs" : "MIDI in: " + host.midiSources.joined(separator: ", "))
                    .lineLimit(1)
                Spacer()
                Button {
                    host.refreshDevices()
                    showAudio = true
                } label: {
                    Label(host.audio.inputChannels.map { "Side Chain: \($0.name)" } ?? "Audio…",
                          systemImage: "waveform")
                }
                .buttonStyle(.borderless)
                .help("Audio interface and the Side Chain input for Bass Follow")
                Button {
                    host.refreshEffectList()
                    showPlugins = true
                } label: {
                    Label("Plugins…", systemImage: "cable.connector")
                }
                .buttonStyle(.borderless)
                Text("In a DAW: PedalBeat's outputs for plugins per channel")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12).padding(.vertical, 6)
        }
        .background(Color(red: 0.07, green: 0.075, blue: 0.085))
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showPlugins) {
            PluginInsertsView(host: host)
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

struct PluginInsertsView: View {
    @ObservedObject var host: HostModel
    @Environment(\.dismiss) private var dismiss
    @State private var pickingSlot: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Plugins").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Text("AU / AUv3 effects on PedalBeat's channels, in this app. Drums, Percussion and Bass are PedalBeat's three outputs (Percussion and Bass on Own in the Mix Song mixer); Master gets everything after the channels. Edit opens the plugin; the plugins and their settings are kept. In a DAW, use PedalBeat's outputs (Main, Percussion, Bass) and put plugins on their channels there.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(HostChannel.allCases) { channel in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(channel.name).font(.headline)
                                Text(channel.detail).font(.caption).foregroundStyle(.secondary)
                            }
                            ForEach(host.inserts.filter { $0.channel == channel }) { slot in
                                InsertSlotRow(slot: slot) {
                                    pickingSlot = slot.id
                                } onEdit: {
                                    host.openEditor(slot: slot.id)
                                } onBypass: {
                                    host.setBypassed(slot: slot.id, !slot.bypassed)
                                } onClear: {
                                    host.clearInsert(slot: slot.id)
                                }
                            }
                        }
                        .padding(10)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
        .padding(20)
        #if os(macOS)
        .frame(width: 600, height: 640)
        #endif
        .sheet(item: Binding(get: { host.editor }, set: { if $0 == nil { host.closeEditor() } })) { editor in
            PluginEditorView(editor: editor) { host.closeEditor() }
        }
        .sheet(item: Binding(
            get: { pickingSlot.map { SlotPick($0) } },
            set: { pickingSlot = $0?.id }
        )) { pick in
            EffectPickerView(effects: host.availableEffects) { comp in
                host.setInsert(slot: pick.id, component: comp)
                pickingSlot = nil
            } onCancel: {
                pickingSlot = nil
            }
        }
    }
}

/// The standalone app's audio: interfaces (macOS), the Side Chain input for Bass Follow, monitoring.
struct AudioSettingsView: View {
    @ObservedObject var host: HostModel
    @Environment(\.dismiss) private var dismiss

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
                    #if os(macOS)
                    Picker("Interface", selection: binding(\.inputDevice)) {
                        Text("System Default").tag(String?.none)
                        ForEach(host.audioDevices.filter { $0.inputs > 0 }) { d in
                            Text("\(d.name) (\(d.inputs) in)").tag(String?.some(d.uid))
                        }
                    }
                    #else
                    LabeledContent("Interface", value: host.inputName)
                    #endif
                    Picker("Channel", selection: binding(\.inputChannels)) {
                        Text("Off").tag(InputChannels?.none)
                        ForEach(InputChannels.choices(count: host.inputChannelCount), id: \.self) { c in
                            Text(c.name).tag(InputChannels?.some(c))
                        }
                    }
                    .disabled(!host.sideChainAvailable)
                    Toggle("Monitor: hear the input through PedalBeat", isOn: binding(\.monitor))
                        .disabled(host.audio.inputChannels == nil)
                    LabeledContent("Level") {
                        InputLevelBar(level: host.inputLevel)
                            .frame(width: 160, height: 8)
                    }
                    .opacity(host.audio.inputChannels == nil ? 0.4 : 1)
                } header: {
                    Text("Side Chain (Bass Follow)")
                } footer: {
                    Text("Plug your guitar or bass into the interface and choose its channel: Bass Follow hears it like a DAW's Side Chain (GTR · SC on PedalBeat's display). Turn Monitor on only if the interface doesn't monitor the input itself; monitoring through the computer adds latency.")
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

private struct InsertSlotRow: View {
    let slot: InsertSlot
    var onChoose: () -> Void
    var onEdit: () -> Void
    var onBypass: () -> Void
    var onClear: () -> Void

    var body: some View {
        HStack {
            Text("Insert \(slot.position + 1)")
                .foregroundStyle(.secondary)
                .frame(width: 60, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(slot.name)
                if !slot.manufacturer.isEmpty {
                    Text(slot.manufacturer).font(.caption).foregroundStyle(.secondary)
                }
            }
            .opacity(slot.bypassed ? 0.5 : 1)
            Spacer()
            if slot.component != nil {
                Button(action: onBypass) {
                    Image(systemName: "power")
                        .foregroundStyle(slot.bypassed ? Color.secondary : Color.green)
                }
                .buttonStyle(.borderless)
                .help(slot.bypassed ? "Bypassed: click to switch the plugin on" : "On: click to bypass the plugin")
                Button("Edit", action: onEdit)
                    .disabled(!slot.loaded)
            }
            Button("Choose…", action: onChoose)
            Button("Clear", role: .destructive, action: onClear)
                .disabled(slot.component == nil)
        }
    }
}

/// A plugin's editor: its own view in a sheet.
private struct PluginEditorView: View {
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

private struct SlotPick: Identifiable {
    let id: Int
    init(_ id: Int) { self.id = id }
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
