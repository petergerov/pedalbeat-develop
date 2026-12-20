# Pads (beta, 16.12.2026)

A held harmony under the guitar that follows the chords, so softly that the change can't be heard, even when it
comes a little late (the idea: docs/ideas.md 1 and 2). Setup › Bass & Pads › **Pads**: on/off, sound, level, Change
(Quick / Smooth). They play with the bass off too. Code:
`Core/Pad/PadSynth.swift`; demo and checks: `Tools/PadDemo`; RenderTest "Pads".

## What it plays

The harmony PedalBeat plays (`Sequencer.padHarmony`):

1. with Follow my guitar on: the chord applied to the bass, *sure* when the prediction is locked or it is the chord
   held by MIDI, else *heard*;
2. else the chord the song's bass line is written over at the note last played (the song charts, MIDI songs):
   *sure*;
3. else (a beat without chords) the song's root as a drone, no third.

It plays while the song plays (intro to ending), fades in over the sound's attack and out over 3.5 s after the stop;
the reverb rings on.

With the bass off and the pads on (20.12.2026) the song's bass line runs silently (`Sequencer.setGlobalBassEnabled(_:
silent:)`: no sound, no MIDI), so the pads keep the chords it is written over, and Follow my guitar follows while the
bass or the pads play (`DrumEngine.applyBassAndFollow`).

## Change: Quick or Smooth (20.12.2026)

`padChange` (AU "Pads Change"), from PedalJam: **Quick** (the default) takes every harmony at once, with its third, the
voices moving together in a crossfade of at most 0.3 s (the stagger a tenth). **Smooth** is the hidden change below.
Quick because the pads came in late against the bass with chords played on a MIDI keyboard: a heard chord waited its
hold-off, the third 1.1 s more, and the voices moved one by one over 1.4–3.2 s.

## Why the change isn't heard (Smooth)

- **Hold-off**: a *heard* chord is taken only after it has held for the sound's hold-off (0.35–0.6 s). A wrong guess
  of the detector never reaches the pads (PadDemo: a Dm heard for 0.25 s inside Am leaves no D or F). A *sure* one
  is taken at once.
- **Voice leading**: per voice slot (3–5) the new chord tone nearest to where that voice was; notes both chords
  share stay; the root voice stays near the sound's register.
- **Stagger**: the voices that move start one after another (0.35–0.8 s apart, a little random).
- **Morph**: a moving voice crossfades (equal power) into its new note over 1.4–3.2 s; the sampled strings glide a
  step of a tone or less (a finger sliding) and bow again for bigger steps.
- **The third last**: a heard chord starts with a sus2 colour (root, fifth, ninth); its third (major / minor) comes
  in 1.1 s later, or at once when the chord becomes sure.
- **Motion**: slow filter movement, detune drift, level flutter, and a reverb (8-line feedback delay network) per
  sound: the change disappears inside it.

## Sounds

| Sound | Made of | Register |
|---|---|---|
| Shimmer | saw / triangle / sine, octave shimmer, long tail | around G3 |
| Glass | mostly sine and triangle, clear | around E4 |
| Cloud | wide detune, flutter, dark | around D3 |
| Warm | soft analog saw pad | around C3 |
| Dark Drone | root and fifth only, never a third | around C2 |
| Strings | synthesized string section with vibrato | around C3 |
| Celli | the Cello Section bass kit (VSCO 2 CE, CC0), soft layer; long notes bowed again with a crossfade | around G2 |
| Contrabass | the Contrabass Arco bass kit (CC0), root, fifth, octave | around G1 |

Levels are evened out to about −25 dB RMS (PadDemo). Celli and Contrabass load their kit on their own
(`KitManager.selectPadKit`, a slot apart from the bass's); not installed yet, picking them downloads the kit.

## Parameters

`padOn` (default off), `padVolume` (0–1.5, default 0.7), `padSound` (`PadSound`), `padChange` (`PadChange`, Quick),
appended to `ParamAddress`; AU parameters "Pads (Beta)", "Pads Level", "Pads Sound", "Pads Change". The pads go into the main mix (no output of their own yet).

## Cost

PadDemo renders 22.5 s of a synthesized pad in about 0.7 s on an M-series Mac (about 3 % of a core); the sampled
ones less.

## Next

- Hear it with a guitar: is a late change unheard? Tune hold-off, morph and stagger per sound by ear.
- Follow the form: softer in the verse, wider in the chorus (Bass Follow knows the sections).
- A long press on the pedal to freeze the chord as a drone.
- An output of its own (`MixBus`), MIDI out of the voicing, a pad from the guitar itself (freeze).
- Free or Pro (beta: free, like Bass Follow).
