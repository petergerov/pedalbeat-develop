# App Store Submission — PedalBeat (app + AUv3)

Everything to fill in App Store Connect for PedalBeat, in the order App Store Connect asks for it. The sales model and
the reasons behind it: [`docs/app-store.md`](docs/app-store.md). What may ship: [`docs/rights.md`](docs/rights.md).

Platforms: **iPhone and iPad** (iOS / iPadOS 17 or later). The same app runs on **Macs with Apple silicon**
("Designed for iPad", Pricing and Availability › *iPhone and iPad Apps on Apple Silicon Macs*: leave it **on**). The
Mac outside the store keeps the Developer ID installers (GitHub releases of `petergerov/pedalbeat`, free edition).

## Shipping the first release (1.0.0)

1. Raise `CURRENT_PROJECT_VERSION` in `project.yml` for every upload (1.0.0 (15) is the build for the first release);
   `MARKETING_VERSION` stays 1.0.0. A new `MARKETING_VERSION` also raises the Audio Unit's `version` in `project.yml`
   (`major << 16 | minor << 8 | patch`, 1.0.0 = 65536): hosts re-scan the plug-in when it changes.
2. `./Tools/archive-ios-appstore.sh` — archives with `PEDALBEAT_FREE=YES` from an empty build folder and checks it
   (no song pack, only CC0 / CC BY kits, both privacy manifests, Basic Pitch's model and license, no ONNX Runtime).
   It stops on any finding.
3. `UPLOAD=1 ./Tools/archive-ios-appstore.sh` — uploads it (the app record must exist).
4. In App Store Connect: wait for the build (processing ~15 min), TestFlight it on an iPhone, an iPad **and an Apple
   silicon Mac** (TestFlight for Mac installs the iPad app), then attach it to version 1.0.0.
5. Attach both in-app purchases to the version (below), fill everything in this file, **Add for Review**.

## Identity

| Field | Value |
|---|---|
| Name (30) | `PedalBeat: Drum & Bass AUv3` (27) — the search words drum, bass, AUv3 in the name |
| Subtitle (30) | `Plugin & app, led by one pedal` (30); German `Plugin & App für dein Pedal` (27) |
| Bundle ID (app) | `com.pedalbeat.app` |
| Bundle ID (AUv3) | `com.pedalbeat.app.au` |
| App Group | `group.com.pedalbeat.app` (trial and purchase shared with the plug-in) |
| iCloud | key-value storage `$(TeamIdentifierPrefix)com.pedalbeat.app` (setlists) |
| SKU | `pedalbeat-ios` |
| Team | C9LBGZNZ6P (Petar Gerov) |
| Primary language | English (U.S.) |
| Category | Music (secondary: none) |
| Price | Free (Pro is an in-app purchase) |
| Copyright | `2026 Petar Gerov` |

### Content Rights *(required before “Add for Review”)*

App Information › Content Rights › **Yes, it contains, shows or accesses third-party content, and I have the
necessary rights.** What that third-party content is (all of it may be shipped, `docs/rights.md`):

- Sampled kits from CC0 and CC BY sample libraries (Karoryfer Samples, Versilian Studios, FreePats; Studio Acoustic
  from Naked Drums © Wilkinson Audio, CC BY 4.0), credits in the app (Manage Kits) and on the website.
- Basic Pitch by Spotify (Apache 2.0), run by Apple's Core ML; its license in the plug-in. No ONNX Runtime since
  14.12.2026.
- The App Store build has **no** MIDI Songs, no bb content and no kits with BeatBuddy samples (`PEDALBEAT_FREE=YES`,
  checked by the archive script). Open point: the song index (`docs/rights.md`) — rebuild it from own data before
  charging money.

## In-App Purchases (required)

Two non-consumables:

| Product ID | Reference name | Display name | Type | Price |
|---|---|---|---|---|
| `com.pedalbeat.app.pro` | PedalBeat Pro | PedalBeat Pro | Non-Consumable | **9,99 €** at launch, later **14,99 €** |
| `com.pedalbeat.app.trial7` | PedalBeat Pro 7-day Trial | 7-day Trial | Non-Consumable | **Free** (0) |

### How the trial works (in the app)

- Free for good: the built-in songs, the pedal, fills, parts, the Live view, the kits, the Audio Unit in any host,
  Bass Follow while it is beta, importing kits and song packs, editing songs.
- Pro: own MIDI songs (import of MIDI files, folders, `.pedalbeat` files), new setlists and adding to them, the Kit
  Editor, export, pinning a song (Remember for this song). What was made during the trial keeps working after it.
- The trial is the free IAP, as Guideline 3.1.1 asks for time-based trials of non-subscription apps. The Pro sheet
  shows, **before** it starts: 7 days, once per Apple Account, which features lock afterwards, the price of Pro,
  nothing charged automatically. It belongs to the Apple Account: reinstalling or another device can't restart it
  (`ProAccess.trialStart` comes from the trial transaction's date).
- Where: any Pro feature without Pro opens the sheet; Settings › **PedalBeat Pro** shows the state, “Try Pro Free for
  7 Days…” / “About Pro…” and **Restore Purchases**.
- Code: `Core/ProAccess.swift`, `Extension/UI/ProStore.swift`, `Extension/UI/ProView.swift`; testing from Xcode:
  `PedalBeat.storekit` (scheme PedalBeat-iOS › Run › StoreKit Configuration); `PEDALBEAT_TEST_PRO=new|trial|expired`.

### Before you start

- **Agreements, Tax, and Banking › Paid Apps** agreement active, bank account and tax forms done. Without it the
  products stay “Missing Metadata” / can't be sold, even the free trial product.
- Small Business Program (15 %): apply once, it isn't automatic.

### Step 1 — App price: Free

Pricing and Availability › Price: **Free (0)**, all countries. *iPhone and iPad Apps on Apple Silicon Macs*: on.

### Step 2 — Create the two In-App Purchases

Monetization › In-App Purchases › **+** › Non-Consumable, twice, with the IDs above. Product IDs can never be reused,
even after deleting: type them exactly.

### Step 3 — PedalBeat Pro (9,99 € at launch)

- Availability: all countries. Price: 9,99 € (EUR base; let App Store Connect fill the other currencies). Later 14,99 €:
  a **scheduled price change** on the same product, never a new product.
- App Store Localization (English U.S.): Display Name `PedalBeat Pro`; Description (≤ 55):
  `Own MIDI songs, setlists, Kit Editor, export and more` (53).
- German (optional): `PedalBeat Pro` / `Eigene MIDI-Songs, Setlists, Kit Editor, Export`.
- Review Information: screenshot of the Pro sheet (`PEDALBEAT_TEST_PRO=expired`, any Pro feature, e.g. Edit Kit), and
  the note: *“Unlocks own MIDI songs, setlists, the Kit Editor, export and per-song settings for good. Open Settings ›
  PedalBeat Pro, or try any of these features.”*

### Step 3b — 7-day Trial (free)

- Price: **Free**. Display Name `7-day Trial`; Description: `Every Pro feature for 7 days, free, once`.
- Review screenshot: the Pro sheet before the trial (`PEDALBEAT_TEST_PRO=new`), showing the trial terms.
- Review note: *“Free 7-day trial of PedalBeat Pro (Guideline 3.1.1). Settings › PedalBeat Pro › Try Pro Free for 7
  Days. The sheet states the duration, what locks afterwards and the Pro price before it starts; nothing is charged.”*

### Step 4 — Attach both IAPs to the app version (do not submit IAPs alone)

The first IAPs must go to review **with** an app version: version 1.0.0 › *In-App Purchases and Subscriptions* › **+**
› select both › Done. They then show “Waiting for Review” with the version.

#### Promotional image — leave it EMPTY

Import your own MIDI, Tap for fill, hold for chorus, double tap for the ending. PedalBeat plays drums and bass with you, from one pedal, and the bass follows your chords.co

### Step 5 — App Group (Developer Portal)

`group.com.pedalbeat.app` was registered by Xcode (automatic signing, `-allowProvisioningUpdates`) and is on both
`com.pedalbeat.app` and `com.pedalbeat.app.au`. Check in Certificates, Identifiers & Profiles › Identifiers: both App
IDs have **App Groups** (with this group) and **iCloud** (key-value storage) enabled.

### Step 6 — Sandbox testing

- Users and Access › Sandbox › Test Accounts: one tester (a fresh e-mail).
- On the device: Settings › Developer (or App Store) › Sandbox Account: sign in.
- TestFlight build: Pro sheet › Try Pro Free for 7 Days → Pro features open; delete and reinstall → still in the
  trial (Restore Purchases if needed); Get Pro → owned. Sandbox can't shorten the 7 days: test expiry with
  `PEDALBEAT_TEST_PRO=expired` from Xcode.
- Check the plug-in too: GarageBand › Audio Unit Extensions › PedalBeat › a Pro feature — it must agree with the app.

### IAP quick reference

| | Pro | Trial |
|---|---|---|
| ID | `com.pedalbeat.app.pro` | `com.pedalbeat.app.trial7` |
| Type | Non-Consumable | Non-Consumable |
| Price | 9,99 € → 14,99 € | Free |
| Family Sharing | off | off |

### Common mistakes

- A typo in a product ID: the app shows “Loading the price…” forever. IDs are in `ProAccess`.
- Submitting the IAPs on their own before the first app version: reject them back, attach to the version.
- Forgetting the Paid Apps agreement: products never load, not even the free trial.
- An IAP review screenshot that doesn't show the purchase UI.

## Promotional text (170)

> Tap for a fill, hold for the chorus, double tap for the ending. PedalBeat plays drums and bass with you, from one
> pedal, and the bass follows your chords.

(154 characters. Can change any time without review.)

## Description (4000) — English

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
> • Your own MIDI (Pro): import a whole song from one MIDI file. PedalBeat makes the intro, grooves, fills, ending,
> bass line and percussion from it, and finds its verses and choruses, right on your device.
> • Edit any song: which groove and fill plays where.
>
> BASS THAT FOLLOWS (BETA)
> Play a chord and the bass moves with you. It reads the song's chords along with your playing, changes on the beat
> when it knows what comes next, and plays on when you stop.
>
> REAL DRUMS, YOUR SOUND
> • Sampled drum, percussion and bass kits.
> • Kit Editor (Pro): build your own kit from the sounds you like.
> • Remember for this song (Pro): each song keeps its own kit, bass, levels and feel.
>
> ON STAGE
> • Live view with big buttons, readable from a metre away.
> • Setlists (Pro) with a tempo per song, stepped with the pedal or a Program Change.
> • Export (Pro) a setlist, a song or a kit as one file for a bandmate or another device.
> • Audio Mixer in the app: guitar and vocal inputs, AUv3 effects on every channel.
>
> WORKS WITH YOUR RIG
> PedalBeat is an app and an Audio Unit (AUv3) for GarageBand, Logic Pro for iPad, AUM, Loopy Pro and more. MIDI in
> and out, MIDI clock, separate outputs for drums, bass and percussion.
>
> FREE TO PLAY
> Playing is free, also as a plug-in, with Bass Follow while it is in beta. PedalBeat Pro is one purchase, no
> subscription: your own MIDI songs, setlists, the Kit Editor, export and per-song settings. Try Pro free for 7 days.

## Description — German (optional localization)

> PedalBeat spielt Schlagzeug und Bass zu deiner Gitarre: Intro, Grooves, Fills, den Übergang und das Ende.
> Du führst es mit einem Fuß, während du spielst.
>
> EIN PEDAL, DREI BEWEGUNGEN
> • Tippen: Start, dann ein Fill. Jeder Fill landet auf der Eins.
> • Halten: der Übergangs-Fill, dann der nächste Teil, von der Strophe in den Refrain.
> • Doppelt tippen: der Song spielt sein Ende und hört pünktlich auf.
> Jeder MIDI-Fußschalter funktioniert, vom einzelnen Taster bis zum Pedalboard, oder das große Pedal am Bildschirm.
>
> SONGS
> • 177 Songs, für PedalBeat geschrieben, in 19 Stilen von Rock und Blues bis Jazz, Latin und Reggae, in sechs Taktarten.
> • Deine eigenen MIDI-Songs (Pro): Importiere einen ganzen Song aus einer MIDI-Datei. PedalBeat macht daraus Intro,
> Grooves, Fills, Ende, Basslinie und Percussion und findet Strophen und Refrains, direkt auf deinem Gerät.
> • Jeden Song bearbeiten: welcher Groove und welcher Fill wo spielt.
>
> BASS, DER FOLGT (BETA)
> Spiel einen Akkord, und der Bass geht mit. Er liest die Akkorde des Songs mit, wechselt auf dem Schlag, wenn er
> weiß, was kommt, und spielt weiter, wenn du aufhörst.
>
> ECHTE DRUMS, DEIN SOUND
> • Gesampelte Drum-, Percussion- und Bass-Kits.
> • Kit Editor (Pro): Bau dir dein eigenes Kit aus den Klängen, die du magst.
> • Für diesen Song merken (Pro): Jeder Song behält sein Kit, seinen Bass, seine Lautstärken und sein Feeling.
>
> AUF DER BÜHNE
> • Live-Ansicht mit großen Knöpfen, lesbar aus einem Meter Abstand.
> • Setlists (Pro) mit eigenem Tempo pro Song, mit dem Pedal oder per Program Change weitergeschaltet.
> • Export (Pro): eine Setlist, einen Song oder ein Kit als eine Datei, für Bandkollegen oder ein anderes Gerät.
> • Audio-Mixer in der App: Eingänge für Gitarre und Gesang, AUv3-Effekte auf jedem Kanal.
>
> PASST IN DEIN SETUP
> PedalBeat ist eine App und ein Audio Unit (AUv3) für GarageBand, Logic Pro für iPad, AUM, Loopy Pro und mehr.
> MIDI rein und raus, MIDI-Clock, eigene Ausgänge für Drums, Bass und Percussion.
>
> GRATIS SPIELEN
> Spielen ist gratis, auch als Plug-in, mit Bass Follow, solange es Beta ist. PedalBeat Pro ist ein Kauf, kein Abo:
> eigene MIDI-Songs, Setlists, Kit Editor, Export und Einstellungen pro Song. Teste Pro 7 Tage gratis.

German name / subtitle: `PedalBeat: Drum & Bass AUv3` / `Plugin & App für dein Pedal` (27).

## Keywords (100)

English (90): `drum machine,backing track,drummer,beat,guitar,looper,midi,practice,live,audio unit,groove`

German (95): `drumcomputer,begleitung,schlagzeug,beat,gitarre,looper,midi,üben,live,audio unit,groove,drummer`

Don't repeat words from the name or subtitle (drum, bass, AUv3, plugin, app, pedal count already); no competitor names.

## What’s New (version 1.0.0)

> First App Store release.

## URLs (required)

| Field | URL |
|---|---|
| Support URL | `https://petergerov.github.io/pedalbeat/faq.html` — contact: “Feedback and help” (pedalbeat@gerov.com) and Contact in the footer |
| Marketing URL | `https://petergerov.github.io/pedalbeat/` |
| Privacy Policy URL | `https://petergerov.github.io/pedalbeat/privacy.html` |

## App Review Information

- Sign-in required: **No** (no account).
- Contact: your name, phone, e-mail (only Apple sees them).
- Notes:

> PedalBeat is a drum and bass accompaniment for guitar players, controlled by a foot pedal. No pedal is needed to
> review it: the big PEDAL button on screen does the same (tap = start / fill, hold = next part, double tap = ending).
> Pick a song in the list on the left (on iPhone: the song name at the top), then tap the pedal.
>
> Audio Unit: PedalBeat is also an AUv3 instrument. In GarageBand: Tracks › + › Audio Unit Extensions › PedalBeat.
>
> Bass Follow (beta, Bass tab › "Follows my guitar") needs guitar audio on the input or chords from a MIDI keyboard;
> without one, the bass plays the song's own line. Microphone access is asked only when Bass Follow or the Audio
> Mixer uses an input; nothing is recorded.
>
> In-app purchases: playing is free, also as a plug-in. "PedalBeat Pro" (non-consumable) unlocks MIDI import,
> setlists, the Kit Editor, export and per-song settings. "7-day Trial" (non-consumable, free) starts a 7-day trial of
> them from Settings › PedalBeat Pro › Try Pro Free for 7 Days; the sheet states the duration, what locks afterwards
> and the price of Pro before it starts. Restore Purchases is in Settings › PedalBeat Pro.
>
> Import (Pro): the Import button takes the user's own MIDI files; a whole song in one file becomes a PedalBeat song.
>
> Feedback: the app's bottom bar › Feedback opens a mail to pedalbeat@gerov.com (Mail's compose sheet, or the
> address to copy when no mail account is set up); in a host, Settings › Feedback shows the address.

- Attachment: none (optional: a short screen recording of the pedal, `docs/images/web/import-demo.mp4`).

## Age rating (questionnaire)

Answer **None** / **No** everywhere: no violence, no sexual content, no profanity, no drugs, no gambling, no horror,
no medical content; no unrestricted web access (the kit downloads open no browser); no user-generated content
shared with others; no messaging. Result: **4+**.

## App Privacy (nutrition label)

**Data Not Collected.** In App Store Connect: App Privacy › *Do you or your third-party partners collect data from this
app?* → **No**.

Why that is true: no account, no analytics, no ads, no tracking, no crash reporter of our own. Purchases are handled
by Apple. Optional network use: kit downloads from GitHub (a plain download), setlists in the user's own iCloud
(key-value storage). Microphone / input audio is analysed on the device and never stored or sent.

Feedback mails don't change that: the user writes them in their own mail app, optionally, now and then, sees the
added details (version, device model, system, Free / Pro) and sends them to answer a question — Apple's optional
disclosure covers that (not tracking, not advertising, infrequent, optional, not the app's main function, the user
clearly provides it). The privacy policy says what a mail gives us (“When you write to us”).

The privacy manifests agree (`App/PrivacyInfo.xcprivacy`, `Extension/PrivacyInfo.xcprivacy`): no tracking, no collected
data types; required-reason APIs: UserDefaults (CA92.1, and 1C8F.1 for the app group), file timestamp (C617.1),
system boot time (35F9.1).

## Export compliance / App Encryption Documentation

`ITSAppUsesNonExemptEncryption = NO` is in the iOS Info.plist, so uploads don't ask. If asked anyway:

### What type of encryption algorithms does your app implement?

**None of the algorithms mentioned above** — PedalBeat uses no encryption of its own; only Apple's HTTPS for the kit
downloads and iCloud, which is exempt. No documentation to upload.

## Screenshots (required)

Ready in **`marketing/app-store-screenshots/`** (`iphone/`, `ipad/`), made by `./Tools/appstore-screenshots.sh` from
the App Store content (`PEDALBEAT_FREE=YES`: no MIDI Songs, no bb content), with Apple's status bar (9:41, full
battery). Run it again after UI changes; it builds, installs fresh and shoots both devices.

| Device | Size (portrait) | Simulator | Upload under |
|---|---|---|---|
| iPhone 6.9" | 1320 × 2868 | iPhone 17 Pro Max | iPhone › 6.9" Display |
| iPad 13" | 2064 × 2752 | iPad Pro 13-inch (M5) | iPad › 13" Display |

Order (upload in this order; the first three show in search):

| # | File | What it shows |
|---|---|---|
| 1 | `01-play.png` | A song playing: the pedal's parts, the song's form (Verse / Chorus), the transport |
| 2 | `02-live.png` | Live view: the big pedal for the stage |
| 3 | `03-import.png` | Your own MIDI song cut into its pieces (Edit Song, "Open Road", a demo song written for PedalBeat) |
| 4 | `04-bass.png` | Bass: the song's bass line, the bass sound, Follows my guitar (beta) |
| 5 | `05-levels.png` | Drums, bass and percussion levels under the speaker |
| 6 | `06-kit-editor.png` | Kit Editor |
| 7 | `07-mixer.png` | The app's Audio Mixer with reverb and delay |

Smaller iPhones and iPads use these (App Store Connect scales them). The Mac (Designed for iPad) shows the iPad ones.

## Privacy policy (host this at your Privacy Policy URL)

Live at `docs/privacy.html` (published with the website): no personal data, no account, no analytics, no tracking;
data stays on the device and in the host's project; audio input analysed, never recorded or sent; setlists in the
user's iCloud; kit downloads from GitHub; Bluetooth only for MIDI; purchases through Apple, we receive no personal
information about them.

## Reviewer pitfalls (AUv3)

- The reviewer may not find the plug-in: the notes say where (GarageBand › Audio Unit Extensions › PedalBeat).
- Without audio input, Bass Follow seems to do nothing: the notes explain it plays the song's line then.
- The app must make sound on its own: tap the on-screen pedal; no MIDI device needed.
- The Pro sheet must show the trial terms before the trial starts (Guideline 3.1.1) — it does.
- Restore Purchases must be reachable without starting a purchase — Settings › PedalBeat Pro.
- On a Mac (Designed for iPad): resizable window (`UIRequiresFullScreen = NO`), the plug-in in Logic / GarageBand.

## Third-party names

The description names GarageBand, Logic Pro, AUM and Loopy Pro only to say PedalBeat works with them (allowed;
no logos, no “for Loopy Pro” in the name). No other drum machine or pedal brand anywhere in the metadata. The kit
credits name the sample libraries, as their licenses ask.

## Submit checklist

- [x] API key `RH44BPB23R` (credentials stored locally for fastlane); app record `com.pedalbeat.app`, version 1.0.0
- [ ] Paid Apps agreement, banking, tax; Small Business Program
- [x] Both IAPs created, priced, localized (en, de), all territories, review screenshots — Ready to Submit (`fastlane store_setup`)
- [ ] Both IAPs added to the 1.0.0 submission (App Store Connect, with Add for Review)
- [x] Support page has a contact (FAQ › Feedback and help, pedalbeat@gerov.com; in the app: Feedback)
- [x] Privacy policy mentions purchases, feedback mails and iPhone (13.12.2026)
- [ ] Song index replaced (`docs/rights.md`) — before charging money
- [x] Build 1.0.0 (15) uploaded (`fastlane upload`) and attached to version 1.0.0 (build 3 showed a black window on a Mac: fixed in 4; 5: Bass Follow Instant; 6: Bass Follow learns the song as it is played, always Instant; 7: Basic Pitch on Core ML, no ONNX Runtime, 34 MB; 8: Setup no longer freezes with Bass Follow on; 9: songs with their chords, iPhone usability; 10: imported bb songs in the Songs tab again; 11: the song index's songs from the bb Songs pack; 12: pads (beta), cello and contrabass kits; 13: the mixer rewires without stopping the song, Kit Editor level meters; 14: Follow my guitar gets its own card, pads without the bass and Quick/Smooth pad changes, a released MIDI chord stays; 15: the Kit Editor as a list on an iPhone, Setup on an iPhone scrolls as one page)
- [ ] TestFlight on iPhone, iPad and an Apple silicon Mac
- [ ] Sandbox: trial, reinstall, purchase, restore, plug-in agrees
- [x] Screenshots iPhone 6.9" and iPad 13" (`marketing/app-store-screenshots/`)
- [x] Description, keywords, promotional text, URLs, age rating, Content Rights, price free, availability (`fastlane metadata`, `store_setup`)
- [ ] App Privacy: Data Not Collected (App Store Connect, by hand)
- [x] Review notes and contact (`fastlane metadata`)
- [ ] Add for Review
