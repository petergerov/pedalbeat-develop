import Foundation

/// Small SFZ programs for the articulations the bass libraries ship but their own programs don't put on a key of
/// their own (release noises, staccato, ghost notes), so the bass recipes (`Recipes.uprightBass`, `jazzBass`,
/// `electricBass`) can render them. Written next to each library's programs as pb_*.sfz before a build; nothing
/// of the library is changed. Sources: pedalbeat-data/bass-src.
enum BassPrograms {
    /// Karoryfer sample names ("db2", "a3") at the key the library maps them to (C4 = 60).
    static func key(_ name: String) -> Int? {
        let pcs = ["c": 0, "db": 1, "d": 2, "eb": 3, "e": 4, "f": 5, "gb": 6, "g": 7, "ab": 8, "a": 9, "bb": 10, "b": 11]
        guard let oct = name.last?.wholeNumberValue, let pc = pcs[String(name.dropLast())] else { return nil }
        return 12 * (oct + 1) + pc
    }

    /// One group per key from the sample names in `folder` matching `pattern` (name, round robin), written to `out`.
    static func folderProgram(_ folder: URL, pattern: String, out: URL) throws {
        let re = try NSRegularExpression(pattern: "^" + pattern + "$")
        var groups: [Int: [(Int, String)]] = [:]
        for f in try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() {
            guard let m = re.firstMatch(in: f, range: NSRange(f.startIndex..., in: f)), m.numberOfRanges == 3,
                  let n = Range(m.range(at: 1), in: f), let r = Range(m.range(at: 2), in: f),
                  let k = key(String(f[n])), let rr = Int(f[r]) else { continue }
            groups[k, default: []].append((rr, f))
        }
        var lines = ["// Written by PedalBeat kitbuilder (BassPrograms)"]
        for k in groups.keys.sorted() {
            let rrs = groups[k]!.sorted { $0.0 < $1.0 }
            lines += ["", "<group>", "lokey=\(k)", "hikey=\(k)", "pitch_keycenter=\(k)", "seq_length=\(rrs.count)"]
            for (pos, f) in rrs { lines += ["<region>", "sample=\(folder.lastPathComponent)/\(f)", "seq_position=\(pos)"] }
        }
        try (lines.joined(separator: "\n") + "\n").write(to: out, atomically: true, encoding: .utf8)
    }

    /// Versilian's sample names ("C1", "A#0"): their C1 is the cello's low C, MIDI 36, and E0 the contrabass's low E,
    /// MIDI 28 (both measured 15.12.2026).
    static func vscoKey(_ name: String) -> Int? {
        let pcs: [Character: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
        guard name.count >= 2, let pc = pcs[name.first!] else { return nil }
        let sharp = name.dropFirst().first == "#"
        guard let oct = Int(name.dropFirst(sharp ? 2 : 1)) else { return nil }
        return 12 * (oct + 2) + pc + (sharp ? 1 : 0)
    }

    /// An SFZ program for a VSCO 2 CE articulation folder: "<art>_<note>_v<layer>_<rr>.wav" or
    /// "<art>_<note>_v<layer>_RR<rr>.wav". Velocity layers split the range evenly; round robins by sequence.
    static func vscoProgram(_ root: URL, folder: String, out: String) throws {
        let dir = root.appendingPathComponent(folder)
        let re = try NSRegularExpression(pattern: #"^(?:[A-Za-z]+_)+([A-G]#?\d)_v(\d)_(?:RR|rr)?(\d)\.wav$"#)
        var groups: [Int: [Int: [(Int, String)]]] = [:]   // key → layer → (rr, file)
        for f in try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() {
            guard let m = re.firstMatch(in: f, range: NSRange(f.startIndex..., in: f)),
                  let n = Range(m.range(at: 1), in: f), let l = Range(m.range(at: 2), in: f), let r = Range(m.range(at: 3), in: f),
                  let k = vscoKey(String(f[n])), let layer = Int(f[l]), let rr = Int(f[r]) else { continue }
            groups[k, default: [:]][layer, default: []].append((rr, f))
        }
        var lines = ["// Written by PedalBeat kitbuilder (BassPrograms): VSCO 2 CE, \(folder)"]
        for k in groups.keys.sorted() {
            let layers = groups[k]!.keys.sorted()
            for (i, layer) in layers.enumerated() {
                let lo = i * 127 / layers.count + 1, hi = (i + 1) * 127 / layers.count
                let rrs = groups[k]![layer]!.sorted { $0.0 < $1.0 }
                lines += ["", "<group>", "lokey=\(k)", "hikey=\(k)", "pitch_keycenter=\(k)", "lovel=\(lo)", "hivel=\(hi)",
                          "seq_length=\(rrs.count)"]
                for (pos, f) in rrs.enumerated() { lines += ["<region>", "sample=\(folder)/\(f.1)", "seq_position=\(pos + 1)"] }
            }
        }
        try (lines.joined(separator: "\n") + "\n").write(to: root.appendingPathComponent(out), atomically: true, encoding: .utf8)
    }

    /// Writes the programs for the libraries found in `sources`.
    static func write(sources: URL) throws {
        // Versilian VSCO 2 CE, the cello section (sustained with vibrato, pizzicato, spiccato).
        let v = sources.appendingPathComponent("vsco2-ce")
        if FileManager.default.fileExists(atPath: v.appendingPathComponent("Strings/Cello Section").path) {
            for (folder, out) in [("susvib", "pb_cello_susvib.sfz"), ("pizzT", "pb_cello_pizz.sfz"), ("spic", "pb_cello_spic.sfz")] {
                try vscoProgram(v, folder: "Strings/Cello Section/" + folder, out: out)
            }
        }
        // The solo contrabass (sustained without vibrato, pizzicato, spiccato).
        if FileManager.default.fileExists(atPath: v.appendingPathComponent("Strings/Solo Contrabass").path) {
            for (folder, out) in [("SusNV", "pb_contrabass_susnv.sfz"), ("Pizz", "pb_contrabass_pizz.sfz"),
                                  ("Spic", "pb_contrabass_spic.sfz")] {
                try vscoProgram(v, folder: "Strings/Solo Contrabass/" + folder, out: out)
            }
        }
        let g = sources.appendingPathComponent("karoryfer.growlybass")
        if FileManager.default.fileExists(atPath: g.path) {
            try folderProgram(g.appendingPathComponent("staccato"), pattern: #"([a-g]b?\d)_staccato_rr(\d)\.wav"#,
                              out: g.appendingPathComponent("pb_staccato.sfz"))
            try folderProgram(g.appendingPathComponent("release"), pattern: #"([a-g]b?\d)_rel_rr(\d)\.wav"#,
                              out: g.appendingPathComponent("pb_release.sfz"))
        }
        // Fashionbass plays its release samples as `trigger=release`, which the renderer skips: a key of their own.
        let f = sources.appendingPathComponent("karoryfer.fashionbass")
        if FileManager.default.fileExists(atPath: f.path) {
            try folderProgram(f.appendingPathComponent("release"), pattern: #"([a-g]b?\d)_release_rr(\d)\.wav"#,
                              out: f.appendingPathComponent("pb_release.sfz"))
        }
        let b = sources.appendingPathComponent("karoryfer.black-and-blue-basses/Programs")
        if FileManager.default.fileExists(atPath: b.path) {
            // The library's own maps; its round robins come in fours (controls/common.sfz).
            for (name, map) in [("pb_rel", "darkblack_rel_map"), ("pb_stac", "darkblack_stac_map"), ("pb_ghost", "darkblack_ghost_f_map")] {
                try "// Written by PedalBeat kitbuilder (BassPrograms)\n<group>\nseq_length=4\n#include \"maps/\(map).sfz\"\n"
                    .write(to: b.appendingPathComponent(name + ".sfz"), atomically: true, encoding: .utf8)
            }
        }
    }
}
