# UI / UX: what can be clearer and friendlier

Status: all ten done (9: Dynamic Type open) in the code (`Extension/UI/LiveView.swift`), 9 in part (previous / next song, parts,
pedal hint). 1 and 2 are in Logic (Setup › "Live"), 8 not yet tested in a host. The rest is planned.

The plugin's window today stacks everything in one panel: the display, the song controls, the pedal, the
tempo, the mix row, the Bass section and the Percussion section. That suits setting up a song, but not the
stage, and it is cramped in the small plugin windows of AUM and Loopy Pro.

## For live

1. **Live view.** A stage view with only what matters while playing, large and high in contrast:
   - the song, its state, part, bar and beat, "NEXT" song, the chord Bass Follow hears,
   - the parts as large buttons,
   - the pedal, previous / next song, the tempo,
   - Fill, Next Part, Outro and Accent as square buttons under the pedal (up to 120 pt; Setup's transport without
     Start/Stop and Pause, which the pedal does; 01.12.2026).

   Everything else (Bass, Percussion, Shaker Stack, mix, MIDI Settings) is in the Setup view. A Live / Setup
   switch at the top; the choice is kept with the project.
2. **The pedal says what the next press does.** Instead of "tap · hold · double", the actions for the current
   state, e.g. while playing "Tap Fill · Hold Next Part · 2× Outro", when stopped "Tap Start".
3. **Larger touch targets on iPad.** The part buttons are 34×24 pt, Apple's minimum is 44×44 pt. Many labels
   are 9–11 pt, unreadable from a metre away on stage.
   Done for Setup, Live and the song list (iOS only; the Mac stays compact): `Theme.touch` (44 pt) and
   `.touchTarget()` give small buttons and menus (the "?", fold, mute, Bass Line, Root, Learn, percussion kit,
   shaker sounds, search and filter) a 44 × 44 pt tap area without changing their look; part buttons
   44 × 36 pt; buttons and song rows at least 44 pt high; fixed 9–11 pt labels 2 pt larger (`Theme.small`).
   Checked in the iPad mini simulator. Not yet: the Mini view's parts (36 pt, to fit 180 pt high windows) and
   the Mix Song console.
4. **Setlist.** Today songs are stepped through in the song list. A setlist with its own order per gig would
   go with the live view (and a pedal for "next song").
   Done (`Core/Setlists.swift`, `Extension/UI/SetlistView.swift`):
   - **Setlist tab** in the song list (Beats · Songs · Setlist): a menu to pick a setlist (or None = the
     library order), New / Rename / Delete; the songs in order with number, title, artist or style and tempo,
     the one the gig is at lit. Tap plays a song; drag or the context menu (Move Up / Down) reorders; swipe or
     the context menu removes. "Add …" adds what plays now; in Beats and Songs a song's context menu has
     "Add to <setlist>".
   - An entry keeps what plays and its **tempo** (the tempo when added); a Songs-tab song keeps its own title,
     its artist, and with a .BBS beat its bass and percussion on top.
   - **Previous / Next Song** (buttons, Live, pedal, MIDI) go through the active setlist, each song at its tempo
     (unless Sync Tempo to Host is on). Off the setlist (a song chosen in Beats or Songs), the first step goes
     back to where the gig was. **Program Change** n picks setlist song n+1. Songs no longer in the library are
     skipped. This runs in the engine, so the pedal follows the setlist with the plugin window closed too.
   - **Live** shows the setlist song's own title and "SET 3/12"; Previous / Next show the neighbours' titles.
   - Setlists are saved next to the user library (`setlists.json`), shared by the app and every host;
     the active one is kept with the project (`pedalbeat.setlistID`), and a new instance starts with the
     one used last.

## Setup and understanding

5. **Bass Follow check.** The hints are written for Logic ("tap PEDAL · Side Chain → Guitar track"). Better a
   small checklist "Bass Follow ready?": audio on the Side Chain ✓/✗, level, chord detected, and a short how-to
   per host (Logic, AUM, Loopy Pro). Goes with priority 2 in [plugin-focus.md](plugin-focus.md).
   Done (`Extension/UI/FollowCheckView.swift`): with Bass Follow on, the Bass tab shows "Bass Follow input",
   refreshed four times a second, one line each with ✓ / ⚠ / ✗ / …:
   - **Running**: whether the host runs PedalBeat now (Logic runs an instrument only while its track is
     selected or playing; `secondsSinceRender`).
   - **Guitar audio**: from the Side Chain or this track (Drums FX); else why not: the host sends no audio,
     no Side Chain, Side Chain silent, or (Drums FX) the track is silent. With MIDI chords arriving it only
     says that Bass Follow works without it.
   - **Level** in dB: very quiet (< −40 dB) or clipping get a warning.
   - **Hears Am**: the chord heard now, before it reaches the bass, from the guitar or MIDI.
   - **How to Connect**: steps for Logic / MainStage, AUM, Loopy Pro and MIDI (Drums FX on the guitar track
     is the way that works in every host).
   The display's hint no longer says "tap PEDAL · Side Chain → Guitar track" (Logic only) but what is missing.
6. **Collapsible sections.** The Shaker Stack already collapses. The same for Bass and Percussion, with a
   summary when collapsed ("Bass: Song Line · Follow on"). Saves space in AUM / Loopy Pro.
   Done differently: Bass and Percussion are tabs now, each with a summary line that is always shown (below).
7. **Help per section.** A small "?" on each section that explains just that, instead of one long help sheet.
   Done (see below).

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
   Done. Checked by reading the Mac accessibility tree of Setup (Drums, Bass) and Live in an offscreen window:
   every control has a name, apart from the scroll bars' own arrows (system).
   - **The pedal** answers VoiceOver now: it only had a drag gesture. Activate = tap; "Next Part" and "Outro"
     as actions; the hint says what the next press does.
   - **Song rows** (Beats, Songs, Setlist) are one element each, a button with title, signature or artist,
     tempo and "with bass" / percussion, selected when chosen, with an explicit action.
   - Names for icon-only buttons (song list filters, kit remove, song editor parts, mixer mute and output),
     the switches (Random fill order, Bass, Bass Follow, Predict chords, Percussion, Auto percussion, each
     instrument), sliders with their value ("Swing 0 %", shaker level and pan), the search field, the song
     list's tabs.
   - Menus are one element with the choice as value ("Studio", "Electric Jazz Bass", "Auto"); on the Mac
     VoiceOver reads it with the help text, which names the menu.
   - **Beat dots** read as "Beat 2 of 4" (`BeatDots`, one view for Setup, Live and Mini); meters as "Output
     level −12 dB"; the tempo as "Tempo 120 BPM" (double-tap to type one).
   - **Mixer faders** are adjustable ("Kick level +0.0 dB", swipe up / down).
   - Transport buttons have short names ("Fill") with the explanation as hint.
   Open: Dynamic Type (fixed font sizes) and a test with VoiceOver on an iPad.
10. **State not by colour alone.** Fill, Outro and Pause differ mainly by colour (pink, yellow, accent). A
    symbol next to the state helps in bad stage light and with colour blindness.

## Setup: structured instead of many controls on one screen

Today Setup shows the big pedal, five transport buttons, the mix row (sound sliders next to one-time host
switches), and long Bass and Percussion rows, each laid out differently.

Plan: a slim top bar, tabs below, one-time settings in their own place.

- **Top bar** (always visible): Live on the left, Settings (gear) and Help on the right; below, the display
  (song, state, beat, parts, BPM) and a small transport. The big pedal only in Live.
- **Song bar** (always visible, under the display): Edit Song, Mix Song and the tempo. The song matters for
  everything, so it is not a tab.
- **Tabs**: Drums · Bass · Percussion (the song list stays a sidebar on macOS, a tab on iPad / narrow windows).
  The last open tab is kept with the project.
- **Each control goes where it acts:**

  | Control | Acts on | Goes to |
  |---|---|---|
  | Volume | the whole mix (master) | top bar, next to BPM |
  | Swing, Humanize | drums and percussion | Drums |
  | Random fills | the order of the drum fills | Drums |
  | Edit Song, Mix Song, tempo (Tap, Song tempo) | the song | song bar (always visible) |
  | Kit | the drum sound | Drums |
  | Level, instrument, Bass Line, Bass Follow, Predict | the bass | Bass |
  | On/off, level, instruments, kit, Auto, Shaker Stack, import | percussion | Percussion |
  | Sync Tempo to Host, Start / Stop with Host, MIDI Clock Out, MIDI Out, pedal mappings (Learn) | host and MIDI | Settings |

- **Same layout everywhere**: cards with a title and "?" (item 7), label left and value right on sliders, switches
  stacked, at most two cards side by side.
- Note: Swing doesn't act on the bass today (`emitBass` plays it straight). Open whether it should.

Done so far:
- **Settings** (gear, top right of Setup and Live) with its own Host section (Sync Tempo to Host, Start / Stop
  with Host), then Pedal & MIDI Control (Learn), Devices and MIDI Out (with MIDI Clock Out). These switches and
  the small "MIDI Settings" and "Help" links are gone from the row at the bottom.
- **Help** as a labelled button next to Settings.
- Setup's top row: Live on the left, Settings and Help on the right; the song row below the display keeps
  previous / next, Edit Song, Mix Song and the kit.

- **Song bar** under the display, always visible: previous / next song, Edit Song, Mix Song (icons only in narrow
  windows), and the tempo in one row (−, BPM, +, TAP, back to the song's tempo).
- **Top rows larger** (Live / Setup, Settings, Help, the song bar, the tempo): 42 pt high. Labels shorten as the
  window narrows ("Edit Song" → "Edit" → icon; Settings / Help → icons), and below ~500 pt the tempo moves to its
  own row.
- **Tempo typed in**: click the BPM number (Setup and Live), type, Return; Esc cancels. With Sync Tempo to Host
  on it only shows the host's tempo.
- **Tabs** (`Extension/UI/SetupView.swift`): Drums (cards Kit, Fills with Random order, Feel with Swing and
  Humanize; their explanations only behind the "?"), Bass, Percussion. The open tab is kept with the project
  ("pedalbeat.setupTab" in the AU state).
- **Narrow windows (< 720 pt, an iPhone)** (15.12.2026): the beats and songs open over Setup from the left with the
  top bar's sidebar button, as the column beside it does on a wider screen (no Songs tab any more); choosing a song
  or a tap beside the list closes it. The display's FOLLOW row drops its input hint before the chord and the
  guitar level; the app's bottom bar shows its buttons as icons.
- **Usability on iPhone and iPad** (15.12.2026): a tap on the song's title (display, Live) opens the beats and songs
  (from the left on narrow windows and in Live, the column on wider ones). Previous / next go through the Songs list
  for a song from there (Live shows its neighbours, nothing instead of "—" at either end). On an iPhone the row under
  the display holds previous / next and the tempo (the song's own tempo on a long press of the number), Edit Song is
  a pencil beside the pin. The section strip shows the section playing and the next one when the sections would be
  narrower than 22 pt. In PedalBeat's own app the input check says "No guitar input: Audio… at the bottom", not
  a host's Side Chain. Descriptions sit behind a "?" (Import and Export, the Songs tab).
- **iPhone Setup as one page** (21.12.2026): under the top bar the display, the transport, the tabs and the cards
  scroll together (the display and the transport stood fixed and left the cards the lower third of the screen). The
  display shows the state as its symbol alone, so the song's name has the room. The Percussion header takes two rows
  when one doesn't fit (Auto, the kit and the imports below): it needed ~440 pt and made the page wider than the
  screen. No "Drums" title over the Drums tab (the tab names it); Kit & Fills without the "Kit" and "Fills" labels
  ("Random fills"); the Bass summary leaves out the bass's name while its menu is beside it.
- **The Songs tab with bb content** (15.12.2026): imported bb versions are found by artist and title; bb and MIDI
  songs that aren't among the song charts get a row of their own; the bb Songs pack's song index lists the other
  songs (≈) with the bb beat that fits (a song chart without one gets its bb beat too).
- **Columns instead of tabs when there is room** (01.12.2026; 14.12.2026): Drums, Bass and Percussion side by side
  (`SetupColumns`, scrolling if taller than the window) once the window is wide enough for the three (1010 pt: the
  Percussion header needs about 440), else the tabs. Chosen by the width alone: the `ViewThatFits` that picked among
  sections one under the other, columns and tabs until 14.12.2026 measured all three again on every change inside
  them (a level, a chord), and with Bass Follow on that kept the main thread busy and froze the app (TestFlight
  1.0.0 (7) on a Mac: 96 % CPU, 2.8 GB). Narrow windows (Songs is a tab there) always use tabs. Live is unchanged.
- **Synthesized drum kits off** (01.12.2026, `Kits.offered`): not in the kit menu while a sampled drum kit is
  there; a project or new PedalBeat on a synthesized kit plays Studio Acoustic (else the first sampled drum kit).
  They stay as the fallback for drums a sampled kit lacks, and on iOS until a kit is imported.
- **Sampled bass kits** (01.12.2026, `docs/bass-kits.md`): the bass sound menu lists *Sampled* (Electric Bass, the
  default; Electric Jazz Bass; Upright Bass; Acoustic Bass Guitar) before *Synthesized*.
- **Bass off by default** (01.12.2026): the "Bass" parameter starts at 0, each player turns it on. Turning a section
  on opens it (Bass unfolds its controls; Percussion shows them anyway when on).
- **Transport** below the display: Start/Stop, Pause, Fill, Next Part, Outro, Accent as square buttons that grow
  with the window (up to 84 pt). Previous / next song are in the song bar, as they pick the song. The big pedal is
  only in Live and Mini now.
- **"?" per card** (item 7): Kit, Fills, Feel, Bass and Percussion each have a "?" next to the title that opens a
  short help for that card (the Shaker row keeps its own). Help (top right) stays the overview.
- **Volume** (master) in the top bar, next to Settings.
- The Kit moved from Song to Drums (it is the drum sound).

- **Summary line** under the Bass and Percussion titles, always visible: what plays with the selected song, with
  a light that is lit while it plays. Bass: "Song bass line · Electric Jazz Bass · 80% · Follows your chords",
  "Muted (MIDI only)", "This song has no bass line", "Off: drums only …". Percussion: "Shaker + Tambourine
  (Auto) · Drum Kit · 100%", or what to do when there is none (import, Auto).

Next: Dynamic Type; a VoiceOver test on the iPad.

## Order

1 and 2 first (most for live), then 8 (so the live view fits the AUM / Loopy Pro window), then 5 (goes with
the Side Chain docs). The rest step by step.
