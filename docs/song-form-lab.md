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
| Grid phrases **cut again where the drums change part**, both pieces keep the phrase's name (the display shows them as one) | without it the pedal pointed at the wrong section: Talking in Your Sleep fell 87 → 72 % with pedal + gaps (silence 99 → 62 %) because a 16-bar phrase had the drums' part change 2 bars in |

### 3a. Lyrics name the chorus ✅

12 % of the MIDIs (131 of 1092) carry lyric events. A chorus's words come back, a verse's do not: the kind whose
pieces share the most words with other pieces (Jaccard ≥ 0.5 on average) is the Chorus, the first other repeated
kind the Verse. The phrases themselves (where sections start and end) stay as the chords say.

Measured on the 93 lyric MIDIs with a sheet: bars named as the sheet **36.7 → 42.3 %**, songs with ≥ 0.8 kind
agreement 16 → 19 (order agreement unchanged at 0.62). The largest gain of all the experiments.

### 3b. What did not work, and why ❌

| Tried | Result (vs. before) | Why |
|---|---|---|
| Grid for every song, best phase by coverage | many songs worse: verses cut in 8-bar pieces, extra "Part 1…6" | Coverage rewards more, smaller kinds. Hence the strict conditions above. |
| Merge a kind that always comes right after another (chorus + tag) | sheet agreement unchanged (0.59), fewer songs ≥ 0.8 (14 → 10) | It also glued real sections together. Taken out. |
| Chorus = the kind that ends the song | 0.386 → 0.352 | many songs end on a verse/outro in the MIDI |
| Chorus = the kind with more bars / more sections / shorter sections | 0.300 / 0.368 / 0.384 | none beats "first repeated kind = Verse" |
| Same chords over another drum groove = another kind | 0.59 → 0.58 | see 3c: groove changes are not where verse/chorus change in these MIDIs |
| **Main chord per bar** (triads, passing chords gone) before reading phrases — everywhere / only on the grid | order 0.58 / 0.60, ≥ 0.8: 11 / 12 (was 14), labels 0.418 / 0.389 (was 0.402); Hotel California wrong again | noise both ways. The busy MIDI harmony is not what separates verse from chorus; same-chord verse/chorus stay the same after simplifying, and coarser bars let the drums' cuts "explain" songs they cut wrong |
| **Melody** (track named Vocal / Voice / Melody / Lead, 37 % of the MIDIs): same chords but other notes sung = another kind. Per beat | order 0.59 → 0.56 | a verse sung with other words has another rhythm: verses split into many kinds |
| Melody as the notes sung per phrase (pitch-class profile, cosine 0.6–0.9) | best at 0.7: order 0.59 (same), ≥ 0.8: 14 → 18, but 5 songs better and 4 worse of 10 changed | too few songs change to tell; not taken |
| Lyrics also **splitting** a kind (the pieces whose words come back become the chorus) | ≥ 0.8: 16 → 18, labels 0.367 → 0.384, but 26 better / 26 worse | where the chords already had verse and chorus, the split made a third kind and the old chorus became "Part" |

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

### 3c2. An existing AI model: All-In-One (allin1) ❌ for names

[mir-aidj/all-in-one](https://github.com/mir-aidj/all-in-one) (MIT, trained on the Harmonix Set, MIT) labels audio
as intro / verse / chorus / bridge / inst / solo / outro. Run offline on our MIDIs rendered to audio (FluidSynth
with the macOS GM sounds, `all-in-one-mps` in a Python 3.12 venv under `build/allin1`, ~15 s a song):

| Song | allin1 | Truth |
|---|---|---|
| Hotel California | intro ×5, inst, solo, inst … outro — no verse, no chorus | Intro, Verse ×2, Chorus, Verse ×2, Chorus, Verse ×2, Solo |
| Rolling in the Deep | intro, chorus, inst, solo ×3, break, solo ×3 — no verse | Verse, Pre-Chorus, Chorus ×3 … |
| Rolling in the Deep, melody played by GM "Voice Oohs" (melody found by the lyric syllables) | the same | |

**Why:** the model tells verse from chorus mostly by the *singing* in a record. A MIDI rendering has no voice —
the melody is an instrument, so the model hears an instrumental: inst / solo. Its section *boundaries* are good
(Hotel California: every 8 bars), but those we already have from the chords.

So no existing model names sections of MIDI songs; the symbolic research models only find boundaries
([arXiv 2509.16566](https://arxiv.org/abs/2509.16566), F1 0.77, no names).

### 3c3. Our own section-kind model (Core ML) ✅

The rules cut the song into phrases and group equal ones (kinds); a model then says for **each kind on its own**
whether it is Verse, Chorus or something else. The same Swift code computes the inputs in training and in the app
(`Analysis.kindFeatures`, 22 values: where and how often a kind comes, drums and band density and loudness against
the whole song, melody height and density, words coming back, chords, groove). The model is a small gradient-boosted
tree ensemble (146 KB) in Core ML: `Core/Resources/SectionKind.mlmodel`, loaded by `SectionKindModel`; Xcode
compiles it into the app and the plug-in, the tools use `build/SectionKind.mlmodelc` (`build-songpack.sh` compiles
it). It names sections at import and when the song pack is built; without it the rules name them
(`PEDALBEAT_NO_KIND_MODEL=1` or `FORM_RULES=1` to compare).

**Labels.** Each song's phrases aligned to its most voted Ultimate Guitar sheet, section by section in order, in the
best key (`ugforms.align_labels`). What made the labels usable:

| Change | Why |
|---|---|
| Section to section, a sheet section may take several of ours | sheets write repeats once ("Verse" for two verses, a solo once for five rounds) |
| A sung phrase (melody notes in half its bars) is not the sheet's intro/instrumental, an unsung one not its verse/chorus | intro, verse and instrumental often share a riff (Summer of 69: D A everywhere) |
| Skipping a sheet section costs a little | among equally good readings, follow the sheet in order |
| A round may match inside a longer one | the sheet writes a chorus out with its variations |
| The melody found by the lyric syllables (karaoke files), else a track named Vocal/Melody/Lead | type-0 MIDIs have no track names |

**Results** (5-fold by song — the songs tested were not trained on; 456 songs, 40 454 bars named as the sheet):

| Naming | Bars as the sheet |
|---|---:|
| Rules (first repeated kind = Verse, next = Chorus, lyrics pick the chorus, the rest Part/Bridge/Instrumental) | 38.0 % |
| Everything "Verse" | 47.1 % |
| **Model, each kind on its own** | **54.3 %** |
| Best possible with these phrases (each kind its own majority) | 89.9 % |

**Retrained with all sheets** (1334 songs labelled from 1092 midi-songs + 2997 Lakh MIDIs; 4072 sheets fetched,
2203 with section marks, 220 not on Ultimate Guitar): 5-fold by song over 1252 songs / 107 575 bars — rules
35.3 %, **model 50.7 %**, best possible with these phrases 91.2 %. Bigger models (300–500 trees, deeper, random
forest, histogram boosting) all 49–51 %: the inputs, not the model, set the limit now. Named each kind on its own,
21 % of the songs came out without a chorus; now the repeated kind most likely a chorus is the chorus then (score
unchanged, 1250 of 1252 songs with a chorus). Most important inputs now: melody density, where the kind first
comes, mean position, whether the song has a melody, drum hits, note density, melody height.

**More inputs did not help** (same data and folds, two seeds each): 22 inputs 50.1–50.7 %, 32 (drum voices,
bass, chord changes, title words) 50.9 %, 49 (plus rank among the song's repeated kinds and the difference to the
partner kind right before / after) 50.6–50.8 % — all noise. Glueing a shared first half to its second halves
(Hello Mary Lou: G C G D before both the verse's and the chorus's second half) makes 16-bar phrases like the sheet,
score 51.0 → 51.3 %. What limits the score now is most likely the labels: where verse and chorus share chords the
alignment to the sheet guesses (Bad Moon Rising: ours Verse · Chorus · Verse · Chorus like the sheet, scored 0 %).
The song-by-song report (`kindmodel.py report`, `webstat/section-names.html`): with the model 176 songs ≥ 80 %
named as the sheet, 475 at 50–80 %, 412 at 20–50 %, 152 below (rules: 67 / 279 / 501 / 368).

**Clean labels from the words (the turning point).** Where the MIDI has lyrics and the sheet its words, each of our
phrases takes the kind of the sheet section whose words it sings (`kindmodel.lyric_labels`; the sheets' words per
section: `ugforms.py fetchtext`, stored with the sheet). On those songs the chord alignment agreed with the words
on only **68.5 %** of the bars — a third of the chord labels were wrong, which capped both training and measuring.
Judged by the words (255 songs, 17 453 bars, 5-fold by song):

| | Bars named as the sheet |
|---|---:|
| Rules | 50.5 % |
| Model trained on chord labels | 66.0 % |
| **Model trained on word labels where there, else chord labels** | **71.4 %** |
| Model trained on the 255 word-labelled songs only | 72.0 % |

So the earlier ~50 % understated the model (the measure was as noisy as the labels), and clean labels add 5–6
points. More songs with words: `lakhpick.py 2500 --lyrics` picks Lakh MIDIs with lyric events (karaoke files).

**With 2500 more Lakh karaoke MIDIs** (`lakhpick.py 2500 --lyrics`, 722 with a sheet with sections): 460 songs
labelled by their words (29 837 bars). The chord labels now hurt: trained on chord labels 67.5 %, words where
there 71.4 %, **words only 73.8 %**. Most imported MIDIs have no lyrics, so each word-labelled kind is also learnt
as without lyrics (word inputs zeroed): with lyrics 73.1 %, **without lyrics 70.6 %** (words only: 66.2 % without
lyrics). That is the shipped model (`kindmodel.training_set`). On the 460 songs judged by their words: 211 songs
≥ 80 % named as the sheet, 168 at 50–80 %, 48 at 20–50 %, 33 below (rules: 89 / 146 / 131 / 94).

Not every song gets better: Hotel California (no lyrics in its MIDI) now reads its verse as the chorus. Its MIDI
starts with the chorus at the first groove bar, verse rounds outnumber the choruses 6 : 2 — without words the
model weighs that the other way.

**Whole-song swaps are rare; instrumentals were the gap.** Of 278 word-labelled songs with a clear verse and chorus
the model swapped the two in 11 (15 as without lyrics) — Hotel California is one of few. A second model deciding
"which of the two is the chorus" made it worse (73.1 → 71.1 %). What was missing: the word labels only labelled
sung phrases, so instrumentals, solos and interludes (19 % of the bars) were hardly ever learnt. Now a phrase
without a sung word inside the song's sung stretch is labelled other. Judged on the same, fuller labels (528 songs,
33 589 bars): with lyrics 65.6 → **69.4 %**, as without lyrics 63.3 → **67.2 %**; other found 13 → 42 % of its
bars, verse 76 → 73 %, chorus 81 → 80 %.

**Much more data from the sheets (December 7).** `lakhpick.py --lyrics` now takes every version of a Lakh track
that matches (the karaoke file is often not the best match): 4000 more lyric MIDIs (9991 Lakh MIDIs in all).
`ugforms.py fetchagain` searched once more for the lyric songs without a sheet — the title without its version tail
("Yesterday (Remastered 2009)" → "yesterday"), up to six versions: 700 more sheets. 4530 sheets with sections, 2762
with words; **1338 songs labelled by their words** (86 989 bars).

| | with lyrics | as without lyrics |
|---|---:|---:|
| Rules | 49.4 % | |
| 150 trees, depth 3 | 71.3 % | 69.2 % |
| 500 trees, depth 5 (more data lets a bigger model help) | 72.2 % | 70.7 % |
| **+ a kind split into its sung and unsung pieces** | **75.2 %** | **73.8 %** |

The split: a kind played both sung and unsung — a riff in the intro, under the verse and in the instrumentals
(Summer of 69: D A everywhere) — had one name for all of it; learnt from labels where its unsung pieces are other,
the model called the verse "Instrumental". With a melody, the splitter now makes the unsung pieces their own kind
(`FORM_NO_SUNG_SPLIT=1` to compare). Summer of 69 now reads Verse · Chorus · Bridge · Verse · Chorus · Verse ·
Instrumental · Verse · Chorus · Verse · Instrumental · Outro. Hotel California stays wrong (no melody, no lyrics).
The model file is 2 MB (500 trees × 3 classes).

**Section markers in the MIDI.** 423 of our MIDIs already name their sections with marker events (FF 06: "Verse
1", "Chorus", "Intro", "Bridge" …). When at least two markers name a section, they are the form — before the rules
and the model (`Analysis.sectionMarkers`; `FORM_NO_MARKERS=1` to compare); a marker that numbers its section keeps
its own name ("Verse 3"). Hotel California had no lyrics and no melody to tell its verse from its chorus; its two
MIDIs now carry markers (originals in `../pedalbeat-data/midi-songs/backup-before-markers/`) and read Chorus 1 ·
Verse 3 · Verse 4 · Chorus 2 · Verse 5 · Verse 6 · Solo · Outro, as the record. (The real lyrics are not put in: they
are not ours to ship with the song pack.) A MIDI imported with markers is read the same way.

**A sparse steady beat is a groove.** A bar counted for the grooves only with three hits; Hotel California's
drums play a snare on two and four through its first two verses, so the song started at the first chorus. Now one
or two hits of kick or snare, played the same in at least six of the sixteen bars around, are a groove too
(`Analysis.sparseSteady`; `SPLIT_NO_SPARSE=1` to compare). 10 of the 1025 midi-songs change: Hotel California
(Verse 1 · Chorus 1 · Verse 2 · Chorus 2 · Verse 3 · Solo · Outro, its markers now named as the sheet: two sung
verses one Verse), Uncle Kracker's Follow Me (its first verse is back), The Cure, The Cars (start earlier); Tom
Petty's Wildflowers reads a little more broken up. Its intro has no drums at all: a drum machine cannot play it,
the song in PedalBeat starts at the first verse.

**Songs cut by their drum grooves only are left unnamed.** Where no chord phrases explain a song (190 of the 1025
midi-songs: busy harmony, irregular phrases), the sections came from the drum grooves and read "Part A", "Part B" …
— names of drum patterns, not of song parts (A Thousand Miles: A B A B under the piano riff, every two bars). Naming
those grooves Verse / Chorus with the model was tried and dropped: it called the piano riff a verse. Now these
sections have no name (the display shows the boxes and "bar x/y"; the Outro keeps its name), and short runs one after
the other (a groove changing every bar or two) are one section: A Thousand Miles has 8 sections instead of 17.

**One-bar sections are folded away.** Where no phrases explain a song (Part A/B… from the drum grooves), a groove
changed for one bar — a fill, a transition — was a section of its own and drew as an empty box (Against the Wind:
39 sections, many of one bar). A one-bar section now belongs to the one before it, equal neighbours then join:
Against the Wind has 14.

The app checks that the model takes exactly `SectionKindModel.featureNames` (Core ML ignores extra inputs; a
model of other inputs would otherwise name with whatever it finds).

**What failed first:** letting the model pick *one* verse and *one* chorus per song (like the rules): 43 %. The
rules lose mostly there — songs have ~6 kinds, a 16-bar verse is often two 4-bar kinds, and the rules call the
third and later kinds Part / Bridge / Instrumental. Random forest, deeper boosting, the rule's name as an extra
input: all within ±1 point.

Most important inputs: where the kind first comes, melody density, how loud and full the band plays, share of the
song, melody height, words coming back.

**Training data.** 1092 MIDIs of midi-songs plus 2997 of the Lakh MIDI Dataset (`Tools/ug-forms/lakhpick.py`: the
best-matching MIDI of the best-known artists' tracks, to `../pedalbeat-data/midi-songs/lakh_train/`). Sheets are
fetched once into `../pedalbeat-data/ultimate-guitar/` (about 1.5 s between requests). Retrain when more sheets are
in: `kindmodel.py data` → `train` → `export`.

### 3d. Measuring: what to trust

- `SongFollowEval` depends on the machine's load (Basic Pitch's cadence): runs side by side with a build or another
  run scattered Hello Mary Lou between 76 and 94 %. Run measurements one after the other on an idle machine.
- Even then, Hello Mary Lou plays 93.5 % in a run of 3 or 4 of the six songs and 76.4 % in the run of all six
  (deterministic, the same numbers every time), although the other songs come after it. Not found yet; compare
  per song, not only the six-song total.
- The splitter's naming once depended on dictionary order (Swift's hashing changes every run); ties now go by
  kind order, so a song reads the same every time.

### Not done, on purpose

- Using Ultimate Guitar sheets in the app or the song pack: they are their users' work (rights, terms of use).
  The check tool is a developer tool only; its cache is in `../pedalbeat-data/ultimate-guitar` (not in git).

## 4. Next ideas

| Idea | Why it might help |
|---|---|
| Let the player name / correct sections (tap "this is the chorus") and keep it per song | solves point 1 for the songs that matter to the player |
| Lyrics also for where a section starts (a line of new words) | only for the 12 % with lyrics; naming already uses them (3a) |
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
# Sure matches only → local .pbforms (exact section names; import once in the app, never ships)
python3 Tools/ug-forms/ugforms.py forms build/forms.tsv build/SongForms.pbforms ../pedalbeat-data/midi-songs/midis

# The section-kind model: features → labels from the sheets → train (5-fold) → Core ML
python3 Tools/ug-forms/lakhpick.py 3000                       # Lakh training songs (once)
python3 Tools/ug-forms/ugforms.py fetch build/lakh-names.tsv  # their sheets (once, slow)
FORM_FEATURES=1 ./build/formsplit ../pedalbeat-data/midi-songs/midis/*.mid \
  ../pedalbeat-data/midi-songs/lakh_train/*.mid | grep ^FEATURES > build/kind-features.tsv
build/ml-venv/bin/python Tools/ug-forms/kindmodel.py data build/kind-features.tsv
build/ml-venv/bin/python Tools/ug-forms/kindmodel.py train
build/ml-venv/bin/python Tools/ug-forms/kindmodel.py export    # → Core/Resources/SectionKind.mlmodel
build/ml-venv/bin/python Tools/ug-forms/kindmodel.py report build/kind-features.tsv webstat/section-names.html
                                                              # every song: sheet vs ours, searchable (.md also works)
# (build/ml-venv: python3.12 -m venv; pip install "scikit-learn==1.5.1" "numpy<2" coremltools)

# Why a song is read as it is
MIDISPLIT_DEBUG=1 ./build/formsplit path/to/song.mid
```
