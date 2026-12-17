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
  python3 Tools/ug-forms/ugforms.py forms forms.tsv out.pbforms [midis_dir]
                                                               # sure matches only → local .pbforms (exact names)

forms.tsv: FormDump lines (`<file>\\t<formStartTick>\\t<sha256>\\t<form>\\t<json>`, the JSON
`{sections: [[name, chords, startBar], …], barTicks, words?}`), or the older `<file>\\t<form>\\t<json>`
with a plain sections list. Song names come from ../pedalbeat-data/midi-songs/midi_map.json.
"""
import html, json, os, re, sys, time, urllib.parse, urllib.request
from collections import Counter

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


def parse_forms_line(line):
    """file, form text, optional (formStartTick, hash, sections json). New FormDump: file, tick, hash, form, json.
    formStartTick may be negative (pickup before bar 0)."""
    parts = line.rstrip("\n").split("\t")
    if (len(parts) >= 5 and parts[1].lstrip("-").isdigit()
            and re.fullmatch(r"[0-9a-f]{64}", parts[2] or "")):
        return parts[0], parts[3], int(parts[1]), parts[2], parts[4] if len(parts) > 4 else None
    if len(parts) >= 2:
        return parts[0], parts[1], None, None, parts[2] if len(parts) > 2 else None
    return None, None, None, None, None


def read_forms(path):
    forms = {}
    for line in open(path):
        f, form, *_ = parse_forms_line(line)
        if f and form:
            forms[f] = re.findall(r"([A-Za-z]+(?: [A-Z])?)(?: \d+)?\((\d+)\)", form)
    return forms


def read_forms_meta(path):
    """file → (formStartTick, sha256, form text, sections json or None)."""
    out = {}
    for line in open(path):
        f, form, tick, digest, js = parse_forms_line(line)
        if f and form:
            out[f] = (tick, digest, form, js)
    return out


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


BAR_TICKS = 480 * 4


def forms_payload(js):
    """FormDump JSON: a sections list (legacy, 4/4) or {sections, barTicks?, words?}.
    Returns (sections, words or None, bar ticks)."""
    if not js:
        return [], None, BAR_TICKS
    data = json.loads(js)
    if isinstance(data, list):
        return data, None, BAR_TICKS
    return data.get("sections") or [], data.get("words"), int(data.get("barTicks") or BAR_TICKS)


def read_sections(path):
    forms = {}
    for line in open(path):
        f, _, _, _, js = parse_forms_line(line)
        if f and js:
            rows, _, bar_ticks = forms_payload(js)
            beats = max(bar_ticks // 480, 1)   # the song's own meter (3/4 is 3 beats to the bar)
            forms[f] = [(n, [chord_code(c.split(":")[0]) if not c.startswith("N:") else None
                             for c in ch.split(" ") for _ in range(max(1, int(c.split(":")[1]) // beats))])
                        for n, ch, *_ in rows]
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


def align_sections(sections, ug, sung=None):
    """Align our sections to the sheet's in order (any key). Returns (sheet_index_or_None per our section,
    mean similarity of matched sections). sheet_index is into the original `ug` list."""
    # Keep the original sheet index for exact names; skip empty progressions.
    sheet = [(i, kind(n) or "I", cycle(collapse([chord_code(c) for c in ch]))) for i, (n, ch) in enumerate(ug)]
    sheet = [(i, k, p) for i, k, p in sheet if len(p) >= 1]
    ours = [cycle(collapse(codes)) for _, codes in sections]
    if len(sheet) < 2 or not ours:
        return None, 0
    best = None
    for t in range(12):
        mine = [[((c[0] + t) % 12, c[1]) for c in p] for p in ours]
        n, m = len(mine), len(sheet)
        sim = [[similarity(mine[i], sheet[j][2]) if mine[i] else 0 for j in range(m)] for i in range(n)]
        def gain(i, j):
            g = 2 * sim[i][j] - 1             # > 0 from half alike
            if sung is not None and sung[i] is not None:
                vocal = sheet[j][1] in ("V", "C")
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
            best = (S[n][j], B, j, sim, sheet)
    score, B, j, sim, sheet = best
    indices, matched = [None] * len(ours), []
    i = len(ours)
    while i > 0 and B[i][j] is not None:
        pi, pj, took = B[i][j]
        if took:
            indices[i - 1] = sheet[j - 1][0]
            matched.append(sim[i - 1][j - 1])
        i, j = pi, pj
    return indices, (sum(matched) / len(matched) if matched else 0)


def align_labels(sections, ug, sung=None):
    """Each bar's kind by the sheet (see align_sections). Returns the kind per bar and fit quality."""
    indices, quality = align_sections(sections, ug, sung)
    if indices is None:
        return None, 0
    kinds = [kind(ug[i][0]) or "I" if i is not None else None for i in indices]
    bars = []
    for lab, (_, codes) in zip(kinds, sections):
        bars += [lab] * len(codes)
    return bars, quality


def normalize_sheet_name(name):
    """Drop noisy sheet labels (capo, repeats, chord diagrams); keep the section name as written."""
    n = name.strip()
    low = n.lower()
    if re.match(r"^(capo|repeat|x\d+|n\.?c\.?|\|)", low):
        return None
    if re.search(r"[-|]{3,}|[<>]", n):
        return None
    # "5x Intro" / "Intro x3" → Intro; keep "Verse 1", "Pre-Chorus", "Outro Solo".
    n = re.sub(r"^\s*\d+\s*[x×]\s*", "", n, flags=re.I)
    n = re.sub(r"\s*[x×]\s*\d+\s*$", "", n, flags=re.I)
    n = n.strip()
    return n or None


def expand_sheet_sections(ug, words=None):
    """[(name, chords)] with empty/Repeat rows copying the previous same-named section's chords, and the sung
    words of each kept row in the same order (rows are dropped, so the sheet's own words list does not fit)."""
    out, out_words, last, last_words = [], [], None, []
    for i, (n, ch) in enumerate(ug):
        name = normalize_sheet_name(n)
        if name is None:
            continue
        w = list(words[i]) if words and i < len(words) else []
        if not ch and last is not None and kind(name) == kind(last[0]):
            out.append((name, list(last[1])))
            out_words.append(w or list(last_words))
        else:
            out.append((name, list(ch)))
            out_words.append(w)
            last, last_words = out[-1], out_words[-1]
    return out, out_words


def lyric_section_names(pieces, words, sheet_secs, sheet_words):
    """Each of our pieces → exact sheet section name by word overlap; None when unclear.
    Karaoke MIDIs often start mid-verse: try ordered match, then Jaccard, then a sheet-window slide."""
    secs = []
    for (n, _), w in zip(sheet_secs, sheet_words or []):
        name = normalize_sheet_name(n)
        ww = [x for x in w if len(x) >= 2]
        if name and len(ww) >= 4:
            secs.append((name, ww))
    if len({kind(n) for n, _ in secs} - {None}) < 2:
        return None

    def score_pair(mine, ww):
        if not mine or not ww:
            return 0.0
        # Ordered subsequence.
        j, hit = 0, 0
        for w in mine:
            while j < len(ww) and ww[j] != w:
                j += 1
            if j < len(ww) and ww[j] == w:
                hit += 1
                j += 1
        ordered = hit / len(mine)
        # Bag-of-words (mid-verse karaoke).
        a, b = set(mine), set(ww)
        jaccard = len(a & b) / len(a | b) if a and b else 0.0
        # Best window of the sheet section about our length.
        window = 0.0
        span = max(len(mine), 4)
        if len(ww) >= span:
            for i in range(0, len(ww) - span + 1, max(1, span // 4)):
                chunk = set(ww[i:i + span])
                window = max(window, len(a & chunk) / len(a | chunk) if a and chunk else 0.0)
        return max(ordered, 0.9 * jaccard, 0.9 * window)

    out, covered = [], 0
    for s, e, _k in pieces:
        mine = [w for b in range(s, e) if 0 <= b < len(words) for w in words[b] if len(w) >= 2]
        if len(mine) < 4:
            out.append(None)
            continue
        scored = sorted(((score_pair(mine, ww), name) for name, ww in secs), reverse=True)
        best_score, best = scored[0]
        second = scored[1][0] if len(scored) > 1 else 0.0
        if best_score >= 0.4 and best_score - second >= 0.08:
            out.append(best)
            covered += 1
        else:
            out.append(None)
    return out if covered >= 2 else None


def write_songforms(forms_path, out_path, midis_dir=None, min_quality=0.75):
    """Build a .pbforms file: only sure Ultimate Guitar matches, exact names, MIDI sha256 keys.
    midis_dir: folder of the MIDI files (to hash when FormDump did not)."""
    import hashlib
    names = song_names()
    meta = read_forms_meta(forms_path)
    sections = read_sections(forms_path)
    entries, skipped = [], Counter()
    for f, (tick, digest, _form, js) in meta.items():
        if f not in names:
            skipped["no map"] += 1
            continue
        artist, title = names[f]
        path = cache_path(artist, title)
        if not os.path.exists(path):
            skipped["no sheet"] += 1
            continue
        sheet = json.load(open(path))
        ug, ug_words = expand_sheet_sections(sheet.get("sections") or [], sheet.get("words"))
        if len({kind(n) for n, _ in ug} - {None}) < 2:
            skipped["sheet without verse/chorus"] += 1
            continue
        # Artist check: the sheet URL or cached artist must match.
        url = (sheet.get("url") or "").lower()
        artist_slug = re.sub(r"[^a-z0-9]+", "-", artist.lower()).strip("-")
        first = plain_title(artist).split()[:1]
        if url and artist_slug and artist_slug.split("-")[0] not in url and (not first or first[0] not in url):
            if (sheet.get("artist") or "").lower() != artist.lower():
                skipped["artist mismatch"] += 1
                continue
        ours = sections.get(f)
        if not ours:
            skipped["no chords"] += 1
            continue
        rows, midi_words, bar_ticks = forms_payload(js)
        # Each of our sections on FormDump's bar grid — the grid the words come in, and the one the section
        # starts are counted in. (A section's chord codes are not its bars: a chord can be half a bar.)
        starts, b = [], 0
        for i, (_n, codes) in enumerate(ours):
            sb = rows[i][2] if i < len(rows) and len(rows[i]) > 2 and rows[i][2] is not None else b
            starts.append(int(sb))
            b = int(sb) + max(len(codes), 1)
        ends = [starts[i + 1] if i + 1 < len(starts) else b for i in range(len(starts))]
        total_bars = (ends[-1] - starts[0]) if starts else 0
        # Prefer lyric alignment when both sides have words and it covers the form; else chords.
        exact_names, quality, source = None, 0.0, "chords"
        if midi_words and ug_words:
            pieces = [(starts[i], ends[i], 0) for i in range(len(ours))]
            by_words = lyric_section_names(pieces, midi_words, ug, ug_words)
            if by_words:
                word_hit = [i for i, n in enumerate(by_words) if n]
                word_cov = sum(ends[i] - starts[i] for i in word_hit)
                if len(word_hit) >= 2 and word_cov >= 0.9 * total_bars:
                    exact_names, quality, source = by_words, 0.95, "words"
        sheet_indices = None
        if exact_names is None:
            sheet_indices, quality = align_sections(ours, ug)
            if sheet_indices is None or quality < min_quality:
                skipped["sheet does not fit"] += 1
                continue
            exact_names = [normalize_sheet_name(ug[j][0]) if j is not None else None for j in sheet_indices]
            source = "chords"
        matched = [i for i, n in enumerate(exact_names) if n]
        if len(matched) < 2:
            skipped["too few matches"] += 1
            continue
        covered = sum(ends[i] - starts[i] for i in matched)
        if covered < 0.9 * total_bars:
            skipped["low coverage"] += 1
            continue
        if source == "chords" and sheet_indices is not None:
            last, ordered = -1, True
            for j in sheet_indices:
                if j is None:
                    continue
                if j < last:
                    ordered = False
                    break
                last = j
            if not ordered:
                skipped["order"] += 1
                continue
        if tick is None:
            skipped["no form start"] += 1
            continue
        if not digest and midis_dir:
            midi_path = os.path.join(midis_dir, f)
            if os.path.exists(midi_path):
                digest = hashlib.sha256(open(midi_path, "rb").read()).hexdigest()
        if not digest:
            skipped["no hash"] += 1
            continue
        secs = []
        prev_sheet = None
        for i, name in enumerate(exact_names):
            if not name:
                continue
            sheet_i = sheet_indices[i] if sheet_indices and i < len(sheet_indices) else i
            # One Ultimate Guitar section → one reference entry, even when our form cut it into pieces.
            if secs and secs[-1]["name"] == name and prev_sheet == sheet_i:
                prev_sheet = sheet_i
                continue
            secs.append({"startTick": int(tick) + starts[i] * bar_ticks, "name": name})
            prev_sheet = sheet_i
        if len(secs) < 2:
            skipped["too few named"] += 1
            continue
        entries.append({"hash": digest, "artist": artist, "title": title,
                        "sections": secs, "quality": round(quality, 3)})
        print(f"{artist} – {title}: {len(secs)} sections, quality {quality:.2f} ({source})", flush=True)
    payload = {"version": 1, "entries": entries}
    body = json.dumps(payload, indent=2, sort_keys=True)
    open(out_path, "w").write("PBFORMS1\n" + body + "\n")
    print(f"== {len(entries)} songs → {out_path}; skipped {dict(skipped)}")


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
    elif len(sys.argv) >= 4 and sys.argv[1] == "forms":
        write_songforms(sys.argv[2], sys.argv[3], midis_dir=sys.argv[4] if len(sys.argv) > 4 else None)
    else:
        print(__doc__)
