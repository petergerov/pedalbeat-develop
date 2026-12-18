# Rights: what PedalBeat may ship

Status: 30.11.2026. This is a technical inventory with a risk assessment, **not legal advice**. Before a release
(App Store, website, paid or free), have a lawyer for copyright and music licensing check the parts marked
"risky".

## Summary

| Content | Ships today in | Source | License / owner | Verdict |
|---|---|---|---|---|
| Factory grooves and the 174 factory songs | the app (code: `Core/FactoryLibrary.swift`) | written for PedalBeat | own | **OK** |
| Synthesized kits | the app (code) | own | own | **OK** |
| Kits Jazz Sticks, Brushes, Big Room, Cajón, Cajón 2, Cajón 3, Bobobo, Body (5 kits) | Kits installer | Karoryfer / Versilian (sfzinstruments) | CC0 1.0 | **OK** |
| Session Brushes, Session Rock | `pedalbeat-data/kits` (new; existing kits unchanged) | Unruly Drums, Virtuosity, FreePats | CC0 1.0 | **OK** |
| Session Standard, Session World, Session World Plus | `pedalbeat-data/kits` | SM Drums (public domain) + CC0 percussion | Public Domain / CC0 | **OK** |
| Cajón Flamenco, World Percussion, Layer FreePats | Kits installer; Layer FreePats in the plug-in | FreePats World and Rare Percussion | CC0 1.0 | **OK** |
| Bass kits Cello Section, Cello Pizzicato, Contrabass Arco, Contrabass Pizzicato (16.12.2026; also the pads' Celli and Contrabass) | downloaded on demand like the other bass kits; Content/BassKits | Versilian Studios, VSCO 2 Community Edition (github.com/sgossner/VSCO-2-CE) | CC0 1.0 | **OK** |
| Pads' synthesized sounds (Shimmer, Glass, Cloud, Warm, Dark Drone, Strings) | the app (code: `Core/Pad/PadSynth.swift`) | own | own | **OK** |
| Studio Acoustic | Kits installer | Naked Drums, © Wilkinson Audio 2016 | CC BY 4.0 | **OK with attribution** (done: credits in the kit, Manage Kits, README) |
| Shaker "Virtuosity (Strokes)" | plug-in (`PercKits/`) | Virtuosity Drums | CC0 1.0 | **OK** |
| Basic Pitch model | plug-in | Spotify | Apache 2.0 | **OK**, license file is shipped |
| Solitito model | tools only (since 14.12.2026; before: downloaded on demand) | greblus/solitito-ai | MIT | **OK** |
| ONNX Runtime | tools only (since 14.12.2026: Basic Pitch runs on Core ML) | Microsoft | MIT (+ third-party notices) | **OK**: not in the apps any more; 1.0.0 builds up to (6) shipped its `LICENSE` and `ThirdPartyNotices.txt` |
| **bb Songs** (240 bb beats, 851 bb versions) | bb Songs installer; iOS: in the plug-in | BeatBuddy default content | © Singular Sound | **Do not ship** |
| **bb Kits** (12 kits) | bb Kits installer | decoded BeatBuddy default drumsets | © Singular Sound | **Do not ship** |
| **Hand Percussion, Cajón 3 WP, Layer World, Shaker "World Plus"** | Kits installer; Layer World and World Plus **in the plug-in** | BeatBuddy drumsets "World Percussion" / "World Percussion Plus" (`Tools/BBKitBuilder/build-cajon3-kits.py`) | © Singular Sound / GoranGrooves | **Do not ship** |
| **MIDI Songs** (≈ 930 popular songs: drums, bass lines, percussion, chord profiles, form) | MIDI Songs installer; iOS: in the plug-in | MIDI files from freemidi.org and the Lakh MIDI Dataset | compositions © their publishers; files of unknown transcribers | **Risky**: bass lines no; drums only after legal advice |
| **Song charts** (1021 songs: tempo, meter, key, chord shares, each part's chords, form, the PedalBeat groove) | the plug-in, every edition (`Content/SongCharts.json`; plays for everyone, the song map is PedalBeat Pro) | worked out by PedalBeat from the MIDI Songs' files (see there) | facts about the songs; no notes, no drums, no bass | **OK** by the assessment below (chords and form are facts); to confirm with a lawyer. Lakh credited in the Songs tab (CC BY 4.0) |
| **Song index** (1926 songs: title, artist, BPM, genre, beat style) | tools only since 15.12.2026 (`Core/SongIndexData.swift`, matching the song charts to grooves); the apps list the song charts instead (`PEDALBEAT_NO_SONG_INDEX`). Since 15.12.2026 also in the **bb Songs pack** (`ContentPack.Contents.index`, licensed content like the bb beats: license edition and own imports only), so the Songs tab lists these songs (≈) with the bb beat that fits where bb content is | scraped from a song-to-beat web page that names BeatBuddy default beats | the compiler's database | **Risky**: rebuild from own data |
| Groove Monkee loops, World Grooves | not shipped (only in `pedalbeat-data`) | purchased Groove Monkee packs | Groove Monkee license | **Do not ship** |
| GuitarSet | not shipped (measuring only) | GuitarSet | CC BY 4.0 | OK as it is |
| What users import (their own MIDI, .BBS SD cards, kits) | stays on their device | the user | the user's own | **OK** |

## Exact inventory (30.11.2026)

Read from the built products (`build/package/*.pkg`, the archived app, the iOS build), the kit manifests inside
each `.pbkit`, the song packs loaded with the app's own code, and `pedalbeat-data/midi-songs/midi_map.json`.

### What each deliverable contains

| Deliverable | Contents |
|---|---|
| `PedalBeat-1.0.pkg` (47 MB): the app with the plug-in | App: icon, asset catalog. Plug-in: `BasicPitch/nmp.onnx` + `LICENSE`; `Solitito/best_model_v2_take6_chords.onnx` (28 MB), `dsp_weights.json` + `LICENSE`; `PercKits/` with **layer-freepats**, **shaker-virtuosity**, **layer-world** (WP), **shaker-wpplus** (WP); `libonnxruntime.dylib` (**no** ONNX Runtime license or notices). Code: 177 factory songs in 19 groups (174 songs + 3 "Bass & Drums"), synthesized kits, the song index (1926 entries). |
| `PedalBeat-Kits-1.0.pkg` (178 MB) | 19 kits + the credits README. 16 CC0 / CC BY. **3 with BeatBuddy samples**: Hand Percussion, Cajón 3 WP, Layer World. |
| `PedalBeat-bb-Kits-1.0.pkg` (192 MB) | 12 kits decoded from BeatBuddy default content drumsets (`.DRM`): Brushes, Dance, Ethereal, Jazz, Latin, Metal, Percussion, Rock, Standard, Voice, World Percussion, World Percussion Plus. |
| `PedalBeat-MIDI-Songs-1.0.pkg` (0.7 MB) | `MIDI Songs.pbcp`: 933 songs ("drum songs › Artist / Title"): drums, 865 with a bass line, 356 with percussion layers, plus chord profiles and form. |
| `PedalBeat-bb-Songs-1.0.pkg` (0.8 MB) | `bb Songs.pbcp`: **240 BeatBuddy default beats** ("BBS › Genre") and **851 bb versions** of songs (the BeatBuddy beat + the song's bass and percussion). |
| `PedalBeat-Complete-1.0.pkg` (418 MB) | All of the above. |
| iOS plug-in (Release build folder) | `Content/SongPack.pbcp` (MIDI Songs), `Content/bb Songs.pbcp`, and a **stale `Content/BeatBuddy Songs.pbcp`** from 28.11. (left over from an earlier build; a build from this folder would ship it); `PercKits/` as on the Mac. |

### Kits, as their own manifests state

| Kit | License field in the kit | Source |
|---|---|---|
| Jazz Kit, Brush Kit, Big Room, Cajón, Cajón 2, Cajón 3, Bobobo, Body Percussion, Body Stomp, Body Hands, Body Chest, Body Stereo, Shaker Virtuosity | CC0-1.0 | Karoryfer Samples, Versilian Studios (sfzinstruments) |
| Cajón Flamenco, World Percussion, Layer FreePats | CC0-1.0 | FreePats World Percussion |
| Studio Acoustic | CC-BY-4.0 | Wilkinson Audio, Naked Drums |
| BB Brushes … BB World Percussion Plus (12) | "Proprietary — for personal use with your own content" | "Decoded drumset ….DRM" |
| Hand Percussion | "Proprietary — for personal use with your own content" | "Decoded 11. World Percussion + 12. World Percussion Plus" |
| Cajón 3 WP | "Proprietary WP samples + CC0 Gogodze/Swirly accents" | World Percussion + Gogodze + Swirly |
| Layer World | "WP proprietary + FreePats CC0 maracas" | World Percussion (+ Plus) + FreePats |
| Shaker World Plus | "WP proprietary" | World Percussion Plus |

So 16 proprietary or partly proprietary kits ship today: 12 in bb Kits, 3 in Kits, and Layer World and Shaker
World Plus in the plug-in itself (Layer World also in Kits).

### Where the MIDI songs come from

`midi_map.json` lists 1871 songs; 1092 have a MIDI file, from: freemidi.org 752, midiworld 114, midis101 75,
Lakh MIDI Dataset 73, bitmidi 53, freemidis.net 25. 936 of them gave a drum song, 933 are in the pack. None of
these sites grants a license to redistribute the files.

### Song index

1926 entries (title, artist, BPM, genre, beat style), generated by `Tools/SongIndex/generate.py` from a saved web
page whose `song_collection` maps songs to default-library beats. The 114 beat style names ("Blues 1", "Pop 10-
8ths", "Funk 7- swung", …) are the BeatBuddy default library's beat names.

### Models

- Basic Pitch (`nmp.mlpackage`, Core ML, 270 KB; the same model as `nmp.onnx`): Apache 2.0, © Spotify AB; license
  shipped.
- Solitito (28 MB ONNX + DSP weights): MIT; tools only since 14.12.2026 (the apps carry no ONNX Runtime).
- The older chroma models (`ChordMLWeights+Trained.swift`): trained on synthetic chroma and an own test
  recording; own.
- Basic Pitch's tuning values were measured on GuitarSet (CC BY 4.0); no GuitarSet data ships.

## OK to ship

- **Own content**: the factory grooves, the songs built from them, the synthesized kits, the app's code and UI.
- **CC0 sample libraries** (Virtuosity Drums, Swirly Drums, Big Rusty Drums, Unruly Drums, Gogodze Phu Vol I, Body Percussion,
  FreePats World and Rare Percussion): no conditions. The credits in each kit stay as a courtesy.
- **Public Domain (SM Drums → Session Standard, Session World, Session World Plus)**: free to use and redistribute. Credits stay in the kit.
- **CC BY 4.0 (Naked Drums → Studio Acoustic)**: allowed, also commercially, with attribution, a link to the
  license, and a note that it was changed. All three are in the kit's credits, in Manage Kits and in the README.
- **Models and libraries under Apache 2.0 / MIT** (Basic Pitch, Solitito, ONNX Runtime): allowed, also
  commercially, if their license texts ship with the product. Basic Pitch and Solitito do. **To do**: ship
  ONNX Runtime's `LICENSE` and `ThirdPartyNotices.txt` too, and add an "Acknowledgements" page (Help or Settings)
  that lists all of them.
- **Imports**: PedalBeat may read the user's own files, also .BBS SD cards from a BeatBuddy (compatibility).
  The user's content stays with the user; PedalBeat doesn't share it.

## Do not ship

- **BeatBuddy content (Singular Sound)**: the bb beats (bb Songs), the decoded drumsets (bb Kits) and every kit
  built from them (Hand Percussion, Cajón 3 WP, Layer World, Shaker "World Plus"). Singular Sound's content
  license is for personal, non-commercial use and doesn't allow distributing it; premium kits forbid
  distributing, sublicensing and selling explicitly. Singular Sound also polices this.
  Two of these kits are inside the plug-in itself (`Extension/Resources/PercKits/`), so they ship with every
  build, the App Store build too.
- **Groove Monkee** (`gm-loops`, `world-grooves`): purchased loops may be used in your own music, not
  redistributed as MIDI in another product. Not shipped today; keep it that way.

## Risky: needs a license or a rework

### MIDI Songs

The files come from freemidi.org and the Lakh MIDI Dataset. The Lakh dataset is published under CC BY 4.0, but
its author didn't transcribe the files and the dataset is known to contain copyrighted works. The CC license
covers the compilation, not the songs. freemidi.org gives no license for redistribution.

What is in the pack, roughly from higher to lower risk:

- **Bass lines** (856 songs): a bass line is melodic and part of the composition. Shipping it is copying
  part of the work, which needs a license from the publishers. **Don't ship them.**
- **The MIDI files' own arrangement**: a transcriber may hold rights in their arrangement of the song. Unknown
  for every file.
- **Drum and percussion parts**: rhythms on their own are rarely protected, but whole song-length drum parts,
  shipped under the song's name, are not clearly safe. Needs legal advice.
- **Chord profiles and form** (which chords, sections): facts about the song, generally not protected.
- **Titles and artist names**: may be named to describe what a groove fits.

Done (14.12.2026): the **song charts** take only the chords and the form, with titles and artists, and play them
with PedalBeat's own grooves and a bass line generated along the chords (`Core/SongCharts.swift`,
`Tools/SongCharts`, docs/song-pack.md 5b). `Tools/archive-ios-appstore.sh` checks that `SongCharts.json` holds
nothing but these facts.

Ways forward for the rest of the pack:

1. Ship the pack **without bass lines**; generate the bass from the groove (`BassGenerator` does that already)
   and in the song's key.
2. Have the drum and percussion parts checked by a lawyer, or replace them with **own grooves** that fit each
   song (style, tempo, feel), written or generated for PedalBeat.
3. Or license content: commercial MIDI drum libraries with a redistribution license, or song MIDIs from a
   publisher-licensed source.

### Song index

`Core/SongIndexData.swift` (1926 songs) was generated from a saved web page that maps songs to BeatBuddy
default beats. Single facts (title, artist, BPM) are free, but in the EU a database is protected when its
maker invested substantially in it, and taking all of it (or a substantial part) needs the maker's consent.
The beat style column is also Singular Sound's naming.

Way forward: an own index, in progress: [song-index.md](song-index.md). The selection comes from Wikidata (CC0),
the grooves from own rules; tempos are facts and come from Wikidata, single values of the current index for songs
of the own selection, or PedalBeat's MIDI files.

## Names and trademarks

- "BeatBuddy" is Singular Sound's trademark. Saying that PedalBeat **imports .BBS files** is fine
  (compatibility); don't use the name or logo as a feature or in the product's name.
- The labels "bb", "bb Songs", "bb Kits", "BBS" in the UI should go together with that content, or be renamed
  to neutral names ("Imported beats").
- Song titles and artist names describe what a groove fits. No artist names or song titles in advertising
  ("plays like …") without permission.

## Free and license editions (packaging)

`Tools/package-macos.sh` builds two editions, each in its own folder; nothing is deleted from the sources:

- **`build/package/free/`**: what PedalBeat may hand out.
  - The app with the plug-in, built with `PEDALBEAT_FREE=YES`: the plug-in gets only the percussion kits
    whose manifest says CC0 or CC BY (Layer FreePats, Shaker Virtuosity), so the percussion kit menu offers
    Drum Kit and FreePats, the shaker sounds Perc Kit and Virtuosity.
  - The Kits installer with the 16 CC0 / CC BY kits, and a credits file written from their manifests.
  - Songs: only PedalBeat's own factory songs (in the app). No MIDI Songs, no bb Songs, no bb Kits.
  - Complete = app + kits; the uninstaller.
- **`build/package/license/`**: everything as before (also MIDI Songs, bb Songs, bb Kits, the kits with World
  Percussion samples). For own use; its installers say so.
- **Sampled bass kits** (01.12.2026, `docs/bass-kits.md`): Electric Bass, Electric Jazz Bass, Upright Bass and
  Acoustic Bass Guitar (made from Black And Blue Basses with a modelled body) from Karoryfer Samples' Black And
  Blue Basses, Fashionbass and Meatbass, all CC0, built into the plug-in in both editions. Since 16.12.2026 also
  Cello Section, Cello Pizzicato, Contrabass Arco and Contrabass Pizzicato from Versilian Studios' VSCO 2 Community
  Edition (CC0; sources in `pedalbeat-data/bass-src/vsco2-ce` with its license), downloaded on demand.
- **`Content/`** in each folder (01.12.2026): the same songs and kits as plain files, no installer
  (`Content/Songs/*.pbcp`, `Content/Kits/*.pbkit` with the credits file), for an import by hand, an iPad or
  another Mac. Free: the 16 CC0 / CC BY kits only; license: MIDI Songs, bb Songs and all 31 kits. Both: the four
  bass kits (`Content/BassKits/`, CC0, also built into the app).

The kits are sorted by the license in each kit's manifest (`Tools/kit-license.py`), and the script stops if
the free app holds a kit under another license. `EDITIONS=free ./Tools/package-macos.sh` builds only one.
The song index left the apps on 15.12.2026 (the Songs tab lists the song charts); it travels only in the bb Songs pack, never in the App Store or free builds. ONNX Runtime is not in the apps since 14.12.2026 (Basic Pitch runs
on Core ML).

## Before a release

1. Remove the bb Songs and bb Kits installers, and the bb Songs pack from the iOS build. Build iOS releases from
   a clean build folder (the stale `BeatBuddy Songs.pbcp` in today's folder would ship otherwise).
2. Remove `pedalbeat.layer-world.pbkit` and `pedalbeat.shaker-wpplus.pbkit` from the plug-in. The percussion
   kit menu keeps Drum Kit and FreePats; rebuild "World" from CC0 samples if needed.
3. Remove `pedalbeat.hand-percussion.pbkit` and `pedalbeat.cajon3-wp.pbkit` from the Kits installer (the
   installer copies every `.pbkit` in `pedalbeat-data/kits`, so delete or move them there).
4. Decide on the MIDI Songs after legal advice. At the least, take the bass lines out.
5. Replace the song index with an own one.
6. ~~Ship ONNX Runtime's license and third-party notices~~ (done in 1.0.0; ONNX Runtime left the apps on
   14.12.2026); add an Acknowledgements page.
7. Then rename or remove the "bb" labels.

## Sources

- [The Lakh MIDI Dataset v0.1](https://colinraffel.com/projects/lmd/): license CC BY 4.0, files scraped from the web, not transcribed by the author.
- [PDMX paper (arXiv 2409.10831)](https://arxiv.org/html/2409.10831): notes that the Lakh dataset contains copyrighted works.
- [FreePats: World and Rare Percussion](https://freepats.zenvoid.org/Percussion/world-and-rare-percussion.html): CC0 1.0.
- [Singular Sound forum: "Is the BeatBuddy DRM file format copyright-safe?"](https://forum.singularsound.com/t/is-the-beatbuddy-drm-file-format-copyright-safe/620): quotes the content license (personal, non-commercial; no distribution).
- [Singular Sound forum: legality of using song packs](https://forum.singularsound.com/t/two-questions-legality-of-using-song-packs-in-original-recordings-and-alternate-switch-options/4985)
- [MIDI files and copyright (Wikilegal)](https://meta.wikimedia.org/wiki/Wikilegal/MIDI_Files)
- Kit sources and licenses: `pedalbeat-data/kits/README.md`, `Tools/KitBuilder/Recipes.swift`.
