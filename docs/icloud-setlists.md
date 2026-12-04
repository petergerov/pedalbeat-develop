# Setlists in iCloud

Status: 04.12.2026. The setlists are the same on every device signed in to the same iCloud account: Mac, iPad,
the PedalBeat app and the plug-in in any host. The local `setlists.json` stays the working copy (offline, and
without iCloud nothing changes). Only the setlists for now; imported songs and kits stay local.

## How

- `SetlistStore` (Core/Setlists.swift): every change stamps the setlist's `modified`; a removed setlist is
  remembered with its date (`deletions`, one year). The file is `{"setlists": [...], "deleted": {...}}`; the old
  array still reads. `merge(remote:deleted:)`: of each setlist the newer copy wins; a deletion newer than the last
  change removes it, a change newer than the deletion brings it back; new setlists come after the ones here.
- `SetlistCloud` (Extension/SetlistCloud.swift): iCloud key-value storage (`NSUbiquitousKeyValueStore`), one key per
  setlist (`setlist.<id>`, its JSON) and per deletion (`deleted.<id>`). At launch it takes iCloud's setlists in and
  sends what is newer here; after a change here it sends it; a change from another device arrives by
  notification, also while PedalBeat runs (the shown setlists and the one playing follow).
- Limits of key-value storage: 1 MB and 1024 keys in all; a setlist is a few KB.

## Entitlement and signing

`com.apple.developer.ubiquity-kvstore-identifier` = `<Team ID>.com.pedalbeat.app`, the same for the app and the
plug-in on iOS and macOS (so they share the setlists).

- **iOS** (in `project.yml`, `App/PedalBeat-iOS.entitlements`, `Extension/PedalBeatAU-iOS.entitlements`): Xcode's
  automatic signing turns iCloud on for `com.pedalbeat.app` and `com.pedalbeat.app.au` when it builds to a device.
  If it asks: Signing & Capabilities › + Capability › iCloud › Key-value storage, for both targets.
- **macOS** (Developer ID): off by default, because macOS stops an app with this entitlement that has no profile
  allowing it. To turn it on:
  1. developer.apple.com › Certificates, Identifiers & Profiles › Identifiers: enable **iCloud** (key-value
     storage is part of it) for `com.pedalbeat.app` and `com.pedalbeat.app.au`.
  2. Profiles › + › **Developer ID** (macOS), one for each of the two identifiers, with the Developer ID
     Application certificate; download and double-click them.
  3. `ICLOUD=1 PEDALBEAT_PROFILE_APP="<profile name of the app>" PEDALBEAT_PROFILE_AU="<profile name of the plug-in>" ./Tools/package-macos.sh`
     adds the entitlement for that build and signs with the profiles.
  Whether Developer ID profiles offer iCloud wasn't confirmed here; Apple's capability table lists iCloud rows
  for Developer ID ([supported capabilities, macOS](https://developer.apple.com/help/account/reference/supported-capabilities-macos)).

## Tested

RenderTest: old file, dates, merge (newer wins, new ones after, the same merge again changes nothing), deletions
(newer removes, older doesn't, a later change brings it back), file round trip. Simulator: starts without iCloud
(local only). Not yet: two real devices.
