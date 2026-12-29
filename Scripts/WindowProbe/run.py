#!/usr/bin/env python3
"""Measures live transcription with a real local model, network denied, and keeps the evidence.

Usage: run.py <part>... [--out <folder>] [--only <variant>] [--try]
  fixtures   build the recordings (installed macOS voices, and AMI clips already on disk)
  echo       both channels of meetings played through speakers
  cancelled  the same microphones after an experimental echo canceller that is not in the app
  aec        the same, with clock drift and a distorting speaker (Scripts/EchoProbe/study.py --save)
  languages  English, Indian English, Hindi and Hinglish
  matrix     every windowing variant on the known text and the real meetings
  paced      every variant at the speed of speech, both channels at once
  meeting    30 minutes at the speed of speech, both channels, previews on

Each variant gets its own file. A file that exists is never replaced: choose another folder to run
again. Code under test must be committed first, so the recorded commit describes it. --try skips
both rules and writes to DerivedData. report.py turns the evidence into tables."""
import datetime
import hashlib
import json
import platform
import subprocess
import sys

import build
import fixtures
from build import OUT, ROOT, git, sha

MODEL = ROOT / "LocalModels/openai_whisper-large-v3-v20240930_turbo_632MB"
OFF = {"partialSeconds": 2.0, "silenceSeconds": 0.5}


def variant(name, about, engine="current", previews=False, **settings):
    return {"name": name, "about": about, "engine": engine, "previews": previews, **settings}


# Each step adds one change to the step before it. Previews are off in the middle steps, so that every
# final line is a fresh decode. The paced part turns them on for all, to compare how fast text appears.
VARIANTS = [
    variant("1-six-second", "Original: cut every 6 s, fixed level 0.005, one preview (revision 10a4bbe)", "sixSecond", True, unreadTail=0.0),
    variant("2-twelve-second", "12 s window cut at the quietest moment, fixed level 0.005", windowSeconds=12.0, preRollSeconds=0.0, speechLevel=0.005, unreadTail=0.0, **OFF),
    variant("3-adaptive-level", "and a level that follows the room", windowSeconds=12.0, preRollSeconds=0.0, speechLevel=0.002, unreadTail=0.0, **OFF),
    variant("4-pre-roll", "and 300 ms of lead-in", windowSeconds=12.0, preRollSeconds=0.3, speechLevel=0.002, unreadTail=0.0, **OFF),
    variant("5-clip-0", "Same settings as step 4, run again: windowClipTime 0", windowSeconds=12.0, preRollSeconds=0.3, speechLevel=0.002, unreadTail=0.0, **OFF),
    variant("6-clip-0.5", "and windowClipTime 0.5", windowSeconds=12.0, preRollSeconds=0.3, speechLevel=0.002, unreadTail=0.5, **OFF),
    variant("7-production", "The app's own defaults, previews on", "app", True),
]
PRODUCTION = VARIANTS[-1]


def model_identity():
    listing = [(str(p.relative_to(MODEL)), sha(p)) for p in sorted(MODEL.rglob("*")) if p.is_file() and not p.name.startswith(".")]
    return {"folder": MODEL.name, "files": len(listing),
            "sha256": hashlib.sha256(json.dumps(listing).encode()).hexdigest(), "note": "SHA-256 over the sorted list of file names and checksums"}


def identity(trial):
    changed = [line for line in git("status", "--porcelain", "--untracked-files=no", "--", "Sources", "Scripts/WindowProbe").splitlines()]
    if changed and not trial:
        sys.exit("Commit these first, so the evidence names the code it measured:\n" + "\n".join(changed))
    scripts = ["Probe.swift", "build.py", "fixtures.py", "run.py", "score.py", "texts.py"]
    return {"commit": git("rev-parse", "HEAD").strip(), "uncommitted": changed, "six_second_commit": git("rev-parse", build.SIX_SECOND).strip(),
            "scripts": {s: sha(ROOT / "Scripts/WindowProbe" / s) for s in scripts},
            "sources": {s: sha(ROOT / s) for s in ("Sources/Transcription/WindowedTranscriptionSession.swift", "Sources/Providers/WhisperKitProvider.swift",
                                                   "Sources/Transcription/AudioChunkScheduler.swift", "Sources/UI/TranscriptWorkspace.swift",
                                                   "Sources/Speakers/TranscriptEcho.swift")},
            "whisperkit_revision": "a2e6e622cb6d26dda8df9f3182bd72575432e655", "model": model_identity(),
            "machine": {"chip": subprocess.run(["sysctl", "-n", "machdep.cpu.brand_string"], capture_output=True, text=True).stdout.strip(),
                        "memoryGB": int(subprocess.run(["sysctl", "-n", "hw.memsize"], capture_output=True, text=True).stdout) >> 30,
                        "macOS": platform.mac_ver()[0]}}


def jobs(part, m):
    path = lambda row: str(fixtures.AUDIO / row["file"])
    job = lambda mode, v, files, language="auto", name=None: {"name": name or v["name"], "mode": mode, "variant": v, "language": language,
                                                                  "previews": v["previews"] or mode == "live", "files": files}
    if part == "echo":
        files = [path(e[c]) for e in m["echo"] for c in ("app", "mic")]
        return [job("file", PRODUCTION, files)]
    if part == "cancelled":
        return [job("file", PRODUCTION, [path(e["cancelled"]) for e in m["echo"]])]
    if part == "aec":
        chosen = ("ideal", "device clocks 100 ppm apart", "100 ppm, corrected to within 5", "likely laptop: distorts, 5 ppm left")
        return [job("file", PRODUCTION, [path(r) for r in m["aec"] if r["condition"] in chosen])]
    if part == "languages":
        rows = m["languages"]
        hindi = [path(r) for r in rows if r["language"] in ("hi", "hinglish")]
        return [job("file", PRODUCTION, [path(r) for r in rows]), job("file", PRODUCTION, hindi, "hi", "7-production-set-to-hindi")]
    if part == "matrix":
        files = [path(r) for r in m["known text"] + m["real"]]
        return [job("whole", PRODUCTION, files, name="whole-passage")] + [job("file", v, files) for v in VARIANTS]
    if part == "paced":
        by = {r["file"]: r for r in m["known text"]}
        pair = [path(by["heldout-2-tara-brisk.pcm"]), path(by["heldout-4-evan-brisk.pcm"])]
        return [job("live", v, pair) for v in VARIANTS]
    if part == "meeting":
        return [job("live", PRODUCTION, [path(m["meeting"]["app"]), path(m["meeting"]["mic"])])]
    sys.exit(f"Unknown part {part}")


def main():
    args = sys.argv[1:]
    trial = "--try" in args
    folder = ROOT / args[args.index("--out") + 1] if "--out" in args else OUT / "try" if trial else ROOT / "Benchmarks/Phase1A1"
    parts = [a for a in args if a in ("echo", "cancelled", "aec", "languages", "matrix", "paced", "meeting")]
    if "fixtures" in args or not (fixtures.AUDIO / "manifest.json").exists():
        fixtures.main()
    if not parts:
        return
    m = json.loads((fixtures.AUDIO / "manifest.json").read_text())
    if "aec" in parts:
        m["aec"] = json.loads((fixtures.AUDIO / "aec.json").read_text())
    who = identity(trial)
    binary = build.build()
    who["probe_sha256"] = sha(binary)
    for part in parts:
        target = folder / part
        target.mkdir(parents=True, exist_ok=True)
        todo = [j for j in jobs(part, m) if trial or not (target / f'{j["name"]}.json').exists()]
        if "--only" in args:
            todo = [j for j in todo if j["name"] == args[args.index("--only") + 1]]
        if not todo:
            print(part, "already recorded")
            continue
        for file in {f for j in todo for f in j["files"]}:  # the audio must be what the manifest describes
            name = file.rsplit("/", 1)[1]
            if f'"{name}", "sha256": "{sha(file)}"' not in json.dumps(m, ensure_ascii=False):
                sys.exit(f"{name} differs from the manifest. Rebuild the fixtures.")
        plan, output = OUT / f"plan-{part}.json", OUT / f"output-{part}.json"
        plan.write_text(json.dumps({"model": str(MODEL), "output": str(output), "jobs": todo}))
        started = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
        result = subprocess.run(["sandbox-exec", "-p", "(version 1)(allow default)(deny network*)", binary, plan])
        if result.returncode:
            sys.exit(f"The probe failed during {part}.")
        # No path on this Mac belongs in the evidence. Foundation writes "/" as "\\/".
        text = output.read_text().replace("\\/", "/").replace(str(fixtures.AUDIO) + "/", "")
        if str(ROOT.parent) in text:
            sys.exit("The result still contains a local path.")
        for asked, got in zip(todo, json.loads(text)["jobs"], strict=True):
            files = [f.rsplit("/", 1)[1] for f in asked["files"]]
            record = {"part": part, "started": started, "variant": asked["variant"], "language": asked["language"], "mode": asked["mode"],
                      "code": who, "inputs": {f: sha(fixtures.AUDIO / f) for f in files}, "result": got}
            path = target / f'{asked["name"]}.json'
            path.write_text(json.dumps(record, ensure_ascii=False, separators=(",", ":")))
            if not trial:
                path.chmod(0o444)
        print("Recorded", part, flush=True)
    if not trial:
        copy = folder / "manifest.json"
        if not copy.exists():
            copy.write_text(json.dumps(m, indent=1, ensure_ascii=False))
            copy.chmod(0o444)
        elif json.loads(copy.read_text()) != m:
            sys.exit("The fixtures changed since this folder was started.")


if __name__ == "__main__":
    main()
