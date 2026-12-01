# Idea: play live with the PedalBeat app alone (without Loopy Pro)

Status: idea only, parked: the plugin comes first (see [plugin-focus.md](plugin-focus.md)). Written down so it
isn't forgotten.

## Goal

A solo or duo gig with one device and no host app: PedalBeat plays drums and bass (Bass Follow, MIDI pedal),
and the player's guitar, vocals and other instruments go through plugins in the same app. Today this setup
needs Loopy Pro (or AUM, MainStage, Gig Performer) with PedalBeat as a plugin.

## What the app already has

- Drums, percussion and bass with Bass Follow, controlled by a MIDI pedal.
- Plugins (AU / AUv3) on the Drums, Percussion, Bass and Master channels, with editors and bypass, kept across launches.
- Audio settings: output and input interface (macOS), one input channel or a stereo pair on the Side Chain
  for Bass Follow, monitoring, an input level.
- `PedalBeatHostUnit`: PedalBeat wrapped as an in-process effect, so AVAudioEngine lets audio into its Side Chain.

## What's missing

1. **Live inputs (2–4)**: guitar, mic, another instrument. For each input:
   - an interface channel (mono or stereo),
   - 2 plugin slots (amp sim, vocal chain, reverb …),
   - volume, pan and mute,
   - a switch for "Bass Follow listens to this input" (one at a time, replacing today's single Side Chain input).
2. **Low latency**: a buffer size setting (64 / 128 / 256 samples):
   - macOS: `kAudioDevicePropertyBufferFrameSize`,
   - iOS: `AVAudioSession.setPreferredIOBufferDuration`.

   Without it, playing guitar or singing through plugins isn't workable live.
3. **Live mixer view**: every channel (inputs plus Drums, Percussion, Bass and Master) on one screen, with meters
   and a limiter or clip protection on Master.
4. **Pedal control for inputs** (optional): mute and plugin bypass by MIDI, through the existing MIDI mappings.
5. **Later, maybe**: live presets per song (input plugins and levels recalled with the song).

## Technical notes

- **One input node:** AVAudioEngine has a single input node. Today its channel map picks the Side Chain's
  channel(s). For several inputs, the device channels need splitting into separate channel strips. Options:
  - a small in-process splitter AU (same approach as `PedalBeatHostUnit`), or
  - `AVAudioSinkNode` plus one `AVAudioSourceNode` per input, through a ring buffer. This adds a little latency.
- **No input into instruments:** AVAudioEngine refuses audio into an instrument node, which is why the wrapper
  exists. Any new routing into PedalBeat goes through the wrapper's Side Chain bus.
- **Out-of-process plugins on macOS:** they add some latency and CPU. Consider in-process loading for effects
  that support it.
- **Live reliability:** a plugin that hangs or an interface that drops out must not stop the drums.
  Interface fallback to System Default already exists.
- **iPad: PedalBeat in the app's process** (01.12.2026): on an iPad (iPadOS 27.2) the standalone app got "Couldn't
  load the PedalBeat audio unit (not registered)": the system didn't list the app's own plug-in to the app, while
  AUM found it. The iOS app now also builds PedalBeat itself (Core and Extension sources, ONNX Runtime) and, when
  the plug-in isn't listed (or fails three times out of process), registers `PedalBeatAudioUnit` for its own
  process (`AUAudioUnit.registerSubclass`, subtype `pdbi`, as Apple's AUv3 samples host their unit) and shows
  `AudioUnitViewController` directly. The resources stay in the embedded plug-in (`ResourceBundles`). Its
  imports and settings then live in the app's container, not the plug-in's (what AUM sees).
  `PEDALBEAT_IN_APP=1` in the environment forces this way (tested in the iPad simulator).
- **iOS:** the audio input is built but not yet tested on a device. Check the channel map on RemoteIO, the
  `.playAndRecord` session and Bluetooth routes first.

## App only: the plugin stays as it is

Everything here can live in the standalone app (`App/`) alone: the live inputs, their plugin slots, the mixer,
the buffer size and the channel splitter. The AU plugin needs no change, so nothing changes in Logic,
Loopy Pro or AUM.

The app talks to PedalBeat only through what the plugin already has:
- **Side Chain** (input bus 1): "Bass Follow listens to this input" only decides which input the app sends there.
- **Outputs**: Main, Percussion and Bass, which get the channel plugins.
- **MIDI and the plugin's own UI**, which the app embeds.

Limits:
- **Pedal control for inputs:** mute and bypass by MIDI need the app's own MIDI mappings. MIDI reaches the app
  before it is forwarded to PedalBeat, so this works without the plugin. But there would be two places to set
  pedals: PedalBeat's mappings in the plugin, and the inputs' mappings in the app.
- **Live presets per song:** the app has to know which song is playing. Without a plugin change, that only works
  if the app learns the song from outside. Otherwise the plugin needs a small addition that reports the current
  song (for example a read-only parameter).
- **UI:** the live mixer is a view of the app next to the embedded PedalBeat UI, not part of the plugin.

## Out of scope

- **Looping** (recording and repeating guitar parts): Loopy Pro's core feature. This would be a separate,
  larger project.
- **A full mixer** (sends, groups, scenes). For that, use MainStage, Gig Performer or AUM with PedalBeat as a plugin.

## Open questions

- **Main live device:** iPad or Mac?
- **Inputs needed live:** how many, and which instruments?
- **What Loopy Pro does today in the live setup:** only hosting and mixing, or looping too?
