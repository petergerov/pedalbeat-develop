# UI / UX: what can be clearer and friendlier

Status: 1, 2, 8 and 10 done in the code (`Extension/UI/LiveView.swift`), 9 in part (previous / next song, parts,
pedal hint). 1 and 2 are in Logic (Setup › "Live"), 8 not yet tested in a host. The rest is planned.

The plugin's window today stacks everything in one panel: the display, the song controls, the pedal, the
tempo, the mix row, the Bass section and the Percussion section. That suits setting up a song, but not the
stage, and it is cramped in the small plugin windows of AUM and Loopy Pro.

## For live

1. **Live view.** A stage view with only what matters while playing, large and high in contrast:
   - the song, its state, part, bar and beat, "NEXT" song, the chord Bass Follow hears,
   - the parts as large buttons,
   - the pedal, previous / next song, the tempo.

   Everything else (Bass, Percussion, Shaker Stack, mix, MIDI Settings) is in the Setup view. A Live / Setup
   switch at the top; the choice is kept with the project.
2. **The pedal says what the next press does.** Instead of "tap · hold · double", the actions for the current
   state, e.g. while playing "Tap Fill · Hold Next Part · 2× Outro", when stopped "Tap Start".
3. **Larger touch targets on iPad.** The part buttons are 34×24 pt, Apple's minimum is 44×44 pt. Many labels
   are 9–11 pt, unreadable from a metre away on stage.
4. **Setlist.** Today songs are stepped through in the song list. A setlist with its own order per gig would
   go with the live view (and a pedal for "next song").

## Setup and understanding

5. **Bass Follow check.** The hints are written for Logic ("tap PEDAL · Side Chain → Guitar track"). Better a
   small checklist "Bass Follow ready?": audio on the Side Chain ✓/✗, level, chord detected, and a short how-to
   per host (Logic, AUM, Loopy Pro). Goes with priority 2 in [plugin-focus.md](plugin-focus.md).
6. **Collapsible sections.** The Shaker Stack already collapses. The same for Bass and Percussion, with a
   summary when collapsed ("Bass: Song Line · Follow on"). Saves space in AUM / Loopy Pro.
7. **Help per section.** A small "?" on each section that explains just that, instead of one long help sheet.

## The plugin window in hosts

8. **View sizes for iOS hosts.** The plugin offers no `supportedViewConfigurations`. AUM and Loopy Pro ask for
   them and offer matching sizes, e.g. a compact view with only the display and the pedal. Without them every
   window gets the same squeezed layout. Most useful together with item 1.
   - Done: the plugin accepts every offered size from 400 × 180 up (and "any size"). Windows lower than
     440 pt show the Mini view: the display (song, state, beat, tempo, chord, parts), the pedal and, from 560 pt
     wide, previous / next song. Higher windows show Live or Setup as chosen.
   - Logic for Mac offers no sizes; its plugin window is resized by hand, and a low window shows the Mini view
     too.

## Smaller

9. **Accessibility.** VoiceOver labels are set almost only on the pedal; icon-only buttons (previous / next)
   need them too.
10. **State not by colour alone.** Fill, Outro and Pause differ mainly by colour (pink, yellow, accent). A
    symbol next to the state helps in bad stage light and with colour blindness.

## Order

1 and 2 first (most for live), then 8 (so the live view fits the AUM / Loopy Pro window), then 5 (goes with
the Side Chain docs). The rest step by step.
