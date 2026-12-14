# Kit downloads

Status: 03.12.2026. The free sampled kits are downloaded on demand instead of being built into the app.

## What is where

- **GitHub release** [`petergerov/pedalbeat-resources` › 1.0.0](https://github.com/petergerov/pedalbeat-resources/releases/tag/1.0.0)
  (public): the 15 free drum kits (CC0 / CC BY, by each kit's manifest, from `pedalbeat-data/kits`), the 4 bass
  kits (CC0, `Extension/Resources/BassKits`), "Kits - Credits and Licenses.md" and `catalog.json`.
- **catalog.json**: per kit `id`, `name`, `kind` (`drums` / `bass`), `file`, `bytes`, `sha256`, `license`,
  `author`. Layer and shaker kits are not in it (they are built into the plug-in).
- **Not uploaded**: kits under other licenses (the license edition's kits with proprietary World Percussion samples, the bb kits). They stay
  in the license edition's installers only.
- **The app** has one drum kit and one bass kit built in, the defaults: Studio Acoustic (CC BY 4.0, build phase
  "Embed Studio Acoustic Kit", from `Extension/Resources/Kits`, gitignored: copy it from `pedalbeat-data/kits`) and
  Electric Bass ("Embed Electric Bass Kit"). So the synthesized drum kits and basses never show; the other kits
  are downloads (and on a Mac the Kits installer). The synthesized basses aren't offered in the Bass Kit menu (`BassKit.offered`). The macOS Kits installer and the loose `.pbkit` files next to the installers stay as before.

## In the app (`Extension/UI/KitDownloads.swift`)

- The Kit menu (drums: **My Kits**, **Installed**, then **Get More Kits**) and the Bass Kit menu (**Installed**,
  **Get More Basses**) list the catalog's kits that aren't installed,
  each with its size. Picking one downloads it (progress in the menu's label and on the item), checks its SHA-256,
  installs it like a kit picked from Files (`KitManager.importKit`) and switches to it. Manage Kits can remove it.
- The catalog is fetched when a kit menu first appears (`PedalViewModel.loadKitCatalog`); without a connection
  there is no Get More section, and it is asked again a minute later.
- The macOS plug-in has `com.apple.security.network.client` for this; iOS needs nothing.

## Publishing (`Tools/publish-kits.sh`)

```
./Tools/publish-kits.sh                 # REPO=petergerov/pedalbeat-resources TAG=1.0.0 by default
```

Collects the free drum kits and the bass kits in `build/kit-release`, writes `catalog.json` and the credits
(`Tools/kit-license.py catalog` / `credits`), creates the release if it is missing and uploads everything,
replacing files of the same name. A changed kit gets a new checksum in the catalog, so apps download the new file.

## Tests

`PEDALBEAT_TEST_DOWNLOAD=<kit id>[,<kit id>…]` (environment, plug-in in the app's process, `PEDALBEAT_IN_APP=1`
on iOS) downloads those kits after launch. iPad simulator, 03.12.2026: `pedalbeat.world-percussion` and
`pedalbeat.bass-upright` downloaded, checked and installed ("Kit “Upright Bass” installed").

## The Solitito chord model

Since 14.12.2026 the apps carry no ONNX Runtime (Basic Pitch runs on Core ML, `docs/bass-follow.md` 7.10), so the
Solitito model no longer runs or downloads there; what follows is how it worked, and what the tools still use.

Bass Follow's chord model is **Basic Pitch** (`Extension/Resources/BasicPitch/nmp.mlpackage`, the default and the
one that works well): built in. The **Solitito** model (`best_model_v2_take6_chords.onnx` + `dsp_weights.json`,
31 MB, MIT) is not: it is only used by the Solitito Guitar profile, which the UI doesn't offer (only the
`chordTimbre` parameter selects it). When that profile first needs it, the model's worker finds the files missing
and calls `SolititoModel.onMissing`; the plug-in downloads them from the same release (`catalog.json` "models",
checked by SHA-256) into Application Support/PedalBeat/Models/Solitito, and the worker loads them
(`SolititoModel.didInstall`). Tools and RenderTest use `ThirdParty/Solitito`. (Until 14.12.2026 the ONNX Runtime
library stayed in the apps: Basic Pitch needed it too.) `PEDALBEAT_TEST_DOWNLOAD=solitito` downloads the model after launch.

## ONNX Runtime on iOS: once, shared (until 14.12.2026)

Since 14.12.2026 neither app carries ONNX Runtime (51 → 34 MB on iOS). How it was shipped before:

The iOS app builds PedalBeat too (for when iPadOS doesn't list the plug-in to it), so with NuGet's static ONNX
Runtime both the app and the plug-in carried it. `Tools/make-ort-dynamic-ios.sh` (run by `Tools/fetch-solitito.sh`)
links the static archive into a dynamic framework, `ThirdParty/onnxruntime/ios/onnxruntime-dynamic.xcframework`
(device arm64, simulator arm64 + x86_64; gitignored): the app embeds it (PedalBeat.app/Frameworks), the plug-in
links that copy (`LD_RUNPATH_SEARCH_PATHS` @executable_path/../../Frameworks). iPad app 99 → 65 MB (app binary 35 →
9 MB, plug-in 34 → 7.6 MB, ONNX Runtime 17 MB once). The Mac keeps its universal dylib (Intel and Apple silicon).
Simulator, 03.12.2026: PedalBeat runs both out of process (the plug-in) and in the app's process.
