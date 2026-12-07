#!/usr/bin/env python3
"""Section-kind model: which kind of phrase is the Verse, the Chorus, something else — learned from Ultimate Guitar.

  FORM_FEATURES=1 ./build/formsplit ../pedalbeat-data/midi-songs/midis/*.mid | grep ^FEATURES > build/kind-features.tsv
  build/ml-venv/bin/python Tools/ug-forms/kindmodel.py data  build/kind-features.tsv   # → build/kind-data.json
  build/ml-venv/bin/python Tools/ug-forms/kindmodel.py train                           # cross-validated by song
  build/ml-venv/bin/python Tools/ug-forms/kindmodel.py export  # → Core/Resources/SectionKind.mlmodel

Labels: each song's phrases aligned to its most voted sheet (ugforms.align_labels); a kind's label is the sheet's
kind on most of its bars (V, C or O; intro/outro not used). Features: MIDISongSplitter.Analysis.kindFeatures.
The sheets stay in ../pedalbeat-data/ultimate-guitar (developer data, not shipped); only the trained model goes into the app.
"""
import json, os, random, sys
from collections import Counter, defaultdict

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ugforms as u  # noqa: E402

ROOT = u.ROOT
DATA = os.path.join(ROOT, "build", "kind-data.json")
LABELS = ["V", "C", "O"]
FEATURES = ["pieces", "share", "barsPerPiece", "first", "meanPos", "last", "repeatedOrder", "inARow",
            "drumHits", "drumLoud", "notes", "notesLoud", "hasMelody", "melodyHeight", "melodyNotes",
            "hasWords", "wordsBack", "words", "chords", "tonicStart", "inForm", "offGroove",
            "kick", "snare", "rideShare", "openHatShare", "crashes", "toms", "bassNotes", "chordChanges",
            "changesPerBar", "titleWords",
            "rankShare", "rankFirst", "rankDrumHits", "rankDrumLoud", "rankNotes", "rankNotesLoud", "rankMelodyHeight", "rankMelodyNotes", "rankWordsBack", "rankKick", "rankCrashes", "vsPartnerDrumHits", "vsPartnerNotes", "vsPartnerMelodyHeight", "vsPartnerMelodyNotes", "vsPartnerWordsBack", "beforePartner"]


def code(c):
    return None if c < 0 else (c % 12, c >= 12)


def lyric_labels(pieces, words, sheet):
    """Each piece's kind by the sheet's words: the sheet section whose words hold most of the piece's (a chorus's
    words come back in every chorus, a verse's only in its own verse). None for a piece sung too little or unclear.
    pieces: [(start, end, kind)]; words: per bar the MIDI's sung words; sheet: the cached sheet."""
    secs = [(u.kind(n), set(w)) for (n, _), w in zip(sheet["sections"], sheet.get("words") or [])]
    secs = [(k, w) for k, w in secs if k and k != "I" and len(w) >= 4]
    if len({k for k, _ in secs}) < 2:
        return None
    out = []
    # The sung stretch of the song: a phrase without a word inside it is an instrumental, solo or interlude (other);
    # before the first and after the last sung bar it is intro / outro (not labelled).
    sung_bars = [b for b in range(len(words)) if len(words[b]) > 0]
    first, last = (sung_bars[0], sung_bars[-1]) if sung_bars else (0, -1)
    for s, e, k in pieces:
        mine = set(w for b in range(s, e) if 0 <= b < len(words) for w in words[b] if len(w) >= 2)
        if not any(0 <= b < len(words) and words[b] for b in range(s, e)):
            silent = os.environ.get("NO_SILENT_OTHER") is None and e - s >= 4 and s > first and e <= last
            out.append("O" if silent else None)
            continue
        if len(mine) < 4:
            out.append(None)
            continue
        best = {}
        for kk, w in secs:
            best[kk] = max(best.get(kk, 0), len(mine & w) / len(mine))
        top = sorted(best.items(), key=lambda x: -x[1])
        ok = top[0][1] >= 0.4 and (len(top) == 1 or top[0][1] - top[1][1] >= 0.15)
        out.append(top[0][0] if ok else None)
    return out


def data(path):
    names = u.song_names()
    rows, songs, skipped = [], 0, Counter()
    for line in open(path):
        d = json.loads(line.split("\t", 1)[1])
        f = d["title"] + ".mid"
        if f not in names or not os.path.exists(u.cache_path(*names[f])):
            skipped["no sheet"] += 1
            continue
        ug = json.load(open(u.cache_path(*names[f]))).get("sections") or []
        if len({u.kind(n) for n, _ in ug} - {None}) < 2:
            skipped["sheet without verse/chorus"] += 1
            continue
        bars = d["bars"]
        pieces = d["pieces"]
        sections = [(str(k), [code(bars[b]) if 0 <= b < len(bars) else None for b in range(s, e)]) for s, e, k in pieces]
        # Sung: a melody note in at least half of the piece's bars (unknown without a melody).
        mel = d.get("sung")
        sung = None if mel is None else [sum(1 for b in range(s, e) if 0 <= b < len(mel) and mel[b] > 0) * 2 >= max(e - s, 1)
                                         for s, e, k in pieces]
        sheet = json.load(open(u.cache_path(*names[f])))
        by_words = (lyric_labels(pieces, d["words"], sheet)
                    if d.get("words") and sheet.get("words") and not os.environ.get("NO_WORDS") else None)
        if by_words is not None and sum(1 for x in by_words if x) >= 2:
            # The words say it: each piece's label for all its bars.
            labels = [lab for (s, e, k), lab in zip(pieces, by_words) for _ in range(s, e)]
            source = "words"
        else:
            if os.environ.get("WORDS_ONLY"):
                skipped["no words to align"] += 1
                continue
            labels, quality = u.align_labels(sections, ug, sung if os.environ.get("NO_SUNG") is None else None)
            if labels is None or quality < 0.6:
                skipped["sheet does not fit"] += 1
                continue
            source = "chords"
        votes = defaultdict(Counter)
        b = 0
        for (s, e, k) in pieces:
            for _ in range(s, e):
                lab = labels[b]
                b += 1
                if k >= 0 and lab in LABELS:
                    votes[k][lab] += 1
        songs += 1
        for k, feats in d["features"].items():
            k = int(k)
            if not votes[k]:
                continue
            lab, n = votes[k].most_common(1)[0]
            rows.append({"song": f, "kind": k, "x": feats, "y": lab, "rule": d["names"].get(str(k), "part"),
                         "bars": sum(votes[k].values()), "votes": dict(votes[k]), "source": source})
    json.dump(rows, open(DATA, "w"))
    print(f"{songs} songs, {len(rows)} kinds labelled: {Counter(r['y'] for r in rows)}; skipped {dict(skipped)}")


def rule_label(name):
    return {"verse": "V", "chorus": "C"}.get(name, "O")


def assign(probs):
    """Names for one song's kinds from the model's probabilities: the Chorus the kind most likely chorus, the Verse
    the most likely verse of the others, the rest other. probs: {kind: (pV, pC, pO)}."""
    out = {k: "O" for k in probs}
    if not probs:
        return out
    c = max(probs, key=lambda k: probs[k][1])
    if probs[c][1] >= max(probs[c][0], probs[c][2]) or probs[c][1] >= 0.35:
        out[c] = "C"
    rest = [k for k in probs if out[k] == "O"]
    if rest:
        v = max(rest, key=lambda k: probs[k][0])
        if probs[v][0] >= 0.3:
            out[v] = "V"
    return out


WORD_INPUTS = ["hasWords", "wordsBack", "words", "titleWords"]


def without_words(x):
    """The inputs as for a MIDI without lyrics."""
    x = list(x)
    for n in WORD_INPUTS:
        x[FEATURES.index(n)] = 0
    return x


def training_set(rows):
    """What the model learns from: the kinds labelled by the sheet's words (the chord alignment is wrong on a third
    of the bars), each also as without lyrics (most imported MIDIs have none). Falls back to all rows when too few
    songs have words."""
    words = [r for r in rows if r.get("source") == "words"]
    if len({r["song"] for r in words}) < 150:
        words = rows
    return [r["x"] for r in words] + [without_words(r["x"]) for r in words], [r["y"] for r in words] * 2


def name_kinds(rs, p, classes):
    """Each kind its most likely name; a song with two or more repeated kinds gets a chorus (as SectionKindModel)."""
    import numpy as np
    lab = {r["kind"]: classes[int(np.argmax(pp))] for r, pp in zip(rs, p)}
    rep = [i for i, r in enumerate(rs) if r["x"][0] > 1]
    if len(rep) >= 2 and not any(lab[rs[i]["kind"]] == "C" for i in rep):
        i = max(rep, key=lambda i: p[i][classes.index("C")])
        lab[rs[i]["kind"]] = "C"
    return lab


def model():
    from sklearn.ensemble import GradientBoostingClassifier
    # With 1300+ word-labelled songs a bigger ensemble pays (150 trees of depth 3: 71.3 / 69.2 %, these: 72.2 / 70.7 %
    # with / without lyrics); histogram boosting is as good but Core ML cannot take it.
    return GradientBoostingClassifier(n_estimators=500, max_depth=5, learning_rate=0.03, subsample=0.8, random_state=1)


def train():
    """5-fold by song; judged on the songs labelled by their words, as they are and as without lyrics."""
    import numpy as np
    rows = json.load(open(DATA))
    songs = sorted({r["song"] for r in rows})
    random.Random(7).shuffle(songs)
    truth = defaultdict(list)
    for r in rows:
        if r.get("source") == "words":
            truth[r["song"]].append(r)
    right = {"rules": 0, "with words": 0, "without words": 0}
    total = 0
    for f in range(5):
        test = set(songs[f::5])
        X, y = training_set([r for r in rows if r["song"] not in test])
        clf = model().fit(np.array(X), y)
        cl = list(clf.classes_)
        for s in test:
            rs = truth.get(s)
            if not rs:
                continue
            for cond, xs in (("with words", [r["x"] for r in rs]), ("without words", [without_words(r["x"]) for r in rs])):
                lab = name_kinds(rs, clf.predict_proba(np.array(xs)), cl)
                right[cond] += sum(r["votes"].get(lab[r["kind"]], 0) for r in rs)
            right["rules"] += sum(r["votes"].get(rule_label(r["rule"]), 0) for r in rs)
            total += sum(r["bars"] for r in rs)
    print(f"{len(truth)} songs labelled by their words, {total} bars (5-fold by song): rules {right['rules'] / total:.3f}, "
          f"model {right['with words'] / total:.3f}, as without lyrics {right['without words'] / total:.3f}")
    X, y = training_set(rows)
    clf = model().fit(np.array(X), y)
    imp = sorted(zip(clf.feature_importances_, FEATURES), reverse=True)
    print("features:", ", ".join(f"{n} {v:.2f}" for v, n in imp[:10]))


def report(features_path, out_path):
    """Every labelled song, judged by a model that did not train on it (5-fold): the sheet's sections, ours as
    named by the rules and by the model, and the share of bars named as the sheet. Sorted worst first."""
    import numpy as np
    rows = json.load(open(DATA))
    feats = {}
    for line in open(features_path):
        d = json.loads(line.split("\t", 1)[1])
        feats[d["title"] + ".mid"] = d
    names = u.song_names()
    songs = sorted({r["song"] for r in rows})
    random.Random(7).shuffle(songs)
    by_song = defaultdict(list)
    for r in rows:
        by_song[r["song"]].append(r)
    named = {}
    for f in range(5):
        test = set(songs[f::5])
        X, y = training_set([r for r in rows if r["song"] not in test])
        clf = model().fit(np.array(X), y)
        cl = list(clf.classes_)
        for s in test:
            rs = by_song[s]
            named[s] = name_kinds(rs, clf.predict_proba(np.array([r["x"] for r in rs])), cl)
    lines, scores, records = [], [], []
    short = {"V": "Verse", "C": "Chorus", "O": "Other"}
    for s in songs:
        rs = by_song[s]
        total = sum(r["bars"] for r in rs)
        model_right = sum(r["votes"].get(named[s][r["kind"]], 0) for r in rs) / max(total, 1)
        rule_right = sum(r["votes"].get(rule_label(r["rule"]), 0) for r in rs) / max(total, 1)
        d = feats.get(s)
        seq_model, seq_rule = [], []
        for a, e, k in (d["pieces"] if d else []):
            if a < d["formStart"]:
                continue
            m = short.get(named[s].get(k, ""), d["names"].get(str(k), "?").title())
            r = d["names"].get(str(k), "?").title()
            for seq, n in ((seq_model, m), (seq_rule, r)):
                if seq and seq[-1][0] == n:
                    seq[-1][1] += e - a
                else:
                    seq.append([n, e - a])
        ug = json.load(open(u.cache_path(*names[s]))).get("sections") or []
        scores.append((model_right, rule_right))
        records.append({"artist": names[s][0], "title": names[s][1], "model": round(model_right, 3),
                        "rules": round(rule_right, 3), "sheet": [n for n, _ in ug],
                        "ours": seq_model, "oursRules": seq_rule, "bars": total,
                        "labels": rs[0].get("source", "chords")})
        lines.append((model_right, f"| {names[s][0]} – {names[s][1]} | {model_right:.0%} | {rule_right:.0%} | "
                      f"{' · '.join(n for n, _ in ug)} | {' · '.join(f'{n} {b}' for n, b in seq_model)} |"))
    lines.sort()
    n = len(scores)
    def band(i, lo, hi):
        return sum(1 for x in scores if lo <= x[i] < hi)
    head = [f"# Section names, song by song ({n} songs)", "",
            "Bars named as the Ultimate Guitar sheet, each song judged by a model that did not train on it "
            "(5-fold by song). Our sections from the first groove bar; numbers are bars.", "",
            "| | model | rules |", "|---|---:|---:|",
            f"| songs ≥ 80 % | {band(0, .8, 2)} | {band(1, .8, 2)} |",
            f"| 50–80 % | {band(0, .5, .8)} | {band(1, .5, .8)} |",
            f"| 20–50 % | {band(0, .2, .5)} | {band(1, .2, .5)} |",
            f"| below 20 % | {band(0, 0, .2)} | {band(1, 0, .2)} |", "",
            "| Song | model | rules | Sheet | Ours (model) |", "|---|---:|---:|---|---|"]
    if out_path.endswith(".html"):
        page = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "report.html")).read()
        open(out_path, "w").write(page.replace("/*DATA*/[]", json.dumps(records, ensure_ascii=False)))
    else:
        open(out_path, "w").write("\n".join(head + [l for _, l in lines]) + "\n")
    print(f"{n} songs → {out_path}")
    print("\n".join(head[4:10]))


def export():
    import numpy as np
    import coremltools as ct
    rows = json.load(open(DATA))
    Xs, y = training_set(rows)
    X = np.array(Xs)
    if X.shape[1] != len(FEATURES):
        sys.exit(f"the data has {X.shape[1]} inputs, FEATURES names {len(FEATURES)}: rerun `data` (and keep "
                 "SectionKindModel.featureNames, kindFeatures and FEATURES the same)")
    clf = model().fit(X, y)
    ml = ct.converters.sklearn.convert(clf, FEATURES, "kind")
    # The converted model must say what scikit-learn says.
    same = sum(ml.predict({f: float(v) for f, v in zip(FEATURES, x)})["kind"] == p for x, p in zip(X[:200], clf.predict(X[:200])))
    print(f"Core ML agrees with scikit-learn on {same} of {min(200, len(X))} kinds")
    ml.short_description = "Section kind (V verse, C chorus, O other) of a song's phrase kind, from MIDI features"
    ml.author = "PedalBeat"
    ml.license = "Trained on PedalBeat's own feature data; labels from public chord sheets (not shipped)"
    out = os.path.join(ROOT, "Core", "Resources", "SectionKind.mlmodel")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    ml.save(out)
    print("saved", out, "classes", list(clf.classes_))


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "data":
        data(sys.argv[2])
    elif cmd == "train":
        train()
    elif cmd == "export":
        export()
    elif cmd == "report":
        report(sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else os.path.join(ROOT, "build", "kind-report.md"))
    else:
        print(__doc__)
