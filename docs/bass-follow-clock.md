# Bass Follow: Akkord-Uhr

Stand: 20.12.2026. Messung, keine Änderung am Plugin. Die Schwellen bleiben: Note 0,30, Peak 0,25, Bestätigung 2 bzw. 3 Frames, Neuheit 0,4, schnelle Sicherheit 0,6.

Werkzeug: `Tools/NoteClock`. Die Aufnahmen liegen unter `../pedalbeat-data/testaudio/`.

## Ergebnis

Im Plugin ist nichts schneller und nichts sicherer geworden. Keine der gemessenen Frühregeln ist übernommen.

Eine MIDI-Gitarre nennt den Akkord sofort, weil jede Saite einen eigenen Ton liefert. Bass Follow hört den Mix. Hex-Trennung und ein neuer Tracker wurden nicht gebaut.

## Was gemessen wurde

Drei Uhren ab dem Anschlag bzw. dem Labelbeginn:

- `t_heard`: Name aus den Noten dieses Frames, ohne Bestätigung
- `t_chord`: heutige Sperre des Detektors
- Frühregeln nur im Messwerkzeug: vorsichtig mit Terz, offen mit Abstand 0,08, weit mit Abstand 0,20. Die Frühregel gilt, sonst die heutige Sperre.

Der faire Latenzvergleich nimmt nur Wechsel, die der heutige Detektor schon sperrt.

## GuitarSet, 30 Comps

GuitarSet lag im Training von Basic Pitch. Deshalb ist das keine unabhängige Freigabe.

| | Mikrofon | Pickup |
|---|---:|---:|
| angeschlagene Wechsel | 173 | 174 |
| angeschlagene Noten | 0,175 s | 0,150 s |
| Name aus dem Frame | 0,340 s | 0,306 s |
| heutige Sperre | 0,478 s, 139 gesperrt | 0,372 s, 146 gesperrt |
| falsch vor dem richtigen Akkord | 50/173 | 53/174 |
| Noten nach 200 ms | 0,74 | 0,83 |
| weite Regel, nur schon gesperrte Wechsel | 0,381 s | 0,364 s |
| weite Regel, falsch vor dem Label | 39/173 | 47/174 |

Der Pickup ist das klarere Signal. Die Sperre ist früher, die falschen Sperren fallen nicht. Die weite Regel senkt die falschen Namen auf dem Pickup nicht.

## Guitar-TECHS, Spieler 1

Ibanez PF300, Direktaufnahme und derselbe Durchgang über Orange CR-60 mit SM57. Nur Fenster, deren gehaltene MIDI-Noten genau einen Dur- oder Moll-Dreiklang bilden.

| | Direkt | Amp |
|---|---:|---:|
| angeschlagene Wechsel | 273 | 272 |
| Name aus dem Frame | 0,175 s | 0,175 s |
| Akkordtöne nach 200 ms | 0,80 | 0,81 |
| heutige Sperre | 0,400 s, 169 gesperrt | 0,412 s, 165 gesperrt |
| im 4-s-Fenster nie gesperrt | 104 | 107 |
| falsch vor dem richtigen Akkord | 139/273 | 151/272 |
| weite Regel, nur schon gesperrte Wechsel | 0,261 s | 0,263 s |
| weite Regel, falsch vor dem Label | 15/273 | 17/272 |

Der Frame nennt den Akkord nach etwa 0,18 s. Die Sperre folgt oft nicht. Direkt bleiben 21 der 104 ungesperrten Wechsel auf dem vorherigen Akkord, 83 gehen auf einen falschen und kommen im Fenster nicht zum richtigen. Der Amp ist etwa 0,01 s langsamer.

Die weite Regel sieht auf diesen Anschlägen besser aus. Auf dem GuitarSet-Pickup bleibt sie bei 47/174 falsch. Deshalb bleibt sie draußen.

## Verworfen

- Vorsichtige Frühregel mit eigener Terz: langsamer, nicht übernommen.
- Weite Frühregel ohne Terz: auf dem Mikrofon etwas früher, falsche Namen bleiben, nicht übernommen.
- Weichere Bestätigung und niedrigere Neuheit: früher gemessen, falsche Sprünge stiegen, nicht übernommen.
- Guitar-TECHS P3: musikalische Ausschnitte, vor allem Arpeggio und Lead, nicht für die Sperrmessung verwendet.

## Offen

Eigene Aufnahmen fehlen: dieselbe Akkordfolge einmal direkt oder clean, einmal über den Amp. Der vorbereitete Take liegt unter `../pedalbeat-data/bass-follow-guitar/takes/clock/`. Solange diese Messung fehlt, bleiben die Plugin-Schwellen unverändert.
