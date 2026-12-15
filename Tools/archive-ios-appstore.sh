#!/usr/bin/env bash
# The App Store build of PedalBeat for iPhone and iPad (it runs on Apple Silicon Macs too, "Designed for iPad").
# Only content PedalBeat may ship (docs/rights.md), like the free Mac edition: PEDALBEAT_FREE=YES leaves out the
# MIDI Songs and bb Songs packs and every kit whose manifest isn't CC0 / CC BY. Built from an empty build folder
# (a song pack from an earlier build must not slip in), then checked.
#
# Usage: ./Tools/archive-ios-appstore.sh            archive + check → build/appstore/PedalBeat.xcarchive
#        UPLOAD=1 ./Tools/archive-ios-appstore.sh   … and upload it to App Store Connect (the app record must exist)
# Signing: automatic, with the Apple ID signed in to Xcode (-allowProvisioningUpdates registers the bundle ids and
# makes the profiles, with iCloud key-value storage).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

OUT="${ROOT}/build/appstore"
DD="${OUT}/dd"
ARCHIVE="${OUT}/PedalBeat.xcarchive"
# A build service may still hold files in the old folder: then it is moved aside and removed later.
rm -rf "${OUT}" 2>/dev/null || { mv "${OUT}" "${OUT}.old-$$" && (rm -rf "${OUT}.old-$$" &) ; }
mkdir -p "${OUT}"

xcodegen generate -q
git checkout -- PedalBeat.xcodeproj/xcshareddata/xcschemes/ 2>/dev/null || true

echo "==> Archiving PedalBeat-iOS (PEDALBEAT_FREE=YES)"
xcodebuild archive -scheme PedalBeat-iOS -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath "${DD}" -archivePath "${ARCHIVE}" -allowProvisioningUpdates \
  PEDALBEAT_FREE=YES | grep -E "error:|warning: .*missing|ARCHIVE (SUCCEEDED|FAILED)" || true
[[ -d "${ARCHIVE}" ]] || { echo "error: no archive" >&2; exit 1; }

APP="${ARCHIVE}/Products/Applications/PedalBeat.app"
AU="${APP}/PlugIns/PedalBeatAU.appex"
echo "==> Checking what ships"
fail=0
if find "${APP}" -name "*.pbcp" | grep -q .; then
  echo "error: song packs in the build:"; find "${APP}" -name "*.pbcp"; fail=1
fi
if ! python3 -I Tools/kit-license.py nonfree $(find "${APP}" -name "*.pbkit") >/dev/null; then
  echo "error: kits under another license:"; python3 -I Tools/kit-license.py nonfree $(find "${APP}" -name "*.pbkit") || true; fail=1
fi
for f in "${APP}/PrivacyInfo.xcprivacy" "${AU}/PrivacyInfo.xcprivacy" "${AU}/BasicPitch/LICENSE" \
         "${AU}/BasicPitch/nmp.mlmodelc/coremldata.bin"; do
  [[ -f "$f" ]] || { echo "error: missing ${f#${ARCHIVE}/}"; fail=1; }
done
# The song charts (PedalBeat Pro): only facts about the songs (tempo, meter, key, chords, form, the groove), no notes.
CHARTS="${AU}/Content/SongCharts.json"
if [[ ! -f "${CHARTS}" ]]; then
  echo "error: missing ${CHARTS#${ARCHIVE}/}"; fail=1
elif ! python3 -I -c '
import json, sys
allowed = {"artist", "title", "bpm", "timeSignature", "barTicks", "beatTicks", "root", "profile", "parts", "form",
           "grooveGenre", "groove"}
charts = json.load(open(sys.argv[1]))
bad = [c.get("title", "?") for c in charts if set(c) != allowed or any(set(s) != {"name", "part", "chords"} for s in c["form"])]
sys.exit(1 if bad or not charts else 0)' "${CHARTS}"; then
  echo "error: SongCharts.json holds more than the charts' facts"; fail=1
fi
# Basic Pitch runs on Core ML (since 14.12.2026): no ONNX Runtime, no ONNX models.
if find "${APP}" \( -iname "*onnxruntime*" -o -name "*.onnx" \) | grep -q .; then
  echo "error: ONNX Runtime or ONNX models in the build:"; find "${APP}" \( -iname "*onnxruntime*" -o -name "*.onnx" \); fail=1
fi
[[ "${fail}" == 0 ]] || exit 1
echo "    no song packs; kits: $(find "${APP}" -name "*.pbkit" -exec basename {} \; | sort | tr '\n' ' ')"
echo "    song charts: $(python3 -I -c 'import json,sys; print(len(json.load(open(sys.argv[1]))))' "${CHARTS}")"
echo "    version $(plutil -extract CFBundleShortVersionString raw "${APP}/Info.plist") ($(plutil -extract CFBundleVersion raw "${APP}/Info.plist"))"

if [[ "${UPLOAD:-0}" == "1" ]]; then
  cat > "${OUT}/ExportOptions.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key><string>app-store-connect</string>
	<key>destination</key><string>upload</string>
	<key>signingStyle</key><string>automatic</string>
	<key>teamID</key><string>C9LBGZNZ6P</string>
	<key>uploadSymbols</key><true/>
	<key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST
  echo "==> Uploading to App Store Connect"
  xcodebuild -exportArchive -archivePath "${ARCHIVE}" -exportOptionsPlist "${OUT}/ExportOptions.plist" \
    -exportPath "${OUT}/export" -allowProvisioningUpdates
fi
echo "==> Done: ${ARCHIVE}"
