import Foundation
import CryptoKit

// Prints each MIDI's song form as PedalBeat's splitter reads it, for Tools/ug-forms/ugforms.py:
//   <file>\t<formStartTick>\t<sha256>\t<Section(bars) …>\t<json: {sections, barTicks, words?}>
//
//   swiftc -O -import-objc-header Core/PedalBeat-Bridging-Header.h -I Core -I ThirdParty/onnxruntime/include \
//     Core/*.swift Core/*/*.swift Tools/ug-forms/FormDump/main.swift build/songpack-tool/SolititoORT.o \
//     -L ThirdParty/onnxruntime/lib -lonnxruntime -lc++ -Xlinker -rpath -Xlinker $PWD/ThirdParty/onnxruntime/lib \
//     -o build/formsplit
//   ./build/formsplit ../pedalbeat-data/midi-songs/midis/*.mid > build/forms.tsv
for f in CommandLine.arguments.dropFirst() {
    guard let d = try? Data(contentsOf: URL(fileURLWithPath: f)),
          let r = MIDISongSplitter.split(d, name: (f as NSString).lastPathComponent),
          let form = r.layout.form, !form.isEmpty else { continue }
    let hash = SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
    // The song's own bar (3/4 and 6/8 songs are not 1920 ticks): ugforms turns the bars back into ticks with it.
    let barTicks = max(r.summary.barTicks, MIDISongSplitter.ppq)
    let beatsPerBar = max(barTicks / MIDISongSplitter.ppq, 1)
    var bar = 0
    var rows: [[Any]] = []
    var bars: [Int] = []
    for s in form {
        let beats = s.chords.split(separator: " ").reduce(0) { $0 + (Int($1.split(separator: ":").last!) ?? 0) }
        let sectionBars = max(1, beats / beatsPerBar)
        bars.append(sectionBars)
        rows.append([s.name, s.chords, bar])
        bar += sectionBars
    }
    // The words sung in the form's bars (exact Ultimate Guitar naming offline), counted from the same bar 0
    // as the sections' starts. Never stored in a song pack.
    var payload: [String: Any] = ["sections": rows, "barTicks": barTicks]
    if let words = r.formWords { payload["words"] = words }
    let json = (try? JSONSerialization.data(withJSONObject: payload)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    print((f as NSString).lastPathComponent
          + "\t\(r.summary.formStartTick)"
          + "\t" + hash
          + "\t" + zip(form, bars).map { "\($0.name)(\($1))" }.joined(separator: " ")
          + "\t" + json)
}
