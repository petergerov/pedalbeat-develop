# Kit Editor: your own kits

Status: 18.12.2026. Kit menu › **Edit Kit…** (or **Edit Kit…** in Mix Song) opens the playing sampled drum kit in
the editor, in PedalBeat's window like Mix Song (**Back** leaves without saving; the kit from before plays again).

## What it does

- A strip per instrument (kick … maracas): **Play**, **Sound**, **Tune** (±12 semitones), **Pan**, **Level** (fader,
  up to +12 dB; a kit's own level may be above 0 dB) and a level meter beside the fader (slow rise and fall,
  −48…0 dB) while the song or **Play** sounds.
- Narrower than 720 pt or lower than 480 pt (an iPhone, upright or across): a list instead of the strips (20.12.2026).
  A row per instrument: **Play**, its name with the sound under it (a tap opens the Sound menu), **M**, **S** and an
  arrow; below, the level as a slider (the same 0…+12 dB range as the fader) with the meter lying under it (a double
  tap on the dB value sets 0 dB); the arrow shows **Tune** and **Pan**. The header takes two lines (Back and the save
  buttons, then the kit's name).
- **M** / **S** (Mute / Solo): to listen while editing, also with the song running; not saved (muted or not
  soloed instruments play at level 0 in the preview, not off, else the synthesized fallback would sound).
- **Sound**: *This kit*; *From Another Kit* › kit › instrument (the same instrument first; all its velocity layers
  and round robins, the shaker with its back strokes); *Own Sample…* (an audio file: WAV, AIFF, CAF, MP3, M4A; one
  sound for every velocity, stereo, the kit's sample rate, peak at −1 dBFS, at most 8 s; kept in Application
  Support/PedalBeat/Samples); *Off* (the synthesized fallback plays it, as for any instrument a kit lacks).
- Every change plays at once: the draft is built in memory (`KitComposer`, decoded kits and files cached in
  `KitAudioCache`) and played in place of the selected kit (`KitManager.previewDrumKit`).
- **Save** (own kits only: made here before, id `user.…`): writes the changes over that kit (same id and name;
  ⌘S on a Mac), enabled when something changed. Built-in, downloaded and imported kits only have Save as New Kit.
  **Back** with changes asks before discarding them.
- **Save as New Kit…**: a name, then the kit is written with the user's kits (`KitManager.saveKit`, id
  `user.<name>.<6 hex>`) and selected. It is in the Kit menu like any imported kit; Manage Kits removes it.
- Credits: the kits its samples come from (author, license, source) in its notes; the license is theirs when it is
  one, else "Mixed: see notes" (own samples too).

## How

- `KitDraft` (Core/KitComposer.swift): the kit it starts from and per `Drum.key` a `Voice` (source, volume, pan,
  pitch). `KitComposer.compose` copies every source's regions into one audio stream at the starting kit's sample
  rate (other rates converted by linear interpolation), writes the maps with the draft's level and pan, and the
  tuning as `DrumMap.pitch` (new, optional): played as a faster or slower step (`SDrum.rate`), so tuning costs
  nothing and sounds at once.
- `LoadedSampleKit(manifest:audio:)` plays a kit from memory; `DrumEngine.audition` plays one instrument now.

## Tested

RenderTest (Studio Acoustic + Jazz Kit's snare + a 22.05 kHz mono WAV + tuned kick + cowbell off): id and name,
sample rate, all snare layers with level and pan, the WAV converted to the kit's rate, tuning, credits, plays from
memory, written and read back, saved with the user's kits. Simulator: the editor opens and shows the strips (the
hi-hat pedal at +10 dB). Not yet tried by ear: auditioning, a saved kit in a song.
