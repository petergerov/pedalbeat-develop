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
