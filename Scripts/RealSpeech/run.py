#!/usr/bin/env python3
"""Real recordings through the app's live transcription, network denied. Keeps the evidence.

Usage: run.py <ami|fleurs|mucs>... [--only <job>] [--try]
The probe, the model and the settings are those of Scripts/WindowProbe. Commit first: the recorded
commit must describe the code. A result that exists is never replaced. --try skips both rules.

What the model wrote is in the result. Results for MUCS stay in DerivedData, because its license
asks that anything adapted from it carries the same license. report.py scores all of them."""
import datetime
import importlib
import json
import subprocess
import sys

from common import AUDIO, OUT, ROOT

sys.path.insert(0, str(ROOT / "Scripts/WindowProbe"))
import importlib.util
spec = importlib.util.spec_from_file_location("window_run", ROOT / "Scripts/WindowProbe/run.py")
window = importlib.util.module_from_spec(spec)
spec.loader.exec_module(window)
import build

EVIDENCE = ROOT / "Benchmarks/RealSpeech1"
KNOWN = ROOT / "Benchmarks/Phase1A1-refresh"  # the last recorded probe
CURRENT = next(v for v in window.VARIANTS if v["name"] == "6-clip-0.5")  # the app's settings, previews off
OLD = next(v for v in window.VARIANTS if v["name"] == "1-six-second")


def folder(name):
    return OUT / "evidence/mucs" if name == "mucs" else EVIDENCE / name


def probe():
    """The recorded probe if nothing it is built from has changed since. macOS prepares the model again for every new build."""
    record = json.loads(next(KNOWN.glob("*/*.json")).read_text())["code"]
    binary = build.OUT / "probe"
    same = subprocess.run(["git", "diff", "--quiet", record["commit"], "HEAD", "--", "Sources", "Scripts/WindowProbe/Probe.swift",
                           "Scripts/WindowProbe/build.py"], cwd=ROOT).returncode == 0
    if same and binary.exists() and build.sha(binary) == record["probe_sha256"]:
        return binary, record["commit"]
    return build.build(), build.git("rev-parse", "HEAD").strip()


def jobs(name, rows):
    job = lambda title, mode, variant, files, language="auto": {"name": title, "mode": mode, "variant": variant, "language": language,
                                                              "previews": variant["previews"], "files": [r["file"] for r in files]}
    if name == "ami":
        headset = [r for r in rows if r["file"].endswith("headset.pcm")]
        return [job("current", "file", CURRENT, rows), job("whole", "whole", CURRENT, rows), job("six-second", "file", OLD, headset)]
    return [job("current", "file", CURRENT, rows), job("current-set-to-hindi", "file", CURRENT, rows, "hi")]


def main():
    args = sys.argv[1:]
    trial = "--try" in args
    only = args[args.index("--only") + 1] if "--only" in args else None
    for name in [a for a in args if a in ("ami", "fleurs", "mucs")]:
        changed = build.git("status", "--porcelain", "--", "Scripts/RealSpeech")
        if changed and not trial:
            sys.exit("Commit these first:\n" + changed)
        who = window.identity(trial)
        who["real_speech_scripts"] = {p.name: build.sha(p) for p in sorted((ROOT / "Scripts/RealSpeech").glob("*.py"))}
        rows = importlib.import_module(name).prepare()
        target = OUT / "try" / name if trial else folder(name)
        target.mkdir(parents=True, exist_ok=True)
        manifest = target / "manifest.json"
        if trial or not manifest.exists():
            manifest.write_text(json.dumps(rows, indent=1, ensure_ascii=False))
        elif json.loads(manifest.read_text()) != json.loads(json.dumps(rows)):
            sys.exit("The recordings changed since this folder was started.")
        binary, built = probe()
        who |= {"probe_sha256": build.sha(binary), "probe_built_from": built}
        for job in jobs(name, rows):
            path = target / f'{job["name"]}.json'
            if only not in (None, job["name"]) or path.exists() and not trial:
                continue
            plan, output = OUT / f"plan-{name}.json", OUT / f"output-{name}.json"
            plan.write_text(json.dumps({"model": str(window.MODEL), "output": str(output),
                                        "jobs": [{**job, "files": [str(AUDIO / f) for f in job["files"]]}]}))
            started = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
            if subprocess.run(["sandbox-exec", "-p", "(version 1)(allow default)(deny network*)", binary, plan]).returncode:
                sys.exit(f'The probe failed during {name} {job["name"]}.')
            text = output.read_text().replace("\\/", "/").replace(str(AUDIO) + "/", "")
            if str(ROOT.parent) in text:
                sys.exit("The result still contains a local path.")
            got = json.loads(text)["jobs"][0]
            for f in got["files"]:
                f.pop("decodes", None), f.pop("events", None), f.pop("submits", None)
            path.write_text(json.dumps({"part": name, "started": started, "variant": job["variant"], "language": job["language"], "mode": job["mode"],
                                        "code": who, "inputs": {r["file"]: r["sha256"] for r in rows if r["file"] in job["files"]}, "result": got},
                                       ensure_ascii=False, separators=(",", ":")))
            if not trial:
                path.chmod(0o444)
            seconds = sum(f["seconds"] for f in got["files"])
            print("Recorded", name, job["name"], round(seconds / 60, 1), "min of audio in", round(sum(f["processingSeconds"] for f in got["files"])), "s", flush=True)


if __name__ == "__main__":
    main()
