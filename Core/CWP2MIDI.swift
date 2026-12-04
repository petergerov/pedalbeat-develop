import Foundation

/// Reads the MIDI of a Cakewalk SONAR / Cakewalk by BandLab project (.cwp) and writes it as a Standard MIDI
/// File, so a project imports like a song MIDI (`MIDISongSplitter` cuts it into a PedalBeat song).
///
/// The .cwp format is not documented; this reads what was found in a SONAR 17 project
/// (docs/cwp-import.md):
/// - MIDI events are records `[u32 time LE][ff ff][status][data1][data2]`; notes (0x9n) add
///   `[u32 duration LE][4 bytes]` (17 bytes in all), other events are 11 bytes. Times are ticks at 960 PPQ.
/// - A track's events lie one after another, times not going back: such a run is one track.
/// - The tempo is BPM × 100 in the song header: `03 00 00 00 [u32 v] 00 00 00 00 [u32 v]`.
///
/// Not read (yet): audio tracks (no MIDI), clip positions (events of a later clip of the same track would sit
/// at their clip-relative time), tempo changes, the time signature (4/4), track names and programs.
public enum CWP2MIDI {
    public static let ppq = 960

    public enum ConvertError: LocalizedError {
        case noMIDI(String)
        public var errorDescription: String? {
            switch self {
            case .noMIDI(let name): "“\(name)” has no MIDI tracks PedalBeat can read (audio tracks can't be converted)."
            }
        }
    }

    public struct Track: Sendable {
        public var channel: Int
        public var events: [Event]
    }

    public struct Event: Sendable {
        public var tick: Int
        public var status: UInt8
        public var data1: UInt8
        public var data2: UInt8
        /// Note length in ticks (notes only).
        public var duration: Int
    }

    public struct Project: Sendable {
        public var tempo: Double
        public var tracks: [Track]
        public var noteCount: Int { tracks.reduce(0) { $0 + $1.events.filter { $0.status >> 4 == 9 }.count } }
    }

    /// A SONAR / Cakewalk project file.
    public static func isProject(_ data: Data) -> Bool {
        data.prefix(64).range(of: Data("Cakewalk".utf8)) != nil
    }

    /// The project's MIDI tracks and tempo; nil if it isn't a Cakewalk project or holds no notes.
    public static func read(_ data: Data) -> Project? {
        guard isProject(data) else { return nil }
        let b = [UInt8](data)
        func u32(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24 }

        // Every record: ff ff, a channel status, two data bytes below 128, a time before it.
        struct Rec { var at: Int; var event: Event }
        var recs: [Rec] = []
        var i = 4
        while i + 13 <= b.count {
            if b[i] == 0xFF, b[i + 1] == 0xFF {
                let st = b[i + 2]
                if (0x80...0xEF).contains(st), b[i + 3] < 128, b[i + 4] < 128 {
                    let note = st >> 4 == 9
                    recs.append(Rec(at: i, event: Event(tick: u32(i - 4), status: st, data1: b[i + 3], data2: b[i + 4],
                                                        duration: note ? u32(i + 5) : 0)))
                }
            }
            i += 1
        }
        guard !recs.isEmpty else { return nil }

        // Runs of records 11 or 17 bytes apart whose times don't go back; a track has at least 8 notes.
        var tracks: [Track] = []
        var run: [Rec] = [recs[0]]
        func flush() {
            let notes = run.filter { $0.event.status >> 4 == 9 }
            if notes.count >= 8 {
                var channels: [Int: Int] = [:]
                for n in notes { channels[Int(n.event.status & 0x0F), default: 0] += 1 }
                let channel = channels.max { $0.value < $1.value }!.key
                tracks.append(Track(channel: channel, events: run.map(\.event)))
            }
        }
        for r in recs.dropFirst() {
            let gap = r.at - run.last!.at
            if (gap == 11 || gap == 17) && r.event.tick >= run.last!.event.tick {
                run.append(r)
            } else {
                flush()
                run = [r]
            }
        }
        flush()
        guard !tracks.isEmpty else { return nil }

        // The tempo, BPM × 100, stored twice in its record.
        var tempo = 120.0
        var k = 4
        while k + 12 <= b.count {
            if b[k - 4] == 3, b[k - 3] == 0, b[k - 2] == 0, b[k - 1] == 0 {
                let v = u32(k)
                if (3000...30000).contains(v), u32(k + 4) == 0, u32(k + 8) == v { tempo = Double(v) / 100; break }
            }
            k += 1
        }
        return Project(tempo: tempo, tracks: tracks)
    }

    /// The project as a Standard MIDI File (type 1, 960 PPQ: a tempo track, then one track per MIDI track);
    /// nil if it isn't a Cakewalk project or holds no notes.
    public static func convert(_ data: Data) -> Data? {
        guard let project = read(data) else { return nil }
        return midiFile(project)
    }

    public static func midiFile(_ project: Project) -> Data {
        func vlq(_ v: Int) -> [UInt8] {
            var v = max(v, 0); var out = [UInt8(v & 0x7F)]; v >>= 7
            while v > 0 { out.insert(UInt8(v & 0x7F) | 0x80, at: 0); v >>= 7 }
            return out
        }
        func be32(_ v: Int) -> [UInt8] { [UInt8(v >> 24 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)] }
        let us = Int((60_000_000 / max(project.tempo, 1)).rounded())
        var chunks: [[UInt8]] = []
        chunks.append([0x00, 0xFF, 0x51, 0x03, UInt8(us >> 16 & 0xFF), UInt8(us >> 8 & 0xFF), UInt8(us & 0xFF),
                       0x00, 0xFF, 0x58, 0x04, 4, 2, 24, 8, 0x00, 0xFF, 0x2F, 0x00])
        for track in project.tracks {
            // (tick, order, bytes): note-offs before note-ons at the same tick.
            var msgs: [(Int, Int, [UInt8])] = []
            for e in track.events {
                switch e.status >> 4 {
                case 0x9:
                    msgs.append((e.tick, 1, [e.status, e.data1, e.data2]))
                    msgs.append((e.tick + max(e.duration, 1), 0, [0x80 | (e.status & 0x0F), e.data1, 0]))
                case 0xC, 0xD: msgs.append((e.tick, 1, [e.status, e.data1]))
                default: msgs.append((e.tick, 1, [e.status, e.data1, e.data2]))
                }
            }
            msgs.sort { ($0.0, $0.1) < ($1.0, $1.1) }
            var trk: [UInt8] = []
            var last = 0
            for (t, _, bytes) in msgs { trk += vlq(t - last) + bytes; last = t }
            trk += [0x00, 0xFF, 0x2F, 0x00]
            chunks.append(trk)
        }
        var out = Data("MThd".utf8)
        out.append(contentsOf: [0, 0, 0, 6, 0, 1, UInt8(chunks.count >> 8), UInt8(chunks.count & 0xFF), UInt8(ppq >> 8), UInt8(ppq & 0xFF)])
        for c in chunks {
            out.append(Data("MTrk".utf8))
            out.append(contentsOf: be32(c.count))
            out.append(contentsOf: c)
        }
        return out
    }
}
