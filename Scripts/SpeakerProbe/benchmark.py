#!/usr/bin/env python3
"""Scores the baseline and, when the model files are present, SpeakerKit.

Exit 2 means inference did not run because the model is unavailable."""
import array
import json
import subprocess
import sys
from pathlib import Path

import fixtures
from score import score

NO_NETWORK = "(version 1)(allow default)(deny network*)"


def rows(manifest, turns_by_id):
    out = []
    for item in manifest:
        hyp = turns_by_id[item["id"]]
        exact, collar = score(item["turns"], hyp), score(item["turns"], hyp, 0.25)
        out.append({"id": item["id"], "tags": item["tags"], **exact, "derCollar": collar["der"]})
    return out


def show(title, results):
    print(f"\n{title}")
    print(f'{"fixture":16} {"DER":>7} {"±.25 s":>7} {"missed":>7} {"false":>7} {"confus.":>7}  speakers')
    rate = lambda x: "   n/a " if x is None else f"{100 * x:6.1f}%"
    for r in results:
        print(f'{r["id"]:16} {rate(r["der"])} {rate(r["derCollar"])} {r["missed"]:6.1f}s {r["falseAlarm"]:6.1f}s '
              f'{r["confusion"]:6.1f}s  {r["hypothesisSpeakers"]} of {r["referenceSpeakers"]}')
    speech = sum(r["referenceSpeech"] for r in results)
    errors = sum(r["missed"] + r["falseAlarm"] + r["confusion"] for r in results)
    exact = sum(r["hypothesisSpeakers"] == r["referenceSpeakers"] for r in results)
    print(f"pooled DER {100 * errors / speech:.1f}% over {speech:.0f} s of speech, speaker count exact in {exact}/{len(results)}")


def line_labels(manifest, results, turns_by_id, line=6.0):
    """What a reader would see: cut meetings into 6 s lines, label them by the app's 25% rule,
    and compare with whoever spoke most. Lines with under 1 s of speech are skipped."""
    def share(turns, start):
        out = {}
        for speaker, a, b in turns:
            if (shared := min(b, start + line) - max(a, start)) > 0:
                out[speaker] = out.get(speaker, 0) + shared
        return out

    counts = {"right": 0, "several, one right": 0, "wrong": 0, "unknown": 0}
    for item, result in zip(manifest, results):
        names = {label: name for name, label in result["mapping"].items()}
        for index in range(int(item["seconds"] / line) + 1):
            said, found = share(item["turns"], index * line), share(turns_by_id[item["id"]], index * line)
            if sum(said.values()) < 1:
                continue
            shown = [names.get(k) for k, v in found.items() if v == max(found.values()) or v >= line / 4]
            hit = bool(shown) and max(said, key=said.get) in shown
            counts["unknown" if not shown else "wrong" if not hit else "right" if len(shown) == 1 else "several, one right"] += 1
    return counts


def main():
    root, model = Path(sys.argv[1]), sys.argv[2]
    long, real = "--long" in sys.argv, "--real" in sys.argv
    folder = "fixtures-real" if real else "fixtures-long" if long else "fixtures"
    if real:  # prepared by real_speech.py
        manifest = json.loads((root / folder / "manifest.json").read_text())
    else:
        manifest = fixtures.build(root, fixtures.long_scripts() if long else None, folder)
    files = {i["id"]: root / folder / f'{i["id"]}.pcm' for i in manifest}

    # What the app shows without diarization: one label for all application audio.
    baseline = {}
    for item in manifest if real else []:
        # Real rooms defeat simple energy detection, so grant the baseline perfect speech detection.
        baseline[item["id"]] = [("application", s, e) for _, s, e in item["turns"]]
    for name, path in files.items() if not real else []:
        spans = fixtures.speech_spans(array.array("h", path.read_bytes()))
        baseline[name] = [("application", a / fixtures.RATE, b / fixtures.RATE) for a, b in spans]
    report = {"fixtures": manifest, "baseline": rows(manifest, baseline)}
    show(f'Baseline: {"reference" if real else "energy"} speech detection, one speaker label (no model)', report["baseline"])

    run = subprocess.run(["sandbox-exec", "-p", NO_NETWORK, root / "probe", model, *files.values()], capture_output=True)
    if run.returncode == 0:
        output = json.loads(run.stdout)
        found = {Path(r["file"]).stem: r for r in output["results"]}
        turns = {k: [(t["speaker"], t["start"], t["end"]) for t in v["turns"]] for k, v in found.items()}
        report["speakerkit"] = rows(manifest, turns)
        report["runtime"] = {"model": output["model"], "loadSeconds": output["loadSeconds"],
                             "results": [{k: v for k, v in r.items() if k != "turns"} for r in output["results"]]}
        show(f'SpeakerKit {output["model"]}, overlap enabled, network denied', report["speakerkit"])
        if real:
            report["lines"] = line_labels(manifest, report["speakerkit"], turns)
            total = sum(report["lines"].values())
            print(f"{total} six-second lines: " + ", ".join(f"{k} {100 * v / total:.1f}%" for k, v in report["lines"].items()))
        print(f'\nload {output["loadSeconds"]:.2f} s')
        for name, r in found.items():
            print(f'{name:16} RTF {r["seconds"] / r["audioSeconds"]:.4f}  CPU {100 * r["cpuSeconds"] / r["seconds"]:4.0f}% of one core'
                  f'  peak {r["peakMB"]:.0f} MB')
    else:
        print("\nSpeakerKit: NOT RUN.", run.stderr.decode().strip()[-2500:])
    (root / (folder.replace("fixtures", "report") + ".json")).write_text(json.dumps(report, indent=1, ensure_ascii=False))
    return run.returncode


if __name__ == "__main__":
    sys.exit(main())
