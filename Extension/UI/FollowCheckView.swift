import Foundation
import SwiftUI

// MARK: - Check

/// "Bass Follow ready?": whether the host runs PedalBeat, guitar audio arrives, its level, and whether a
/// chord is heard. Built from the plugin's input status a few times a second.
struct FollowCheck {
    enum Mark { case ok, warn, fail, wait }

    struct Item: Identifiable {
        let id: String
        let mark: Mark
        let title: String
        let detail: String
    }

    let items: [Item]
    /// Audio or MIDI arrives and a chord is heard.
    let ready: Bool

    /// - Parameters:
    ///   - secondsSinceRender: since the host last ran the plugin.
    ///   - input: the plugin's inputs (Side Chain, track input).
    ///   - isEffect: PedalBeat Drums FX (hears its own track) rather than the instrument.
    ///   - heard: the chord heard now and whether from the guitar.
    ///   - ownApp: PedalBeat runs in its own app (the guitar comes from the audio input chosen there, not a host's
    ///     Side Chain).
    static func make(secondsSinceRender: Double, input: InputStatus, isEffect: Bool, ownApp: Bool = false,
                     heard: (chord: LiveChord, fromGuitar: Bool)?) -> FollowCheck {
        var items: [Item] = []
        let running = secondsSinceRender < 1
        items.append(running
            ? Item(id: "run", mark: .ok, title: "Running", detail: "The host runs PedalBeat.")
            : Item(id: "run", mark: .fail, title: "Not running",
                   detail: "The host doesn't run PedalBeat right now. Start playback or select its track (Logic runs an instrument only while its track is selected or playing)."))

        let level = input.source == .trackInput ? input.trackLevel : input.sideChainLevel
        let hasAudio = running && input.source != .none && level > 0.001
        let midiHeard = heard.map { !$0.fromGuitar } ?? false
        if hasAudio {
            items.append(Item(id: "audio", mark: .ok, title: "Guitar audio",
                              detail: input.source == .trackInput ? "From this track (Drums FX)." : "From the Side Chain."))
            let db = 20 * log10(Double(max(level, 1e-6)))
            let dbText = "\(Int(db.rounded())) dB"
            if level < 0.01 {
                items.append(Item(id: "level", mark: .warn, title: "Level \(dbText)",
                                  detail: "Very quiet: turn the guitar's input or send up."))
            } else if level > 0.98 {
                items.append(Item(id: "level", mark: .warn, title: "Level \(dbText)",
                                  detail: "Clipping: turn the guitar's input or send down a little."))
            } else {
                items.append(Item(id: "level", mark: .ok, title: "Level \(dbText)", detail: "Good."))
            }
        } else if running {
            let (title, detail): (String, String)
            switch (isEffect, input.sideChainResult) {
            case _ where ownApp:
                (title, detail) = ("No guitar input", "Choose the input your guitar is plugged into: Audio… at the bottom of the screen. Then play.")
            case (true, _):
                (title, detail) = ("No guitar audio", "This track is silent: arm it or turn on input monitoring, and play.")
            case (false, nil):
                (title, detail) = ("No guitar audio", "The host sends PedalBeat no audio. Use PedalBeat Drums FX on the guitar track instead (How to Connect).")
            case (false, noErr?):
                (title, detail) = ("Side Chain silent", "Connected, but nothing arrives: play, and check that the guitar track is armed or monitored.")
            case (false, _?):
                (title, detail) = ("No Side Chain", "Choose the guitar track as Side Chain (not PedalBeat's own track), or use PedalBeat Drums FX on the guitar track.")
            }
            items.append(Item(id: "audio", mark: midiHeard ? .wait : .fail, title: title,
                              detail: midiHeard ? "MIDI chords are arriving, so Follow my guitar works without it." : detail))
        }

        if let heard {
            items.append(Item(id: "chord", mark: .ok, title: "Hears \(heard.chord.name)",
                              detail: heard.fromGuitar ? "From the guitar." : "From MIDI chord notes."))
        } else if running {
            items.append(Item(id: "chord", mark: .wait, title: "No chord yet",
                              detail: hasAudio ? "Play a chord." : "Play a chord on the guitar, or on a keyboard (MIDI; Settings › Keyboard Chords)."))
        }
        return FollowCheck(items: items, ready: heard != nil)
    }
}

extension PedalViewModel {
    /// The input check, now.
    func followCheck() -> FollowCheck {
        FollowCheck.make(secondsSinceRender: au.secondsSinceRender, input: au.inputStatus,
                         isEffect: au.isGuitarEffect, ownApp: hostHasMixer, heard: engine.bassFollowHeard)
    }
}

// MARK: - View

/// The check under Bass Follow: one line per step with a mark, and How to Connect per host.
struct FollowCheckView: View {
    @ObservedObject var model: PedalViewModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let check = model.followCheck()
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(check.ready ? "PedalBeat hears you" : "Follow my guitar: input")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(check.ready ? Theme.lcdText : Theme.dim)
                    Spacer(minLength: 4)
                    HowToConnectButton()
                }
                ForEach(check.items) { FollowCheckRow(item: $0) }
            }
            .padding(8)
            .background(Theme.panel.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
        }
    }
}

private struct FollowCheckRow: View {
    let item: FollowCheck.Item

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: item.mark.symbol).foregroundStyle(item.mark.color).frame(width: 14)
            Text(item.title).fontWeight(.semibold)
            Text(item.detail).foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }
}

extension FollowCheck.Mark {
    var symbol: String {
        switch self {
        case .ok: "checkmark.circle.fill"
        case .warn: "exclamationmark.triangle.fill"
        case .fail: "xmark.circle.fill"
        case .wait: "ellipsis.circle"
        }
    }

    var color: Color {
        switch self {
        case .ok: Theme.lcdText
        case .warn: Theme.accent
        case .fail: .pink
        case .wait: Theme.dim
        }
    }
}

// MARK: - How to connect

/// How the guitar reaches Bass Follow, per host.
private enum ConnectHost: String, CaseIterable, Identifiable {
    case logic = "Logic / MainStage", aum = "AUM", loopy = "Loopy Pro", midi = "Keyboard (MIDI)"
    var id: String { rawValue }
    /// The tab's name (short, so four fit; MainStage is in Logic's steps).
    var label: String {
        switch self {
        case .logic: "Logic"
        case .aum: "AUM"
        case .loopy: "Loopy Pro"
        case .midi: "Keyboard"
        }
    }

    var steps: [LocalizedStringKey] {
        switch self {
        case .logic: [
            "On the guitar's **audio track**, add **PedalBeat Drums FX** in an Audio FX slot. It hears that track and plays drums and bass on top. The simplest way.",
            "Or with PedalBeat as a **software instrument**: in the plugin window's header, set **Side Chain** to the guitar track (not to PedalBeat's own track).",
            "Arm the guitar track or turn on input monitoring, so its audio flows. Logic runs an instrument only while its track is selected or playing.",
            "**MainStage**: the same, with PedalBeat Drums FX on the guitar's channel strip.",
        ]
        case .aum: [
            "Add a channel with your guitar's **audio input**.",
            "In that channel's effect slot, add **PedalBeat Drums FX**. It hears the guitar and plays drums and bass into the same channel.",
            "Route MIDI from your pedal to PedalBeat Drums FX.",
        ]
        case .loopy: [
            "Use your guitar's **input** (an input or audio track).",
            "Add **PedalBeat Drums FX** to its effects. It hears the guitar and plays drums and bass on top.",
            "Route MIDI from your pedal to PedalBeat (see Loopy Pro's MIDI settings).",
        ]
        case .midi: [
            "Chords played on a **keyboard** (or a MIDI guitar, or from another app) drive Follow my guitar too, with or without guitar audio.",
            "In **Settings › Keyboard Chords**, set the keyboard's **Chord Channel**: then only it counts, and its sound changes don't switch songs.",
            "**Standalone**: every MIDI input reaches PedalBeat. **AUM / Loopy Pro**: route the keyboard to PedalBeat in the MIDI matrix, next to the piano.",
            "**Logic**: record-enable both the piano track and the PedalBeat track; the keyboard then plays both. **MainStage**: layer the PedalBeat channel strip under the keyboard.",
        ]
        }
    }
}

private struct HowToConnectButton: View {
    @State private var shown = false

    var body: some View {
        Button { shown = true } label: {
            Label("How to Connect", systemImage: "cable.connector").font(.caption).touchTarget()
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.accent)
        .help("How the guitar reaches Follow my guitar in Logic, AUM, Loopy Pro, or by MIDI")
        .popover(isPresented: $shown) { HowToConnect().presentationCompactAdaptation(.popover) }
        .task {
            // PEDALBEAT_SHOW=connect (environment, plug-in in the app's process): open, for screenshots.
            if ProcessInfo.processInfo.environment["PEDALBEAT_SHOW"]?.contains("connect") == true { shown = true }
        }
    }
}

private struct HowToConnect: View {
    @AppStorage("followConnectHost") private var host = ConnectHost.defaultHost.rawValue

    var body: some View {
        let current = ConnectHost(rawValue: host) ?? .defaultHost
        VStack(alignment: .leading, spacing: 12) {
            Text("Connect Your Guitar").font(.headline)
            Picker("Host", selection: $host) {
                ForEach(ConnectHost.allCases) { Text($0.label).tag($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            // Every host's steps laid out on top of each other, only the chosen one seen: the popover is as tall as
            // the longest and keeps its size when another host is picked (a popover that doesn't grow cut it off).
            ZStack(alignment: .topLeading) {
                ForEach(ConnectHost.allCases) { h in
                    ConnectSteps(steps: h.steps)
                        .opacity(h == current ? 1 : 0)
                        .accessibilityHidden(h != current)
                }
            }
            Text("A clean signal (DI or a send before distortion) is recognised best.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .padding()
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .preferredColorScheme(.dark)
    }
}

/// One host's steps, numbered.
private struct ConnectSteps: View {
    let steps: [LocalizedStringKey]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(i + 1)").font(.subheadline.weight(.bold)).foregroundStyle(Theme.accent)
                    Text(step).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

private extension ConnectHost {
    static var defaultHost: ConnectHost {
        #if os(macOS)
        .logic
        #else
        .aum
        #endif
    }
}
