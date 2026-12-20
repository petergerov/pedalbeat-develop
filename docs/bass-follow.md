# Bass Follow: chord recognition, prediction and bass

As of 29 Nov 2026. The basis for further work on Bass Follow: how it is built, what data it uses, what
was measured and why it is set up the way it is. Supersedes the old plan `docs/chord-follow-plan.md`.
The song data itself (pack format, extraction) is described in `docs/song-pack.md`.

## 1. What Bass Follow does

You play guitar (or MIDI chords) into PedalBeat. PedalBeat detects the chord and the **bass line follows
it**, in time with the drums. For songs from the song pack, Bass Follow now also knows which chords the
song has, in which order they come and how the song is built, and uses that to follow faster and more
steadily.

```
Guitar ─► Front end (chroma model | Solitito | Basic Pitch) ─► candidates (24 major/minor)
                                                                   │  × priors: key, progression,
                                                                   │    bass root, song chords,
                                                                   │    the prediction's expectation
                                                                   ▼
MIDI chords ─────────────────────────────────────────────► ChordFollower (confirmation, grid)
                                                                   ▲              │
Song form / part progression ─► ChordPredictor (position) ────────┘              ▼
                                                                  Bass line (scale degrees) ─► bass
```

Key files: `Core/BassFollow/` (`ChordDetector`, `ChordFollower`, `ChordPredictor`, `ChordMemory`, `BasicPitch`,
`SolititoChord`, `SongChords`, `BassFollow`), `Core/Sequencer.swift` (beats, simple bass),
`Core/DrumEngine.swift` (parameters), `Extension/UI/BassSection.swift` (UI).

### Keyboard chords by MIDI (01.12.2026)

A keyboard (piano) gives the chords by MIDI, with or without guitar audio (the guitar's chord wins while it is
heard). Without a setting every channel but 10 counts. **Settings › Keyboard Chords › Chord Channel** (saved with
the MIDI Settings, `MIDIMappings.chordChannel`) sets the keyboard's channel: then only it gives chords, and
everything on it is the keyboard's: its notes play no drums and press no actions, its Program Changes (sound
changes) select no song, its Control Changes (sustain pedal) press nothing (`DrumEngine.handleMIDI`).

Letting a chord go changes nothing (20.12.2026, `ChordFollower.noteOff`): only new notes make a new chord. Before,
every note let go was read again: A–C♯–E let go with the E first left A–C♯, read as F♯m, and the bass jumped there
(and the prediction heard a chord against the chart). Once every key is up nothing is held: the bass stays on the
chord, and a locked prediction plays the song on by itself, as when a guitarist stops.

Getting the keyboard to PedalBeat: Standalone takes every MIDI input; AUM / Loopy Pro route it in the MIDI matrix;
Logic has no MIDI side chain for plug-ins: record-enable the piano and the PedalBeat track, then the keyboard
plays both; MainStage layers the PedalBeat channel strip under the keyboard. "How to Connect › Keyboard (MIDI)"
says so in the app.

**Follow my guitar (20.12.2026)**: in the app the feature is "Follow my guitar", a card of its own above Bass and
Pads in the Bass & Pads tab (Setup: Drums with the percussion, Bass & Pads). It moves the bass and the pads, and the
engine follows while either plays (`DrumEngine.applyBassAndFollow`); the AU parameter keeps its address
(`bassFollow`, now "Follow My Guitar (Beta)"). With the bass off and the pads on, the bass line runs silently for the
pads' chords (docs/pads.md).
## 2. Recognition (front ends)

`ChordTimbre`. The plugin always uses **Basic Pitch**; since 2026-11-30 there is no menu and no AU parameter
for it (the app wasn't released, so no projects depend on it). The other models stay in the code for
`Tools/ChordEval`, and the guitar chroma model covers the second or two while Basic Pitch loads. Solitito
(30 MB in the package) and Mixed / Keys / Voice can go once Basic Pitch's CPU load on iOS is measured.

| Model | What it is | Notes |
|---|---|---|
| Mixed / Guitar / Keys / Voice | Goertzel chroma + small MLP/CNN ensemble + HMM | trained almost only on synthetic chroma vectors and `BeatBudyTest.wav`; weak on real guitar |
| Guitar (Solitito) | ready-made ONNX model (MIT, greblus/solitito-ai) | solid, rather slow; tools only since 14.12.2026 (the apps carry no ONNX Runtime, 7.10) |
| **Basic Pitch** | Spotify Basic Pitch (Apache 2.0, `Extension/Resources/BasicPitch/nmp.mlpackage`, 270 KB, run by Core ML on the CPU since 14.12.2026, 7.10; the same model as `nmp.onnx`, which the tools can still run): polyphonic note transcription, 88 pitches | **the one the plugin uses**; chords from the notes heard instead of filter-bank chroma. Not tied to an instrument (trained on many, piano and voice among them); tuned and measured here on guitar only. Named "Guitar (Basic Pitch)" until 2026-11-30 |

Basic Pitch in detail (`BasicPitchEngine`, `ChordDetector.processBasicPitch`):
- Runs on its own thread (the audio thread only writes into a ring), resamples to 22.05 kHz, runs every
  ~0.1 s on the last 2 s (≈ 35 ms per run on an M2 Pro, at most 40 % of one core), from 0.25 s of audio on.
- Uses the frames 4 before the window's end, averaged over 3.
- Chroma = note activations summed per pitch class; bass = the lowest clearly sounding note and the ones
  just above it. Chord scoring: root, third, fifth against the rival third and outside notes (sevenths
  and sixths cost less).
- **Flicker guard** (`BasicPitchTuning`): an onset only opens the window for quick changes when the notes
  really change (novelty ≥ 0.4); softer scoring (temperature 6). Re-strumming the same chord or melody
  notes over it no longer trigger a change.

## 3. Song knowledge (from the original MIDI, via `laneextract songpack`)

Per song in `song.json` and in the pack (format 3–6):

| Field | Content | Format | Coverage in the pack |
|---|---|---|---|
| `chords` | chord profile: major/minor chords with their share | from 3 | 904 / 933 songs |
| `bassChords` | per bass note the chord it was played over (`BassChord`: "A", "Am", "A5"; was `bassScales` M/m/- in 4–6) | from 7 | MIDI Songs: all 65,681 notes; bb Songs: 68 % (the rest generated lines on the root) |
| part `chords` | the part's chord progression in order (`"Bm:4 F#:4 …"`) | from 5 | 1490 / 1649 parts |
| `form` | the whole song: sections (Intro, Verse 1, Chorus 1, Bridge …) with chords + lengths in beats + part | from 6 | 869 / 933 songs, avg. 12 sections, 104 bars |

How the sections are named (Bass Ahead, 04.12.2026): both `MIDISongSplitter.namedSongForm` (pack /
import re-parse) and `songbass.song_form` (laneextract) cut the middle into chord phrases — 8 bars,
else 16, 12 or 4 (the first length where at least two kinds of phrase repeat and repeated phrases cover
≥ 60 % of the middle); a short tail joins the phrase before it; phrases with ≥ 75 % equal bars are the
same kind; a kind always followed by the same other kind joins it (the two halves of a 16-bar verse).
The first repeated kind is the **Verse**, the second the **Chorus**, further repeated ones **Part**,
the first one-off **Bridge**, later one-offs **Instrumental**; the ending is **Outro**. Runs of one
kind are one section. Where the phrases do not explain the song, groove runs stay as Part A/B…. The
drum intro file stays before `formStart`; the chart PedalBeat counts still begins at the first groove
bar. For the prediction only chords and lengths matter; clear names drive the song map UI
(Intro · Verse · Chorus · Bridge · Instrumental · Outro). Rebuild the pack with
`./Tools/build-songpack.sh` so shipped songs pick up the new names. The chord analysis of the MIDI
arrangement is not perfect (Hotel California: a few chords off).

## 4. Using the song knowledge

**Chord prior** (`ChordDetector.songBoost`): chords of the song up to ×1.4, others ×0.62; full strength
only while the chords played fit the song (`songFit`). Sign-aware (model scores can be negative). Chords
of the song need one confirmation less and may change on beats 2/4 under "Strong Beats"; chords outside
it need one more.

**Key / capo**: the shift from the written key is learned from the detected chords; the key prior
(diatonic) follows it too. Or fixed: **Root** in the bass section (Auto or C … B, kept per song and for all
versions of a title) or **Learn** (play the root once, guitar or MIDI). AU parameter "Follow Root".

**Prediction** (`ChordPredictor`, "Predict" switch, AU parameter "Follow Predict"):
- With a song form: finds the position in the **whole song** (beats since the song started), aligned in
  whole bars; the part being played is a hint (+0.15 / −0.1 per beat), a part change with the pedal
  points at the starts of that part's sections (not at the song's own start). Without a form: the part's
  chord loop from the part's start.
- The detector hears changes up to 2 beats late: that lag is tolerated, not learned as an offset
  (otherwise every prediction would be late).
- Trust grows only with correctly predicted changes. With trust > 0 the detector prefers the expected
  chord (up to ×1.3, the next one just before it comes ×1.2).
- **Sure** (2 correct changes in a row with a clear alignment, or 1 when the position is 3 points ahead
  of any other): the bass changes **on the predicted
  beat**, without waiting for the detector — but only when every nearly as likely reading of the chart
  agrees on the coming chord (two identical choruses that continue differently: no guess).
- **Memory**: each reading's score keeps 99 % per beat (≈ 25 bars); a reading that is not sure yet moves
  when another fits 12 points better (≈ 3 bars), a sure one at 6 × that scale. Thresholds that count
  evidence (pedal hint +3, sure after one change, sticky) scale with the memory (× 0.06 / (1 − decay)).
- While sure: a detected chord that does not fit the chart needs +5 confirmations. Two beats in a row of
  a chord the chart does not have there (allowing for the lag) and it is not sure any more until changes
  come true again.
- Display: the next chord ("→ G in 2 · sure/likely/listening") and the song map (section strip + bar
  grid, see 6).

**Learning as it is played** (`ChordMemory`, 7.9): where the song has no chart (PedalBeat's beats, own songs
without chords), Bass Follow writes down the chords heard with the beat each began on. When the latest chords
repeat an earlier passage (the second round of the verse's progression, the second verse), the chord that
followed there is expected, at the beat it came there: the detector favours it and Instant takes it the moment it
is heard. The chords played so far also stand in for the song's chords (the ones played most favoured; new ones
neutral). On a guess alone the bass never changes. Kept through stops and starts of the same song.

## 5. Bass line

- **Each note moves from the chord it was played over** (`BassChord`, since 03.12.2026). The song's lines are
  kept as the song plays them (`MIDISongSplitter`), each note with the song's chord on its beat (none there: the
  chord before it, else the next). Bass Follow moves a note from that chord to the one played live, the nearest
  way (−5…+6): the live chord = its own chord plays it as written. Lines without chords (Simple, the beats'
  lines, older laneextract lines) are written on the song's root (`bassRoot`) and move from there.
  *Bug until then:* every note moved from the song's root, but the pack's lines (since 01.12.2026) already
  followed the song's chords: with the right chord applied only 41 % of the 65,681 notes in the MIDI Songs pack
  played as written (a song in A, D played: the line's D went up a fourth to G); now 100 %.
- **Scale degrees** (like iBassist), from the note's chord: same quality live: as written; a major chord's
  notes over minor: Dorian (♭3, ♭7); a minor chord's over major: Mixolydian (3, 6); notes outside the chord's
  scale keep their interval; no third known (power chord, lines on the root): only the major third → minor
  over minor.
- **Bass Line per song** (menu in the bass section, AU parameter "Bass Line", kept per song):
  - **Song Bass Line**: the song's own line (original MIDI or import), with scale degrees and prediction.
  - **Simple**: a plain line from the drum groove in the genre's style (3/4: waltz), on the root; intro
    without bass, the ending its own simple line.
  - **Auto**: the song's line; with Bass Follow **on** and no chord info, Simple (its line could not
    follow cleanly); a song without its own line plays Simple.

## 6. UI (bass section, Bass Follow on)

- **Predict** (the model is fixed: Basic Pitch).
- **Bass changes**: always at once (Instant, 7.8). The choice of On the beat / On beats 1 and 3 / On the bar (Advanced,
  AU parameter "Bass Changes") was removed on 14.12.2026 (see 9); the tools keep it (`--grid`).
- **Song chords**: the song's chords in your key, the one heard lit, the expected next one outlined, plus
  "→ G in 2 · sure".
- **Root**: Auto / C … B / Learn; the song's key next to it.
- **Learned** (a song without a chart, 7.9): under "Hears your guitar", "Learning your chords" until a progression
  comes again, then the chord it learned to expect next ("Learned → D in 2 · likely"; "guess" while its guesses have
  not come true yet).
- **Song map**: the kinds of sections the song has, each once in the order they first come (Intro ·
  Verse · Chorus · Bridge · Outro, no numbers or repeats), the one being played lit. Below it only that
  section's chord progression, one round of it ("Verse ×4 · bar 2 of 4 · hearing Am"), the current bar
  outlined and the sounding chord lit (in the current bar, or wherever it is in the progression when it
  is not there). While the position is not known yet: the progression of the part being played.
- **Bass Line**: Simple / Song Bass Line (auto).

## 7. Measurements

### 7.1 Recognition alone (`Tools/ChordEval`)

`BeatBudyTest.wav` (Am–G–F–E, 42 s; the chroma guitar model was trained on it):

| Model | Accuracy | Latency | Changes within a chord |
|---|---|---|---|
| Guitar (chroma) | 86.3 % | 0.55 s | 8 |
| Guitar + song prior | 92.0 % | 0.32 s | 5 |
| Solitito | 86.3 % | 0.55 s | 6 |
| Basic Pitch | 93.2 % | 0.27 s | 3 |
| Basic Pitch + prior | 94.2 % | 0.23 s | 2 |

GuitarSet (CC BY 4.0, acoustic guitar, comping; 30 held-out recordings, 12 min, with song prior). Note:
GuitarSet was in Basic Pitch's training data (and possibly Solitito's):

| Model | Accuracy | Latency | Wrong jumps/min |
|---|---|---|---|
| Guitar (chroma) | 37.5 % | 1.72 s | 23.2 |
| Solitito | 73.5 % | 0.89 s | 5.0 |
| Basic Pitch (before flicker guard) | 78.6 % | 0.57 s | 8.4 |
| **Basic Pitch (with flicker guard)** | **77.6 %** | 0.79 s | **2.8** |

Robustness of the prior (BeatBudyTest, guitar model): with a wrong profile or a shifted key never worse
than without the prior; the shift was learned correctly each time.

### 7.2 Bass through whole songs (`Tools/SongFollowEval`)

12 pack songs (4/4, constant tempo), 44 min. Audio: the accompaniment and melody parts of the original
MIDI (no drums/bass) on a GM steel-string guitar of macOS; the engine plays the song as live, and the
chord the **bass** plays is measured. Labels from the same MIDI (this checks recognition and following,
not real guitar playing; the audio is harder than plain chord accompaniment). Wrong jumps with 150 ms
tolerance at chord boundaries, drums at the exact MIDI tempo:

| Stage | Bass right | Latency | Wrong jumps/min |
|---|---|---|---|
| Old model | 27.6 % | 1.65 s | 2.3 |
| Basic Pitch | 35.4 % | 1.53 s | 0.5 |
| + song chords | 48.3 % | 1.16 s | 2.0 |
| **+ prediction (form)** | **56.4 %** | **0.95 s** | 2.5 |

Source of the wrong jumps with full prediction: **0.0/min from the prediction**, 0.3/min from the
detector while the prediction was sure, **2.2/min from the detector while the prediction was not sure
yet** (song start, places that do not fit the chart). Some songs reach 80–84 % at 0.25–0.46 s (Teddy
Bear, Better Things To Do, Take It On the Run, Up Around the Bend); some almost nothing (Pour Some Sugar
On Me 9 %: arrangement/analysis does not fit).

### 7.3 Tuning the unsure phase

Variants against the wrong jumps while the prediction is unsure (same 12 songs as 7.2): "sure sooner"
(one correct change is enough when the position is 3 or 5 points ahead of any other:
`ChordPredictor.fastMargin`) and "more careful while unsure" (+1 confirmation:
`BassFollow.unsureExtraConfirm`):

| Variant | Bass right | Latency | Wrong jumps/min | of them while unsure |
|---|---|---|---|---|
| before (∞, 0) | 56.4 % | 0.95 s | 2.5 | 2.2 |
| **F3: sure sooner (3 points)** | **56.9 %** | **0.94 s** | 2.4 | 2.1 |
| F5: sure sooner (5 points) | 56.5 % | 0.95 s | 2.5 | 2.2 |
| C1: more careful (+1) | 55.5 % | 0.97 s | 2.3 | 2.0 |
| F3 + C1 | 56.0 % | 0.96 s | 2.2 | 1.9 |

All within noise. Conclusion: the remaining wrong jumps do **not** come from the prediction becoming sure
too slowly, but from places where it **cannot** become sure because the stored chart does not fit what is
played there; then only the detector listens. Default now: F3 (`fastMargin` 3, `unsureExtraConfirm` 0),
slightly ahead on all three counts. Next lever: the chart itself (see 10.2, 10.4) and how much of the
time the prediction is sure (worth measuring).

### 7.4 Memory of the alignment (song map jumping)

Symptom: the song map jumped between sections with the same chords (Intro, Verse, Bridge …). Measured
with SongFollowEval's song map check (the section kind shown against the one played, from 10 s on). Cause:
verses, an intro and a solo over verse chords differ in a bar or two; with a memory of ≈ 4 bars (decay
0.94) and 0.5 points to move, one misheard bar flipped the reading. Same 12 songs; `--start=60`: the
player comes in 60 s into the song (on a bar line), the drums start from the top:

| Memory / move margin | Bass right | Latency | Section right | Section changes/min (played 2.3) | from 60 s: bass / section |
|---|---|---|---|---|---|
| 0.94 / 0.5 (before) | 56.3 % | 0.95 s | 65.7 % | 8.0 | 54.0 % / 65.4 % |
| 0.98 / 6 | 61.6 % | 0.81 s | 77.7 % | 3.1 | 58.6 % / 75.5 % |
| **0.99 / 12 (default)** | **62.9 %** | **0.77 s** | **81.4 %** | **3.1** | **58.7 % / 75.6 %** |

Wrong jumps stay at ≈ 2.4/min, none from the prediction. (A first `--start` run cut the audio off the bar
grid, which no player does: the predicted changes then fell between beats.)

### 7.5 The form with gaps (03.12.2026)

Symptom: since the packs are cut by MIDISongSplitter (01.12.2026) the song knowledge stopped helping (same 6
songs: Basic Pitch 29.7 %, + chords 31.0 %, + prediction 30.7 %). Cause: a groove section ended at every fill
bar, and those bars were in no section, so the form missed 12 % of the bars (97 of 127 songs) and the prediction
ran ahead of the song at every fill; SongFollowEval also laid the labels out from the MIDI's first tick, not
from where the form starts. Now the form is every bar from the first groove bar (each section up to the next,
bars without chords as "N", the intro before it, as PedalBeat counts the song's beats), and the split reports
where it starts (`Summary.formStartTick`), where SongFollowEval lines up audio and labels. Same 6 songs
(Teddy Bear, Cover Of The Rolling Stone, Hello Mary Lou, Let It Grow, Powderfinger, Talking in Your Sleep):

| Stage | Bass right | Latency | Wrong jumps/min |
|---|---|---|---|
| Basic Pitch | 45.0 % | 0.96 s | 0.9 |
| + song chords | 64.6 % | 0.62 s | 0.8 |
| **+ prediction (form)** | **75.6 %** | **0.33 s** | 2.5 |

Four songs reach 92–95 % at 0.06–0.16 s. Let It Grow stays low (33 %; 44 % without the prediction: its chart
does not fit what is played) and Talking in Your Sleep at 71 %. (The section check reads "Groove A" … now:
the split names sections by their groove, so it says little.)

### 7.6 Chord Check (04.12.2026)

A second, switchable way to listen (`ChordVerifier`, AU parameter "Follow Chord Check", the Bass section's Chord
Check switch, `SongFollowEval --check=comb`), after guitarist.tools (`src/audio/harmonicComb.ts`,
`src/domain/openChords.ts`, MIT): instead of recognising any chord, check whether the chord the chart expects
*now* or *next* (within two beats) sounds. Per chord tone, in every guitar octave (the voicing is not known): a
harmonic comb (energy at f0…5·f0 against the median floor between harmonics, skipping other chord tones'
harmonics), the fundamental present, in tune; the root and third (power chord: root and fifth) must pass and the
energy outside the chord stay under 45 %. Every ≈ 43 ms on an 8192-point window. A next chord heard twice in a row
(more clearly than the current one) becomes the pending chord at once; while the current chord sounds, a
different heard chord is ignored.

Same 6 songs as 7.5, prediction on:

| Variant | Bass right | Latency | Wrong jumps/min |
|---|---|---|---|
| Detector alone | 75.6 % | 0.33 s | 2.5 |
| + Chord Check | 75.3 % | 0.35 s | 2.5 |

No gain here: where the chart fits, the sure prediction already changes the bass on the beat; where it does not
(Let It Grow 33 %), the check listens for the chart's chords, which are not the ones played. Three songs got a
few more wrong jumps (Hello Mary Lou 0.4 → 2.1/min): the rendered audio is the whole arrangement (melody, other
parts) on one guitar, which the check reads as other tones. Off by default; worth trying with real strummed
guitar, where only the chord sounds.

### 7.7 Plays on: autopilot, the part again, the drums' clock (05.12.2026)

What changed (plan: [`bass-ahead.md`](bass-ahead.md) §5b): `ChordPredictor.locked` keeps a sure reading through
silence (the bass changes on the chart's beats on its own), also when two identical repeats (Verse 1 = Verse 2)
keep the margin small but agree on the next two bars; with the pedal steering the parts, the block of the drums'
part plays again at its end and, after a bar of silence, the reading follows the drums' clock (bars since the
part started); Next Part jumps to that part's next section at once. Two fixes made it work: the detector holds
its last chord through silence, so that chord no longer reaches the follower while the input is silent, and
after a bar of silence the detector forgets it (`ChordDetector.forgetChord`), so playing again is heard afresh
instead of contradicting the chart.

`SongFollowEval --pedal --gaps=8` (Next Part pressed as a player would, the guitar silent for 8 bars in every
second section; same 6 songs):

| | Bass right | while silent | Sure | Latency | Wrong jumps/min |
|---|---:|---:|---:|---:|---:|
| Before | 57.7 % | 36.4 % | 39.1 % | 0.70 s | 1.6 |
| Plays on | **80.0 %** | **78.3 %** | **81.5 %** | **0.25 s** | 2.0 |

Silent stretches per song: Teddy Bear 99 %, Hello Mary Lou 99 %, Talking in Your Sleep 99 %, Powderfinger 97 %,
Cover Of The Rolling Stone 94 %; Let It Grow 29 % (its chart does not fit: 74 % chart≠). The plain run (no
pedal, no gaps): 76.1 % → 78.4 %, latency 0.33 → 0.27 s, sure 57 % → 78 %, wrong 2.4 → 2.5/min.

A first version applied the part rules without the pedal and on single silent beats: the plain run fell to
71.6 % (the drums stay in part 1 there while the song moves on, and a rest in the playing pulled the bass back).
Hence: the part rules only once the pedal started a part in the song; the drums' clock after a whole bar.

### 7.8 Speed: Instant (13.12.2026)

Goal: the bass takes a chord the moment it is played, also with Predict and Chord Check off. Where the time went
(Basic Pitch, Predict off, 120 BPM): the model reports every ~0.1 s on frames ~60 ms before the window's end
(≈ 0.15 s); the detector held a new chord for 2 runs at a strum (3 without one); the follower confirmed it **again**
(2 runs, 1 for the song's chords); then it waited for beat 1 or 3 (Strong Beats: up to a bar at worst); and a bass
note already sounding kept the old chord to its end.

What changed:
- **Instant** (`ChordCommitGrid.instant`, the default; since 14.12.2026 the only one in the app): a chord that comes
  clearly changes the bass the moment it is sure, between beats, and the bass note still sounding moves to it
  (`Sequencer.retuneSoundingBass`: the rest of the note on the new pitch, the sampled bass may slide into it; the old
  MIDI note ends). Clearly: a clear strum (below), the chord the chart has now or next (the prediction runs in the
  background with Predict off too), MIDI. Any other chord waits for the next beat, where a slip of the detector has
  often been corrected already.
- **The follower's second confirmation is gone** for Basic Pitch (`BassFollow.frameConfirm` 2 → 1): the detector has
  confirmed the chord over its own runs already.
- **A clear change at a strum locks on the first run** (`BasicPitchTuning.fastConfidence` 0.6): at a harmonic onset,
  when the new chord is well ahead (confidence ≥ 0.6, `applyPriors`).
- The AU parameter is now `bassChanges` ("Bass Changes", was `chordCommitGrid` / "Follow Timing", Strong Beats and not
  shown): projects saved before take Instant instead of the value they kept without anyone choosing it. Removed on
  14.12.2026: the app always changes at once (see 9).

`SongFollowEval --config=nopredict` (as the plug-in with Predict off) and `--config=full` (Predict on); 24 songs
(`--songs=24`, about 50 min each way); "arr": the song's arrangement with its melody on one guitar, "strum": only the
chart's chords strummed (`--strum`). Latency: median from the change to the bass taking the chord / to a bass note
of it sounding ("heard", counts retuned notes):

| Predict off | Guitar | Right | Wrong/min | Taken | Heard |
|---|---|---:|---:|---:|---:|
| Before (Strong Beats, 2 + 2 confirmations) | strum | 55.0 % | 0.23 | 0.85 s | 0.90 s |
| Every Beat, follower 1 | strum | 73.3 % | 0.00 | 0.47 s | 0.65 s |
| Instant (all chords), follower 1 | strum | 82.7 % | 0.00 | 0.34 s | 0.36 s |
| **Instant (clear at once) + clear strum on the first run** | strum | **88.3 %** | **0.00** | **0.16 s** | **0.20 s** |
| Before | arr | 40.6 % | 1.36 | 0.91 s | 0.92 s |
| Instant (all chords), follower 1 | arr | 59.6 % | 2.50 | 0.37 s | 0.46 s |
| **Instant (clear at once) + clear strum on the first run** | arr | **64.1 %** | 4.32 | **0.34 s** | **0.44 s** |

| Predict on | Guitar | Right | Wrong/min | Heard |
|---|---|---:|---:|---:|
| Before | strum | 93.4 % | 1.12 | 0.37 s |
| **Now** | strum | **95.0 %** | **1.01** | **0.30 s** |
| Before | arr | 79.4 % | 2.26 | 0.44 s |
| **Now** | arr | **80.8 %** | 4.77 | **0.35 s** |

The price: with a melody in the playing, about two more wrong changes a minute (a melody note at a strum taken for a
new chord). (Until 14.12.2026, players of single notes or riffs could make the bass wait for the beat; see 9.) Tried
and left out (same 24 songs): every strum on the first run (strum 0.17 s, arr
9.1 wrong/min); the follower's own grid kept but 2 runs without a strum (arr 6.0/min); confidence 0.5 (7.7/min) or 0.7
(0.34 s, no faster than Instant alone); the new root also the loudest bass note (no change: it always was); a larger
note change at the strum (novelty ≥ 0.7: no longer fast for real changes either); Basic Pitch every 0.05 s (0.03 s
faster for twice the CPU); the frames 2 before the window's end (less right, not faster).

### 7.9 Learning the song as it is played (14.12.2026)

Goal (in the player's words): learn the chords of the first verse; when they come again, do not think long. Where a
song brings no chart (PedalBeat's beats, own songs without chords), the prediction had nothing to go on.

What it does (`Core/BassFollow/ChordMemory.swift`, audio thread, fixed storage):
- Every chord heard goes down with the song beat it began on (Basic Pitch's lag of 0.15 s taken off, rounded
  towards the beat before; MIDI chords as they come). A chord that did not last a beat (a slip of the detector, a
  keyboard chord's notes coming one by one) takes no place. Chords played while stopped are not written down.
- On every beat: the longest earlier passage that matches the latest chords (same chords, each as long within a
  beat, up to 16 chords back) says which chord comes next and on which beat. Trust 0.2 from the chord alone; with
  context 0.4 + 0.2 for every guess in a row that came true (a wrong one: back to 0.4).
- The guess is the expectation, as a chart's (`ChordDetector.setExpectation`): the expected chord is favoured and
  counts as clear for Instant, so the bass takes it the moment it is heard.
- The chords played so far stand in for the song's chords (`ChordDetector.setLearnedChords`, from two chords over
  eight beats): the chords played most are favoured and lock a run sooner; a chord not played yet is neither
  favoured nor held back (`learnedNewNeutral`).
- The memory is kept through stops and starts of the same song; another song or Bass Follow off forgets it (on the
  audio thread, `forgetIfAsked`).

`SongFollowEval --config=learn` (no chart, no chord knowledge, Predict on), the 24 songs of 7.8. Latency: "taken"
median and 90th percentile, "heard" median (until a bass note of the new chord sounds):

| Strummed chords | Right | Wrong/min | Taken | Taken p90 | Heard |
|---|---:|---:|---:|---:|---:|
| Before Instant (Strong Beats, no learning) | 54.5 % | 0.27 | 0.85 s | 1.48 s | 0.90 s |
| Instant, no learning (`--nomemory`) | 84.0 % | 0.00 | 0.16 s | 0.69 s | 0.23 s |
| + the next chord expected (`--nolearnedchords`) | 86.2 % | 0.00 | 0.16 s | 0.51 s | 0.22 s |
| + the chords played favoured, new ones held back (`--learnedheld`) | 86.2 % | 0.00 | 0.16 s | 0.62 s | 0.21 s |
| **+ the chords played favoured, new ones neutral** | **87.2 %** | **0.00** | 0.16 s | **0.48 s** | **0.21 s** |

| With a melody on the same guitar | Right | Wrong/min | Taken | Taken p90 | Heard |
|---|---:|---:|---:|---:|---:|
| Before Instant | 38.7 % | 1.47 | 0.91 s | 1.89 s | 0.92 s |
| Instant, no learning | 56.8 % | 4.33 | 0.46 s | 1.54 s | 0.60 s |
| + the next chord expected | 59.2 % | 4.55 | 0.43 s | 1.50 s | 0.46 s |
| + the chords played favoured, new ones held back | 61.9 % | 4.88 | 0.36 s | 1.38 s | 0.46 s |
| **+ the chords played favoured, new ones neutral** | **61.5 %** | 5.39 | **0.35 s** | **1.38 s** | **0.46 s** |

New chords held back filter a melody's notes a little better (0.5 fewer wrong changes a minute) but make every new
chord of the song (its first verse, chorus, bridge) slower: strummed, 90 % within 0.62 s instead of 0.48 s.

Tried and left out:
- The bass changing on the guessed beat by itself once two guesses in a row came true and every earlier passage went
  on the same way, as Predict does with a chart (`--memcommit`): strummed 0 → 1.9 wrong changes a minute, with a
  melody 4.7 → 6.2, and not faster heard (a chord is heard 0.2 s after it is struck anyway; a verse that goes on
  differently the second time costs a wrong bass for a beat or more).
- The chord expected next locking on the detector's first run at a strum (expectation trusted ≥ 0.6): no change,
  learned (heard 0.22 → 0.21 s) or with a chart (`--config=full`: 0.35 → 0.34 s, right and wrong the same). A clear
  strum locks on the first run already (7.8), and 0.2 s is about Basic Pitch's own delay.
- Once the memory is sure, a chord it does not expect needing 1 or 3 more confirmations (to keep a melody's notes
  out): with a melody 5.4 → 5.3 / 5.2 wrong changes a minute, a little less right (61.5 → 61.4 / 61.2 %).

Songs with a chart are not touched by the learning: `--config=full` on the 24 songs gives the same numbers to the
last digit.

### 7.10 Core ML instead of ONNX Runtime (14.12.2026)

Goal: a smaller app (and a faster model). Basic Pitch was the only model the apps ran with ONNX Runtime, a 16 MB
library for a 230 KB model. Spotify publishes the same model as a Core ML package (`nmp.mlpackage`, float32; their
`nmp.onnx` is byte for byte ours); Core ML is part of the system.

One run on a 2 s window (M2 Pro), and the largest difference of the 172 × 88 note activations to ONNX Runtime:

| Basic Pitch on | Median | Notes differ by |
|---|---:|---:|
| ONNX Runtime (one thread, as before) | 32.9 ms | |
| **Core ML, CPU** | **9.6 ms** | 3e-6 |
| Core ML, CPU + GPU | 3.4 ms | 4e-6 |
| Core ML, CPU + Neural Engine | 10.8 ms | 3e-6 |
| Core ML, all | 4.8 ms | 4e-6 |

- **CPU only** (`computeUnits = .cpuOnly`): iOS does not let an app use the GPU while it runs in the background (a
  host with the screen locked), and the Neural Engine is no faster for this float32 model. 6 ms more than the GPU
  are nothing against Basic Pitch's own delay (about 0.2 s).
- **The same recognition**: `SongFollowEval` on the 24 songs gives the same numbers (`--config=learn` to the last
  digit; `--config=full` with a melody 80.8 → 80.7 % right, 4.77 → 4.74 wrong changes a minute, heard 0.35 → 0.34 s;
  strummed the same).
- **Live**: a result is there 23 ms sooner, and a run takes 13.6 ms of CPU time instead of 32.9 ms (Core ML uses a
  little more than one core: 10.6 ms on the clock). On a slower device the worker ran less often once a run took
  more than 40 ms (it uses at most 40 % of a core): Core ML keeps the 0.1 s cadence there (not measured on an iPhone
  yet).
- **The App Store build: 51 → 34 MB** (ONNX Runtime and its notices gone; the compiled model is 270 KB).
- Core ML allocated new output buffers on every run; under load (9 eval processes, a run every 0.05 s) that failed
  ("Failed to allocate E5 buffer object … IOSurface", an Objective-C exception that ends the process: 13 of 32
  runs). The worker gives Core ML fixed buffers for all three outputs (`outputBackings`): no allocation per run, no
  crash in the same 32 runs.
- Left out: a run every 0.05 s, which Core ML would make cheaper than ONNX Runtime every 0.1 s: with a melody more
  wrong changes (learned 5.4 → 8.3 a minute; with a chart 4.7 → 7.0 and 80.7 → 75.9 % right, heard 0.34 → 0.42 s),
  strummed no faster.

Build: `Extension/Resources/BasicPitch/nmp.mlpackage` is compiled into the plug-in (`BasicPitch/nmp.mlmodelc`, the
"Embed Basic Pitch Model" phase); tools and tests compile it on the fly (`MLModel.compileModel`). The app targets
build with `PEDALBEAT_NO_ORT` (no `SolititoORT.cpp`, no ONNX Runtime; the Solitito model cannot run there). The tools
(`swiftc … -lonnxruntime`) keep ONNX Runtime: Solitito, and `SongFollowEval --ort` runs Basic Pitch as before. The
eval runs 3× faster too.

### 7.11 From PedalJam: the beat, and a run at the strum (20.12.2026)

PedalJam (`../pedaljam-develop`, docs/chord-speed-plan.md 1 and 2) shares this detector and added two steps, measured
there on GuitarSet comping (median 0.46 → 0.35 s, 5.0 → 4.6 wrong changes a minute). Ported and measured; the beat
is on with its bonus only, the run at the strum off:

- **The beat** (`ChordDetector.beatTuning`, `beatPlace` from Bass Follow's beat clock, `ChordDetector.beatPlace`): a
  change heard near beat 1 or 3 (0.1 beat before to 0.3 beat / 0.2 s after, Basic Pitch's 0.15 s taken off) needs a
  detector run less (`bonus`); PedalJam's run more between them (`penalty`) is off.
- **A run at the strum** (`ChordDetector.onsetRunDelay`, `BasicPitchEngine.requestRun`): Basic Pitch also runs
  0.08 s after an energy onset, at least 40 ms after the run before, not only every 0.1 s.

`SongFollowEval`, the 24 songs of 7.8 ("the beat": `--beatconf=1 --beatsteps=1,1`, `--onsetrun=0.08`). Taken: median
and 90th percentile:

| | Guitar | Right | Wrong/min | Taken | Taken p90 | Heard |
|---|---|---:|---:|---:|---:|---:|
| Predict off, now | arr | 64.1 % | 4.32 | 0.34 s | 1.35 s | 0.44 s |
| … the run at the strum | arr | 63.3 % | 4.31 | 0.33 s | 1.50 s | 0.45 s |
| … the run 0.15 s after the strum | arr | 64.2 % | 4.49 | 0.29 s | 1.35 s | 0.43 s |
| … the beat | arr | 62.8 % | 2.28 | 0.26 s | 1.54 s | 0.43 s |
| … the beat, only the run less near it (`--beatsteps=1,0`) | arr | 65.6 % | 5.03 | 0.25 s | 1.33 s | 0.37 s |
| … both | arr | 64.4 % | 2.81 | 0.25 s | 1.38 s | 0.39 s |
| Predict off, now | strum | 88.3 % | 0.00 | 0.16 s | 0.43 s | 0.19 s |
| … the run at the strum | strum | 87.9 % | 0.00 | 0.14 s | 0.42 s | 0.23 s |
| … the run 0.15 s after the strum | strum | 88.6 % | 0.00 | 0.16 s | 0.40 s | 0.20 s |
| … the beat | strum | 87.1 % | 0.00 | 0.17 s | 0.46 s | 0.21 s |
| … the beat, only the run less | strum | 89.4 % | 0.00 | 0.16 s | 0.35 s | 0.18 s |
| … both | strum | 87.5 % | 0.00 | 0.14 s | 0.45 s | 0.23 s |
| Learned (no chart), now | arr | 61.3 % | 5.35 | 0.35 s | 1.38 s | 0.46 s |
| … the run at the strum | arr | 61.7 % | 5.85 | 0.37 s | 1.38 s | 0.46 s |
| … the run 0.15 s after the strum | arr | 61.6 % | 6.17 | 0.35 s | 1.38 s | 0.46 s |
| … the beat | arr | 60.1 % | 2.62 | 0.40 s | 1.54 s | 0.46 s |
| … the beat, only the run less | arr | 61.9 % | 5.96 | 0.34 s | 1.36 s | 0.46 s |
| … both | arr | 60.4 % | 3.40 | 0.40 s | 1.50 s | 0.46 s |
| Learned, now | strum | 87.2 % | 0.00 | 0.16 s | 0.48 s | 0.21 s |
| … the run 0.15 s after the strum | strum | 87.4 % | 0.01 | 0.16 s | 0.48 s | 0.19 s |
| … the beat, only the run less | strum | 87.8 % | 0.00 | 0.16 s | 0.47 s | 0.19 s |
| … both | strum | 85.8 % | 0.01 | 0.15 s | 0.55 s | 0.22 s |
| Predict on, now | arr | 80.7 % | 4.77 | | 0.83 s | 0.34 s |
| … the run 0.15 s after the strum | arr | 80.5 % | 5.23 | | 0.84 s | 0.35 s |
| … the beat, only the run less | arr | 79.9 % | 4.93 | | 0.86 s | 0.34 s |
| … both | arr | 77.3 % | 4.13 | | 0.92 s | 0.40 s |
| Predict on, now | strum | 95.0 % | 1.03 | | 0.11 s | 0.30 s |
| … the run 0.15 s after the strum | strum | 95.3 % | 0.87 | | 0.12 s | 0.30 s |
| … the beat, only the run less | strum | 95.3 % | 0.86 | | 0.11 s | 0.29 s |
| … both | strum | 95.3 % | 0.73 | | 0.11 s | 0.30 s |

Real guitar (`NoteClock`, the takes of docs/bass-follow-clock.md; the beat from GuitarSet's annotated beats,
`--beats`; Guitar-TECHS has none): the detector's lock, median and p90, and wrong locks before the right chord:

| | GuitarSet mic | GuitarSet pickup | Guitar-TECHS DI | Guitar-TECHS amp |
|---|---|---|---|---|
| now | 0.48 / 1.24 s, 50 wrong | 0.37 / 1.58 s, 53 | 0.40 / 0.83 s, 139 | 0.41 / 1.02 s, 151 |
| the run at the strum | 0.47 / 1.24 s, 48 | 0.37 / 1.48 s, 50 | 0.40 / 0.75 s, 131 | 0.40 / 0.92 s, 145 |
| the run 0.15 s after it | 0.41 / 1.20 s, 49 | 0.39 / 1.28 s, 52 | 0.38 / 0.90 s, 144 | 0.39 / 1.09 s, 150 |
| the beat | 0.36 / 1.30 s, 52 | 0.32 / 1.27 s, 53 | | |
| the beat, only the run less | 0.38 / 1.36 s, 55 | 0.35 / 1.32 s, 50 | | |
| both | 0.37 / 1.40 s, 54 | 0.33 / 1.15 s, 50 | | |

- The beat halves the wrong changes a melody makes (4.3 → 2.3 a minute, learned 5.4 → 2.6), but the bass is less often
  on the right chord, the slow tail grows (with a melody p90 +0.16–0.19 s: a change between the strong beats, a push, waits a run
  longer), and with Predict on it costs 3.4 points with a melody and 0.06 s heard. GuitarSet's lock 0.06–0.11 s sooner
  is on takes whose every change is exactly on beat 1 (as in PedalJam's measurement); songs push and change on 2 and 4.
- The run at the strum takes a chord a little sooner but has it heard later when strummed (0.19 → 0.23 s): probably: at
  0.08 s the run sees the strum's first frames, too little for the first-run lock of a clear strum (7.8), and spends it.
  On real guitar a few fewer wrong locks and a shorter tail, no faster median.
- **The beat with its bonus only: on.** Strummed more often right with a shorter tail (Predict off 88.3 → 89.4 %,
  p90 0.43 → 0.35 s; learned 87.2 → 87.8 %), with a melody heard sooner (Predict off 0.44 → 0.37 s) for about 0.7
  more wrong changes a minute; with Predict on and a melody 0.8 points less right, strummed 1.03 → 0.86 wrong a
  minute. On GuitarSet the lock 0.02–0.10 s sooner.
- The run 0.15 s after the strum: no gain (heard the same, learned with a melody 5.4 → 6.2 wrong a minute). Off.
- The tools' flags (`--beatconf`, `--beatwin`, `--beatsteps`, `--onsetrun`) stay for a later try: the penalty only
  for a melody played with the chords; the window.

## 8. Tools

| Tool | Purpose |
|---|---|
| `Tools/ChordEval` | recognition on labeled recordings: single file or `--batch=list.txt`; models inline (reproducible); `--bp=…` Basic Pitch tuning, `--prior-only`, `--shift`, `--profile` |
| `Tools/ChordEval/guitarset_labels.py` | GuitarSet annotations → labels + list (`pedalbeat-data/datasets/guitarset`) |
| `Tools/SongFollowEval` | bass through whole songs (see 7.2): `--config=old/bp/prior/full/nopredict`, `--songs=N`, `--names=…`, `--list`, `--fast=`, `--cautious=`, `--decay=`, `--move=`, `--start=S` (come in S s into the song), `--live` (Basic Pitch threaded, real time), `--strum` (only the chart's chords), speed (7.8): `--grid=0…3`, `--fconfirm=`, `--dconfirm=`, `--lag=`, `--avg=`, `--hop=`, `--novelty=`, `--fastconf=`, `--instantall`, `--latfile=` (every change's latency), `--ort` (Basic Pitch on ONNX Runtime, 7.10); learning (7.9): `--config=learn`, `--nomemory`, `--nolearnedchords`, `--learnedheld`, `--memcommit`, `--debugmemory`, `--nochart`; also scores the song map's section kind and the "heard" latency |
| `Tools/RenderTest` | all functional tests (data, prior, prediction, root, bass line, Basic Pitch …) |
| `Tools/laneextract` (`songpack`) | produces `chords`, `bassChords` (on the key's root), part `chords`, `form` (old way, `USE_LANEEXTRACT=1`) |

Always compare measurements on the **same** songs/recordings; tune on a different selection than the one
you check on (GuitarSet: `tune15.txt` for tuning, `subset30.txt` for checking).

## 9. Decisions and why

- Basic Pitch instead of our own chroma models: much better on real guitar, independent of our training
  data. AudioKit Tonic not added (it only names a given set of notes, it does not listen).
- Prior multiplicative and soft, strength by fit: it does no harm with a wrong profile.
- Instant over the beat grid (7.8): the bass the moment a chord is clear, a sounding note moved to it; unclear chords
  still wait for a beat, which filters the detector's slips.
- Instant only (14.12.2026): waiting for the beat (On the beat, beats 1 and 3, the bar) was a choice few would make
  knowingly (every real change up to a beat later, for a few fewer slips with a melody) and confused; removed from the
  UI and the AU parameters (projects keep nothing of it), kept for the tools.
- Basic Pitch on Core ML, on the CPU (7.10): the same notes, 3.4× faster, 16 MB smaller; the GPU is not allowed in
  the background on iOS.
- Learning without a chart (7.9) only expects: the expected chord is favoured and taken at once, but the bass never
  changes on a guess alone (a song may go on differently the second time; a chart's Predict has the whole form).
- Prediction: offsets only in whole bars, lag tolerated; only active after confirmed changes; only when
  all nearly as good readings agree; once sure, the position stays.
- Simple line in the genre's style (not always rock), so factory beats sound as before.
- Auto rule of the bass line tied to Bass Follow, so imported lines stay unchanged without Bass Follow.

## 10. Open / next steps

See also the product plan [`bass-ahead.md`](bass-ahead.md).

1. ~~Measure sure-time / chart mismatch~~ — `Tools/SongFollowEval` prints `sure %`, `chart≠ %`, and a
   worst-first report (`--report`). Rebuild pack after form renames, then re-run the §7.5 six-song set.
2. **Real guitar recordings** of pack songs — corpus layout and Chord Check decision in
   [`bass-ahead-real-guitar.md`](bass-ahead-real-guitar.md). Still the most important missing piece.
   Public takes and the chord-clock measurement of 19.12.2026 are in
   [`bass-follow-clock.md`](bass-follow-clock.md). Own DI and amp takes are still missing. The plugin
   thresholds are unchanged.
3. Rendered guitars (clean / distorted / acoustic, Karplus-Strong + amp) as training data, models per
   sound selectable (planned, not built yet); distortion is untested with Basic Pitch.
4. Chord types beyond major/minor (7, sus, dim) for more precise scale degrees.
5. ~~Clearer section names (Intro / Verse / Chorus / Bridge / Instrumental / Outro)~~ in
   `MIDISongSplitter` + laneextract; time signature and tempo changes in the form still open.
6. Measure CPU on iOS devices with Basic Pitch.
7. Bass Ahead approach (chromatic walk-in on the last beat while locked) is in
   `BassFollow.transposed`; keep Wrong-jumps flat on SongFollowEval after pack rebuild.
8. Learning without a chart (7.9): show what was learned where a song has no chart (the next-chord badge only
   appears with a song map); measure it on real guitar recordings, where a verse is never played exactly alike.

## 11. Bass Ahead (04.12.2026)

- **Lock UX:** status `followLocked`; Bass section shows **Locked** / **Listening**; prediction badge
  says `· locked` at trust 100.
- **Chart gaps:** `ChordPredictor` fills `"N"` by carrying the previous chord forward (sure-time through
  fills/breaks).
- **Approach:** when locked and the next chart chord is one beat away, root notes approach from below.
- **Pack rebuild** (04.12.2026 afternoon): form names Verse/Chorus/Bridge/Instrumental/Outro in
  `SongPack.pbcp`. Re-eval of the §7.5 set (5 of 6; Teddy Bear no longer fits the 4/4+form filter):

| Song | Bass right | Latency | Wrong/min | Sure % | Chart≠ % | Section kind |
|---|---:|---:|---:|---:|---:|---:|
| Cover Of The Rolling Stone | 92.6 % | 0.16 s | 0.8 | 77.4 | 0.6 | 99.9 % |
| Hello Mary Lou | 91.9 % | 0.12 s | 0.4 | 78.6 | 14.1 | 99.8 % |
| Let It Grow | 34.5 % | 0.84 s | 7.6 | 50.0 | **71.8** | 89.4 % |
| Powderfinger | 93.6 % | 0.13 s | 1.0 | 50.0 | 0.4 | 99.9 % |
| Talking in Your Sleep | 73.4 % | 0.26 s | 1.0 | 63.9 | 1.5 | 99.9 % |
| **All (18.5 min)** | **74.5 %** | **0.33 s** | **3.0** | **61.3** | **19.9** | **97.4 %** |

Compare §7.5 (before rename, 6 songs): 75.6 % / 0.33 s / 2.5 wrong/min. Overall flat; **Let It Grow**
remains the chart-queue #1 (chart≠ 72 %). Section-kind display is now meaningful (Verse/Chorus…,
not Groove A). Wrong jumps from prediction: 1.1/min (were ~0) — watch after further chart fixes.
