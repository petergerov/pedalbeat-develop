#!/usr/bin/env python3
"""Checks PedalBeat's song forms (Verse / Chorus … from the MIDI's chords) against Ultimate Guitar's chord sheets.

Developer check only: Ultimate Guitar's sheets are their users' work. Nothing of them goes into the app or the repo;
the section lists are kept in ../pedalbeat-data/ultimate-guitar (one JSON per song, fetched once; UG_CACHE overrides).

  python3 Tools/ug-forms/ugforms.py fetch  forms.tsv          # look up each song's most voted chord sheet (cached)
  python3 Tools/ug-forms/ugforms.py compare forms.tsv [b.tsv]  # agreement of the section kinds (and of a second run)
  python3 Tools/ug-forms/ugforms.py label forms.tsv [b.tsv]    # bars named right: each section labelled by the
                                                               # sheet's section whose chords it plays
  python3 Tools/ug-forms/ugforms.py align forms.tsv [b.tsv]    # bars named right: the sheet's chords aligned to
                                                               # the song's bars in order (any key), bar by bar

forms.tsv: "<midi file>\\t<Section(bars) Section(bars) …>" per line, as Tools/ug-forms/FormDump/main.swift prints it (build: see README in ugforms.py).
Song names come from ../pedalbeat-data/midi-songs/midi_map.json.
"""
import html, json, os, re, sys, time, urllib.parse, urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
# The sheets' section lists, kept with the other song data (outside this repo, fetched once).
CACHE = os.environ.get("UG_CACHE") or os.path.join(ROOT, "..", "pedalbeat-data", "ultimate-guitar")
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


def section_words(content):
    """The words sung in each section of a sheet, in the order of `sections` (lowercase, letters only)."""
    out = []
    for line in content.split("\n"):
        if re.match(r"\s*\[(?!/?ch\]|/?tab\])([^\]]+)\]", line):
            out.append([])
            continue
        if not out:
            continue
        text = re.sub(r"\[ch\][^\[]*\[/ch\]", " ", line)
        text = re.sub(r"\[/?tab\]", " ", text)
        words = re.findall(r"[a-zA-Z']+", text.lower())
        # A chord line has no words left; a lyric line has some.
        if len(words) >= 2:
            out[-1] += [w.strip("'") for w in words]
    return out


def plain_title(t):
    """A title to compare: lowercase, without (…) / […] / " - Remastered …" tails, feat., punctuation."""
    t = t.lower()
    t = re.sub(r"\s*[\(\[].*?[\)\]]", "", t)
    t = re.sub(r"\s+-\s+.*$", "", t)
    t = re.sub(r"\b(feat|ft)\.?\s.*$", "", t)
    return re.sub(r"[^a-z0-9]+", " ", t).strip()


def fetch_again(forms_path):
    """A second try for songs whose first search found no sheet with sections: the title without its version tail,
    compared loosely, and up to six versions (by votes) until one marks its sections. Only for MIDIs with lyrics
    (the ones whose sections the sheet's words can label): pass a list of those."""
    names = song_names()
    for f in read_forms(forms_path):
        if f not in names:
            continue
        artist, title = names[f]
        path = cache_path(artist, title)
        old = json.load(open(path)) if os.path.exists(path) else {}
        if (old.get("sections") and len(old["sections"]) >= 3) or old.get("retried"):
            continue
        result = {"artist": artist, "title": title, "sections": None, "searched": True, "retried": True}
        try:
            want = plain_title(title)
            q = urllib.parse.quote(f"{artist} {want}")
            data = store(f"https://www.ultimate-guitar.com/search.php?search_type=title&value={q}")
            hits = [r for r in (data or {}).get("results", []) if r.get("type") == "Chords"
                    and plain_title(r.get("song_name", "")) == want]
            for best in sorted(hits, key=lambda r: -(r.get("votes") or 0))[:6]:
                time.sleep(1.5)
                tab = store(best["tab_url"])
                content = tab["tab_view"]["wiki_tab"]["content"]
                secs = sections(content)
                if len(secs) >= 3:
                    result.update(url=best["tab_url"], votes=best.get("votes"), sections=secs,
                                  words=section_words(content))
                    break
        except Exception as e:  # noqa: BLE001
            result["error"] = str(e)
        json.dump(result, open(path, "w"))
        print(f"{artist} – {title}: {len(result['sections'] or [])} sections", flush=True)
        time.sleep(1.5)


def fetch_text(forms_path):
    """Adds the sung words per section to cached sheets that have sections (one request each, from the stored url)."""
    names = song_names()
    for f in read_forms(forms_path):
        if f not in names:
            continue
        path = cache_path(*names[f])
        if not os.path.exists(path):
            continue
        d = json.load(open(path))
        if not d.get("sections") or not d.get("url") or "words" in d:
            continue
        try:
            tab = store(d["url"])
            d["words"] = section_words(tab["tab_view"]["wiki_tab"]["content"])
        except Exception as e:  # noqa: BLE001
            d["words_error"] = str(e)
        json.dump(d, open(path, "w"))
        print(f"{d['artist']} – {d['title']}: {sum(len(w) for w in d.get('words', []))} words", flush=True)
        time.sleep(1.5)


def song_names():
    """MIDI file name → (artist, title): midi-songs (midi_map.json) and the Lakh training songs (lakh_train/map.json)."""
    songs = json.load(open(MAP))["songs"]
    lakh = os.path.join(os.path.dirname(MAP), "lakh_train", "map.json")
    if os.path.exists(lakh):
        songs = songs + json.load(open(lakh))["songs"]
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
                result["words"] = section_words(tab["tab_view"]["wiki_tab"]["content"])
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
    whole = max(lcs(a, b[r:] + b[:r]) for r in range(len(b))) / max(len(a), len(b))
    # The shorter round played inside the longer (a chorus the sheet writes out with its variations).
    short, long_ = (a, b) if len(a) <= len(b) else (b, a)
    inside = max(lcs(short, long_[r:r + len(short)]) for r in range(len(long_) - len(short) + 1)) / len(short)
    return max(whole, 0.9 * inside if len(short) >= 2 else 0)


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


def sheet_tokens(ug):
    """The sheet as one chord sequence: [(chord, kind)], repeats of a chord in a row once; intro/outro as 'I'."""
    out = []
    for n, ch in ug:
        k = kind(n) or "I"
        for c in ch:
            code = chord_code(c)
            if code and (not out or out[-1][0] != code):
                out.append((code, k))
    return out


def song_tokens(sections):
    """Our song as [(chord, first bar, bars)], a chord held over bars once."""
    out, bar = [], 0
    for _, codes in sections:
        for c in codes:
            if c is not None and out and out[-1][0] == c and out[-1][1] + out[-1][2] == bar:
                out[-1] = (c, out[-1][1], out[-1][2] + 1)
            elif c is not None:
                out.append((c, bar, 1))
            bar += 1
    return out, bar


def align_labels(sections, ug, sung=None):
    """Each bar's kind by the sheet: our sections aligned in order to the sheet's sections by their chord rounds (in
    the key that fits best). Several of ours may fall on one of the sheet's (it writes repeats once: "Verse" for two
    verses), the sheet's start and end are free (the MIDI's form may begin after the intro). Returns the kind per
    bar (None where a section matched nothing) and how well the sheet fits (mean similarity of matched sections).
    sung: per section True / False whether the MIDI's melody sings in it (None: unknown) — a sung section is not the
    sheet's intro / instrumental, an unsung one not its verse / chorus (a riff shared by intro and verse)."""
    sheet = [(kind(n) or "I", cycle(collapse([chord_code(c) for c in ch]))) for n, ch in ug]
    sheet = [(k, p) for k, p in sheet if len(p) >= 1]
    ours = [cycle(collapse(codes)) for _, codes in sections]
    if len(sheet) < 2 or not ours:
        return None, 0
    best = None
    for t in range(12):
        mine = [[((c[0] + t) % 12, c[1]) for c in p] for p in ours]
        n, m = len(mine), len(sheet)
        sim = [[similarity(mine[i], sheet[j][1]) if mine[i] else 0 for j in range(m)] for i in range(n)]
        def gain(i, j):
            g = 2 * sim[i][j] - 1             # > 0 from half alike
            if sung is not None and sung[i] is not None:
                vocal = sheet[j][0] in ("V", "C")
                if vocal and not sung[i]:
                    g -= 0.8
                elif not vocal and sung[i]:
                    g -= 0.5
            return g
        NEG = -1e9
        # S[i][j]: best with our first i sections placed and our i-th on sheet section j-1 (j=0: none yet).
        S = [[NEG] * (m + 1) for _ in range(n + 1)]
        B = [[None] * (m + 1) for _ in range(n + 1)]
        S[0][0] = 0
        for i in range(1, n + 1):
            # Our section unmatched (stays on the same sheet section or before any).
            for j in range(m + 1):
                if S[i - 1][j] - 0.5 > S[i][j]:
                    S[i][j], B[i][j] = S[i - 1][j] - 0.5, (i - 1, j, False)
            for j in range(1, m + 1):
                # From an earlier sheet section: the sheet's start is free, a section skipped later costs a little
                # (several readings fit as well where a riff comes in intro, verse and outro: follow the sheet).
                prev_best, prev_arg = S[i - 1][0], 0
                for q in range(1, j):
                    c = S[i - 1][q] - 0.3 * (j - 1 - q)
                    if c > prev_best:
                        prev_best, prev_arg = c, q
                g = gain(i - 1, j - 1)
                # On to a later sheet section, or the same one again (repeats written once).
                for cand, arg in ((prev_best, prev_arg), (S[i - 1][j], j)):
                    if arg is not None and cand > NEG and cand + g > S[i][j]:
                        S[i][j], B[i][j] = cand + g, (i - 1, arg, True)
        j = max(range(m + 1), key=lambda j: S[n][j])
        if best is None or S[n][j] > best[0]:
            best = (S[n][j], B, j, sim)
    score, B, j, sim = best
    labels, matched = [None] * len(ours), []
    i = len(ours)
    while i > 0 and B[i][j] is not None:
        pi, pj, took = B[i][j]
        if took:
            labels[i - 1] = sheet[j - 1][0]
            matched.append(sim[i - 1][j - 1])
        i, j = pi, pj
    bars = []
    for lab, (_, codes) in zip(labels, sections):
        bars += [lab] * len(codes)
    return bars, (sum(matched) / len(matched) if matched else 0)


def align(paths):
    names = song_names()
    runs = [read_sections(p) for p in paths]
    sums = [[0, 0, 0] for _ in runs]
    shown = 0
    for f in runs[0]:
        if f not in names or not os.path.exists(cache_path(*names[f])):
            continue
        ug = json.load(open(cache_path(*names[f]))).get("sections") or []
        if len({kind(n) for n, _ in ug} - {None}) < 2:
            continue
        line = []
        for i, forms in enumerate(runs):
            ours = forms.get(f)
            if not ours:
                break
            bars, quality = align_labels(ours, ug)
            if bars is None or quality < 0.6:   # the sheet does not fit this MIDI
                break
            right = labelled = b = 0
            for n, codes in ours:
                mine = kind(n) or "I"
                for _ in codes:
                    lab = bars[b] if b < len(bars) else None
                    b += 1
                    if lab and lab != "I" and mine != "I":
                        labelled += 1
                        right += lab == mine
            sums[i][0] += right; sums[i][1] += labelled; sums[i][2] += b
            line.append(f"{right / max(labelled, 1):4.2f}")
        else:
            shown += 1
            print(f"{f[:44]:44} " + "  ".join(line))
    for i, p in enumerate(paths):
        r, l, b = sums[i]
        print(f"== {p}: {shown} songs, bars named as the sheet {r / max(l, 1):.3f} of {l} labelled ({l / max(b, 1):.0%} of {b})")


if __name__ == "__main__":
    if len(sys.argv) >= 3 and sys.argv[1] == "fetch":
        fetch(sys.argv[2])
    elif len(sys.argv) >= 3 and sys.argv[1] == "fetchagain":
        fetch_again(sys.argv[2])
    elif len(sys.argv) >= 3 and sys.argv[1] == "fetchtext":
        fetch_text(sys.argv[2])
    elif len(sys.argv) >= 3 and sys.argv[1] == "align":
        align(sys.argv[2:])
    elif len(sys.argv) >= 3 and sys.argv[1] == "label":
        label(sys.argv[2:])
    elif len(sys.argv) >= 3 and sys.argv[1] == "compare":
        compare(sys.argv[2:])
    else:
        print(__doc__)
