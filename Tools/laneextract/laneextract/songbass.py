"""E6: bass for the song pack.

Each song's own drums come from `midi-songs/drum_songs/<Artist>/<Title>/` (extract_drums.py). The bass of
a groove is cut from exactly the bars of the source MIDI where that drum groove plays: the source is split
into bars the way extract_drums.py splits it, the groove file's bars are found there by the same 16th-note
signature, and the bass loop is the medoid / consensus of the bass in those bars (`parts.build_loop`).

    python3 -m laneextract songpack <midi_songs_dir> <out_dir>

<midi_songs_dir> holds drum_songs/, shaker_songs/, tambourine_songs/, clap_songs/, midis/ and
midi_songs_available.json. Writes into <out_dir>:
  drum_songs/…        the drum files unchanged, plus "Groove A Bass.mid" …, "Groove A Fill 1 Bass.mid" …, "Intro Bass.mid", "Ending Bass.mid",
                      and song.json with the bass in its layout, "bassRoot" (pitch class of the song's key) and
                      "chords" (each chord of the source with its share of the song, for Bass Follow) and
                      "bassChords" (per bass file, the chord each note counts as played over: the lines are written
                      chord-relative on the key's root, so the root with the quality of the note's chord: "E", "Em",
                      "E5" for a power chord or a passing note);
                      each part gets "chords": its chord progression in order ("Bm:4 F#:4 …", chord:beats, one
                      cycle from the start of the sections where its groove plays), for Bass Follow's prediction;
                      and "form": the whole song in order, its sections (intro, verse 1, chorus 1, …) each with its
                      chords and their lengths in beats and the part whose groove plays there
  shaker_songs/ tambourine_songs/ clap_songs/   copied unchanged
  songpack_report.md, songpack.json
"""
from __future__ import annotations

import json
import os
import re
import shutil
import statistics
from collections import Counter

from . import harmony, midiout, parts, quant, roles, smf, structure, timemap
from .timemap import U

PPQ = 480
GRID = PPQ // 4                     # extract_drums.py compares bars on 16ths
PERC_FOLDERS = ("shaker_songs", "tambourine_songs", "clap_songs")
MIN_BASS_SHARE = 0.4                # a groove gets bass if the bass plays in this share of its bars
FILL_SAME = 0.7                     # a fill's bass with this share of the groove's notes is no fill of its own
MIN_CHORD_SHARE = 0.01              # chords under this share of the song are left out of "chords"
MINOR_QUALITIES = {"min", "m7", "dim"}
MAJOR_QUALITIES = {"maj", "7", "maj7", "sus4"}
MAJOR_SCALE = {0, 2, 4, 5, 7, 9, 10, 11}   # Ionian + Mixolydian: scale tones of a major chord
MINOR_SCALE = {0, 2, 3, 5, 7, 8, 9, 10}    # Aeolian + Dorian: scale tones of a minor chord


def bass_scales(h) -> dict[int, list[tuple[int, int, str]]]:
    """Per bar, like parts._bass_events: (pos, rel, letter) with the scale each bass note was written in
    (the app's BassScale: M a major chord's scale tone, m a minor chord's, - chromatic, ? unknown), so Bass
    Follow can keep its degree in the live chord's scale."""
    by_bar: dict[int, list] = {}
    for c in h.chords:
        by_bar.setdefault(c.bar, []).append(c)

    def chord_at(bar: int, pos: int):
        return next((c for c in by_bar.get(bar, []) if c.start <= pos < c.end), None)

    out: dict[int, list] = {}
    ns = h.notes
    for i, n in enumerate(ns):
        if n.deg == "?":
            continue
        rel = n.rel                                  # the same re-aiming as parts._bass_events
        if n.role in ("anticipation", "approach"):
            octave = 12 * round(rel / 12)
            if n.role == "anticipation":
                rel = octave
            elif i + 1 < len(ns):
                step = ns[i + 1].pitch - n.pitch
                rel = 12 * round((rel + step) / 12) - step
            letter = "-"
        else:
            c = chord_at(n.bar, n.pos)
            iv = n.rel % 12
            if c is None or c.root is None:
                letter = "?"
            elif c.quality in MAJOR_QUALITIES:
                letter = "M" if iv in MAJOR_SCALE else "-"
            elif c.quality in MINOR_QUALITIES:
                letter = "m" if iv in MINOR_SCALE else "-"
            else:
                letter = "?"                         # power chord: no third to go by
        out.setdefault(n.bar, []).append((n.pos, rel, letter))
    return out


def chord_name(c) -> str:
    """A chord as the app names it: "Bm", "F#", "E5" (power chord: no third), "N" (none)."""
    if c is None or c.root is None:
        return "N"
    if c.quality == "5":
        return harmony.PC[c.root] + "5"
    return harmony.PC[c.root] + ("m" if c.quality in MINOR_QUALITIES else "")


PERIODS = (1, 2, 4, 8, 16)          # bars a progression cycle may have
CYCLE_MATCH = 0.85                  # share of beats a cycle must repeat with


def beat_chords(h, tm_bars: list[int], units_per_beat: int, beats_per_bar: int) -> list[str]:
    """The chord on each beat of `tm_bars` (laneextract bar indices), in order."""
    by_bar: dict[int, list] = {}
    for c in h.chords:
        by_bar.setdefault(c.bar, []).append(c)
    out = []
    for b in tm_bars:
        for j in range(beats_per_bar):
            pos = j * units_per_beat
            out.append(chord_name(next((c for c in by_bar.get(b, []) if c.start <= pos < c.end), None)))
    return out


def chord_cycle(seq: list[str], beats_per_bar: int) -> list[str]:
    """The shortest whole-bar cycle the beat sequence repeats with (at most 16 bars)."""
    bars = len(seq) // beats_per_bar
    for period in PERIODS:
        step = period * beats_per_bar
        if 2 * period > bars:
            break
        total = len(seq) - step
        if total > 0 and sum(seq[i] == seq[i + step] for i in range(total)) / total >= CYCLE_MATCH:
            return seq[:step]
    return seq[:min(bars, 16) * beats_per_bar]


def runs(bars: set[int]) -> list[list[int]]:
    """Consecutive runs of bar indices."""
    out: list[list[int]] = []
    for b in sorted(bars):
        if out and b == out[-1][-1] + 1:
            out[-1].append(b)
        else:
            out.append([b])
    return out


def encode_steps(cycle: list[str]) -> str:
    """"Bm:4 F#:2 A:2" (chord:beats), run-length over the cycle."""
    steps: list[list] = []
    for name in cycle:
        if steps and steps[-1][0] == name:
            steps[-1][1] += 1
        else:
            steps.append([name, 1])
    return " ".join(f"{n}:{k}" for n, k in steps)


def loop_scales(loop, windows: list[list[int]] | None, scales: dict, units: int, grid: str) -> list[str]:
    """The scale letter of each loop note: the most common one of the source notes it was built from."""
    out = []
    for p, _, v, _ in loop.notes:
        k = p // units
        votes: Counter = Counter()
        for w in windows or []:
            if k < len(w):
                for pos, rel, letter in scales.get(w[k], []):
                    if rel == v and parts.regrid(pos, grid) + k * units == p:
                        votes[letter] += 1
        out.append(votes.most_common(1)[0][0] if votes else "?")
    return out


def chord_shares(h) -> dict[str, float]:
    """Each major / minor chord of the song with its share of the song's chord time (Bass Follow's prior).
    Sevenths and sus chords count as their triad's quality, power chords half major, half minor;
    uncertain chords count less."""
    acc: dict[str, float] = {}
    for c in h.chords:
        if c.root is None or c.end <= c.start:
            continue
        w = (c.end - c.start) * (0.4 + 0.6 * max(0.0, min(1.0, c.conf)))
        name = harmony.PC[c.root]
        if c.quality == "5":
            acc[name] = acc.get(name, 0.0) + w / 2
            acc[name + "m"] = acc.get(name + "m", 0.0) + w / 2
        else:
            key = name + ("m" if c.quality in MINOR_QUALITIES else "")
            acc[key] = acc.get(key, 0.0) + w
    total = sum(acc.values())
    if total <= 0:
        return {}
    shares = {k: v / total for k, v in acc.items() if v / total >= MIN_CHORD_SHARE}
    return {k: round(v, 3) for k, v in sorted(shares.items(), key=lambda kv: -kv[1])}


def _clean(s: str) -> str:
    """Folder name of an artist or title, as extract_drums.py writes it."""
    return re.sub(r"\s+", " ", re.sub(r'[\\/:*?"<>|]+', " ", s)).strip(" .") or "Unknown"


# ---------------------------------------------------------------- bars as extract_drums.py sees them

def _hits(song: smf.Song) -> list[tuple[int, int, int]]:
    """Channel-10 note-ons at 480 PPQ: (tick, note, velocity)."""
    return sorted((round(n.start * PPQ / song.ppq), n.pitch, n.velocity) for n in song.notes if n.channel == 9)


def _bars(hits: list[tuple[int, int, int]], bar_len: int) -> list[list[tuple[int, int, int]]]:
    by: dict[int, list] = {}
    for t, n, v in hits:
        by.setdefault(t // bar_len, []).append((t % bar_len, n, v))
    return [by.get(i, []) for i in range(max(by) + 1)] if by else []


def _sig(bar: list[tuple[int, int, int]]) -> frozenset:
    return frozenset((n, round(o / GRID)) for o, n, _ in bar)


def _musical(bar: list[tuple[int, int, int]]) -> bool:
    s = {n for _, n, _ in bar}
    return len(bar) >= 6 and bool(s & {35, 36}) and bool(s & {38, 39, 40})


class DrumFile:
    """A file of a drum song: its bars (signatures), tempo and meter."""

    def __init__(self, path: str):
        s = smf.parse(path)
        self.name = os.path.basename(path)
        num, den = (s.timesigs[0][1], s.timesigs[0][2]) if s.timesigs else (4, 4)
        self.num, self.den = num, den
        self.bar_len = num * PPQ * 4 // den
        self.tempo = 60_000_000 / s.tempos[0][1] if s.tempos else 120.0
        hits = _hits(s)
        self.n_bars = max(1, round(s.end_tick * PPQ / s.ppq / self.bar_len)) if s.end_tick else 1
        bars = _bars(hits, self.bar_len)
        bars += [[] for _ in range(self.n_bars - len(bars))]
        self.sigs = [_sig(b) for b in bars[:self.n_bars]]

    @property
    def label(self) -> str:
        return f"{self.num}/{self.den}"

    @property
    def beat_ticks(self) -> int:
        if self.den == 8 and self.num % 3 == 0 and self.num > 3:
            return PPQ * 3 // 2
        return PPQ * 4 // self.den


def _occurrences(src: list[frozenset], pattern: list[frozenset]) -> list[int]:
    k = len(pattern)
    return [i for i in range(len(src) - k + 1) if all(src[i + j] == pattern[j] for j in range(k))]


# ---------------------------------------------------------------- one song

class SongResult:
    def __init__(self, folder: str):
        self.folder = folder
        self.reason = ""                 # why there is no bass
        self.grooves: dict[str, dict] = {}
        self.intro = self.ending = ""
        self.fills: dict[str, list[str]] = {}   # per groove letter: what each fill got ("file", "same", "silent", "none")
        self.key = None


def _analysis(path: str):
    s = smf.parse(path)
    lanes = roles.split_lanes(s)
    bass = next((l for l in lanes if l.role == "bass"), None)
    if not bass:
        return s, None, None, None, lanes
    tm = timemap.build(s, offset=0)          # extract_drums.py's grid starts at tick 0
    qb = quant.quantise(bass.notes, tm)
    h = harmony.analyse(tm, lanes, qb)
    return s, tm, qb, h, lanes


SECTION_NAMES = {"intro": "Intro", "verse": "Verse", "chorus": "Chorus", "bridge": "Bridge", "outro": "Outro",
                 "solo": "Instrumental", "instrumental": "Instrumental", "part": "Part"}


PHRASE_LENGTHS = (8, 16, 12, 4)   # chord phrase lengths in bars, in order of preference (most verses: 8)
PHRASE_MATCH = 0.75               # share of equal bars for two phrases to be the same
PHRASE_COVER = 0.6                # share of the middle bars in repeated phrases for the chords to name the form


def _bar_chords(h, bars: list[int], units_per_beat: int, beats_per_bar: int) -> list[tuple]:
    seq = beat_chords(h, bars, units_per_beat, beats_per_bar)
    return [tuple(seq[i:i + beats_per_bar]) for i in range(0, len(seq), beats_per_bar)]


def _same_phrase(a: list[tuple], b: list[tuple]) -> bool:
    n = min(len(a), len(b))
    if n == 0 or n < PHRASE_MATCH * max(len(a), len(b)):
        return False
    return sum(a[i] == b[i] for i in range(n)) >= PHRASE_MATCH * n


def _phrases(secs, bar_chords, length: int):
    """The sections cut into `length`-bar phrases (intro and outro whole, a short tail joins the phrase
    before it), each with its kind (phrases with the same chords, in order of first appearance; None for
    intro and outro), and the share of the middle bars that are in a kind that comes more than once."""
    chunks = []
    for sec in secs:
        bars = list(range(sec.start, sec.end))
        if sec.label in ("intro", "outro"):
            chunks.append([sec.label, bars, None])
            continue
        pieces = [bars[k:k + length] for k in range(0, len(bars), length)]
        if len(pieces) > 1 and len(pieces[-1]) < length // 2:
            tail = pieces.pop()
            pieces[-1] += tail
        chunks += [[sec.label, piece, None] for piece in pieces]
    kinds: list[list[tuple]] = []
    for c in chunks:
        if c[0] in ("intro", "outro"):
            continue
        chords = bar_chords(c[1])
        k = next((i for i, ref in enumerate(kinds) if _same_phrase(chords, ref)), None)
        if k is None:
            kinds.append(chords)
            k = len(kinds) - 1
        c[2] = k
    # A kind always followed by the same other kind (and that one always after it) is one longer phrase:
    # the two halves of a 16-bar verse.
    changed = True
    while changed:
        changed = False
        for a in range(len(kinds)):
            idx = [i for i, c in enumerate(chunks) if c[2] == a]
            if len(idx) < 2 or any(i + 1 >= len(chunks) for i in idx):
                continue
            b = chunks[idx[0] + 1][2]
            if b is None or b == a or any(chunks[i + 1][2] != b or chunks[i + 1][1][0] != chunks[i][1][-1] + 1
                                          for i in idx):
                continue
            if sum(c[2] == b for c in chunks) != len(idx):
                continue
            for i in reversed(idx):
                chunks[i][1] += chunks[i + 1][1]
                del chunks[i + 1]
            changed = True
            break
    used = sorted({c[2] for c in chunks if c[2] is not None}, key=lambda k: next(i for i, c in enumerate(chunks) if c[2] == k))
    renum = {k: i for i, k in enumerate(used)}
    for c in chunks:
        if c[2] is not None:
            c[2] = renum[c[2]]
    kinds = [None] * len(used)
    count = Counter(c[2] for c in chunks if c[2] is not None)
    middle = sum(len(c[1]) for c in chunks if c[2] is not None)
    covered = sum(len(c[1]) for c in chunks if c[2] is not None and count[c[2]] > 1)
    return chunks, len(kinds), count, covered / middle if middle else 0.0


def song_form(st, h, part_of_bar, units_per_beat: int, beats_per_bar: int) -> list[dict]:
    """The song's sections in order: name ("Verse 2"; numbered when the kind comes more than once), the
    chords with their lengths in beats, and the part whose groove plays there (majority of its bars).

    The structure analysis finds where sections start and the intro and outro, but often not which
    are verses and which choruses (it goes by the arrangement, and lumps a verse and its chorus into one
    section). So the sections between intro and outro are cut into chord phrases (8 bars, else 16, 12
    or 4, the first that explains the song; a phrase always followed by the same other one joins it);
    phrases with the same chords are the same kind: the first kind that comes
    again is the Verse, the second the Chorus, further repeated ones Part, one-off ones Bridge (the
    first) or Part; runs of the same kind are one section. When the phrases do not explain the song
    (fewer than two repeated kinds, or less than 60 % of it in repeated ones) it keeps the analysis' sections."""
    secs = [sec for sec in st.sections if sec.bars > 0]
    bar_chords = lambda bars: _bar_chords(h, bars, units_per_beat, beats_per_bar)  # noqa: E731
    best = None
    for length in PHRASE_LENGTHS:
        chunks, n_kinds, count, cover = _phrases(secs, bar_chords, length)
        repeated = [k for k in range(n_kinds) if count[k] > 1]
        if len(repeated) < 2 or cover < PHRASE_COVER:
            continue
        best = (cover, chunks, n_kinds, repeated)
        break
    if best is not None:
        _, chunks, n_kinds, repeated = best
        names = {k: (["verse", "chorus"][i] if i < 2 else "part") for i, k in enumerate(repeated)}
        bridge_used = False
        for k in range(n_kinds):
            if k not in names:
                names[k] = "instrumental" if bridge_used else "bridge"
                bridge_used = True
        for c in chunks:
            if c[2] is not None:
                c[0] = names[c[2]]
    else:
        chunks = [[sec.label, list(range(sec.start, sec.end)), -1 - i] for i, sec in enumerate(secs)]
    # Runs of one kind (and one phrase kind) become one section.
    merged = []
    for label, bars, k in chunks:
        if merged and merged[-1][0] == label and merged[-1][2] == k and merged[-1][1][-1] + 1 == bars[0]:
            merged[-1][1] += bars
        else:
            merged.append([label, list(bars), k])
    total = Counter(m[0] for m in merged)
    seen: Counter = Counter()
    out = []
    for label, bars, _ in merged:
        name = SECTION_NAMES.get(label, "Part")
        seen[label] += 1
        if total[label] > 1:
            name += f" {seen[label]}"
        votes = Counter(p for p in (part_of_bar(b) for b in bars) if p is not None)
        entry = {"name": name, "chords": encode_steps(beat_chords(h, bars, units_per_beat, beats_per_bar))}
        if votes:
            entry["part"] = votes.most_common(1)[0][0]
        out.append(entry)
    return out


def build_song(src_path: str, song_dir: str, out_dir: str) -> SongResult:
    res = SongResult(song_dir)
    with open(os.path.join(song_dir, "song.json")) as fh:
        sj = json.load(fh)
    lay = sj["layout"]
    os.makedirs(out_dir, exist_ok=True)
    for f in os.listdir(song_dir):
        if f.lower().endswith(".mid"):
            shutil.copy2(os.path.join(song_dir, f), os.path.join(out_dir, f))

    def finish() -> SongResult:
        with open(os.path.join(out_dir, "song.json"), "w") as fh:
            json.dump(sj, fh, indent=2, ensure_ascii=False)
        return res

    if not src_path or not os.path.exists(src_path):
        res.reason = "no source MIDI"
        return finish()
    s, tm, qb, h, lanes = _analysis(src_path)
    if h is None:
        res.reason = "no bass in the source"
        return finish()
    mains = [DrumFile(os.path.join(song_dir, p["main"])) for p in lay["parts"]]
    bar_len = mains[0].bar_len
    src_bars = _bars(_hits(s), bar_len)
    src_sigs = [_sig(b) for b in src_bars]
    units = bar_len // midiout.TICKS_PER_UNIT
    grid = qb.feel if qb.feel in ("straight", "triplet") else "none"
    events = parts._bass_events(h)
    scales = bass_scales(h)
    scale_letters: dict[str, str] = {}
    tonic = h.key.tonic if h.key else 4
    res.key = h.key.name if h.key else None
    chords = chord_shares(h)
    if chords:
        lay["chords"] = chords

    def tm_bar(i: int) -> int | None:
        """laneextract bar of extract_drums.py bar `i`, if both grids agree there."""
        tick = i * bar_len * s.ppq / PPQ
        if tick >= tm.bars[-1].end:
            return None
        b = tm.bar_at(round(tick))
        if abs(b.start - tick) > max(1.0, s.ppq / 96) or tm.bar_units(b) != units:
            return None
        return b.index

    def windows(starts: list[int], n: int) -> list[list[int]]:
        out = []
        for i in starts:
            w = [tm_bar(i + k) for k in range(n)]
            if all(x is not None for x in w):
                out.append(w)
        return out

    def write(fn: str, loop: parts.Loop, ref: DrumFile, wins: list[list[int]] | None = None) -> str:
        notes = [(p * midiout.TICKS_PER_UNIT, d * midiout.TICKS_PER_UNIT, pitch, v)
                 for p, d, pitch, v in parts.bass_pitches(loop, tonic)]
        letters = loop_scales(loop, wins, scales, units, grid)
        ordered = "".join(l for _, l in sorted(zip(((n[0], n[2]) for n in notes), letters)))
        if ordered.strip("?"):
            scale_letters[fn] = ordered
        midiout.write(os.path.join(out_dir, fn), notes, loop.length * midiout.TICKS_PER_UNIT, ref.tempo,
                      ref.label, ref.bar_len, ref.beat_ticks, channel=1, program=33)
        return fn

    groove_sigs = {x for m in mains for x in m.sigs}
    groove_loops: dict[str, parts.Loop] = {}
    aligned_any = False
    for k, (p, m) in enumerate(zip(lay["parts"], mains)):
        letter = chr(65 + k)
        occ = _occurrences(src_sigs, m.sigs)
        wins = windows(occ, len(m.sigs))
        aligned_any = aligned_any or bool(wins)
        with_bass = [w for w in wins if any(events.get(b) for b in w)]
        info = {"occurrences": len(occ), "aligned": len(wins), "with_bass": len(with_bass)}
        res.grooves[letter] = info
        if not wins or len(with_bass) < MIN_BASS_SHARE * len(wins):
            continue
        loop = parts.build_loop(with_bass, events, units, grid, pitched=True)
        if not loop or not loop.notes:
            continue
        info.update(method=loop.method, consistency=loop.consistency, notes=len(loop.notes))
        p["bass"] = write(f"Groove {letter} Bass.mid", loop, m, with_bass)
        groove_loops[letter] = loop

    # Fills: the bass in the bars where each fill file plays. Close to the groove's bass (or no bars
    # found) = no file, the groove's bass keeps playing under the fill. A bass that stops there is
    # noted as "silent" but has no file either (the app rejects empty MIDI files).
    for k, p in enumerate(lay["parts"]):
        letter = chr(65 + k)
        gl = groove_loops.get(letter)
        if gl is None or not p.get("fills"):
            continue
        gset = {(pos % units, v) for pos, _, v, _ in gl.notes}
        names: list[str] = []
        kinds: list[str] = []
        for fn in p["fills"]:
            f = DrumFile(os.path.join(song_dir, fn))
            wins = [] if any(x in groove_sigs for x in f.sigs) else windows(_occurrences(src_sigs, f.sigs), len(f.sigs))
            with_bass = [w for w in wins if any(events.get(b) for b in w)]
            loop = parts.build_loop(with_bass, events, units, grid, pitched=True) if with_bass else None
            if not wins:
                kind = "none"
            elif len(with_bass) < MIN_BASS_SHARE * len(wins) or not loop or not loop.notes:
                kind = "silent"
            else:
                fset = {(pos % units, v) for pos, _, v, _ in loop.notes}
                kind = "same" if len(fset & gset) >= FILL_SAME * max(len(fset), 1) else "file"
            kinds.append(kind)
            names.append(write(os.path.splitext(fn)[0] + " Bass.mid", loop, f, with_bass) if kind == "file" else "")
        res.fills[letter] = kinds
        if any(names):
            p["fillBass"] = names

    if not aligned_any:
        res.reason = "bars of the source and the drum files do not line up (first time signature is not the song's)"
        return finish()

    # Chord progression per part, in order: the source's sections where its groove (or one of its
    # fills) plays, read beat by beat from the section's start; the most common cycle of them.
    beats_per_bar = max(1, mains[0].num * 4 // mains[0].den if mains[0].den in (2, 4) else mains[0].num // 3 or 1)
    units_per_beat = units // beats_per_bar
    for k, (p, m) in enumerate(zip(lay["parts"], mains)):
        part_bars: set[int] = set()
        for sigs in [m.sigs] + [DrumFile(os.path.join(song_dir, fn)).sigs for fn in p.get("fills", [])]:
            for o in _occurrences(src_sigs, sigs):
                part_bars.update(range(o, o + len(sigs)))
        cycles: Counter = Counter()
        longest: dict[tuple, int] = {}
        for run in runs(part_bars):
            tb = [tm_bar(i) for i in run]
            if len(run) < 2 or any(b is None for b in tb):
                continue
            cyc = tuple(chord_cycle(beat_chords(h, tb, units_per_beat, beats_per_bar), beats_per_bar))
            if any(c != "N" for c in cyc):
                cycles[cyc] += 1
                longest[cyc] = max(longest.get(cyc, 0), len(run))
        if cycles:
            best = max(cycles, key=lambda c: (cycles[c], longest[c]))
            p["chords"] = encode_steps(list(best))

    # The whole song: its sections in order with their chords, and the part playing in each.
    src_of_tm = {}
    for i in range(len(src_bars)):
        b = tm_bar(i)
        if b is not None:
            src_of_tm[b] = i
    part_sigs = []
    for p, m in zip(lay["parts"], mains):
        sigs = set(m.sigs)
        for fn in p.get("fills", []):
            sigs.update(DrumFile(os.path.join(song_dir, fn)).sigs)
        part_sigs.append(sigs)

    def part_of_bar(b: int):
        i = src_of_tm.get(b)
        if i is None:
            return None
        return next((k for k, sigs in enumerate(part_sigs) if src_sigs[i] in sigs), None)

    st, _ = structure.analyse(tm, lanes, h)
    form = song_form(st, h, part_of_bar, units_per_beat, beats_per_bar)
    if any(any(not step.startswith("N:") for step in sec["chords"].split()) for sec in form):
        lay["form"] = form

    # intro / ending: the bars extract_drums.py took (before the first / after the last groove bar)
    gbars = [i for i in range(len(src_bars)) if src_sigs[i] in groove_sigs and _musical(src_bars[i])]
    if gbars and lay.get("intro"):
        intro = DrumFile(os.path.join(song_dir, lay["intro"]))
        first = gbars[0]
        cand = [j for j in range(max(0, first - 4), first) if len(src_bars[j]) >= 2]
        w = [tm_bar(j) for j in cand]
        if cand and [src_sigs[j] for j in cand] == intro.sigs and all(x is not None for x in w):
            if sum(1 for b in w if events.get(b)) >= max(1, len(w) / 2):
                loop = parts.build_loop([w], events, units, grid, pitched=True)
                if loop and loop.notes:
                    lay["introBass"] = write("Intro Bass.mid", loop, intro, [w])
                    res.intro = "bars"
    if gbars and lay.get("outro"):
        ending = DrumFile(os.path.join(song_dir, lay["outro"]))
        last = gbars[-1]
        cand = [j for j in range(last + 1, last + 3) if j < len(src_bars) and len(src_bars[j]) >= 1]
        w = [tm_bar(j) for j in cand]
        if cand and [src_sigs[j] for j in cand] == ending.sigs and all(x is not None for x in w):
            length = units * len(w)
            if any(events.get(b) for b in w):
                loop = parts.build_loop([w], events, units, grid, pitched=True)
                if loop and loop.notes:
                    lay["outroBass"] = write("Ending Bass.mid", loop, ending, [w])
                    res.ending = "bars"
            else:
                # the bass stops with the last groove: its first note there, held up to two beats
                lb = next((b for b in range(w[0] - 1, -1, -1) if events.get(b)), None)
                if lb is not None:
                    e = min(events[lb])
                    loop = parts.Loop([(0, min(length, max(e[1], 2 * U)), e[2], e[3])], length, "final", 1.0, 1)
                    lay["outroBass"] = write("Ending Bass.mid", loop, ending)
                    res.ending = "final"
    if any("bass" in p for p in lay["parts"]):
        lay["bassRoot"] = tonic
        if scale_letters:
            # The app's BassChord names, one per note: the key's root (the lines are written on it) with the
            # quality of the note's chord; "5" (no third) for power chords and passing notes.
            suffix = {"M": "", "m": "m"}
            lay["bassChords"] = {fn: " ".join(harmony.PC[tonic] + suffix.get(l, "5") for l in letters)
                                 for fn, letters in scale_letters.items()}
    else:
        res.reason = res.reason or "bass silent in the drum grooves' bars"
    return finish()


# ---------------------------------------------------------------- corpus

def run(src_root: str, out_root: str) -> None:
    with open(os.path.join(src_root, "midi_songs_available.json")) as fh:
        avail = json.load(fh)["songs"]
    midi_of: dict[str, str] = {}
    for a in avail:      # later entries overwrite earlier ones, as in extract_drums.py
        # case-insensitive, like the macOS folders it wrote ("Billy idol" went into "Billy Idol")
        midi_of[os.path.join(_clean(a["artist"]), _clean(a["title"])).casefold()] = os.path.join(src_root, a["midi_file"])
    drums = os.path.join(src_root, "drum_songs")
    out_drums = os.path.join(out_root, "drum_songs")
    for _ in range(3):  # Finder may drop a .DS_Store in while we delete (as in extract_drums.py)
        if os.path.exists(out_root):
            shutil.rmtree(out_root, ignore_errors=True)
    if os.path.exists(out_root):
        shutil.rmtree(out_root)      # still there: fail with the real error
    os.makedirs(out_drums)
    results: list[SongResult] = []
    errors: list[str] = []
    for artist in sorted(os.listdir(drums)):
        adir = os.path.join(drums, artist)
        if not os.path.isdir(adir):
            continue
        for title in sorted(os.listdir(adir)):
            sdir = os.path.join(adir, title)
            if not os.path.exists(os.path.join(sdir, "song.json")):
                continue
            rel = os.path.join(artist, title)
            try:
                results.append(build_song(midi_of.get(rel.casefold(), ""), sdir, os.path.join(out_drums, rel)))
            except Exception as ex:  # noqa: BLE001
                errors.append(f"{rel}: {type(ex).__name__}: {ex}")
                shutil.copytree(sdir, os.path.join(out_drums, rel), dirs_exist_ok=True)
    for k in PERC_FOLDERS:
        src = os.path.join(src_root, k)
        if os.path.isdir(src):
            shutil.copytree(src, os.path.join(out_root, k), ignore=shutil.ignore_patterns(".DS_Store"))
    _report(results, errors, out_root)


def _report(results: list[SongResult], errors: list[str], out_root: str) -> None:
    with_bass = [r for r in results if any("method" in g for g in r.grooves.values())]
    grooves = [g for r in results for g in r.grooves.values()]
    got = [g for g in grooves if "method" in g]
    cons = sorted(g["consistency"] for g in got)

    def q(p: float) -> float:
        return cons[min(len(cons) - 1, int(p * len(cons)))] if cons else 0

    reasons = Counter(r.reason for r in results if r not in with_bass)
    lines = ["# Song pack: bass for the song's own drums (E6)", "",
             f"- Drum songs: {len(results)}, errors: {len(errors)}",
             f"- With bass: **{len(with_bass)}** ({100 * len(with_bass) / max(len(results), 1):.0f} %)",
             f"- Grooves with bass: {len(got)} of {len(grooves)}; methods {dict(Counter(g['method'] for g in got))}",
             f"- Consistency P10 {q(0.1):.2f}, median {q(0.5):.2f}, P90 {q(0.9):.2f}",
             f"- Intro bass: {sum(1 for r in results if r.intro)}; ending bass: "
             f"{dict(Counter(r.ending for r in results if r.ending))}",
             f"- Fill bass: {sum(1 for r in results if any('file' in v for v in r.fills.values()))} songs, fills "
             f"{dict(Counter(k for r in results for v in r.fills.values() for k in v))}",
             "", "## Without bass", ""]
    lines += [f"- {k or 'grooves without bass'}: {v}" for k, v in reasons.most_common()]
    if errors:
        lines += ["", "## Errors", ""] + [f"- {e}" for e in errors[:50]]
    low = sorted((g["consistency"], r.folder) for r in with_bass for g in r.grooves.values() if "method" in g)[:20]
    lines += ["", "## Least consistent grooves (listen first)", ""]
    lines += [f"- {c:.2f}  {os.path.relpath(f, os.path.dirname(os.path.dirname(f)))}" for c, f in low]
    with open(os.path.join(out_root, "songpack_report.md"), "w") as fh:
        fh.write("\n".join(lines) + "\n")
    with open(os.path.join(out_root, "songpack.json"), "w") as fh:
        json.dump([{"folder": os.path.relpath(r.folder, os.path.dirname(os.path.dirname(r.folder))), "key": r.key,
                    "reason": r.reason, "grooves": r.grooves, "intro": r.intro, "ending": r.ending, "fills": r.fills}
                   for r in results], fh, indent=1, ensure_ascii=False)
    print("\n".join(lines[:9]))
