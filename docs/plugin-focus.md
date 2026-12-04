# Focus: the plugin first, the app stays simple

Status: direction decided, nothing planned in detail yet.

## Why

Live players use a host: Logic, MainStage, Loopy Pro, AUM. PedalBeat runs there as a plugin, so a better plugin
helps in every one of them. Growing the standalone app into a live host would compete with Loopy Pro and AUM,
which already do that very well.

## The standalone app: keep it as it is

It is for practice, quick try-outs and a simple setup without a host:
- drums and bass with Bass Follow,
- plugins per channel (Drums, Percussion, Bass, Master),
- one interface input on the Side Chain, with monitoring.

The live-input idea is parked in [standalone-idea.md](standalone-idea.md).

## Plugin priorities

1. **Clean outputs per host.**
   - Logic for Mac loads AUv3 multi-out instruments only with 25 stereo outputs ("Multi-Output (25xStereo)").
     Tested: with three, Logic shows "Failed to load Audio Unit". So macOS keeps 25 (`hostOutputCount`).
   - iOS has PedalBeat's three stereo outputs (Main, Percussion, Bass), so AUM and Loopy Pro list no
     "Unused" outputs.
   - Then test the multi-outs once in each host.
   - Done in the code: 25 outputs on macOS, three on iOS (AU version 1.0.5). The test in each host is still open.
2. **Side Chain routing per host.**
   - Check once in each host how the guitar reaches Bass Follow, and write it down.
   - Loopy Pro is partly in [loopy-pro.md](loopy-pro.md); [logic.md](logic.md) has no guitar routing yet.
   - In the plugin: the "Bass Follow input" check (Bass tab) shows whether audio arrives and why not, and How to
     Connect has steps for Logic / MainStage, AUM, Loopy Pro and MIDI ([ui-ux.md](ui-ux.md), item 5). The
     steps lead with PedalBeat Drums FX on the guitar track; still to check in AUM and Loopy Pro.
3. **Live reliability.**
   - A project restores its song and kit.
   - Song changes are fast.
   - No dropouts at small buffer sizes.
   - Low CPU.
4. **Pedal and MIDI control.**
   - These mappings matter most on stage. Settings (gear at the top) with Learn is already there.
   - Extend it with what is actually needed live.
5. **MIDI out.**
   - PedalBeat already sends drum notes (channel 10) and MIDI Clock.
   - Check bass notes (channel 2, see [bass-guitar-plan.md](bass-guitar-plan.md)) in each host, so drums and
     bass can drive other instruments, e.g. the player's own bass synth.
   - Done in the code: Settings › MIDI Out sets the drum and bass channels (or Off), Mute Drum Sound and
     MIDI Clock Out. These are host parameters and are kept with the project. On a channel change, All Notes Off
     goes out on the old channel. The MIDI port is named "PedalBeat". The test in each host is still open.
   - Idea, not built: a **Percussion** channel under MIDI Out, default "Same as Drums" so nothing changes.
     Today the percussion goes out on the drum channel (shaker 82, tambourine 54, maracas 70, cowbell 56).
     - Why: the audio already has its own Percussion output. With its own MIDI channel, a shaker plugin or
       sample can play it without filtering note 82 in the host (easy in AUM, awkward in Logic), and an
       external drum plugin doesn't double the shaker.
     - Against: most drum instruments (GM kits, Superior Drummer, EZdrummer) expect everything on one channel,
       and it is one more setting.
     - Which notes: the same split as the audio outputs (`MixBus.forDrum`: tambourine, clap, shaker, maracas;
       since 01.12.2026 the clap is with the percussion and the cowbell with the drums). The Shaker Stack's lanes are sound layers, so one hit is still
       one note.
     - When: only after the multi-outs and MIDI out are tested in the hosts, and only if the split is missing
       there.

## UI / UX

What can be clearer and friendlier (live view, pedal hints, host window sizes, Bass Follow check …) is in
[ui-ux.md](ui-ux.md).

## Open

- **Order:** which of these comes first depends on the live setup (device, host, pedals).
- **iOS:** the app's audio input and the plugin on iOS still need a test on a real iPad.
