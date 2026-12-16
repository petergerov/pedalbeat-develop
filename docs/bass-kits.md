# Sampled bass kits

Status: 01.12.2026. The bass track plays either the synth bass (`BassKit`: four characters) or a **sampled bass
kit**. Four ship inside the plug-in (macOS and iOS, both editions; all CC0):

| Kit | Source | Instrument | Articulations in the kit |
|---|---|---|---|
| **Electric Bass** (default) | Karoryfer Samples, *Black And Blue Basses* ("Dark Black") | 5-string bass guitar, fingered | sustained (3 velocity layers × 2 round robins), staccato, ghost notes, release noises |
| **Electric Jazz Bass** | Karoryfer Samples, *Fashionbass* | Killer KB-Simmony bass guitar, roundwounds, neck pickup, fingered | sustained (3 × 2), release noises, fingering noises |
| **Upright Bass** | Karoryfer Samples, *Meatbass* | 1958 Otto Rubner double bass, pizzicato | sustained (3 × 2), body and string noises |
| **Acoustic Bass Guitar** | made from *Black And Blue Basses* ("Dark Black") + *Meatbass* noises | modelled: the 5-string bass guitar through an acoustic body | sustained (3 × 2), staccato, ghost notes, release noises, body knocks |

Since 16.12.2026 four string kits from Versilian Studios' **VSCO 2 Community Edition** (CC0, github.com/sgossner/VSCO-2-CE,
in `pedalbeat-data/bass-src/vsco2-ce`; downloaded on demand like the others):

| Kit | Instrument | Articulations in the kit | Size |
|---|---|---|---|
| **Cello Section** | cello section, bowed | sustained with vibrato (2 dynamics, 6.5 s), spiccato for short notes (2 × 2) | 18.6 MB, 37.7 MB in RAM |
| **Cello Pizzicato** | cello section, plucked | pizzicato (2 dynamics × 2 round robins) | 4.3 MB, 16.6 MB in RAM |
| **Contrabass Arco** | solo contrabass, bowed | sustained without vibrato (2 dynamics, 10 s), spiccato for short notes | 23.9 MB, 51.3 MB in RAM |
| **Contrabass Pizzicato** | solo contrabass, plucked | pizzicato (2 dynamics × 2 round robins) | 5.2 MB, 15.3 MB in RAM |

Versilian names its samples an octave low: their C1 is the cello's low C (MIDI 36), E0 the contrabass's low E (MIDI
28), measured. The cello's lowest note is above a bass guitar's low E: a bass line note more than a tone below a kit's
lowest zone plays an octave up (`BassSynth.sampledNoteOn`). Some notes exist only softly played in the library, so
these kits are built with `evenZones` (each zone's loudest layer brought to the articulation's median, at most +12 /
−6 dB). Cello Section and Contrabass Arco are also the pads' **Celli** and **Contrabass** (docs/pads.md).

**Electric Jazz Bass**: first made from Growlybass (a Squier Jazz, CC0). Its DI recording buzzes: on the same notes
15–40 dB more energy above 1.5 kHz than Dark Black, and about 10 dB more off the harmonics (−30 dB against −40 to
−47 dB for Fashionbass), so higher notes sounded buzzy; a low-pass made it thinner but not cleaner. Since
01.12.2026 it is Fashionbass (same id, `pedalbeat.bass-jazz`). The resampling (44.1 kHz kits in a 48 kHz host,
linear interpolation) was checked and adds nothing measurable.

**Acoustic Bass Guitar**: no open-licensed acoustic bass guitar library exists (sfzinstruments, FreePats,
Karoryfer checked 01.12.2026), so the kit builder makes one (`AcousticBody` in `Tools/KitBuilder/main.swift`): the
fingered Dark Black samples through a high-pass at 55 Hz, the body's air resonance (+5 dB at 105 Hz) and top plate
(+3.5 dB at 215 Hz), less electric "honk" (−2.5 dB at 520 Hz), more string and finger (+2 dB at 1.8 kHz, +3 dB
shelf from 4 kHz), a shorter ring (an extra decay of 0.85 s after the attack) and four early reflections.

Sources: `pedalbeat-data/bass-src/` (`karoryfer.black-and-blue-basses`, `karoryfer.fashionbass`, `karoryfer.meatbass`;
also `karoryfer.growlybass` and `karoryfer.swagbass`, not used now,
cloned from github.com/sfzinstruments; each has its CC0 license file).

## How they play (`Core/Bass/BassSynth.swift`, `Core/Bass/BassSampler.swift`)

- **Zones** every minor third from C1 to C4 (sounding pitch); each note is the nearest zone pitched ±1–2 semitones.
- **Articulation by the note**: soft notes shorter than 0.22 s play a ghost note (if the kit has them), notes
  shorter than 0.16 s a staccato sample, the rest the sustained one (velocity layer by velocity).
- **Release noise** when a finger lets go: most notes followed by a rest (65 %), a quarter of legato ones.
- **Slides (glissando)**: a legato note 1–5 semitones from the sounding one, after a note that rang at least
  0.1 s, is reached by gliding the sounding string there (no new attack; 30 % for steps of 1–2 semitones, 18 %
  for 3–5), starting a little before the beat and landing on it. Now and then (7 %) a strong long note after a
  rest slides in from a tone below. No sample is needed: the zone sample is resampled along the glide.
- **String noise** on big position shifts (7 semitones or more, 30 %), just before the note.
- A finger damps a released note in about 70 ms. Six voices (notes and noises); a new note cuts the last.

The choices are random (a fixed-seed generator in the audio thread), so a line doesn't repeat identically.

## As files

The installers' folders also hold them as plain files: `build/package/free/Content/BassKits/` and
`build/package/license/Content/BassKits/` (with a credits file). Imported like a drum kit (import dialog, drag and
drop), a bass kit becomes a bass sound, not a drum kit: e.g. to bring a rebuilt kit to an iPad.

## Selection

Setup › Bass › bass sound menu: *Sampled* (the kits) and *Synthesized* (the four synth tones). AU parameter
"Bass Kit": 0–3 synth, 4 on the sampled kits (`DrumEngine.bassKitIndex`, `KitManager.bassKits`); projects keep the
kit by id (`pedalbeat.bassKitID`). A new PedalBeat starts on Electric Bass.

## Building

```sh
swiftc -O Core/*.swift Core/*/*.swift Tools/KitBuilder/*.swift -import-objc-header Core/PedalBeat-Bridging-Header.h \
  -I Core -I ThirdParty/onnxruntime/include build/songpack-tool/SolititoORT.o -L ThirdParty/onnxruntime/lib \
  -lonnxruntime -lc++ -Xlinker -rpath -Xlinker $PWD/ThirdParty/onnxruntime/lib -o build/kitbuilder
./build/kitbuilder build ../pedalbeat-data/bass-src Extension/Resources/BassKits \
  pedalbeat.bass-upright pedalbeat.bass-jazz pedalbeat.bass-electric pedalbeat.bass-acoustic \
  pedalbeat.cello-section pedalbeat.cello-pizzicato pedalbeat.contrabass-arco pedalbeat.contrabass-pizzicato
```

`kitbuilder build` first writes small SFZ programs for the articulations the libraries' own programs don't put on a
key (`Tools/KitBuilder/BassPrograms.swift`: `pb_*.sfz` next to the library's programs), then renders the recipes
(`Tools/KitBuilder/Recipes.swift`: `uprightBass`, `jazzBass`, `electricBass`, `acousticBass`). Karoryfer maps Black
And Blue an octave up; the recipes render them at `zone + 12`. Kit sizes: 5.5–8.6 MB on disk, 35–47 MB in memory.
`Extension/Resources/BassKits/` is gitignored; the build phase "Embed Bass Kits" copies what is there.

`Tools/BassDemo` renders a bass line through every kit to `build/bass-demo/*.wav` and checks the pitch;
RenderTest plays each built kit (sound, finite, silent after all notes off).

## Next

- Hear the demos and tune the chances and levels (release noise, slides, ghost threshold).
- Slides and ghost notes written in a song's MIDI (pitch bend, very low velocity) could steer this instead of chance.
- More kits: Black And Blue "Baby Blue", Karoryfer Ergo (electric upright), D. Smolken's double bass (all CC0).
