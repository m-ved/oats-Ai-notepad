#!/usr/bin/env python3
"""Turns the evidence of run.py into tables. Every rate is errors over words people really said.

Usage: report.py [--write]. --write also stores the counts as scores.json in the evidence folder."""
import json
import sys
from collections import Counter

import run  # first: the folder it adds to the path has a run.py of its own
import rules
import scripts


def load(name):
    folder = run.folder(name)
    if not (folder / "manifest.json").exists():
        return None, {}
    rows = {r["file"]: r for r in json.loads((folder / "manifest.json").read_text())}
    return rows, {p.stem: json.loads(p.read_text()) for p in sorted(folder.glob("*.json")) if p.name not in ("manifest.json", "scores.json")}


def total(parts):
    return {k: sum(p[k] for p in parts) for k in ("errors", "substituted", "deleted", "inserted", "words")}


def rate(errors, words):
    return round(100 * errors / words, 1) if words else None


def meeting(row, text):
    """Counts for one meeting: all words, words while one person spoke, words during overlap, and per minute."""
    reference, info = [], []
    for word, start, alone in row["reference"]:
        for w in rules.words(word):
            reference.append(w)
            info.append((int(start // 60), alone))
    marks, count = rules.align(reference, rules.words(text))
    split = {key: [int(sum(m for m, i in zip(marks, info) if i[1] is key)), sum(i[1] is key for i in info)] for key in (True, False)}
    minutes = {}
    for m, (minute, alone) in zip(marks, info):
        for key in ("all", *(["alone"] if alone else [])):
            cell = minutes.setdefault(key, {}).setdefault(minute, [0, 0])
            cell[0] += int(m)
            cell[1] += 1
    return {**count, "alone": split[True], "overlap": split[False], "minutes": {k: list(v.values()) for k, v in minutes.items()}}


def meetings(out):
    rows, results = load("ami")
    if not rows:
        return
    print("## Real meetings (AMI)\n\n| Job | Microphone | Set | Meetings | Words | All words | One person talking | People talking over each other | Missed / wrong / added |\n|---|---|---|---|---:|---:|---:|---:|---|")
    for job, record in results.items():
        groups = {}
        for f in record["result"]["files"]:
            r = rows[f["file"]]
            groups.setdefault((r["microphone"], r["set"]), []).append((r["meeting"], meeting(r, f["text"])))
        for (microphone, kind), found in groups.items():
            t = total([m for _, m in found])
            pair = lambda key: [sum(m[key][i] for _, m in found) for i in (0, 1)]
            alone, over = pair("alone"), pair("overlap")
            ranges = {k: rules.spread([b for _, m in found for b in m["minutes"][k]]) for k in ("all", "alone")}
            out.setdefault("ami", {}).setdefault(job, {})[f"{microphone}, {kind}"] = {
                **t, "alone": alone, "overlap": over, "range": ranges,
                "meetings": {n: {k: m[k] for k in ("errors", "words", "deleted", "substituted", "inserted", "alone", "overlap")} for n, m in found}}
            print(f'| {job} | {microphone} | {kind} | {len(found)} | {t["words"]} | {rate(t["errors"], t["words"])}% ({ranges["all"][0]}–{ranges["all"][1]}) '
                  f'| {rate(*alone)}% ({ranges["alone"][0]}–{ranges["alone"][1]}) | {rate(*over)}% | {t["deleted"]} / {t["substituted"]} / {t["inserted"]} |')
    print("\nPer meeting, words while one person talks:")
    for job, groups in out["ami"].items():
        for name, g in groups.items():
            print(" ", job, "|", name, "|", ", ".join(f'{n} {rate(*m["alone"])}%' for n, m in g["meetings"].items()))


def clips(name, title, out):
    rows, results = load(name)
    if not rows:
        return
    print(f"\n## {title}\n\n| Job | Set | Clips | Words | Word errors | Same word in either script accepted | Letter errors | Missed / wrong / added | Languages reported |\n|---|---|---:|---:|---:|---:|---:|---|---|")
    for job, record in results.items():
        groups = {}
        for f in record["result"]["files"]:
            groups.setdefault(rows[f["file"]]["set"], []).append((rows[f["file"]], f))
        for kind, found in sorted(groups.items()):
            counts, either, letters, heard = [], [], [], Counter()
            for r, f in found:
                a, b = rules.words(r["reference"], False), rules.words(f["text"], False)
                counts.append(rules.align(a, b)[1])
                either.append(rules.align(a, b, scripts.pairs)[1])
                letters.append(rules.align(list("".join(a)), list("".join(b)))[1])
                heard.update(line["language"] or "?" for line in f["lines"])
            t, e, c, span = total(counts), total(either), total(letters), rules.spread([(x["errors"], x["words"]) for x in counts])
            out.setdefault(name, {}).setdefault(job, {})[kind] = {**t, "either_script": e["errors"], "letters": [c["errors"], c["words"]], "range": span, "languages": dict(heard.most_common())}
            print(f'| {job} | {kind} | {len(found)} | {t["words"]} | {rate(t["errors"], t["words"])}% ({f"{span[0]}–{span[1]}" if span else "too few for a range"}) | {rate(e["errors"], e["words"])}% | {rate(c["errors"], c["words"])}% '
                  f'| {t["deleted"]} / {t["substituted"]} / {t["inserted"]} | {dict(heard.most_common(6))} |')


def main():
    out = {}
    meetings(out)
    clips("fleurs", "Real Hindi, read aloud (FLEURS)", out)
    clips("mucs", "Real Hindi-English tutorials (MUCS 2021)", out)
    if "--write" in sys.argv:
        (run.EVIDENCE / "scores.json").write_text(json.dumps(out, indent=1, ensure_ascii=False, sort_keys=True) + "\n")


if __name__ == "__main__":
    main()
