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
    /// When it was last changed (on any device): the newer copy wins when setlists are merged (`SetlistStore.merge`).
    public var modified = Date.distantPast

    public init(name: String, entries: [SetlistEntry] = []) {
        self.name = name
        self.entries = entries
    }

    private enum CodingKeys: String, CodingKey { case id, name, entries, modified }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        entries = try c.decodeIfPresent([SetlistEntry].self, forKey: .entries) ?? []
        modified = try c.decodeIfPresent(Date.self, forKey: .modified) ?? .distantPast   // setlists from before 04.12.2026
    }

    /// The same name and songs (the change date aside).
    func sameContent(_ other: Setlist) -> Bool { name == other.name && entries == other.entries }
}

/// The user's setlists, saved as JSON next to the user library: the PedalBeat app and the plugin in
/// every host see the same ones. Which one is active is kept per project (`PedalBeatAudioUnit`).
///
/// Across devices (`SetlistCloud`): every change stamps the setlist's `modified`, a deletion is remembered with its
/// date (`deletions`), and `merge` takes another device's setlists in, the newer copy of each winning; a deletion
/// newer than the last change removes a setlist everywhere. The local file stays the working copy.
public final class SetlistStore: @unchecked Sendable {
    private let lock = NSLock()
    private var _setlists: [Setlist] = []
    private var _deletions: [UUID: Date] = [:]
    private let url: URL?
    private let saveQueue = DispatchQueue(label: "PedalBeat.setlists.save")
    /// Called after every change (on the caller's thread).
    public var onChange: (() -> Void)?
    /// Called after a change made here (not after a merge), e.g. to send it to the other devices.
    public var onLocalChange: (() -> Void)?
    /// A deletion is remembered this long, so a device that was away meanwhile drops the setlist too.
    static let deletionMemory: TimeInterval = 365 * 24 * 3600

    /// The file: {"setlists": [...], "deleted": {id: date}}; an array of setlists (before 04.12.2026) still reads.
    private struct File: Codable {
        var setlists: [Setlist]
        var deleted: [UUID: Date]
    }

    public init(url: URL?) {
        self.url = url
        guard let url, let data = try? Data(contentsOf: url) else { return }
        if let file = try? JSONDecoder().decode(File.self, from: data) {
            _setlists = file.setlists
            _deletions = file.deleted
        } else if let lists = try? JSONDecoder().decode([Setlist].self, from: data) {
            _setlists = lists
        }
    }

    public var setlists: [Setlist] {
        lock.lock(); defer { lock.unlock() }
        return _setlists
    }

    /// Setlists deleted here or on another device, with when.
    public var deletions: [UUID: Date] {
        lock.lock(); defer { lock.unlock() }
        return _deletions
    }

    public func setlist(id: UUID?) -> Setlist? {
        guard let id else { return nil }
        return setlists.first { $0.id == id }
    }

    /// Changes the setlists, saves them and tells `onChange`. Changed setlists get today's `modified`, removed ones
    /// a deletion.
    public func update(_ change: (inout [Setlist]) -> Void) {
        lock.lock()
        let before = Dictionary(_setlists.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        change(&_setlists)
        let now = Date()
        for i in _setlists.indices {
            if let old = before[_setlists[i].id], old.sameContent(_setlists[i]) { continue }
            _setlists[i].modified = now
            _deletions[_setlists[i].id] = nil
        }
        let kept = Set(_setlists.map(\.id))
        for id in before.keys where !kept.contains(id) { _deletions[id] = now }
        let file = File(setlists: _setlists, deleted: _deletions)
        lock.unlock()
        save(file)
        onChange?()
        onLocalChange?()
    }

    /// Changes one setlist (nothing when it is gone).
    public func update(id: UUID, _ change: (inout Setlist) -> Void) {
        update { lists in
            if let i = lists.firstIndex(where: { $0.id == id }) { change(&lists[i]) }
        }
    }

    /// Takes another device's setlists and deletions in: of each setlist the newer copy wins, a deletion newer than
    /// a setlist's last change removes it (and an edit newer than a deletion brings it back). New setlists come
    /// after the ones here, in their order. Returns whether anything here changed (then saved, `onChange`).
    @discardableResult
    public func merge(remote: [Setlist], deleted remoteDeletions: [UUID: Date]) -> Bool {
        lock.lock()
        var lists = _setlists
        var deletions = _deletions
        for (id, date) in remoteDeletions where date > (deletions[id] ?? .distantPast) { deletions[id] = date }
        for r in remote {
            if let i = lists.firstIndex(where: { $0.id == r.id }) {
                if r.modified > lists[i].modified { lists[i] = r }
            } else {
                lists.append(r)
            }
        }
        lists.removeAll { l in deletions[l.id].map { $0 >= l.modified } ?? false }
        for l in lists where deletions[l.id] != nil { deletions[l.id] = nil }   // changed after its deletion: back
        let cutoff = Date().addingTimeInterval(-Self.deletionMemory)
        deletions = deletions.filter { $0.value > cutoff }
        let changed = lists != _setlists || deletions != _deletions
        if changed { _setlists = lists; _deletions = deletions }
        let file = File(setlists: lists, deleted: deletions)
        lock.unlock()
        if changed {
            save(file)
            onChange?()
        }
        return changed
    }

    private func save(_ file: File) {
        guard let url else { return }
        saveQueue.async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(file) { try? data.write(to: url, options: .atomic) }
        }
    }
}
