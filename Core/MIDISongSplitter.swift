import Foundation

/// Turns one whole-song MIDI file (drums on channel 10, the other instruments around them) into a
/// PedalBeat song: intro, the grooves of its sections with their own fills, a transition, an ending,
/// the bass of every section, the percussion (shaker, tambourine, clap) as layers of their own, and for
/// Bass Follow the song's chords per part, its form and its key.
///
/// How (docs/midi-split.md):
/// 1. Read every track: notes, the tempo and time-signature maps; 480 PPQ.
/// 2. Bars on the main meter, shifted when the song starts with a pickup (kick or crash on beat one).
/// 3. Bars compared by weighted, timing-tolerant similarity (kick and snare count most, a crash on the
///    one hardly), so played (humanized) files repeat too.
/// 4. Fill bars: busy (toms, snare runs, density) and unlike the bars before.
/// 5. The other bars grouped into grooves (up to `SongStore.maxParts`), in the order they come; each
///    groove 1, 2 or 4 bars long (by how the bars repeat), taken from its most typical occurrence.
///    A crash on its first beat that only marks the section start is left out of the loop.
/// 6. Each groove's own fills (the fill bars that end its sections), the transition (the fill most used
///    between different sections), intro (before the first groove) and ending (after the last).
/// 7. The bass and the percussion of exactly those bars; the chords per beat of the other instruments.
public enum MIDISongSplitter {
    // MARK: Result

    public struct Summary: Sendable, Equatable {
        public var title: String
        public var tempo: Double
        public var signature: String
        public var bars: Int
        public var parts: Int
        public var partBars: [Int]
        /// How many bars each part plays in the song (its sections added up): the biggest is the song's main groove.
        public var partUse: [Int] = []
        public var fills: Int
        public var intro: Bool
        public var transition: Bool
        public var ending: Bool
        public var bass: Bool
        public var percussion: [PercussionInstrument]
        public var key: String?
        public var chords: Int
        /// Where the form starts (the first groove bar, where PedalBeat counts the song's beats): a tick of the
        /// file at `MIDISongSplitter.ppq` per quarter (tools line the original up with the song by it).
        public var formStartTick = 0
        /// One bar in those ticks (1920 in 4/4): tools turn a bar of the form into a tick with it.
        public var barTicks = 1920

        /// One line for the import message, e.g. "3 parts, 7 fills, intro, ending, bass, shaker; 104 BPM, Am".
        public var text: String {
            var items = ["\(parts) part\(parts == 1 ? "" : "s")", "\(fills) fill\(fills == 1 ? "" : "s")"]
            if intro { items.append("intro") }
            if ending { items.append("ending") }
            if bass { items.append("bass") }
            items += percussion.map { $0.name.lowercased() }
            var tail = "\(Int(tempo.rounded())) BPM"
            if let key { tail += ", \(key)" }
            return items.joined(separator: ", ") + "; " + tail
        }
    }

    public struct Result: Sendable {
        public var title: String
        public var artist: String?
        /// Drums and bass of each section, named as the layout says ("Intro.mid", "Groove A.mid", …).
        public var files: [SongLibrary.ImportedFile]
        public var layout: MIDISongImporter.SongLayout
        /// The percussion layers' notes in files of the same names (empty without layers).
        public var percussionFiles: [SongLibrary.ImportedFile]
        public var percussion: [PercussionInstrument]
        public var summary: Summary
        /// Sung words per form bar (from the first groove bar), when the MIDI has lyrics — offline UG naming only.
        public var formWords: [[String]]? = nil
    }

    /// A song's section names and starts (ticks at `ppq`), from a local Ultimate Guitar match (`SongForms`).
    /// Exact names only when the alignment is sure; the splitter keeps them 1:1 and reuses equal accompaniments.
    public struct FormReference: Sendable {
        public var sections: [(startTick: Int, name: String)]
        public init(sections: [(startTick: Int, name: String)]) { self.sections = sections }
    }

    /// Nil when the file isn't a whole song with drums (too short, no repeating groove).
    public static func split(_ data: Data, name: String, reference: FormReference? = nil) -> Result? {
        guard let midi = try? read(data) else { return nil }
        return Analysis(midi: midi, fileName: name, reference: reference)?.result()
    }

    static let ppq = 480

    // MARK: Reading

    struct Note { var tick: Int; var end: Int; var channel: Int; var pitch: Int; var velocity: Int; var track: Int }

    struct Midi {
        var notes: [Note] = []
        var tempos: [(tick: Int, bpm: Double)] = []
        var meters: [(tick: Int, num: Int, den: Int)] = []
        var programs: [Int: Int] = [:]          // channel → first program
        var trackNames: [Int: String] = [:]
        /// Sung words (lyric events; text events after the start that are not karaoke headers).
        var lyrics: [(tick: Int, text: String)] = []
        /// Marker events ("Verse 1", "Chorus" … in many arranged MIDIs).
        var markers: [(tick: Int, text: String)] = []
        var endTick = 0
    }

    enum ReadError: Error { case notMIDI, truncated, timecode }

    /// Every track of a Standard MIDI File, ticks scaled to 480 PPQ.
    static func read(_ data: Data) throws -> Midi {
        let b = [UInt8](data)
        var p = 0
        func need(_ n: Int) throws { if p + n > b.count { throw ReadError.truncated } }
        func u16() throws -> Int { try need(2); defer { p += 2 }; return Int(b[p]) << 8 | Int(b[p + 1]) }
        func u32() throws -> Int { try need(4); defer { p += 4 }; return Int(b[p]) << 24 | Int(b[p + 1]) << 16 | Int(b[p + 2]) << 8 | Int(b[p + 3]) }
        func vlq() throws -> Int {
            var v = 0
            for _ in 0..<4 {
                try need(1)
                let c = b[p]; p += 1
                v = v << 7 | Int(c & 0x7F)
                if c & 0x80 == 0 { return v }
            }
            return v
        }
        // RIFF-wrapped MIDI (.rmi) and other wrappers: go to MThd.
        let magic: [UInt8] = Array("MThd".utf8)
        guard let r = (0..<max(0, min(b.count - 3, 4096))).first(where: { Array(b[$0..<$0 + 4]) == magic }) else { throw ReadError.notMIDI }
        p = r
        p += 4
        let headerLen = try u32()
        _ = try u16()
        let tracks = try u16()
        let division = try u16()
        guard division & 0x8000 == 0, division > 0 else { throw ReadError.timecode }
        p += max(0, headerLen - 6)
        func scale(_ t: Int) -> Int { Int((Double(t) * Double(ppq) / Double(division)).rounded()) }

        var midi = Midi()
        for track in 0..<tracks {
            guard p + 8 <= b.count else { break }
            let id = String(bytes: b[p..<p + 4], encoding: .ascii)
            p += 4
            let len = try u32()
            let end = min(p + len, b.count)
            guard id == "MTrk" else { p = end; continue }
            var tick = 0, status: UInt8 = 0
            var open: [Int: [(Int, Int)]] = [:]   // channel << 7 | pitch → [(start, velocity)]
            func close(_ ch: Int, _ pitch: Int, at t: Int) {
                let k = ch << 7 | pitch
                guard var list = open[k], !list.isEmpty else { return }
                let (start, vel) = list.removeFirst()
                open[k] = list
                midi.notes.append(Note(tick: start, end: max(t, start + 1), channel: ch, pitch: pitch, velocity: vel, track: track))
            }
            while p < end {
                tick += try vlq()
                let t = scale(tick)
                try need(1)
                var s = b[p]
                if s & 0x80 != 0 { p += 1; if s < 0xF0 { status = s } } else { s = status }
                switch s {
                case 0xFF:
                    try need(1)
                    let type = b[p]; p += 1
                    let n = try vlq()
                    try need(n)
                    let d = Array(b[p..<p + n]); p += n
                    switch type {
                    case 0x51 where n == 3:
                        let us = Int(d[0]) << 16 | Int(d[1]) << 8 | Int(d[2])
                        if us > 0 { midi.tempos.append((t, 60_000_000 / Double(us))) }
                    case 0x58 where n >= 2:
                        midi.meters.append((t, max(Int(d[0]), 1), 1 << min(Int(d[1]), 6)))
                    case 0x03:
                        if midi.trackNames[track] == nil { midi.trackNames[track] = String(decoding: d, as: UTF8.self) }
                    case 0x05:
                        midi.lyrics.append((t, String(decoding: d, as: UTF8.self)))
                    case 0x06:
                        midi.markers.append((t, String(decoding: d, as: UTF8.self)))
                    case 0x01 where t > 0 && d.first != UInt8(ascii: "@"):   // karaoke text, not its "@" headers
                        midi.lyrics.append((t, String(decoding: d, as: UTF8.self)))
                    default: break
                    }
                case 0xF0, 0xF7:
                    let n = try vlq(); p += n
                default:
                    guard s >= 0x80 else { p += 1; continue }   // data without a status: skip
                    let ch = Int(s & 0x0F)
                    switch s & 0xF0 {
                    case 0x80, 0x90:
                        try need(2)
                        let pitch = Int(b[p] & 0x7F), vel = Int(b[p + 1] & 0x7F); p += 2
                        if s & 0xF0 == 0x90 && vel > 0 {
                            open[ch << 7 | pitch, default: []].append((t, vel))
                        } else {
                            close(ch, pitch, at: t)
                        }
                    case 0xA0, 0xB0, 0xE0: try need(2); p += 2
                    case 0xC0:
                        try need(1)
                        if midi.programs[ch] == nil { midi.programs[ch] = Int(b[p] & 0x7F) }
                        p += 1
                    case 0xD0: try need(1); p += 1
                    default: p += 1
                    }
                }
                midi.endTick = max(midi.endTick, t)
            }
            // Notes never switched off end a beat later.
            for (k, list) in open { for (start, vel) in list {
                midi.notes.append(Note(tick: start, end: start + ppq, channel: k >> 7, pitch: k & 0x7F, velocity: vel, track: track))
            } }
            p = end
        }
        midi.notes.sort { ($0.tick, $0.channel, $0.pitch) < ($1.tick, $1.channel, $1.pitch) }
        midi.tempos.sort { $0.tick < $1.tick }
        midi.meters.sort { $0.tick < $1.tick }
        return midi
    }
}

// MARK: - Analysis

extension MIDISongSplitter {
    /// GM notes of the percussion layers (shaker also takes cabasa and maracas, as `PercussionData` does).
    static let layerNotes: [PercussionInstrument: Set<Int>] = [.shaker: [69, 70, 82], .tambourine: [54], .clap: [39]]

    /// What a drum hit counts for when bars are compared.
    enum Voice: Int, CaseIterable { case kick, snare, rim, hat, openHat, ride, crash, tom, perc }
    static let voiceWeight: [Double] = [2, 2, 1, 1, 1, 1, 0.3, 1.5, 0.8]

    static func voice(_ gm: Int) -> Voice {
        switch gm {
        case 35, 36: .kick
        case 38, 40: .snare
        case 37, 39: .rim
        case 42, 44: .hat
        case 46: .openHat
        case 51, 53, 59: .ride
        case 49, 52, 55, 57: .crash
        case 41, 43, 45, 47, 48, 50: .tom
        default: .perc
        }
    }

    struct Hit { var offset: Int; var gm: Int; var velocity: Int }

    final class Analysis {
        let midi: Midi
        let title: String
        let artist: String?
        let drums: [Note]
        let bass: [Note]
        let pitched: [Note]
        let tempo: Double
        let num: Int, den: Int
        let barTicks: Int
        let phase: Int
        var bars: [[Hit]] = []
        var simCache: [Int: Double] = [:]
        /// Exact section names from a local Ultimate Guitar match, when the MIDI's bytes matched.
        let reference: FormReference?

        init?(midi: Midi, fileName: String, reference: FormReference? = nil) {
            self.midi = midi
            self.reference = reference
            let base = (fileName as NSString).deletingPathExtension
            let dash = base.range(of: " - ")
            artist = dash.map { String(base[..<$0.lowerBound]).trimmingCharacters(in: .whitespaces) }
            title = dash.map { String(base[$0.upperBound...]).trimmingCharacters(in: .whitespaces) } ?? base
            drums = midi.notes.filter { $0.channel == 9 }
            guard drums.count >= 48 else { return nil }
            let others = midi.notes.filter { $0.channel != 9 }
            pitched = others
            bass = Analysis.bassNotes(others, midi: midi)

            // The main meter and tempo: the ones that last longest within the drums.
            let first = drums.first!.tick, last = drums.last!.tick
            func longest<T: Hashable>(_ changes: [(Int, T)], _ fallback: T) -> T {
                var dur: [T: Int] = [:]
                let list = changes.isEmpty ? [(0, fallback)] : changes
                for (i, c) in list.enumerated() {
                    let from = max(c.0, first), to = min(i + 1 < list.count ? list[i + 1].0 : last, last)
                    if to > from { dur[c.1, default: 0] += to - from }
                }
                // Ties: the one that comes first (dictionary order changes from run to run).
                var best: (T, Int)?
                for c in list where dur[c.1] != nil && (best == nil || dur[c.1]! > best!.1) { best = (c.1, dur[c.1]!) }
                return best?.0 ?? list.first!.1
            }
            struct Meter: Hashable { var num: Int; var den: Int }
            let meter = longest(midi.meters.map { ($0.tick, Meter(num: $0.num, den: $0.den)) }, Meter(num: 4, den: 4))
            num = meter.num; den = meter.den
            barTicks = max(num * MIDISongSplitter.ppq * 4 / den, MIDISongSplitter.ppq)
            let bpm10 = longest(midi.tempos.map { ($0.tick, Int(($0.bpm * 10).rounded())) }, 1200)
            tempo = min(max(Double(bpm10) / 10, 30), 300)

            // A pickup: the bar line where kicks and crashes land on the one most often (in quarter notes).
            let quarter = MIDISongSplitter.ppq
            var best = 0, bestScore = 0.0, zeroScore = 0.0
            for shift in stride(from: 0, to: barTicks, by: quarter) {
                var score = 0.0
                for n in drums {
                    let pos = ((n.tick - shift) % barTicks + barTicks) % barTicks
                    let near = pos < 40 || pos > barTicks - 40
                    if near {
                        switch MIDISongSplitter.voice(n.pitch) {
                        case .kick: score += 1
                        case .crash: score += 2
                        default: break
                        }
                    }
                }
                if shift == 0 { zeroScore = score }
                if score > bestScore { bestScore = score; best = shift }
            }
            phase = best != 0 && bestScore >= zeroScore * 1.3 + 2 ? best : 0

            // Bars of drum hits (a hit up to 20 ticks early belongs to the next bar, on its one).
            func floorDiv(_ a: Int, _ b: Int) -> Int { a >= 0 ? a / b : -((-a + b - 1) / b) }
            let start = phase + floorDiv(first + 20 - phase, barTicks) * barTicks
            let count = (last - start) / barTicks + 1
            guard count >= 8 else { return nil }
            bars = Array(repeating: [], count: count)
            for n in drums {
                let i = (n.tick + 20 - start) / barTicks
                guard bars.indices.contains(i) else { continue }
                bars[i].append(Hit(offset: max(0, n.tick - (start + i * barTicks)), gm: n.pitch, velocity: n.velocity))
            }
            originTick = start
        }

        func debug(_ s: @autoclosure () -> String) {
            if ProcessInfo.processInfo.environment["MIDISPLIT_DEBUG"] != nil { print("   [split] \(title): \(s())") }
        }

        /// Tick of bar 0's start (may be before the file's first tick: then bar 0 holds the pickup).
        var originTick = 0
        func barStart(_ i: Int) -> Int { originTick + i * barTicks }

        /// The bass: a GM bass program or a track named bass; else, next to the drums, the lowest part
        /// if it is low enough (as `MIDIDrumFile` decides).
        static func bassNotes(_ notes: [Note], midi: Midi) -> [Note] {
            let byProgram = Set(midi.programs.filter { (32...39).contains($0.value) }.map(\.key))
            let named = Set(midi.trackNames.filter { $0.value.lowercased().contains("bass") }.map(\.key))
            var picked = notes.filter { byProgram.contains($0.channel) || named.contains($0.track) }
            if picked.isEmpty {
                var sum: [Int: (Int, Int)] = [:]
                for n in notes { let s = sum[n.channel] ?? (0, 0); sum[n.channel] = (s.0 + n.pitch, s.1 + 1) }
                // A bass line moves: five different notes over a fifth or more. A low part with a handful of
                // fixed notes triggers loop slices or drum sounds, it is no bass.
                func melodic(_ ch: Int) -> Bool {
                    let pitches = Set(notes.lazy.filter { $0.channel == ch }.map(\.pitch))
                    return pitches.count >= 5 && (pitches.max() ?? 0) - (pitches.min() ?? 0) >= 7
                }
                if let low = sum.filter({ $0.value.1 >= 16 && melodic($0.key) }).min(by: { a, b in
                    let ma = Double(a.value.0) / Double(a.value.1), mb = Double(b.value.0) / Double(b.value.1)
                    return ma != mb ? ma < mb : a.key < b.key   // ties: the lower channel, the same every run
                }),
                   Double(low.value.0) / Double(low.value.1) < 52 {
                    picked = notes.filter { $0.channel == low.key }
                }
            }
            // A bass plays one note at a time: the lowest of notes starting together.
            var out: [Note] = []
            for n in picked.sorted(by: { ($0.tick, $0.pitch) < ($1.tick, $1.pitch) }) {
                if let l = out.last, abs(l.tick - n.tick) < 10 { continue }
                out.append(n)
            }
            return out
        }

        // MARK: Similarity

        /// 0…1: hits of the same kind at the same place (±40 ticks), weighted by kind.
        func similarity(_ a: Int, _ b: Int) -> Double {
            if a == b { return 1 }
            let key = min(a, b) << 16 | max(a, b)
            if let s = simCache[key] { return s }
            let s = Analysis.similarity(bars[a], bars[b])
            simCache[key] = s
            return s
        }

        static func similarity(_ a: [Hit], _ b: [Hit], tolerance: Int = 40) -> Double {
            var wa = 0.0, wb = 0.0, matched = 0.0
            var byVoiceA = [[Int]](repeating: [], count: Voice.allCases.count)
            var byVoiceB = byVoiceA
            for h in a { byVoiceA[MIDISongSplitter.voice(h.gm).rawValue].append(h.offset) }
            for h in b { byVoiceB[MIDISongSplitter.voice(h.gm).rawValue].append(h.offset) }
            for v in 0..<byVoiceA.count {
                let w = MIDISongSplitter.voiceWeight[v]
                let x = byVoiceA[v].sorted(), y = byVoiceB[v].sorted()
                wa += w * Double(x.count); wb += w * Double(y.count)
                var i = 0, j = 0
                while i < x.count && j < y.count {
                    if abs(x[i] - y[j]) <= tolerance { matched += w; i += 1; j += 1 }
                    else if x[i] < y[j] { i += 1 } else { j += 1 }
                }
            }
            return wa + wb == 0 ? 1 : 2 * matched / (wa + wb)
        }

        func count(_ bar: Int, _ v: Voice, from: Int = 0) -> Int {
            bars[bar].filter { MIDISongSplitter.voice($0.gm) == v && $0.offset >= from }.count
        }

        /// Enough to be a groove or a fill: three hits with kick or snare, else four of anything (songs with
        /// only hand percussion: congas, shaker, tambourine … are grooves too); or a sparse steady beat.
        func musical(_ i: Int) -> Bool {
            let h = bars[i]
            guard h.count >= 3 else { return sparseSteady.contains(i) }
            return h.count >= 4 || count(i, .kick) > 0 || count(i, .snare) > 0
        }

        /// Bars of a sparse steady beat: one or two hits of kick or snare, played the same in at least six of the
        /// sixteen bars around (Hotel California's verses: a snare on two and four, the band playing on). A groove,
        /// not an empty bar — else the song starts where the drums get busier and its first verses are lost.
        lazy var sparseSteady: Set<Int> = {
            guard ProcessInfo.processInfo.environment["SPLIT_NO_SPARSE"] == nil else { return [] }
            let n = bars.count
            func sparse(_ i: Int) -> Bool {
                let h = bars[i]
                return (1...2).contains(h.count) && h.allSatisfy { [.kick, .snare].contains(MIDISongSplitter.voice($0.gm)) }
            }
            var out = Set<Int>()
            for i in 0..<n where sparse(i) {
                let alike = (max(0, i - 8)...min(n - 1, i + 8)).filter { $0 != i && sparse($0) && similarity(i, $0) >= 0.9 }.count
                if alike >= 6 { out.insert(i) }
            }
            return out
        }()

        // MARK: Structure

        enum Label: Equatable { case empty, other, fill, groove(Int) }
        struct Run { var family: Int; var start: Int; var end: Int }   // bars start..<end

        func result() -> Result? {
            let n = bars.count
            let densities = (0..<n).filter(musical).map { bars[$0].count }.sorted()
            guard densities.count >= 6 else {
                debug("only \(densities.count) musical bars of \(n); meter \(num)/\(den), bar \(barTicks), origin \(originTick), drums \(drums.count) \(drums.first!.tick)…\(drums.last!.tick), hits per bar \(bars.prefix(12).map(\.count)), notes \(Set(drums.map(\.pitch)).sorted())")
                return nil
            }
            let median = Double(densities[densities.count / 2])
            let beatsPerBar = barTicks / MIDISongSplitter.ppq

            // 1. Fill bars.
            var labels = [Label](repeating: .other, count: n)
            for i in 0..<n {
                if bars[i].isEmpty { labels[i] = .empty; continue }
                guard musical(i) else { continue }
                let half = barTicks / 2
                let toms = count(i, .tom), snares = count(i, .snare)
                let busy = toms >= 3 || snares >= max(6, beatsPerBar + 2) || Double(bars[i].count) >= 1.7 * median
                let busyEnd = count(i, .tom, from: half) >= 2 || count(i, .snare, from: half) >= 4
                var prev = 0.0
                for k in 1...2 where i - k >= 0 && musical(i - k) { prev = max(prev, similarity(i, i - k)) }
                if (busy || busyEnd) && prev < 0.7 && i > 0 { labels[i] = .fill }
            }
            // Also a fill: the bar before a section start (a crash on the one) that is not the groove, be it busier
            // or sparser (a break, a stop, an open hat into the crash). "Not the groove": less alike to the bars one,
            // two or four before than the song's bars usually are to the bar two before.
            func crashOnOne(_ b: Int) -> Bool { bars[b].contains { MIDISongSplitter.voice($0.gm) == .crash && $0.offset < 60 } }
            var usual: [Double] = []
            for i in 2..<n where !bars[i].isEmpty && !bars[i - 2].isEmpty { usual.append(similarity(i, i - 2)) }
            usual.sort()
            let typical = usual.isEmpty ? 0.85 : usual[usual.count / 2]
            let threshold = min(0.92, max(0.6, typical - 0.06))
            // Only where a crash on the one is rare enough to mark sections (not a crash played every bar).
            let crashBars = (0..<n).filter(crashOnOne).count
            let marksSections = Double(crashBars) <= 0.25 * Double(max(1, (0..<n).filter { !bars[$0].isEmpty }.count))
            for i in 1..<max(1, n - 1) where marksSections && labels[i] == .other && crashOnOne(i + 1) {
                var ref = 0.0
                for k in [1, 2, 4] where i - k >= 0 && !bars[i - k].isEmpty && labels[i - k] != .fill {
                    ref = max(ref, similarity(i, i - k))
                }
                if ref < threshold { labels[i] = .fill }
            }

            // 2. Groove families (greedy around medoids, two passes).
            let cands = (0..<n).filter { labels[$0] == .other && musical($0) }
            var medoids: [Int] = []
            var member = [Int: Int]()
            func assign(threshold: Double, create: Bool) {
                member = [:]
                for i in cands {
                    var best = -1, bestSim = 0.0
                    for (f, m) in medoids.enumerated() { let s = similarity(i, m); if s > bestSim { bestSim = s; best = f } }
                    if best >= 0 && bestSim >= threshold { member[i] = best }
                    else if create { medoids.append(i); member[i] = medoids.count - 1 }
                }
            }
            func recenter() {
                var groups = [[Int]](repeating: [], count: medoids.count)
                for i in member.keys.sorted() { groups[member[i]!].append(i) }   // same order every run
                for f in groups.indices where !groups[f].isEmpty {
                    let g = groups[f]
                    medoids[f] = g.max { a, b in
                        g.reduce(0) { $0 + similarity(a, $1) } < g.reduce(0) { $0 + similarity(b, $1) }
                    }!
                }
            }
            assign(threshold: 0.68, create: true)
            recenter()
            assign(threshold: 0.55, create: true)
            recenter()
            assign(threshold: 0.55, create: false)

            // Families whose typical bars are alike are one groove.
            var merged = true
            while merged {
                merged = false
                var sizes = [Int](repeating: 0, count: medoids.count)
                for f in member.values { sizes[f] += 1 }
                let alive = medoids.indices.filter { sizes[$0] > 0 }
                search: for a in alive { for b in alive where b > a && similarity(medoids[a], medoids[b]) >= 0.72 {
                    let (keep, drop) = sizes[a] >= sizes[b] ? (a, b) : (b, a)
                    for (bar, f) in member where f == drop { member[bar] = keep }
                    merged = true
                    break search
                } }
            }

            // Keep families of 3 bars or more (and 4 % of the groove bars), the biggest first.
            var sizes = [Int](repeating: 0, count: medoids.count)
            for f in member.values { sizes[f] += 1 }
            let minSize = max(3, Int((0.04 * Double(cands.count)).rounded()))
            let kept = medoids.indices.filter { sizes[$0] >= minSize }.sorted { sizes[$0] != sizes[$1] ? sizes[$0] > sizes[$1] : $0 < $1 }
            guard !kept.isEmpty else { debug("no groove of \(minSize) bars (families \(sizes), candidates \(cands.count))"); return nil }
            // Each groove bar's family (index into `kept`); bars of dropped families go to the closest kept one.
            var family = [Int](repeating: -1, count: n)
            for i in cands {
                guard let f = member[i] else { continue }
                if let k = kept.firstIndex(of: f) { family[i] = k; continue }
                let (k, s) = kept.enumerated().map { ($0.offset, similarity(i, medoids[$0.element])) }.max { $0.1 < $1.1 }!
                if s >= 0.5 { family[i] = k }
            }

            // Chains: a family that is (almost) always followed by the same other family, which is (almost)
            // always preceded by it, belongs to one longer groove with it (a 2–8 bar phrase of different bars).
            let fc = kept.count
            var next = [[Int]](repeating: [Int](repeating: 0, count: fc), count: fc)
            var outs = [Int](repeating: 0, count: fc), ins = [Int](repeating: 0, count: fc)
            for i in 0..<(n - 1) where family[i] >= 0 && family[i + 1] >= 0 {
                next[family[i]][family[i + 1]] += 1; outs[family[i]] += 1; ins[family[i + 1]] += 1
            }
            func strong(_ a: Int, _ b: Int) -> Bool {
                a != b && next[a][b] >= 2 && Double(next[a][b]) >= 0.7 * Double(outs[a]) && Double(next[a][b]) >= 0.7 * Double(ins[b])
            }
            var chains: [[Int]] = []
            var inChain = [Bool](repeating: false, count: fc)
            let heads = (0..<fc).filter { b in !(0..<fc).contains { strong($0, b) } } + (0..<fc)
            for h in heads where !inChain[h] {
                var chain = [h]; inChain[h] = true
                while chain.count < 8, let b = (0..<fc).first(where: { strong(chain.last!, $0) && !inChain[$0] }) {
                    chain.append(b); inChain[b] = true
                }
                chains.append(chain)
            }
            // A variation bar (A A A A′): a family of its own that is mostly preceded by Y, comes back to Y
            // (or a fill, or ends the run), always sits at the same place in Y's loop and plays much like Y —
            // one family with Y, whose loop then holds the variation. As a part of its own it would cut Y's
            // sections into three-bar pieces and play the variation as a section.
            if ProcessInfo.processInfo.environment["SPLIT_NO_PART_MERGE"] == nil {
                var prev = [[Int]](repeating: [Int](repeating: 0, count: fc), count: fc)
                for i in 1..<n where family[i] >= 0 && family[i - 1] >= 0 {
                    prev[family[i]][family[i - 1]] += 1
                }
                // The first groove bar: the phase every loop is counted from.
                let anchor = (0..<n).first { family[$0] >= 0 } ?? 0
                // Only families that are a chain of their own (the others are already part of a phrase).
                for x in 0..<fc where chains.contains([x]) {
                    guard let y = (0..<fc).filter({ i in i != x && chains.contains { c in c.contains(i) } })
                              .max(by: { prev[x][$0] < prev[x][$1] }),
                          prev[x][y] >= 2, Double(prev[x][y]) >= 0.7 * Double(max(ins[x], 1)),
                          sizes[kept[x]] <= sizes[kept[y]],
                          similarity(medoids[kept[x]], medoids[kept[y]]) >= 0.5 else { continue }
                    let xs = (0..<n).filter { family[$0] == x }
                    let phaseOk = [2, 4, 8].contains { per in Set(xs.map { ($0 - anchor) % per }).count == 1 }
                    let returns = xs.allSatisfy { b in
                        guard let after = (b + 1..<min(n, b + 3)).first(where: { family[$0] >= 0 || labels[$0] == .fill })
                        else { return true }
                        return labels[after] == .fill || family[after] == y
                    }
                    guard phaseOk, returns, let ci = chains.firstIndex(of: [x]) else { continue }
                    chains.remove(at: ci)
                    for i in xs { family[i] = y }
                    sizes[kept[y]] += sizes[kept[x]]
                    debug("variation family \(x) → family \(y) (A A A A′)")
                }
            }
            // Grooves in the order they come; at most maxParts (the most bars).
            let barsOf: ([Int]) -> Int = { c in c.reduce(0) { $0 + sizes[kept[$1]] } }
            let firstOf: ([Int]) -> Int = { c in (0..<n).first { family[$0] >= 0 && c.contains(family[$0]) } ?? n }
            chains = Array(chains.sorted { barsOf($0) != barsOf($1) ? barsOf($0) > barsOf($1) : firstOf($0) < firstOf($1) }
                .prefix(SongStore.maxParts)).sorted { firstOf($0) < firstOf($1) }
            var chainOf = [Int](repeating: -1, count: fc)
            for (c, chain) in chains.enumerated() { for f in chain { chainOf[f] = c } }
            for i in 0..<n where family[i] >= 0 {
                if chainOf[family[i]] >= 0 { labels[i] = .groove(chainOf[family[i]]) }
            }
            var parts = chains.count
            debug("families \(kept.map { sizes[$0] }) of \(cands.count) groove bars; chains \(chains)")

            // 3. Runs of a groove (a fill, an empty or another bar ends a run).
            var runs: [Run] = []
            var i = 0
            while i < n {
                if case .groove(let f) = labels[i] {
                    var j = i + 1
                    while j < n, labels[j] == .groove(f) { j += 1 }
                    runs.append(Run(family: f, start: i, end: j))
                    i = j
                } else { i += 1 }
            }
            guard !runs.isEmpty else { return nil }

            // 3b. Same drums, other harmony: a groove's runs cut where a section starts (a crash on the one, at
            // least 4 bars apart) and the sections grouped by their chords. A group of other chords becomes a part
            // of its own: the same drum groove with the bass and chords of its sections (verse and chorus).
            if let h = harmony {
                let beatsPerBar = barTicks / MIDISongSplitter.ppq
                var sections: [Run] = []
                for r in runs {
                    var cut = r.start
                    for b in (r.start + 1)..<max(r.start + 1, r.end) where marksSections && crashOnOne(b) && b - cut >= 4 && r.end - b >= 4 {
                        sections.append(Run(family: r.family, start: cut, end: b)); cut = b
                    }
                    sections.append(Run(family: r.family, start: cut, end: r.end))
                }
                // Long sections (no crash marks the change): 8-bar phrases.
                sections = sections.flatMap { sec -> [Run] in
                    guard sec.end - sec.start >= 12 else { return [sec] }
                    return stride(from: sec.start, to: sec.end, by: 8).map { Run(family: sec.family, start: $0, end: min($0 + 8, sec.end)) }
                }
                func chordSim(_ a: Run, _ b: Run) -> Double {
                    let len = min(a.end - a.start, b.end - b.start, 8) * beatsPerBar
                    var both = 0, same = 0
                    for k in 0..<len {
                        let x = h[min(a.start * beatsPerBar + k, h.count - 1)], y = h[min(b.start * beatsPerBar + k, h.count - 1)]
                        if x >= 0 && y >= 0 { both += 1; if x == y { same += 1 } }
                    }
                    return both < 8 ? 1 : Double(same) / Double(both)
                }
                var newParts: [(family: Int, sections: [Int])] = []
                for f in 0..<parts {
                    let mine = sections.indices.filter { sections[$0].family == f }
                    var groups: [[Int]] = []
                    let total = mine.reduce(0) { $0 + sections[$1].end - sections[$1].start }
                    if mine.count >= 3 && total >= 16 {
                        for si in mine {
                            if let g = groups.indices.max(by: { chordSim(sections[groups[$0][0]], sections[si]) < chordSim(sections[groups[$1][0]], sections[si]) }),
                               chordSim(sections[groups[g][0]], sections[si]) >= 0.5 {
                                groups[g].append(si)
                            } else { groups.append([si]) }
                        }
                        // A part comes back (verse, chorus): a group of one section, and beyond the three biggest
                        // groups, goes to the group it is closest to.
                        let biggest = Set(groups.indices.sorted { groups[$0].count != groups[$1].count ? groups[$0].count > groups[$1].count : $0 < $1 }.prefix(3))
                        for g in groups.indices.reversed() where groups.count > 1 {
                            if groups[g].count < 2 || !biggest.contains(g) {
                                let moved = groups.remove(at: g)
                                let to = groups.indices.max { chordSim(sections[groups[$0][0]], sections[moved[0]]) < chordSim(sections[groups[$1][0]], sections[moved[0]]) }!
                                groups[to] += moved
                            }
                        }
                    } else { groups = [mine] }
                    for g in groups where !g.isEmpty { newParts.append((f, g.sorted())) }
                }
                if newParts.count > parts && newParts.count <= SongStore.maxParts {
                    newParts.sort { sections[$0.sections[0]].start < sections[$1.sections[0]].start }
                    var newRuns: [Run] = []
                    for (p, part) in newParts.enumerated() {
                        for si in part.sections {
                            newRuns.append(Run(family: p, start: sections[si].start, end: sections[si].end))
                            for b in sections[si].start..<sections[si].end { labels[b] = .groove(p) }
                        }
                    }
                    debug("harmony: \(parts) drum grooves → \(newParts.count) parts")
                    chains = newParts.map { chains[$0.family] }
                    runs = newRuns.sorted { $0.start < $1.start }
                    parts = newParts.count
                }
            }

            // 4. Each groove's pattern: period 1, 2 or 4 bars, its most typical occurrence.
            var grooveWindows: [(start: Int, length: Int, dropCrash: Bool)] = []
            for f in 0..<parts {
                let fr = runs.filter { $0.family == f }
                let chain = chains[f]
                if chain.count > 1 {
                    // A phrase of different bars: its length, from where its first bar comes in chain order.
                    let len = chain.count
                    var windows = fr.flatMap { r in (r.start..<max(r.start, r.end - len + 1)).filter { b in
                        (0..<len).allSatisfy { family[b + $0] == chain[$0] } } }
                    if windows.isEmpty { windows = fr.flatMap { r in (r.start..<r.end).filter { family[$0] == chain[0] && $0 + len <= r.end } } }
                    if let w = windows.first {
                        let pick = windows.count == 1 ? w : windows.max { a, b in
                            windows.reduce(0) { acc, o in acc + (0..<len).reduce(0) { $0 + similarity(a + $1, o + $1) } }
                                < windows.reduce(0) { acc, o in acc + (0..<len).reduce(0) { $0 + similarity(b + $1, o + $1) } }
                        }!
                        let crash = bars[pick].contains { MIDISongSplitter.voice($0.gm) == .crash && $0.offset < 60 }
                        let withCrash = windows.filter { o in bars[o].contains { MIDISongSplitter.voice($0.gm) == .crash && $0.offset < 60 } }.count
                        grooveWindows.append((pick, len, crash && Double(withCrash) < 0.6 * Double(windows.count)))
                        continue
                    }
                }
                func lag(_ l: Int) -> Double? {
                    var sum = 0.0, cnt = 0
                    for r in fr where r.end - r.start > l {
                        for b in r.start..<(r.end - l) { sum += similarity(b, b + l); cnt += 1 }
                    }
                    return cnt >= 2 ? sum / Double(cnt) : nil
                }
                // The period: bars a period apart differ clearly less (by a fifth or more) than bars one apart, and they
                // do differ (a tambourine every other bar makes a 2-bar groove, an exact copy each bar a 1-bar one).
                // Also 8: a 4-bar groove with a variation on bar 4 (A A A A′) kept as one loop after absorption.
                var period = 1
                let m1 = lag(1).map { 1 - $0 }, m2 = lag(2).map { 1 - $0 }, m4 = lag(4).map { 1 - $0 }, m8 = lag(8).map { 1 - $0 }
                debug("part \(f): mismatch at 1, 2, 4, 8 bars \(m1 ?? -1), \(m2 ?? -1), \(m4 ?? -1), \(m8 ?? -1)")
                if let m1, let m2, m1 >= 0.03, m2 <= 0.8 * m1 {
                    period = 2
                    if let m4, m2 >= 0.03, m4 <= 0.8 * m2 {
                        period = 4
                        if let m8, m4 >= 0.03, m8 <= 0.8 * m4 { period = 8 }
                    }
                } else if let m1, let m4, m1 >= 0.03, m4 <= 0.64 * m1 {
                    period = 4
                    if let m8, m4 >= 0.03, m8 <= 0.8 * m4 { period = 8 }
                } else if let m1, let m8, m1 >= 0.03, m8 <= 0.5 * m1 {
                    period = 8
                }
                while period > 1 && !fr.contains(where: { $0.end - $0.start >= period }) { period /= 2 }
                var windows: [Int] = []
                for r in fr { var s = r.start; while s + period <= r.end { windows.append(s); s += period } }
                if windows.isEmpty { windows = [fr[0].start]; period = 1 }
                func windowSim(_ a: Int, _ b: Int) -> Double {
                    (0..<period).reduce(0) { $0 + similarity(a + $1, b + $1) } / Double(period)
                }
                let pick = windows.count == 1 ? windows[0] : windows.max { a, b in
                    windows.reduce(0) { $0 + ($1 == a ? 0 : windowSim(a, $1)) } < windows.reduce(0) { $0 + ($1 == b ? 0 : windowSim(b, $1)) }
                }!
                // A crash on the one that most occurrences don't have: it marks the section start, not the loop.
                let withCrash = windows.filter { crashOnOne($0) }.count
                grooveWindows.append((pick, period, crashOnOne(pick) && Double(withCrash) < 0.6 * Double(windows.count)))
            }

            // 4b. Same accompaniment → one part: drums, bass and chords of the two loops match, over the longer
            // of them, and each part really plays its loop all through its sections. Without that last test a
            // verse and a chorus that share one bar of a bass vamp would merge although they differ over eight.
            if ProcessInfo.processInfo.environment["SPLIT_NO_PART_MERGE"] == nil, parts > 1 {
                let beatsPerBarMerge = barTicks / MIDISongSplitter.ppq
                /// The two loops bar by bar, the shorter one played again (4 bars against 2: 2 rounds of it).
                func loopBars(_ a: Int, _ b: Int) -> [(Int, Int)]? {
                    let wa = grooveWindows[a], wb = grooveWindows[b]
                    let len = max(wa.length, wb.length)
                    guard wa.length > 0, wb.length > 0, len % wa.length == 0, len % wb.length == 0 else { return nil }
                    return (0..<len).map { (wa.start + $0 % wa.length, wb.start + $0 % wb.length) }
                }
                func drumWindowSim(_ a: Int, _ b: Int) -> Double {
                    guard let pairs = loopBars(a, b), !pairs.isEmpty else { return 0 }
                    return pairs.reduce(0.0) { $0 + similarity($1.0, $1.1) } / Double(pairs.count)
                }
                /// One bar's bass as (offset in the bar, pitch), in time order.
                var bassBarCache: [Int: [(on: Int, pitch: Int)]] = [:]
                func bassBar(_ i: Int) -> [(on: Int, pitch: Int)] {
                    if let c = bassBarCache[i] { return c }
                    let from = barStart(i)
                    let v = bass.filter { $0.tick + 20 >= from && $0.tick + 20 < from + barTicks }
                        .map { (on: $0.tick - from, pitch: $0.pitch) }
                        .sorted { $0.on != $1.on ? $0.on < $1.on : $0.pitch < $1.pitch }
                    bassBarCache[i] = v
                    return v
                }
                func bassBarEqual(_ a: Int, _ b: Int) -> Bool {
                    let x = bassBar(a), y = bassBar(b)
                    guard x.count == y.count else { return false }
                    return zip(x, y).allSatisfy { abs($0.on - $1.on) <= 40 && $0.pitch == $1.pitch }
                }
                /// The chords of two bars agree (a beat without harmony on either side says nothing).
                func chordBarEqual(_ a: Int, _ b: Int) -> Bool {
                    guard let h = harmony else { return true }
                    return (0..<beatsPerBarMerge).allSatisfy { k in
                        let x = h[min(a * beatsPerBarMerge + k, h.count - 1)]
                        let y = h[min(b * beatsPerBarMerge + k, h.count - 1)]
                        return x < 0 || y < 0 || x == y
                    }
                }
                func bassWindowEqual(_ a: Int, _ b: Int) -> Bool {
                    guard let pairs = loopBars(a, b), !pairs.isEmpty else { return false }
                    return pairs.allSatisfy { bassBarEqual($0.0, $0.1) }
                }
                func chordWindowEqual(_ a: Int, _ b: Int) -> Bool {
                    guard let pairs = loopBars(a, b), !pairs.isEmpty else { return false }
                    return pairs.allSatisfy { chordBarEqual($0.0, $0.1) }
                }
                /// The two parts play the same over their sections, not only in the loop window: the first bars of
                /// their longest sections have the same bass and chords. A verse and a chorus can share one bar
                /// of a bass vamp and go their own ways over eight — the window alone would merge them.
                func sectionsAgree(_ a: Int, _ b: Int) -> Bool {
                    guard let ra = runs.filter({ $0.family == a }).max(by: { $0.end - $0.start < $1.end - $1.start }),
                          let rb = runs.filter({ $0.family == b }).max(by: { $0.end - $0.start < $1.end - $1.start })
                    else { return false }
                    let len = min(ra.end - ra.start, rb.end - rb.start, 8)
                    guard len >= 2 else { return true }   // too short to tell: the loop windows decide
                    let same = (0..<len).filter { bassBarEqual(ra.start + $0, rb.start + $0)
                                                  && chordBarEqual(ra.start + $0, rb.start + $0) }.count
                    let wa = grooveWindows[a], wb = grooveWindows[b]
                    let ownA = (0..<len).filter { bassBarEqual(ra.start + $0, wa.start + $0 % wa.length)
                                                  && chordBarEqual(ra.start + $0, wa.start + $0 % wa.length) }.count
                    let ownB = (0..<len).filter { bassBarEqual(rb.start + $0, wb.start + $0 % wb.length)
                                                  && chordBarEqual(rb.start + $0, wb.start + $0 % wb.length) }.count
                    let bassOnly = (0..<len).filter { bassBarEqual(ra.start + $0, rb.start + $0) }.count
                    let chordOnly = (0..<len).filter { chordBarEqual(ra.start + $0, rb.start + $0) }.count
                    debug("merge? parts \(a)/\(b): sections \(ra.start)–\(ra.end) and \(rb.start)–\(rb.end) "
                          + "agree \(same)/\(len) bass \(bassOnly) chords \(chordOnly) ownloop \(ownA)/\(ownB)")
                    return Double(same) >= 0.75 * Double(len)
                }
                var map = Array(0..<parts)
                for a in 0..<parts where map[a] == a {
                    for b in (a + 1)..<parts where map[b] == b {
                        guard drumWindowSim(a, b) >= 0.9, bassWindowEqual(a, b), chordWindowEqual(a, b),
                              sectionsAgree(a, b) else { continue }
                        // The earlier part survives (the form keeps its order) and takes the longer of the loops.
                        if grooveWindows[b].length > grooveWindows[a].length { grooveWindows[a] = grooveWindows[b] }
                        map[b] = a
                        debug("merge part \(b) → \(a) (same drums, bass and chords)")
                    }
                }
                // Collapse transitive merges and renumber 0…k-1 in first-occurrence order.
                for i in map.indices {
                    var k = i
                    while map[k] != k { k = map[k] }
                    map[i] = k
                }
                var order: [Int] = []
                for i in 0..<parts where map[i] == i { order.append(i) }
                if order.count < parts {
                    let remap = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
                    let newMap = map.map { remap[$0]! }
                    grooveWindows = order.map { grooveWindows[$0] }
                    chains = order.map { chains[$0] }
                    for i in 0..<n {
                        if case .groove(let f) = labels[i] { labels[i] = .groove(newMap[f]) }
                    }
                    runs = runs.map { Run(family: newMap[$0.family], start: $0.start, end: $0.end) }
                    // Join adjacent runs of the same part.
                    var joined: [Run] = []
                    for r in runs.sorted(by: { $0.start < $1.start }) {
                        if let last = joined.last, last.family == r.family, last.end == r.start {
                            joined[joined.count - 1].end = r.end
                        } else { joined.append(r) }
                    }
                    runs = joined
                    parts = order.count
                    debug("parts after merge: \(parts)")
                }
            }

            // 5. Fills per groove (the fills that end its runs), the transition (fills between different grooves).
            var fillsOf = [[Int]](repeating: [], count: parts)
            var between: [Int] = []
            for i in 0..<n where labels[i] == .fill {
                var prev: Int?, next: Int?
                for k in stride(from: i - 1, through: max(0, i - 2), by: -1) { if case .groove(let f) = labels[k] { prev = f; break } }
                for k in (i + 1)..<min(n, i + 3) { if case .groove(let f) = labels[k] { next = f; break } }
                if let p = prev { fillsOf[p].append(i) } else if let q = next { fillsOf[q].append(i) }
                if let p = prev, let q = next, p != q { between.append(i) }
            }
            func clusters(_ list: [Int], limit: Int) -> [Int] {
                var groups: [[Int]] = []
                for b in list {
                    if let g = groups.firstIndex(where: { similarity($0[0], b) >= 0.8 }) { groups[g].append(b) } else { groups.append([b]) }
                }
                return groups.sorted { $0.count != $1.count ? $0.count > $1.count : $0[0] < $1[0] }.prefix(limit).map { g in
                    g.max { a, b in g.reduce(0) { $0 + similarity(a, $1) } < g.reduce(0) { $0 + similarity(b, $1) } }!
                }
            }
            var partFills = fillsOf.map { clusters($0, limit: 4) }
            let common = clusters(fillsOf.flatMap { $0 }, limit: 2)
            for f in 0..<parts where partFills[f].isEmpty { partFills[f] = common }
            let transitionBar = clusters(between, limit: 1).first

            // 6. Intro and ending.
            let firstRun = runs.first!.start, lastRun = runs.last!.end
            let firstNote = (0..<n).first { !bars[$0].isEmpty } ?? 0
            let introStart = max(firstNote, firstRun - 8)
            let intro = firstRun > introStart && (introStart..<firstRun).reduce(0, { $0 + bars[$1].count }) >= 2
                ? (introStart, firstRun - introStart) : nil
            let lastNote = (0..<n).last { !bars[$0].isEmpty } ?? n - 1
            let ending = lastNote >= lastRun ? (lastRun, min(4, lastNote - lastRun + 1)) : nil

            // 7. Percussion layers: an instrument heard in an eighth of the groove bars or more (a tambourine only in
            // the chorus too; its layer rests in the other parts).
            let grooveBars = (0..<n).filter { if case .groove = labels[$0] { return true }; return false }
            var layers: [PercussionInstrument] = []
            // A clap only when there is a snare too: a clap that is the backbeat itself stays in the drums.
            let withSnare = grooveBars.filter { count($0, .snare) > 0 }.count
            for inst in [PercussionInstrument.shaker, .tambourine, .clap] {
                if inst == .clap && Double(withSnare) < 0.5 * Double(grooveBars.count) { continue }
                let notes = MIDISongSplitter.layerNotes[inst]!
                let with = grooveBars.filter { b in bars[b].contains { notes.contains($0.gm) } }.count
                if Double(with) >= 0.12 * Double(grooveBars.count) { layers.append(inst) }
            }
            let layerGM = layers.reduce(into: Set<Int>()) { $0.formUnion(MIDISongSplitter.layerNotes[$1]!) }

            // 8. Files: drums and bass of each section; the layers' notes in files of the same names.
            var files: [SongLibrary.ImportedFile] = [], percFiles: [SongLibrary.ImportedFile] = []
            var bassChords: [String: String] = [:]
            /// The chord a bass note at `tick` was played over (`BassChord`): the song's chord on its beat, else the
            /// one before it (a beat without harmony), else the next.
            func chord(at tick: Int) -> BassChord? {
                guard let h = harmony, !h.isEmpty else { return nil }
                let b = min(max((tick - originTick) / MIDISongSplitter.ppq, 0), h.count - 1)
                let code = h[b] >= 0 ? h[b] : (h[..<b].last { $0 >= 0 } ?? h[b...].first { $0 >= 0 } ?? -1)
                return code >= 0 ? BassChord(root: code % 12, quality: code >= 12 ? .minor : .major) : nil
            }
            let signature = self.signature()
            func add(_ name: String, bar: Int, bars count: Int, dropCrash: Bool = false) -> Bool {
                let from = barStart(bar), to = barStart(bar + count)
                var drumEvents: [SeqEvent] = [], percEvents: [SeqEvent] = []
                for note in drums where note.tick + 20 >= from && note.tick + 20 < to {
                    guard let d = Drum.fromGM(UInt8(note.pitch)) else { continue }
                    let t = Int32(max(0, note.tick - from))
                    if dropCrash && t < 60 && MIDISongSplitter.voice(note.pitch) == .crash { continue }
                    let e = SeqEvent(tick: t, drum: UInt8(d.rawValue), velocity: UInt8(min(max(note.velocity, 1), 127)))
                    if layerGM.contains(note.pitch) { percEvents.append(e) } else { drumEvents.append(e) }
                }
                guard !drumEvents.isEmpty || !percEvents.isEmpty else { return false }
                let length = to - from
                let bassEvents = bass.filter { $0.tick + 20 >= from && $0.tick + 20 < to }.map { b -> BassEvent in
                    let on = max(0, b.tick - from)
                    // As the song plays it, with the chord it was played over (Bass Follow moves it from there).
                    return BassEvent(tick: Int32(on), note: UInt8(b.pitch), velocity: UInt8(min(max(b.velocity, 1), 127)),
                                     durationTicks: Int32(max(1, min(b.end - from, length) - on)), chord: chord(at: b.tick))
                }
                let bassPattern = bassEvents.isEmpty ? nil : BassPattern(events: bassEvents, length: length)
                if let bp = bassPattern {
                    let names = BassChord.names(of: bp)
                    if !names.isEmpty { bassChords[name] = names }
                }
                files.append(.init(name: name, data: MIDIWriter.drumFile(PatternData(events: drumEvents, length: length),
                    tempo: tempo, signature: signature, barTicks: barTicks, beatTicks: MIDISongSplitter.ppq, bass: bassPattern)))
                if !percEvents.isEmpty {
                    percFiles.append(.init(name: name, data: MIDIWriter.drumFile(PatternData(events: percEvents, length: length),
                        tempo: tempo, signature: signature, barTicks: barTicks, beatTicks: MIDISongSplitter.ppq)))
                }
                return true
            }
            func hasBass(_ bar: Int, _ count: Int) -> Bool {
                let from = barStart(bar), to = barStart(bar + count)
                return bass.contains { $0.tick + 20 >= from && $0.tick + 20 < to }
            }

            let letters = Array("ABCDEFGH")
            var layoutParts: [MIDISongImporter.SongLayout.Part] = []
            var fillCount = 0
            for f in 0..<parts {
                let w = grooveWindows[f]
                let main = "Groove \(letters[f]).mid"
                guard add(main, bar: w.start, bars: w.length, dropCrash: w.dropCrash) else { continue }
                var fills: [String] = [], fillBass: [String] = []
                for (k, b) in partFills[f].enumerated() {
                    let name = "Groove \(letters[f]) Fill \(k + 1).mid"
                    if add(name, bar: b, bars: 1) { fills.append(name); fillBass.append(hasBass(b, 1) ? name : ""); fillCount += 1 }
                }
                // Each section's bass named by its file (the file's own bass), so its chords apply (`bassChords`).
                var part = MIDISongImporter.SongLayout.Part(main: main, fills: fills, bass: hasBass(w.start, w.length) ? main : nil,
                                                            fillBass: fillBass.contains { !$0.isEmpty } ? fillBass : nil)
                part.chords = harmony.map { chordText($0, from: w.start * beatsPerBar, beats: w.length * beatsPerBar) }
                layoutParts.append(part)
            }
            guard !layoutParts.isEmpty else { return nil }
            var layout = MIDISongImporter.SongLayout(parts: layoutParts)
            if let (b, c) = intro, add("Intro.mid", bar: b, bars: c) {
                layout.intro = "Intro.mid"
                if hasBass(b, c) { layout.introBass = "Intro.mid" }
            }
            if let b = transitionBar, add("Transition.mid", bar: b, bars: 1) {
                layout.transition = "Transition.mid"
                if hasBass(b, 1) { layout.transitionBass = "Transition.mid" }
            }
            if let (b, c) = ending, add("Ending.mid", bar: b, bars: c) {
                layout.outro = "Ending.mid"
                if hasBass(b, c) { layout.outroBass = "Ending.mid" }
            }
            if !bassChords.isEmpty { layout.bassChords = bassChords }
            // The section start crash left the loops: play it after fills (and after the intro, automatic).
            layout.fillCrash = true

            // 9. Bass Follow: key, chords and form.
            var key: String?
            let beatsPerBarForm = barTicks / MIDISongSplitter.ppq
            if let h = harmony {
                if let k = keyOf() { layout.bassRoot = k.root; key = LiveChord(root: k.root, minor: k.minor).name }
                var shares: [String: Float] = [:]
                let named = h.filter { $0 >= 0 }
                for c in named { shares[Analysis.chordName(c), default: 0] += 1 }
                let total = Float(max(named.count, 1))
                layout.chords = shares.filter { $0.value / total >= 0.02 }.mapValues { (($0 / total) * 1000).rounded() / 1000 }
                // The form is the song bar by bar from its first groove bar (where PedalBeat counts the song's
                // beats; the intro is before it): each section runs up to the next one, so its fills, a
                // transition or a break belong to it, and bars without chords keep their length ("N"). A gap would
                // let the prediction run ahead of the song by its length at every fill.
                // Bass Ahead: name sections Intro / Verse / Chorus / Bridge / Instrumental / Outro (not "Groove A"),
                // by chord-phrase kinds — same idea as Tools/laneextract songbass.song_form.
                layout.form = namedSongForm(h, runs: runs, intro: intro, ending: ending, beatsPerBar: beatsPerBarForm)
            } else if reference != nil {
                // A local Ultimate Guitar match can still name the form when the MIDI has no pitched harmony.
                let empty = [Int](repeating: -1, count: bars.count * beatsPerBarForm)
                layout.form = namedSongForm(empty, runs: runs, intro: intro, ending: ending, beatsPerBar: beatsPerBarForm)
            }

            let summary = Summary(title: title, tempo: tempo, signature: signature, bars: n, parts: layoutParts.count,
                                  partBars: grooveWindows.map(\.length), partUse: (0..<parts).map { p in
                                      runs.filter { $0.family == p }.reduce(0) { $0 + $1.end - $1.start } },
                                  fills: fillCount, intro: layout.intro != nil,
                                  transition: layout.transition != nil, ending: layout.outro != nil, bass: !bass.isEmpty,
                                  percussion: layers, key: key, chords: layout.chords?.count ?? 0,
                                  formStartTick: barStart(runs.first?.start ?? 0), barTicks: barTicks)
            // Words of the form bars only (Ultimate Guitar offline naming); never stored in song packs.
            var formWords: [[String]]? = nil
            if let words = barWords, let first = runs.first, let last = runs.last, last.end > first.start {
                let slice = Array(words[first.start..<min(last.end, words.count)])
                if slice.contains(where: { !$0.isEmpty }) { formWords = slice }
            }
            return Result(title: title, artist: artist, files: files, layout: layout, percussionFiles: percFiles,
                          percussion: layers, summary: summary, formWords: formWords)
        }

        /// The time signature; 4/4 with mostly triplet off-beats is PedalBeat's "12/8" (a shuffle).
        func signature() -> String {
            guard num == 4 && den == 4 else { return "\(num)/\(den)" }
            var triplet = 0, straight = 0
            for n in drums where [.hat, .ride, .snare].contains(MIDISongSplitter.voice(n.pitch)) {
                let pos = ((n.tick - originTick) % MIDISongSplitter.ppq + MIDISongSplitter.ppq) % MIDISongSplitter.ppq
                if abs(pos - 160) <= 25 || abs(pos - 320) <= 25 { triplet += 1 }
                else if abs(pos - 240) <= 25 || abs(pos - 120) <= 20 || abs(pos - 360) <= 20 { straight += 1 }
            }
            return triplet > 40 && Double(triplet) > 1.5 * Double(straight) ? "12/8" : "4/4"
        }

        // MARK: Harmony

        /// The chord of every beat (root + 12 × minor; -1 = none) from the pitched instruments.
        lazy var harmony: [Int]? = {
            guard pitched.count >= 32 else { return nil }
            let beat = MIDISongSplitter.ppq
            let beats = bars.count * (barTicks / beat)
            var chroma = [[Double]](repeating: [Double](repeating: 0, count: 12), count: beats)
            var lowest = [Int](repeating: 128, count: beats)
            for note in pitched {
                let a = note.tick - originTick, z = note.end - originTick
                guard z > 0 else { continue }
                var b = max(0, a / beat)
                while b < beats && b * beat < z {
                    let overlap = min(z, (b + 1) * beat) - max(a, b * beat)
                    if overlap > 0 {
                        let w = Double(overlap) / Double(beat) * (note.pitch < 52 ? 1.5 : 1)
                        chroma[b][note.pitch % 12] += w
                        if overlap > beat / 3 { lowest[b] = min(lowest[b], note.pitch) }
                    }
                    b += 1
                }
            }
            // Each beat's fit to the 24 triads (0…1; sevenths and ninths neither help nor hurt, so jazz voicings
            // keep their chord), then the chord sequence with the best fit minus a cost per change (Viterbi):
            // stable chords instead of one per passing note.
            let states = 25   // 0…23 chords, 24 = no chord
            var fit = [[Double]](repeating: [Double](repeating: 0, count: states), count: beats)
            for b in 0..<beats {
                let c = chroma[b], total = c.reduce(0, +)
                guard total >= 0.5 else { fit[b][24] = 1; continue }
                for root in 0..<12 {
                    for minor in [false, true] {
                        let third = (root + (minor ? 3 : 4)) % 12, fifth = (root + 7) % 12
                        let neutral = [(root + 10) % 12, (root + 11) % 12, (root + 2) % 12]
                        let inChord = c[root] + 0.8 * c[third] + 0.7 * c[fifth]
                        let outside = total - c[root] - c[third] - c[fifth] - neutral.reduce(0) { $0 + c[$1] }
                        var score = (inChord - 0.5 * outside) / total
                        if lowest[b] < 128 && lowest[b] % 12 == root { score += 0.25 }
                        fit[b][root + (minor ? 12 : 0)] = max(0, score)
                    }
                }
                fit[b][24] = 0.2
            }
            let change = 0.35
            var best = fit[0], back = [[Int]](repeating: [Int](repeating: 0, count: states), count: beats)
            for b in 1..<max(1, beats) {
                let top = best.indices.max { best[$0] < best[$1] }!
                var next = [Double](repeating: 0, count: states)
                for c in 0..<states {
                    let stay = best[c], move = best[top] - change
                    if stay >= move { next[c] = stay + fit[b][c]; back[b][c] = c } else { next[c] = move + fit[b][c]; back[b][c] = top }
                }
                best = next
            }
            var chords = [Int](repeating: -1, count: beats)
            var state = best.indices.max { best[$0] < best[$1] }!
            for b in stride(from: beats - 1, through: 0, by: -1) {
                chords[b] = state == 24 ? -1 : state
                state = back[b][state]
            }
            return chords.contains { $0 >= 0 } ? chords : nil
        }()

        /// The song's sections as its marker events name them (bar, label, display name), when at least two markers name
        /// a section (Intro, Verse, Pre-Chorus, Chorus, Bridge, Solo, Instrumental, Outro); other markers are ignored.
        lazy var sectionMarkers: [(bar: Int, label: String, name: String, own: String?)]? = {
            let kinds: [(pattern: String, label: String, name: String)] = [
                ("pre.?chorus|pre.?refrain|build", "part", "Pre-Chorus"), ("chorus|refrain|hook", "chorus", "Chorus"),
                ("verse|strophe|couplet", "verse", "Verse"), ("bridge|middle 8|middle eight", "bridge", "Bridge"),
                ("solo", "solo", "Solo"), ("instrumental|interlude|break", "instrumental", "Instrumental"),
                ("intro", "intro", "Intro"), ("outro|ending|coda|fade|harmon", "outro", "Outro"),
            ]
            var out: [(bar: Int, label: String, name: String, own: String?)] = []
            for m in midi.markers.sorted(by: { $0.tick < $1.tick }) {
                let text = m.text.lowercased()
                guard let k = kinds.first(where: { text.range(of: $0.pattern, options: .regularExpression) != nil }) else { continue }
                // On the nearest bar line (a marker a little early or late still starts its bar).
                let bar = Int((Double(m.tick - originTick) / Double(barTicks)).rounded())
                // The marker's own name when it numbers the section ("Verse 3", "Chorus 2").
                let trimmed = m.text.trimmingCharacters(in: .whitespacesAndNewlines)
                let own = trimmed.range(of: #"\d"#, options: .regularExpression) != nil && trimmed.count <= 24 ? trimmed : nil
                if let last = out.last, last.bar == bar { out[out.count - 1] = (bar, k.label, k.name, own); continue }
                out.append((bar, k.label, k.name, own))
            }
            return out.count >= 2 ? out : nil
        }()

        /// The words sung in each bar (lowercase, letters only), from the lyric events. Nil with fewer than 50 events.
        lazy var barWords: [[String]]? = {
            guard midi.lyrics.count >= 50 else { return nil }
            var text = [String](repeating: "", count: bars.count)
            for l in midi.lyrics {
                let bar = (l.tick - originTick) / barTicks
                guard text.indices.contains(bar) else { continue }
                // Karaoke: "/" and "\\" start a line; syllables of a word come without a space between them.
                text[bar] += l.text.replacingOccurrences(of: "/", with: " ").replacingOccurrences(of: "\\", with: " ")
            }
            return text.map { t -> [String] in
                var clean = ""
                for u in t.lowercased().unicodeScalars {
                    clean.unicodeScalars.append(CharacterSet.letters.contains(u) ? u : " ")
                }
                return clean.split(separator: " ").map(String.init)
            }
        }()

        /// The sung melody's notes: the channel whose notes start where the lyric syllables do (karaoke files), else the
        /// tracks named for the voice or the melody (Vocal, Voice, Melody, Lead …). Nil without either.
        lazy var melodyNotes: [Note]? = {
            if midi.lyrics.count >= 20 {
                var onsets: [Int: Set<Int>] = [:]
                for n in pitched { onsets[n.channel, default: []].insert(n.tick / 30) }
                let hit = onsets.mapValues { on in
                    midi.lyrics.filter { on.contains($0.tick / 30) || on.contains($0.tick / 30 - 1) || on.contains($0.tick / 30 + 1) }.count
                }
                if let best = hit.sorted(by: { ($0.value, -$0.key) > ($1.value, -$1.key) }).first,
                   best.value * 2 >= midi.lyrics.count {
                    return pitched.filter { $0.channel == best.key }
                }
            }
            let pattern = try! NSRegularExpression(pattern: "voc|voice|melod|lead|sing|vox|lyric", options: .caseInsensitive)
            let tracks = Set(midi.trackNames.filter { name in
                pattern.firstMatch(in: name.value, range: NSRange(name.value.startIndex..., in: name.value)) != nil
            }.map(\.key))
            let notes = pitched.filter { tracks.contains($0.track) }
            return notes.count >= 32 ? notes : nil
        }()

        /// Section-kind model inputs, per kind of phrase (see `SectionKindModel`): where and how often the kind comes,
        /// how loud and full the band plays it against the whole song, how high and dense the melody, how much of its
        /// words come back, its chords. `pieces`: the song's phrases from its first chord (kind nil = none).
        func kindFeatures(_ pieces: [(start: Int, end: Int, kind: Int?)], formStart: Int, h: [Int],
                          beatsPerBar: Int, runs: [Run]) -> [Int: [Double]] {
            guard let first = pieces.first, let last = pieces.last, last.end > first.start else { return [:] }
            let songBars = Double(last.end - first.start)
            // Per bar: drum hits and their loudness, other notes and theirs, melody pitch and notes, words.
            let n = bars.count
            var drumHits = [Double](repeating: 0, count: n), drumVel = [Double](repeating: 0, count: n)
            var notes = [Double](repeating: 0, count: n), noteVel = [Double](repeating: 0, count: n)
            var melPitch = [Double](repeating: 0, count: n), melNotes = [Double](repeating: 0, count: n)
            func bar(_ tick: Int) -> Int? { let b = (tick - originTick) / barTicks; return b >= 0 && b < n ? b : nil }
            // Drum voices per bar: kick, snare, closed hat, open hat, ride, crash, toms.
            let voices: [Voice] = [.kick, .snare, .hat, .openHat, .ride, .crash, .tom]
            var voice = [[Double]](repeating: [Double](repeating: 0, count: n), count: voices.count)
            for d in drums {
                guard let b = bar(d.tick) else { continue }
                drumHits[b] += 1; drumVel[b] += Double(d.velocity)
                if let v = voices.firstIndex(of: MIDISongSplitter.voice(d.pitch)) { voice[v][b] += 1 }
            }
            var bassNotes = [Double](repeating: 0, count: n)
            for x in bass { if let b = bar(x.tick) { bassNotes[b] += 1 } }
            // Chord changes per bar.
            var changes = [Double](repeating: 0, count: n)
            for i in 1..<max(h.count, 1) where h[i] != h[i - 1] && h[i] >= 0 { let b = i / beatsPerBar; if b < n { changes[b] += 1 } }
            // The song's title words (3 letters and more), for the words sung in a kind.
            let titleWords = Set(title.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init).filter { $0.count >= 3 }
                .filter { !["the", "and", "for", "you", "fm", "mid", "lmd", "mw", "bm"].contains($0) })
            for p in pitched { if let b = bar(p.tick) { notes[b] += 1; noteVel[b] += Double(p.velocity) } }
            let melody = melodyNotes
            for m in melody ?? [] { if let b = bar(m.tick) { melNotes[b] += 1; melPitch[b] += Double(m.pitch) } }
            let words = barWords
            let key = keyOf()
            func mean(_ v: [Double], _ r: Range<Int>) -> Double {
                let r = max(0, r.lowerBound)..<min(n, r.upperBound)
                return r.isEmpty ? 0 : r.reduce(0) { $0 + v[$1] } / Double(r.count)
            }
            let all = first.start..<last.end
            let songDrums = max(mean(drumHits, all), 0.01), songNotes = max(mean(notes, all), 0.01)
            let songDrumVel = max(drumHits[all.clamped(to: 0..<n)].reduce(0, +), 1)
            let songNoteVel = max(notes[all.clamped(to: 0..<n)].reduce(0, +), 1)
            let dv = drumVel[all.clamped(to: 0..<n)].reduce(0, +) / songDrumVel
            let nv = noteVel[all.clamped(to: 0..<n)].reduce(0, +) / songNoteVel
            let melAll = melNotes[all.clamped(to: 0..<n)].reduce(0, +)
            let melMean = melAll > 0 ? melPitch[all.clamped(to: 0..<n)].reduce(0, +) / melAll : 0
            let songMel = max(mean(melNotes, all), 0.01)
            func text(_ p: (start: Int, end: Int, kind: Int?)) -> Set<String> {
                guard let words else { return [] }
                return Set((p.start..<p.end).flatMap { words.indices.contains($0) ? words[$0] : [] })
            }
            let texts = pieces.map(text)
            var repeats = [Double](repeating: 0, count: pieces.count)
            for i in pieces.indices where texts[i].count >= 4 {
                for j in pieces.indices where j != i && texts[j].count >= 4 {
                    let inter = Double(texts[i].intersection(texts[j]).count), uni = Double(texts[i].union(texts[j]).count)
                    repeats[i] = max(repeats[i], inter / uni)
                }
            }
            let wordCount = (0..<n).map { b -> Double in
                guard let words, words.indices.contains(b) else { return 0 }
                return Double(words[b].count)
            }
            let songWords = max(mean(wordCount, all), 0.01)
            let mainFamily = runs.reduce(into: [Int: Int]()) { $0[$1.family, default: 0] += $1.end - $1.start }
                .max { ($0.value, -$0.key) < ($1.value, -$1.key) }?.key ?? 0
            // Kinds in the order they first come; repeated ones counted apart.
            var order: [Int] = [], repeatedOrder: [Int: Int] = [:]
            var count: [Int: Int] = [:]
            for p in pieces { if let k = p.kind { count[k, default: 0] += 1 } }
            for p in pieces { if let k = p.kind, !order.contains(k) { order.append(k); if count[k]! > 1 { repeatedOrder[k] = repeatedOrder.count } } }
            var out: [Int: [Double]] = [:]
            for k in order {
                let mine = pieces.indices.filter { pieces[$0].kind == k }
                let ps = mine.map { pieces[$0] }
                let barsK = ps.reduce(0) { $0 + $1.end - $1.start }
                func avg(_ f: ((start: Int, end: Int, kind: Int?)) -> Double) -> Double { ps.reduce(0) { $0 + f($1) } / Double(ps.count) }
                let pos = ps.map { Double($0.start - first.start) / songBars }
                var runLen = 0.0, run = 0, runs2 = 0
                for p in pieces { if p.kind == k { run += 1 } else if run > 0 { runLen += Double(run); runs2 += 1; run = 0 } }
                if run > 0 { runLen += Double(run); runs2 += 1 }
                let kDrumHits = ps.reduce(0.0) { acc, p in acc + (p.start..<p.end).reduce(0) { $0 + (($1 >= 0 && $1 < n) ? drumHits[$1] : 0) } }
                let kDrumVel = ps.reduce(0.0) { acc, p in acc + (p.start..<p.end).reduce(0) { $0 + (($1 >= 0 && $1 < n) ? drumVel[$1] : 0) } }
                let kNotes = ps.reduce(0.0) { acc, p in acc + (p.start..<p.end).reduce(0) { $0 + (($1 >= 0 && $1 < n) ? notes[$1] : 0) } }
                let kNoteVel = ps.reduce(0.0) { acc, p in acc + (p.start..<p.end).reduce(0) { $0 + (($1 >= 0 && $1 < n) ? noteVel[$1] : 0) } }
                let kMel = ps.reduce(0.0) { acc, p in acc + (p.start..<p.end).reduce(0) { $0 + (($1 >= 0 && $1 < n) ? melNotes[$1] : 0) } }
                let kMelPitch = ps.reduce(0.0) { acc, p in acc + (p.start..<p.end).reduce(0) { $0 + (($1 >= 0 && $1 < n) ? melPitch[$1] : 0) } }
                let kWords = ps.reduce(0.0) { acc, p in acc + (p.start..<p.end).reduce(0) { $0 + (($1 >= 0 && $1 < n) ? wordCount[$1] : 0) } }
                // Chords: how many different ones, and whether the phrase starts on the key's tonic.
                let codes = (ps[0].start..<ps[0].end).flatMap { b in (0..<beatsPerBar).compactMap { i -> Int? in
                    let x = b * beatsPerBar + i; return h.indices.contains(x) && h[x] >= 0 ? h[x] : nil } }
                let tonicStart = avg { p in
                    let x = p.start * beatsPerBar
                    return key.map { k in h.indices.contains(x) && h[x] >= 0 && h[x] % 12 == k.root ? 1 : 0 } ?? 0
                }
                let sungPieces = mine.filter { texts[$0].count >= 4 }
                let familyOff = avg { p in
                    var other = 0
                    for b in p.start..<p.end { if let r = runs.last(where: { $0.start <= b }), r.family != mainFamily { other += 1 } }
                    return Double(other) / Double(max(p.end - p.start, 1))
                }
                func sum(_ v: [Double]) -> Double { ps.reduce(0.0) { acc, p in acc + (p.start..<p.end).reduce(0) { $0 + (($1 >= 0 && $1 < n) ? v[$1] : 0) } } }
                func rel(_ v: [Double]) -> Double { sum(v) / Double(barsK) / max(mean(v, all), 0.01) }
                let cymbals = max(sum(voice[2]) + sum(voice[3]) + sum(voice[4]), 1)
                let titleHits = ps.reduce(0.0) { acc, p in acc + Double(text(p).intersection(titleWords).count) }
                out[k] = [
                    Double(ps.count),                                        // 0 pieces
                    Double(barsK) / songBars,                                // 1 share of the song
                    Double(barsK) / Double(ps.count),                        // 2 bars a piece
                    pos.first ?? 0,                                          // 3 first comes (0…1)
                    pos.reduce(0, +) / Double(pos.count),                    // 4 mean position
                    pos.last ?? 0,                                           // 5 last comes
                    Double(repeatedOrder[k] ?? -1),                          // 6 order among the repeated kinds
                    runs2 > 0 ? runLen / Double(runs2) : 1,                  // 7 pieces in a row
                    kDrumHits / Double(barsK) / songDrums,                   // 8 drum hits vs the song
                    kDrumHits > 0 ? kDrumVel / kDrumHits / max(dv, 1) : 0,   // 9 drum loudness vs the song
                    kNotes / Double(barsK) / songNotes,                      // 10 other notes vs the song
                    kNotes > 0 ? kNoteVel / kNotes / max(nv, 1) : 0,         // 11 their loudness vs the song
                    melody == nil ? 0 : 1,                                   // 12 has a melody
                    kMel > 0 ? kMelPitch / kMel - melMean : 0,               // 13 melody height vs the song (semitones)
                    kMel / Double(barsK) / songMel,                          // 14 melody notes vs the song
                    words == nil ? 0 : 1,                                    // 15 has words
                    sungPieces.isEmpty ? 0 : sungPieces.reduce(0) { $0 + repeats[$1] } / Double(sungPieces.count), // 16 words come back
                    kWords / Double(barsK) / songWords,                      // 17 words vs the song
                    Double(Set(codes).count),                                // 18 chords in the phrase
                    tonicStart,                                              // 19 starts on the tonic
                    avg { $0.start >= formStart ? 1 : 0 },                   // 20 in the form (with the groove)
                    familyOff,                                               // 21 off the song's main groove
                    rel(voice[0]),                                           // 22 kick vs the song
                    rel(voice[1]),                                           // 23 snare vs the song
                    sum(voice[4]) / cymbals,                                 // 24 ride share of the cymbals
                    sum(voice[3]) / cymbals,                                 // 25 open hat share
                    rel(voice[5]),                                           // 26 crashes vs the song
                    rel(voice[6]),                                           // 27 toms vs the song
                    rel(bassNotes),                                          // 28 bass notes vs the song
                    rel(changes),                                            // 29 chord changes vs the song
                    sum(changes) / Double(barsK),                            // 30 chord changes a bar
                    titleWords.isEmpty || words == nil ? 0 : titleHits / Double(ps.count), // 31 title words sung
                ]
            }
            // Against the song's other kinds: whether verse or chorus often shows only next to the partner.
            // Rank among the repeated kinds (0 lowest … 1 highest; -1 not repeated) of: share, first comes, drum hits,
            // drum loudness, notes, their loudness, melody height, melody notes, words back, kick, crashes.
            let repeatedKinds = order.filter { count[$0]! > 1 }
            let ranked = [1, 3, 8, 9, 10, 11, 13, 14, 16, 22, 26]
            // The partner: the kind most often right before or after this one's pieces.
            var neighbours: [Int: [Int: Int]] = [:]
            for i in pieces.indices {
                guard let k = pieces[i].kind else { continue }
                for j in [i - 1, i + 1] where pieces.indices.contains(j) {
                    if let o = pieces[j].kind, o != k { neighbours[k, default: [:]][o, default: 0] += 1 }
                }
            }
            for k in order {
                guard var f = out[k] else { continue }
                for idx in ranked {
                    guard repeatedKinds.count >= 2, repeatedKinds.contains(k) else { f.append(-1); continue }
                    let others = repeatedKinds.filter { $0 != k }.compactMap { out[$0]?[idx] }
                    f.append(Double(others.filter { $0 < out[k]![idx] }.count) / Double(max(others.count, 1)))
                }
                // Against the partner: drum hits, notes, melody height, melody notes, words back; and who comes first.
                let partner = neighbours[k]?.max { ($0.value, -$0.key) < ($1.value, -$1.key) }?.key
                for idx in [8, 10, 13, 14, 16] {
                    f.append(partner.flatMap { out[$0] }.map { out[k]![idx] - $0[idx] } ?? 0)
                }
                f.append(partner.flatMap { out[$0] }.map { out[k]![3] < $0[3] ? 1 : -1 } ?? 0)
                out[k] = f
            }
            return out
        }

        static func chordName(_ code: Int) -> String {
            LiveChord(root: code % 12, minor: code >= 12).name
        }

        /// "Am:4 G:4 …" for beats from..<from+beats ("N" = no chord).
        /// "Bm:4 F#:2 N:2" for `beats` beats from `from`; "" when there are no chords, unless `keepEmpty` (the form:
        /// every beat counts).
        func chordText(_ h: [Int], from: Int, beats: Int, keepEmpty: Bool = false) -> String {
            var out: [(String, Int)] = []
            for b in from..<(from + beats) {
                let name = h.indices.contains(b) && h[b] >= 0 ? Analysis.chordName(h[b]) : "N"
                if let last = out.last, last.0 == name { out[out.count - 1].1 += 1 } else { out.append((name, 1)) }
            }
            if !keepEmpty && out.allSatisfy({ $0.0 == "N" }) { return "" }
            return out.map { "\($0.0):\($0.1)" }.joined(separator: " ")
        }

        /// Bass Ahead song form: clear section kinds (Intro, Verse, Chorus, Bridge, Instrumental, Outro)
        /// from chord-phrase repetition. Falls back to Part A/B… when phrases do not explain the song.
        /// The chart for Bass Follow still starts at the first groove bar (intro chords are only named
        /// when the intro sits after that start — rare); the drum intro file stays separate.
        func namedSongForm(_ h: [Int], runs: [Run], intro: (Int, Int)?, ending: (Int, Int)?,
                           beatsPerBar: Int) -> [MIDISongImporter.SongLayout.FormSection] {
            debug("form: runs \(runs.map { "\($0.start)-\($0.end):\($0.family)" }), intro \(String(describing: intro)), ending \(String(describing: ending))")
            debug("form: bars " + stride(from: 0, to: h.count, by: beatsPerBar).map { b -> String in
                var bar: [String] = []
                for c in h[b..<min(b + beatsPerBar, h.count)] {
                    let n = c >= 0 ? Analysis.chordName(c) : "-"
                    if bar.last != n { bar.append(n) }
                }
                return "\(b / beatsPerBar):" + bar.joined(separator: ",")
            }.joined(separator: " "))
            let phraseLengths = [8, 16, 12, 4]
            let match: Double = 0.75
            let coverNeed: Double = 0.6
            guard let firstRun = runs.first, let lastRun = runs.last else { return [] }
            let formStart = firstRun.start, formEnd = lastRun.end
            /// The drum part playing most of bars s..<e (the first on a tie).
            func partOf(_ s: Int, _ e: Int) -> Int {
                var share: [(family: Int, bars: Int)] = []
                for r in runs {
                    let o = min(e, r.end) - max(s, r.start)
                    guard o > 0 else { continue }
                    if let i = share.firstIndex(where: { $0.family == r.family }) { share[i].bars += o }
                    else { share.append((r.family, o)) }
                }
                return share.max { $0.bars < $1.bars }?.family ?? (runs.last { $0.start <= s } ?? firstRun).family
            }
            /// The bars after the last groove as their own section — under the last section's name when that is
            /// the outro already, so the form does not read "Outro, Outro" (`SongPositionView.displayForm`).
            func withEnding(_ sections: [MIDISongImporter.SongLayout.FormSection]) -> [MIDISongImporter.SongLayout.FormSection] {
                guard let (b, c) = ending else { return sections }
                var out = sections
                let last = out.last
                let isOutro = ["outro", "ending", "coda"].contains { last?.name.lowercased().hasPrefix($0) == true }
                out.append(.init(name: isOutro ? last!.name : "Outro",
                                 part: isOutro ? last!.part : lastRun.family,
                                 chords: chordText(h, from: b * beatsPerBar, beats: c * beatsPerBar, keepEmpty: true)))
                return out
            }
            // A local Ultimate Guitar match: exact names and order (before markers, rules and the model).
            if let ref = reference, !ref.sections.isEmpty,
               ProcessInfo.processInfo.environment["FORM_NO_REFERENCE"] == nil {
                var sections: [(name: String, start: Int, end: Int)] = []
                let sorted = ref.sections.sorted { $0.startTick != $1.startTick ? $0.startTick < $1.startTick : $0.name < $1.name }
                for (i, s) in sorted.enumerated() {
                    let start = max(Int((Double(s.startTick - originTick) / Double(barTicks)).rounded()), formStart)
                    let next = i + 1 < sorted.count
                        ? Int((Double(sorted[i + 1].startTick - originTick) / Double(barTicks)).rounded())
                        : formEnd
                    let end = min(max(next, start + 1), formEnd)
                    guard end > start else { continue }
                    if let last = sections.last, last.start == start {
                        sections[sections.count - 1] = (s.name, start, end)
                    } else {
                        sections.append((s.name, start, end))
                    }
                }
                if let first = sections.first, first.start > formStart {
                    if first.start - formStart <= 1 { sections[0].start = formStart }
                    else { sections.insert(("Intro", formStart, first.start), at: 0) }
                }
                if sections.count >= 2 {
                    // Cover gaps so Bass Follow's chart stays continuous; keep each named section (1:1).
                    var filled: [(name: String, start: Int, end: Int)] = []
                    for s in sections {
                        if let last = filled.last, last.end < s.start {
                            filled[filled.count - 1].end = s.start
                        }
                        filled.append(s)
                    }
                    if let last = filled.last, last.end < formEnd { filled[filled.count - 1].end = formEnd }
                    debug("form: \(filled.count) sections from the Ultimate Guitar reference")
                    return withEnding(filled.map { c in
                        .init(name: c.name, part: partOf(c.start, c.end),
                              chords: chordText(h, from: c.start * beatsPerBar, beats: (c.end - c.start) * beatsPerBar, keepEmpty: true))
                    })
                }
            }
            // The MIDI names its sections with markers: they are the form (before the rules and the model).
            if let marks = sectionMarkers, ProcessInfo.processInfo.environment["FORM_NO_MARKERS"] == nil {
                var sections: [(label: String, name: String, own: String?, start: Int, end: Int)] = []
                for (i, m) in marks.enumerated() {
                    let start = max(m.bar, formStart), end = min(i + 1 < marks.count ? marks[i + 1].bar : formEnd, formEnd)
                    guard end > start else { continue }
                    sections.append((m.label, m.name, m.own, start, end))
                }
                if let first = sections.first, first.start > formStart {
                    // Bars before the first marker: its intro — or, one bar (a pickup), part of the first section.
                    if first.start - formStart <= 1 { sections[0].start = formStart }
                    else { sections.insert(("intro", "Intro", nil, formStart, first.start), at: 0) }
                }
                if !sections.isEmpty {
                    debug("form: \(sections.count) sections from the MIDI's markers")
                    var totals: [String: Int] = [:], seen: [String: Int] = [:]
                    for c in sections { totals[c.name, default: 0] += 1 }
                    return withEnding(sections.map { c in
                        seen[c.name, default: 0] += 1
                        let name = c.own ?? (totals[c.name]! > 1 && !["Intro", "Outro"].contains(c.name) ? "\(c.name) \(seen[c.name]!)" : c.name)
                        return .init(name: name, part: (runs.last { $0.start <= c.start } ?? firstRun).family,
                                     chords: chordText(h, from: c.start * beatsPerBar, beats: (c.end - c.start) * beatsPerBar, keepEmpty: true))
                    })
                }
            }

            /// One bar as a tuple of beat chord codes (-1 = none).
            func barCodes(_ bar: Int) -> [Int] {
                let from = bar * beatsPerBar
                return (0..<beatsPerBar).map { b in
                    let i = from + b
                    return h.indices.contains(i) ? h[i] : -1
                }
            }
            /// The share of beats two phrases agree on (the shorter compared with the other's start).
            func agreement(_ a: [[Int]], _ b: [[Int]]) -> Double {
                var eq = 0, all = 0
                for i in 0..<min(a.count, b.count) {
                    for k in 0..<min(a[i].count, b[i].count) {
                        all += 1
                        if a[i][k] == b[i][k] { eq += 1 }
                    }
                }
                return all > 0 ? Double(eq) / Double(all) : 0
            }
            /// The same chord phrase: of about the same length (or, `prefix`, a piece of one) with ≥ 75 % of the beats
            /// alike (beats, not bars: a verse played with a passing chord here and there is still the verse).
            func samePhrase(_ a: [[Int]], _ b: [[Int]], prefix: Bool = false) -> Bool {
                let n = min(a.count, b.count)
                guard n > 0, prefix || Double(n) >= match * Double(max(a.count, b.count)) else { return false }
                return agreement(a, b) >= match
            }

            // The song is read from its first chord on, also before the first groove bar (where the form, the chart
            // Bass Follow counts in, starts): what comes first names the kinds (Verse before Chorus), and the
            // numbers are the song's (the first verse in the form is Verse 3 when two came before the drums' groove).
            let songStart = (0..<formStart).first { barCodes($0).contains { $0 >= 0 } } ?? formStart

            typealias Piece = (start: Int, end: Int, kind: Int?)
            /// Pieces between the cuts, each a kind of phrase: whole pieces first (in order), then the short ones,
            /// which are only named when they are the start of a kind. Kinds always followed by the same other kind
            /// are one (two halves of a verse).
            /// `grid`: phrases on one grid (beats alike, short pieces only as the start of a kind); else the drums'
            /// cuts, every piece a phrase of its own with whole bars alike.
            func reading(_ cuts: [Int], length: Int, grid: Bool) -> (pieces: [Piece], kinds: Int, quality: Double) {
                var pieces: [Piece] = zip(cuts, cuts.dropFirst()).filter { $0.0 < $0.1 }.map { ($0.0, $0.1, nil) }
                var kinds: [[[Int]]] = []
                var quality = 0.0, whole = 0
                func alike(_ a: [[Int]], _ b: [[Int]]) -> Bool {
                    if grid { return samePhrase(a, b) }
                    return alikeChords(a, b)
                }
                func alikeChords(_ a: [[Int]], _ b: [[Int]]) -> Bool {
                    let n = min(a.count, b.count)
                    guard n > 0, Double(n) >= match * Double(max(a.count, b.count)) else { return false }
                    return Double((0..<n).filter { a[$0] == b[$0] }.count) >= match * Double(n)
                }
                for i in pieces.indices where !grid || pieces[i].end - pieces[i].start == length {
                    let chords = (pieces[i].start..<pieces[i].end).map(barCodes)
                    if let k = kinds.firstIndex(where: { alike(chords, $0) }) {
                        pieces[i].kind = k
                        quality += agreement(chords, kinds[k])
                    } else {
                        kinds.append(chords)
                        pieces[i].kind = kinds.count - 1
                        quality += 1
                    }
                    whole += 1
                }
                for i in pieces.indices where grid && pieces[i].end - pieces[i].start != length {
                    let chords = (pieces[i].start..<pieces[i].end).map(barCodes)
                    pieces[i].kind = kinds.firstIndex { samePhrase(chords, $0, prefix: chords.count < $0.count) }
                }
                var changed = true
                while changed {
                    changed = false
                    for a in 0..<kinds.count {
                        let idx = pieces.indices.filter { pieces[$0].kind == a }
                        guard idx.count >= 2, idx.allSatisfy({ $0 + 1 < pieces.count }) else { continue }
                        guard let b = pieces[idx[0] + 1].kind, b != a,
                              idx.allSatisfy({ pieces[$0 + 1].kind == b && pieces[$0].end != formStart }),
                              pieces.filter({ $0.kind == b }).count == idx.count else { continue }
                        for i in idx.reversed() {
                            pieces[i].end = pieces[i + 1].end
                            pieces.remove(at: i + 1)
                        }
                        changed = true
                        break
                    }
                    // A kind only ever heard as a first half: always followed by another kind, and each of those
                    // always after it — the half a verse and a chorus share (Hello Mary Lou: G C G D, then the
                    // chorus's G B Em A D or the verse's G C G D C). Each pair is one phrase; the pairs are kinds.
                    if !changed, ProcessInfo.processInfo.environment["FORM_NO_HALVES"] == nil {
                        for a in 0..<kinds.count {
                            let idx = pieces.indices.filter { pieces[$0].kind == a }
                            // Halves of up to 8 bars (a phrase of up to 16; pairs are not glued again).
                            guard idx.count >= 2, idx.allSatisfy({ $0 + 1 < pieces.count && pieces[$0 + 1].start == pieces[$0].end
                                                                   && pieces[$0].end != formStart
                                                                   && pieces[$0].end - pieces[$0].start <= 8
                                                                   && pieces[$0 + 1].end - pieces[$0 + 1].start <= 8 }) else { continue }
                            let next = Set(idx.compactMap { pieces[$0 + 1].kind })
                            guard next.count >= 2, !next.contains(a), idx.allSatisfy({ pieces[$0 + 1].kind != nil }),
                                  next.allSatisfy({ b in pieces.indices.filter { pieces[$0].kind == b }.allSatisfy { $0 > 0 && pieces[$0 - 1].kind == a } })
                            else { continue }
                            // The pair's kind: the second half's, made new (a + b is not b alone).
                            var pairKind: [Int: Int] = [:]
                            for b in next.sorted() { kinds.append(kinds[b]); pairKind[b] = kinds.count - 1 }
                            for i in idx.reversed() {
                                pieces[i].end = pieces[i + 1].end
                                pieces[i].kind = pairKind[pieces[i + 1].kind!]
                                pieces.remove(at: i + 1)
                            }
                            changed = true
                            break
                        }
                    }
                }
                return (pieces, kinds.count, whole > 0 ? quality / Double(whole) : 0)
            }

            // Two ways to cut the song into phrases, for each phrase length: at the drums' groove changes (each run
            // cut on its own), and on one grid of the length through the whole song, at each phase. The drums do
            // not always change where a phrase starts (Hotel California: a 4-bar groove inside an 8-bar verse);
            // the reading whose kinds explain the most of the form wins, then the one whose phrases agree best.
            var best: (cover: Double, quality: Double, pieces: [Piece], kinds: Int, length: Int, grid: Bool)?
            func cover(_ pieces: [Piece]) -> (cover: Double, repeated: Int) {
                var count: [Int: Int] = [:]
                for p in pieces { if let k = p.kind { count[k, default: 0] += 1 } }
                let inForm = pieces.filter { $0.start >= formStart }
                let middle = inForm.reduce(0) { $0 + $1.end - $1.start }
                let covered = inForm.reduce(0) { $0 + (($1.kind.map { count[$0]! > 1 } ?? false) ? $1.end - $1.start : 0) }
                return (middle > 0 ? (Double(covered) / Double(middle) * 100).rounded() / 100 : 0,
                        count.values.filter { $0 > 1 }.count)
            }
            // Over the lengths: the drums' cuts when they explain the song; else the grid when it explains nearly all
            // of it (a grid at any phase finds some repeats in most songs: only a clear one wins).
            for length in phraseLengths {
                var before: [Int] = []
                var s = formStart
                while s - length >= songStart { s -= length; before.append(s) }
                let lead = [songStart] + before.reversed()
                var candidates: [[Int]] = []
                var byRuns: [Int] = []
                for (k, r) in runs.enumerated() {
                    let end = k + 1 < runs.count ? runs[k + 1].start : r.end
                    var pieces: [Int] = []
                    var bar = r.start
                    while bar < end { pieces.append(bar); bar += length }
                    if pieces.count > 1, end - pieces[pieces.count - 1] < length / 2 { pieces.removeLast() }
                    byRuns += pieces
                }
                let drums = reading(byRuns + [formEnd], length: length, grid: false)
                let drumsCover = cover(drums.pieces)
                let drumsFit = drumsCover.repeated >= 2 && drumsCover.cover >= coverNeed
                _ = lead
                for phase in 0..<length where formStart + phase < formEnd {
                    var cuts = [songStart, formStart]
                    var g = formStart + phase
                    while g - length > songStart { g -= length }
                    while g < formEnd { if g > songStart { cuts.append(g) }; g += length }
                    cuts.append(formEnd)
                    candidates.append(Array(Set(cuts)).sorted())
                }
                var bestGrid: (cover: Double, quality: Double, pieces: [Piece], kinds: Int, length: Int, grid: Bool)?
                for cuts in candidates {
                    let r = reading(Array(Set(cuts)).sorted(), length: length, grid: true)
                    let c = cover(r.pieces)
                    // Nearly all of the form explained by at most three repeated kinds.
                    guard c.repeated >= 2, c.repeated <= 3, c.cover >= 0.85 else { continue }
                    let quality = (r.quality * 100).rounded() / 100
                    if let b = bestGrid, (b.cover, b.quality) >= (c.cover, quality) { continue }
                    bestGrid = (c.cover, quality, r.pieces, r.kinds, length, true)
                }
                debug("form: \(length) bars: drums' cuts cover \(drumsCover.cover) (\(drumsCover.repeated) kinds), grid \(bestGrid.map { "\($0.cover)" } ?? "–")")
                // The grid when the drums' cuts do not explain the song or explain clearly less of it.
                if let bestGrid, !drumsFit || bestGrid.cover >= drumsCover.cover + 0.1 { best = bestGrid; break }
                if drumsFit { best = (drumsCover.cover, drums.quality, drums.pieces, drums.kinds, length, false); break }
            }
            // No chord phrases explain the song: its drum grooves cut it into sections, left unnamed — which is the
            // verse or the chorus cannot be told from grooves alone, and "Part A/B" only read like song parts. Short
            // runs one after the other (a groove changing every bar or two, as under a riff) are one passage.
            var fromGrooves = false
            if best == nil, ProcessInfo.processInfo.environment["FORM_PART_FALLBACK"] == nil {
                var pieces: [Piece] = runs.enumerated().map { k, r in (r.start, k + 1 < runs.count ? runs[k + 1].start : r.end, r.family) }
                var passages: [Piece] = []
                var passageKinds: [Set<Int>] = []
                var i = 0
                while i < pieces.count {
                    var j = i
                    while j < pieces.count, pieces[j].end - pieces[j].start <= 2 { j += 1 }
                    if j - i >= 2 {
                        let fams = Set(pieces[i..<j].compactMap(\.kind))
                        // A passage's kind: its grooves (ids past the families', so they never meet a groove's).
                        let id = (passageKinds.firstIndex(of: fams) ?? { passageKinds.append(fams); return passageKinds.count - 1 }()) + 1000
                        passages.append((pieces[i].start, pieces[j - 1].end, id))
                        i = j
                    } else {
                        passages.append(pieces[i])
                        i += 1
                    }
                }
                pieces = passages
                // Kinds numbered in the order they first come.
                var ids: [Int: Int] = [:]
                for p in pieces { if let k = p.kind, ids[k] == nil { ids[k] = ids.count } }
                pieces = pieces.map { ($0.start, $0.end, $0.kind.flatMap { ids[$0] }) }
                var count: [Int: Int] = [:]
                for p in pieces { if let k = p.kind { count[k, default: 0] += 1 } }
                if count.values.contains(where: { $0 > 1 }) {
                    debug("form: unnamed sections from the drum grooves (\(ids.count) kinds, \(pieces.count) pieces)")
                    best = (0, 0, pieces, ids.count, 8, false)
                    fromGrooves = true
                }
            }

            /// Sections from the song's start: label, bars, drum part, whether it is in the form, and the phrase it
            /// belongs to (a phrase cut where the drums change part is one section, in two pieces with one name).
            var labeled: [(label: String, start: Int, end: Int, part: Int, inForm: Bool, group: Int)]
            let usedPhrases: Bool
            if let best {
                usedPhrases = true
                var pieces = best.pieces
                // A kind played both sung and unsung (a riff under the verse, in the intro and the instrumentals: Summer
                // of 69) is two kinds when the MIDI has a melody: the unsung pieces apart, so they can be named
                // instrumental and the sung ones verse.
                if let mel = melodyNotes, ProcessInfo.processInfo.environment["FORM_NO_SUNG_SPLIT"] == nil {
                    var melBars = Set<Int>()
                    for m in mel { melBars.insert((m.tick - originTick) / barTicks) }
                    func sungShare(_ p: Piece) -> Double {
                        Double((p.start..<p.end).filter { melBars.contains($0) }.count) / Double(max(p.end - p.start, 1))
                    }
                    var nextKind = (pieces.compactMap(\.kind).max() ?? -1) + 1
                    for k in Set(pieces.compactMap(\.kind)).sorted() {
                        let idx = pieces.indices.filter { pieces[$0].kind == k }
                        let unsung = idx.filter { sungShare(pieces[$0]) <= 0.1 }, sung = idx.filter { sungShare(pieces[$0]) >= 0.5 }
                        guard !unsung.isEmpty, !sung.isEmpty else { continue }
                        for i in unsung { pieces[i].kind = nextKind }
                        nextKind += 1
                    }
                }
                // With lyrics in the MIDI, the words say which kind is the chorus: its words come back, a verse's do
                // not (the chords alone cannot tell: the first repeated kind is taken for the verse).
                var chorusByWords: Int?
                if let words = barWords {
                    func text(_ p: Piece) -> Set<String> {
                        Set((p.start..<p.end).flatMap { words.indices.contains($0) ? words[$0] : [] })
                    }
                    func jaccard(_ a: Set<String>, _ b: Set<String>) -> Double {
                        a.isEmpty || b.isEmpty ? 0 : Double(a.intersection(b).count) / Double(a.union(b).count)
                    }
                    let texts = pieces.map(text)
                    let sung = pieces.indices.filter { texts[$0].count >= 4 }
                    // How much of each piece's words another piece sings too.
                    var repeats = [Double](repeating: 0, count: pieces.count)
                    for i in sung { for j in sung where j != i { repeats[i] = max(repeats[i], jaccard(texts[i], texts[j])) } }
                    // The chorus: the kind whose words come back most (at least half of them).
                    var score: [Int: (sum: Double, n: Int)] = [:]
                    for i in sung { if let k = pieces[i].kind { score[k, default: (0, 0)].sum += repeats[i]; score[k, default: (0, 0)].n += 1 } }
                    // (In kind order, the first on a tie: the same reading every run.)
                    let means = score.keys.sorted().filter { score[$0]!.n >= 2 }.map { ($0, score[$0]!.sum / Double(score[$0]!.n)) }
                    if let top = means.reduce(nil, { (best: (Int, Double)?, m) in best.map { m.1 > $0.1 ? m : $0 } ?? m }),
                       top.1 >= 0.5 {
                        chorusByWords = top.0
                    }
                }
                var count: [Int: Int] = [:]
                for p in pieces { if let k = p.kind { count[k, default: 0] += 1 } }
                // Kinds named in the order they first come: the first repeated one Verse, the next Chorus; a kind
                // only before the form is the Intro; one played once in the form a Bridge, the next Instrumental.
                var names: [Int: String] = [:]
                var repeatedSeen = 0, bridgeUsed = false
                if let c = chorusByWords, count[c, default: 0] > 1 {
                    names[c] = "chorus"
                    // The first other repeated kind is the verse.
                    if let v = pieces.first(where: { $0.kind != nil && $0.kind != c && count[$0.kind!]! > 1 })?.kind { names[v] = "verse" }
                    repeatedSeen = 2
                }
                for p in pieces {
                    guard let k = p.kind, names[k] == nil else { continue }
                    if count[k]! > 1 {
                        names[k] = repeatedSeen == 0 ? "verse" : repeatedSeen == 1 ? "chorus" : "part"
                        repeatedSeen += 1
                    } else if p.start < formStart {
                        names[k] = "intro"
                    } else {
                        names[k] = bridgeUsed ? "instrumental" : "bridge"
                        bridgeUsed = true
                    }
                }
                // The section-kind model (Core ML) names each kind when it is there: by how the band plays it, where
                // it comes, how the melody and the words go — better than the order of the kinds (`SectionKindModel`).
                let features = kindFeatures(pieces.map { (start: $0.start, end: $0.end, kind: $0.kind) },
                                            formStart: formStart, h: h, beatsPerBar: beatsPerBar, runs: runs)
                if !fromGrooves, ProcessInfo.processInfo.environment["FORM_RULES"] == nil, let model = SectionKindModel.kinds(features) {
                    var bridgeUsed = false
                    for p in pieces {
                        guard let k = p.kind, names[k] != "intro", let kind = model[k] else { continue }
                        switch kind {
                        case "V": names[k] = "verse"
                        case "C": names[k] = "chorus"
                        default:
                            if names[k] == "verse" || names[k] == "chorus" || names[k] == "part" {
                                names[k] = count[k, default: 0] > 1 || bridgeUsed ? "instrumental" : "bridge"
                                if names[k] == "bridge" { bridgeUsed = true }
                            }
                        }
                    }
                }
                if ProcessInfo.processInfo.environment["FORM_FEATURES"] != nil {
                    let feats = features
                    let barChords = (0..<((h.count + beatsPerBar - 1) / beatsPerBar)).map { b -> Int in
                        var c: [Int: Int] = [:]
                        for i in 0..<beatsPerBar where h.indices.contains(b * beatsPerBar + i) && h[b * beatsPerBar + i] >= 0 {
                            c[h[b * beatsPerBar + i], default: 0] += 1
                        }
                        return c.max { ($0.value, -$0.key) < ($1.value, -$1.key) }?.key ?? -1
                    }
                    // Melody notes per bar (nil: no melody found): sung or not, for the labels' alignment.
                    var sung: [Int]? = nil
                    if let mel = melodyNotes {
                        var c = [Int](repeating: 0, count: barChords.count)
                        for m in mel { let b = (m.tick - originTick) / barTicks; if c.indices.contains(b) { c[b] += 1 } }
                        sung = c
                    }
                    let dump: [String: Any] = [
                        "title": title, "formStart": formStart, "sung": sung as Any, "words": barWords as Any,
                        "pieces": pieces.map { [$0.start, $0.end, $0.kind ?? -1] },
                        "names": Dictionary(uniqueKeysWithValues: names.map { (String($0.key), $0.value) }),
                        "features": Dictionary(uniqueKeysWithValues: feats.map { (String($0.key), $0.value) }),
                        "bars": barChords,
                    ]
                    if let d = try? JSONSerialization.data(withJSONObject: dump), let line = String(data: d, encoding: .utf8) {
                        print("FEATURES\t" + line)
                    }
                }
                labeled = pieces.enumerated().map { i, p in
                    let leading = best.grid && p.start == formStart && p.end - p.start < best.length
                    let label = leading ? "intro" : p.kind.flatMap { names[$0] } ?? (p.start < formStart ? "intro" : "part")
                    return (label, p.start, p.end, partOf(p.start, p.end), p.start >= formStart, i)
                }
                // The song ending on one kind played more often in a row than anywhere before: the rounds beyond
                // that are the Solo (Hotel California: two verses, then the verse's chords five times).
                if best.grid, let lastKind = pieces.last(where: { $0.end - $0.start == best.length })?.kind {
                    // The trailing run of that kind (a short piece of another kind at the very end belongs to it).
                    var tailStart = pieces.count, tail = 0
                    for i in pieces.indices.reversed() {
                        if pieces[i].kind == lastKind { tail += 1; tailStart = i }
                        else if pieces[i].end - pieces[i].start == best.length { break }
                    }
                    var longest = 0, run = 0
                    for p in pieces[..<tailStart] {
                        run = p.kind == lastKind ? run + 1 : 0
                        longest = max(longest, run)
                    }
                    if longest > 0, tail - longest >= 2 {
                        // The rounds after the first `longest` of the trailing run.
                        var kept = 0
                        for i in tailStart..<pieces.count where labeled[i].inForm {
                            if pieces[i].kind == lastKind && kept < longest { kept += 1; continue }
                            labeled[i].label = "solo"
                        }
                    }
                }
            } else {
                usedPhrases = false
                // Phrases do not explain the song: keep groove runs as Part A/B….
                labeled = runs.enumerated().map { k, r in
                    ("part", r.start, k + 1 < runs.count ? runs[k + 1].start : r.end, r.family, true, k)
                }
            }

            // Grid phrases cut where the drums change part: each piece then has the drums' part, so the pedal (a part
            // started) points at the right place; the pieces keep the phrase's name.
            if best?.grid == true {
                let changes = Set(zip(runs, runs.dropFirst()).filter { $0.0.family != $0.1.family }.map { $0.1.start })
                labeled = labeled.flatMap { c -> [(label: String, start: Int, end: Int, part: Int, inForm: Bool, group: Int)] in
                    guard c.inForm else { return [c] }
                    let cuts = [c.start] + changes.filter { $0 > c.start && $0 < c.end }.sorted() + [c.end]
                    return zip(cuts, cuts.dropFirst()).map { (c.label, $0.0, $0.1, partOf($0.0, $0.1), true, c.group) }
                }
            }

            // Short phrases (4 bars) that follow each other make one section; 8 bars and more are a section each
            // (Verse 1, Verse 2 played one after the other), but the Solo and Instrumental stay one.
            let short = !(best?.grid ?? false) || (best?.length ?? 8) < 8
            var merged: [(label: String, start: Int, end: Int, part: Int, inForm: Bool, group: Int)] = []
            for c in labeled {
                if let last = merged.last, last.label == c.label, last.part == c.part, last.end == c.start,
                   last.inForm == c.inForm, short || ["solo", "instrumental", "intro"].contains(c.label) || !usedPhrases {
                    merged[merged.count - 1].end = c.end
                } else {
                    merged.append(c)
                }
            }
            // A section of one bar is no part of its own — a fill, a pickup, a groove changed for a bar: it belongs to
            // the section before it (the first to the one after). Then equal neighbours are one again.
            var tidy: [(label: String, start: Int, end: Int, part: Int, inForm: Bool, group: Int)] = []
            for c in merged {
                if c.end - c.start <= 1, let last = tidy.last, last.inForm == c.inForm, last.end == c.start {
                    tidy[tidy.count - 1].end = c.end
                } else if let last = tidy.last, last.end - last.start <= 1, last.inForm == c.inForm, last.end == c.start,
                          tidy.count == 1 || tidy[tidy.count - 2].inForm != c.inForm {
                    tidy[tidy.count - 1] = (c.label, last.start, c.end, c.part, c.inForm, c.group)
                } else {
                    tidy.append(c)
                }
            }
            merged = []
            for c in tidy {
                if let last = merged.last, last.label == c.label, last.part == c.part, last.end == c.start, last.inForm == c.inForm,
                   !usedPhrases || last.group == c.group || ["solo", "instrumental", "intro"].contains(c.label) {
                    merged[merged.count - 1].end = c.end
                } else {
                    merged.append(c)
                }
            }

            let display: [String: String] = [
                "intro": "Intro", "verse": "Verse", "chorus": "Chorus", "bridge": "Bridge",
                "outro": "Outro", "instrumental": "Instrumental", "part": "Part", "solo": "Solo"
            ]
            // One number per phrase (its pieces share it); a Solo or Instrumental in a row is one.
            func samePhrase(_ a: (label: String, start: Int, end: Int, part: Int, inForm: Bool, group: Int),
                            _ b: (label: String, start: Int, end: Int, part: Int, inForm: Bool, group: Int)) -> Bool {
                a.label == b.label && a.end == b.start
                    && (a.group == b.group || (usedPhrases && ["solo", "instrumental", "intro"].contains(a.label)))
            }
            var totals: [String: Int] = [:]
            for (i, m) in merged.enumerated() where i == 0 || !samePhrase(merged[i - 1], m) { totals[m.label, default: 0] += 1 }
            var seen: [String: Int] = [:]
            var form: [MIDISongImporter.SongLayout.FormSection] = []
            for (i, m) in merged.enumerated() {
                if i == 0 || !samePhrase(merged[i - 1], m) { seen[m.label, default: 0] += 1 }
                guard m.inForm else { continue }
                var name = display[m.label] ?? "Part"
                if fromGrooves || !usedPhrases {
                    // Sections from the drum grooves only: no name (an empty name reads as "a section" in the app).
                    name = ""
                } else if totals[m.label, default: 0] > 1, m.label != "intro" {
                    name += " \(seen[m.label]!)"
                }
                form.append(.init(name: name, part: m.part,
                                  chords: chordText(h, from: m.start * beatsPerBar,
                                                    beats: (m.end - m.start) * beatsPerBar, keepEmpty: true)))
            }
            // Intro is before the first groove (formStart); drum intro stays a separate file.
            _ = intro
            return withEnding(form)
        }

        /// The key (Krumhansl–Schmuckler over all pitched notes, weighted by length).
        func keyOf() -> (root: Int, minor: Bool)? {
            var c = [Double](repeating: 0, count: 12)
            for n in pitched { c[n.pitch % 12] += Double(n.end - n.tick) }
            guard c.reduce(0, +) > 0 else { return nil }
            let major = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
            let minor = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]
            func corr(_ p: [Double], _ root: Int) -> Double {
                let x = (0..<12).map { c[($0 + root) % 12] }
                let mx = x.reduce(0, +) / 12, mp = p.reduce(0, +) / 12
                var num = 0.0, dx = 0.0, dp = 0.0
                for i in 0..<12 { num += (x[i] - mx) * (p[i] - mp); dx += (x[i] - mx) * (x[i] - mx); dp += (p[i] - mp) * (p[i] - mp) }
                return dx > 0 && dp > 0 ? num / (dx * dp).squareRoot() : 0
            }
            var best = (0, false), bestR = -2.0
            for r in 0..<12 {
                let a = corr(major, r), b = corr(minor, r)
                if a > bestR { bestR = a; best = (r, false) }
                if b > bestR { bestR = b; best = (r, true) }
            }
            return (best.0, best.1)
        }
    }
}
