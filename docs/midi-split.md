# Whole-song MIDI → PedalBeat song

Status: 30.11.2026. `Core/MIDISongSplitter.swift`, used by every import of a single MIDI file
(`SongLibrary.importMIDI`).

The user imports any song as one MIDI file (drums on channel 10, the band around them), and PedalBeat makes a
full song of it: intro, the grooves of its sections with their own fills, a transition, an ending, the bass of
every section, the percussion as layers of their own, and for Bass Follow the chords per part, the song's form
and its key. The user brings their own file; PedalBeat only brings the tool ([rights.md](rights.md)).

## When it splits

A single imported file whose name is no section name (Intro, Fill, Ending, Transition: those stay sections), with
at least 48 drum hits, 8 bars and a groove that repeats. Anything else imports as before (the whole file as one
pattern). `importMIDI(…, split: false)` turns it off. Folders keep their own layout. Cakewalk projects (.cwp) are converted to MIDI first
([cwp-import.md](cwp-import.md)).

## How

1. **Read** every track: notes with their lengths, tempo and time-signature maps, programs, track names;
   ticks scaled to 480 PPQ. RIFF-wrapped files work too.
2. **Grid**: the meter and tempo that last longest. A pickup is found by where kicks and crashes land on the
   one; bars start there. A hit up to 20 ticks early belongs to the next bar.
3. **Comparing bars**: hits of the same kind at the same place, ±40 ticks, weighted by kind (kick and snare 2,
   toms 1.5, closed hat, open hat, ride, rim 1, percussion 0.8, crash 0.3). Played (humanized) files repeat too.
4. **Fill bars**: busy (3+ toms, a snare run, or 1.7 × the usual density; or a busy second half) and unlike the
   two bars before. Also the bar **before a section start** (a crash on the one) when it is not the groove, be it
   busier or sparser: a break, a stop, an open hat into the crash. "Not the groove": less alike to the bars one,
   two or four before than the song's bars usually are to the bar two before. Only where crashes on the one are
   rare enough to mark sections (not a crash every bar).
5. **Grooves**: the other bars grouped around typical bars (two passes), groups that are alike (≥ 72 %) merged,
   groups of at least 3 bars and 4 % of the groove bars kept. **Phrases**: a group almost always followed by the
   same other group, which is almost always preceded by it, forms one longer groove with it (2–8 bars of
   different bars). Otherwise a groove is 1, 2 or 4 bars: a longer one when bars that far apart differ at least
   a fifth less than neighbouring bars (a tambourine every other bar, a 4-bar phrase), and only if bars differ
   at all (an exact copy each bar stays 1 bar). At most 8 grooves, in the order they come.
   **Same drums, other harmony**: a groove's runs are cut into sections (at crashes on the one, else in 8-bar
   phrases) and grouped by their chords; a group that comes back (twice or more; up to 3 per drum groove)
   becomes a part of its own: the same drum groove with the bass and chords of its sections, so verse and
   chorus are two parts even when the drummer plays the same beat.
6. **The pattern** of each groove: its most typical occurrence (real timing and velocities, not quantized).
   A crash on its first beat that most occurrences don't have marks the section start: it leaves the loop, and
   the song plays a crash after fills instead.
7. **Fills**: each groove gets the fill bars that end its sections (similar ones once, the most used first, up
   to 4); a groove without fills gets the song's most used ones. **Transition**: the fill used most between
   different grooves. **Intro**: the bars before the first groove (up to 8). **Ending**: the bars after the
   last groove (up to 4).
8. **Bass**: a GM bass program or a track named "bass", else the lowest part next to the drums if low enough
   and moving (five different notes over a fifth or more: a part with a few fixed notes triggers slices or
   drum sounds); one note at a time. Every section file carries the bass of exactly its bars, fills their own.
9. **Percussion**: shaker (with cabasa and maracas), tambourine and clap become layers when they play in an
   eighth of the groove bars (the layer rests in parts without them) (a clap only when there is a snare too; a clap that is the backbeat stays in the
   drums): they leave the drums and play with their own switch, level and kit. They link
   to the song by its group and title (`SongIndex.layerKey`).
10. **Bass Follow**: the chord of every beat from the other instruments (fit to the 24 major and minor triads,
    the bass note counts more, sevenths and ninths neither help nor hurt so jazz voicings keep their chord),
    smoothed by the best chord sequence with a cost per change (Viterbi), the chords of each groove's pattern, the song's chord
    profile, its form (every bar from the first groove bar on: each groove section up to the next one, so its
    fills, a transition or a break belong to it, then the ending; bars without chords as "N"; the intro is
    before it, where PedalBeat doesn't count the song's beats yet), and its key
    (Krumhansl–Schmuckler) as the bass's root.

The files go through the normal importer (`MIDIWriter` → `MIDIDrumFile` → `makeSong`), so a split song is saved,
restored and edited like any other import (Edit Song shows its files).

The splitter also builds the **MIDI Songs pack** (`Tools/SongPackSplit`, [song-pack.md](song-pack.md)), and names
each section's bass as the song plays it, every note with the chord it was played over (`bassChords`,
`BassChord`), so Bass Follow moves it from that chord to the one played live, keeping its degree. `Summary.partUse` says how many bars each part plays; the longest is the
song's main groove (the song index compares that one with the factory grooves).

## Compared with the Python tool (`Tools/midi-songs/extract_drums.py`)

| | Python | In the app |
|---|---|---|
| Tempo, meter | the first ones | the ones that last longest; pickup found |
| Bars compared | exactly, on the 16th grid | weighted, ±40 ticks |
| Grooves | up to 2, 1–2 bars | up to 8, 1–8 bars (phrases) |
| Fills | the same for all grooves | each groove its own; a transition |
| Section crash | loops along | left out, crash after fills |
| Bass, percussion | separate tools | in the same step |
| Chords, form, key | separate tool (laneextract) | in the same step |
| Hand-percussion songs | skipped (no kick and snare) | split |

Measured on the 1092 song MIDIs in `pedalbeat-data/midi-songs/midis` (local test files, not shipped):

- Split: **1025** (Python: 936). Not split: 67, files with little or no drums (e.g. "Blowin' in the Wind").
- Parts per song: 1: 69, 2: 218, 3: 340, 4: 194, 5: 107, 6–8: 97. Groove lengths: 1 bar 2312, 2 bars 784,
  4 bars 354, others 24.
- Fills 5.6 per song; intro 534, ending 656, transition 689; bass 1014; key 1025; layers: tambourine 190,
  shaker 122, clap 90.
- Example, "Temptation" (Diana Krall; a latin beat that doesn't change all song): first 1 part and no fill;
  now 2 parts (verse Cm–G, bridge Fm–Cm–G on the same 4-bar groove), 7 fills (the timbale breaks and open hats
  before the crashes), transition, tambourine as a layer.
- All 1092 files in about 10 s.

`Tools/RenderTest` checks it on a built song of known shape (intro, verse, chorus with ride, fills, ending, bass,
shaker).

Debugging: `MIDISPLIT_DEBUG=1` prints why a file wasn't split, the groove groups and phrases.
`SPLIT_NO_PART_MERGE=1` keeps every drum/harmony variant as its own part (no variation absorb, no same-bass merge).

Equal accompaniments share one playable part (same drums and bass in the loop window); the song form still lists
every section. A local `.pbforms` file (`Tools/ug-forms/ugforms.py forms`, imported once) supplies exact Ultimate
Guitar section names for matching MIDI hashes; otherwise markers / rules / the section-kind model name the form.

## Does anything else do this? (30.11.2026)

Not found. BeatBuddy users split songs by hand: one part per MIDI file, fills cut out a bar at a time in a DAW;
BeatBuddy Manager has no automatic split, and full-song auto-play is a recurring request. Plugins work on
single grooves (DrumGroovePro dissects patterns, Magenta's Drumify takes a rhythm from MIDI), from audio
(GrooveExtractor, Dr. Fill), or generate drums. Section detection exists in hobby and research projects
(drum_bass_human, MusiCue), not for a drum pedal. EarDrum lets you mark sections of a MIDI file by hand.

Sources:
- [Singular Sound forum: Splitting midi into parts?](https://forum.singularsound.com/t/splitting-midi-into-parts/20928)
- [Singular Sound forum: Importing MIDI songs](https://forum.singularsound.com/t/importing-midi-songs/4191)
- [Singular Sound forum: 3rd party MIDI → BeatBuddy](https://forum.singularsound.com/t/3rd-party-midi-beatbuddy/22791)
- [BeatBuddy Manager Online Manual](https://cdn.shopify.com/s/files/1/0534/3386/0260/files/BeatBuddy_Manager_Online_Manual_v1.3.x_PRINTER_VERSION.pdf)
- [Singular Sound forum: Auto play entire song](https://forum.singularsound.com/t/auto-play-entire-song/650)
- [DrumGroovePro (KVR)](https://www.kvraudio.com/product/drumgroovepro-by-intoetherion)
- [Magenta Studio](https://magenta.tensorflow.org/studio/ableton-live/)
- [GrooveExtractor2 (KVR)](https://www.kvraudio.com/product/grooveextractor2-by-audiogaming)
- [Dr. Fill (Sound on Sound)](https://www.soundonsound.com/news/dr-fill-yurt-rock)
- [drum_bass_human (GitHub)](https://github.com/kgapost/drum_bass_human)
- [MusiCue (GitHub)](https://github.com/cedarconnor/MusiCue)
- [EarDrum: import songs](https://ear-drum.app/guides/import-songs-for-drum-play-along/)

## Why nobody seems to do it, and is it needed? (assessment, 30.11.2026)

Neither "nobody thought of it" nor "nobody needs it": a real gap, in a niche.

**The need is there.** BeatBuddy users split songs by hand (one MIDI file per part, fills cut out a bar at a
time in a DAW), ask again and again for whole-song auto-play, and use third-party helpers (BeatBuilder) that only
convert. The need is met today with manual work.

**Why it probably hasn't been done:**
- Business model: Singular Sound sells song packs. A tool that turns any free MIDI file into a playable song would
  compete with that.
- The users are few: in a DAW the MIDI file just plays. It takes "live, with a pedal, a song in sections", and that
  audience is small.
- It is hard: MIDI files from the web are uneven; finding sections, fills and phrases takes a lot of tuning (see
  "Temptation" above).
- Hardware pedals have little computing power and no screen for it; an app suits it much better.

**What isn't known:**
- The market check wasn't exhaustive; a small tool or a new app may exist that is hard to find.
- Whether enough people would pay for it: no search answers that.

**Next step for the idea:** test it with real users before investing much more: the BeatBuddy and Loopy Pro forums,
guitarist groups. Let some import their own MIDI files and ask whether the result is usable and whether they would
use it live. The real question is how good it sounds with real files.

## Next

- Listen in the app to songs of many styles; tune the fill rules and the thresholds from what sounds wrong.
- Meter changes inside a song (today: the main meter for all bars).
- Song names: "Artist - Title.mid" gives title and artist; show the artist.
- Edit Song: say which bars of the original each section came from.
