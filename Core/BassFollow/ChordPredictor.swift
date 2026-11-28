import Foundation

/// Bass Follow's look-ahead: follows the part's chord progression (`PartData.chords`, read from the
/// original MIDI in order) like a player reading a chart.
///
/// It counts song beats from the part's start and learns from the chords the detector hears *where* in
/// the progression the player is (the alignment, in whole bars: the player may start the progression at
/// another bar). The detector hears a change up to two beats late; that lag is allowed for, not learned
/// as an offset (which would make every prediction late). How far it trusts the alignment grows only
/// with chord changes it predicted right:
///
/// - trust > 0: the detector prefers the chord expected now (and the next one just before it comes);
/// - confident (two changes in a row predicted right, a clear alignment, recent playing): the bass
///   changes on the predicted beat itself, before the new chord could be heard. A change it got wrong
///   drops the confidence, and the detector's chord takes over again.
///
/// Chords are compared in the song's written key (the player's key shift taken off), roots first: a
/// chart's G for a played Gm still counts, only less.
final class ChordPredictor {
    static let maxBeats = 256
    /// Chart, one code per beat of the cycle: root + 12 × quality (0 major, 1 minor, 2 power), -1 none.
    private var chart = [Int16](repeating: -1, count: maxBeats)
    private(set) var length = 0
    /// Offsets are whole bars of this many beats (any beat when the chart is no whole number of bars).
    private var barBeats = 4
    /// How many beats late the detector may hear a change.
    static let maxLag = 2
    /// Alignment score per offset (beats added to the part beat).
    private var score = [Float](repeating: 0, count: maxBeats)
    private(set) var offset = 0
    private var margin: Float = 0
    /// Chord changes predicted right in a row (0 after a miss or a re-alignment).
    private(set) var hits = 0
    private var beatsHeard = 0
    private var silentBeats = 0
    private var lastHeard: Int16 = -1

    func load(_ steps: UnsafeBufferPointer<ChordStep>, beatsPerBar: Int = 4) {
        barBeats = max(1, beatsPerBar)
        length = 0
        for st in steps {
            let code: Int16 = st.root < 0 ? -1 : Int16(st.root) + 12 * Int16(st.quality.rawValue)
            for _ in 0..<Int(st.beats) where length < Self.maxBeats {
                chart[length] = code
                length += 1
            }
        }
        if !(0..<length).contains(where: { chart[$0] >= 0 }) { length = 0 }
        if length % barBeats != 0 { barBeats = 1 }
        reset()
    }

    /// A new start of the part: aligned to its first beat until the playing says otherwise.
    func reset() {
        for i in 0..<Self.maxBeats { score[i] = 0 }
        if length > 0 { score[0] = 1.5 }
        offset = 0
        margin = 1.5
        hits = 0
        beatsHeard = 0
        silentBeats = 0
        lastHeard = -1
    }

    /// The chart's chord on part beat `beat` (written key), -1 none.
    func code(at beat: Int) -> Int16 {
        guard length > 0 else { return -1 }
        return chart[(((beat + offset) % length) + length) % length]
    }

    /// 0…1: how much the alignment is to be believed (0 = not at all).
    var trust: Float {
        guard length > 0, beatsHeard >= 4, silentBeats < 8 else { return 0 }
        if confident { return 1 }
        return margin >= 1 ? 0.5 : 0.25
    }

    /// The bass may change on the predicted beat.
    var confident: Bool { length > 0 && hits >= 2 && margin >= 1 && beatsHeard >= 8 && silentBeats < 4 }

    /// At the start of part beat `beat`: learns from `heard` (the chord held through the beat before, in
    /// the written key; nil = nothing heard). Returns the chord to change to now when it is confident and
    /// the chart changes on this beat.
    func beat(_ beat: Int, heard: LiveChord?) -> LiveChord? {
        guard length > 0 else { return nil }
        let prev = beat - 1
        if let h = heard {
            silentBeats = 0
            beatsHeard += 1
            let heardCode = Int16(h.root + (h.minor ? 12 : 0))
            // A change heard: did the chart (as aligned) change to that root up to `maxLag` beats before
            // (the detector's lag) or a beat after (played early)?
            if lastHeard >= 0 && heardCode != lastHeard {
                var predicted = false
                for d in -Self.maxLag...1 {
                    let c = code(at: prev + d), before = code(at: prev + d - 1)
                    if c >= 0 && c % 12 == Int16(h.root) && before != c { predicted = true }
                }
                hits = predicted ? hits + 1 : 0
            }
            lastHeard = heardCode
            // Alignment: every whole-bar offset scored by how well its chart fits what was heard,
            // allowing for the lag (the chord heard may still be the chart's chord of a beat or two before).
            var best = 0, second: Float = -.infinity
            for o in stride(from: 0, to: length, by: barBeats) {
                func fit(_ e: Int16) -> Float {
                    guard e >= 0 else { return 0 }
                    guard e % 12 == Int16(h.root) else { return -0.6 }
                    let q = e / 12
                    return q == 2 || (q == 1) == h.minor ? 1 : 0.6
                }
                var s = fit(chart[(((prev + o) % length) + length) % length])
                if s < 1 {
                    for lag in 1...Self.maxLag { s = max(s, fit(chart[(((prev + o - lag) % length) + length) % length])) }
                }
                score[o] = score[o] * 0.94 + s
                if score[o] > score[best] { best = o }
            }
            for o in stride(from: 0, to: length, by: barBeats) where o != best { second = max(second, score[o]) }
            margin = second.isFinite ? score[best] - second : score[best]
            if best != offset && score[best] > score[offset] + 0.5 {
                offset = best
                hits = 0          // a new reading of the chart has to prove itself
            }
        } else {
            silentBeats += 1
        }
        guard confident else { return nil }
        let now = code(at: beat), before = code(at: prev)
        guard now >= 0, now != before else { return nil }
        return LiveChord(root: Int(now % 12), minor: now / 12 == 1, confidence: 0.9)
    }
}
