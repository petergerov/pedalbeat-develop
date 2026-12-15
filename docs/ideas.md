# Ideas

Ideas for later, not plans. Each one notes what PedalBeat already has that it could build on, and what is open.

## 1. Pads that follow the guitar (15.12.2026)

A sustained pad under the guitar that takes the chord you play, like the bass does with Bass Follow.

- **What it plays:** the chord heard, held while you play it, and changing with it. It plays on when you stop, as the
  bass does, and fades at the end of the song.
- **Voicing:** close voicings with smooth voice leading from chord to chord. The pad sits away from the guitar's
  register: low and wide below it, or high and airy above it. Each sound could have its own setting.
- **Follows the song:** soft in the verse, wider and louder in the chorus, out in the breakdown, driven by the form
  Bass Follow already knows. With a song chart it changes on the beat the next chord comes, not after it is heard.
- **Sounds:** warm analog, shimmer or ambient for ambient players, organ, string pad. They could be synthesized in the
  app, which avoids sample rights entirely.
- **Pedal:** for example, a long press freezes the current chord as an endless drone, and the next press lets go.
- **Risk:** a pad shows a wrongly heard chord far more than a bass does, because it holds the full chord. Possible
  answers:
  - With low confidence, play only the root and fifth, or the root alone.
  - Let a new chord fade in instead of cutting in hard.
  - Prefer the song chart's chord when it and the heard chord disagree.

**Builds on:**
- the chord stream from Bass Follow: Instant, ChordMemory, and the song form with the song map;
- the song charts (1021 songs with chords and form);
- the autopilot through silence;
- the mixer.

**Open:**
- A fourth output bus (today: Main, Percussion, Bass), or a pad mixed into Main.
- CPU for a polyphonic synth in the Audio Unit on an iPhone.
- Free or Pro.

## 2. Cello (strings) playing the bass line by itself (15.12.2026)

A cello as another bass instrument: it plays the bass line PedalBeat already generates or follows, in the cello's
register.

- **Articulations by groove:**
  - bowed, long notes for ballads and slow songs;
  - pizzicato for upbeat, light grooves;
  - spiccato or short bows for driving parts.
- **As the bass, or with it:** in place of the bass guitar, as for an acoustic or chamber sound. Or on top of the
  bass, with long bowed roots in the chorus and silence in the verse.
- **Follows the guitar:** Bass Follow's chords as with the bass, and the song form for where it plays.
- **Larger:** a small string section (cello, viola, violins) in place of a pad (idea 1), for the same chords.
  This is the "Strings Follow" version of both ideas.

**Builds on:**
- the bass kits with articulations and slides (`.pbkit`, docs/bass-kits.md);
- the bass line generator (`BassGenerator`) and the song's own bass lines;
- Bass Follow.

**Open:**
- Samples under CC0 or CC BY (docs/rights.md). To check: the Versilian Studios libraries (PedalBeat already uses
  some under CC0) and other open orchestral libraries, including their cello articulations and licenses.
- Bowed attacks need time. A cello changing chords Instantly could sound unnatural: start the bow early, or let it
  change on the next beat.
- The range: the cello's low C is above a bass guitar's low E, so some bass lines need to move up an octave.

## 3. Pads to tap and an audio trigger, in the spirit of Tapko (15.12.2026)

Inspiration only: Tapko (a drum sampler with pads, AUv3, multi-out) and Tapko Stomp (an AUv3 audio trigger that
plays samples when a live source is hit, for AUM, Loopy Pro and Cubasis). Both are iOS plug-ins for live players,
the same corner PedalBeat sits in. The ideas below are PedalBeat's own take, not a copy of either.

- **Hit the guitar, play the drums (audio trigger):** PedalBeat already listens to the guitar on the Side Chain.
  It could also hear a percussive hit:
  - a knock on the body, a slap on the strings, or a stomp on a stomp box or a miked floor board;
  - the hit plays a voice of the current kit, for example a body knock as the kick and a slap as the snare.
  That is how percussive fingerstyle players work, and the groove and fills come on top.
- **The guitar as the footswitch:** the same detection used as the pedal. Two knocks on the body = a fill, a slap =
  the next part, so PedalBeat can be led without any MIDI pedal.
- **Pads on screen:** a grid in Live for one-shots that the song doesn't play by itself:
  - the kit's own voices, such as a crash, a choke or a clap;
  - a count-in, effects, or your own short samples (a shout, a riser).
  They would be quantized to the beat if you like, and each pad could also be triggered over MIDI.
- **Risk:** strumming and a knock overlap. A trigger must not fire on a hard strum. It could tell the two apart by
  sound: a knock is a low, short thump without a pitch, and Basic Pitch already says whether a sound has notes. It
  would need a sensitivity setting and a check view like the Bass Follow input check.

**Builds on:**
- the Side Chain input and its level meter;
- Basic Pitch (pitched or not);
- the sampled kits and the Kit Editor;
- the pedal actions (tap, hold, double tap);
- MIDI in;
- the Live view.

**Open:**
- Latency: a trigger must sound within a few milliseconds, sooner than chord detection needs.
- An own sample import for the pads (formats, size, rights stay with the user).
- Whether the pads are a part of PedalBeat or a small companion plug-in.
