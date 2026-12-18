import SwiftUI
import UniformTypeIdentifiers

// MARK: - Model

/// Editing a sampled drum kit (Kit Editor): per instrument where its sound comes from (this kit, another kit, an own
/// audio file, off), its level, pan and tuning. Every change plays at once (a preview kit in memory); Save as New Kit
/// writes it as a kit of the user's own. The kit it started from stays as it is.
@MainActor
final class KitEditor: ObservableObject, Identifiable {
    let id = UUID()
    @Published var draft: KitDraft {
        didSet { if draft != oldValue { schedulePreview() } }
    }
    /// Listening aids, not saved: muted instruments and soloed ones (while any is soloed, only those play).
    @Published var muted: Set<Drum> = [] {
        didSet { if muted != oldValue { schedulePreview() } }
    }
    @Published var soloed: Set<Drum> = [] {
        didSet { if soloed != oldValue { schedulePreview() } }
    }
    @Published private(set) var saving = false
    /// The preview is being built (a kit with many samples takes a moment the first time).
    @Published private(set) var building = false
    @Published var problem: String?

    /// The kit to come back to when leaving without saving (`KitManager` index).
    let returnIndex: Int
    /// The draft as it started: changed when `draft` differs from it.
    let original: KitDraft
    /// A kit made here before (`user.…`): Save writes over it. The others (built in, downloaded, imported) stay as
    /// they are; only Save as New Kit.
    let isOwnKit: Bool
    /// The sampled drum kits an instrument can come from, with the instruments each has.
    let sourceKits: [(id: String, name: String, drums: [Drum])]
    private let urls: [String: URL]
    private let au: PedalBeatAudioUnit
    private let cache = KitAudioCache()
    private var previewTask: Task<Void, Never>?

    init(base: KitManager.Installed, returnIndex: Int, au: PedalBeatAudioUnit, kits: [KitManager.Installed]) {
        draft = KitDraft(base: base.manifest)
        original = KitDraft(base: base.manifest)
        isOwnKit = base.isOwnKit
        self.returnIndex = returnIndex
        self.au = au
        let drumKits = kits.filter { $0.manifest.isDrumKit }
        sourceKits = drumKits.map { k in (k.id, k.name, Drum.allCases.filter { k.manifest.drums[$0.key] != nil }) }
        urls = Dictionary(drumKits.map { ($0.id, $0.url) }, uniquingKeysWith: { a, _ in a })
        schedulePreview()
    }

    var baseName: String { draft.base.name }

    var hasChanges: Bool { draft != original }

    func name(ofKit id: String) -> String { sourceKits.first { $0.id == id }?.name ?? id }

    /// Plays one instrument (with the preview kit once it is built).
    func audition(_ drum: Drum) { au.engine.audition(drum) }

    /// Heard in the preview: not muted, and soloed when any instrument is.
    func isAudible(_ drum: Drum) -> Bool { !muted.contains(drum) && (soloed.isEmpty || soloed.contains(drum)) }

    func toggleMute(_ drum: Drum) { if muted.contains(drum) { muted.remove(drum) } else { muted.insert(drum) } }
    func toggleSolo(_ drum: Drum) { if soloed.contains(drum) { soloed.remove(drum) } else { soloed.insert(drum) } }

    /// The draft as heard: muted or not soloed instruments at level 0 (not off: then the synthesized
    /// fallback would play them).
    private var previewDraft: KitDraft {
        var d = draft
        for drum in Drum.allCases where !isAudible(drum) { d.voices[drum.key]?.volume = 0 }
        return d
    }

    /// The draft as a kit in memory, played in place of the selected kit (shortly after the last change).
    private func schedulePreview() {
        previewTask?.cancel()
        let draft = previewDraft, urls = self.urls, cache = self.cache
        previewTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let self else { return }
            self.building = true
            let result = await Task.detached(priority: .userInitiated) { () -> Result<LoadedSampleKit, Error> in
                Result {
                    let (m, audio) = try KitComposer.compose(draft, id: "pedalbeat.kit-editor.preview", cache: cache) { urls[$0] }
                    return try LoadedSampleKit(manifest: m, audio: audio)
                }
            }.value
            guard !Task.isCancelled else { return }
            self.building = false
            switch result {
            case .success(let kit): self.au.kits.previewDrumKit(kit); self.problem = nil
            case .failure(let error): self.problem = error.localizedDescription
            }
        }
    }

    /// Writes the draft as a new kit of the user's own; returns its index (nil: failed, `problem` says why).
    func save(as name: String) async -> Int? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.name = clean.isEmpty ? "\(baseName) (own)" : clean
        let slug = String(draft.name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" })
        return await write(id: "user.\(slug).\(UUID().uuidString.prefix(6).lowercased())")
    }

    /// Writes the changes over the own kit it started from (same id and name); returns its index.
    func save() async -> Int? {
        guard isOwnKit else { return nil }
        return await write(id: draft.base.id)
    }

    private func write(id kitID: String) async -> Int? {
        saving = true
        defer { saving = false }
        let draft = self.draft, urls = self.urls, cache = self.cache, kits = au.kits
        let result = await Task.detached(priority: .userInitiated) { () -> Result<Int, Error> in
            Result {
                let (m, audio) = try KitComposer.compose(draft, id: kitID, cache: cache) { urls[$0] }
                return try kits.saveKit(manifest: m, audio: audio)
            }
        }.value
        switch result {
        case .success(let index): return index
        case .failure(let error): problem = error.localizedDescription; return nil
        }
    }

    /// Keeps a picked audio file with PedalBeat (the kit is built from it again on every change and on saving).
    static func keep(_ picked: URL) throws -> URL {
        let scoped = picked.startAccessingSecurityScopedResource()
        defer { if scoped { picked.stopAccessingSecurityScopedResource() } }
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PedalBeat/Samples", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent("\(UUID().uuidString.prefix(8))-\(picked.lastPathComponent)")
        try FileManager.default.copyItem(at: picked, to: dest)
        return dest
    }
}

// MARK: - View

/// The Kit Editor in PedalBeat's window (like Mix Song): a strip per instrument, Back to leave without saving.
struct KitEditorView: View {
    @ObservedObject var editor: KitEditor
    @ObservedObject var model: PedalViewModel
    @State private var pickingFor: Drum?
    @State private var naming = false
    @State private var newName = ""
    @State private var confirmDiscard = false
    /// The faders take the height there is.
    @State private var faderHeight: CGFloat = 170
    /// Displayed meter levels: slow attack and release, so the bars move like analog meters.
    @State private var meters = KitMeterSmoother()

    var body: some View {
        VStack(spacing: 0) {
            header
            TimelineView(.periodic(from: .now, by: 1.0 / 30.0)) { timeline in
                let levels = meters.sample(now: timeline.date, engine: model.engine)
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(Drum.allCases, id: \.rawValue) { drum in
                            KitVoiceStrip(drum: drum, editor: editor, faderHeight: faderHeight,
                                          level: levels[drum.rawValue]) { pickingFor = drum }
                        }
                    }
                    .padding(12)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                // Name, play, sound, tune, pan, the dB line and the padding take ~300 pt.
                faderHeight = min(max(h - 310, 120), 420)
            }
            .background(Theme.bg)
        }
        .background(Theme.bg)
        .fileImporter(isPresented: Binding(get: { pickingFor != nil }, set: { if !$0 { pickingFor = nil } }),
                      allowedContentTypes: [.audio]) { result in
            guard let drum = pickingFor else { return }
            pickingFor = nil
            switch result {
            case .success(let url):
                do {
                    let kept = try KitEditor.keep(url)
                    var v = editor.draft.voice(drum)
                    v.source = .sample(url: kept, name: url.lastPathComponent)
                    v.volume = 1; v.pitch = 0
                    editor.draft.voices[drum.key] = v
                } catch {
                    editor.problem = "\(url.lastPathComponent): \(error.localizedDescription)"
                }
            case .failure(let error):
                editor.problem = error.localizedDescription
            }
        }
        .confirmationDialog("Discard your changes to \(editor.baseName)?", isPresented: $confirmDiscard,
                            titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive) { model.closeKitEditor() }
            Button("Keep Editing", role: .cancel) {}
        }
        .alert("Save as New Kit", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Save") {
                let name = newName
                Task {
                    if let index = await editor.save(as: name) { model.finishKitEditor(selecting: index) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A new kit in the Kit menu. \(editor.baseName) stays as it is.")
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button { if editor.hasChanges { confirmDiscard = true } else { model.closeKitEditor() } } label: {
                Label("Back", systemImage: "chevron.left")
                    .font(.headline)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Color.white.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help("Back without saving (asks when something changed): the kit you had plays again")
            .accessibilityLabel("Back without saving")
            Text("Edit Kit").font(.title2.bold())
            Text(editor.baseName).font(.title3).foregroundStyle(Theme.dim).lineLimit(1)
            CardHelpButton(topic: "Edit Kit") { CardHelpText(help: .kitEditor) }
            if editor.building { ProgressView().controlSize(.small) }
            if let problem = editor.problem {
                Text(problem).font(.caption).foregroundStyle(.orange).lineLimit(2)
            }
            Spacer()
            if editor.saving { ProgressView().controlSize(.small) }
            if editor.isOwnKit {
                // An own kit: Save writes over it.
                Button("Save") {
                    Task { if let index = await editor.save() { model.finishKitEditor(selecting: index) } }
                }
                .buttonStyle(PanelButtonStyle(highlight: true))
                .keyboardShortcut("s", modifiers: .command)
                .disabled(editor.saving || !editor.hasChanges)
                .help("Saves the changes to \(editor.baseName)")
            }
            Button("Save as New Kit…") {
                newName = editor.isOwnKit ? "\(editor.baseName) 2"
                    : (editor.draft.name == editor.baseName ? "\(editor.baseName) (own)" : editor.draft.name)
                naming = true
            }
            .buttonStyle(PanelButtonStyle(highlight: !editor.isOwnKit))
            .disabled(editor.saving)
            .help("A new kit under another name; \(editor.baseName) stays as it is")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(Theme.panel)
    }
}

/// Kit-editor meters: slow rise (~180 ms) and fall (~550 ms), height on a −48…0 dB scale.
private final class KitMeterSmoother {
    private var linear = Array(repeating: Float(0), count: Drum.count)
    private var shown = Array(repeating: 0.0, count: Drum.count)
    private var last: Date?

    func sample(now: Date, engine: DrumEngine) -> [Double] {
        // TimelineView can ask twice for the same tick: keep that sample.
        if last == now { return shown }
        let dt = Float(min(max(last.map { now.timeIntervalSince($0) } ?? 1.0 / 30.0, 1.0 / 120.0), 0.1))
        last = now
        let rise = 1 - exp(-dt / 0.18)
        let fall = 1 - exp(-dt / 0.55)
        for drum in Drum.allCases {
            let i = drum.rawValue
            let target = engine.channelLevel(drum)
            let a = target > linear[i] ? rise : fall
            linear[i] += (target - linear[i]) * a
            if linear[i] < 0.002 { linear[i] = 0 }
            shown[i] = height(linear[i])
        }
        return shown
    }

    private func height(_ peak: Float) -> Double {
        guard peak > 0.0005 else { return 0 }
        let db = 20 * log10(Double(peak))
        return min(max((db + 48) / 48, 0), 1)
    }
}

/// One instrument: where it comes from, level, pan, tuning, and a button to hear it.
private struct KitVoiceStrip: View {
    let drum: Drum
    @ObservedObject var editor: KitEditor
    var faderHeight: CGFloat
    var level: Double
    var pickFile: () -> Void

    private var voice: KitDraft.Voice { editor.draft.voice(drum) }
    private var isOff: Bool { voice.source == .off }

    private func set(_ change: (inout KitDraft.Voice) -> Void) {
        var v = voice
        change(&v)
        editor.draft.voices[drum.key] = v
    }

    var body: some View {
        VStack(spacing: 10) {
            Text(drum.displayName)
                .font(.system(size: 12, weight: .heavy, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.7)
            Button { editor.audition(drum) } label: {
                Image(systemName: "play.fill").frame(maxWidth: .infinity, minHeight: 26)
            }
            .buttonStyle(PanelButtonStyle())
            .disabled(isOff)
            .accessibilityLabel("Play \(drum.displayName)")
            HStack(spacing: 6) {
                KitStripToggle(title: "M", on: editor.muted.contains(drum), color: Color(red: 1, green: 0.35, blue: 0.35)) {
                    editor.toggleMute(drum)
                }
                .help("Mute: not heard while editing (the saved kit keeps it)")
                .accessibilityLabel("Mute \(drum.displayName)")
                KitStripToggle(title: "S", on: editor.soloed.contains(drum), color: Color(red: 1, green: 0.85, blue: 0.3)) {
                    editor.toggleSolo(drum)
                }
                .help("Solo: only the soloed instruments are heard while editing")
                .accessibilityLabel("Solo \(drum.displayName)")
            }
            .disabled(isOff)
            sourceMenu
            VStack(spacing: 2) {
                HStack {
                    Text("Tune").foregroundStyle(Theme.dim)
                    Spacer()
                    Text(voice.pitch == 0 ? "0" : String(format: "%+.0f", voice.pitch)).monospacedDigit()
                }
                .font(.caption2)
                Slider(value: Binding(get: { Double(voice.pitch) }, set: { v in set { $0.pitch = Float(v.rounded()) } }),
                       in: -12...12, step: 1)
                    .tint(Theme.accent)
                    .accessibilityLabel("\(drum.displayName) tuning")
                    .accessibilityValue("\(Int(voice.pitch)) semitones")
            }
            VStack(spacing: 2) {
                HStack {
                    Text("Pan").foregroundStyle(Theme.dim)
                    Spacer()
                    Text(panText).monospacedDigit()
                }
                .font(.caption2)
                Slider(value: Binding(get: { Double(voice.pan) }, set: { v in set { $0.pan = abs(v) < 0.04 ? 0 : Float(v) } }),
                       in: -1...1)
                    .tint(Theme.accent)
                    .accessibilityLabel("\(drum.displayName) pan")
                    .accessibilityValue(panText)
            }
            // Up to +12 dB: a kit's own level may be above 0 dB (Studio Acoustic's hi-hat pedal +10 dB).
            HStack(alignment: .bottom, spacing: 6) {
                ChannelLevelMeter(level: level, height: faderHeight)
                    .frame(width: 10, height: faderHeight)
                    .accessibilityLabel("\(drum.displayName) level meter")
                VerticalFader(value: Binding(get: { Double(voice.volume) }, set: { v in set { $0.volume = Float(v) } }),
                              range: 0...4, height: faderHeight, accessibilityName: "\(drum.displayName) level",
                              accessibilityText: levelText)
                    .frame(width: 36, height: faderHeight)
            }
            Text(levelText).font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.dim)
        }
        .disabled(editor.saving)
        .opacity(isOff ? 0.5 : (editor.isAudible(drum) ? 1 : 0.6))
        .padding(8)
        .frame(width: 128)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.panelHi.opacity(0.55)))
    }

    private var panText: String {
        abs(voice.pan) < 0.02 ? "C" : (voice.pan < 0 ? "L\(Int((-voice.pan * 100).rounded()))" : "R\(Int((voice.pan * 100).rounded()))")
    }

    private var levelText: String {
        voice.volume <= 0.001 ? "−∞" : String(format: "%+.1f dB", 20 * log10(voice.volume))
    }

    private var sourceText: String {
        switch voice.source {
        case .off: "Off"
        case .kit(let id, let d):
            id == editor.draft.base.id && d == drum.key ? "This kit"
                : "\(editor.name(ofKit: id))" + (d == drum.key ? "" : " · \(Drum.named(d)?.displayName ?? d)")
        case .sample(_, let name): name
        }
    }

    private var sourceMenu: some View {
        Menu {
            if editor.draft.base.drums[drum.key] != nil {
                Button("This kit (\(editor.baseName))") {
                    let map = editor.draft.base.drums[drum.key]
                    set { $0 = KitDraft.Voice(source: .kit(id: editor.draft.base.id, drum: drum.key),
                                             volume: map?.volume ?? 1, pan: map?.pan ?? 0, pitch: map?.pitch ?? 0) }
                }
            }
            Menu("From Another Kit") {
                ForEach(editor.sourceKits.filter { $0.id != editor.draft.base.id }, id: \.id) { k in
                    Menu(k.name) {
                        // The same instrument first, then the others of that kit.
                        ForEach(k.drums.sorted { ($0 == drum ? 0 : 1, $0.rawValue) < ($1 == drum ? 0 : 1, $1.rawValue) },
                                id: \.rawValue) { d in
                            Button(d.displayName) { set { $0.source = .kit(id: k.id, drum: d.key); $0.volume = 1 } }
                        }
                    }
                }
            }
            Button("Own Sample…") { pickFile() }
            Divider()
            Button("Off", role: .destructive) { set { $0.source = .off } }
        } label: {
            Text(sourceText)
                .font(.caption)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 30)
        }
        .menuStyle(.button)
        .buttonStyle(PanelButtonStyle())
        .accessibilityLabel("\(drum.displayName) sound")
        .accessibilityValue(sourceText)
    }
}

/// Mute / Solo in a strip: lit in its colour when on.
private struct KitStripToggle: View {
    let title: String
    let on: Bool
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .frame(maxWidth: .infinity, minHeight: max(26, Theme.touch * 0.6))
                .foregroundStyle(on ? Color.black : Theme.dim)
                .background(on ? color : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .accessibilityValue(on ? "on" : "off")
    }
}

extension CardHelp {
    static let kitEditor = CardHelp(title: "Edit Kit", items: [
        ("Your own kit", "Start from a kit, change its instruments, then **Save as New Kit…**: it appears in the Kit menu under the name you give it. The kit you started from stays as it is."),
        ("Save", "A kit you made here: **Save** writes the changes over it (⌘S on a Mac); **Save as New Kit…** makes a copy. Kits that came with PedalBeat, were downloaded or imported only have Save as New Kit."),
        ("Sound", "Per instrument: **This kit**, an instrument **from another kit** (all its velocity layers and variations), an **own sample** (WAV, AIFF, MP3 …; one sound for every velocity, up to 8 s) or **Off**."),
        ("Tune, Pan, Level", "Tune in semitones (±12), pan, and the level (the fader). The bar beside the fader is that instrument's level while it plays, rising and falling slowly. **Play** hears the instrument; every change plays at once."),
        ("Mute, Solo", "To listen while editing: **M** silences an instrument, **S** plays only the soloed ones (with the song running too). Not saved: the new kit has every instrument at its level."),
        ("Back", "Leaves without saving (it asks first when something changed): the kit you had plays again."),
        ("Credits", "A kit made from others keeps their authors and licenses (Manage Kits shows them)."),
    ])
}
