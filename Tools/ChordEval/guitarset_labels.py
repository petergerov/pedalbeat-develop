#!/usr/bin/env python3
"""GuitarSet (CC BY 4.0, https://guitarset.weebly.com) chord annotations → ChordEval labels.

For every accompaniment ("comp") recording: <out>/<name>.txt with "start end chord" lines (the
lead-sheet chords, mapped to major / minor; chords without a clear quality are left out), and
<out>/list.txt with "<wav> <labels>" per recording for `chordeval --batch`.

Usage: guitarset_labels.py <guitarset dir> [audio subfolder, default audio_mono-mic]
"""
import json
import os
import sys

MAJOR = {"maj", "7", "maj7", "maj6", "6", "9", "maj9", "sus4", "sus2", "aug"}
MINOR = {"min", "min7", "min6", "hdim7", "dim", "dim7", "min9", "minmaj7"}
NAMES = {"C": "C", "C#": "C#", "Db": "C#", "D": "D", "D#": "Eb", "Eb": "Eb", "E": "E", "F": "F", "F#": "F#",
         "Gb": "F#", "G": "G", "G#": "Ab", "Ab": "Ab", "A": "A", "A#": "Bb", "Bb": "Bb", "B": "B"}


def chord(value: str) -> str | None:
    if ":" not in value:
        return None
    root, rest = value.split(":", 1)
    quality = rest.split("/")[0].split("(")[0]
    if root not in NAMES:
        return None
    if quality in MAJOR:
        return NAMES[root]
    if quality in MINOR:
        return NAMES[root] + "m"
    return None


def main() -> None:
    base = sys.argv[1]
    audio = os.path.join(base, sys.argv[2] if len(sys.argv) > 2 else "audio_mono-mic")
    out = os.path.join(base, "labels")
    os.makedirs(out, exist_ok=True)
    rows = []
    for fn in sorted(os.listdir(os.path.join(base, "annotation"))):
        if not fn.endswith("_comp.jams"):
            continue
        name = fn[:-len(".jams")]
        wav = os.path.join(audio, name + "_mic.wav")
        if not os.path.exists(wav):
            continue
        j = json.load(open(os.path.join(base, "annotation", fn)))
        sheets = [a for a in j["annotations"] if a["namespace"] == "chord"]
        if not sheets:
            continue
        lines = []
        for d in sheets[0]["data"]:                # the first: the instructed (lead sheet) chords
            c = chord(d["value"])
            if c:
                lines.append(f"{d['time']:.3f} {d['time'] + d['duration']:.3f} {c}")
        if lines:
            path = os.path.join(out, name + ".txt")
            with open(path, "w") as fh:
                fh.write("\n".join(lines) + "\n")
            rows.append(f"{wav} {path}")
    with open(os.path.join(out, "list.txt"), "w") as fh:
        fh.write("\n".join(rows) + "\n")
    print(f"{len(rows)} recordings → {out}/list.txt")


if __name__ == "__main__":
    main()
