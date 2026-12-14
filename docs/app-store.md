# PedalBeat in the App Store

What to fill in App Store Connect, step by step: [`APP_STORE_SUBMISSION.md`](../APP_STORE_SUBMISSION.md). This file:
the plan, the sales model and its reasons.

Plan (12.12.2026): iPhone and iPad first; the same app also downloads and runs on Apple Silicon Macs ("Designed
for iPad", on by default in App Store Connect › Pricing and Availability). The Mac outside the store keeps the
Developer ID installers (GitHub releases of `petergerov/pedalbeat`, free edition only).

## Sales model (12.12.2026)

PedalBeat is sold against the hardware it replaces (a drum pedal costs 150–500 $), not against 5 € drum apps:
"a band at your feet, with the iPhone or iPad you already have and a 30–60 € Bluetooth footswitch".

| Tier | What | Price |
|---|---|---|
| **Free**, for good | The built-in songs, the pedal (tap, hold, double tap), fills, parts, tempo, the Live view, the kits; in the app and as a plug-in in any host (GarageBand, Logic for iPad, AUM, Loopy Pro); **Bass Follow while it is beta** | 0 € |
| **Pro**, one-time (non-consumable) | Own MIDI songs (import), setlists, Kit Editor, export / import, Remember for this song | **14,99 €**, at launch **9,99 €** |
| Pro trial | 7 days of Pro, started in the app with a free in-app purchase (`com.pedalbeat.app.trial7`, 0 €, non-consumable, "7-day Trial"), as Guideline 3.1.1 asks for trials of non-subscription apps. It belongs to the Apple Account: reinstalling or another device can't start it again. After it the free tier keeps working | 0 € |
| Packs (later) | Groove packs per style, sampled kits, bass sounds; only own or freely licensed content | 3,99–6,99 € each |

No subscription. A big new version can be a paid upgrade for earlier buyers. Small Business Program: Apple keeps 15 %.
Marketing: partner links for Bluetooth footswitches on the website.

## Build

`./Tools/archive-ios-appstore.sh` archives `PedalBeat-iOS` with `PEDALBEAT_FREE=YES` from an empty build folder and
checks it: no song pack (MIDI Songs, bb Songs), only CC0 / CC BY kits, both privacy manifests, Basic Pitch's
Core ML model and license, no ONNX Runtime (since 14.12.2026). `UPLOAD=1` uploads it (the app record must exist). Version and build come from `project.yml`
(`MARKETING_VERSION`, `CURRENT_PROJECT_VERSION`): raise the build number for every upload.

## Still to do before the first submission

| What | State |
|---|---|
| App Store Connect API key (Key ID, Issuer ID, `.p8` in `~/.appstoreconnect/private_keys/`), role App Manager | **waiting for the user** |
| App record: name, bundle id `com.pedalbeat.app`, SKU, primary language English | needs the key (or by hand) |
| Paid Apps agreement, banking and tax (needed for the in-app purchase) | **user, in App Store Connect › Business** |
| In-app purchases to create in App Store Connect: `com.pedalbeat.app.pro` "PedalBeat Pro" (non-consumable, 9,99 € at launch, then 14,99 €) and `com.pedalbeat.app.trial7` "7-day Trial" (non-consumable, free) | built in the app (StoreKit 2, `PedalBeat.storekit` for testing); waiting for the API key and the Paid Apps agreement |
| Support page with a way to reach you (the App Store asks for one) | **user: which contact to publish** |
| Screenshots from the App Store build (no MIDI Songs / bb content in them) | to make |
| Song index (`docs/rights.md`): rebuild from own data | open, before charging money |
| Acknowledgements page in the app (Basic Pitch, kit credits) | open |
| Test on an Apple Silicon Mac through TestFlight | after the first upload |
| The Mac installer's plug-in has the same id as the iPad app's (`com.pedalbeat.app.au`): one Mac with both shows it twice | decide |

## Metadata (English, primary language)

Limits: name 30, subtitle 30, promotional text 170, keywords 100, description 4000 characters.

**Name** (27): `PedalBeat: Drum & Bass AUv3`

**Subtitle** (30): `Plugin & app, led by one pedal`

**Promotional text** (154):
> Tap for a fill, hold for the chorus, double tap for the ending. PedalBeat plays drums and bass with you, from one
> pedal, and the bass follows your chords.

**Keywords** (90): `drum machine,backing track,drummer,beat,guitar,looper,midi,practice,live,audio unit,groove`

**Description**:

> PedalBeat plays the drums and the bass for your guitar: intro, grooves, fills, the transition and the ending.
> You lead it with one foot, while you play.
>
> ONE PEDAL, THREE MOVES
> • Tap: start, then a fill. Every fill lands on the one.
> • Hold: the transition fill, then the next part, verse to chorus.
> • Double tap: the song plays its ending and stops on time.
> Any MIDI footswitch works, from a single button to a pedalboard, or the big pedal on the screen.
>
> SONGS
> • 177 songs written for PedalBeat in 19 genres, from rock and blues to jazz, latin and reggae, in six meters.
> • Your own MIDI: import a whole song from one MIDI file. PedalBeat makes the intro, grooves, fills, ending, bass
> line and percussion from it, and finds its verses and choruses, right on your device.
> • Edit any song: which groove and fill plays where.
>
> BASS THAT FOLLOWS (BETA)
> Play a chord and the bass moves with you. It reads the song's chords along with your playing, changes on the beat
> when it knows what comes next, and plays on when you stop.
>
> REAL DRUMS, YOUR SOUND
> • Sampled drum, percussion and bass kits.
> • Kit Editor: build your own kit from the sounds you like.
> • Remember for this song: each song can keep its own kit, bass, levels and feel.
>
> ON STAGE
> • Live view with big buttons, readable from a metre away.
> • Setlists with a tempo per song, stepped with the pedal or a Program Change.
> • Export a setlist, a song or a kit as one file for a bandmate or another device.
> • Audio Mixer in the app: guitar and vocal inputs, AUv3 effects on every channel.
>
> WORKS WITH YOUR RIG
> PedalBeat is an app and an Audio Unit (AUv3) for GarageBand, Logic Pro for iPad, AUM, Loopy Pro and more. MIDI in
> and out, MIDI clock, separate outputs for drums, bass and percussion.
>
> Free to play, also as a plug-in, with Bass Follow (beta). PedalBeat Pro (one purchase, no subscription) adds your
> own MIDI songs, setlists, the Kit Editor, export and per-song settings; try Pro free for 7 days.

**What's new** (1.0.0): first App Store release.

**Category**: Music. **Age rating**: 4+ (no objectionable content). **Copyright**: 2026 Petar Gerov.

**URLs**: Marketing `https://petergerov.github.io/pedalbeat/` · Support `https://petergerov.github.io/pedalbeat/faq.html`
(needs a contact) · Privacy policy `https://petergerov.github.io/pedalbeat/privacy.html`.

## App Privacy (App Store Connect)

**Data Not Collected.** No tracking, no analytics, no account. Network use: optional kit downloads from GitHub, setlists
through the user's own iCloud (key-value storage). The privacy manifests (`App/PrivacyInfo.xcprivacy`,
`Extension/PrivacyInfo.xcprivacy`) declare only required-reason APIs: UserDefaults (CA92.1), a file's
modification date (C617.1, the build date of its own binary), system boot time (35F9.1, `mach_absolute_time`
between render cycles).

**Export compliance**: `ITSAppUsesNonExemptEncryption = NO` (no encryption beyond Apple's HTTPS).

## Notes for App Review

> PedalBeat is a drum and bass accompaniment for guitar players, controlled by a foot pedal.
> No pedal is needed to review it: the big PEDAL button on screen does the same (tap = start / fill, hold = next
> part, double tap = ending). Pick a song in the list on the left, then tap the pedal.
>
> Audio Unit: PedalBeat is also an AUv3 instrument. In GarageBand: Tracks › + › Audio Unit Extensions › PedalBeat.
>
> Bass Follow (beta, Bass tab › "Follows my guitar") needs guitar audio on the input or chords from a MIDI
> keyboard; without one, the bass plays the song's own line.
>
> Import: the Import button takes the user's own MIDI files (a whole song in one file becomes a full PedalBeat song).
>
> In-app purchase: playing is free, also as a plug-in. "PedalBeat Pro" (non-consumable) unlocks MIDI import,
> setlists, the Kit Editor, export and per-song settings. "7-day Trial" (non-consumable, free) starts a 7-day trial
> of these features from the PedalBeat Pro sheet (Settings › PedalBeat Pro › Try Pro Free for 7 Days); the sheet
> states the duration, what locks afterwards and the price of Pro before the trial starts.
> Restore Purchases is in Settings.

## Screenshots

Required: iPad 13" (2064 × 2752 or 2048 × 2732) and iPhone 6.9" (1320 × 2868); up to 10 each. Taken in the simulator
from the App Store build (`PEDALBEAT_FREE=YES`), so no MIDI Songs or bb content shows. The demo song for the import
shots: `Tools/web-demo/make-demo-song.py` ("Open Road", written for PedalBeat).
