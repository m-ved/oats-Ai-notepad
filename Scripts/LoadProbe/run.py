#!/usr/bin/env python3
"""How hard the app's live transcription works when both channels are never quiet. Real time, network denied.

Usage: run.py [--follow-up] [--out folder] [--only a,b] [--try]
Nothing is recorded: noise is generated and speech comes from the synthetic voices on disk. A slower Mac
is imitated by making every decode 1.5, 2 or 3 times longer. That is a simulation, not another Mac.
Commit first. A result that exists is never replaced."""
import datetime
import importlib.util
import json
import subprocess
import sys
import threading
import time
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Scripts/WindowProbe"))
import build
import fixtures
import run as window  # Scripts/WindowProbe/run.py, once this file runs as a program

OUT = ROOT / "DerivedData/LoadProbe"
AUDIO, RATE, SHORT, LONG = OUT / "audio", 16000, 120, 600
OLD = {**next(v for v in window.VARIANTS if v["name"] == "6-clip-0.5"), "name": "session of 87ac513", "previews": True}
timed = lambda slowdown=1.0: {"name": "app" if slowdown == 1 else f"app, decodes {slowdown}x longer", "engine": "timed", "slowdown": slowdown, "previews": True}
RUNS = [
    ("1-quiet-meeting", "quiet", SHORT, timed()), ("2-fan", "fan", SHORT, timed()), ("3-voices", "voices", SHORT, timed()),
    ("4-talk-over-voices", "talk", SHORT, timed()), ("5-old-voices", "voices", SHORT, OLD), ("6-old-talk-over-voices", "talk", SHORT, OLD),
    ("7-talk-1.5x", "talk", SHORT, timed(1.5)), ("8-talk-2x", "talk", SHORT, timed(2.0)), ("9-talk-3x", "talk", SHORT, timed(3.0)),
    ("10-voices-3x", "voices", SHORT, timed(3.0)), ("11-talk-ten-minutes", "talk", LONG, timed()),
]
FOLLOW_UP = [ # questions the first runs raised: what the earlier session does with a fan, a fan it ignored, and a slow Mac for longer
    ("1-old-fan", "fan", SHORT, OLD), ("2-soft-fan", "soft fan", SHORT, timed()), ("3-old-soft-fan", "soft fan", SHORT, OLD),
    ("4-voices-3x-ten-minutes", "voices", LONG, timed(3.0)),
    # What one interruption does at this Mac's full speed.
    ("5-one-stall-of-15s", "talk", SHORT, {**timed(), "name": "app, one decode delayed by 15 s", "stall": 15.0}),
]


def read(name):
    return np.frombuffer((fixtures.AUDIO / name).read_bytes(), "<i2").astype(np.float32) / 32768


def save(name, samples):
    AUDIO.mkdir(parents=True, exist_ok=True)
    path = AUDIO / f"{name}.pcm"
    path.write_bytes((np.clip(samples, -1, 1) * 32767).astype("<i2").tobytes())
    return {"file": path.name, "sha256": build.sha(path)}


def recordings(follow_up=False):
    m = json.loads((fixtures.AUDIO / "manifest.json").read_text())
    known, rng, out = m["known text"], np.random.default_rng(21), {}
    level = lambda x, rms: x * rms / np.sqrt(np.mean(x ** 2))

    def crowd(length, rms):
        """Ten voices at once from other rooms: never quiet, never clear."""
        total = np.zeros(length * RATE, np.float32)
        for _ in range(10):
            x = read(known[rng.integers(len(known))]["file"])
            total += np.resize(np.roll(x, rng.integers(len(x))), len(total)) * rng.uniform(0.5, 1)
        return level(total, rms)

    def talk(length, order):
        """Speech without a stop, and its text."""
        parts, spans, at = [], [], 0.0
        while at < length:
            r = known[order[len(parts) % len(order)]]
            x = level(read(r["file"]), 0.05)
            spans.append({"start": round(at, 2), "end": round(min(length, at + r["seconds"]), 2), "text": r["reference"], "whole": at + r["seconds"] <= length})
            parts.append(x)
            at += r["seconds"]
        return np.concatenate(parts)[:length * RATE], spans

    quiet = {c: read(m["meeting"][c]["file"])[:SHORT * RATE] for c in ("app", "mic")}
    out["quiet", SHORT] = {c: {**save(f"quiet-{c}", quiet[c]), "speech": [s for s in m["meeting"]["speech"] if s["stream"] == c and s["end"] < SHORT]} for c in quiet}
    out["fan", SHORT] = {c: {**save(f"fan-{c}", fixtures.noise(rng, SHORT * RATE, 0.005)), "speech": []} for c in ("app", "mic")}
    out["voices", SHORT] = {c: {**save(f"voices-{c}", crowd(SHORT, 0.01)), "speech": []} for c in ("app", "mic")}
    for length in (SHORT, LONG):
        out["talk", length] = {}
        for c, order in (("app", [9, 5, 11, 7, 1, 2]), ("mic", [7, 11, 5, 9, 3, 0])):
            speech, spans = talk(length, order)
            out["talk", length][c] = {**save(f"talk-{length}-{c}", speech + crowd(length, 0.01)), "speech": spans}
    # Added later, after everything else, so that the recordings above stay the same.
    if follow_up:
        out["soft fan", SHORT] = {c: {**save(f"soft-fan-{c}", fixtures.noise(rng, SHORT * RATE, 0.0018)), "speech": []} for c in ("app", "mic")}
        out["voices", LONG] = {c: {**save(f"voices-{LONG}-{c}", crowd(LONG, 0.01)), "speech": []} for c in ("app", "mic")}
    return out


class Sampler(threading.Thread):
    """Whole-Mac power and everything else that is running, every five seconds. Needs no rights."""
    def __init__(self):
        super().__init__(daemon=True)
        self.rows, self.go = [], True

    def run(self):
        while self.go:
            self.rows.append(sample())
            time.sleep(5)


def sample():
    text = subprocess.run(["ioreg", "-rn", "AppleSmartBattery"], capture_output=True, text=True).stdout
    watts = next((int(part.split("=")[1].split(",")[0].split("}")[0]) / 1000 for part in [text[text.find('"SystemLoad"='):]] if part.startswith('"SystemLoad"=')), None)
    others, own = 0.0, 0.0
    for line in subprocess.run(["ps", "-Ao", "pcpu=,comm="], capture_output=True, text=True).stdout.splitlines():
        share, name = line.split(None, 1)
        if name.endswith("WindowProbe/probe"):
            own += float(share)
        else:
            others += float(share)
    return {"at": round(time.time(), 1), "watts": watts, "othersCPU": round(others), "probeCPU": round(own)}


def main():
    args = sys.argv[1:]
    trial = "--try" in args
    changed = build.git("status", "--porcelain", "--", "Scripts/LoadProbe")
    if changed and not trial:
        sys.exit("Commit these first:\n" + changed)
    who = window.identity(trial)
    folder = OUT / "try" if trial else ROOT / (args[args.index("--out") + 1] if "--out" in args else "Benchmarks/NoisyRoom2" if "--follow-up" in args else "Benchmarks/NoisyRoom1")
    folder.mkdir(parents=True, exist_ok=True)
    only = args[args.index("--only") + 1].split(",") if "--only" in args else None
    more = "--follow-up" in args
    audio = recordings(more)
    manifest = [{"kind": k, "seconds": s, **v} for (k, s), v in audio.items()]
    path = folder / "manifest.json"
    if trial or not path.exists():
        path.write_text(json.dumps(manifest, indent=1, ensure_ascii=False))
    elif json.loads(path.read_text()) != json.loads(json.dumps(manifest)):
        sys.exit("The recordings changed since this folder was started.")
    binary = build.build()
    who |= {"probe_sha256": build.sha(binary), "load_script": build.sha(Path(__file__))}
    for name, kind, seconds, variant in FOLLOW_UP if more else RUNS:
        target = folder / f"{name}.json"
        if only and name not in only or target.exists() and not trial:
            continue
        files = [str(AUDIO / audio[kind, seconds][c]["file"]) for c in ("app", "mic")]
        plan, output = OUT / "plan.json", OUT / "output.json"
        plan.write_text(json.dumps({"model": str(window.MODEL), "output": str(output),
                                    "jobs": [{"name": name, "mode": "live", "variant": variant, "language": "auto", "previews": True, "files": files}]}))
        before = []
        for _ in range(4):  # the Mac without the probe, just before
            before.append(sample())
            time.sleep(5)
        sampler, started = Sampler(), datetime.datetime.now().astimezone().isoformat(timespec="seconds")
        sampler.start()
        code = subprocess.run(["sandbox-exec", "-p", "(version 1)(allow default)(deny network*)", binary, plan]).returncode
        sampler.go = False
        if code:
            sys.exit(f"The probe failed during {name}.")
        text = output.read_text().replace("\\/", "/").replace(str(AUDIO) + "/", "")
        if str(ROOT.parent) in text:
            sys.exit("The result still contains a local path.")
        thermal = subprocess.run(["pmset", "-g", "therm"], capture_output=True, text=True).stdout.strip()
        target.write_text(json.dumps({"kind": kind, "seconds": seconds, "variant": variant, "started": started, "code": who, "idle": before, "machine": sampler.rows,
                                      "thermal": thermal, "result": json.loads(text)["jobs"][0]}, ensure_ascii=False, separators=(",", ":")))
        if not trial:
            target.chmod(0o444)
        print("Recorded", name, flush=True)


if __name__ == "__main__":
    main()
