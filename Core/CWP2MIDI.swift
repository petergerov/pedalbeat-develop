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
/// at their clip-relative time), tempo changes, the time signature (4/4), track names and programs, drum maps.
///
/// Percussion on other channels: a project often plays drums and percussion through drum plugins on any channel
/// (Learning to Fly: tambourine, congas and cowbell on 11, crash and tom on 1). Read as notes they made chords out of
/// drum hits; such tracks are left out (`percussionTracks`). Not moved to channel 10: the drums would then play them,
/// and a melody taken for percussion would sound as cymbals. Left out, the sound stays as it was.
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
        for t in percussionTracks(tracks).reversed() { tracks.remove(at: t) }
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

    /// GM percussion numbers a drum plugin's percussion track plays: clap, hats, cymbals, tambourine, cowbell,
    /// vibraslap, bongos, congas, timbales, agogo, cabasa, maracas, claves, wood blocks.
    static let percussionNotes: Set<Int> = [39, 42, 44, 46, 49, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63, 64,
                                            65, 66, 67, 68, 69, 70, 75, 76, 77]

    /// The tracks (not on channel 10) that play drums or percussion: (1) one or two notes over and over, not a fourth,
    /// fifth or octave apart (a crash and a tom); (2) nearly all on percussion numbers, at most 16 of them, and hardly
    /// on the pitch classes of the lowest melodic track (the bass): a tambourine, congas, a cowbell. Percussion numbers
    /// lie where guitars and keyboards play too, so a track also needs to sound apart from the bass.
    static func percussionTracks(_ tracks: [Track]) -> [Int] {
        struct Stats { var notes: [Int]; var bars: Int }
        var stats: [Int: Stats] = [:]
        for (i, t) in tracks.enumerated() where t.channel != 9 {
            let notes = t.events.filter { $0.status >> 4 == 9 && $0.data2 > 0 }
            guard !notes.isEmpty else { continue }
            let first = notes.map(\.tick).min()!, last = notes.map(\.tick).max()!
            stats[i] = Stats(notes: notes.map { Int($0.data1) }, bars: max(1, (last - first) / (4 * ppq) + 1))
        }
        func onPercussion(_ s: Stats) -> Double {
            Double(s.notes.filter { percussionNotes.contains($0) }.count) / Double(s.notes.count)
        }
        var drums = Set<Int>()
        for (i, s) in stats {
            // One or two notes over and over — not two a fourth, fifth or octave apart (a bass on root and fifth).
            let pitches = Set(s.notes).sorted()
            let musical = pitches.count == 2 && [5, 7, 12].contains(pitches[1] - pitches[0])
            if pitches.count <= 2, !musical, s.notes.count >= 32, s.notes.allSatisfy({ (35...81).contains($0) }) {
                drums.insert(i)
            }
        }
        // Against the lowest remaining track with three notes or more (most often the bass).
        let rest = stats.filter { !drums.contains($0.key) && Set($0.value.notes).count >= 3 }
        guard let bassTrack = rest.min(by: { median($0.value.notes) < median($1.value.notes) }) else { return drums.sorted() }
        // The pitch classes the bass plays (each on 5 % of its notes or more): a keyboard or guitar track shares most of
        // its notes' pitch classes with them (roots, fifths), a percussion track hardly any.
        var count = [Int](repeating: 0, count: 12)
        for n in bassTrack.value.notes { count[n % 12] += 1 }
        let bassClasses = Set((0..<12).filter { Double(count[$0]) >= 0.05 * Double(bassTrack.value.notes.count) })
        for (i, s) in rest where i != bassTrack.key && onPercussion(s) >= 0.8 && Set(s.notes).count <= 16 {
            let shared = Double(s.notes.filter { bassClasses.contains($0 % 12) }.count) / Double(s.notes.count)
            if shared < 0.25 { drums.insert(i) }
        }
        return drums.sorted()
    }

    private static func median(_ v: [Int]) -> Int { v.sorted()[v.count / 2] }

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
