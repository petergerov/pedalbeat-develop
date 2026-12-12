import Foundation

/// What a pinned song brings back when it is selected ("Remember for this song"): its kits (by id, as indices
/// shift when kits are added or removed) and its levels and feel (by parameter identifier).
public struct SongSettings: Codable, Equatable, Sendable {
    /// The sampled drum kit's id; nil = a synthesized kit (`kitIndex`).
    public var kitID: String?
    public var kitIndex: Int?
    /// The sampled bass kit's id; nil = a synthesized bass (`bassKitIndex`).
    public var bassKitID: String?
    public var bassKitIndex: Int?
    /// `PercLayerKit`: "drum" or the sample kit's id.
    public var percKit: String?
    /// The levels and the feel, by parameter identifier (`SongSettings.valueParams`).
    public var values: [String: Float] = [:]

    public init() {}

    /// The parameters a pinned song keeps besides the kits: the levels under the speaker (with the parts on and
    /// off) and the feel.
    public static let valueParams: [(id: String, address: ParamAddress)] = [
        ("drumsVolume", .drumsVolume), ("drumsMute", .drumsMute),
        ("bassOn", .bassOn), ("bassVolume", .bassVolume),
        ("percOn", .percOn), ("percVolume", .percVolume),
        ("swing", .swing), ("humanize", .humanize),
    ]
    /// Every parameter a pinned song keeps (a change to one of them while it plays updates the song).
    public static let addresses: Set<ParamAddress> = Set(valueParams.map(\.address) + [.kit, .bassKit, .percKit])
}

/// The settings kept per song, saved as JSON next to the user library (the PedalBeat app and the plug-in in every
/// host see the same ones; a `.pedalbeat` export carries them):
/// - `pinned`: the songs with "Remember for this song" on, and what they bring back;
/// - `general`: the settings of the songs without a pin, as they were when a pinned song took over (they come back
///   when an unpinned song is selected again);
/// - `sounds`: every song's Sounds (the level of each of its drum sounds, `Drum` order), pinned or not.
public final class SongSettingsStore: @unchecked Sendable {
    private struct File: Codable {
        var pinned: [String: SongSettings] = [:]
        var general: SongSettings?
        var sounds: [String: [Double]] = [:]
    }

    private let lock = NSLock()
    private var file = File()
    private let url: URL?
    private let saveQueue = DispatchQueue(label: "PedalBeat.songSettings.save")
    /// Called after every change (on the caller's thread).
    public var onChange: (() -> Void)?

    public init(url: URL?) {
        self.url = url
        guard let url, let data = try? Data(contentsOf: url), let f = try? JSONDecoder().decode(File.self, from: data) else { return }
        file = f
    }

    public func pinned(_ key: String) -> SongSettings? { lock.withLock { file.pinned[key] } }
    public func isPinned(_ key: String) -> Bool { pinned(key) != nil }
    public var pinnedKeys: [String] { lock.withLock { Array(file.pinned.keys) } }

    /// Pins a song with `settings`, or (nil) takes its pin off.
    public func setPinned(_ key: String, _ settings: SongSettings?) {
        change { $0.pinned[key] = settings }
    }

    public var general: SongSettings? { lock.withLock { file.general } }
    public func setGeneral(_ settings: SongSettings?) { change { $0.general = settings } }

    public func sounds(_ key: String) -> [Double]? { lock.withLock { file.sounds[key] } }
    /// A song's Sounds; nil (or all at 1) = as the song is.
    public func setSounds(_ key: String, _ gains: [Double]?) {
        change { $0.sounds[key] = gains.flatMap { g in g.allSatisfy { $0 == 1 } ? nil : g } }
    }

    /// The settings of `keys` (pinned ones and Sounds; nil = every song's), for an export.
    public func export(keys: [String]?) -> (pinned: [String: SongSettings], sounds: [String: [Double]]) {
        lock.withLock {
            guard let keys else { return (file.pinned, file.sounds) }
            let wanted = Set(keys)
            return (file.pinned.filter { wanted.contains($0.key) }, file.sounds.filter { wanted.contains($0.key) })
        }
    }

    /// An export's settings: they replace what is here for those songs.
    public func merge(pinned: [String: SongSettings], sounds: [String: [Double]]) {
        guard !pinned.isEmpty || !sounds.isEmpty else { return }
        change { f in
            for (k, v) in pinned { f.pinned[k] = v }
            for (k, v) in sounds { f.sounds[k] = v }
        }
    }

    private func change(_ body: (inout File) -> Void) {
        lock.lock()
        let before = try? JSONEncoder().encode(file)
        body(&file)
        let after = try? JSONEncoder().encode(file)
        // A fader dragged changes it many times a second: one write a moment after the last change.
        let schedule = !savePending && before != after
        if schedule { savePending = true }
        lock.unlock()
        guard before != after else { return }
        if schedule, url != nil { saveQueue.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.save() } }
        onChange?()
    }

    private var savePending = false

    private func save() {
        lock.lock()
        let snapshot = file
        savePending = false
        lock.unlock()
        guard let url else { return }
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        guard let data = try? enc.encode(snapshot) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
