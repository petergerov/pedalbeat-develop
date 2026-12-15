import Foundation

/// A popular song's chart: what PedalBeat knows about it besides its notes. Its tempo and meter, the key's root, how
/// much each chord takes, the chords of each part in order, the form, and the PedalBeat groove it plays with.
///
/// Built from the song MIDIs (`Tools/SongCharts`) and shipped in every edition (`Content/SongCharts.json`, PedalBeat
/// Pro): no notes of the song, of its drums or of its bass, only these facts (docs/rights.md). A song plays from its
/// chart with the groove's drums and a bass line along the chords (`SongLibrary.chartSong`), and Bass Follow follows
/// the player through the form as with a song of the MIDI Songs pack.
public struct SongChart: Codable, Sendable, Hashable {
    public var artist: String
    public var title: String
    public var bpm: Double
    public var timeSignature: String
    public var barTicks: Int
    public var beatTicks: Int
    /// Pitch class of the key's root (the bass line's root).
    public var root: Int
    /// Share of each chord in the song (index root + 12 for minor), 24 values; empty = unknown.
    public var profile: [Float]
    /// Each part's chords, one cycle from the part's start (`ChordStep.encode`, e.g. "Bm:4 G:2 A:2").
    public var parts: [String]
    /// The form in order: each section's name, the part it plays and its chords.
    public var form: [Section]
    /// The PedalBeat groove it plays with (a factory beat): its genre and name.
    public var grooveGenre: String
    public var groove: String

    public struct Section: Codable, Sendable, Hashable {
        public var name: String
        public var part: Int
        public var chords: String
        public init(name: String, part: Int, chords: String) { self.name = name; self.part = part; self.chords = chords }
    }

    public init(artist: String, title: String, bpm: Double, timeSignature: String, barTicks: Int, beatTicks: Int,
                root: Int, profile: [Float], parts: [String], form: [Section], grooveGenre: String, groove: String) {
        self.artist = artist; self.title = title; self.bpm = bpm; self.timeSignature = timeSignature
        self.barTicks = barTicks; self.beatTicks = beatTicks; self.root = root; self.profile = profile
        self.parts = parts; self.form = form; self.grooveGenre = grooveGenre; self.groove = groove
    }

    /// Matching key: artist and title (`SongIndex.songKey`), as the Songs tab's rows.
    public var key: String { SongIndex.songKey(artist: artist, title: title) }
    public var target: SongIndex.Target { SongIndex.Target(genre: grooveGenre, groove: groove) }
}

public enum SongCharts {
    /// `Content/SongCharts.json` in the plug-in.
    public static let fileName = "SongCharts"

    public static func encode(_ charts: [SongChart]) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return try e.encode(charts)
    }

    public static func decode(_ data: Data) throws -> [SongChart] {
        try JSONDecoder().decode([SongChart].self, from: data)
    }

    /// Whether a groove plays a song's bar: the same ticks (a 4/4 song with triplets and a 12/8 shuffle groove are both
    /// four beats of 480), or the same meter written with other ticks (the groove is stretched to the song's bar).
    public static func fits(grooveBar: Int, grooveBeat: Int, grooveMeter: String,
                            songBar: Int, songBeat: Int, songMeter: String) -> Bool {
        (grooveBar == songBar && grooveBeat == songBeat) || (grooveMeter == songMeter && grooveBar > 0 && grooveBeat > 0)
    }

    /// The charts PedalBeat ships, by `SongChart.key`; empty when this build has none. Tools and tests: the repo's.
    public static func bundled() -> [String: SongChart] {
        var urls = ResourceBundles.all(Anchor.self).compactMap {
            $0.url(forResource: fileName, withExtension: "json", subdirectory: "Content")
                ?? $0.url(forResource: fileName, withExtension: "json")
        }
        urls.append(URL(fileURLWithPath: "Extension/Resources/Content/\(fileName).json"))
        guard let url = urls.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
              let data = try? Data(contentsOf: url), let charts = try? decode(data) else { return [:] }
        return Dictionary(charts.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private final class Anchor {}
}
