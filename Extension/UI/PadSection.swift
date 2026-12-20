import SwiftUI

/// Pads (beta, docs/pads.md): a held harmony under the guitar that follows the song's chords and, with Follow my
/// guitar, the ones played. Its switch, sound, level and how it changes; under the bass in the Bass & Pads tab. It
/// plays with the bass off too.
struct PadSection: View {
    @ObservedObject var model: PedalViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Toggle(isOn: Binding(get: { model.padOn }, set: { model.setPadOn($0) })) {
                    HStack(spacing: 6) {
                        Text("Pads").font(.caption.weight(.bold)).foregroundStyle(Theme.dim)
                        BetaBadge()
                    }
                }
                .fixedSize()
                .help("A held harmony under your guitar that follows the chords, so softly you don't hear it change.")
                .accessibilityLabel("Pads, beta")
                Spacer(minLength: 4)
                CardHelpButton(topic: "Pads") { CardHelpText(help: .pads) }
            }
            HStack(alignment: .center, spacing: 8) {
                SummaryLine(text: summary, active: model.padOn)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if model.padOn { PadSoundMenu(model: model).fixedSize() }
            }
            if model.padOn {
                HStack(spacing: 8) {
                    Text("Level").foregroundStyle(Theme.dim)
                    Slider(value: Binding(get: { model.padVolume }, set: { model.setPadVolume($0) }), in: 0...1.5)
                        .accessibilityLabel("Pads level")
                    Text("\(Int((model.padVolume * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .frame(width: 40, alignment: .trailing)
                }
                PadChangeRow(model: model)
                if model.padKitMissing {
                    Text("\(model.padSound.name) plays the \(model.padSound == .celli ? "Cello Section" : "Contrabass Arco") recordings: choose it again in the menu when you are online to download them.")
                        .font(.caption2)
                        .foregroundStyle(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.caption)
        .toggleStyle(.switch)
        .controlSize(.mini)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panelHi.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
    }

    private var summary: String {
        guard model.padOn else { return "Off: a held harmony under the guitar that follows the chords" }
        var parts = [model.padSound.name, "\(Int((model.padVolume * 100).rounded()))%"]
        parts.append(model.bass.follow ? "Follows your chords" : "Follows the song's chords")
        if model.padChange == .smooth { parts.append("Smooth") }
        return parts.joined(separator: " · ")
    }
}

/// Quick (with the bass, in a short crossfade) or Smooth (hidden: a heard chord waits, the voices move slowly).
private struct PadChangeRow: View {
    @ObservedObject var model: PedalViewModel

    var body: some View {
        HStack(spacing: 8) {
            Text("Change").foregroundStyle(Theme.dim)
            Picker("Change", selection: Binding(get: { model.padChange }, set: { model.setPadChange($0) })) {
                ForEach(PadChange.allCases, id: \.rawValue) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .accessibilityLabel("Pads change")
            .help("Quick: the pads take a new chord with the bass, all voices in a short crossfade. Smooth: the change is hidden: a chord only heard waits a moment, the voices move one after another and fade slowly (a chord played by MIDI or predicted is taken at once).")
            Spacer(minLength: 0)
        }
    }
}

/// The pads' sound: the synthesized ones, then the recorded strings (downloaded once).
private struct PadSoundMenu: View {
    @ObservedObject var model: PedalViewModel

    var body: some View {
        Menu {
            Section("Synthesized") {
                ForEach(PadSound.allCases.filter { !$0.isSampled }, id: \.rawValue) { item($0) }
            }
            Section("Recorded strings") {
                ForEach(PadSound.allCases.filter(\.isSampled), id: \.rawValue) { item($0) }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "waveform")
                Text(model.padSound.name).lineLimit(1)
                if let p = model.padKitProgress {
                    Text("\(Int(p * 100)) %").font(.caption.monospacedDigit()).foregroundStyle(Theme.dim)
                }
            }
            .menuAccessibility("Pads sound", value: model.padSound.name)
        }
        .menuStyle(.button)
        .buttonStyle(PanelButtonStyle())
        .frame(maxWidth: 200)
        .help("The pads' sound. Celli and Contrabass are recordings, downloaded the first time you pick them.")
        .task { await model.loadKitCatalog() }
    }

    private func item(_ s: PadSound) -> some View {
        Button { model.setPadSound(s) } label: {
            if s == model.padSound { Label(s.name, systemImage: "checkmark") } else { Text(s.name) }
        }
        .help(s.about)
    }
}
