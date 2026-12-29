#!/usr/bin/env python3
"""Tables from the quiet-speech evidence. Usage: report.py <development|check|final|short|fleurs|mucs> [--out folder]"""
import json
import sys
from collections import Counter

import run  # first: it adds the folder that holds the scoring rules
import rules
import scripts


def rate(a, b):
    return round(100 * a / b, 1) if b else None


def reached(row, kept):
    """Share of words spoken while audio was being thrown away, by the middle of each word."""
    lost = [not (kept[min(int((start + end) / 2 * 4), len(kept) - 1)] == "1") for _, start, _, end in row["reference"] if end > 0]
    return sum(lost), len(lost)


def meetings(rows, results):
    names = [f"{r['meeting']} {r['microphone']}" for r in rows.values() if r["microphone"] != "noise"]
    print("| Variant | " + " | ".join(names) + " | Table microphone | Headsets | With overlap: table | headsets | Missed / wrong / added | Words in discarded audio | Text on noise | Decoded audio | CPU s per min | Speed | Peak MB |")
    print("|---|" + "---:|" * (len(names) + 12))
    out = {}
    for name, record in results.items():
        cells, groups, kinds, lost, invented, heard = [], {}, Counter(), [0, 0], [], 0
        decoded = seconds = cpu = took = 0
        for f in record["result"]["files"]:
            r = rows[f["file"]]
            seconds, cpu, took = seconds + f["seconds"], cpu + f["cpuSeconds"], took + f["processingSeconds"]
            decoded += sum(d[0] for d in f["decodes"])
            if r["microphone"] == "noise":
                invented += [l["text"] for l in f["lines"]]
                heard += f["kept"].count("1") / 4
                continue
            reference, alone = [], []
            for word, _, single, _ in r["reference"]:
                for w in rules.words(word):
                    reference.append(w)
                    alone.append(single)
            marks, count = rules.align(reference, rules.words(f["text"]))
            kinds.update({k: count[k] for k in ("deleted", "substituted", "inserted")})
            one = [int(sum(m for m, a in zip(marks, alone) if a)), sum(alone)]
            cells.append(f"{rate(*one)}%")
            g = groups.setdefault(r["microphone"], [0, 0, 0, 0])
            for i, v in enumerate([*one, count["errors"], count["words"]]):
                g[i] += v
            lost = [a + b for a, b in zip(lost, reached(r, f["kept"]))]
        room, headset = groups["room"], groups["headset"]
        out[name] = {"room": room, "headset": headset, "kinds": dict(kinds), "discarded_words": lost, "noise_text": invented, "noise_seconds_recognized": heard,
                     "decoded_seconds": round(decoded), "cpu_seconds": round(cpu, 1), "processing_seconds": round(took, 1), "audio_seconds": round(seconds)}
        print(f'| {name} | {" | ".join(cells)} | **{rate(*room[:2])}%** | **{rate(*headset[:2])}%** | {rate(*room[2:])}% | {rate(*headset[2:])}% | {kinds["deleted"]} / {kinds["substituted"]} / {kinds["inserted"]} '
              f'| {rate(*lost)}% | {len(invented)} lines | {decoded / 60:.1f} min | {60 * cpu / seconds:.1f} | {seconds / took:.1f}x | {max(f["memoryMB"] for f in record["result"]["files"]):.0f} |')
    print("\nText on noise:", {n: Counter(o["noise_text"]).most_common(6) for n, o in out.items() if o["noise_text"]})
    return out


def languages(rows, results):
    print("| Setting | Set | Clips | Words | Word errors | Either script accepted | Letter errors | Nothing written | Script of the text | Languages reported |\n|---|---|---:|---:|---:|---:|---:|---:|---|---|")
    out = {}
    for name, record in results.items():
        groups = {}
        for f in record["result"]["files"]:
            r = rows[f["file"]]
            groups.setdefault(r["microphone"] + (", " + r["set"] if "set" in r else ""), []).append((r, f))
        for kind, found in groups.items():
            word, either, letter, heard, script, empty = Counter(), Counter(), Counter(), Counter(), Counter(), 0
            for r, f in found:
                english = kind == "English"
                a, b = rules.words(r["reference"], english), rules.words(f["text"], english)
                word.update(rules.align(a, b)[1])
                either.update(rules.align(a, b, scripts.pairs)[1])
                letter.update(rules.align(list("".join(a)), list("".join(b)))[1])
                heard.update(l["language"] or "?" for l in f["lines"])
                empty += not b
                for c in "".join(b):
                    script["Hindi" if "\u0900" <= c <= "\u097f" else "Urdu" if "\u0600" <= c <= "\u06ff" else "Latin" if c.isascii() else "other"] += 1
            letters = sum(script.values())
            out.setdefault(name, {})[kind] = {"word": dict(word), "either": dict(either), "letter": dict(letter), "empty": empty, "clips": len(found),
                                              "script": dict(script), "languages": dict(heard)}
            print(f'| {name} | {kind} | {len(found)} | {word["words"]} | {rate(word["errors"], word["words"])}% | {rate(either["errors"], either["words"])}% | {rate(letter["errors"], letter["words"])}% '
                  f'| {empty} | {", ".join(f"{k} {100 * v / letters:.0f}%" for k, v in script.most_common())} | {dict(heard.most_common(7))} |')
    return out


def main():
    which = sys.argv[1]
    base = run.OUT / "evidence" if which in ("short", "mucs") else run.ROOT / (sys.argv[sys.argv.index("--out") + 1] if "--out" in sys.argv else "Benchmarks/QuietSpeech1")
    rows = {r["file"]: r for r in json.loads((base / which / "manifest.json").read_text())}
    results = {p.stem: json.loads(p.read_text()) for p in sorted((base / which).glob("*.json")) if p.name not in ("manifest.json", "scores.json")}
    out = (languages if which in ("short", "fleurs", "mucs") else meetings)(rows, results)
    if "--write" in sys.argv:
        (base / which / "scores.json").write_text(json.dumps(out, indent=1, ensure_ascii=False, sort_keys=True) + "\n")


if __name__ == "__main__":
    main()
