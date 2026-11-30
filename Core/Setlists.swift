import Foundation

/// One song of a setlist: what plays and at which tempo.
public struct SetlistEntry: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    /// Library key of the song or beat that plays.
    public var key: String
    /// Library key of a song whose bass and percussion play on top of `key` (a Songs-tab song played
    /// with a .BBS beat). Nil for everything else.
    public var layerKey: String?
    /// Tempo it plays at (BPM): the tempo it had when it was added.
    public var tempo: Double
    /// Shown in the list: the song's title, and below it the artist or the beat's style.
    public var title: String
    public var subtitle: String

    public init(key: String, layerKey: String? = nil, tempo: Double, title: String, subtitle: String) {
        self.key = key
        self.layerKey = layerKey
        self.tempo = tempo
        self.title = title
        self.subtitle = subtitle
    }
}

/// A named song order for a gig.
public struct Setlist: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var entries: [SetlistEntry] = []

    public init(name: String, entries: [SetlistEntry] = []) {
        self.name = name
        self.entries = entries
    }
}

/// The user's setlists, saved as JSON next to the user library: the PedalBeat app and the plugin in
/// every host see the same ones. Which one is active is kept per project (`PedalBeatAudioUnit`).
public final class SetlistStore: @unchecked Sendable {
    private let lock = NSLock()
    private var _setlists: [Setlist] = []
    private let url: URL?
    private let saveQueue = DispatchQueue(label: "PedalBeat.setlists.save")
    /// Called after every change (on the caller's thread).
    public var onChange: (() -> Void)?

    public init(url: URL?) {
        self.url = url
        if let url, let data = try? Data(contentsOf: url),
           let lists = try? JSONDecoder().decode([Setlist].self, from: data) {
            _setlists = lists
        }
    }

    public var setlists: [Setlist] {
        lock.lock(); defer { lock.unlock() }
        return _setlists
    }

    public func setlist(id: UUID?) -> Setlist? {
        guard let id else { return nil }
        return setlists.first { $0.id == id }
    }

    /// Changes the setlists, saves them and tells `onChange`.
    public func update(_ change: (inout [Setlist]) -> Void) {
        lock.lock()
        change(&_setlists)
        let lists = _setlists
        lock.unlock()
        save(lists)
        onChange?()
    }

    /// Changes one setlist (nothing when it is gone).
    public func update(id: UUID, _ change: (inout Setlist) -> Void) {
        update { lists in
            if let i = lists.firstIndex(where: { $0.id == id }) { change(&lists[i]) }
        }
    }

    private func save(_ lists: [Setlist]) {
        guard let url else { return }
        saveQueue.async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(lists) { try? data.write(to: url, options: .atomic) }
        }
    }
}
