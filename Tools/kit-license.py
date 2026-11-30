#!/usr/bin/env python3
"""Reads the license from the manifest inside .pbkit files (the `pbkt` chunk of the CAF file).

    python3 -I Tools/kit-license.py free <kit.pbkit>...      prints the kits that are free to ship
    python3 -I Tools/kit-license.py nonfree <kit.pbkit>...   prints the others (exit 1 if there are any)
    python3 -I Tools/kit-license.py credits <kit.pbkit>...   writes a Markdown credits table to stdout

Free to ship: CC0 1.0 and CC BY 4.0 (with the attribution that is in each kit). Everything else
(e.g. "Proprietary — for personal use", "WP proprietary + …") is not. See docs/rights.md.
"""
import json
import os
import struct
import sys

FREE_LICENSES = {"CC0-1.0", "CC-BY-4.0"}


def manifest(path):
    with open(path, "rb") as f:
        if f.read(4) != b"caff":
            return None
        f.read(4)
        while True:
            head = f.read(12)
            if len(head) < 12:
                return None
            kind, size = head[:4], struct.unpack(">q", head[4:])[0]
            if kind == b"pbkt":
                return json.loads(f.read(size))
            if size < 0:
                return None
            f.seek(size, 1)


def is_free(m):
    return bool(m) and (m.get("license") or "").strip() in FREE_LICENSES


def main():
    if len(sys.argv) < 2 or sys.argv[1] not in ("free", "nonfree", "credits"):
        sys.exit(__doc__)
    mode, paths = sys.argv[1], sys.argv[2:]
    kits = [(p, manifest(p)) for p in paths]
    if mode == "free":
        for p, m in kits:
            if is_free(m):
                print(p)
    elif mode == "nonfree":
        bad = [p for p, m in kits if not is_free(m)]
        for p in bad:
            print(p)
        sys.exit(1 if bad else 0)
    else:
        print("# PedalBeat Kits: credits and licenses\n")
        print("Each kit was rendered from the library named below (one-shot samples, the library's default")
        print("microphone mix, Apple Lossless). The credits are also in each kit file and under Manage Kits.\n")
        print("| File | Kit | Author | License | Source |")
        print("|---|---|---|---|---|")
        for p, m in sorted(kits, key=lambda k: (k[1] or {}).get("name", "")):
            m = m or {}
            lic = m.get("license", "")
            if lic == "CC-BY-4.0":
                lic = "[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), modified"
            elif lic == "CC0-1.0":
                lic = "[CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/)"
            print(f"| `{os.path.basename(p)}` | {m.get('name', '')} | {m.get('author', '')} | {lic} | {m.get('source', '')} |")


if __name__ == "__main__":
    main()
