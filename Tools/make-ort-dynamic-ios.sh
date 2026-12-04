#!/usr/bin/env bash
# Turns NuGet's static iOS ONNX Runtime (ThirdParty/onnxruntime/ios/onnxruntime.xcframework) into a dynamic
# framework, ThirdParty/onnxruntime/ios/onnxruntime-dynamic.xcframework: the iOS app embeds it once and its plug-in
# links the app's copy (@executable_path/../../Frameworks). Linked statically, both binaries carried ONNX Runtime
# (the app builds PedalBeat too, for when iPadOS doesn't list the plug-in to it). Run by Tools/fetch-solitito.sh.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IOS="${ROOT}/ThirdParty/onnxruntime/ios"
SRC="${IOS}/onnxruntime.xcframework"
OUT="${IOS}/onnxruntime-dynamic.xcframework"
MIN_IOS="18.0"
VERSION="1.20.1"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

# <slice> <sdk> <target triple suffix> <archs…>
make_framework() {
  local slice="$1" sdk="$2" variant="$3"; shift 3
  local fw="${WORK}/${slice}/onnxruntime.framework" binaries=()
  mkdir -p "${fw}/Headers"
  for arch in "$@"; do
    local target="${arch}-apple-ios${MIN_IOS}${variant}"
    local thin="${WORK}/${slice}-${arch}.a"
    lipo "${SRC}/${slice}/onnxruntime.framework/onnxruntime" -thin "${arch}" -output "${thin}" 2>/dev/null \
      || cp "${SRC}/${slice}/onnxruntime.framework/onnxruntime" "${thin}"
    xcrun -sdk "${sdk}" clang++ -dynamiclib -target "${target}" \
      -Wl,-all_load "${thin}" -framework Foundation -framework CoreML \
      -install_name @rpath/onnxruntime.framework/onnxruntime \
      -o "${WORK}/${slice}-${arch}.dylib"
    xcrun strip -x "${WORK}/${slice}-${arch}.dylib"
    binaries+=("${WORK}/${slice}-${arch}.dylib")
  done
  lipo -create "${binaries[@]}" -output "${fw}/onnxruntime"
  cp "${SRC}/${slice}/onnxruntime.framework/Headers/"* "${fw}/Headers/"
  local platform; platform=$([[ "${sdk}" == iphoneos ]] && echo iPhoneOS || echo iPhoneSimulator)
  cat > "${fw}/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key><string>en</string>
	<key>CFBundleExecutable</key><string>onnxruntime</string>
	<key>CFBundleIdentifier</key><string>com.pedalbeat.onnxruntime</string>
	<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
	<key>CFBundleName</key><string>onnxruntime</string>
	<key>CFBundlePackageType</key><string>FMWK</string>
	<key>CFBundleShortVersionString</key><string>${VERSION}</string>
	<key>CFBundleVersion</key><string>${VERSION}</string>
	<key>CFBundleSupportedPlatforms</key><array><string>${platform}</string></array>
	<key>MinimumOSVersion</key><string>${MIN_IOS}</string>
</dict>
</plist>
PLIST
}

make_framework ios-arm64 iphoneos "" arm64
make_framework ios-arm64_x86_64-simulator iphonesimulator "-simulator" arm64 x86_64
rm -rf "${OUT}"
xcodebuild -create-xcframework \
  -framework "${WORK}/ios-arm64/onnxruntime.framework" \
  -framework "${WORK}/ios-arm64_x86_64-simulator/onnxruntime.framework" \
  -output "${OUT}" >/dev/null
du -sh "${OUT}"/*/onnxruntime.framework/onnxruntime
