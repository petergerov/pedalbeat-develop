#!/usr/bin/env bash
# App Store screenshots: the App Store content (PEDALBEAT_FREE=YES: no MIDI Songs, no bb content, only CC0 / CC BY
# kits) in the simulators the App Store asks sizes for, with a clean status bar (9:41, full battery).
#   iPhone 6.9"  1320 × 2868   iPhone 17 Pro Max
#   iPad 13"     2064 × 2752   iPad Pro 13-inch (M5)
# The import shots use "Open Road", a demo song written for PedalBeat (Tools/web-demo/make-demo-song.py).
#
# Usage: ./Tools/appstore-screenshots.sh   → build/appstore-shots/{iphone,ipad}/NN-name.png
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
OUT="${ROOT}/marketing/app-store-screenshots"
DD="${ROOT}/build/dd-shots"
APP="${DD}/Build/Products/Release-iphonesimulator/PedalBeat.app"
DEMO="${ROOT}/build/Open Road.mid"
BID=com.pedalbeat.app

[[ -d "${APP}" ]] || xcodebuild -scheme PedalBeat-iOS -configuration Release -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "${DD}" CODE_SIGNING_ALLOWED=NO PEDALBEAT_FREE=YES build | grep -E "error:|BUILD (SUCCEEDED|FAILED)"
if find "${APP}" -name "*.pbcp" | grep -q .; then echo "error: song packs in the build" >&2; exit 1; fi
python3 Tools/web-demo/make-demo-song.py "${DEMO}" >/dev/null

device() { xcrun simctl list devices available | grep -F "$1 (" | head -1 | grep -oE '[0-9A-F-]{36}'; }

# name, environment (KEY=value;KEY=value …), seconds to wait
SHOTS=(
  "01-play|PEDALBEAT_DEMO=${DEMO};PEDALBEAT_SHOW=play|30"
  "02-live|PEDALBEAT_SHOW=live,play|26"
  "03-import|PEDALBEAT_DEMO=${DEMO};PEDALBEAT_SHOW=edit|30"
  "04-bass|PEDALBEAT_SHOW=bass,nofollow,play|26"
  "05-levels|PEDALBEAT_SHOW=levels,play|26"
  "06-kit-editor|PEDALBEAT_OPEN_KIT_EDITOR=1|26"
  "07-mixer|PEDALBEAT_OPEN_MIXER=1|26"
)

for spec in "iphone|iPhone 17 Pro Max" "ipad|iPad Pro 13-inch (M5)"; do
  kind=${spec%%|*}; name=${spec#*|}
  dev=$(device "${name}")
  [[ -n "${dev}" ]] || { echo "error: no simulator ${name}" >&2; exit 1; }
  echo "==> ${name} (${dev})"
  xcrun simctl boot "${dev}" 2>/dev/null || true
  xcrun simctl bootstatus "${dev}" -b >/dev/null
  xcrun simctl status_bar "${dev}" override --time "9:41" --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode notSupported --batteryState charged --batteryLevel 100
  xcrun simctl uninstall "${dev}" "${BID}" 2>/dev/null || true
  xcrun simctl install "${dev}" "${APP}"
  # A fresh start: the song list shown, the bass controls folded.
  xcrun simctl spawn "${dev}" defaults write "${BID}" songBrowserHidden -bool false
  xcrun simctl spawn "${dev}" defaults write "${BID}" bassAdvancedShown -bool false
  mkdir -p "${OUT}/${kind}"
  for s in "${SHOTS[@]}"; do
    IFS='|' read -r shot envs wait <<<"${s}"
    xcrun simctl terminate "${dev}" "${BID}" 2>/dev/null || true
    args=(SIMCTL_CHILD_PEDALBEAT_IN_APP=1 SIMCTL_CHILD_PEDALBEAT_TEST_PRO=trial)
    IFS=';' read -ra list <<<"${envs}"
    for e in "${list[@]}"; do args+=("SIMCTL_CHILD_${e}"); done
    env "${args[@]}" xcrun simctl launch "${dev}" "${BID}" >/dev/null
    sleep "${wait}"
    xcrun simctl io "${dev}" screenshot "${OUT}/${kind}/${shot}.png" >/dev/null 2>&1
    echo "    ${shot}: $(sips -g pixelWidth -g pixelHeight "${OUT}/${kind}/${shot}.png" | awk '/pixel/ {printf "%s ", $2}')"
  done
  xcrun simctl terminate "${dev}" "${BID}" 2>/dev/null || true
done
echo "==> ${OUT}"
