#!/usr/bin/env python3
"""Tables from the load evidence. Usage: report.py [folder]"""
import importlib.util
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Scripts/WindowProbe"))
import score
spec = importlib.util.spec_from_file_location("window_report", ROOT / "Scripts/WindowProbe/report.py")
window = importlib.util.module_from_spec(spec)
spec.loader.exec_module(window)


def busy(intervals, start, end):
    """Seconds in which at least one decode was running."""
    total, reach = 0.0, start
    for a, b in sorted(intervals):
        a, b = max(a, reach), min(b, end)
        if b > a:
            total, reach = total + b - a, b
    return total


def main():
    named = [a for a in sys.argv[1:] if not a.startswith("--")]
    folder = ROOT / (named[0] if named else "Benchmarks/NoisyRoom1")
    audio = {(m["kind"], m["seconds"]): m for m in json.loads((folder / "manifest.json").read_text())}
    order = lambda p: int(p.stem.split("-")[0])
    out = {}
    print("| Run | Session | Model busy | Decodes per min | One decode, median / p95 s | First text s, median / p95 / max | Preview s, p95 | Queue s, max | first and last third | Audio lost s | Processor | Memory MB | Mac power W, before and during | Other programs' CPU |")
    print("|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|")
    for path in sorted((p for p in folder.glob("*.json") if p.stem[0].isdigit()), key=order):
        record = json.loads(path.read_text())
        r, seconds, m = record["result"]["files"][0], record["seconds"], audio[record["kind"], record["seconds"]]
        zero, q = r["zero"], score.quantile
        decodes = [(d["start"] - zero, d["end"] - zero, d["audio"]) for d in r.get("decodes", [])]
        used = busy([d[:2] for d in decodes], 0, seconds)
        took = [b - a for a, b, _ in decodes]
        spans = {c: [(s["start"], s["end"]) for s in m[c]["speech"]] for c in ("app", "mic")}
        _, figures, shown, missing = window.pace(record["result"] and {"result": {"files": [r]}}, spans)
        samples = [s for s in r["samples"] if s["at"] <= seconds]
        queue = [max(s["queuedApp"], s["queuedMic"]) for s in samples]
        third = len(queue) // 3
        lost = sum(c["lostSeconds"] for c in r["queue"].values())
        cpu = 100 * (samples[-1]["cpuSeconds"] - samples[0]["cpuSeconds"]) / (samples[-1]["at"] - samples[0]["at"])
        watts = lambda rows: q([x["watts"] for x in rows if x["watts"]], 0.5)
        # The probe loads the model first. Only the part with sound counts.
        during = record["machine"][-(seconds // 5):]
        errors = {}
        for c in ("app", "mic"):
            whole = [s for s in m[c]["speech"] if s.get("whole", True)]
            if whole:
                end = max(s["end"] for s in whole)
                errors[c] = score.edits(" ".join(s["text"] for s in whole), " ".join(l["text"] for l in r["lines"] if l["stream"] == c and (l["start"] + l["end"]) / 2 < end))
        words = score.add(list(errors.values())) if errors else None
        text = [l["text"] for l in r["lines"]] if not any(spans.values()) else []
        row = {"busy": round(100 * used / seconds, 1), "decodes": len(decodes), "firstText": shown["any"], "uncovered": missing, "queueMax": max(queue),
               "queueThirds": [q(queue[:third], 0.95), q(queue[-third:], 0.95)], "lost": lost, "cpu": round(cpu, 1), "memoryMax": round(max(s["memoryMB"] for s in samples)),
               "watts": [watts(record["idle"]), watts(during)], "others": [q([x["othersCPU"] for x in record["idle"]], 0.5), q([x["othersCPU"] for x in during], 0.5)],
               "wordErrors": words, "linesOnNoise": len(text), "status": r["status"], "finish": r["finishSeconds"]}
        out[path.stem] = row
        first = window.spread(shown["any"]) if shown["any"] else "–"
        print(f'| {path.stem} | {record["variant"]["name"]} | **{row["busy"]:.0f}%** | {60 * len(decodes) / seconds:.0f} | {q(took, 0.5) or 0:.2f} / {q(took, 0.95) or 0:.2f} | {first} | {f"{q(figures["preview"], 0.95):.2f}" if figures["preview"] else "–"} '
              f'| {max(queue):.2f} | {row["queueThirds"][0]:.2f}, {row["queueThirds"][1]:.2f} | {lost:.2f} | {cpu:.0f}% | {row["memoryMax"]} | {row["watts"][0]:.0f}, {row["watts"][1]:.0f} | {row["others"][0]}%, {row["others"][1]}% |')
    print("\n| Run | Word errors | Moments of speech without text | Lines written | Status |\n|---|---:|---:|---:|---|")
    for name, row in out.items():
        w = row["wordErrors"]
        print(f'| {name} | {f"{score.percent(w):.1f}% of {w["words"]}" if w else "–"} | {row["uncovered"]} | {row["linesOnNoise"] or "–"} | {row["status"]} |')
    if "--write" in sys.argv:
        (folder / "scores.json").write_text(json.dumps(out, indent=1, sort_keys=True) + "\n")


if __name__ == "__main__":
    main()
