import Foundation

// Prints each MIDI's song form as PedalBeat's splitter reads it, for Tools/ug-forms/ugforms.py:
//   <file>\t<Section(bars) …>\t<json: [[name, "Am:4 G:4 …"], …]>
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
    let bars = form.map { s in s.chords.split(separator: " ").reduce(0) { $0 + (Int($1.split(separator: ":").last!) ?? 0) } / 4 }
    let json = (try? JSONSerialization.data(withJSONObject: form.map { [$0.name, $0.chords] })).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    print((f as NSString).lastPathComponent + "\t" + zip(form, bars).map { "\($0.name)(\($1))" }.joined(separator: " ") + "\t" + json)
}
