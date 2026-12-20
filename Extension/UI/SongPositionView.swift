import SwiftUI

/// Where the song is, under the parts in the display (Setup and Live), readable at a glance:
/// - the section playing and its bar (VERSE 2 · bar 3/8), Bass Follow's state (Listening · Locked · Plays on) and the
///   next change (→ F in 2);
/// - the whole song as a timeline, each section as wide as it is long, the one playing lit with a playhead in it;
/// - the chords of that section in order, bar by bar in the key you play: the bar playing outlined, the chord
///   sounding lit.
/// Bass Follow knows the place (its song map). Without it, the part the drums play and that part's chords.
struct SongPositionView: View {
    @ObservedObject var model: PedalViewModel
    let status: EngineStatus
    /// The Live view: larger.
    var large = false

    var body: some View {
        // A song from its chart: Bass Follow follows it for everyone; the map is PedalBeat Pro.
        if isChartSong && !model.pro.isPro {
            ChartMapTeaser(model: model, large: large)
        } else {
            map
        }
    }

    private var isChartSong: Bool {
        let i = shownSong(model.engine, selected: model.selectedSong)
        return model.au.library.song(at: i)?.key.hasPrefix(SongLibrary.chartKeyPrefix) ?? false
    }

    @ViewBuilder private var map: some View {
        let engine = model.engine
        let song = shownSong(engine, selected: model.selectedSong)
        let form = displayForm(engine.songForm(song))
        let running = status.state != .stopped
        let pos = engine.followChartPosition
        let bpb = max(1, pos.beatsPerBar > 0 ? pos.beatsPerBar : status.beatsPerBar)
        let shift = playerShift(engine, song: song)
        let starts = form.reduce(into: [0]) { $0.append($0.last! + $1.beats) }
        // The section Bass Follow places the playing in (its chart is the song's form).
        let current: Int? = running && status.bassFollow && pos.songForm && pos.beat >= 0
            ? form.indices.last { starts[$0] <= pos.beat } : nil
        let sounding = status.bassFollow && running && status.followChord != "—" ? status.followChord : ""

        VStack(alignment: .leading, spacing: large ? 8 : 6) {
            if let i = current {
                let inSection = pos.beat - starts[i]
                let cycle = progressionCycle(barChords(form[i].chords, beatsPerBar: bpb, shift: shift))
                let bars = max(1, form[i].beats / bpb)
                header(title: form[i].name, detail: "bar \(inSection / bpb + 1)/\(bars)")
                if form.count > 1 {
                    SongTimeline(form: form, current: i, progress: Double(inSection) / Double(max(form[i].beats, 1)),
                                 partLit: nil, large: large)
                }
                ChordBars(bars: cycle.bars, times: cycle.times, current: (inSection / bpb) % max(cycle.bars.count, 1),
                          sounding: sounding, large: large)
            } else {
                // Not placed (stopped, Bass Follow off or still listening): the part the drums play, its chords.
                let part = running ? max(status.part, 0) : 0
                let steps = Array(engine.store.partChords(song: song, part: part))
                if !form.isEmpty || !steps.isEmpty {
                    header(title: running ? "Part \(part + 1)" : "Song",
                           detail: running && !steps.isEmpty ? "bar \(status.bar + 1)/\(max(status.barsInPattern, 1))" : "")
                    if form.count > 1 {
                        SongTimeline(form: form, current: nil, progress: 0, partLit: running ? part : nil, large: large)
                    }
                    if !steps.isEmpty {
                        let cycle = progressionCycle(barChords(steps, beatsPerBar: bpb, shift: shift))
                        ChordBars(bars: cycle.bars, times: cycle.times,
                                  current: running ? status.bar % max(cycle.bars.count, 1) : nil,
                                  sounding: sounding, large: large)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// The form as the player reads it: a phrase cut where the drums change part comes in pieces of one name
    /// ("Chorus 1", "Chorus 1"): shown as one section. Different parts with the same Ultimate Guitar name
    /// (Verse → Verse on another groove) stay apart.
    private func displayForm(_ form: [SongSection]) -> [SongSection] {
        var out: [SongSection] = []
        for s in form {
            // (Unnamed sections — a song cut by its drum grooves only — stay apart.)
            if let last = out.last, !s.name.isEmpty, last.name == s.name, last.part == s.part {
                out[out.count - 1].chords += s.chords
            } else { out.append(s) }
        }
        return out
    }

    /// "VERSE 2 · bar 3/8" on the left; Bass Follow's state and the next change on the right.
    private func header(title: String, detail: String) -> some View {
        HStack(spacing: 8) {
            // An unnamed section (the song cut by its drum grooves only): just where in it.
            if !title.isEmpty {
                Text(title.uppercased())
                    .font(.system(size: large ? 18 : 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(Theme.accent)
            }
            if !detail.isEmpty {
                Text(detail).font(.system(size: large ? 15 : 12, design: .monospaced)).opacity(0.75)
            }
            Spacer(minLength: 4)
            if status.bassFollow && status.state != .stopped {
                FollowLockBadge(locked: status.followLocked, playsOn: status.followPlaysOn)
                if let next = model.engine.followPrediction {
                    PredictionBadge(next: next.next, inBeats: next.inBeats, trust: next.trust)
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

}

/// A song from its chart without Pro: one line in place of the song map (Bass Follow follows the song anyway).
private struct ChartMapTeaser: View {
    @ObservedObject var model: PedalViewModel
    let large: Bool

    var body: some View {
        Button { _ = model.requirePro(.songCharts) } label: {
            Label("Song map with sections and chords: PedalBeat Pro", systemImage: "music.note.list")
                .font(.system(size: large ? 15 : 12, design: .monospaced))
                .foregroundStyle(Theme.lcdText.opacity(0.6))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .buttonStyle(.plain)
        .help("Follow my guitar knows this song's chords and form already. PedalBeat Pro shows where you are, the sections, the chords and what comes next.")
    }
}

/// The song's sections in order, each as wide as it is long; the one playing lit with a playhead, the others of the
/// same kind a little brighter (a verse comes back). Without a place: the sections of the drums' part lit.
private struct SongTimeline: View {
    let form: [SongSection]
    let current: Int?
    let progress: Double
    let partLit: Int?
    let large: Bool

    var body: some View {
        let total = max(1, form.reduce(0) { $0 + $1.beats })
        let kind = current.map { sectionKind(form[$0].name) }
        GeometryReader { g in
            let gap: CGFloat = 2
            let usable = g.size.width - gap * CGFloat(max(form.count - 1, 0))
            if usable / CGFloat(max(form.count, 1)) < 22 {
                // Too narrow for every section (an iPhone, a long song): the section playing and the next, readable.
                compact
            } else {
            HStack(spacing: gap) {
                ForEach(form.indices, id: \.self) { i in
                    let w = max(4, usable * CGFloat(form[i].beats) / CGFloat(total))
                    let lit = i == current || (current == nil && partLit != nil && form[i].part == partLit)
                    let sameKind = kind != nil && sectionKind(form[i].name) == kind
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(lit ? Theme.accent : Theme.lcdText.opacity(sameKind ? 0.28 : 0.12))
                        Text(label(form[i].name, width: w))
                            .font(.system(size: large ? 12 : 9, weight: lit ? .bold : .medium, design: .monospaced))
                            .foregroundStyle(lit ? Theme.lcd : Theme.lcdText.opacity(0.85))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .padding(.horizontal, 3)
                            .frame(width: w, alignment: .center)
                        if i == current {
                            Rectangle().fill(Theme.lcd).frame(width: 2)
                                .offset(x: max(0, min(w - 2, w * CGFloat(progress))))
                        }
                    }
                    .frame(width: w)
                    .help(form[i].name)
                }
            }
            }
        }
        .frame(height: large ? 26 : 18)
    }

    /// The section playing (lit, with its progress) and the next one; not placed: how many sections, of which kinds.
    private var compact: some View {
        HStack(spacing: 6) {
            if let i = current {
                Text(form[i].name)
                    .font(.system(size: large ? 13 : 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(Theme.lcd)
                    .padding(.horizontal, 6)
                    .frame(maxHeight: .infinity)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 3))
                    .lineLimit(1)
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.lcdText.opacity(0.15))
                        Capsule().fill(Theme.accent).frame(width: g.size.width * CGFloat(min(max(progress, 0), 1)))
                    }
                    .frame(height: 4)
                    .frame(maxHeight: .infinity)
                }
                if i + 1 < form.count {
                    Text("→ \(form[i + 1].name)")
                        .font(.system(size: large ? 13 : 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.lcdText.opacity(0.85))
                        .lineLimit(1)
                        .fixedSize()
                }
            } else {
                var seen = Set<String>()
                let kinds = form.map { sectionKind($0.name) }.filter { seen.insert($0).inserted }
                Text("\(form.count) sections · \(kinds.joined(separator: " · "))")
                    .font(.system(size: large ? 13 : 11, design: .monospaced))
                    .foregroundStyle(Theme.lcdText.opacity(0.8))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
    }

    /// The name, or short when the section is narrow: "Verse 2" → "V2", "Instrumental" → "S", "Part B" → "B".
    private func label(_ name: String, width: CGFloat) -> String {
        if width >= (large ? 90 : 64) { return name }
        let words = name.split(separator: " ")
        let number = words.count > 1 && Int(words.last!) != nil ? String(words.last!) : ""
        let kind = words.first.map(String.init) ?? name
        let letter: String = switch kind {
        case "Instrumental": "S"
        case "Part": words.count > 1 && number.isEmpty ? String(words[1]) : "P"
        default: String(kind.prefix(1))
        }
        return width >= 22 ? letter + number : letter
    }
}

/// One round of a section's progression, bar by bar: the bar playing outlined, the chord sounding lit ("×2" when
/// the section plays it more than once).
private struct ChordBars: View {
    let bars: [[String]]
    let times: Int
    let current: Int?
    let sounding: String
    let large: Bool

    var body: some View {
        let inCurrentBar = current.map { bars.indices.contains($0) && bars[$0].contains(sounding) } ?? false
        HStack(alignment: .center, spacing: 6) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: large ? 74 : 54), spacing: 4)], alignment: .leading, spacing: 4) {
                ForEach(bars.indices, id: \.self) { i in
                    let lit = i == current
                    HStack(spacing: 3) {
                        ForEach(bars[i].indices, id: \.self) { k in
                            let name = bars[i][k]
                            // In the bar playing; when it isn't there (the playing is ahead, or no place yet), wherever
                            // it is in the progression.
                            let playing = !sounding.isEmpty && name == sounding && (lit || !inCurrentBar)
                            Text(name)
                                .font(.system(size: large ? 18 : 13, weight: playing ? .bold : .medium, design: .monospaced))
                                .padding(.horizontal, 3)
                                .foregroundStyle(playing ? Theme.lcd : Theme.lcdText.opacity(name == "–" ? 0.4 : 0.95))
                                .background(playing ? Theme.lcdText : .clear, in: RoundedRectangle(cornerRadius: 3))
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity, minHeight: large ? 32 : 24)
                    .background(Theme.lcdText.opacity(lit ? 0.22 : 0.07), in: RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.accent, lineWidth: lit ? 2 : 0))
                }
            }
            if times > 1 {
                Text("×\(times)")
                    .font(.system(size: large ? 15 : 11, weight: .bold, design: .monospaced))
                    .opacity(0.7)
                    .help("The section plays this progression \(times) times.")
            }
        }
        .help("The chords of the section playing, in order and in the key you play: the bar playing is outlined, the chord sounding lit.")
    }
}
