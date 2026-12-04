import Foundation
import os

/// The setlists in iCloud, so they are the same on every device: iCloud key-value storage
/// (`NSUbiquitousKeyValueStore`, entitlement `com.apple.developer.ubiquity-kvstore-identifier`, the same identifier
/// for the app and the plug-in). The local `SetlistStore` stays the working copy: it works offline, and without
/// iCloud (not signed in, or a build without the entitlement) nothing else changes.
///
/// One key per setlist ("setlist.<id>": its JSON) and per deletion ("deleted.<id>": seconds since 1970), so each
/// device only writes what it changed and a change on one device doesn't overwrite another setlist from another.
/// Merging (`SetlistStore.merge`): the newer copy of a setlist wins; a deletion newer than its last change removes it.
final class SetlistCloud: @unchecked Sendable {
    private static let log = Logger(subsystem: "com.pedalbeat.au", category: "setlists")
    private static let setlistPrefix = "setlist.", deletedPrefix = "deleted."

    private let store: SetlistStore
    private let kvs = NSUbiquitousKeyValueStore.default
    private var observer: NSObjectProtocol?

    init(store: SetlistStore) {
        self.store = store
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// Takes in what iCloud has, sends what is newer here, and follows changes from other devices.
    func start() {
        observer = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: kvs, queue: .main
        ) { [weak self] note in
            let reason = note.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
            if reason == NSUbiquitousKeyValueStoreQuotaViolationChange {
                Self.log.error("iCloud storage for setlists is full")
            }
            self?.pull()
            self?.push()
        }
        if !kvs.synchronize() { Self.log.notice("No iCloud for setlists (not signed in, or no entitlement): local only") }
        pull()
        push()
    }

    /// A change made here: send it.
    func localChange() {
        push()
    }

    /// iCloud's setlists and deletions into the store.
    private func pull() {
        var remote: [Setlist] = [], deleted: [UUID: Date] = [:]
        let decoder = JSONDecoder()
        for (key, value) in kvs.dictionaryRepresentation {
            if key.hasPrefix(Self.setlistPrefix), let data = value as? Data,
               let list = try? decoder.decode(Setlist.self, from: data) {
                remote.append(list)
            } else if key.hasPrefix(Self.deletedPrefix), let id = UUID(uuidString: String(key.dropFirst(Self.deletedPrefix.count))),
                      let seconds = value as? Double {
                deleted[id] = Date(timeIntervalSince1970: seconds)
            }
        }
        // iCloud has no order: the setlists come in by name after the ones here (their order stays).
        remote.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if store.merge(remote: remote, deleted: deleted) {
            Self.log.notice("Setlists merged from iCloud: \(remote.count) there, \(deleted.count) deleted")
        }
    }

    /// What is newer here than in iCloud (or not there) up; deleted setlists out.
    private func push() {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        var changed = 0
        for list in store.setlists {
            let key = Self.setlistPrefix + list.id.uuidString
            let there = (kvs.data(forKey: key)).flatMap { try? decoder.decode(Setlist.self, from: $0) }
            guard there.map({ $0.modified < list.modified }) ?? true, let data = try? encoder.encode(list) else { continue }
            kvs.set(data, forKey: key)
            changed += 1
        }
        for (id, date) in store.deletions {
            let key = Self.deletedPrefix + id.uuidString
            if kvs.double(forKey: key) < date.timeIntervalSince1970 {
                kvs.set(date.timeIntervalSince1970, forKey: key)
                changed += 1
            }
            kvs.removeObject(forKey: Self.setlistPrefix + id.uuidString)
        }
        // Deletions older than the store keeps them: out of iCloud too.
        for key in kvs.dictionaryRepresentation.keys where key.hasPrefix(Self.deletedPrefix) {
            if let id = UUID(uuidString: String(key.dropFirst(Self.deletedPrefix.count))), store.deletions[id] == nil,
               store.setlist(id: id) != nil || kvs.double(forKey: key) < Date().addingTimeInterval(-SetlistStore.deletionMemory).timeIntervalSince1970 {
                kvs.removeObject(forKey: key)
            }
        }
        if changed > 0 { kvs.synchronize() }
    }
}
