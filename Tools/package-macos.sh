#!/usr/bin/env bash
# Builds the macOS installers: signed .pkg files that put everything in place, ready to play (no import).
# Two editions, each in its own folder (docs/rights.md):
#
#   build/package/free/      only content PedalBeat may ship: the app (its own factory songs, only the
#                            CC0 / CC BY percussion kits in the plug-in) and the CC0 / CC BY sampled kits
#   build/package/license/   everything, also content under other licenses (MIDI Songs, bb Songs, bb Kits,
#                            the kits with World Percussion samples): for own use, not to hand out
#
# Each folder has:
#   PedalBeat-<v>.pkg                  the app with its AUv3 plug-in → /Applications
#   PedalBeat-MIDI-Songs-<v>.pkg       (license) the songs with their own drums, bass and percussion
#   PedalBeat-bb-Songs-<v>.pkg         (license) the bb beats and the songs' bb versions (bass, percussion)
#   PedalBeat-Kits-<v>.pkg             PedalBeat's sampled kits (free: only CC0 / CC BY, by each kit's manifest)
#   PedalBeat-bb-Kits-<v>.pkg          (license) the kits decoded from bb drumsets
#   PedalBeat-Complete-<v>.pkg         all of the above in one installer (each part can be deselected)
#   PedalBeat-Uninstall-<v>.pkg        removes the app and the installed content (the user's own data optional)
#   Content/Songs/*.pbcp, Content/Kits/*.pbkit, Content/BassKits/*.pbkit (the app downloads the free kits on
#                                      demand from the GitHub release, Tools/publish-kits.sh)
#                                      the same content as plain files (no installer), e.g. to import
#                                      by hand, copy to an iPad or to another Mac; the same split per edition
#
# Content goes to /Library/Application Support/PedalBeat (Songs/*.pbcp, Kits/*.pbkit), which the sandboxed
# app and plug-in read at launch (InstalledContent; read-only entitlement). The import stays for the
# user's own MIDI files, .BBS cards and kits.
#
# Usage: ./Tools/package-macos.sh
#   EDITIONS="free"     only one edition (default: "free license")
#   NOTARIZE=1          notarize and staple every installer (needs `xcrun notarytool store-credentials`)
#   REBUILD_SONGPACK=1  rebuild both song packs first (Tools/build-songpack.sh)
#   PEDALBEAT_DATA=<path> if pedalbeat-data is not next to this repo
#   ICLOUD=1 PEDALBEAT_PROFILE_APP=<name> PEDALBEAT_PROFILE_AU=<name>
#                       the setlists in iCloud on the Mac too (SetlistCloud): adds the iCloud key-value entitlement
#                       and signs with these Developer ID provisioning profiles (com.pedalbeat.app and
#                       com.pedalbeat.app.au, iCloud enabled). Without a profile macOS would stop an app that has
#                       the entitlement, so it is left out by default.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

SCHEME="PedalBeat-macOS"
TEAM="C9LBGZNZ6P"
SIGN_ID="Developer ID Application: Petar Gerov (${TEAM})"
INSTALLER_ID="Developer ID Installer: Petar Gerov (${TEAM})"
VERSION="$(grep -E '^\s*MARKETING_VERSION:' project.yml | head -1 | awk '{print $2}' | tr -d '"')"
VERSION="${VERSION:-1.0}"
PACKAGE_DIR="${ROOT}/build/package"
EDITIONS="${EDITIONS:-free license}"
APP_NAME="PedalBeat"
NOTARY_PROFILE="${NOTARY_PROFILE:-PedalBeat}"
DATA="${PEDALBEAT_DATA:-$ROOT/../pedalbeat-data}"
CONTENT_ROOT="/Library/Application Support/PedalBeat"

MIDI_PACK="$ROOT/Extension/Resources/Content/SongPack.pbcp"
BB_PACK="$ROOT/build/content/bb Songs.pbcp"

echo "==> Fetching Solitito / ONNX Runtime assets (if needed)"
"$ROOT/Tools/fetch-solitito.sh"

if [[ ! -f "$MIDI_PACK" || "${REBUILD_SONGPACK:-0}" == "1" ]]; then
  echo "==> Building the song packs"
  "$ROOT/Tools/build-songpack.sh"
elif [[ ! -f "$BB_PACK" ]]; then
  echo "==> Building the song packs (bb Songs is missing)"
  SKIP_LANEEXTRACT=1 "$ROOT/Tools/build-songpack.sh"
fi
for p in "$MIDI_PACK" "$BB_PACK"; do
  [[ -f "$p" ]] && echo "==> $(basename "$p"): $(du -h "$p" | cut -f1) from $(date -r "$p" '+%Y-%m-%d %H:%M')"
done

echo "==> Regenerating Xcode project"
if command -v xcodegen >/dev/null; then
  xcodegen generate
fi

# Finder may write a .DS_Store into the folder while it is open there: retry the removal a few times.
for _ in 1 2 3 4 5; do rm -rf "${PACKAGE_DIR}" 2>/dev/null && break; sleep 1; done
[[ -e "${PACKAGE_DIR}" ]] && find "${PACKAGE_DIR}" -name .DS_Store -delete
KIT_LICENSE=(python3 -I "$ROOT/Tools/kit-license.py")

# One edition: free or license (see the top). Sets BUILD_DIR, ARCHIVE, COMPONENTS for the steps below.
package_edition() {
EDITION="$1"
FREE=$([[ "${EDITION}" == "free" ]] && echo YES || echo NO)
BUILD_DIR="${PACKAGE_DIR}/${EDITION}"
ARCHIVE="${BUILD_DIR}/PedalBeat.xcarchive"
COMPONENTS="${BUILD_DIR}/components"
echo
echo "==> Edition: ${EDITION}"
echo "==> Archiving ${SCHEME} (Developer ID)"
mkdir -p "${BUILD_DIR}" "${COMPONENTS}"
if [[ "${ICLOUD:-0}" == "1" ]]; then
  : "${PEDALBEAT_PROFILE_APP:?ICLOUD=1 needs PEDALBEAT_PROFILE_APP (Developer ID profile of com.pedalbeat.app with iCloud)}"
  : "${PEDALBEAT_PROFILE_AU:?ICLOUD=1 needs PEDALBEAT_PROFILE_AU (Developer ID profile of com.pedalbeat.app.au with iCloud)}"
  echo "==> iCloud setlists: key-value entitlement, profiles ${PEDALBEAT_PROFILE_APP} / ${PEDALBEAT_PROFILE_AU}"
  for ent in App/PedalBeat-macOS.entitlements Extension/PedalBeatAU-macOS.entitlements; do
    /usr/libexec/PlistBuddy -c "Delete :com.apple.developer.ubiquity-kvstore-identifier" "${ent}" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Add :com.apple.developer.ubiquity-kvstore-identifier string ${TEAM}.com.pedalbeat.app" "${ent}"
  done
  trap 'git -C "${ROOT}" checkout -- App/PedalBeat-macOS.entitlements Extension/PedalBeatAU-macOS.entitlements' EXIT
fi

xcodebuild archive \
  -project PedalBeat.xcodeproj \
  -scheme "${SCHEME}" \
  -configuration Release \
  -archivePath "${ARCHIVE}" \
  -destination "generic/platform=macOS" \
  DEVELOPMENT_TEAM="${TEAM}" \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="${SIGN_ID}" \
  OTHER_CODE_SIGN_FLAGS="--timestamp" \
  ENABLE_HARDENED_RUNTIME=YES \
  PEDALBEAT_PROFILE_APP="${PEDALBEAT_PROFILE_APP:-}" \
  PEDALBEAT_PROFILE_AU="${PEDALBEAT_PROFILE_AU:-}" \
  PEDALBEAT_FREE="${FREE}"

APP="${ARCHIVE}/Products/Applications/${APP_NAME}.app"
APPEX="${APP}/Contents/PlugIns/PedalBeatAU.appex"
if [[ ! -d "${APP}" ]]; then
  echo "Archive did not produce ${APP_NAME}.app" >&2
  find "${ARCHIVE}" -name "*.app" 2>/dev/null || true
  exit 1
fi
# The songs come with their installers, not inside the app; the plug-in must be allowed to read them.
if compgen -G "${APPEX}/Contents/Resources/Content/*.pbcp" >/dev/null; then
  echo "PedalBeatAU.appex still has a built-in song pack (macOS gets it from the MIDI Songs installer)" >&2
  exit 1
fi
# The free app carries only CC0 / CC BY kits (the build phase picks them by their manifest).
if [[ "${FREE}" == "YES" ]] && ! "${KIT_LICENSE[@]}" nonfree "${APPEX}/Contents/Resources/PercKits/"*.pbkit >/dev/null; then
  echo "The free app has kits under other licenses:" >&2
  "${KIT_LICENSE[@]}" nonfree "${APPEX}/Contents/Resources/PercKits/"*.pbkit >&2 || true
  exit 1
fi
for bin in "${APP}" "${APPEX}"; do
  if ! codesign -d --entitlements - "${bin}" 2>/dev/null | grep -q "${CONTENT_ROOT}/"; then
    echo "$(basename "${bin}") may not read ${CONTENT_ROOT} (entitlement missing)" >&2
    exit 1
  fi
done

echo "==> Verifying signature"
codesign --verify --deep --strict --verbose=2 "${APP}"
spctl --assess --type execute --verbose "${APP}" 2>&1 || true

# MARK: Component packages

# The app: fixed in /Applications (not relocated to another copy of PedalBeat.app the user has elsewhere).
APP_ROOT="${COMPONENTS}/app-root"
mkdir -p "${APP_ROOT}"
ditto "${APP}" "${APP_ROOT}/${APP_NAME}.app"
pkgbuild --analyze --root "${APP_ROOT}" "${COMPONENTS}/app.plist" >/dev/null
plutil -replace 0.BundleIsRelocatable -bool NO "${COMPONENTS}/app.plist"
pkgbuild --root "${APP_ROOT}" --component-plist "${COMPONENTS}/app.plist" --install-location /Applications \
  --identifier com.pedalbeat.pkg.app --version "${VERSION}" "${COMPONENTS}/app.pkg" >/dev/null
COMPONENT_IDS=(app)

# <id> <staged root>: content installed into /Library/Application Support/PedalBeat.
content_pkg() {
  local id="$1" root="$2"
  find "${root}" -name .DS_Store -delete
  # No extended attributes (e.g. com.apple.provenance): pkgbuild would ship them as ._ files.
  xattr -cr "${root}"
  chmod -R u=rwX,go=rX "${root}"
  # The same files unpacked next to the installers (Content/Songs, Content/Kits).
  ditto "${root}" "${BUILD_DIR}/Content"
  pkgbuild --root "${root}" --install-location "${CONTENT_ROOT}" --identifier "com.pedalbeat.pkg.${id}" \
    --version "${VERSION}" "${COMPONENTS}/${id}.pkg" >/dev/null
  COMPONENT_IDS+=("${id}")
}

stage="${COMPONENTS}/midisongs-root"
if [[ "${FREE}" == "YES" ]]; then echo "==> Free edition: no MIDI Songs, no bb Songs, no bb Kits"
elif [[ -f "${MIDI_PACK}" ]]; then
  mkdir -p "${stage}/Songs" && cp "${MIDI_PACK}" "${stage}/Songs/MIDI Songs.pbcp"
  content_pkg midisongs "${stage}"
else echo "==> No MIDI Songs pack: no MIDI Songs installer"; fi

stage="${COMPONENTS}/bbsongs-root"
if [[ "${FREE}" == "YES" ]]; then :
elif [[ -f "${BB_PACK}" && "${COPY_BBS:-1}" == "1" ]]; then
  mkdir -p "${stage}/Songs" && cp "${BB_PACK}" "${stage}/Songs/bb Songs.pbcp"
  content_pkg bbsongs "${stage}"
else echo "==> No bb Songs pack (or COPY_BBS=0): no bb Songs installer"; fi

kits_pkg() {   # <id> <source folder> <credits file name>
  local id="$1" src="$2" credits="$3" stage="${COMPONENTS}/$1-root"
  if [[ "${COPY_KITS:-1}" != "1" ]] || ! compgen -G "${src}/*.pbkit" >/dev/null; then
    echo "==> No kits at ${src} (or COPY_KITS=0): no ${id} installer"; return
  fi
  mkdir -p "${stage}/Kits"
  if [[ "${FREE}" == "YES" ]]; then
    # Only CC0 / CC BY kits, and credits written from their manifests.
    "${KIT_LICENSE[@]}" free "${src}"/*.pbkit | while read -r kit; do cp "${kit}" "${stage}/Kits/"; done
    "${KIT_LICENSE[@]}" credits "${stage}/Kits/"*.pbkit > "${stage}/Kits/${credits}"
  else
    cp "${src}"/*.pbkit "${stage}/Kits/"
    [[ -f "${src}/README.md" ]] && cp "${src}/README.md" "${stage}/Kits/${credits}"
  fi
  local count
  count=$(find "${stage}/Kits" -name "*.pbkit" | wc -l | tr -d ' ')
  if [[ "${id}" == "kits" && "${FREE}" == "YES" ]]; then
    KITS_ABOUT="${count} sampled drum kits from CC0 and CC BY sample libraries (credits in the Kits folder)."
  elif [[ "${id}" == "kits" ]]; then
    KITS_ABOUT="${count} sampled drum kits, most from open-licensed sample libraries (credits in the Kits folder)."
  fi
  content_pkg "${id}" "${stage}"
}
# The sampled bass kits (all CC0) are not in the app: it downloads them on demand (Tools/publish-kits.sh). As plain
# files here too, e.g. for an iPad or a Mac without internet (import them like a drum kit).
if compgen -G "${ROOT}/Extension/Resources/BassKits/*.pbkit" >/dev/null; then
  mkdir -p "${BUILD_DIR}/Content/BassKits"
  cp "${ROOT}/Extension/Resources/BassKits/"*.pbkit "${BUILD_DIR}/Content/BassKits/"
  "${KIT_LICENSE[@]}" credits "${BUILD_DIR}/Content/BassKits/"*.pbkit > "${BUILD_DIR}/Content/BassKits/Bass Kits - Credits and Licenses.md"
fi
kits_pkg kits "${DATA}/kits" "PedalBeat Kits - Credits and Licenses.md"
[[ "${FREE}" == "YES" ]] || kits_pkg bbkits "${DATA}/bb-kits" "bb Kits - Read Me.md"

# MARK: Installers (product archives)

title_of() {
  case "$1" in
    app) echo "PedalBeat" ;;
    midisongs) echo "PedalBeat MIDI Songs" ;;
    bbsongs) echo "PedalBeat bb Songs" ;;
    kits) echo "PedalBeat Kits" ;;
    bbkits) echo "PedalBeat bb Kits" ;;
  esac
}
about_of() {
  case "$1" in
    app) echo "The PedalBeat app with its Audio Unit plug-in (PedalBeat Drums, PedalBeat Drums FX), in Applications." ;;
    midisongs) echo "1022 popular songs with their own drums from the MIDI files and 56 own songs, with bass lines and percussion (shaker, tambourine, clap). In the Songs tab as MIDI and OWN." ;;
    bbsongs) echo "240 bb beats (Beats tab, BBS › Genre) and 954 songs played with their bb beat, with the song's bass and percussion. In the Songs tab as BB." ;;
    kits) echo "${KITS_ABOUT}" ;;
    bbkits) echo "12 sampled drum kits from the bb drumsets." ;;
  esac
}
file_of() {
  case "$1" in
    app) echo "PedalBeat-${VERSION}.pkg" ;;
    midisongs) echo "PedalBeat-MIDI-Songs-${VERSION}.pkg" ;;
    bbsongs) echo "PedalBeat-bb-Songs-${VERSION}.pkg" ;;
    kits) echo "PedalBeat-Kits-${VERSION}.pkg" ;;
    bbkits) echo "PedalBeat-bb-Kits-${VERSION}.pkg" ;;
  esac
}

# <output.pkg> <title> <id>...: a signed installer with one choice per component.
product() {
  local out="$1" title="$2"; shift 2
  local res="${COMPONENTS}/res-$(basename "${out}" .pkg)" dist="${COMPONENTS}/$(basename "${out}" .pkg).dist"
  mkdir -p "${res}"
  {
    echo "${title} ${VERSION}"
    echo
    for id in "$@"; do echo "• $(title_of "${id}"): $(about_of "${id}")"; echo; done
    if [[ " $* " != *" app "* ]]; then echo "Needs PedalBeat (PedalBeat-${VERSION}.pkg)."; echo; fi
    if [[ "${FREE}" == "NO" ]]; then
      echo "License edition: also contains content under other licenses (see docs/rights.md). For own use;"
      echo "don't hand it out. The free edition is in build/package/free."
      echo
    fi
    echo "Everything is installed ready to play: no import needed. Songs and kits go to"
    echo "${CONTENT_ROOT} and are there the next time PedalBeat or the plug-in opens."
    echo "To remove PedalBeat again: PedalBeat-Uninstall-${VERSION}.pkg."
    if [[ " $* " == *" app "* ]]; then
      echo
      echo "After installing, open PedalBeat once so macOS registers the plug-in; in Logic, GarageBand,"
      echo "MainStage, AUM or Loopy Pro it is PedalBeat (PdBt). MIDI Settings: assign your footswitch with Learn."
    fi
  } > "${res}/Welcome.txt"
  {
    echo '<?xml version="1.0" encoding="utf-8"?>'
    echo '<installer-gui-script minSpecVersion="2">'
    echo "  <title>${title}</title>"
    echo '  <welcome file="Welcome.txt" mime-type="text/plain"/>'
    echo "  <options customize=\"$([[ $# -gt 1 ]] && echo allow || echo never)\" require-scripts=\"false\" hostArchitectures=\"arm64,x86_64\"/>"
    echo '  <domains enable_localSystem="true"/>'
    echo '  <allowed-os-versions><os-version min="15.0"/></allowed-os-versions>'
    echo '  <choices-outline>'
    for id in "$@"; do echo "    <line choice=\"${id}\"/>"; done
    echo '  </choices-outline>'
    for id in "$@"; do
      echo "  <choice id=\"${id}\" title=\"$(title_of "${id}")\" description=\"$(about_of "${id}" | sed 's/&/\&amp;/g; s/"/\&quot;/g; s/</\&lt;/g')\">"
      echo "    <pkg-ref id=\"com.pedalbeat.pkg.${id}\"/>"
      echo '  </choice>'
    done
    for id in "$@"; do
      echo "  <pkg-ref id=\"com.pedalbeat.pkg.${id}\" version=\"${VERSION}\" onConclusion=\"none\">${id}.pkg</pkg-ref>"
    done
    echo '</installer-gui-script>'
  } > "${dist}"
  productbuild --distribution "${dist}" --package-path "${COMPONENTS}" --resources "${res}" \
    --sign "${INSTALLER_ID}" --timestamp "${out}" >/dev/null
  if [[ "${NOTARIZE:-0}" == "1" ]]; then
    echo "==> Notarizing $(basename "${out}") (profile: ${NOTARY_PROFILE})"
    xcrun notarytool submit "${out}" --keychain-profile "${NOTARY_PROFILE}" --wait
    xcrun stapler staple "${out}"
    xcrun stapler validate "${out}"
  fi
  echo "==> $(basename "${out}")"
}

for id in "${COMPONENT_IDS[@]}"; do product "${BUILD_DIR}/$(file_of "${id}")" "$(title_of "${id}")" "${id}"; done
product "${BUILD_DIR}/PedalBeat-Complete-${VERSION}.pkg" "PedalBeat Complete" "${COMPONENT_IDS[@]}"
[[ "${NOTARIZE:-0}" == "1" ]] || echo "==> Not notarized (set NOTARIZE=1 after configuring notarytool credentials)"

# MARK: Uninstaller

# Payload-free packages that only run Tools/uninstall/<part>/postinstall (no receipt is left behind):
#   app       the app, the installed songs and kits, the installers' receipts (always)
#   userdata  the user's own imports, mixes and settings (sandbox containers; off unless chosen)
for part in app userdata; do
  pkgbuild --nopayload --scripts "$ROOT/Tools/uninstall/${part}" --identifier "com.pedalbeat.pkg.uninstall.${part}" \
    --version "${VERSION}" "${COMPONENTS}/uninstall-${part}.pkg" >/dev/null
done
UNINSTALLER="${BUILD_DIR}/PedalBeat-Uninstall-${VERSION}.pkg"
res="${COMPONENTS}/res-uninstall"
mkdir -p "${res}"
cat > "${res}/Welcome.txt" <<EOF
PedalBeat Uninstaller ${VERSION}

Removes PedalBeat from this Mac:
• the PedalBeat app with its Audio Unit plug-in (Applications)
• the installed songs and kits (${CONTENT_ROOT})

Your own imports (songs, beats, kits), mixes and settings stay, unless you choose "Your PedalBeat data"
under Customize. Projects in Logic, GarageBand, MainStage and others keep their tracks, but PedalBeat
is missing in them until it is installed again.

Quit PedalBeat and close host projects that use it first.
EOF
cat > "${COMPONENTS}/uninstall.dist" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
  <title>PedalBeat Uninstaller</title>
  <welcome file="Welcome.txt" mime-type="text/plain"/>
  <options customize="allow" require-scripts="true" hostArchitectures="arm64,x86_64"/>
  <domains enable_localSystem="true"/>
  <choices-outline>
    <line choice="app"/>
    <line choice="userdata"/>
  </choices-outline>
  <choice id="app" title="PedalBeat, its songs and kits" enabled="false" start_selected="true"
          description="The app with its plug-in and everything the PedalBeat installers put in place.">
    <pkg-ref id="com.pedalbeat.pkg.uninstall.app"/>
  </choice>
  <choice id="userdata" title="Your PedalBeat data" start_selected="false"
          description="Your own imported songs, beats and kits, mixes and settings. Can't be undone.">
    <pkg-ref id="com.pedalbeat.pkg.uninstall.userdata"/>
  </choice>
  <pkg-ref id="com.pedalbeat.pkg.uninstall.app" version="${VERSION}" onConclusion="none">uninstall-app.pkg</pkg-ref>
  <pkg-ref id="com.pedalbeat.pkg.uninstall.userdata" version="${VERSION}" onConclusion="none">uninstall-userdata.pkg</pkg-ref>
</installer-gui-script>
EOF
productbuild --distribution "${COMPONENTS}/uninstall.dist" --package-path "${COMPONENTS}" --resources "${res}" \
  --sign "${INSTALLER_ID}" --timestamp "${UNINSTALLER}" >/dev/null
if [[ "${NOTARIZE:-0}" == "1" ]]; then
  xcrun notarytool submit "${UNINSTALLER}" --keychain-profile "${NOTARY_PROFILE}" --wait
  xcrun stapler staple "${UNINSTALLER}"
fi
echo "==> $(basename "${UNINSTALLER}")"

for _ in 1 2 3 4 5; do rm -rf "${COMPONENTS}" 2>/dev/null && break; sleep 1; done
codesign -dv --verbose=4 "${APP}" 2>&1 | grep -E "Authority|TeamIdentifier" || true
}

for edition in ${EDITIONS}; do
  case "${edition}" in
    free|license) package_edition "${edition}" ;;
    *) echo "Unknown edition: ${edition} (free or license)" >&2; exit 1 ;;
  esac
done

echo
for edition in ${EDITIONS}; do
  echo "Installers ready in ${PACKAGE_DIR}/${edition}:"
  ls -lh "${PACKAGE_DIR}/${edition}"/*.pkg | awk '{print "  " $5 "\t" $NF}'
  if [[ -d "${PACKAGE_DIR}/${edition}/Content" ]]; then
    echo "  Content: $(find "${PACKAGE_DIR}/${edition}/Content" -name "*.pbcp" | wc -l | tr -d ' ') song packs, $(find "${PACKAGE_DIR}/${edition}/Content/Kits" -name "*.pbkit" 2>/dev/null | wc -l | tr -d ' ') kits, $(find "${PACKAGE_DIR}/${edition}/Content/BassKits" -name "*.pbkit" 2>/dev/null | wc -l | tr -d ' ') bass kits ($(du -sh "${PACKAGE_DIR}/${edition}/Content" | cut -f1))"
  fi
done
