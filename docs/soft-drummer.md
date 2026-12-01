# PedalBeat → Soft Drummer: PedalBeat plays, Soft Drummer sounds

Status: 01.12.2026. Not tested with Soft Drummer yet: this is the setup as far as Soft Drummer's own descriptions go.
Where it says "check", the answer decides what comes next (see Troubleshooting).

PedalBeat plays the grooves, fills, intro, ending, bass and Bass Follow, and sends every drum hit as a MIDI note.
**Soft Drummer** (Lumbeat, AUv3 since version 4.0) plays those notes with its own kits in its **Sound Module** mode.
PedalBeat's own drum sound is muted; the notes still go out.

```
PedalBeat (AUv3) ── MIDI out, channel 10 ──► Soft Drummer (AUv3, Sound Module mode) ──► audio
     └── bass: its own sound (or off)
```

## 1. Soft Drummer

1. Load **Soft Drummer** as an AUv3 instrument (Loopy Pro: a new instrument slot; AUM: an instrument channel).
2. Switch it to **Sound Module** mode ("play the kit as a MIDI sampler", Soft Drummer 4.0 and later).
   **Check:** is there such a mode in your version? One forum post says it was removed in older versions; the 4.0
   release notes list it for standalone and AUv3.
3. Pick the Soft Drummer kit you want.
4. If Soft Drummer lets you choose its MIDI input channel: **channel 10** (or Omni, see step 2.2).
5. Don't start Soft Drummer's own groove player: in Sound Module mode it should only play incoming notes.

## 2. PedalBeat (Settings › MIDI Out)

1. **Drums** channel: **10** (the default).
2. **Bass** channel: **Off**, unless Soft Drummer listens to channel 10 only. Otherwise PedalBeat's bass notes
   (channel 2) play drum sounds in Soft Drummer.
3. **Mute Drum Sound**: **on**. PedalBeat's own drums go quiet; their notes keep going out.
4. Bass, percussion layers and Bass Follow work as before. The percussion layers (shaker, tambourine, clap, maracas)
   go out as notes on channel 10 too.

## 3. Routing PedalBeat's MIDI to Soft Drummer

**Loopy Pro**
1. Open Soft Drummer's toolbar and tap its **MIDI** icon (its MIDI sources).
2. Add **PedalBeat** as a MIDI source (a loaded AUv3's MIDI output is offered there).
3. Nothing else needs PedalBeat's MIDI; no clock is needed for this (PedalBeat keeps the time).

**AUM**
1. Open the **MIDI matrix** (MIDI routing).
2. Connect **PedalBeat** (its MIDI output, row) to **Soft Drummer** (column).

**Test:** in PedalBeat, start a beat. Soft Drummer's pads (if it shows them) should light up, and you hear its kit.

## 4. The notes PedalBeat sends (General MIDI)

Middle C = C3 (60), as Logic, Cubase and Soft Drummer name notes.

| Note | Name | Instrument |
|---|---|---|
| 36 | C1 | Kick |
| 37 | C♯1 | Side stick |
| 38 | D1 | Snare |
| 39 | D♯1 | Clap |
| 41 | F1 | Floor tom |
| 42 | F♯1 | Hi-hat closed |
| 44 | G♯1 | Hi-hat pedal |
| 45 | A1 | Mid tom |
| 46 | A♯1 | Hi-hat open |
| 48 | C2 | High tom |
| 49 | C♯2 | Crash |
| 51 | D♯2 | Ride |
| 53 | F2 | Ride bell |
| 54 | F♯2 | Tambourine |
| 56 | G♯2 | Cowbell |
| 70 | A♯3 | Maracas |
| 82 | A♯4 | Shaker |
| 88 | E5 | Brush sweep (no General MIDI note) |

**Check:** which note plays which sound in Soft Drummer's Sound Module? If it follows General MIDI, everything sounds
right. If not, the notes need moving (Troubleshooting, "Wrong sounds").

## 5. Troubleshooting

| What happens | Why, and what to do |
|---|---|
| **Nothing from Soft Drummer** | The MIDI route is missing (step 3), or Soft Drummer isn't in Sound Module mode, or it listens to another channel than 10. In PedalBeat, Settings › MIDI shows "Last Received" only for MIDI *in*; to see what PedalBeat sends, put a MIDI monitor plugin between the two. |
| **PedalBeat and Soft Drummer both sound** | Mute Drum Sound is off (step 2.3). |
| **Drum sounds on bass notes** | PedalBeat's bass channel is on and Soft Drummer listens to all channels (step 2.2). |
| **Wrong sounds** (e.g. hi-hat plays a tom) | Soft Drummer's notes aren't General MIDI. Move the notes: a note mapper plugin between the two (StreamByter or Mozaic in Loopy Pro / AUM), or ask for a note map in PedalBeat's MIDI Out. |
| **Soft Drummer starts its own groove or fills** | It isn't in Sound Module mode: in its normal mode some notes are controls (Play G2 = 55, Fill C2 = 48, Fill + Play/Stop A2 = 57, Tap Tempo B♭2 = 58), and PedalBeat's high tom is 48 (C2) = Soft Drummer's Fill. |
| **Some instruments silent** | Soft Drummer's kit has no sound on that note (e.g. shaker 82, brush sweep 88, maracas 70). |
| **Timing feels late** | Both run in the same host buffer; a smaller buffer (host's audio settings) makes both tighter. |

## Sources

- [App Store: Soft Drummer](https://apps.apple.com/ca/app/soft-drummer/id1120957633) (MIDI Out, MIDI Sync, Sound
  Module; default control notes)
- [Loopy Pro Forum: Soft Drummer v4.0 goes AUv3](https://forum.loopypro.com/discussion/comment/1473418/) (Sound Module
  Mode in standalone and AUv3)
- [Audiobus Forum: Lumbeat apps, where is sound module input](https://forum.audiob.us/discussion/52828/lumbeat-apps-where-is-sound-module-input)
  (a report that Sound Module mode had been removed in older versions)
- [Loopy Pro Wiki: Setting Up and Using AUv3 Plugins](https://wiki.loopypro.com/Setting_Up_and_Using_AUv3_Plugins)
  (a plugin's MIDI sources, including a loaded AUv3)
- PedalBeat's notes: `Core/Drum.swift` (`gmNote`); MIDI Out: Settings › MIDI Out, `docs/loopy-pro.md`.
