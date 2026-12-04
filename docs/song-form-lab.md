# Song form & Bass Follow lab notes (Dec 2026)

What was tried to make Bass Follow know *where in the song* the player is, what worked, what did not, and why.
Numbers come from `Tools/SongFollowEval` (6 songs, 20 min) and `Tools/ug-forms` (130 songs checked against
Ultimate Guitar chord sheets). Related: [`bass-ahead.md`](bass-ahead.md) §5b, [`bass-follow.md`](bass-follow.md) §7.7.

## 1. Plays on — the bass keeps going when the guitar stops ✅

**Goal:** stop playing the guitar mid-verse → the bass finishes the verse, then plays the part again.

| What | Result |
|---|---|
| `ChordPredictor.locked`: a sure reading stays sure through silence; the bass changes on the chart's beats by itself | works — the core of it |
| Lock also when two readings tie but agree on the next 2 bars (Verse 1 = Verse 2 have the same chords, so the margin stays small) | works — without it identical repeats never lock |
| Part played again at its end, drums' clock (bars since the pedal started the part), Next Part jumps to that part's next section | works **only with the pedal** (see below) |

Measured with `--pedal --gaps=8` (Next Part pressed like a player, guitar silent 8 bars in every second section):

| | Bass right | while silent | Sure | Latency |
|---|---:|---:|---:|---:|
| Before | 57.7 % | 36.4 % | 39.1 % | 0.70 s |
| After | **80.0 %** | **78.3 %** | **81.5 %** | **0.25 s** |

Silent stretches 94–99 % right in 5 of 6 songs; Let It Grow stays bad (29 %) because its chart does not fit the
song (74 % chart≠). Plain run (no pedal, no gaps): 76.1 → 78.4 %.

### What failed first, and why

| Tried | Result | Why |
|---|---|---|
| Part rules (play part again, drums' clock) always on | plain run fell 76.1 → **71.6 %** | Without the pedal the drums stay in part 1 while the song moves on: "part 1 again" pulled the bass back to the first verse. Fix: only after the pedal started a part in this song (`pedalSteers`). |
| Drums' clock from the first silent beat | bass jumped back during short rests | A rest in the playing is not a stop. Fix: only after a whole bar of silence. |
| Autopilot with the detector as it was | silent stretches only 59 % right | The detector **held its last chord through silence**; that old chord reached the follower, contradicted the chart and unlocked the autopilot. Fix: no chord passed on while the input is silent; after a bar of silence `ChordDetector.forgetChord()`, so playing again is heard afresh. This fix alone: 59 → 78 %. |

## 2. Song position in the display ✅

`Extension/UI/SongPositionView.swift`, under PARTS (Setup and Live): section + bar (VERSE 2 · bar 3/8),
Listening / Locked / Plays on, next change, the whole song as a timeline (width = length, playhead), the section's
chords bar by bar in the key played. Replaced the song map at the bottom of the Bass section.

## 3. Section recognition (Verse / Chorus …) from the MIDI

Sections are named from chord phrases (`MIDISongSplitter.namedSongForm`): the song is cut into phrases, phrases
with ≥ 75 % the same chords are one *kind*, the first repeated kind is Verse, the next Chorus, a kind played once
Bridge / Instrumental.

### Hotel California — fixed ✅

Was: `Verse 1(4) Chorus(16) Part 1(4) Verse 2(4) Bridge(8) …` — wrong everywhere.

**Why:** phrases were cut at the drums' groove changes. Hotel California's drums change to a 4-bar groove *inside*
the 8-bar verse, so every phrase was shifted by 4 bars and verse and chorus chords got mixed.

Now: `Chorus 1 · Verse 3 · Verse 4 · Chorus 2 · Verse 5 · Verse 6 · Solo (5 rounds)` — matches the record and the
Ultimate Guitar sheet (Intro, Verse 1–2 are before the drums' groove, i.e. in the drum intro).

What made it work:

| Change | Why |
|---|---|
| Phrase **grid** through the whole song (each phase tried), besides the drums' cuts | phrases do not always start where the drums change |
| Grid used only when the drums' cuts fail, or the grid explains ≥ 10 % more of the song, with ≥ 85 % covered and ≤ 3 kinds | a grid at *some* phase finds repeats in almost any song; unrestricted it made most songs worse (see 3b) |
| Beat-level similarity (not whole bars) on the grid | Verse 5 has passing chords (Bm D, A E): bar-equal said "different", beats are 81 % alike |
| The song read from its first chord, also before the groove starts | Verse comes before Chorus there; numbers are the song's (first verse in the chart is "Verse 3") |
| Trailing rounds of one kind beyond the usual run → **Solo** (grid only) | Hotel California ends with the verse chords 5× |
| 8-bar phrases stay separate sections on the grid | Verse 3 and Verse 4 as on the sheet |
| Short leading piece → Intro (not "Verse 1" of 1 bar); Intro not numbered | cosmetics |

### 3b. What did not work, and why ❌

| Tried | Result (vs. before) | Why |
|---|---|---|
| Grid for every song, best phase by coverage | many songs worse: verses cut in 8-bar pieces, extra "Part 1…6" | Coverage rewards more, smaller kinds. Hence the strict conditions above. |
| Merge a kind that always comes right after another (chorus + tag) | sheet agreement unchanged (0.59), fewer songs ≥ 0.8 (14 → 10) | It also glued real sections together. Taken out. |
| Chorus = the kind that ends the song | 0.386 → 0.352 | many songs end on a verse/outro in the MIDI |
| Chorus = the kind with more bars / more sections / shorter sections | 0.300 / 0.368 / 0.384 | none beats "first repeated kind = Verse" |
| Same chords over another drum groove = another kind | 0.59 → 0.58 | see 3c: groove changes are not where verse/chorus change in these MIDIs |

### 3c. What the Ultimate Guitar check showed

`Tools/ug-forms/ugforms.py` loads, for each song, the most-voted chord sheet that marks its sections, and compares:

- `compare`: the order of kinds (Verse, Chorus, other) — 96 songs: **0.59** agreement, old and new alike.
- `label`: each of our sections labelled by the sheet section whose chords it plays (any key) — only ~25 % of
  bars can be labelled at all.

Why the numbers cannot go much higher with chords alone:

1. **34 % of the songs (23 of 67) play the same chords in verse and chorus.** The sheets tell them apart by the
   lyrics. No chord-based reading can; the drums did not help either.
2. **The MIDI harmony is busier than the sheets.** Talking in Your Sleep: sheet `Dm Gm C`, MIDI
   `C Dm A D E G Gm Bb F…` (keyboard voicings, passing chords). Phrases then match less often.
3. **Sheets differ in what a "verse" is** (Hotel California: one "Verse" = two lyric verses).

So: the *position* (which bar of which phrase) is what Bass Follow needs and is good; the *names* are a best effort.

### Not done, on purpose

- Using Ultimate Guitar sheets in the app or the song pack: they are their users' work (rights, terms of use).
  The check tool is a developer tool only; its cache is in `build/ug-cache` (not in git).

## 4. Next ideas

| Idea | Why it might help |
|---|---|
| Simplify the MIDI harmony per bar (main chord of the bar, triads only) before reading phrases | closer to what players play and to the sheets (point 2) |
| Let the player name / correct sections (tap "this is the chorus") and keep it per song | solves point 1 for the songs that matter to the player |
| Read the vocal track (melody/lyrics events, if the MIDI has them) | lyrics repeat in the chorus, not in the verse — the one signal that separates same-chord verse/chorus |
| Learn the song while playing (Phase D in `bass-ahead.md`) | real playing instead of the MIDI's arrangement |

## 5. Tools

```
# Bass Follow on 6 songs, with pedal and 8-bar silences
./build/songfolloweval --config=full --songs=6 --pedal --gaps=8

# Section forms of MIDIs, then against Ultimate Guitar
swiftc -O -import-objc-header Core/PedalBeat-Bridging-Header.h -I Core -I ThirdParty/onnxruntime/include \
  Core/*.swift Core/*/*.swift Tools/ug-forms/FormDump/main.swift build/songpack-tool/SolititoORT.o \
  -L ThirdParty/onnxruntime/lib -lonnxruntime -lc++ -Xlinker -rpath -Xlinker $PWD/ThirdParty/onnxruntime/lib \
  -o build/formsplit
./build/formsplit ../pedalbeat-data/midi-songs/midis/*.mid > build/forms.tsv
python3 Tools/ug-forms/ugforms.py fetch build/forms.tsv      # slow: 1.5 s between requests, cached
python3 Tools/ug-forms/ugforms.py compare build/forms.tsv [build/other.tsv]
python3 Tools/ug-forms/ugforms.py label build/forms.tsv [build/other.tsv]

# Why a song is read as it is
MIDISPLIT_DEBUG=1 ./build/formsplit path/to/song.mid
```
