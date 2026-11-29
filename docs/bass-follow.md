# Bass Follow: Akkorderkennung, Vorhersage und Bass

Stand: 29.11.2026. Grundlage für die weitere Arbeit an Bass Follow: wie es aufgebaut ist, welche
Daten es nutzt, was gemessen wurde und warum es so eingestellt ist. Ersetzt den alten Plan
`docs/chord-follow-plan.md`. Die Song-Daten selbst (Pack-Format, Extraktion) beschreibt
`docs/song-pack.md`.

## 1. Was Bass Follow macht

Du spielst Gitarre (oder MIDI-Akkorde) in PedalBeat. PedalBeat erkennt den Akkord, und die **Bass-Line
folgt ihm**, im Takt der Drums. Ab dem Stand hier weiß Bass Follow bei Songs aus dem Song-Pack außerdem,
welche Akkorde der Song hat, in welcher Reihenfolge sie kommen und wie der Song aufgebaut ist, und nutzt
das, um schneller und ruhiger zu folgen.

```
Gitarre ─► Frontend (Chroma-Modell | Solitito | Basic Pitch) ─► Kandidaten (24 Dur/Moll)
                                                                    │  × Priors: Tonart, Progression,
                                                                    │    Bass-Grundton, Song-Akkorde,
                                                                    │    Erwartung der Vorhersage
                                                                    ▼
MIDI-Akkorde ───────────────────────────────────────────► ChordFollower (Bestätigung, Raster)
                                                                    ▲              │
Song-Form / Part-Folge ─► ChordPredictor (Position im Song) ───────┘              ▼
                                                                   Bass-Line (Skalenstufen) ─► Bass
```

Wichtige Dateien: `Core/BassFollow/` (`ChordDetector`, `ChordFollower`, `ChordPredictor`,
`BasicPitch`, `SolititoChord`, `SongChords`, `BassFollow`), `Core/Sequencer.swift` (Schläge,
Simple-Bass), `Core/DrumEngine.swift` (Parameter), `Extension/UI/BassSection.swift` (Oberfläche).

## 2. Erkennung (Frontends)

Wählbar im Bass-Bereich (AU-Parameter „Follow Source“, `ChordTimbre`):

| Modell | Was es ist | Bemerkung |
|---|---|---|
| Mixed / Guitar / Keys / Voice | Goertzel-Chroma + kleines MLP/CNN-Ensemble + HMM | trainiert fast nur auf synthetischen Chroma-Vektoren und `BeatBudyTest.wav`; schwach auf echter Gitarre |
| Guitar (Solitito) | fertiges ONNX-Modell (MIT, greblus/solitito-ai) | solide, eher langsam |
| **Guitar (Basic Pitch)** | Spotify Basic Pitch (Apache 2.0, `Extension/Resources/BasicPitch/nmp.onnx`, 230 KB): polyphone Notenerkennung, 88 Tonhöhen | **Empfehlung**; Akkord aus den erkannten Noten statt aus Filter-Chroma |

Basic Pitch im Detail (`BasicPitchEngine`, `ChordDetector.processBasicPitch`):
- Läuft auf eigenem Thread (Audio-Thread schreibt nur in einen Ring), resampelt auf 22,05 kHz, rechnet
  alle ~0,1 s auf den letzten 2 s (≈ 35 ms pro Lauf auf M2 Pro, max. 40 % eines Kerns), ab 0,25 s Audio.
- Nimmt die Frames 4 vor Fensterende, gemittelt über 3.
- Chroma = Summe der Noten-Aktivierungen je Tonklasse; Bass = tiefste klar klingende Note und die direkt
  darüber. Akkordbewertung: Grundton, Terz, Quinte gegen die Gegenterz und Fremdtöne (Septimen/Sexten
  billiger).
- **Flacker-Schutz** (`BasicPitchTuning`): Ein Anschlag öffnet das Fenster für schnelle Wechsel nur, wenn
  sich der Toninhalt wirklich ändert (Novelty ≥ 0,4); weichere Bewertung (Temperatur 6). Ein erneutes
  Anschlagen desselben Akkords oder Melodietöne darüber lösen keinen Wechsel mehr aus.

## 3. Song-Wissen (aus dem Original-MIDI, über `laneextract songpack`)

Pro Song in `song.json` und im Pack (Format 3–6):

| Feld | Inhalt | Format | Verbreitung im Pack |
|---|---|---|---|
| `chords` | Akkordprofil: Dur/Moll-Akkorde mit Anteil | ab 3 | 904 / 933 Songs |
| `bassScales` | pro Bass-Note die Skala ihres Original-Akkords (M/m/-) | ab 4 | ~37 000 Bass-Noten |
| Part `chords` | Akkordfolge des Parts in Reihenfolge (`"Bm:4 F#:4 …"`) | ab 5 | 1490 / 1649 Parts |
| `form` | ganzer Song: Abschnitte (Intro, Verse 1, Chorus 1, Bridge …) mit Akkorden + Schlaglänge + Part | ab 6 | 869 / 933 Songs, Ø 12 Abschnitte, 104 Takte |

Grenzen: Die Abschnittsnamen sind Schätzungen der Strukturanalyse (ein Solo wird nicht erkannt, heißt
„Part“/„Bridge“); für die Vorhersage zählen nur Akkorde und Längen. Die Akkordanalyse aus dem
MIDI-Arrangement ist nicht perfekt (Hotel California: einzelne Akkorde abweichend).

## 4. Nutzung des Song-Wissens

**Akkord-Prior** (`ChordDetector.songBoost`): Akkorde des Songs bis ×1,4, fremde ×0,62; volle Stärke nur,
solange die gespielten Akkorde zum Song passen (`songFit`). Vorzeichenrichtig (Modellwerte können negativ
sein). Akkorde des Songs brauchen eine Bestätigung weniger und dürfen bei „Strong Beats“ auch auf 2/4
wechseln; songfremde brauchen eine mehr.

**Tonart / Kapo**: Die Verschiebung zur notierten Tonart wird aus den erkannten Akkorden gelernt; auch der
Tonart-Prior (Diatonik) folgt ihr. Alternativ fest: **Root** im Bass-Bereich (Auto oder C … B, pro Song
gemerkt, für alle Versionen eines Titels) oder **Learn** (Grundton einmal spielen, Gitarre oder MIDI).
AU-Parameter „Follow Root“.

**Vorhersage** (`ChordPredictor`, Schalter „Predict“, AU-Parameter „Follow Predict“):
- Mit Song-Form: sucht die Position im **ganzen Song** (Schläge seit Song-Start), Ausrichtung in ganzen
  Takten; der gespielte Part ist ein Hinweis (+0,15 / −0,1 pro Schlag), ein Pedal-Partwechsel springt an
  die Anfänge der passenden Abschnitte (nicht beim Song-Start selbst). Ohne Form: die Akkordschleife des
  Parts ab Part-Start.
- Die Erkennung hört Wechsel bis 2 Schläge zu spät: diese Verzögerung wird toleriert, nicht als Versatz
  gelernt (sonst kämen alle Vorhersagen zu spät).
- Vertrauen wächst nur mit richtig vorhergesagten Wechseln. Bei Vertrauen > 0 bevorzugt die Erkennung den
  erwarteten Akkord (bis ×1,3, den nächsten kurz vorher ×1,2).
- **Sicher** (heute: 2 richtige Wechsel in Folge, klare Ausrichtung): Der Bass wechselt **auf dem
  vorhergesagten Schlag**, ohne auf die Erkennung zu warten – aber nur, wenn sich alle fast gleich guten
  Lesarten der Folge über den kommenden Akkord einig sind (zwei gleiche Refrains, die unterschiedlich
  weitergehen: keine Vermutung).
- Solange sicher: Ein erkannter Akkord, der nicht in die Folge passt, braucht +5 Bestätigungen; die
  Position wechselt nur, wenn etwa drei Takte eine andere Stelle stützen (`stickyMargin` 6).
- Anzeige: nächster Akkord („→ G in 2 · sure/likely/listening“) und die Song-Übersicht (Abschnittsleiste
  + Taktraster, siehe 6).

## 5. Bass-Line

- **Skalenstufen** (wie iBassist): Jede Bass-Note kennt die Skala ihres Original-Akkords. Gleiche Qualität
  live: wie geschrieben; Dur-Line über Moll: dorisch (♭3, ♭7); Moll-Line über Dur: mixolydisch (3, 6);
  chromatische Töne behalten ihr Intervall; unbekannte (eigene Lines): nur große Terz → klein über Moll.
- **Bass Line pro Song** (Menü im Bass-Bereich, AU-Parameter „Bass Line“, pro Song gemerkt):
  - **Song Bass Line**: die Line des Songs (Original-MIDI oder Import), mit Skalenstufen und Vorhersage.
  - **Simple**: einfache Line aus dem Drum-Groove im Stil des Genres (3/4: Walzer), auf dem Grundton; Intro
    ohne Bass, Ending eigene einfache Line.
  - **Auto**: die Line des Songs; mit Bass Follow **an** und ohne Akkord-Infos Simple (die Line könnte nicht
    sauber folgen); ein Song ohne eigene Line spielt Simple.

## 6. Oberfläche (Bass-Bereich, Bass Follow an)

- Modell-Menü, Follow Timing, **Predict**.
- **Song chords**: die Akkorde des Songs in deiner Tonart, der gehörte hervorgehoben, der erwartete
  nächste umrandet, dazu „→ G in 2 · sure“.
- **Root**: Auto / C … B / Learn; Song-Tonart daneben.
- **Song-Übersicht**: Abschnitte als Blöcke (Breite = Takte, getönt nach Part), aktueller hervorgehoben mit
  Positionsmarke; darunter die Takte des Abschnitts mit Akkorden, aktueller Takt und klingender Akkord
  hervorgehoben. Ohne Form: die Part-Schleife. Ohne sichere Position nichts hervorgehoben.
- **Bass Line**: Simple / Song Bass Line (auto).

## 7. Messungen

### 7.1 Akkorderkennung allein (`Tools/ChordEval`)

`BeatBudyTest.wav` (Am–G–F–E, 42 s; das Chroma-Gitarrenmodell wurde damit trainiert):

| Modell | Trefferquote | Verzögerung | Wechsel innerhalb eines Akkords |
|---|---|---|---|
| Guitar (Chroma) | 86,3 % | 0,55 s | 8 |
| Guitar + Song-Prior | 92,0 % | 0,32 s | 5 |
| Solitito | 86,3 % | 0,55 s | 6 |
| Basic Pitch | 93,2 % | 0,27 s | 3 |
| Basic Pitch + Prior | 94,2 % | 0,23 s | 2 |

GuitarSet (CC BY 4.0, Akustikgitarre, Begleitung; 30 Prüf-Aufnahmen, 12 min, mit Song-Prior). Achtung:
GuitarSet war in den Trainingsdaten von Basic Pitch (und evtl. Solitito):

| Modell | Trefferquote | Verzögerung | Fehlsprünge/min |
|---|---|---|---|
| Guitar (Chroma) | 37,5 % | 1,72 s | 23,2 |
| Solitito | 73,5 % | 0,89 s | 5,0 |
| Basic Pitch (vor Flacker-Schutz) | 78,6 % | 0,57 s | 8,4 |
| **Basic Pitch (mit Flacker-Schutz)** | **77,6 %** | 0,79 s | **2,8** |

Robustheit des Priors (BeatBudyTest, Gitarrenmodell): mit falschem Profil oder verschobener Tonart nie
schlechter als ohne Prior; die Verschiebung wird jeweils richtig gelernt.

### 7.2 Bass im ganzen Song (`Tools/SongFollowEval`)

12 Pack-Songs (4/4, konstantes Tempo), 44 min. Audio: Begleit- und Melodiestimmen des Original-MIDIs
(ohne Drums/Bass) auf einer GM-Stahlsaitengitarre von macOS; die Engine spielt den Song wie live, gemessen
wird der Akkord, den der **Bass** spielt. Labels aus demselben MIDI (prüft Erkennung und Mitlesen, nicht
echtes Gitarrenspiel; das Audio ist schwerer als reine Akkord-Begleitung). Fehlsprünge mit 150 ms Toleranz
an Akkordgrenzen, Drums im exakten MIDI-Tempo:

| Stufe | Bass richtig | Verzögerung | Fehlsprünge/min |
|---|---|---|---|
| Altes Modell | 27,6 % | 1,65 s | 2,3 |
| Basic Pitch | 35,4 % | 1,53 s | 0,5 |
| + Song-Akkorde | 48,3 % | 1,16 s | 2,0 |
| **+ Vorhersage (Form)** | **56,4 %** | **0,95 s** | 2,5 |

Herkunft der Fehlsprünge bei voller Vorhersage: **0,0/min durch die Vorhersage**, 0,3/min durch die
Erkennung bei sicherer Vorhersage, **2,2/min durch die Erkennung, solange die Vorhersage noch unsicher
ist** (Song-Anfang, Stellen, die nicht zur Folge passen). Einzelne Songs erreichen 80–84 % bei
0,25–0,46 s (Teddy Bear, Better Things To Do, Take It On the Run, Up Around the Bend); manche fast nichts
(Pour Some Sugar On Me 9 %: Arrangement/Analyse passt nicht).

### 7.3 Laufende Abstimmung

Varianten gegen die unsichere Phase (gleiche 12 Songs): „schneller sicher“ (ein richtiger Wechsel reicht,
wenn die Stelle 3 bzw. 5 Punkte vor jeder anderen liegt: `ChordPredictor.fastMargin`) und „vorsichtiger,
solange unsicher“ (+1 Bestätigung: `BassFollow.unsureExtraConfirm`). Ergebnis wird hier nachgetragen;
Standard heute: aus (∞ bzw. 0).

## 8. Werkzeuge

| Werkzeug | Zweck |
|---|---|
| `Tools/ChordEval` | Erkennung auf gelabelten Aufnahmen: einzeln oder `--batch=list.txt`; Modelle inline (reproduzierbar); `--bp=…` Basic-Pitch-Tuning, `--prior-only`, `--shift`, `--profile` |
| `Tools/ChordEval/guitarset_labels.py` | GuitarSet-Annotationen → Labels + Liste (`pedalbeat-data/datasets/guitarset`) |
| `Tools/SongFollowEval` | Bass im ganzen Song (siehe 7.2): `--config=old/bp/prior/full`, `--songs=N`, `--names=…`, `--list`, `--fast=`, `--cautious=` |
| `Tools/RenderTest` | alle Funktionstests (Daten, Prior, Vorhersage, Root, Bass Line, Basic Pitch …) |
| `Tools/laneextract` (`songpack`) | erzeugt `chords`, `bassScales`, Part-`chords`, `form` |

Messungen immer auf **denselben** Songs/Aufnahmen vergleichen; zum Abstimmen eine andere Auswahl als zum
Prüfen nehmen (GuitarSet: `tune15.txt` zum Abstimmen, `subset30.txt` zum Prüfen).

## 9. Entscheidungen und warum

- Basic Pitch statt eigener Chroma-Modelle: deutlich besser auf echter Gitarre, unabhängig von unseren
  Trainingsdaten. AudioKit Tonic nicht eingebaut (benennt nur fertige Tonmengen, hört nicht zu).
- Prior multiplikativ und weich, Stärke nach Passung: schadet bei falschem Profil nicht.
- Vorhersage: Versatz nur in ganzen Takten, Verzögerung toleriert; erst nach bestätigten Wechseln aktiv;
  nur bei Einigkeit aller fast gleich guten Lesarten; einmal sicher, bleibt die Position.
- Simple-Line im Genre-Stil (nicht immer Rock), damit Factory-Beats wie bisher klingen.
- Auto-Regel der Bass Line mit Bass Follow verknüpft, damit importierte Lines ohne Bass Follow unverändert
  bleiben.

## 10. Offen / nächste Schritte

1. Abstimmung der unsicheren Phase abschließen (7.3) und Standard setzen.
2. **Echte Gitarrenaufnahmen** von Pack-Songs (eigene Aufnahmen) als Prüfmaterial: der wichtigste
   fehlende Baustein.
3. Gerenderte Gitarren (Clean / Verzerrt / Akustik, Karplus-Strong + Amp) als Trainingsdaten, Modelle pro
   Klang wählbar (geplant, noch nicht gebaut); Verzerrung ist mit Basic Pitch ungetestet.
4. Akkordtypen über Dur/Moll hinaus (7, sus, dim) für genauere Skalenstufen.
5. Song-Form: Solo erkennen, Abschnittsnamen verbessern; Taktartwechsel und Tempoänderungen in der Form.
6. CPU auf iOS-Geräten mit Basic Pitch messen.
