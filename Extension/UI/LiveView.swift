import SwiftUI

/// What the on-screen pedal does next in each state (see `PedalButton` and `Sequencer` command handling):
/// tap = start / fill / resume, hold = transition (next part), double tap = outro.
enum PedalHint {
    static func actions(state: PlayState, partCount: Int) -> [String] {
        let parts = partCount > 1
        switch state {
        case .stopped: return ["Tap · Start"]
        case .paused: return ["Tap · Resume"]
        case .main: return ["Tap · Fill", parts ? "Hold · Next Part" : "Hold · Fill", "2× · Outro"]
        case .intro, .fill: return (parts ? ["Hold · Next Part"] : []) + ["2× · Outro"]
        case .transition: return ["2× · Outro"]
        case .outro: return ["Ending …"]
        }
    }
}

extension PlayState {
    /// A symbol next to the state, so it doesn't read by colour alone.
    var symbol: String {
        switch self {
        case .stopped: "stop.fill"
        case .intro, .main: "play.fill"
        case .fill: "sparkles"
        case .transition: "arrow.right.to.line"
        case .outro: "flag.checkered"
        case .paused: "pause.fill"
        }
    }

    var color: Color {
        switch self {
        case .stopped: Theme.dim
        case .paused: .yellow
        case .fill, .transition: Theme.accent
        case .outro: .pink
        default: Theme.lcdText
        }
    }
}

/// The state badge (label and symbol) of the display.
struct StateBadge: View {
    let status: EngineStatus
    var size: CGFloat = 15
    /// Only the symbol (a narrow display: the song's name needs the room).
    var iconOnly = false

    var body: some View {
        let s = status.state
        let text = s == .fill && status.fillCount > 1 ? "\(s.label) \(status.fillNumber)/\(status.fillCount)" : s.label
        Label(text, systemImage: s.symbol)
            .labelStyle(BadgeLabelStyle(iconOnly: iconOnly))
            .accessibilityLabel(text)
            .font(.system(size: size, weight: .bold, design: .monospaced))
            .lineLimit(1).minimumScaleFactor(0.6)
            .padding(.horizontal, size * 0.55).padding(.vertical, size * 0.2)
            .background(s.color.opacity(0.25), in: RoundedRectangle(cornerRadius: 4))
            .foregroundStyle(s.color)
    }
}

/// A badge's label: symbol and text, or the symbol alone.
private struct BadgeLabelStyle: LabelStyle {
    let iconOnly: Bool

    func makeBody(configuration: Configuration) -> some View {
        if iconOnly {
            configuration.icon
        } else {
            Label(configuration)
        }
    }
}

// MARK: - Live view

/// The stage view: only what matters while playing, large. Everything else is in Setup.
struct LiveView: View {
    @ObservedObject var model: PedalViewModel
    let compact: Bool
    @Binding var showHelp: Bool

    var body: some View {
        VStack(spacing: compact ? 10 : 14) {
            LiveTopBar(model: model, showHelp: $showHelp)
            TimelineView(.periodic(from: .now, by: 1.0 / 30)) { _ in
                LiveDisplay(model: model, status: model.engine.status, compact: compact)
            }
            if compact {
                PedalButton(model: model, large: true)
                    .frame(maxWidth: 300, maxHeight: .infinity)
                TransportBar(model: model, live: true)
                HStack(spacing: 10) {
                    LiveSongButton(model: model, delta: -1)
                    LiveSongButton(model: model, delta: 1)
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 16) {
                    LiveSongButton(model: model, delta: -1)
                        .frame(maxHeight: 140)
                    PedalButton(model: model, large: true)
                        .frame(maxWidth: 340)
                    LiveSongButton(model: model, delta: 1)
                        .frame(maxHeight: 140)
                }
                .frame(maxHeight: .infinity)
                TransportBar(model: model, live: true)
            }
        }
        .padding(compact ? 10 : 14)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Setup switch, tempo and tap tempo.
private struct LiveTopBar: View {
    @ObservedObject var model: PedalViewModel
    @Binding var showHelp: Bool

    var body: some View {
        HStack(spacing: 10) {
            // Narrow windows: Setup as an icon, then Settings and Help too (their own ViewThatFits).
            ViewThatFits(in: .horizontal) {
                leftButtons(text: true)
                leftButtons(text: false)
            }
            Spacer()
            TempoValue(model: model, size: 30, stacked: false)
            Button { model.tapTempo() } label: { Text("TAP").bold().frame(minWidth: 52) }
                .buttonStyle(PanelButtonStyle(highlight: true, large: true))
                .accessibilityLabel("Tap tempo")
        }
    }

    private func leftButtons(text: Bool) -> some View {
        HStack(spacing: 10) {
            // Lit like Live in Setup: the same switch, this side leaves the stage view.
            Button { model.liveView = false } label: { TopLabel("Exit Live", "music.mic", text: text) }
                .buttonStyle(PanelButtonStyle(highlight: true, large: true))
                .help("Leave the stage view, back to Setup: bass, percussion, mix and settings")
                .accessibilityLabel("Exit Live")
                .fixedSize()
            SettingsButtons(model: model, showHelp: $showHelp)
        }
    }
}

/// Song, state, beat, bar, Bass Follow chord and the parts, large.
private struct LiveDisplay: View {
    @ObservedObject var model: PedalViewModel
    let status: EngineStatus
    let compact: Bool

    var body: some View {
        let playing = status.song >= 0 && status.state != .stopped ? model.au.library.song(at: status.song) : nil
        let shown = playing ?? model.currentSong
        let place = model.setlistPlace(of: shown)
        VStack(alignment: .leading, spacing: compact ? 8 : 12) {
            HStack(alignment: .center) {
                Text(place?.title ?? Self.title(shown))
                    .font(.system(size: compact ? 28 : 40, weight: .semibold, design: .monospaced))
                    .onTapGesture { model.showSongs = true }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Opens the beats and songs")
                    .lineLimit(1).minimumScaleFactor(0.5)
                Spacer()
                StateBadge(status: status, size: compact ? 16 : 20)
            }
            let next = playing != nil && playing?.id != model.selectedSong ? model.currentSong : nil
            if next != nil || status.pendingOutro || status.pendingTransition || status.pendingFill {
                HStack(spacing: 12) {
                    if let next {
                        Text("NEXT ▸ \(Self.title(next))")
                            .font(.system(size: compact ? 16 : 20, weight: .bold, design: .monospaced))
                            .foregroundStyle(Theme.accent)
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                    Spacer()
                    pending
                }
            }
            HStack(spacing: compact ? 8 : 12) {
                BeatDots(status: status, size: compact ? 20 : 28, spacing: compact ? 8 : 12)
                Spacer()
                if let place {
                    Text("SET \(place.number)/\(place.count)")
                        .font(.system(size: compact ? 14 : 18, weight: .bold, design: .monospaced))
                        .foregroundStyle(Theme.lcdText.opacity(0.7))
                        .accessibilityLabel("Setlist song \(place.number) of \(place.count)")
                }
                if status.state != .stopped {
                    Text("BAR \(status.bar + 1)/\(max(status.barsInPattern, 1))")
                        .font(.system(size: compact ? 16 : 20, weight: .bold, design: .monospaced))
                }
            }
            if status.bassFollow {
                HStack(spacing: 10) {
                    // Stopped: the chord heard now (playing: the one the bass follows); the guitar's level always.
                    let chord = status.state == .stopped
                        ? (model.engine.bassFollowHeard?.chord.name ?? "—") : status.followChord
                    Text("FOLLOW \(chord)")
                        .font(.system(size: compact ? 20 : 26, weight: .bold, design: .monospaced))
                        .foregroundStyle(Theme.accent)
                    LevelMeter(level: status.guitarLevel, label: "Guitar level", color: Theme.accent)
                        .frame(width: 60, height: 10)
                    if status.guitarLevel <= 0.02 {
                        Text("no guitar").font(.system(size: 14, design: .monospaced)).foregroundStyle(Theme.dim)
                    }
                    Spacer()
                }
            }
            LiveParts(model: model, status: status, compact: compact)
            SongPositionView(model: model, status: status, large: !compact)
        }
        .foregroundStyle(Theme.lcdText)
        .padding(compact ? 12 : 16)
        .background(Theme.lcd, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.lcdText.opacity(0.18)))
    }

    private static func title(_ song: SongInfo?) -> String {
        song?.name.components(separatedBy: " · ").last ?? "—"
    }

    @ViewBuilder private var pending: some View {
        let font = Font.system(size: compact ? 14 : 17, weight: .bold, design: .monospaced)
        if status.pendingOutro { Label("OUTRO QUEUED", systemImage: "flag.checkered").font(font).foregroundStyle(.pink) }
        else if status.pendingTransition { Label("NEXT PART QUEUED", systemImage: "arrow.right.to.line").font(font).foregroundStyle(Theme.accent) }
        else if status.pendingFill { Label("FILL QUEUED", systemImage: "sparkles").font(font).foregroundStyle(Theme.accent) }
    }
}

/// The parts as large buttons (at least 44 pt high for touch).
private struct LiveParts: View {
    @ObservedObject var model: PedalViewModel
    let status: EngineStatus
    let compact: Bool
    /// The Mini view: narrower buttons (36 pt), so several parts fit next to the pedal.
    var mini = false

    var body: some View {
        let count = status.state == .stopped ? (model.currentSong?.partCount ?? 1) : max(status.partCount, 1)
        HStack(spacing: 8) {
            ForEach(0..<count, id: \.self) { i in
                let active = status.state != .stopped && status.part == i
                Button { model.gotoPart(i) } label: {
                    Text("\(i + 1)")
                        .font(.system(size: compact ? 18 : 22, weight: .bold, design: .monospaced))
                        .frame(minWidth: mini ? 36 : compact ? 48 : 60, minHeight: mini ? 36 : 44)
                        .background(active ? Theme.lcdText : Theme.lcdText.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                        .foregroundStyle(active ? Theme.lcd : Theme.lcdText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Part \(i + 1)\(active ? ", playing" : "")")
                .help("Transition to part \(i + 1)")
            }
            Spacer()
        }
    }
}

/// Previous or next song, with its name.
private struct LiveSongButton: View {
    @ObservedObject var model: PedalViewModel
    let delta: Int
    var minHeight: CGFloat = 88

    var body: some View {
        // Refreshed with the pedal: it moves through the setlist too.
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in button }
    }

    private var button: some View {
        let name = model.stepTitle(delta)
        return Button { model.step(delta) } label: {
            VStack(spacing: 6) {
                Image(systemName: delta < 0 ? "backward.end.fill" : "forward.end.fill").font(.system(size: 26))
                Text(name ?? " ")
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                    .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: minHeight, maxHeight: .infinity)
        }
        .buttonStyle(PanelButtonStyle())
        .disabled(name == nil)
        .accessibilityLabel(delta < 0 ? "Previous song" : "Next song")
        .accessibilityValue(name ?? "none")
    }
}

// MARK: - Mini view

/// Low plugin windows (GarageBand's compact view, a small AUM or Loopy Pro window): the display, the pedal and
/// previous / next song side by side. Setup and Live need more height.
struct MiniView: View {
    /// Windows lower than this get the Mini view.
    static let maxHeight: CGFloat = 440

    @ObservedObject var model: PedalViewModel

    var body: some View {
        GeometryReader { geo in
            // Narrow too: no room for the song buttons (the pedal and MIDI still change songs).
            let songButtons = geo.size.width >= 560
            let pedal = min(geo.size.height, geo.size.width * (songButtons ? 0.3 : 0.4), 260)
            HStack(spacing: 10) {
                TimelineView(.periodic(from: .now, by: 1.0 / 30)) { _ in
                    MiniDisplay(model: model, status: model.engine.status)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                PedalButton(model: model)
                    .frame(width: pedal, height: pedal)
                    .frame(maxHeight: .infinity)
                if songButtons {
                    VStack(spacing: 8) {
                        LiveSongButton(model: model, delta: -1, minHeight: 0)
                        LiveSongButton(model: model, delta: 1, minHeight: 0)
                    }
                    .frame(width: 120)
                }
            }
        }
        .padding(10)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct MiniDisplay: View {
    @ObservedObject var model: PedalViewModel
    let status: EngineStatus

    var body: some View {
        let playing = status.song >= 0 && status.state != .stopped ? model.au.library.song(at: status.song) : nil
        let shown = playing ?? model.currentSong
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Text(model.setlistPlace(of: shown)?.title ?? shown?.name.components(separatedBy: " · ").last ?? "—")
                    .font(.system(size: 22, weight: .semibold, design: .monospaced))
                    .lineLimit(1).minimumScaleFactor(0.5)
                Spacer(minLength: 4)
                StateBadge(status: status, size: 13)
            }
            HStack(spacing: 8) {
                BeatDots(status: status, size: 16, spacing: 8)
                Spacer(minLength: 4)
                Text("\(Int(status.effectiveTempo.rounded())) BPM")
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
            }
            if status.bassFollow {
                Text("FOLLOW \(status.followChord)")
                    .font(.system(size: 16, weight: .bold, design: .monospaced))
                    .foregroundStyle(Theme.accent)
            }
            Spacer(minLength: 0)
            LiveParts(model: model, status: status, compact: true, mini: true)
        }
        .foregroundStyle(Theme.lcdText)
        .padding(12)
        .background(Theme.lcd, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.lcdText.opacity(0.18)))
    }
}
