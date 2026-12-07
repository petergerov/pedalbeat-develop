#!/usr/bin/env python3
"""Picks training songs from the Lakh MIDI Dataset (lmd_matched): the best-matching MIDI of each track, the best
known artists first, titles not in midi-songs already; extracts them to ../pedalbeat-data/midi-songs/lakh_train/
with a map (artist, title, file) that ugforms.py reads like midi_map.json.

  python3 Tools/ug-forms/lakhpick.py 3000            # the best known
  python3 Tools/ug-forms/lakhpick.py 2000 --lyrics   # more, only MIDIs with sung words (karaoke files): the songs
                                                     # whose sections the sheet's words can label
"""
import json, os, re, sqlite3, sys, tarfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DATA = os.path.join(ROOT, "..", "pedalbeat-data", "midi-songs")
LAKH = os.path.join(DATA, "lakh_data")
OUT = os.path.join(DATA, "lakh_train")


def slug(s):
    return re.sub(r"[^A-Za-z0-9]+", "_", s).strip("_")[:60]   # file names stay short (opera credits run on)


def lyric_events(data):
    """How many lyric meta events (FF 05) a MIDI file has (a quick scan, no parsing)."""
    return data.count(b"\xff\x05")


def main(n, lyrics=False):
    scores = json.load(open(os.path.join(LAKH, "match_scores.json")))
    db = sqlite3.connect(os.path.join(LAKH, "track_metadata.db"))
    have = {(s["artist"].lower(), s["title"].lower()) for s in json.load(open(os.path.join(DATA, "midi_map.json")))["songs"]}
    old = json.load(open(os.path.join(OUT, "map.json")))["songs"] if os.path.exists(os.path.join(OUT, "map.json")) else []
    have |= {(s["artist"].lower(), s["title"].lower()) for s in old}
    rows = []
    for tid, md5s in scores.items():
        md5, score = max(md5s.items(), key=lambda kv: kv[1])
        if score < 0.7 and not lyrics:
            continue
        r = db.execute("select artist_name, title, artist_familiarity from songs where track_id=?", (tid,)).fetchone()
        if not r or not r[0] or not r[1]:
            continue
        rows.append((r[2] or 0, tid, md5, r[0], r[1]))
    rows.sort(reverse=True)
    picked, seen = [], set()
    for fam, tid, md5, artist, title in rows:
        key = (artist.lower(), re.sub(r"\s*\(.*\)$", "", title).lower())
        if key in seen or key in have:
            continue
        seen.add(key)
        # With --lyrics every version of the track that matches well enough is a candidate (the karaoke file is
        # often not the best-matching one); the first with words in match order is kept.
        versions = ([m for m, sc in sorted(scores[tid].items(), key=lambda kv: -kv[1]) if sc >= 0.6] if lyrics else [md5])
        picked.append({"artist": artist, "title": re.sub(r"\s*\(.*\)$", "", title), "track_id": tid, "md5": md5,
                       "versions": versions,
                       "midi_file": f"lakh_train/{slug(artist)}__{slug(title)}__lmd{md5[:9]}.mid"})
        if len(picked) >= (n * 20 if lyrics else n):   # with --lyrics: candidates, most have no words
            break
    os.makedirs(OUT, exist_ok=True)
    want = {f"lmd_matched/{p['track_id'][2]}/{p['track_id'][3]}/{p['track_id'][4]}/{p['track_id']}/{v}.mid": (p, i)
            for p in picked for i, v in enumerate(p["versions"])}
    got = 0
    rank = {id(p): i for i, p in enumerate(picked)}
    best = {}   # track → (version order, data): the best-matching version that qualifies
    with tarfile.open(os.path.join(LAKH, "lmd_matched.tar.gz"), "r|gz") as tar:
        for m in tar:
            hit = want.get(m.name)
            if hit and m.isfile():
                p, order = hit
                data = tar.extractfile(m).read()
                if lyrics and lyric_events(data) < 50:
                    continue
                if id(p) not in best or order < best[id(p)][0]:
                    best[id(p)] = (order, data, p)
    kept = []
    for key, (order, data, p) in best.items():
        md5 = p["versions"][order]
        p = {k: v for k, v in p.items() if k != "versions"}
        p["md5"] = md5
        p["midi_file"] = re.sub(r"__lmd[0-9a-f]+\.mid$", f"__lmd{md5[:9]}.mid", p["midi_file"])
        kept.append((rank[key], p, data))
    kept.sort(key=lambda x: x[0])
    for _, p, data in kept[:n]:
        with open(os.path.join(DATA, p["midi_file"]), "wb") as f:
            f.write(data)
        got += 1
    picked = old + [p for _, p, _ in kept[:n]]
    picked = [p for p in picked if os.path.exists(os.path.join(DATA, p["midi_file"]))]
    json.dump({"songs": picked}, open(os.path.join(OUT, "map.json"), "w"), indent=1)
    print(f"{got} MIDIs extracted to {OUT} ({len(rows)} matched tracks with a good match)")


if __name__ == "__main__":
    main(int(sys.argv[1]) if len(sys.argv) > 1 else 3000, "--lyrics" in sys.argv)
