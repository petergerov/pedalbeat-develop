import CoreML
import Foundation

/// The section-kind model (Core ML): Verse, Chorus or something else for a kind of phrase of a song, from
/// `MIDISongSplitter.Analysis.kindFeatures`. Trained on public chord sheets aligned to MIDI songs
/// (`Tools/ug-forms/kindmodel.py`, `docs/song-form-lab.md` §3c3); only the model ships, not the sheets.
/// Nil when the model is not there: the splitter then names sections by its rules.
enum SectionKindModel {
    /// The model's inputs, in `kindFeatures`' order.
    static let featureNames = [
        "pieces", "share", "barsPerPiece", "first", "meanPos", "last", "repeatedOrder", "inARow",
        "drumHits", "drumLoud", "notes", "notesLoud", "hasMelody", "melodyHeight", "melodyNotes",
        "hasWords", "wordsBack", "words", "chords", "tonicStart", "inForm", "offGroove",
        "kick", "snare", "rideShare", "openHatShare", "crashes", "toms", "bassNotes", "chordChanges",
        "changesPerBar", "titleWords",
        "rankShare", "rankFirst", "rankDrumHits", "rankDrumLoud", "rankNotes", "rankNotesLoud",
        "rankMelodyHeight", "rankMelodyNotes", "rankWordsBack", "rankKick", "rankCrashes", "vsPartnerDrumHits",
        "vsPartnerNotes", "vsPartnerMelodyHeight", "vsPartnerMelodyNotes", "vsPartnerWordsBack", "beforePartner",
    ]

    private final class Anchor {}
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: MLModel??

    static var model: MLModel? {
        lock.lock(); defer { lock.unlock() }
        if let cached { return cached }
        let m = load()
        cached = .some(m)
        return m
    }

    /// The compiled model in the app's bundles (Xcode compiles SectionKind.mlmodel); tools and tests: the copy
    /// `xcrun coremlcompiler compile Core/Resources/SectionKind.mlmodel build/` made (Tools/build-songpack.sh).
    private static func load() -> MLModel? {
        if ProcessInfo.processInfo.environment["PEDALBEAT_NO_KIND_MODEL"] != nil { return nil }
        var urls = ResourceBundles.all(Anchor.self).compactMap { $0.url(forResource: "SectionKind", withExtension: "mlmodelc") }
        urls.append(URL(fileURLWithPath: "build/SectionKind.mlmodelc"))
        urls.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/SectionKind.mlmodelc"))
        let config = MLModelConfiguration()
        config.computeUnits = .cpuOnly   // a few small trees: no need to wake the GPU or the Neural Engine
        for u in urls where FileManager.default.fileExists(atPath: u.path) {
            guard let m = try? MLModel(contentsOf: u, configuration: config) else { continue }
            // The model must take exactly the inputs `kindFeatures` makes (a model from other inputs names nothing).
            let inputs = Set(m.modelDescription.inputDescriptionsByName.keys)
            guard inputs == Set(featureNames) else {
                NSLog("PedalBeat: SectionKind model inputs (%d) do not match the splitter's features (%d) — rules name sections",
                      inputs.count, featureNames.count)
                assertionFailure("SectionKind.mlmodel does not match SectionKindModel.featureNames")
                return nil
            }
            return m
        }
        return nil
    }

    /// "V", "C" or "O" for each kind; nil without the model. A song with two or more repeated kinds gets a chorus: when
    /// none is one, the repeated kind most likely a chorus (the model names each kind on its own).
    static func kinds(_ features: [Int: [Double]]) -> [Int: String]? {
        guard let model else { return nil }
        var out: [Int: String] = [:], chorusChance: [Int: Double] = [:]
        for (k, f) in features {
            guard f.count == featureNames.count else {
                assertionFailure("kindFeatures made \(f.count) values, the model takes \(featureNames.count)")
                return nil
            }
            var input: [String: Any] = [:]
            for (name, v) in zip(featureNames, f) { input[name] = v }
            guard let provider = try? MLDictionaryFeatureProvider(dictionary: input),
                  let result = try? model.prediction(from: provider),
                  let kind = result.featureValue(for: "kind")?.stringValue else { continue }
            out[k] = kind
            if let p = result.featureValue(for: "classProbability")?.dictionaryValue["C"] { chorusChance[k] = p.doubleValue }
        }
        // (Not in a song of one repeated kind: that is not all chorus.)
        let repeated = features.filter { $0.value.first ?? 0 > 1 }.keys.sorted()
        if repeated.count >= 2, !repeated.contains(where: { out[$0] == "C" }),
           let best = repeated.max(by: { (chorusChance[$0] ?? 0, -$0) < (chorusChance[$1] ?? 0, -$1) }) {
            out[best] = "C"
        }
        return out
    }
}
