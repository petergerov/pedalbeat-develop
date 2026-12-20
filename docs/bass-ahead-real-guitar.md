# Bass Ahead — Real-Guitar Corpus

Stand: 04.12.2026. The most important missing measurement for Bass Follow
([`bass-follow.md`](bass-follow.md) §10.2). Synth MIDI-as-guitar checks recognition +
chart lock; it does **not** prove distorted or strummed guitar.

## Layout (outside the repo)

```
pedalbeat-data/bass-follow-guitar/
  README.md                 # this file’s twin / local notes
  songs/
    <Artist> - <Title>/
      clean.wav             # DI or clean amp, mono or stereo, 44.1 kHz preferred
      distorted.wav         # optional
      labels.txt            # optional override; else use the pack form (--label-form)
      notes.md              # capo, key played, takes
  lists/
    baseline.txt            # one folder name per line for the first baseline
```

Match pack titles used by `Tools/SongFollowEval` (`--names=`). Start with the six songs
from [`bass-follow.md`](bass-follow.md) §7.5 (Teddy Bear, Cover Of The Rolling Stone,
Hello Mary Lou, Let It Grow, Powderfinger, Talking in Your Sleep) plus any chart-queue
worst songs from `--report`.

## Running

```sh
# Pack MIDI rendered as guitar (existing):
./build/songfolloweval --config=full --songs=6 --report

# Real guitar (when WAVs exist): feed a WAV while the named song plays, labels from form:
./build/songfolloweval --config=full --names="Let It Grow" \
  --wav=../pedalbeat-data/bass-follow-guitar/songs/Let\ It\ Grow/clean.wav
./build/songfolloweval --config=full --names="Let It Grow" --check=comb \
  --wav=.../clean.wav
```

`--wav=` is the real-guitar input path (see SongFollowEval). Until recordings exist,
document baselines from the MIDI-render path only and keep Chord Check **off** by default.

## Chord Check decision (04.12.2026)

| Source | Result | Decision |
|---|---|---|
| MIDI arrangement rendered as one GM guitar (§7.6) | No gain; some songs more wrong jumps | Leave **off** in the plugin |
| Real strummed guitar (this corpus) | Re-measure with `--check=comb` | Turn on by default only if sure-% ↑ and wrong jumps ↓ on the baseline list |

Until that measurement exists: Chord Check stays optional (UI toggle), default off.

## Chord clock on public takes (19.12.2026)

Own DI and amp takes are still missing. Public recordings used for the lock-time measurement are copied to `../pedalbeat-data/testaudio/`. The result is in [`bass-follow-clock.md`](bass-follow-clock.md): no plugin threshold changed.

## Honest baseline

When the first clean takes are in, paste SongFollowEval lines here (bass right, latency,
wrong/min, sure-%, chart≠) for `--config=full` and `--check=comb`. That is the Real-Guitar
exit criterion for Bass Ahead Phase A.
