# The standalone app's mixer

Status: 02.12.2026, branch `feature/standalone-mixer`. Only in the standalone app (`App/`): the plug-in in a DAW,
AUM or Loopy Pro is unchanged and gives its three outputs (Main, Percussion, Bass) to the host's mixer.

**Opening it:** the **Audio Mixer** button in PedalBeat's song bar, next to Edit Song and Mix Song (icon only in
narrow windows), or **Audio Mixer** at the bottom of the app. It takes PedalBeat's place in the same window;
**Back** (or Esc) returns. PedalBeat's view stays loaded behind it.

**App and plug-in stay apart.** The mixer is the app's: it hosts any AU / AUv3 plugin, which a plug-in can't do
inside a DAW, AUM or Loopy Pro (there, other plugins go on PedalBeat's outputs in the host's mixer). The Audio Mixer
button shows only when the app hosts PedalBeat: the app says so over an `AUMessageChannel` ("com.pedalbeat.host",
`PedalBeatHostChannel`; it also works with the plug-in in a process of its own), and the button asks the app back
through the channel's `callHostBlock` to open the mixer. Effects of PedalBeat's own inside the plug-in (for hosts)
would be a separate step.

## Strips

The strips stand in groups: **PedalBeat**, **Inputs**, **Buses**, **Master**. Each strip has a colour bar on top
(PedalBeat orange, inputs teal, buses violet, Master white), its plugins and sends in a rack of the same height (so
all faders line up), pan, mute / solo and a fader with its level. Long explanations are behind the **?** next to
the title (and in Add Input).

| Strip | Plays | |
|---|---|---|
| **Drums**, **Percussion**, **Bass** | PedalBeat's outputs: the kit; tambourine, clap, shaker, maracas; the bass | plugins, sends, pan, mute, solo, fader |
| **Inputs** (Add › Input…, any number; the interface is chosen there or under Audio…, one for all inputs and the Side Chain) | an interface channel or pair: guitar, vocals, … | the same; the name's menu renames it, changes its channel, removes it |
| **Buses** (Add › Bus, any number) | what the strips send: Reverb (Apple's reverb), Delay (Apple's delay, its time in beats of the song's tempo) or Empty (your plugins) | plugins, pan, mute, fader; the name's menu renames it, sets the delay time (1/4, 1/8 dotted, 1/8, 1/4 triplet, 1/16, Free) or removes it |
| **Master** | everything | plugins, pan, mute, fader |

- **Plugins**: only the loaded ones show; **+ Plugin** adds one (up to 6 per strip, any AU / AUv3 effect). Tap a
  plugin to edit, bypass, replace or remove it. **×** on the row takes it off the strip. Adding or removing a
  plugin rewires the mixer while playback keeps running.
  On a Mac, Apple's effects load in the app, other plugins out of process. The list holds every effect and music
  effect (`aufx`, `aumf`) the system reports and updates when plugins are installed. On iOS the app needs the
  Inter-App Audio entitlement (`App/PedalBeat-iOS.entitlements`): without it iOS reports only Apple's audio units
  to a host.
- **Sends**: **+ Send** on a source strip picks a bus (or makes a new one); each send is a row with the bus's name
  and a bar for its level (after the fader: a muted strip sends nothing). **×** or the bus name removes the send.
  Removing a bus removes the sends to it. Adding or removing a send keeps playback running. A fresh mixer starts
  with two buses (Reverb, Delay at a dotted eighth) and sends from Drums (12 %) and Percussion (20 %) to Reverb.
- **Plugin area**: the rack is as high on every strip; the bar under it drags it smaller or bigger (90 pt up to
  what leaves the faders their room; double-tap: the default 196 pt). Kept across launches (`host.mixer.rackHeight`).
- **Solo** on a source strip leaves only the soloed strips heard; buses and Master stay (solo safe).
- **Fader**: 0.707 of the travel = 0 dB, the top = +6 dB, the bottom = off; double-tap for 0 dB. Pan and sends:
  drag the bar, double-tap for the middle / 25 %. The meters show each strip's level after its fader (−48…0 dB;
  green up to −12 dB, yellow to −3 dB, red above), only while the mixer is open.
- Everything is kept across launches: the strips, sends and settings (`host.mixer.v2`), the plugins with their
  settings (`host.inserts.v3`; the plugin list of earlier versions, `host.inserts.v2`, moves onto the same strips).
  An earlier version's Audio › Monitor switch becomes an input strip "Guitar".

## Split: single instruments on strips of their own

Above **Drums** and **Percussion** a **Split** button lists the instruments that can get a strip of their own: the
**kick** and the **snare** (with the side stick) from the drums, the **shaker**, **tambourine**, **clap** and
**maracas** from the percussion. Ticked, the instrument plays only on its strip (its own plugins, e.g. a compressor
on the kick, its sends, fader); the rest stays in the group's strip. Unticked, it goes back into the group (its strip
and plugins go). The button shows how many are split ("Split · 2").

PedalBeat has an output for each of them (`MixBus`: Main, Percussion, Bass, then Kick, Snare, Shaker, Tambourine,
Clap, Maracas; the first three keep their numbers). An instrument plays on its own output when that is on (the
"ownOutputs" parameter, bit per output), else on its group's (Percussion, when that is on), else on Main
(`MixBus.route`). The app sets the bits from the Split choices. In a DAW or AUM the same outputs are there (on a
Mac 25 outputs as before, on iOS nine); they stay silent unless their bit is set.

Tested in the iPad simulator (02.12.2026): kick and snare split, playing a beat: Kick ~0.4, Snare ~0.1 and the rest
of the kit ~0.2 on their strips (`MixBus.route` in RenderTest).

## The percussion group

PedalBeat's Percussion output carries the percussion layers' instruments: tambourine, clap, shaker, maracas
(`MixBus.forDrum`). Since 02.12.2026 the clap is there too (it was on Main) and the cowbell is on Main (it was on
Percussion). The app puts Percussion and Bass on their own outputs (`separateChannels`, the mixer's Own switches in
PedalBeat), so each strip gets only its part. In a DAW the split is the same when Percussion is on Own.

## How it is built (`App/HostMixer.swift`, `App/HostModel.swift`, `App/MixerView.swift`)

```
PedalBeat Main / Percussion / Bass ─┐
Interface ► splitter ► inputs ──────┴► sum ► plugins ► pan ► fader ─┬──────────────► Master sum ► plugins ► fader ► out
                    └► Side Chain ► PedalBeat (Bass Follow)          └ sends ► Bus sum ► plugins ► fader ┘  (any number)
```

- Each strip is three AVAudioMixerNodes (`StripNodes`): `sum` (its source, or the sends / strips into a return or
  Master; it also converts an interface's sample rate), the inserts, `input` (pan) and `output` (fader). A source
  strip's `output` fans out to Master and to each bus it sends to; each send is that connection's volume
  (`destination(forMixer:bus:)`), so faders, send levels, pans and mutes change without rebuilding the graph (adding
  or removing a send, a bus, a plugin or an input rewires the connections while the engine keeps running, so the
  song does not drop out).
- **Inputs**: AVAudioEngine's input node gives all the interface's channels at once, and a channel map applies to
  every connection, so it can't feed strips on different channels. `HostInputSplitter` (an AUAudioUnit registered in
  the app's process, like `PedalBeatHostUnit`) takes all channels and gives one stereo output per input strip (a
  mono channel on both sides, or a pair), and output 0 for Bass Follow's Side Chain (Audio… › Side Chain). The first
  output rendered in a cycle pulls the interface into the splitter's buffers; up to 16 input strips.
- The input node is only used when there is an input strip or a Side Chain (it asks for microphone access).
- **Delay time**: a timer reads PedalBeat's tempo four times a second and sets the Apple delays on every bus with a
  delay time (`followTempo`).

## Tested

- iPad simulator (02.12.2026): the strips, Apple's reverb and delay on the default buses, playing PedalBeat: Drums,
  the Reverb bus (from the Drums' send) and Master show levels; an input strip on the simulator's microphone runs
  through the splitter (no errors). Mac (02.12.2026): the Audio Mixer button in PedalBeat's song bar opens the
  mixer in the app's window (out-of-process plug-in, over the host channel).
- Not yet: a real interface with several inputs, plugins from other makers in the slots, the Side Chain together
  with input strips on a device.

`PEDALBEAT_OPEN_MIXER=1` (environment) opens the mixer after launch and starts PedalBeat; with
`PEDALBEAT_TEST_INPUT=1` it also adds an input strip on In 1, with `PEDALBEAT_TEST_SPLIT=1` it splits the kick and
the snare off.
