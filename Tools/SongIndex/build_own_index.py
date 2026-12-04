#!/usr/bin/env python3
"""Builds PedalBeat's own song index, independent of the scraped one (docs/song-index.md, docs/rights.md).

    python3 -I Tools/SongIndex/build_own_index.py [--min-sitelinks 8] [--refresh]

- Which songs: Wikidata (CC0): songs and singles with a performer and at least --min-sitelinks Wikipedia
  articles (a measure of how well known a song is), and a genre PedalBeat has grooves for.
- Tempo (a fact about the song): Wikidata's "tempo" (P1725), else the tempo the current index gives the song
  (Core/SongIndexData.swift; only single values for songs of the own selection, --no-old-index turns it off),
  else the tempo of PedalBeat's own MIDI file of the song (pedalbeat-data/midi-songs/drum_songs/index.json).
  Songs without a tempo are left out.
- Groove: own rules: the song's genre picks a factory genre, its meter (Wikidata P3440 or the MIDI file)
  the kind of groove (straight, 12/8, 3/4, 6/8), and its tempo the closest groove (also at half or double time).

Writes <pedalbeat-data>/song-index/own-index.tsv (title, artist, bpm, genre, groove genre, groove, sources)
and own-index-report.md. Wikidata's answer is cached in wikidata-songs.json (--refresh fetches it again).
The app doesn't use this index yet.
"""
import argparse
import difflib
import json
import math
import os
import re
import sys
import time
import unicodedata
import urllib.parse
import urllib.request
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DATA = Path(os.environ.get("PEDALBEAT_DATA", ROOT.parent / "pedalbeat-data")).resolve()
OUT = DATA / "song-index"
SPARQL = "https://query.wikidata.org/sparql"
USER_AGENT = "PedalBeat-song-index/1.0 (song index builder)"

# Wikidata genre words → (index genre shown in the app, factory genre group). First match wins, so the
# more specific words come first.
GENRE_RULES = [
    (("heavy metal", "thrash", "metal"), "Metal", "Hard Rock & Metal"),
    (("hard rock",), "Rock", "Hard Rock & Metal"),
    (("punk",), "Punk", "Punk"),
    (("reggae", "ska", "dancehall", "rocksteady", "dub"), "Reggae", "Reggae & Ska"),
    (("blues",), "Blues", "Blues"),
    (("bluegrass", "country", "americana", "honky-tonk", "western swing"), "Country", "Country"),
    (("gospel",), "Gospel", "Gospel & Shuffle"),
    (("funk",), "Funk", "Funk"),
    (("bossa nova", "samba", "salsa", "latin", "cumbia", "reggaeton", "mambo", "cha-cha", "bachata", "merengue"),
     "Latin", "Latin"),
    (("jazz", "swing music", "bebop", "big band"), "Jazz", "Jazz"),
    (("hip hop", "hip-hop", "rap", "trap music", "contemporary r&b", "new jack swing"), "Hip-Hop", "Hip-Hop & R&B"),
    (("disco", "soul", "motown", "rhythm and blues", "r&b", "doo-wop"), "Soul", "Disco & Soul"),
    (("house music", "techno", "trance", "drum and bass", "electronic dance", "edm", "eurodance",
      "electro house", "dubstep"), "Electronic", "Electronic"),
    (("folk", "acoustic", "singer-songwriter"), "Folk", "Folk & Acoustic"),
    (("rock", "grunge", "britpop", "indie", "alternative", "new wave", "surf"), "Rock", "Rock"),
    (("pop", "synth", "dance", "electropop", "ballad", "schlager"), "Pop", "Pop"),
]


def norm(s):
    s = unicodedata.normalize("NFKD", s or "").encode("ascii", "ignore").decode().lower()
    s = re.sub(r"\(.*?\)|\[.*?\]", " ", s)
    s = re.sub(r"\b(feat|ft|featuring)\b.*", " ", s)
    s = s.replace("&", " and ")
    s = re.sub(r"[^a-z0-9]+", " ", s)
    s = re.sub(r"^(the|a|an) ", "", s.strip())
    return re.sub(r"\s+", " ", s).strip()


# MARK: Factory grooves

def factory_grooves():
    """{genre group: [(name, tempo, meter)]} from Core/FactoryLibrary.swift (meter: 4/4, 12/8, 3/4, 6/8, …)."""
    src = (ROOT / "Core/FactoryLibrary.swift").read_text()
    meters = {"g12_8": "12/8", "g3_4": "3/4", "g3_4t": "3/4", "g6_8": "6/8", "g5_4": "5/4", "g7_8": "7/8", "g32": "4/4"}
    out = {}
    starts = [m for m in re.finditer(r'GenreDef\(name: "([^"]+)"', src)]
    for i, m in enumerate(starts):
        body = src[m.end(): starts[i + 1].start() if i + 1 < len(starts) else src.find("// MARK: Bass & Drums")]
        out[m.group(1)] = [(n, int(t), meters.get(g, "4/4"))
                           for n, g, t in re.findall(r'Groove\("([^"]+)"(?:, \.(g\w+))?, tempo: (\d+)', body)]
    return out


def pick_groove(grooves, group, bpm, meter):
    """The groove of `group` whose meter fits and whose tempo is closest (also at half or double time)."""
    cands = grooves.get(group) or []
    want = {"3/4": {"3/4"}, "6/8": {"6/8", "12/8"}, "12/8": {"12/8", "6/8"}}.get(meter, {"4/4"})
    fitting = [g for g in cands if g[2] in want]
    if not fitting:
        # Waltzes and 6/8 songs of any genre: the triple-meter grooves.
        fitting = [g for g in grooves.get("Waltz & Triple", []) if g[2] in want] if meter in ("3/4", "6/8") else []
        if fitting:
            group = "Waltz & Triple"
    if not fitting:
        fitting = [g for g in cands if g[2] == "4/4"] or cands
    if not fitting:
        return None

    def distance(g):
        return min(abs(math.log2(bpm * f / g[1])) + (0.25 if f != 1 else 0) for f in (1, 0.5, 2))

    best = min(fitting, key=distance)
    return group, best[0]


# MARK: Sources

def sparql(query, attempts=6):
    url = SPARQL + "?" + urllib.parse.urlencode({"query": query, "format": "json"})
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT, "Accept": "application/sparql-results+json"})
    # The query service may allow only one request a minute: wait and try again.
    for attempt in range(attempts):
        try:
            with urllib.request.urlopen(req, timeout=180) as r:
                return json.load(r)["results"]["bindings"]
        except Exception as e:  # timeouts, 429
            if attempt == attempts - 1:
                raise
            print(f"   Wikidata: {e}; again in 70 s", file=sys.stderr)
            time.sleep(70)


DETAILS = """
SELECT ?s ?title ?links ?bpm ?ts ?year
  (GROUP_CONCAT(DISTINCT ?perfLabel; separator="|") AS ?performers)
  (GROUP_CONCAT(DISTINCT ?genreLabel; separator="|") AS ?genres) WHERE {{
  {select}
  ?s rdfs:label ?title FILTER(LANG(?title) = "en")
  ?perf rdfs:label ?perfLabel FILTER(LANG(?perfLabel) = "en")
  OPTIONAL {{ ?s wdt:P136 ?g . ?g rdfs:label ?genreLabel FILTER(LANG(?genreLabel) = "en") }}
  OPTIONAL {{ ?s wdt:P1725 ?bpm }}
  OPTIONAL {{ ?s wdt:P3440 ?tsItem . ?tsItem rdfs:label ?ts FILTER(LANG(?ts) = "en") }}
  OPTIONAL {{ ?s wdt:P577 ?date . BIND(YEAR(?date) AS ?year) }}
}} GROUP BY ?s ?title ?links ?bpm ?ts ?year"""


def add_rows(rows, bindings):
    for b in bindings:
        r = {k: v["value"] for k, v in b.items()}
        qid = r["s"].rsplit("/", 1)[-1]
        prev = rows.get(qid)
        if prev:  # several dates, tempos or meters: keep the first, add what is new
            prev["bpm"] = prev.get("bpm") or r.get("bpm")
            prev["ts"] = prev.get("ts") or r.get("ts")
            prev["year"] = min(filter(None, [prev.get("year"), r.get("year")]), default=None)
            continue
        r["qid"] = qid
        rows[qid] = r


def fetch_wikidata(min_links, partial, below=1000, rows=None):
    """Songs and singles with a performer and min_links ≤ sitelinks < below, in bands of sitelinks. A band that
    is too big for one query (timeouts) is fetched as IDs first, then in batches of 400. Each band and batch is
    saved to `partial` at once, so an interrupted run goes on from there."""
    done = json.loads(partial.read_text()) if partial.exists() else {"bands": {}, "rows": rows or {}, "pending": {}}
    done.setdefault("pending", {})
    rows = done["rows"]
    edges = sorted({min_links, *[n for n in (3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 14, 16, 20, 30) if min_links < n < below], below})
    bands = [b for b in zip(edges, edges[1:]) if f"{b[0]}-{b[1]}" not in done["bands"]]
    def save():
        partial.write_text(json.dumps(done, ensure_ascii=False))
    for i, (lo, hi) in enumerate(bands):
        band = f"{lo}-{hi}"
        if i:
            time.sleep(65)
        print(f"==> Wikidata: songs with {lo}–{hi - 1} Wikipedia articles", flush=True)
        if band not in done["pending"]:
            select = f"""VALUES ?type {{ wd:Q7366 wd:Q134556 }}
  ?s wdt:P31 ?type ; wdt:P175 ?perf ; wikibase:sitelinks ?links .
  FILTER(?links >= {lo} && ?links < {hi})"""
            try:
                add_rows(rows, sparql(DETAILS.format(select=select), attempts=2))
                done["bands"][band] = time.strftime("%Y-%m-%d %H:%M"); save()
                print(f"   {len(rows)} songs so far", flush=True)
                continue
            except Exception as e:
                print(f"   too big for one query ({e}): IDs first, then batches", flush=True)
                time.sleep(65)
                ids = sparql(f"""SELECT DISTINCT ?s WHERE {{ VALUES ?type {{ wd:Q7366 wd:Q134556 }}
  ?s wdt:P31 ?type ; wdt:P175 ?p ; wikibase:sitelinks ?l . FILTER(?l >= {lo} && ?l < {hi}) }}""")
                done["pending"][band] = [b["s"]["value"].rsplit("/", 1)[-1] for b in ids]
                save()
        pending = done["pending"][band]
        while pending:
            batch, rest = pending[:400], pending[400:]
            time.sleep(65)
            values = " ".join("wd:" + q for q in batch)
            select = f"""VALUES ?s {{ {values} }}
  ?s wdt:P175 ?perf ; wikibase:sitelinks ?links ."""
            add_rows(rows, sparql(DETAILS.format(select=select)))
            pending = done["pending"][band] = rest
            save()
            print(f"   {len(rows)} songs so far, {len(rest)} of this band to go", flush=True)
        done["pending"].pop(band, None)
        done["bands"][band] = time.strftime("%Y-%m-%d %H:%M"); save()
    return list(rows.values())


def meter_of(label):
    label = (label or "").lower()
    if "3/4" in label or "triple" in label or "waltz" in label:
        return "3/4"
    if "6/8" in label or "compound duple" in label:
        return "6/8"
    if "12/8" in label:
        return "12/8"
    return "4/4" if label else None


def midi_tempos():
    """{(norm title, norm artist): (bpm, meter)} from PedalBeat's own MIDI files of songs."""
    path = DATA / "midi-songs/drum_songs/index.json"
    if not path.exists():
        return {}
    out = {}
    for e in json.loads(path.read_text()):
        if e.get("bpm"):
            out[(norm(e["title"]), norm(e["artist"]))] = (float(e["bpm"]), e.get("time_signature"))
    return out


GROUP_GENRE = {"Rock": "Rock", "Hard Rock & Metal": "Metal", "Pop": "Pop", "Funk": "Funk", "Blues": "Blues",
               "Jazz": "Jazz", "Latin": "Latin", "Reggae & Ska": "Reggae", "Country": "Country",
               "Hip-Hop & R&B": "Hip-Hop", "Electronic": "Electronic", "Disco & Soul": "Soul", "Punk": "Punk",
               "Folk & Acoustic": "Folk", "Gospel & Shuffle": "Gospel"}


def midi_index():
    """Songs with PedalBeat's own MIDI file (Tools/SongIndex/MIDIIndex → song-index/midi-index.tsv): title, artist,
    bpm and meter from the file, the factory groove most like the song's drums and how alike (0…1)."""
    path = OUT / "midi-index.tsv"
    out = []
    if path.exists():
        for line in path.read_text().splitlines():
            if line.startswith("#"):
                continue
            f = line.split("\t")
            if len(f) >= 7:
                out.append({"title": f[0], "artist": f[1], "bpm": float(f[2]), "meter": f[3], "group": f[4],
                            "groove": f[5], "sim": float(f[6])})
    return out


def old_index_tempos():
    """{(norm title, norm artist): (bpm, genre)} from the current index (Core/SongIndexData.swift)."""
    path = ROOT / "Core/SongIndexData.swift"
    out = {}
    if path.exists():
        for line in path.read_text().splitlines():
            f = line.split("\t")
            if len(f) == 5:
                try:
                    out[(norm(f[0]), norm(f[1]))] = (float(f[2]), f[3])
                except ValueError:
                    pass
    return out


def lookup(table, by_title, title, artists):
    """A value for the title with any of the artists: exact; else the same title with an artist that contains the
    other's name ("Queen" / "Queen & David Bowie"), shares half its words ("Crosby, Stills & Nash" / "… Nash &
    Young") or is spelled nearly the same ("Alannah Miles" / "Alannah Myles")."""
    for a in artists:
        if (title, a) in table:
            return table[(title, a)]
    for other, v in by_title.get(title, []):
        if not other:
            continue
        for a in artists:
            if not a:
                continue
            if other in a or a in other:
                return v
            ow, aw = set(other.split()), set(a.split())
            if len(ow & aw) >= max(1, 0.5 * min(len(ow), len(aw))) or difflib.SequenceMatcher(None, other, a).ratio() >= 0.85:
                return v
    return None


def genre_of(labels):
    text = " | ".join(labels).lower()
    for words, shown, group in GENRE_RULES:
        if any(w in text for w in words):
            return shown, group
    return None


# MARK: Build

def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--min-sitelinks", type=int, default=3)
    ap.add_argument("--refresh", action="store_true", help="fetch from Wikidata again")
    ap.add_argument("--no-old-index", action="store_true", help="don't take tempos from the current index")
    args = ap.parse_args()

    OUT.mkdir(parents=True, exist_ok=True)
    cache = OUT / "wikidata-songs.json"
    partial = OUT / "wikidata-songs.partial.json"
    if args.refresh and partial.exists() and cache.exists():
        partial.unlink()
    if args.refresh or not cache.exists():
        rows = fetch_wikidata(args.min_sitelinks, partial)
        cache.write_text(json.dumps({"min_sitelinks": args.min_sitelinks, "fetched": time.strftime("%Y-%m-%d"),
                                     "license": "CC0 (Wikidata)", "songs": rows}, ensure_ascii=False, indent=1))
        partial.unlink(missing_ok=True)
    else:
        # A lower threshold than the cache has: fetch only the songs below it and add them.
        old = json.loads(cache.read_text())
        if args.min_sitelinks < old.get("min_sitelinks", 6):
            have = {r["qid"]: r for r in old["songs"]}
            rows = fetch_wikidata(args.min_sitelinks, partial, below=old.get("min_sitelinks", 6), rows=have)
            cache.write_text(json.dumps({"min_sitelinks": args.min_sitelinks, "fetched": time.strftime("%Y-%m-%d"),
                                         "license": "CC0 (Wikidata)", "songs": rows}, ensure_ascii=False, indent=1))
            partial.unlink(missing_ok=True)
    data = json.loads(cache.read_text())
    rows = [r for r in data["songs"] if int(r["links"]) >= args.min_sitelinks]
    grooves = factory_grooves()
    tempos = midi_tempos()
    midi_by_title = defaultdict(list)
    for (t, a), v in tempos.items():
        midi_by_title[t].append((a, v))
    old_tempos = {} if args.no_old_index else old_index_tempos()
    old_by_title = defaultdict(list)
    for (t, a), v in old_tempos.items():
        old_by_title[t].append((a, v))
    disagree = []

    entries, skipped = {}, Counter()
    bpm_source = Counter()
    for r in sorted(rows, key=lambda r: -int(r["links"])):
        title = r["title"].strip()
        performers = [p for p in r.get("performers", "").split("|") if p]
        artist = " & ".join(performers[:2])
        key = (norm(title), norm(performers[0]) if performers else "")
        if not key[0] or key in entries:
            skipped["duplicate"] += 1 if key in entries else 0
            continue
        artists = [norm(p) for p in performers]
        old_hit = lookup(old_tempos, old_by_title, key[0], artists) if old_tempos else None
        old, old_genre = old_hit if old_hit else (None, None)
        midi = lookup(tempos, midi_by_title, key[0], artists)
        # The genre: Wikidata's, else the one the current index gives the song (a fact too).
        genre = genre_of([g for g in r.get("genres", "").split("|") if g]) or (genre_of([old_genre]) if old_genre else None)
        if not genre:
            skipped["no genre PedalBeat has grooves for"] += 1
            continue
        meter = meter_of(r.get("ts"))
        bpm, src = None, None
        try:
            bpm = float(r["bpm"]) if r.get("bpm") else None
            src = "wikidata" if bpm else None
        except ValueError:
            bpm = None
        if not bpm and old:
            bpm, src = old, "index"
        if not bpm and midi:
            bpm, src = midi[0], "midi"
        if midi:
            meter = meter or meter_of(midi[1])
        # Sources that don't agree (not even at half or double time): listed in the report.
        values = [(n, v) for n, v in (("wikidata", float(r["bpm"]) if src == "wikidata" else None),
                                      ("index", old), ("midi", midi[0] if midi else None)) if v]
        if len(values) > 1 and any(min(abs(math.log2(values[0][1] * f / v)) for f in (1, 0.5, 2)) > 0.08
                                   for _, v in values[1:]):
            disagree.append(f"{title} — {artist}: " + ", ".join(f"{n} {round(v)}" for n, v in values))
        if not bpm or not (30 <= bpm <= 300):
            skipped["no tempo"] += 1
            continue
        target = pick_groove(grooves, genre[1], bpm, meter or "4/4")
        if not target:
            skipped["no groove"] += 1
            continue
        bpm_source[src] += 1
        entries[key] = {"title": title, "artist": artist, "bpm": round(bpm), "genre": genre[0],
                        "group": target[0], "groove": target[1], "meter": meter or "4/4",
                        "qid": r["qid"], "bpm_source": src, "links": int(r["links"]), "year": r.get("year")}

    # Songs with PedalBeat's own MIDI file: the groove from their drums (better than genre and tempo rules),
    # and the songs not in the Wikidata selection as entries of their own (tempo: the current index's, else the
    # file's; genre: the current index's, else the groove's group).
    midi_added = midi_grooves = 0
    for m in midi_index():
        key = (norm(m["title"]), norm(m["artist"]))
        e = entries.get(key)
        if e is None:
            old_hit = lookup(old_tempos, old_by_title, key[0], [key[1]]) if old_tempos else None
            bpm, src = (old_hit[0], "index") if old_hit else (m["bpm"], "midi")
            genre = (genre_of([old_hit[1]]) if old_hit else None) or (GROUP_GENRE.get(m["group"], "Pop"), m["group"])
            entries[key] = {"title": m["title"], "artist": m["artist"], "bpm": round(bpm), "genre": genre[0],
                            "group": m["group"], "groove": m["groove"], "meter": m["meter"], "qid": "",
                            "bpm_source": src, "links": 0, "year": None}
            bpm_source[src] += 1
            midi_added += 1
        elif m["sim"] >= 0.5:
            e["group"], e["groove"] = m["group"], m["groove"]
            midi_grooves += 1
    print(f"MIDI files: {midi_added} songs added, {midi_grooves} grooves from the drums")

    songs = sorted(entries.values(), key=lambda e: (e["title"].lower(), e["artist"].lower()))
    with (OUT / "own-index.tsv").open("w") as f:
        f.write("# PedalBeat song index: own selection (Wikidata, CC0), tempo from Wikidata or PedalBeat's MIDI\n")
        f.write("# files, groove by own rules. Columns: title, artist, bpm, genre, groove genre, groove, wikidata, bpm source\n")
        for e in songs:
            f.write("\t".join([e["title"], e["artist"], str(e["bpm"]), e["genre"], e["group"], e["groove"],
                               e["qid"], e["bpm_source"]]) + "\n")

    # Report, with the overlap with the current (scraped) index for information only.
    old = set()
    old_src = ROOT / "Core/SongIndexData.swift"
    if old_src.exists():
        for line in old_src.read_text().splitlines():
            f = line.split("\t")
            if len(f) == 5:
                old.add((norm(f[0]), norm(f[1])))
    overlap = sum(1 for e in songs if (norm(e["title"]), norm(e["artist"].split(" & ")[0])) in old)
    by_genre = Counter(e["genre"] for e in songs)
    by_groove = Counter(f'{e["group"]} · {e["groove"]}' for e in songs)
    rep = [
        "# Own song index: report", "",
        f"Built {time.strftime('%Y-%m-%d')} from Wikidata (fetched {data.get('fetched')}), at least "
        f"{args.min_sitelinks} Wikipedia articles per song.", "",
        f"- Wikidata songs considered: {len(rows)}",
        f"- In the index: **{len(songs)}** (tempo from Wikidata {bpm_source['wikidata']}, from the current "
        f"index {bpm_source['index']}, from PedalBeat's MIDI files {bpm_source['midi']})",
        *[f"- Left out, {k}: {v}" for k, v in skipped.most_common() if v],
        f"- From PedalBeat's MIDI files (`midi-index.tsv`): {midi_added} songs added, {midi_grooves} grooves taken "
        f"from the song's drums",
        f"- Also in the current index (same title and artist): {overlap}", "",
        "## Genres", "", *[f"- {g}: {n}" for g, n in by_genre.most_common()], "",
        "## Grooves used most", "", *[f"- {g}: {n}" for g, n in by_groove.most_common(25)], "",
        "## Tempo sources that disagree (not even at half or double time)", "",
        f"{len(disagree)} songs. The first source listed is the one used.", "",
        *[f"- {d}" for d in disagree[:60]], "",
        "## Best known 30", "",
        *[f"- {e['title']} — {e['artist']}, {e['bpm']} BPM, {e['genre']} → {e['group']} · {e['groove']}"
          for e in sorted(songs, key=lambda e: -e["links"])[:30]],
    ]
    (OUT / "own-index-report.md").write_text("\n".join(rep) + "\n")
    print("\n".join(rep[:12]))
    print(f"==> {OUT / 'own-index.tsv'}")


if __name__ == "__main__":
    main()
