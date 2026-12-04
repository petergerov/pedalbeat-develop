#!/usr/bin/env bash
# Uploads the free sampled kits to the GitHub release the app downloads them from (KitDownloads.swift):
# the drum kits (CC0 / CC BY, by each kit's manifest) from pedalbeat-data/kits, the bass kits from
# Extension/Resources/BassKits, their credits, the Solitito chord model, and catalog.json (name, kind, size,
# SHA-256 of each).
# The app lists the catalog's kits it doesn't have under Get More Kits / Get More Basses in the Kit and Bass menus.
#
# Usage: ./Tools/publish-kits.sh            (needs `gh auth login`; replaces files of the same name)
#   REPO=petergerov/pedalbeat-resources TAG=1.0.0     the release (these are the app's defaults)
#   PEDALBEAT_DATA=<path>                   if pedalbeat-data is not next to this repo
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO="${REPO:-petergerov/pedalbeat-resources}"
TAG="${TAG:-1.0.0}"
DATA="${PEDALBEAT_DATA:-${ROOT}/../pedalbeat-data}"
KIT_LICENSE=(python3 -I "${ROOT}/Tools/kit-license.py")
STAGE="${ROOT}/build/kit-release"

rm -rf "${STAGE}" && mkdir -p "${STAGE}"
"${KIT_LICENSE[@]}" free "${DATA}/kits/"*.pbkit | while read -r kit; do cp "${kit}" "${STAGE}/"; done
cp "${ROOT}/Extension/Resources/BassKits/"*.pbkit "${STAGE}/"
# Layer and shaker kits are built into the plug-in: not offered for download.
"${KIT_LICENSE[@]}" catalog "${STAGE}/"*.pbkit > "${STAGE}/catalog.json"
keep=$(python3 -I -c 'import json,sys; print("\n".join(k["file"] for k in json.load(open(sys.argv[1]))["kits"]))' "${STAGE}/catalog.json")
for f in "${STAGE}/"*.pbkit; do grep -qxF "$(basename "$f")" <<<"${keep}" || rm "$f"; done
"${KIT_LICENSE[@]}" credits "${STAGE}/"*.pbkit > "${STAGE}/Kits - Credits and Licenses.md"

# The Solitito chord model (MIT), downloaded by the plug-in when the Solitito Guitar profile first needs it
# (SolititoModel): its files and license, listed in the catalog under "models".
SOLITITO="${ROOT}/ThirdParty/Solitito"
cp "${SOLITITO}/best_model_v2_take6_chords.onnx" "${SOLITITO}/dsp_weights.json" "${STAGE}/"
cp "${SOLITITO}/LICENSE" "${STAGE}/Solitito-LICENSE.txt"
python3 -I - "${STAGE}" <<'PY'
import hashlib, json, os, sys
stage = sys.argv[1]
path = os.path.join(stage, "catalog.json")
catalog = json.load(open(path))
catalog["models"] = []
for name in ("best_model_v2_take6_chords.onnx", "dsp_weights.json"):
    f = os.path.join(stage, name)
    catalog["models"].append({"model": "solitito", "file": name, "bytes": os.path.getsize(f),
                              "sha256": hashlib.sha256(open(f, "rb").read()).hexdigest()})
json.dump(catalog, open(path, "w"), indent=1, ensure_ascii=False)
PY

if ! gh release view "${TAG}" -R "${REPO}" >/dev/null 2>&1; then
  gh release create "${TAG}" -R "${REPO}" --title "PedalBeat ${TAG}: sampled kits" \
    --notes "Sampled drum and bass kits for PedalBeat, from CC0 and CC BY sample libraries (credits in \"Kits - Credits and Licenses.md\"). PedalBeat downloads them on demand (Kit and Bass menus › Download); a .pbkit can also be imported by hand."
fi
gh release upload "${TAG}" -R "${REPO}" --clobber "${STAGE}/catalog.json" "${STAGE}/Kits - Credits and Licenses.md" "${STAGE}/"*.pbkit \
  "${STAGE}/best_model_v2_take6_chords.onnx" "${STAGE}/dsp_weights.json" "${STAGE}/Solitito-LICENSE.txt"
echo "Published $(ls "${STAGE}/"*.pbkit | wc -l | tr -d ' ') kits to https://github.com/${REPO}/releases/tag/${TAG}"
