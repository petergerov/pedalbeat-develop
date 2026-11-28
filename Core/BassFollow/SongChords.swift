import Foundation

/// What Bass Follow listens for in the song shown: its chords (from the original MIDI, most played
/// first) in the key the player plays in, and that key's root.
struct SongChords {
    /// Pitch class of the song's written key, and whether it is minor.
    let tonic: Int
    let minorKey: Bool
    /// Semitones the player is above the written key.
    let shift: Int
    /// The chord names in the player's key, most played first.
    let chords: [String]

    init?(store: SongStore, song: Int, shift: Int) {
        guard song >= 0, song < store.count else { return nil }
        let profile = Array(store.chordProfile(song: song))
        tonic = Int(store.songs[song].bassRoot)
        minorKey = profile[tonic + 12] > profile[tonic]
        self.shift = ((shift % 12) + 12) % 12
        chords = profile.indices
            .filter { profile[$0] >= 0.08 }
            .sorted { profile[$0] > profile[$1] }
            .prefix(8)
            .map { [s = self.shift] in LiveChord(root: $0 % 12 + s, minor: $0 >= 12).name }
    }

    var songKey: String { LiveChord(root: tonic, minor: minorKey).name }
    var playedKey: String { LiveChord(root: tonic + shift, minor: minorKey).name }
}
