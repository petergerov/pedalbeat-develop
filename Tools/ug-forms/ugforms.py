#!/usr/bin/env python3
"""Checks PedalBeat's song forms (Verse / Chorus … from the MIDI's chords) against Ultimate Guitar's chord sheets.

Developer check only: Ultimate Guitar's sheets are their users' work. Nothing of them goes into the app or the repo;
the section lists are cached in build/ug-cache (ignored by git).

  python3 Tools/ug-forms/ugforms.py fetch  forms.tsv          # look up each song's most voted chord sheet (cached)
  python3 Tools/ug-forms/ugforms.py compare forms.tsv [b.tsv]  # agreement of the section kinds (and of a second run)
  python3 Tools/ug-forms/ugforms.py label forms.tsv [b.tsv]    # bars named right: each section labelled by the
                                                               # sheet's section whose chords it plays

forms.tsv: "<midi file>\\t<Section(bars) Section(bars) …>" per line, as Tools/ug-forms/FormDump/main.swift prints it (build: see README in ugforms.py).
Song names come from ../pedalbeat-data/midi-songs/midi_map.json.
"""
import html, json, os, re, sys, time, urllib.parse, urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CACHE = os.path.join(ROOT, "build", "ug-cache")
MAP = os.path.join(ROOT, "..", "pedalbeat-data", "midi-songs", "midi_map.json")
AGENT = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"


def store(url):
    req = urllib.request.Request(url, headers={"User-Agent": AGENT})
    page = urllib.request.urlopen(req, timeout=30).read().decode("utf-8", "replace")
    m = re.search(r'class="js-store" data-content="([^"]*)"', page)
    return json.loads(html.unescape(m.group(1)))["store"]["page"]["data"] if m else None


def sections(content):
    """[(name, [chords])] from a sheet's text: [Verse 1] … [ch]Am[/ch] …"""
    out = []
    for line in content.split("\n"):
        sec = re.match(r"\s*\[(?!/?ch\]|/?tab\])([^\]]+)\]", line)
        if sec:
            out.append([sec.group(1).strip(), []])
            continue
        chords = re.findall(r"\[ch\]([^\[]+)\[/ch\]", line)
        if chords and out:
            out[-1][1] += chords
    return out


def song_names():
    songs = json.load(open(MAP))["songs"]
    return {os.path.basename(s["midi_file"]): (s["artist"], s["title"]) for s in songs if s.get("midi_file")}


def read_forms(path):
    forms = {}
    for line in open(path):
        if "\t" in line:
            f, form = line.rstrip("\n").split("\t")[:2]
            forms[f] = re.findall(r"([A-Za-z]+(?: [A-Z])?)(?: \d+)?\((\d+)\)", form)
    return forms


def cache_path(artist, title):
    slug = re.sub(r"[^a-z0-9]+", "-", f"{artist} {title}".lower()).strip("-")
    return os.path.join(CACHE, slug + ".json")


def fetch(forms_path):
    os.makedirs(CACHE, exist_ok=True)
    names = song_names()
    for f in read_forms(forms_path):
        if f not in names:
            continue
        artist, title = names[f]
        path = cache_path(artist, title)
        if os.path.exists(path):
            old = json.load(open(path))
            # A sheet without section marks: look at the next ones once.
            if old.get("sections") or old.get("searched") or old.get("error"):
                continue
        result = {"artist": artist, "title": title, "sections": None, "searched": True}
        try:
            q = urllib.parse.quote(f"{artist} {title}")
            data = store(f"https://www.ultimate-guitar.com/search.php?search_type=title&value={q}")
            hits = [r for r in (data or {}).get("results", []) if r.get("type") == "Chords"
                    and r.get("song_name", "").lower() == title.lower()]
            # The most voted sheet that marks its sections (of the three most voted).
            for best in sorted(hits, key=lambda r: -(r.get("votes") or 0))[:3]:
                time.sleep(1.5)
                tab = store(best["tab_url"])
                result["url"] = best["tab_url"]
                result["votes"] = best.get("votes")
                result["sections"] = sections(tab["tab_view"]["wiki_tab"]["content"])
                if len(result["sections"]) >= 3:
                    break
        except Exception as e:  # noqa: BLE001 — a song without a sheet is skipped
            result["error"] = str(e)
        json.dump(result, open(path, "w"))
        print(f"{artist} – {title}: {len(result['sections'] or [])} sections", flush=True)
        time.sleep(1.5)


def kind(name):
    n = name.lower()
    if n.startswith("pre") or "pre-chorus" in n or "prechorus" in n:
        return "O"
    if "chorus" in n or "refrain" in n or n.startswith("hook"):
        return "C"
    if "verse" in n:
        return "V"
    if n.startswith("intro") or n.startswith("outro") or n.startswith("coda") or n.startswith("ending"):
        return None
    return "O"


def kinds(names):
    out = []
    for n in names:
        k = kind(n)
        if k and (not out or out[-1] != k):
            out.append(k)
    return out


def lcs(a, b):
    t = [[0] * (len(b) + 1) for _ in range(len(a) + 1)]
    for i in range(len(a)):
        for j in range(len(b)):
            t[i + 1][j + 1] = t[i][j] + 1 if a[i] == b[j] else max(t[i][j + 1], t[i + 1][j])
    return t[-1][-1]


def score(ours, ug):
    """F1 of the longest common run of kinds (V, C, other), from the end of the sheet's intro on."""
    if not ours or not ug:
        return None
    m = lcs(ours, ug)
    p, r = m / len(ours), m / len(ug)
    return 0 if m == 0 else 2 * p * r / (p + r)


def compare(paths):
    names = song_names()
    runs = [read_forms(p) for p in paths]
    totals = [[] for _ in runs]
    for f in runs[0]:
        if f not in names:
            continue
        path = cache_path(*names[f])
        if not os.path.exists(path):
            continue
        ug = json.load(open(path)).get("sections")
        if not ug:
            continue
        theirs = kinds([n for n, _ in ug])
        line = []
        for i, forms in enumerate(runs):
            ours = kinds([n for n, _ in forms.get(f, [])])
            s = score(ours, theirs)
            if s is None:
                break
            totals[i].append(s)
            line.append(f"{s:4.2f} {''.join(ours)}")
        else:
            print(f"{f[:44]:44}  UG {''.join(theirs):16} " + "  ".join(line))
    for i, p in enumerate(paths):
        t = totals[i]
        if t:
            print(f"== {p}: {len(t)} songs, kinds agree {sum(t) / len(t):.2f}, "
                  f"≥0.8: {sum(1 for x in t if x >= 0.8)}")


NOTES = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}


def chord_code(name):
    """'F#m7/C#' → (6, True); None for no chord."""
    m = re.match(r"\s*([A-G])([#b]?)(.*)", name)
    if not m:
        return None
    root = (NOTES[m.group(1)] + {"#": 1, "b": -1, "": 0}[m.group(2)]) % 12
    rest = m.group(3).split("/")[0]
    minor = rest.startswith("m") and not rest.startswith("maj")
    return root, minor


def collapse(codes):
    out = []
    for c in codes:
        if c is not None and (not out or out[-1] != c):
            out.append(c)
    return out


def cycle(seq):
    """The shortest round that repeats through the progression (C G Am F C G Am F → C G Am F)."""
    for p in range(1, len(seq) + 1):
        if all(seq[i] == seq[i % p] for i in range(len(seq))):
            return seq[:p]
    return seq


def similarity(a, b):
    """Share of the longer of the two rounds they share in order, at the best start of the second (0…1)."""
    a, b = cycle(a), cycle(b)
    if not a or not b:
        return 0
    return max(lcs(a, b[r:] + b[:r]) for r in range(len(b))) / max(len(a), len(b))


def read_sections(path):
    forms = {}
    for line in open(path):
        parts = line.rstrip("\n").split("\t")
        if len(parts) >= 3:
            forms[parts[0]] = [(n, [chord_code(c.split(":")[0]) if not c.startswith("N:") else None
                                    for c in ch.split(" ") for _ in range(max(1, int(c.split(":")[1]) // 4))])
                               for n, ch in json.loads(parts[2])]
    return forms


def label(paths):
    """Each of our sections labelled by the sheet section whose progression it plays (in any key, the best shift
    for the whole song); bars whose kind (Verse / Chorus / other) is the sheet's, of the bars labelled."""
    names = song_names()
    runs = [read_sections(p) for p in paths]
    sums = [[0, 0, 0] for _ in runs]   # bars right, bars labelled, bars
    for f in runs[0]:
        if f not in names or not os.path.exists(cache_path(*names[f])):
            continue
        ug = json.load(open(cache_path(*names[f]))).get("sections") or []
        sheet = [(kind(n), collapse([chord_code(c) for c in ch])) for n, ch in ug]
        sheet = [(k, p) for k, p in sheet if k and len(p) >= 2]
        if not sheet or len({k for k, _ in sheet}) < 2:
            continue
        line = []
        for i, forms in enumerate(runs):
            ours = forms.get(f, [])
            best = None
            for t in range(12):
                total, labels = 0, []
                for n, codes in ours:
                    prog = collapse([((c[0] + t) % 12, c[1]) if c else None for c in codes])
                    scores = {}
                    for k, p in sheet:
                        scores[k] = max(scores.get(k, 0), similarity(prog, p))
                    top = sorted(scores.values(), reverse=True)
                    k = max(scores, key=scores.get)
                    sure = top[0] >= 0.6 and (len(top) == 1 or top[0] - top[1] >= 0.15)
                    labels.append(k if sure else None)
                    total += top[0]
                if best is None or total > best[0]:
                    best = (total, labels)
            right = labelled = bars = 0
            show = []
            for (n, codes), lab in zip(ours, best[1]):
                ours_kind = kind(n) or "O"
                bars += len(codes)
                if lab:
                    labelled += len(codes)
                    right += len(codes) if lab == ours_kind else 0
                show.append(f"{n.split(' ')[0][:2]}{'=' if lab == ours_kind else ('>' + lab if lab else '?')}")
            sums[i][0] += right; sums[i][1] += labelled; sums[i][2] += bars
            line.append(f"{(right / labelled if labelled else 0):4.2f} " + " ".join(show)[:70])
        print(f"{f[:40]:40} " + " | ".join(line))
    for i, p in enumerate(paths):
        r, l, b = sums[i]
        print(f"== {p}: bars named as the sheet {r / max(l, 1):.3f} of {l} labelled ({l / max(b, 1):.0%} of {b})")


if __name__ == "__main__":
    if len(sys.argv) >= 3 and sys.argv[1] == "fetch":
        fetch(sys.argv[2])
    elif len(sys.argv) >= 3 and sys.argv[1] == "label":
        label(sys.argv[2:])
    elif len(sys.argv) >= 3 and sys.argv[1] == "compare":
        compare(sys.argv[2:])
    else:
        print(__doc__)
