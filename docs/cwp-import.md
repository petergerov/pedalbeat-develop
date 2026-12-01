# Cakewalk projects (.cwp)

Status: 30.11.2026. `Core/CWP2MIDI.swift`. PedalBeat imports a Cakewalk SONAR / Cakewalk by BandLab project like
a song MIDI: `CWP2MIDI` writes its MIDI tracks as a Standard MIDI File, then `MIDISongSplitter` cuts it into a
PedalBeat song ([midi-split.md](midi-split.md)). The file picker and drag and drop take `.cwp`.

**A hidden feature**: it works, but the UI, the help and the README don't mention it.

## The format, as far as known

The .cwp format is not documented and no open-source reader exists (`wrk2mid` reads only the older .wrk). What
`CWP2MIDI` reads was found in one SONAR 17 project ("Mary Jane's Last Dance", 645 KB, five MIDI tracks):

- **MIDI events** are records `[u32 time, little endian][ff ff][status][data1][data2]`. Notes (`9n`) add
  `[u32 duration][4 bytes, unknown]`: 17 bytes in all. Other events (controllers `Bn` …) are 11 bytes.
- **Ticks** at 960 PPQ (the count-in clicks are 960 apart).
- **A track's events** lie one after another, sorted by time. A run of records 11 or 17 bytes apart whose times
  don't go back is one track; it needs at least 8 notes. Its channel is the one most of its notes use.
- **Tempo**: BPM × 100 in the song header, `03 00 00 00 [u32 v] 00 00 00 00 [u32 v]` (here 8600 = 86 BPM).
- Around them: a tree of tagged chunks (`… 00 10`, `… 03 10` …), plug-in states (Groove Agent, Trilogy, Stylus
  RMX, Waves, XML presets), the mixer with track names.

The result for that project: tempo 86, tracks on channels 4 (melody), 3 (piano chords), 10 (drums, 1318
notes), 2 (bass), 1 (Stylus RMX slices, notes 36–39 only); 4078 notes. Split: 2 parts (verse Am–G–D, chorus
Em–A on the same groove), 6 fills, intro, ending, bass, key Am. A slice track like channel 1 made the splitter
take it for the bass (lowest part); since then a bass needs five different notes over a fifth or more.

## In the MIDI Songs pack

The projects in `pedalbeat-data/cakewalk` go into the MIDI Songs pack (`Tools/SongPackSplit`,
[song-pack.md](song-pack.md)): 58 `.cwp` converted, one without MIDI tracks ("Tears in Heaven"); with the folder's
two `.mid` files 56 songs with drums. They are the "Own" version in the Songs tab (next to bb and MIDI, filter
"Own only"); 27 are in the song index and share its row, the others get a row of their own.

## Not read (yet)

- **Audio tracks**: no MIDI to convert.
- **Clip positions**: a track with several clips may store each clip's events from its own start; they would
  then overlap at the song's start. One project with one clip per track was checked.
- **Tempo changes** (only the first tempo), **time signature** (4/4 is assumed), **track names, programs**,
  the unknown 4 bytes of a note.
- **Other versions**: only SONAR 17 was seen. Older SONAR and newer Cakewalk by BandLab may differ.

`Tools/RenderTest` checks it on a small project of the same shape (tempo, two tracks, import with bass). Tested
on the real project with a local copy only (not in the repo).

## Next

More .cwp files of other versions and with several clips per track, to find the clip records and the time
signature.
