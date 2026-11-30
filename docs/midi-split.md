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
pattern). `importMIDI(…, split: false)` turns it off. Folders keep their own layout.

## How

1. **Read** every track: notes with their lengths, tempo and time-signature maps, programs, track names;
   ticks scaled to 480 PPQ. RIFF-wrapped files work too.
2. **Grid**: the meter and tempo that last longest. A pickup is found by where kicks and crashes land on the
   one; bars start there. A hit up to 20 ticks early belongs to the next bar.
3. **Comparing bars**: hits of the same kind at the same place, ±40 ticks, weighted by kind (kick and snare 2,
   toms 1.5, hats, ride, rim 1, percussion 0.5, crash 0.3). Played (humanized) files repeat too.
4. **Fill bars**: busy (3+ toms, a snare run, or 1.7 × the usual density; or a busy second half) and unlike the
   two bars before.
5. **Grooves**: the other bars grouped around typical bars (two passes), groups that are alike (≥ 72 %) merged,
   groups of at least 3 bars and 4 % of the groove bars kept. **Phrases**: a group almost always followed by the
   same other group, which is almost always preceded by it, forms one longer groove with it (2–8 bars of
   different bars). Otherwise a groove is 1, 2 or 4 bars, by how its bars repeat. At most 8 grooves, in the
   order they come.
6. **The pattern** of each groove: its most typical occurrence (real timing and velocities, not quantized).
   A crash on its first beat that most occurrences don't have marks the section start: it leaves the loop, and
   the song plays a crash after fills instead.
7. **Fills**: each groove gets the fill bars that end its sections (similar ones once, the most used first, up
   to 4); a groove without fills gets the song's most used ones. **Transition**: the fill used most between
   different grooves. **Intro**: the bars before the first groove (up to 8). **Ending**: the bars after the
   last groove (up to 4).
8. **Bass**: a GM bass program or a track named "bass", else the lowest part next to the drums if low enough;
   one note at a time. Every section file carries the bass of exactly its bars, fills their own.
9. **Percussion**: shaker (with cabasa and maracas), tambourine and clap become layers when they play in a
   quarter of the groove bars: they leave the drums and play with their own switch, level and kit. They link
   to the song by its group and title (`SongIndex.layerKey`).
10. **Bass Follow**: the chord of every beat from the other instruments (major and minor triads, the bass note
    counts more, single-beat passing chords smoothed), the chords of each groove's pattern, the song's chord
    profile, its form (intro, every groove section, ending, with their chords), and its key
    (Krumhansl–Schmuckler) as the bass's root.

The files go through the normal importer (`MIDIWriter` → `MIDIDrumFile` → `makeSong`), so a split song is saved,
restored and edited like any other import (Edit Song shows its files).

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

- Split: **1026** (Python: 936). Not split: 66, files with little or no drums (e.g. "Blowin' in the Wind").
- Grooves per song: 1: 399, 2: 313, 3: 167, 4: 78, 5: 40, 6–8: 29. Groove lengths: 1 bar 1977, 2 bars 233,
  3–8 bars 36.
- Fills 3.6 per song; intro 520, ending 643, transition 390; bass 1015; key 1026; layers: tambourine 173,
  shaker 116, clap 107.
- All 1092 files in about 10 s.

`Tools/RenderTest` checks it on a built song of known shape (intro, verse, chorus with ride, fills, ending, bass,
shaker).

Debugging: `MIDISPLIT_DEBUG=1` prints why a file wasn't split, the groove groups and phrases.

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

## Next

- Listen in the app to songs of many styles; tune the fill rules and the thresholds from what sounds wrong.
- Meter changes inside a song (today: the main meter for all bars).
- Song names: "Artist - Title.mid" gives title and artist; show the artist.
- Edit Song: say which bars of the original each section came from.
