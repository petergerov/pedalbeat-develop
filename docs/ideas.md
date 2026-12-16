# Ideas

Ideas for later, not plans.

**Decision (16.12.2026):** pads and strings are built into PedalBeat first, not as a plug-in of their own: the chord
detection is the heart of them and exists once, the question that matters (is a late change really unheard?) is
answered fastest there, and they make Pro worth more. A product of its own only if the pads carry and players
outside the drum users ask for them (ambient and worship players). A first version is in: docs/pads.md. Each one notes what PedalBeat already has that it could build on, and what is open.

## 1. Pads that follow the guitar (15.12.2026)

A pad under the guitar, but not a keyboard pad with a clear start and stop. It should be ethereal and modern, a
sound you can't tell where it begins and ends. It takes the chord you play, and the point is that you never hear the
change, even when it comes a little late.

- **The idea that makes it work:** a pad can afford to be late. The bass has to change at once, because a late bass
  note is heard as a wrong one. A pad that morphs from one chord into the next over a beat or two is heard as
  movement, not as a mistake. So the pad can wait for a surer chord (say half a second instead of a fifth) and
  makes fewer wrong changes than the bass would. This turns the biggest risk of a pad, a wrongly heard chord held
  for long, into its strength.
- **How the change hides:**
  - Notes that both chords share keep sounding. Only the notes that differ move, one voice after another, never
    all at once.
  - The moving voices crossfade slowly, or glide in pitch, under a constant motion: a slow filter, a drifting
    detune, a breathing level. The change disappears inside the motion that is there anyway.
  - Long tails: reverb and a shimmer (an octave up) carry the old chord into the new one.
  - Open voicings that fit more than one chord: fifths, sus2, sus4, add9. The third, which tells major from minor,
    comes in last and softly, and only when it is sure.
  - With a song chart or a learned progression (ChordMemory), the morph can start before the change, so it lands
    on time.
- **What it plays:** the chord heard, held while you play it, and on when you stop (as the bass does), fading at the
  end of the song. Its register stays away from the guitar's: wide and low below it, or high and airy above it.
- **Follows the song:** almost nothing in the verse, opening up in the chorus, alone in the breakdown, driven by the
  form Bass Follow already knows.
- **Sounds:** ambient and modern rather than retro, for example:
  - a shimmer;
  - a granular cloud;
  - a slow evolving texture;
  - a glassy, airy pad;
  - a dark drone.
  Synthesized in the app, so no sample rights are needed.
- **A variant from the guitar itself:** a pad made from what the guitar plays, frozen and stretched (a granular or
  spectral freeze) and pitched to the chord. It is the player's own sound, and has no rights question at all.
- **Pedal:** for example, a long press freezes the current chord as an endless drone, and the next press lets go.

**Builds on:**
- the chord stream from Bass Follow, including its confidence;
- ChordMemory and the song form with the song map;
- the song charts (1021 songs with chords and form);
- the autopilot through silence;
- the Side Chain input;
- the mixer.

**Open:**
- A fourth output bus (today: Main, Percussion, Bass), or a pad mixed into Main.
- CPU for a polyphonic synth with reverb in the Audio Unit on an iPhone.
- How late is still unheard: to try by ear, with a morph time per sound.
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
- **Flowing, not following strictly (the pad idea for strings):** besides the bass line, a mode in which the cello,
  or several celli, holds harmonies that flow into one another instead of changing hard on the chord:
  - Long bowed notes. A note both chords share stays under the bow.
  - The other voices move by step to the nearest note of the new chord, with a slight slide (portamento) or a new
    bow stroke that swells in.
  - The voices move one after another, not together, so there is no moment that sounds like "now the chord
    changes".
  - As with the pad, a change may come a little late and still go unheard: the bow simply goes on to the next
    note. The cello can therefore wait for a sure chord.
  - With the song chart or a learned progression, the voice can start moving before the change.
  This also answers the bowed attack below: in this mode a new note grows out of the last one instead of starting
  from silence.
- **Larger:** a small string section (cello, viola, violins) in place of a pad (idea 1), for the same chords.
  This is the "Strings Follow" version of both ideas.

**Builds on:**
- the bass kits with articulations and slides (`.pbkit`, docs/bass-kits.md);
- the bass line generator (`BassGenerator`) and the song's own bass lines;
- Bass Follow.

**Open:**
- Samples under CC0 or CC BY (docs/rights.md). To check: the Versilian Studios libraries (PedalBeat already uses
  some under CC0) and other open orchestral libraries, including their cello articulations and licenses.
- Bowed attacks need time. A cello changing chords Instantly could sound unnatural: start the bow early, let it
  change on the next beat, or use the flowing mode above.
- Samples for legato and portamento between notes are rarer than single notes. Pitch-shifting a held note may be
  enough, which would have to be tried by ear.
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
