# Bass Ahead — Mitspieler-Lock

Stand: 04.12.2026. Produkt- und Umsetzungsplan für den nächsten großen Schritt von
**Bass Follow**. Technische Basis und Messungen: [`bass-follow.md`](bass-follow.md).

---

## 1. Warum das zählt

Bass Follow ist das Feature, das PedalBeat von anderen Drum-/Band-Pedalen und Apps
unterscheidet. Nicht „noch ein Chord-Detector“ — sondern: **der Bass kennt den Song und
spielt mit**.

Konkurrenten **reagieren**:

| Produkt | Was es tut | Grenze |
|---|---|---|
| DigiTech Trio+ | Lernt bis zu 5 Parts nach dem Spielen, spielt dann Band + Looper | Kein Live-Chart eines bekannten Songs; kein predictive Wechsel auf dem Beat |
| GROW (Android) | Live Adaptive Follow: Bass/Keys folgen Chords in Echtzeit | Kein Songwissen, keine Form, keine Original-Bassline |
| OPFXS Dig Deep | Trackt nur die tiefsten Noten (Oktav-Bass-Feeling) | Kein Song, keine Drums/Form, keine echte Bassline |

PedalBeat **kennt den Song** (~900 Charts inkl. Form + Akkordfolgen + Original-Basslinien
aus dem Pack) und kann den Bass auf dem **predicted Beat** wechseln — oft *bevor*
Detection bestätigt. Gemessen ([`bass-follow.md`](bass-follow.md) §7): solange die
Prediction `sure` ist, kommen **0 Wrong-Jumps/min von der Prediction**.

Das ist der Moat. Die nächste Arbeit verdoppelt ihn — nicht durch ein neues ML-Modell,
sondern indem der Bass sich wie ein Mitspieler anfühlt, der den Song gelernt hat.

---

## 2. Die brillante Idee

**Arbeitstitel:** *Bass Ahead* / *Mitspieler-Lock*

> Der Bass verhält sich wie jemand, der den Song kennt: er lockt auf die Form, antizipiert
> Wechsel, spielt die echte Song-Bassline in deiner Tonart — und hört nur nach, wenn du
> den Chart verlässt.

**Eine Story in zwei Phasen** (Entscheidung 04.12.2026):

1. **Phase A — Song-Lock (Reliability):** zuerst zuverlässig „locked“, damit Magie nicht
   peinlich wirkt (Beta-würdig).
2. **Phase B — Anticipation (Musical Wow):** wenn locked, den Mitspieler *hören* —
   Approach/Walk-in in den nächsten Akkord, Wechsel mit dir auf dem Beat.

Reihenfolge fest: Lock vor Wow. Beides gehört zur selben Produktstory.

```
Guitar / MIDI ──► ChordDetector (Basic Pitch)
                         │
Song form / chords ──► ChordPredictor ──► priors / sure change-on-beat
                         │                        │
                         └──────────► ChordFollower ──► Song-Bass (Scale Degrees)
                                                          │
                                        sure phase ──► Approach / Walk-in (Phase B)
```

---

## 3. Was heute schon steht (Kurz)

Aus [`bass-follow.md`](bass-follow.md):

- **Erkennung:** Basic Pitch (Plugin-Front-End), Song-Chord-Prior, Key/Capo (Auto / Root / Learn).
- **Prediction:** Form oder Part-Progression; Trust erst nach bestätigten Wechseln; bei
  `sure` wechselt der Bass auf dem predicted Beat ohne auf Detection zu warten.
- **Bass:** Noten bewegen sich vom Akkord, über dem sie geschrieben wurden (`BassChord`),
  per Scale Degrees zur live Harmony; Song Bass Line / Simple / Auto.
- **UI:** Predict, Song chords, Root, Song map, Bass Line; Chord Check optional.
- **Eval:** `Tools/ChordEval`, `Tools/SongFollowEval`; Full-Config auf 6 Pack-Songs
  (03.12.2026): ~**75,6 %** Bass right, **0,33 s** Latency — aber starke Song-Abhängigkeit
  (manche 92–95 %, „Let It Grow“ ~33 % weil Chart nicht passt).

Wichtigste Einsicht aus den Messungen: die restlichen Wrong Jumps kommen **nicht** davon,
dass Prediction zu langsam „sure“ wird, sondern von Stellen, an denen der **gespeicherte
Chart nicht zu dem passt, was gespielt wird** — dann hört nur noch der Detector.
Hebel Nr. 1 = Chart-Qualität + Sure-Zeit, nicht Detector-Feintuning.

Offen laut docs §10 (Priorität für Bass Ahead):

1. % Sure-Zeit messen + Chart-Mismatch finden  
2. **Echte Gitarrenaufnahmen** als Testmaterial (wichtigstes Missing Piece)  
3. Distortion / gerenderte Gitarren später  
4. Akkordtypen jenseits maj/min später  
5. Form-Verbesserungen (Solos, Tempo-Wechsel) nach Worst-Chart-Fixes  
6. iOS-CPU mit Basic Pitch  

---

## 4. Phase A — Song-Lock (Reliability)

**Ziel:** möglichst viel Songzeit in `predictor.confident`; Chart-Mismatch sichtbar;
echte Gitarre gemessen; UI ehrlich („Locked“ vs „Listening“).

### A1. Sure-Time + Chart-Mismatch messen

- `Tools/SongFollowEval` erweitern: pro Song **% Zeit sure**, wo/warum unsicher
  (Chart vs Detector), Section-Right wie schon in §7.4.
- Output: Hitliste der schlechtesten Pack-Songs (z. B. „Let It Grow“, „Pour Some Sugar
  On Me“) — das ist die **Chart-Queue**, nicht die Detector-Tuning-Liste.

### A2. Chart-Qualität heben + Form klar benennen

Größter Hebel laut §7.3 / §7.5. Songs bei Bedarf **neu parsen** (`./Tools/build-songpack.sh`).

- Form-Abschnitte heißen klar: **Intro · Verse · Chorus · Bridge · Instrumental · Outro**
  (`MIDISongSplitter.namedSongForm`, `songbass.song_form`) — nicht mehr „Groove A / Ending“.
- `"N"`-Lücken in der Chart werden im Predictor vorwärts gefüllt (Carry-forward).
- Eval-Gate: **gleiche** Songliste vor/nach Pack-Rebuild — Bass-right ↑, Wrong-jumps ↓, Sure-% ↑.

### A3. Real-Guitar Corpus

Docs §10.2 — „most important missing piece“.

- Eigene Aufnahmen weniger Pack-Songs (clean + verzerrt), Labels aus Chart / manuell.
- `SongFollowEval` / `ChordEval` darauf laufen.
- `ChordVerifier` (Chord Check) hier neu bewerten: auf Synth-Full-Arrangement wirkungslos
  (§7.6), auf echtem Strum möglicherweise wertvoll.

### A4. Lock-UX (ohne Feature-Bloat)

- In `Extension/UI/BassSection.swift` / Status: klarer Zustand **Locked** (`sure`) vs
  **Listening** (unsure) — Beta wird ehrlich und vertrauenswürdig.
- Kein neuer Parameter-Wald; Predict bleibt an; Chord Check nur, wenn Real-Guitar es
  rechtfertigt.

### Exit-Kriterien Phase A

- Sure-Zeit und Bass-right auf dem Eval-Set klar über dem aktuellen Full-Config-Baseline
  (~75 % / 0,33 s auf den 6 Songs aus §7.5).
- Real-Guitar-Baseline dokumentiert (auch wenn erst „honest numbers“).
- UI zeigt Lock-Zustand.

---

## 5. Phase B — Anticipation (Musical Wow)

**Ziel:** wenn locked, soll man den Mitspieler *hören* — nicht nur denselben Transpose-Pfad
etwas früher.

### B1. Approach into the change

- Wenn `predictionSure` und nächster Chart-Akkord bekannt (`expectedNext` / `nextPub` in
  `Core/BassFollow/BassFollow.swift`): im letzten Beat vor dem Wechsel die Basslinie
  musikalisch auf den Zielakkord zubewegen (kurze Approach-/Walk-in-Note(n)), ohne das
  Groove-Raster zu zerstören.
- Ort: Sequencer/Bass-Pfad + `ChordFollower.followed` / Generator.
- Anticipation **nur** bei sure Prediction; sonst unverändert (Graceful Degradation).

### B2. Change-Feel on the downbeat

- Schon heute: `applyPredicted` wechselt den Bass auf dem predicted Beat
  (`ChordFollower`). Härten: bei sure nie auf Detector-Lag warten; UI
  „→ G in 1 · locked“.

### B3. Reichere Akkorde nur soweit nötig

- 7 / sus / dim für präzisere Scale Degrees (docs §10.4) **nach** Lock + Approach, nicht
  als Einstieg. Maj/min reicht für den ersten Wow, wenn Original-Bassline + Approach sitzt.

### Exit-Kriterien Phase B

- Hörbarer Demo-Clip: Song wählen, in beliebiger Tonart spielen, Bass kommt *mit* dem
  Wechsel an (Approach + predicted change), Drums strukturiert.
- Eval-Regression: Wrong-jumps steigen durch Anticipation nicht (`SongFollowEval`).

---

## 5b. Phase C — Plays on (Autopilot, 05.12.2026)

**Ziel:** Der Bass verhält sich wie ein Bassist, der den Song kennt. **Das Pedal ist der Dirigent, die Gitarre die
Bestätigung.** Hörst du auf zu spielen (Gesang ohne Gitarre, Pause, Stimmen), spielt er den Song weiter; ist ein
Teil zu Ende und die Drums bleiben darin, spielt er ihn noch einmal; Next Part auf dem Pedal führt ihn in den
nächsten Teil.

Vorher: die Vorhersage durfte nur wechseln, solange in den letzten 4 Schlägen etwas zu hören war
(`silentBeats < 4`): wer aufhörte, ließ den Bass auf dem letzten Akkord stehen; am Ende eines Abschnitts lief die
Vorhersage in den nächsten Abschnitt des Songs, auch wenn die Drums im Teil blieben.

### C1. Autopilot (`ChordPredictor.locked`)

- Einmal sicher (bewiesen *und* eindeutig — oder alle fast gleich wahrscheinlichen Lesarten sagen die nächsten
  zwei Takte dasselbe voraus: zwei gleiche Strophen), bleibt die Vorhersage **gesperrt**, auch durch Stille.
- Gesperrt wechselt der Bass auf den Schlägen des Charts weiter (mit Walk-in aus Phase B).
- Gelöst wird sie nur durch Hören: zwei Schläge ein anderer Akkord, oder das Spiel verlegt die Lesart deutlich.
  Dann führt wieder der Detector, bis Wechsel stimmen.

### C2. Den Teil fertig spielen — und noch einmal

- Die Lesart weiß Abschnitt und Takt (z. B. Verse 2, Takt 5/8): wo du aufhörst, geht es weiter.
- Endet der **Block** der Abschnitte des Drum-Teils (Verse 1 · Verse 2), während du schweigst und die Drums im
  Teil bleiben: zurück an den Anfang des Blocks (`playPartAgainIfItEnds`).

### C3. Die Drum-Uhr (`followDrumsClock`, `partStarted`)

- Der Teil, den die Drums spielen, und die Takte seit Teilbeginn sind eine zweite, vom Ohr unabhängige Uhr.
  Gesperrt und still: liegt die Lesart in einem Abschnitt eines anderen Teils (das Ohr hielt die Bridge für
  einen Verse), geht sie in den Block des Drum-Teils, an den Takt der Drum-Uhr.
- Next Part auf dem Pedal (gesperrt): sofort zum nächsten Abschnitt dieses Teils im Song, sein Akkord gilt
  sofort.

### C4. UI

- Bass-Bereich: **Listening · Locked · Plays on** (Plays on = gesperrt und die Gitarre schweigt).

### Messung

`Tools/SongFollowEval --pedal --gaps=8`: `--pedal` drückt Next Part wie ein Spieler (Übergangs-Fill im Takt vor
jedem Abschnitt eines anderen Teils), `--gaps=8` lässt die Gitarre in jedem zweiten Abschnitt ab seinem dritten
Takt 8 Takte schweigen und zählt diese Zeit getrennt („silence“). Zahlen: [`bass-follow.md`](bass-follow.md) §7.7.

| `--pedal --gaps=8`, 6 Songs | Bass right | in der Stille | Sure | Latency |
|---|---:|---:|---:|---:|
| Vorher | 57.7 % | 36.4 % | 39.1 % | 0.70 s |
| Plays on | **80.0 %** | **78.3 %** (94–99 % ohne Let It Grow) | **81.5 %** | **0.25 s** |

Regeln, die die Messung ergab: Teil-Regeln (noch einmal, Drum-Uhr) nur, wenn das Pedal in diesem Song einen Teil
gestartet hat; die Drum-Uhr erst nach einem ganzen Takt Stille; die Erkennung gibt in Stille keinen Akkord weiter
und vergisst ihn nach einem Takt.

### C5. Anzeige: wo im Song (`SongPositionView`)

Unter den Parts im Display (Setup und Live, dort größer): der Abschnitt und sein Takt (VERSE 2 · bar 3/8), der
Zustand und der nächste Wechsel; der ganze Song als Zeitleiste (Breite = Länge, der aktuelle Abschnitt hell mit
Laufmarke, gleiche Arten heller); die Akkorde des Abschnitts in Reihenfolge, Takt für Takt in der gespielten
Tonart (Takt umrandet, klingender Akkord hell). Ohne Ort: Part n mit seinen Akkorden. Ersetzt die Song-Karte und
die Akkord-Chips unten im Bass-Bereich.

### Später (Phase D)

- **Mitlernen:** Songs ohne Akkordplan (eigene, bb): der erste Durchgang eines Teils wird Takt für Takt
  mitgeschrieben, ab dem zweiten spielt der Bass ihn vorher und weiter, auch ohne Gitarre; mit dem Song
  speicherbar.
- **Solo-Erkennung:** Einzeltöne (ein Solo) lösen den Autopiloten nicht; die Harmonie bleibt.

## 6. Was bewusst nicht zuerst kommt

- Neues Chord-ML / Solitito-Umschalten im Plugin (Basic Pitch bleibt Front-End).
- Distortion-Training-Pipeline (docs §10.3) — erst nach Real-Guitar-Baseline.
- Solo-Erkennung / Tempo-Wechsel in der Form (§10.5) — Chart-Fixes für Worst-Songs zuerst.
- Marketing-Rewrite vor messbarem Lock.

---

## 7. Kern-Dateien

| Bereich | Pfad |
|---|---|
| Bass Follow Logik | `Core/BassFollow/` (`BassFollow`, `ChordPredictor`, `ChordFollower`, `ChordVerifier`, `ChordDetector`, …) |
| Bass-Anwendung | Sequencer + `ChordFollower.followed` |
| UI | `Extension/UI/BassSection.swift` |
| Messlatten | `Tools/SongFollowEval`, `Tools/ChordEval` |
| Technische Wahrheit | `docs/bass-follow.md` (Messungen nach jedem Schritt nachziehen) |
| Dieser Plan | `docs/bass-ahead.md` |

---

## 8. Arbeitsreihenfolge

1. Sure-% + Mismatch-Report in `SongFollowEval` — erledigt (`sure %`, `chart≠ %`, `--report`)
2. Form neu parsen mit klaren Parts — erledigt in `MIDISongSplitter.namedSongForm` /
   `songbass.song_form`. Gezielter Re-Parse:  
   `./build/songpacksplit ../pedalbeat-data/midi-songs <out> --names="…"`.  
   Volles Pack: `./Tools/build-songpack.sh`, dann SongFollowEval Baseline erneut.
3. Real-Guitar-Corpus-Layout + Chord-Check-Entscheidung — erledigt in
   [`bass-ahead-real-guitar.md`](bass-ahead-real-guitar.md); Aufnahmen noch offen.
4. Lock-UX (Locked / Listening) — erledigt
5. Approach / Walk-in bei sure Prediction — erledigt
6. Docs — erledigt; Demo-Messung nach Pack-Rebuild nachziehen

### Re-Parse + Baseline (04.12.2026)

Pack neu gebaut (`./Tools/build-songpack.sh`). Stichprobe Form:

```
Hotel California: Verse · Chorus · … · Bridge · Instrumental · …
Let It Grow:      Verse · Chorus · … · Instrumental · …
All My Loving:    Verse · Chorus · Instrumental · … · Outro
Teddy Bear:       Verse · Chorus · … · Outro
```

SongFollowEval nach Rebuild (`--config=full --report`, 5 der 6 §7.5-Songs):

| | Vorher (§7.5) | Nachher |
|---|---:|---:|
| Bass right | 75.6 % | 74.5 % |
| Latency | 0.33 s | 0.33 s |
| Wrong/min | 2.5 | 3.0 |
| Sure % | — | **61.3 %** |
| Chart≠ % | — | **19.9 %** (fast alles Let It Grow) |
| Section kind | ~Groove-Namen | **97.4 %** Verse/Chorus… |

Chart-Queue #1: **Let It Grow** (sure 50 %, chart≠ 72 %, bass 34.5 %).

### Todos

- [x] `SongFollowEval`: % sure-time + Chart-Mismatch-Report pro Song (`sure %`, `chart≠ %`, `--report`)
- [x] Form neu parsen mit klaren Parts (Intro/Verse/Chorus/Bridge/Instrumental/Outro); Pack mit
      `./Tools/build-songpack.sh` neu bauen und gegen Baseline messen
- [x] Real-Guitar Corpus-Layout + Chord-Check-Entscheidung ([`bass-ahead-real-guitar.md`](bass-ahead-real-guitar.md)); Aufnahmen noch offen
- [x] UI Locked vs Listening im Bass Follow Status
- [x] Approach/Walk-in in den nächsten Akkord nur wenn prediction sure
- [x] `bass-follow.md` + Demo-Story Bass Ahead nachziehen

---

## 9. Demo-Story (Zielbild)

> Song aus dem Pack wählen. In beliebiger Tonart / mit Capo spielen. PedalBeat-Drums
> laufen in der Songstruktur. Der Bass spielt die **echte** Song-Bassline in deiner
> Tonart, wechselt **mit** dir auf dem Beat — oft schon bevor die Erkennung nachzieht —
> und läuft in den nächsten Akkord hinein, als hätte er den Chart auswendig gelernt.
> Verlässt du den Chart, hört er wieder zu. Zurück im Song: wieder locked.

Das können Trio, GROW und Dig Deep so nicht kopieren: der Moat ist **Songwissen + Lock +
Anticipation**, nicht nur Audio-in → Chord-out.
