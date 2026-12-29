#!/usr/bin/env python3
"""Rescores saved evidence and prints the tables used in the documents. Runs no model.

Usage: report.py [folder]. Writes the scores beside the evidence, which it never changes.
Two different measures, never mixed:
  word error rate  edits against the script the voice read. Only possible for synthetic speech here.
  disagreement     edits against the same model reading the whole passage once. Not an error rate:
                   that reading has mistakes of its own."""
import json
import sys
from collections import Counter
from pathlib import Path

import score
import texts
from build import ROOT

sys.path.insert(0, str(ROOT / "Scripts/EchoProbe"))
import echo


def load(folder, part):
    order = lambda p: (p.stem != "whole-passage", p.stem)
    return {p.stem: json.loads(p.read_text()) for p in sorted((folder / part).glob("*.json"), key=order)}


# Different ways to write the same word. Used only for the second, clearly labeled figure.
SAME = {"six": "6", "seven": "7", "nine": "9", "ten": "10", "eleven": "11", "twelve": "12", "fifteen": "15", "twenty": "20", "thirty": "30",
        "fifty": "50", "coloured": "colored", "neighbour": "neighbor", "neighbourhood": "neighborhood", "programme": "program",
        "two": "2", "three": "3", "four": "4", "five": "5"}


def same_words(reference, text):
    plain = lambda t: " ".join(SAME.get(w, w) for w in score.words(t))
    return score.edits(plain(reference), plain(text))


def rate(row):
    value = score.percent(row)
    return f'{value:.2f}% ({row["errors"]}/{row["words"]}: {row["substituted"]} S, {row["deleted"]} D, {row["inserted"]} I)' if value is not None else "-"


def spread(values, digits=2):
    if not values:
        return "-"
    return " / ".join(f"{score.quantile(values, q):.{digits}f}" for q in (0.5, 0.95, 1))


def decode_times(files):
    """Seconds of work behind each preview and each finished line, as fast as the audio could be fed."""
    preview, final = [], []
    for f in files:
        for s in f.get("submits", []):
            kinds = {e["final"] for e in f.get("events", []) if s["start"] <= e["at"] <= s["end"] + 0.02}
            (final if True in kinds else preview if False in kinds else []).append(s["end"] - s["start"])
    return preview, final


def matrix(folder, m, out):
    runs = load(folder, "matrix")
    if not runs:
        return
    known = {r["file"]: r for r in m["known text"]}
    real = {r["file"]: r for r in m["real"]}
    whole = {f["file"]: f["text"] for f in runs["whole-passage"]["result"]["files"]}
    print("\n## Matrix\n\n| Variant | Known text, seen: WER | Known text, held out: WER | Held out, ignoring how numbers and British words are spelled | AMI, seen: disagreement | AMI, held out: disagreement | Peak MB |\n|---|---|---|---|---|---|---:|")
    for name, run in runs.items():
        groups = {}
        rows = {}
        meaning = []
        for f in run["result"]["files"]:
            file = f["file"]
            if file in known:
                row, group = score.edits(known[file]["reference"], f["text"]), ("known", known[file]["set"])
                if group[1] == "held-out":
                    meaning.append(same_words(known[file]["reference"], f["text"]))
            else:
                row, group = score.edits(whole[file], f["text"]), ("real", real[file]["set"])
            rows[file] = row
            groups.setdefault(group, []).append(row)
        totals = {" ".join(k): score.add(v) for k, v in groups.items()}
        peak = max(f["peakMemoryMB"] for f in run["result"]["files"])
        out.setdefault("matrix", {})[name] = {"totals": totals, "files": rows, "peakMemoryMB": peak,
                                                "heldOutIgnoringNumberAndRegionalSpelling": score.add(meaning)}
        real_cells = [rate(totals[k]) if name != "whole-passage" else "reference" for k in ("real seen", "real held-out")]
        print(f'| {name} | {rate(totals["known seen"])} | {rate(totals["known held-out"])} | {rate(score.add(meaning))} | {" | ".join(real_cells)} | {peak:.0f} |')
    print("\n| Variant | Preview decode s, median / p95 / max | Final decode s, median / p95 / max | Processing, share of audio |\n|---|---|---|---:|")
    for name, run in runs.items():
        if name == "whole-passage":
            continue
        files = run["result"]["files"]
        preview, final = decode_times(files)
        load_share = sum(f["processingSeconds"] for f in files) / sum(f["seconds"] for f in files)
        out["matrix"][name]["previewDecode"] = preview
        out["matrix"][name]["finalDecode"] = final
        print(f"| {name} | {spread(preview)} | {spread(final)} | {100 * load_share:.0f}% |")
    same = [a["text"] == b["text"] for a, b in zip(runs["4-pre-roll"]["result"]["files"], runs["5-clip-0"]["result"]["files"])]
    print(f"\nSteps 4 and 5 use the same settings. Identical text in {sum(same)} of {len(same)} files.")


def languages(folder, m, out):
    runs = load(folder, "languages")
    rows = {r["file"]: r for r in m["languages"]}
    for name, run in runs.items():
        table, heard = {}, {}
        for f in run["result"]["files"]:
            r = rows[f["file"]]
            table.setdefault((r["language"], r["kind"]), []).append(score.edits(r["reference"], f["text"]))
            heard.setdefault(r["language"], Counter()).update(line["language"] or "?" for line in f["lines"])
        print(f"\n## Languages, {name}\n\n| Language | Technical | Names | Numbers | Short answers | All |\n|---|---|---|---|---|---|")
        for language in dict.fromkeys(k[0] for k in table):
            cells = [score.add(table[language, kind]) for kind in ("technical", "names", "numbers", "short")]
            whole = score.add(cells)
            out.setdefault("languages", {}).setdefault(name, {})[language] = {"kinds": dict(zip(("technical", "names", "numbers", "short"), cells)), "all": whole,
                                                                                 "detected": dict(heard[language])}
            print(f'| {language} | {" | ".join(rate(c) for c in cells)} | {rate(whole)} |')
        print("\nLanguage the model reported per line:", {k: dict(v) for k, v in heard.items()})


def echo_lines(folder, m):
    """Lines as the app would store them, with whether the owner was talking during each microphone line."""
    files = {f["file"]: f for f in load(folder, "echo")["7-production"]["result"]["files"]}
    meetings = []
    for e in m["echo"]:
        lines = [{"mic": False, **{k: l[k] for k in ("start", "end", "text")}} for l in files[e["app"]["file"]]["lines"]]
        for l in files[e["mic"]["file"]]["lines"]:
            own = sum(max(0, min(l["end"], s["end"]) - max(l["start"], s["start"])) for s in e["own_speech"])
            # A reply that only begins in a line's last moments does not make it the owner's line.
            mine = own >= 0.25 and own >= 0.2 * (l["end"] - l["start"])
            lines.append({"mic": True, "start": l["start"], "end": l["end"], "text": l["text"], "own": mine})
        meetings.append(lines)
    return meetings


def echoes(folder, m, out, tolerances=()):
    if not (folder / "echo").exists():
        return
    echo.build()
    meetings = echo_lines(folder, m)
    results = echo.hidden(meetings, *tolerances)
    print("\n## Echo, decoded audio\n\n| Filter | Meeting | Echo-only lines hidden (recall) | Lines with own speech hidden (false positives) |\n|---|---|---|---|")
    for version, rows in results.items():
        sums = Counter()
        for e, lines, hidden in zip(m["echo"], meetings, rows):
            c = Counter()
            for i, line in enumerate(lines):
                if line["mic"]:
                    c["own" if line["own"] else "echo"] += 1
                    c["own hidden" if line["own"] else "echo hidden"] += i in hidden
            sums.update(c)
            out.setdefault("echo", {}).setdefault(version, {})[f'{e["set"]} {e["seed"]}'] = dict(c)
            print(f'| {version} | {e["set"]}, {e["echo_dB"]} dB | {c["echo hidden"]} of {c["echo"]} | {c["own hidden"]} of {c["own"]} |')
        print(f'| **{version}** | all | {sums["echo hidden"]} of {sums["echo"]} | {sums["own hidden"]} of {sums["own"]} |')


DIGITS = {"ten": "10", "twelve": "12", "fifteen": "15", "eighteen": "18", "twenty": "20", "fifty": "50", "बीस": "20", "तीस": "30", "सात": "7", "आठ": "8"}


def replies(folder, m, out):
    """Whether what makes a reply different from the line before it ("not", another number or name)
    reaches the microphone transcript at all. No filter can restore a word that was never written."""
    def plain(text):
        return [DIGITS.get(w, w) for w in score.words(text)]
    print("\n## The owner's replies, before any hiding\n\n| Microphone | Meeting | Replies whose telling words were written | Lost |\n|---|---|---|---|")
    for part, channel in (("echo", "mic"), ("cancelled", "cancelled")):
        runs = load(folder, part)
        if not runs:
            continue
        files = {f["file"]: f for f in runs["7-production"]["result"]["files"]}
        kept = total = 0
        for e in m["echo"]:
            answers = [(line, answer) for line, answer in texts.ECHO[e["set"]] if answer]
            lost = []
            for (line, answer), s in zip(answers, e["own_speech"], strict=True):
                near = plain(" ".join(l["text"] for l in files[e[channel]["file"]]["lines"]
                                      if l["end"] > s["start"] - 0.3 and l["start"] < s["end"] + 0.3))
                telling = [w for w in plain(answer) if w not in plain(line)]
                if any(w not in near for w in telling):
                    lost.append(answer)
            out.setdefault("replies", {}).setdefault(part, {})[f'{e["set"]} {e["seed"]}'] = {"replies": len(answers), "lost": lost}
            print(f'| {part} | {e["set"]}, {e["echo_dB"]} dB | {len(answers) - len(lost)} of {len(answers)} | {" ".join(lost)} |')
            kept, total = kept + len(answers) - len(lost), total + len(answers)
        print(f"| **{part}** | all | {kept} of {total} | |")


def pace(run, spans=None):
    """Seconds from audio reaching the app to text drawn in its transcript view."""
    r = run["result"]["files"][0]
    zero = r["zero"]
    drawn = {}  # (id, final, text) -> first time drawn
    for u in r.get("updates", []):  # none if nothing was written
        for c in u["changed"]:
            drawn.setdefault((c["id"], c["final"], c["text"]), u["at"])
    figures = {"preview": [], "final": [], "previewWait": [], "finalWait": []}
    for e in r.get("events", []):
        at = drawn.get((e["id"], e["final"], e["text"]))
        if at is None:
            continue  # replaced before the view refreshed
        if e["final"]:
            # From the last moment of speech in the line, as the decoder dated it.
            figures["final"].append(at - zero - e["end"])
        else:
            cause = max((s for s in r["submits"] if s["stream"] == e["stream"] and s["start"] <= e["at"]), key=lambda s: s["start"], default=None)
            figures["preview"].append(at - zero - cause["through"])
        figures["finalWait" if e["final"] else "previewWait"].append(at - e["at"])
    # How long any moment of speech takes to appear, first as any text and then as a finished line.
    shown = {"any": [], "final": []}
    missing = 0
    updates = [(u["at"] - zero, c) for u in r.get("updates", []) for c in u["changed"]]
    for stream in ("app", "mic"):
        mine = [(at, c) for at, c in updates if c["stream"] == stream]
        for start, end in (spans or {}).get(stream, []):
            t = start + 0.25
            while t < end:
                near = [(at, c) for at, c in mine if c["start"] - 0.3 <= t <= c["end"] + 0.3 and at >= t]
                first = min((at for at, _ in near), default=None)
                last = min((at for at, c in near if c["final"]), default=None)
                if last is None:
                    missing += 1
                else:
                    shown["any"].append(first - t)
                    shown["final"].append(last - t)
                t += 0.5
    return r, figures, shown, missing


def paced(folder, m, out):
    runs = load(folder, "paced")
    if not runs:
        return
    print("\n## Paced, both channels talking at once for a minute. Seconds, median / p95 / max\n\n| Variant | Preview: audio in to drawn | Final: speech end to drawn | Any text for a moment of speech | Not covered | Largest queue s | Lost s | Peak MB |\n|---|---|---|---|---:|---:|---:|---:|")
    for name, run in runs.items():
        r0 = run["result"]["files"][0]
        lengths = {c: next(x["seconds"] for x in m["known text"] if x["file"] == r0[c]) for c in ("app", "mic")}
        r, figures, shown, missing = pace(run, {c: [(0, s)] for c, s in lengths.items()})
        queue = max(max(s["queuedApp"], s["queuedMic"]) for s in r["samples"])
        lost = sum(q["lostSeconds"] for q in r["queue"].values())
        memory = max(s["memoryMB"] for s in r["samples"])
        out.setdefault("paced", {})[name] = {**figures, "firstText": shown["any"], "finalText": shown["final"], "uncoveredHalfSeconds": missing, "peakQueue": queue, "lost": lost, "peakMemoryMB": memory}
        print(f'| {name} | {spread(figures["preview"])} | {spread(figures["final"])} | {spread(shown["any"])} | {missing} of {missing + len(shown["any"])} | {queue:.2f} | {lost:.2f} | {memory:.0f} |')


def meeting(folder, m, out):
    runs = load(folder, "meeting")
    for name, run in runs.items():
        spans = {c: [(s["start"], s["end"]) for s in m["meeting"]["speech"] if s["stream"] == c] for c in ("app", "mic")}
        r, figures, shown, missing = pace(run, spans)
        samples = r["samples"]
        print(f"\n## 30-minute meeting, {name}\n\nSeconds, median / p95 / max\n")
        for label, values in (("Preview, audio in to drawn", figures["preview"]), ("Final, speech end to drawn", figures["final"]),
                              ("First text for a moment of speech", shown["any"]), ("Finished text for a moment of speech", shown["final"]),
                              ("Waiting for the view to refresh, previews", figures["previewWait"]), ("Drawing one update", [u["draw"] for u in r["updates"]])):
            print(f"- {label}: {spread(values)} ({len(values)})")
        print(f'- Speech without a finished line: {missing} of {missing + len(shown["any"])} half-second moments')
        fed = r["framesFed"]
        for c, q in r["queue"].items():
            print(f'- {c}: {fed} frames fed, {q["enqueued"]} chunks queued, {q["delivered"]} delivered, {q["dropped"]} dropped, {q["stillQueued"]} left, {q["lostSeconds"]:.2f} s lost')
        print(f'- Feeder late by more than 50 ms: {len(r.get("late", []))} times, worst {max((x["seconds"] for x in r.get("late", [])), default=0):.3f} s')
        print("\n| Minutes | Memory MB, median | Memory MB, peak | Queue s, p95 | Queue s, max | CPU % | Preview s, p95 |\n|---|---:|---:|---:|---:|---:|---:|")
        events = [(e["at"] - r["zero"], e) for e in r["events"]]
        for a in range(0, int(r["seconds"]), 300):
            part = [s for s in samples if a <= s["at"] < a + 300]
            queue = [max(s["queuedApp"], s["queuedMic"]) for s in part]
            cpu = 100 * (part[-1]["cpuSeconds"] - part[0]["cpuSeconds"]) / (part[-1]["at"] - part[0]["at"])
            sub = {**r, "events": [e for at, e in events if a <= at < a + 300]}
            preview = pace({"result": {"files": [sub]}})[1]["preview"]
            memory = [s["memoryMB"] for s in part]
            print(f'| {a // 60}–{a // 60 + 5} | {score.quantile(memory, 0.5):.0f} | {max(memory):.0f} | {score.quantile(queue, 0.95):.2f} | {max(queue):.2f} | {cpu:.0f} | {score.quantile(preview, 0.95):.2f} |')
        rows = []
        for c in ("app", "mic"):
            said = " ".join(s["text"] for s in m["meeting"]["speech"] if s["stream"] == c)
            row = score.edits(said, " ".join(l["text"] for l in r["lines"] if l["stream"] == c))
            rows.append(row)
            print(f"- {c}: word error rate {rate(row)}")
        out["meeting"] = {**figures, "firstText": shown["any"], "finalText": shown["final"], "uncoveredHalfSeconds": missing, "queue": r["queue"],
                          "wordErrors": dict(zip(("app", "mic"), rows)), "finishSeconds": r["finishSeconds"]}
        print(f'- Finishing after Stop: {r["finishSeconds"]:.2f} s. Status: {r["status"]}')


def main():
    folder = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else ROOT / "Benchmarks/Phase1A1"
    m = json.loads((folder / "manifest.json" if (folder / "manifest.json").exists() else ROOT / "DerivedData/WindowProbe/audio/manifest.json").read_text())
    out = {}
    matrix(folder, m, out)
    paced(folder, m, out)
    meeting(folder, m, out)
    languages(folder, m, out)
    echoes(folder, m, out)
    replies(folder, m, out)
    (folder / "scores.json").write_text(json.dumps(out, ensure_ascii=False, sort_keys=True, separators=(",", ":")))


if __name__ == "__main__":
    main()
