"""Run selected v2 fixtures with atomic, fixture-granularity recovery."""
import argparse
import fcntl
import json
import os
import platform
import subprocess
import sys
import time
import uuid
from pathlib import Path

from common import RATE, atomic, digest, marker_hits, pcm, phrase, score

SMALL = "openai_whisper-small"
TURBO = "openai_whisper-large-v3-v20240930_turbo_632MB"


def read(path):
    return json.loads(path.read_text())


def evaluate(row, fixture):
    streams = {}
    for s in row["segments"]:
        streams.setdefault(s["sourceStream"], []).append(s)
    hyp = {k: " ".join(s["text"] for s in v) for k, v in streams.items()}
    row["scores"] = {k: score(v, hyp.get(k, "")) for k, v in fixture["refs"].items()}
    if fixture["experiment"] == "B":
        start, end = fixture["interval"]
        cuts = row["capFrames"].get("microphone", [])
        crosses = any(start < c < end for c in cuts)
        verified = crosses if fixture["role"] == "boundary" else any(abs(c - 6*RATE) <= 1 for c in cuts) and all(c < start or c > end for c in cuts)
        row["verifiedExposure"] = verified
        row["targetRecognized"] = phrase(hyp.get("microphone", ""), fixture["target"])
        row["valid"] &= verified
    if fixture.get("markers"):
        segments = [dict(start=s["startTime"], end=s["endTime"], text=s["text"]) for s in streams.get("microphone", [])]
        row["foundMinutes"] = marker_hits(segments, fixture["markers"])
        row["expectedMinutes"] = [m["minute"] for m in fixture["markers"]]
    if fixture["experiment"] == "H":
        row["excludedSentencePresent"] = phrase(hyp.get("microphone", ""), fixture["excluded"])
        row["excludedPhrasesHeard"] = [term for term in fixture.get("excludedPhrases", [])
                                       if phrase(hyp.get("microphone", ""), term)]
        row["valid"] &= not (row["excludedSentencePresent"] or row["excludedPhrasesHeard"])
        for stream, track in fixture["tracks"].items():
            expected = fixture.get("stopFrame") or track["frames"]
            for p in fixture["pauses"]:
                if p["kind"] == "recordingPause":
                    expected -= p["end"] - p["start"]
            row["valid"] &= row["recordedFrames"].get(stream, 0) == expected
    return row


def run(args):
    suite, out, models, binary = (p.resolve() for p in (args.suite, args.run, args.models, args.binary))
    original = Path(__file__).resolve().parents[2]/"Benchmarks"
    if any(out == path or path in out.parents for path in (suite, models, original)):
        raise ValueError("Run storage must be separate from inputs and historical reports")
    manifest = read(suite/"suite.json")
    if manifest["version"] != 2:
        raise ValueError("Expected suite version 2")
    chosen = [f for f in manifest["fixtures"] if not args.experiments or f["experiment"] in args.experiments.split(",")]
    wanted = set(getattr(args, "fixture", None) or [])
    if wanted:
        chosen = [f for f in chosen if f["id"] in wanted]
        if {f["id"] for f in chosen} != wanted:
            raise ValueError("Unknown fixture or incompatible experiment filter")
    if not chosen:
        raise ValueError("No fixtures selected")
    out.mkdir(parents=True, exist_ok=True)
    with (out/"writer.lock").open("a+b") as lock:
        return run_locked(args, suite, out, models, binary, chosen, lock)


def eligible_seconds(f):
    end = max(track["frames"] for track in f["tracks"].values())
    if f.get("stopFrame") is not None:
        end = min(end, f["stopFrame"])
    skip = sum(max(0, min(end, p["end"]) - min(end, p["start"])) for p in f.get("pauses", []))
    return (end - skip) / RATE


def run_locked(args, suite, out, models, binary, chosen, lock):
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    spec = {"schema": 2, "suite": digest(suite/"suite.json"), "binary": digest(binary),
            "code": {p.name: digest(p) for p in (Path(__file__), Path(__file__).with_name("common.py"))},
            "paced": not args.burst, "models": args.model, "machine": platform.machine(),
            "hardware": subprocess.check_output(["sysctl", "-n", "hw.model"]).decode().strip(),
            "os": platform.mac_ver()[0], "modelAssets": {},
            "fixtures": [f["id"] for f in chosen]}
    for model in args.model:
        dirs = [models/model, models/"tokenizers"/("whisper-small" if model==SMALL else "whisper-large-v3-turbo")]
        for directory in dirs:
            if not directory.is_dir():
                raise ValueError("Missing local model or tokenizer")
            for path in sorted(directory.rglob("*")):
                if path.is_file():
                    spec["modelAssets"][str(path.relative_to(models))] = digest(path)
    for f in chosen:
        for track in f["tracks"].values():
            wav = (suite/track["file"]).resolve()
            if wav.parent != suite or digest(wav) != track["sha256"]:
                raise ValueError("Fixture hash/path mismatch")
    path = out/"ledger.json"
    if path.exists():
        ledger = read(path)
        if ledger["identity"] != spec:
            raise ValueError("Run inputs changed. Choose a fresh run directory.")
    else:
        if any(p.name != "writer.lock" for p in out.iterdir()):
            raise ValueError("Missing ledger in occupied directory")
        ledger = {"identity": spec, "created": time.time(), "entries": [
            {"model": m, "fixture": f["id"], "experiment": f["experiment"], "eligibleSeconds": eligible_seconds(f),
             "state": "Pending", "attempts": []}
            for m in args.model for f in chosen]}
    byid = {f["id"]: f for f in chosen}
    ledger["pid"] = os.getpid()
    for entry in ledger["entries"]:
        if entry["state"] in {"Running", "Completed", "Failed"} and entry["attempts"]:
            attempt = entry["attempts"][-1]
            saved = out/attempt["directory"]/"verified.json"
            native = saved.with_name("result.json")
            if entry["state"] == "Running" and not saved.exists() and native.exists():
                result = evaluate(read(native), byid[entry["fixture"]])
                atomic(saved, {"identity": [spec["suite"], spec["binary"], entry["model"],
                      entry["fixture"], attempt["directory"]], "result": result})
            if saved.exists():
                record = read(saved)
                check = digest(saved)
                if record["identity"] != [spec["suite"], spec["binary"], entry["model"], entry["fixture"], attempt["directory"]]:
                    raise ValueError("Checkpoint identity mismatch")
                if attempt.get("digest", check) != check:
                    raise ValueError("Corrupt checkpoint")
                entry["state"] = "Completed" if record["result"]["valid"] else "Failed"
                attempt.update(state=entry["state"], digest=check)
            elif entry["state"] == "Completed":
                raise ValueError("Missing completed checkpoint")
            elif entry["state"] == "Running":
                entry["state"] = attempt["state"] = "Interrupted"
    atomic(path, ledger)
    for entry in ledger["entries"]:
        if entry["state"] == "Completed" or entry["state"] in {"Failed","Interrupted"} and not args.retry:
            continue
        f = byid[entry["fixture"]]
        directory = uuid.uuid4().hex
        attempt = {"directory": directory, "state": "Running", "start": time.time()}
        entry["attempts"].append(attempt)
        entry["state"] = "Running"
        jobdir = out/directory
        jobdir.mkdir()
        atomic(path, ledger)
        try:
            tracks = {}
            for key, track in f["tracks"].items():
                wav = suite/track["file"]
                if wav.resolve().parent != suite or digest(wav) != track["sha256"]:
                    raise ValueError("Fixture hash/path mismatch")
                data = pcm(wav)
                if len(data) != track["frames"]*2:
                    raise ValueError("Frame count mismatch")
                raw = jobdir/(key+".pcm")
                raw.write_bytes(data)
                tracks[key] = str(raw)
            job = {"modelRoot": str(models), "model": entry["model"], "tracks": tracks,
                   "pauses": f.get("pauses", []), "stopFrame": f.get("stopFrame"),
                   "boundary": f["experiment"] == "B", "paced": not args.burst}
            atomic(jobdir/"job.json", job)
            with (jobdir/"runner.log").open("xb") as log:
                subprocess.run([binary, jobdir], stdout=log, stderr=subprocess.STDOUT,
                               pass_fds=(lock.fileno(),), check=True)
            result = evaluate(read(jobdir/"result.json"), f)
            verified = jobdir/"verified.json"
            atomic(verified, {"identity": [spec["suite"],spec["binary"],entry["model"],f["id"],directory],
                              "result": result})
            attempt["digest"] = digest(verified)
            entry["state"] = "Completed" if result["valid"] else "Failed"
        except (ValueError, OSError, subprocess.SubprocessError) as error:
            entry["state"] = "Failed"
            attempt["error"] = str(error)
        finally:
            for raw in jobdir.glob("*.pcm"):
                raw.unlink()
        attempt.update(state=entry["state"], end=time.time())
        atomic(path, ledger)
    return int(any(e["state"] != "Completed" for e in ledger["entries"]))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    for name in ("suite", "run", "models", "binary"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--model", action="append", choices=[SMALL, TURBO])
    parser.add_argument("--experiments")
    parser.add_argument("--fixture", action="append", help="Run one specific fixture; repeat for pairs")
    parser.add_argument("--burst", action="store_true")
    parser.add_argument("--retry", action="store_true", help="Retry interrupted/failed fixtures only")
    args = parser.parse_args()
    args.model = list(dict.fromkeys(args.model or [SMALL, TURBO]))
    sys.exit(run(args))
