#!/usr/bin/env python3
"""One change at a time against the app's live transcription of quiet speech. Network denied.

Usage: run.py <development|check|final|short|fleurs|mucs> [--second] [--only a,b] [--out folder] [--try]
Commit first: a result names the code that made it. A result that exists is never replaced."""
import datetime
import json
import subprocess
import sys

import quietbuild as build
import sets
from quietbuild import OUT, ROOT, git, sha
from common import AUDIO  # Scripts/RealSpeech

MODEL = ROOT / "LocalModels/openai_whisper-large-v3-v20240930_turbo_632MB"
APP = {"gate": "level", "minimum": 0.002, "maximum": 0.005, "multiple": 3.0, "preRollSeconds": 0.3, "silenceSeconds": 0.5, "windowSeconds": 12.0,
       "leadSeconds": 0.0, "gainTarget": 0.0}
VARIANTS = {
    "A-app": ("The app at 87ac513", {}),
    "B-lower-level": ("Speech starts at 1.5 times the quietest moment, between 0.001 and 0.005", {"multiple": 1.5, "minimum": 0.001}),
    "C-no-gate": ("Everything except digital silence is recognized", {"gate": "open"}),
    "D-longer-lead-in": ("One second of lead-in instead of 0.3", {"preRollSeconds": 1.0}),
    "E-hold": ("Speech starts as in the app and continues down to 1.5 times the quietest moment", {"hold": 1.5}),
    "F-sound-classifier": ("Apple's built-in sound classifier says speech, with one second of lead-in", {"gate": "sound", "confidence": 0.3, "gateGain": False, "preRollSeconds": 1.0}),
    "G-overlap": ("Each cut window is recognized with the two seconds before it", {"leadSeconds": 2.0}),
    "H-gain": ("Quiet windows are made louder before recognition", {"gainTarget": 0.05}),
}

KEEP = {"gate": "open", "multiple": 1.5, "minimum": 0.001}
SECOND = { # what the first round suggested: keep everything, and see what else helps
    "C-no-gate": VARIANTS["C-no-gate"],
    "I-pause-after-3": ("As C, and a pause ends a window of 3 s or more", {**KEEP, "leastSeconds": 3.0}),
    "J-pause-after-6": ("As C, and a pause ends a window of 6 s or more", {**KEEP, "leastSeconds": 6.0}),
    "K-no-gate-gain": ("As C, with quiet windows made louder", {"gate": "open", "gainTarget": 0.05}),
    "L-no-gate-overlap": ("As C, and each cut window is recognized with the two seconds before it", {"gate": "open", "leadSeconds": 2.0}),
    "M-no-gate-20s": ("As C, with windows of up to 20 s", {"gate": "open", "windowSeconds": 20.0}),
    "N-pause-3-gain": ("I and K together: pauses end windows of 3 s or more, and quiet windows are made louder", {**KEEP, "leastSeconds": 3.0, "gainTarget": 0.05}),
    "O-pause-6-gain": ("J and K together: pauses end windows of 6 s or more, and quiet windows are made louder", {**KEEP, "leastSeconds": 6.0, "gainTarget": 0.05}),
}
FINAL = {
    "A-app": VARIANTS["A-app"],
    "P-app-now": ("The app's live session as built from this commit, previews on", {"gate": "app"}),
    "R-release": ("As P, with two repairs made after the final evaluation: 1 s not read twice, and loops kept once. A second look at these recordings", {"gate": "app"}),
    "Q-full-pass": ("No live session: the model reads each recording in one pass. Measured after the choice, for comparison only", {"gate": "whole"}),
}
TAILS = { # the app's session after the final evaluation: phantom words in the last moment of a window
    f"T-tail-{tail}": (f"The app's live session, previews off. The last {tail} s of a window is not read twice", {"gate": "app", "previews": False, "unreadTail": tail})
    for tail in (0.5, 1.0, 1.5)
}
LANGUAGES = {
    "auto": ("The app: any of the model's languages, chosen again for every window", {}),
    "hindi": ("Always Hindi", {"language": "hi"}),
    "english": ("Always English", {"language": "en"}),
    "english-or-hindi": ("Chosen for every window, but only English or Hindi", {"detectable": ["en", "hi"]}),
}
DEFAULT = {"short": LANGUAGES, "fleurs": {"english-or-hindi": 0}, "mucs": {"english-or-hindi": 0}}


def main():
    args = sys.argv[1:]
    which, trial = args[0], "--try" in args
    # Untracked files under Sources are never compiled into the probe.
    changed = git("status", "--porcelain", "--", "Scripts/QuietProbe", "Scripts/RealSpeech") + \
        git("status", "--porcelain", "--untracked-files=no", "--", "Sources", "Scripts/WindowProbe/build.py")
    if changed and not trial:
        sys.exit("Commit these first:\n" + changed)
    # What the model wrote from MUCS stays out of Git, because of its license.
    folder = OUT / "try" if trial else OUT / "evidence" if which in ("mucs", "short") else ROOT / (args[args.index("--out") + 1] if "--out" in args else "Benchmarks/QuietSpeech1")
    target = folder / which
    target.mkdir(parents=True, exist_ok=True)
    rows = sets.rows(which)
    manifest = target / "manifest.json"
    if trial or not manifest.exists():
        manifest.write_text(json.dumps(rows, ensure_ascii=False))
    elif json.loads(manifest.read_text()) != json.loads(json.dumps(rows)):
        sys.exit("The recordings changed since this folder was started.")
    names = args[args.index("--only") + 1].split(",") if "--only" in args else list(DEFAULT.get(which, FINAL if which == "final" else SECOND if "--second" in args else VARIANTS))
    options = LANGUAGES if which in DEFAULT else {**VARIANTS, **SECOND, **FINAL, **TAILS}
    todo = [n for n in names if trial or not (target / f"{n}.json").exists()]
    binary = build.build()
    who = {"commit": git("rev-parse", "HEAD").strip(), "session_from": git("rev-parse", build.BASE).strip(), "probe_sha256": sha(binary),
           "model": MODEL.name, "scripts": {p.name: sha(p) for p in sorted((ROOT / "Scripts/QuietProbe").iterdir()) if p.is_file()}}
    jobs = [{"name": n, **APP, **options[n][1], "files": [str(AUDIO / r["file"]) for r in rows]} for n in todo]
    for job in jobs:  # one process each, so that memory and a failure belong to one variant
        plan, output = OUT / "plan.json", OUT / "output.json"
        plan.write_text(json.dumps({"model": str(MODEL), "output": str(output), "jobs": [job]}))
        started = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
        if subprocess.run(["sandbox-exec", "-p", "(version 1)(allow default)(deny network*)", binary, plan]).returncode:
            print("FAILED", job["name"], flush=True)
            continue
        text = output.read_text().replace("\\/", "/").replace(str(AUDIO) + "/", "")
        if str(ROOT.parent) in text:
            sys.exit("The result still contains a local path.")
        got = json.loads(text)["jobs"][0]
        path = target / f'{job["name"]}.json'
        path.write_text(json.dumps({"variant": job["name"], "about": options[job["name"]][0], "settings": {k: v for k, v in job.items() if k not in ("files", "name")},
                                    "started": started, "code": who, "inputs": {r["file"]: r["sha256"] for r in rows}, "result": got},
                                   ensure_ascii=False, separators=(",", ":")))
        if not trial:
            path.chmod(0o444)
        print("Recorded", which, job["name"], round(sum(f["processingSeconds"] for f in got["files"])), "s", flush=True)


if __name__ == "__main__":
    main()
