import SwiftUI
import AVFoundation

/// The standalone app's mixer: PedalBeat's outputs (Drums, Percussion, Bass), audio inputs (as many as wanted), send
/// buses (as many as wanted) and Master, as channel strips side by side. Each strip: plugins, sends (added with +),
/// pan, mute / solo, a fader with its level. `HostModel` (app only, not the plug-in). docs/standalone-mixer.md.
struct MixerView: View {
    @ObservedObject var host: HostModel
    /// Back to PedalBeat.
    var onClose: () -> Void
    @State private var pickingSlot: String?
    @State private var addingInput = false
    @State private var showHelp = false
    /// The plugin & send rack's height, the same on every strip (so the faders line up); dragged at its handle.
    @AppStorage("host.mixer.rackHeight") private var rackHeight = MixerStyle.rackDefault
    /// The most the rack may take: what's left above the strips' fixed parts (header, pan, M/S, fader, dB).
    @State private var rackMax = 520.0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            toolbar
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 18) {
                    group("Drums", pedalBeat(["Main"] + SplitPart.drums.map(\.rawValue)), split: SplitPart.drums)
                    group("Percussion", pedalBeat(["Percussion"] + SplitPart.percussion.map(\.rawValue)),
                          split: SplitPart.percussion)
                    group("Bass", pedalBeat(["Bass"]))
                    if !host.mixer.audioInputs.isEmpty { group("Inputs", host.mixer.audioInputs) }
                    if !host.mixer.buses.isEmpty { group("Buses", host.mixer.buses) }
                    group("Master", host.mixer.ordered.filter(\.isMaster))
                }
                .padding(.bottom, 6)
                .frame(maxHeight: .infinity)
            }
            .scrollIndicators(.hidden)
            .onGeometryChange(for: Double.self) { $0.size.height } action: { h in
                rackMax = max(MixerStyle.rackMin, h - 430)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(MixerStyle.background)
        .preferredColorScheme(.dark)
        .onAppear { host.setMeters(true) }
        .onDisappear { host.setMeters(false) }
        .sheet(item: Binding(get: { host.editor }, set: { if $0 == nil { host.closeEditor() } })) { editor in
            PluginEditorView(editor: editor) { host.closeEditor() }
        }
        .sheet(item: Binding(get: { pickingSlot.map(SlotPick.init) }, set: { pickingSlot = $0?.id })) { pick in
            EffectPickerView(effects: host.availableEffects) { comp in
                host.setInsert(slot: pick.id, component: comp)
                pickingSlot = nil
            } onCancel: {
                pickingSlot = nil
            }
        }
        .sheet(isPresented: $addingInput) {
            AddInputView(host: host) { addingInput = false }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 14) {
            Button(action: onClose) {
                Label("Back", systemImage: "chevron.left")
                    .font(.headline)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color.white.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Back to PedalBeat")
            Text("Audio Mixer").font(.largeTitle.weight(.bold))
            HelpButton(isPresented: $showHelp) { MixerHelp() }
            Spacer()
            Menu {
                Button {
                    host.refreshDevices()
                    addingInput = true
                } label: { Label("Input…", systemImage: "mic") }
                Menu {
                    ForEach(BusTemplate.allCases) { t in
                        Button { host.addBus(t) } label: { Label(t.name, systemImage: t.symbol) }
                    }
                } label: { Label("Bus", systemImage: "arrow.triangle.branch") }
            } label: {
                Label("Add", systemImage: "plus")
                    .font(.headline)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Color.white.opacity(0.08), in: Capsule())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .accessibilityLabel("Add an input or a bus")
        }
    }

    /// PedalBeat's strips for these outputs, in the mixer's order.
    private func pedalBeat(_ names: [String]) -> [MixerChannel] {
        host.mixer.ordered.filter { $0.busName.map(names.contains) ?? false }
    }

    /// A group of strips under its title; `split`: the instruments its menu can split onto strips of their own.
    private func group(_ title: String, _ channels: [MixerChannel], split: [SplitPart] = []) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title.uppercased())
                    .font(.caption2.weight(.semibold)).tracking(1.2)
                    .foregroundStyle(.secondary)
                if !split.isEmpty { SplitMenu(host: host, parts: split, group: title) }
            }
            .frame(height: 22)
            .padding(.leading, 4)
            HStack(alignment: .top, spacing: 8) {
                ForEach(channels) { c in
                    StripView(host: host, channel: c,
                              slots: host.inserts.filter { $0.channel == c.id }.sorted { $0.position < $1.position },
                              level: host.levels[c.id] ?? 0,
                              rackHeight: $rackHeight, rackMax: rackMax,
                              pickSlot: { pickingSlot = $0 })
                }
            }
            .frame(maxHeight: .infinity)
        }
    }
}

enum MixerStyle {
    static let background = Color(red: 0.06, green: 0.065, blue: 0.075)
    static let card = Color(red: 0.11, green: 0.115, blue: 0.13)
    static let field = Color.white.opacity(0.06)
    static let accent = Color(red: 0.98, green: 0.62, blue: 0.22)
    static let rackDefault = 196.0
    static let rackMin = 90.0

    /// Each kind of strip has its colour (its top bar, its sends' and fader's tint).
    static func tint(_ c: MixerChannel) -> Color {
        switch c.kind {
        case .pedalBeat: accent
        case .audioInput: Color(red: 0.3, green: 0.75, blue: 0.85)
        case .bus: Color(red: 0.65, green: 0.5, blue: 0.95)
        case .master: Color(white: 0.92)
        }
    }
}

// MARK: - Strip

private struct StripView: View {
    @ObservedObject var host: HostModel
    let channel: MixerChannel
    let slots: [InsertSlot]
    let level: Float
    @Binding var rackHeight: Double
    let rackMax: Double
    var pickSlot: (String) -> Void
    @State private var dragFrom: Double?
    @State private var renaming = false
    @State private var newName = ""

    private var s: StripSettings { channel.settings }
    private var tint: Color { MixerStyle.tint(channel) }

    var body: some View {
        VStack(spacing: 12) {
            header
            // Plugins and sends in a rack of the same height on every strip, so all faders line up.
            ScrollView(.vertical) {
                VStack(spacing: 10) {
                    plugins
                    if channel.isSource { sends }
                }
            }
            .scrollIndicators(.never)
            .frame(height: min(max(rackHeight, MixerStyle.rackMin), rackMax), alignment: .top)
            rackHandle
            pan
            HStack(spacing: 6) {
                Pill(title: "M", on: s.mute, color: Color(red: 1, green: 0.35, blue: 0.35)) {
                    host.setStrip(channel.id) { $0.mute.toggle() }
                }
                .accessibilityLabel("Mute")
                if channel.isSource {
                    Pill(title: "S", on: s.solo, color: Color(red: 1, green: 0.85, blue: 0.3)) {
                        host.setStrip(channel.id) { $0.solo.toggle() }
                    }
                    .accessibilityLabel("Solo")
                }
            }
            HStack(alignment: .bottom, spacing: 6) {
                MixerFader(value: faderBinding, defaultValue: 0.7071, tint: tint)
                MixerLevelMeter(level: level)
            }
            .frame(minHeight: 170, maxHeight: .infinity)
            Text(s.dBText).font(.footnote.monospacedDigit().weight(.medium)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10).padding(.bottom, 10)
        .frame(width: 116)
        .background(MixerStyle.card, in: RoundedRectangle(cornerRadius: 14))
        .overlay(alignment: .top) {
            UnevenRoundedRectangle(topLeadingRadius: 14, topTrailingRadius: 14).fill(tint).frame(height: 4)
        }
        .opacity(host.mixer.isAudible(channel) ? 1 : 0.55)
        .alert("Rename", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("OK") { host.rename(channel.id, to: newName) }
            Button("Cancel", role: .cancel) {}
        }
    }

    /// Drag up or down to make the rack smaller or bigger on all strips; double-tap for the default height.
    private var rackHandle: some View {
        Capsule()
            .fill(Color.white.opacity(dragFrom == nil ? 0.18 : 0.45))
            .frame(width: 34, height: 4)
            .frame(maxWidth: .infinity, minHeight: 14)
            .contentShape(Rectangle())
            .padding(.vertical, -6)
            #if os(macOS)
            .onHover { inside in if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
            #endif
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { g in
                        let from = dragFrom ?? min(max(rackHeight, MixerStyle.rackMin), rackMax)
                        dragFrom = from
                        rackHeight = min(max(from + g.translation.height, MixerStyle.rackMin), rackMax)
                    }
                    .onEnded { _ in dragFrom = nil }
            )
            .onTapGesture(count: 2) { rackHeight = MixerStyle.rackDefault }
            .accessibilityElement()
            .accessibilityLabel("Plugin area height")
            .accessibilityValue("\(Int(rackHeight)) points")
            .accessibilityAdjustableAction { dir in
                let step = dir == .increment ? 40.0 : -40.0
                rackHeight = min(max(rackHeight + step, MixerStyle.rackMin), rackMax)
            }
            .help("Drag to resize the plugin and send area; double-click for the default")
    }

    private var faderBinding: Binding<Float> {
        Binding(get: { s.fader }, set: { v in host.setStrip(channel.id) { $0.fader = v } })
    }

    private var pan: some View {
        VStack(spacing: 2) {
            MiniSlider(value: Binding(get: { s.pan }, set: { v in host.setStrip(channel.id) { $0.pan = v } }),
                       range: -1...1, defaultValue: 0, tint: tint, centered: true)
            Text(panText).font(.system(size: 9, weight: .medium).monospacedDigit()).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pan \(panText)")
    }

    private var panText: String {
        abs(s.pan) < 0.02 ? "C" : (s.pan < 0 ? "L\(Int((-s.pan * 100).rounded()))" : "R\(Int((s.pan * 100).rounded()))")
    }

    // Name (a menu for inputs and buses) and what the strip plays.
    private var header: some View {
        VStack(spacing: 2) {
            if channel.isAudioInput || channel.isBus {
                Menu { headerMenu } label: {
                    HStack(spacing: 3) {
                        Text(channel.name).font(.headline).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                    }
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
            } else {
                Text(channel.name).font(.headline).lineLimit(1)
            }
            Text(channel.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.top, 14)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var headerMenu: some View {
        Button { newName = channel.name; renaming = true } label: { Label("Rename…", systemImage: "pencil") }
        if channel.isAudioInput {
            Picker(selection: Binding(get: { channel.inputChannels ?? InputChannels(first: 0, stereo: false) },
                                      set: { host.setInputChannels(channel.id, $0) })) {
                ForEach(InputChannels.choices(count: host.inputChannelCount), id: \.self) { Text($0.name).tag($0) }
            } label: { Label("Input", systemImage: "cable.connector") }
        }
        if channel.isBus {
            Picker(selection: Binding(get: { channel.delayNote }, set: { host.setDelayNote(channel.id, $0) })) {
                ForEach(DelayNote.allCases) { Text($0.name).tag($0) }
            } label: { Label("Delay time (Apple Delay)", systemImage: "metronome") }
        }
        Divider()
        Button(role: .destructive) {
            if channel.isBus { host.removeBus(channel.id) } else { host.removeInput(channel.id) }
        } label: { Label("Remove", systemImage: "trash") }
    }

    // The loaded plugins, then + while a slot is free.
    private var plugins: some View {
        VStack(spacing: 4) {
            ForEach(slots.filter { $0.component != nil }) { slot in
                PluginRow(slot: slot) {
                    host.openEditor(slot: slot.id)
                } onBypass: {
                    host.setBypassed(slot: slot.id, !slot.bypassed)
                } onReplace: {
                    pickSlot(slot.id)
                } onRemove: {
                    host.clearInsert(slot: slot.id)
                }
            }
            if let free = host.freeSlot(channel.id) {
                Button { pickSlot(free) } label: { AddLabel(title: "Plugin") }.buttonStyle(.plain)
            }
        }
    }

    // One row per send (its bus and level), then + with the buses not sent to yet.
    private var sends: some View {
        VStack(spacing: 6) {
            ForEach(channel.sends) { send in
                SendRow(host: host, source: channel.id, send: send)
            }
            Menu { addSendMenu } label: { AddLabel(title: "Send") }
                .menuStyle(.button)
                .buttonStyle(.plain)
        }
    }

    @ViewBuilder private var addSendMenu: some View {
        let free = host.mixer.buses.filter { channel.send(to: $0.id) == nil }
        ForEach(free) { b in Button(b.name) { host.addSend(from: channel.id, to: b.id) } }
        if !free.isEmpty { Divider() }
        Menu("New Bus") {
            ForEach(BusTemplate.allCases) { t in
                Button { host.addBus(t) } label: { Label(t.name, systemImage: t.symbol) }
            }
        }
    }
}

/// A send: its bus, a button to take it off the strip, its level as a bar.
private struct SendRow: View {
    @ObservedObject var host: HostModel
    let source: String
    let send: MixerSend

    var body: some View {
        let bus = host.mixer.channel(send.bus)
        VStack(spacing: 3) {
            HStack(spacing: 4) {
                Menu {
                    Button(role: .destructive) { host.removeSend(from: source, to: send.bus) } label: {
                        Label("Remove Send", systemImage: "minus.circle")
                    }
                } label: {
                    Text(bus?.name ?? "Bus").font(.caption.weight(.medium)).lineLimit(1)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                Spacer(minLength: 2)
                Text("\(Int((send.level * 100).rounded()))").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                Button {
                    host.removeSend(from: source, to: send.bus)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Remove this send")
                .accessibilityLabel("Remove send to \(bus?.name ?? "bus")")
            }
            MiniSlider(value: Binding(get: { send.level }, set: { host.setSend(from: source, to: send.bus, level: $0) }),
                       range: 0...1, defaultValue: 0.25,
                       tint: bus.map(MixerStyle.tint) ?? MixerStyle.accent, centered: false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Send to \(bus?.name ?? "bus")")
    }
}

// MARK: - Pieces

/// Above Drums and Percussion: which instruments get a strip of their own (ticked) instead of playing in the group.
private struct SplitMenu: View {
    @ObservedObject var host: HostModel
    let parts: [SplitPart]
    let group: String

    var body: some View {
        let count = parts.filter(host.mixer.isSplit).count
        Menu {
            Section("Own strip for") {
                ForEach(parts) { part in
                    Toggle(part.rawValue, isOn: Binding(get: { host.mixer.isSplit(part) },
                                                        set: { host.setSplit(part, $0) }))
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "rectangle.split.3x1").font(.caption2.weight(.semibold))
                Text(count == 0 ? "Split" : "Split · \(count)").font(.caption2.weight(.semibold))
            }
            .foregroundStyle(count == 0 ? Color.secondary : MixerStyle.accent)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(count == 0 ? MixerStyle.field : MixerStyle.accent.opacity(0.15), in: Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("Split \(group): own strips for single instruments")
    }
}

/// A loaded plugin: a green dot when on; its menu edits, bypasses, replaces or removes it; × takes it off the strip.
private struct PluginRow: View {
    let slot: InsertSlot
    var onEdit: () -> Void
    var onBypass: () -> Void
    var onReplace: () -> Void
    var onRemove: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            Menu {
                Button(action: onEdit) { Label("Edit…", systemImage: "slider.horizontal.3") }.disabled(!slot.loaded)
                Button(action: onBypass) { Label(slot.bypassed ? "Switch On" : "Bypass", systemImage: "power") }
                Button(action: onReplace) { Label("Replace…", systemImage: "arrow.left.arrow.right") }
                Divider()
                Button(role: .destructive, action: onRemove) { Label("Remove", systemImage: "trash") }
            } label: {
                HStack(spacing: 6) {
                    Circle().fill(slot.bypassed ? Color.secondary.opacity(0.6) : Color.green).frame(width: 6, height: 6)
                    Text(slot.name).font(.caption).lineLimit(1).foregroundStyle(slot.bypassed ? .secondary : .primary)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 8).frame(height: 26)
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
                    .background(Color.white.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 5)
            .help("Remove this plugin")
            .accessibilityLabel("Remove \(slot.name)")
        }
        .background(MixerStyle.field, in: RoundedRectangle(cornerRadius: 7))
        .help(slot.manufacturer.isEmpty ? slot.name : "\(slot.name) · \(slot.manufacturer)")
    }
}

private struct AddLabel: View {
    let title: String
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "plus").font(.caption2.weight(.bold))
            Text(title).font(.caption)
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, minHeight: 26)
        .overlay(RoundedRectangle(cornerRadius: 7)
            .strokeBorder(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
        .contentShape(Rectangle())
    }
}

/// A thin horizontal slider: drag along it, double-tap for its default. `centered`: filled from the middle (pan).
private struct MiniSlider: View {
    @Binding var value: Float
    let range: ClosedRange<Float>
    let defaultValue: Float
    let tint: Color
    let centered: Bool

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            let f = CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound))
            let mid: CGFloat = centered ? 0.5 : 0
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.1)).frame(height: 4)
                Capsule().fill(tint).frame(width: abs(f - mid) * w, height: 4).offset(x: min(f, mid) * w)
                Circle().fill(Color.white).frame(width: 12, height: 12)
                    .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                    .offset(x: f * w - 6)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                let p = Float(min(max(d.location.x / max(w, 1), 0), 1))
                value = range.lowerBound + p * (range.upperBound - range.lowerBound)
            })
            .onTapGesture(count: 2) { value = defaultValue }
        }
        .frame(height: 16)
        .accessibilityElement()
        .accessibilityValue("\(Int((value * 100).rounded()))")
        .accessibilityAdjustableAction { dir in
            let step = (range.upperBound - range.lowerBound) / 20
            value = min(max(value + (dir == .increment ? step : -step), range.lowerBound), range.upperBound)
        }
    }
}

/// A vertical fader (0…1): drag the cap, double-tap for 0 dB.
private struct MixerFader: View {
    @Binding var value: Float
    let defaultValue: Float
    let tint: Color

    var body: some View {
        GeometryReader { g in
            let h = g.size.height - 24
            let y = h * CGFloat(1 - value)
            ZStack(alignment: .top) {
                Capsule().fill(Color.black.opacity(0.55)).frame(width: 5).padding(.vertical, 12)
                Capsule().fill(tint.opacity(0.85)).frame(width: 5, height: max(h - y, 0)).offset(y: 12 + y)
                // 0 dB.
                Rectangle().fill(Color.white.opacity(0.35)).frame(width: 14, height: 1)
                    .offset(y: 12 + h * CGFloat(1 - defaultValue))
                RoundedRectangle(cornerRadius: 6)
                    .fill(LinearGradient(colors: [Color(white: 0.95), Color(white: 0.72)], startPoint: .top, endPoint: .bottom))
                    .overlay(Rectangle().fill(Color.black.opacity(0.55)).frame(height: 1.5))
                    .frame(width: 34, height: 24)
                    .shadow(color: .black.opacity(0.5), radius: 3, y: 2)
                    .offset(y: y)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                value = Float(min(max(1 - (d.location.y - 12) / h, 0), 1))
            })
            .onTapGesture(count: 2) { value = defaultValue }
        }
        .frame(width: 44)
        .accessibilityElement()
        .accessibilityLabel("Fader")
        .accessibilityAdjustableAction { dir in value = min(max(value + (dir == .increment ? 0.03 : -0.03), 0), 1) }
    }
}

/// A strip's level after its fader, −48…0 dB on a fixed scale (green to −12 dB, yellow to −3 dB, red above).
private struct MixerLevelMeter: View {
    let level: Float
    var body: some View {
        GeometryReader { g in
            let db = level > 0.00001 ? 20 * log10(level) : -100
            let f = CGFloat(min(max((db + 48) / 48, 0), 1))
            ZStack(alignment: .bottom) {
                Capsule().fill(Color.black.opacity(0.55))
                LinearGradient(stops: [.init(color: .green, location: 0), .init(color: .green, location: 0.72),
                                       .init(color: .yellow, location: 0.8), .init(color: .red, location: 0.95)],
                               startPoint: .bottom, endPoint: .top)
                    .mask(alignment: .bottom) { Rectangle().frame(height: g.size.height * f) }
                    .clipShape(Capsule())
            }
        }
        .frame(width: 6)
        .padding(.vertical, 12)
        .animation(.linear(duration: 0.08), value: level)
    }
}

private struct Pill: View {
    let title: String
    let on: Bool
    let color: Color
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.footnote.weight(.bold))
                .frame(width: 34, height: 24)
                .foregroundStyle(on ? Color.black : Color.secondary)
                .background(on ? color : MixerStyle.field, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
    }
}

/// A "?" that shows its explanation on tap.
struct HelpButton<Content: View>: View {
    @Binding var isPresented: Bool
    @ViewBuilder var content: () -> Content
    var body: some View {
        Button { isPresented = true } label: {
            Image(systemName: "questionmark.circle").font(.title3).foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Help")
        .popover(isPresented: $isPresented) {
            ScrollView { content().padding(18) }
                .frame(idealWidth: 380, maxWidth: 420, idealHeight: 420)
                .presentationCompactAdaptation(.popover)
        }
    }
}

private struct MixerHelp: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Mixer").font(.headline)
            item("PedalBeat", "Drums (the kit), Percussion (tambourine, clap, shaker, maracas) and Bass are PedalBeat's outputs, each on its own strip.")
            item("Split", "Split above Drums gives the kick or the snare a strip of its own (its own plugins, e.g. a compressor), above Percussion the shaker, tambourine, clap or maracas. The rest stays in the group's strip. Untick to put it back.")
            item("Inputs", "Add › Input makes a strip for an interface channel: your guitar, vocals, another instrument. Pick the interface under Audio…. Its name menu renames it, changes its channel or removes it.")
            item("Buses", "Add › Bus makes a send bus: a reverb (Apple's), a delay (Apple's, its time following the song's tempo) or an empty one for your own plugins. As many as you like.")
            item("Sends", "On a strip, + Send sends it to a bus; drag the bar for how much. The send comes after the fader. × or the bus name removes the send.")
            item("Plugin area", "Drag the small bar under the plugins and sends up or down to make that area smaller or bigger on all strips (the faders get the rest). Double-tap it for the default height.")
            item("Plugins", "+ Plugin loads any AU / AUv3 effect into the strip; tap a plugin to edit, bypass, replace or remove it. × takes it off the strip.")
            item("Fader and pan", "Drag; double-tap for 0 dB or the middle. M mutes a strip, S solos it (buses and Master stay heard).")
            item("Only here", "This mixer is the PedalBeat app's. In a DAW, AUM or Loopy Pro, PedalBeat's outputs go to the host's mixer.")
        }
    }
    private func item(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(text).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A new audio input strip: its name and interface channel(s).
private struct AddInputView: View {
    @ObservedObject var host: HostModel
    var onDone: () -> Void
    @State private var name = "Guitar"
    @State private var channels = InputChannels(first: 0, stereo: false)
    @State private var showHelp = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Add Input").font(.title2.weight(.bold))
                HelpButton(isPresented: $showHelp) {
                    Text("The strip plays what comes in on that interface channel, through the mixer with its own plugins and sends.\n\nAll inputs and the Side Chain share one interface: choosing another one here changes it for them too. Follow my guitar listens to the Side Chain channel set under Audio…, whether or not it also has a strip here.")
                        .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
            Form {
                TextField("Name", text: $name)
                InputInterfacePicker(host: host)
                Picker("Input", selection: $channels) {
                    ForEach(InputChannels.choices(count: host.inputChannelCount), id: \.self) { Text($0.name).tag($0) }
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Cancel", role: .cancel, action: onDone)
                Spacer()
                Button("Add") {
                    host.addInput(name: name.isEmpty ? "Input" : name, channels: channels)
                    onDone()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        #if os(macOS)
        .frame(width: 440)
        #endif
        .preferredColorScheme(.dark)
        .task { host.refreshDevices() }
        // Another interface can have fewer channels.
        .onChange(of: host.inputChannelCount) { _, count in
            if !InputChannels.choices(count: count).contains(channels) { channels = InputChannels(first: 0, stereo: false) }
        }
    }
}

struct SlotPick: Identifiable {
    let id: String
}
