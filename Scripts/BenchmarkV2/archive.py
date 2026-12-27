"""Freeze a completed v1 run and rescore saved hypotheses in a separate local archive."""
import argparse
import json
import os
import shutil
import subprocess
import tempfile
import wave
from pathlib import Path

from common import RATE, atomic, digest, marker_hits, pcm, score, tokens, distance
from prepare import sentence_assets

I_IDS = {f"I-endurance-{m}m" for m in (5, 15, 30, 60)}
MODELS = ("openai_whisper-small", "openai_whisper-large-v3-v20240930_turbo_632MB")


def inventory(root, partial=False):
    files = [root/"Reports"/(model+"-paced.log") for model in MODELS]
    check = subprocess.run(["/usr/sbin/lsof", "-t", *files], capture_output=True, text=True)
    if check.stdout.strip() or check.stderr.strip() or check.returncode != 1:
        raise RuntimeError("A log is open or writer status could not be verified")
    for model in MODELS:
        data = json.loads((root/"Reports"/(model+"-paced.json")).read_text())
        rows = {r["id"] for r in data["fixtures"] if r["experiment"]=="I"}
        if not partial and (rows != I_IDS or not data["complete"]):
            raise RuntimeError(f"{model} has {len(rows)}/4 committed endurance rows")


def reconstruct(root, meta, body, sentences):
    # Match the original generator at the sample level. A clipped sentence has
    # an explicitly unknown suffix; accuracy is then reported as a range.
    marker, frame = 0, 0
    ref, tail, markers = [], [], []
    spans = []
    for text, block in sentences:
        byte = body.find(block)
        if byte < 0 or byte % 2:
            raise ValueError("Unknown body sentence")
        spans.append((byte//2, (byte+len(block))//2, text))
    with wave.open(str(root/meta["relativePath"])) as wav:
        total = wav.getnframes()
        while frame < total:
            blocks = []
            if frame >= marker*60*RATE:
                markers.append(dict(frame=frame, minute=marker))
                blocks += [("marker", pcm(root/"work"/f"marker-{marker}.wav")), ("gap", bytes(9600))]
                marker += 1
            blocks += [("body", body), ("gap", bytes(8000))]
            for kind, data in blocks:
                n = min(total-frame, len(data)//2)
                if wav.readframes(n) != data[:2*n]:
                    raise ValueError("Endurance reconstruction diverged at frame "+str(frame))
                if kind == "marker" and n == len(data)//2:
                    ref.append(f"Timestamp check at minute {marker-1}.")
                if kind == "body":
                    for start, end, text in spans:
                        if end <= n:
                            ref.append(text)
                        elif start < n:
                            tail = tokens(text)
                frame += n
    return " ".join(ref), tail, markers


def rescore(root):
    manifest = json.loads((root/"Manifests/suite.json").read_text())
    fixtures = {f["id"]:f for f in manifest["fixtures"]}
    a = fixtures["A-en-30s"]
    body = pcm(root/a["relativePath"])
    sents = sentence_assets(root, a["referenceTranscript"], body)
    truth = {fid: reconstruct(root, fixtures[fid], body, sents) for fid in sorted(I_IDS)}
    reports = {}
    for model in MODELS:
        saved = {}
        for suffix in ("", "-paced"):
            report = json.loads((root/"Reports"/(model+suffix+".json")).read_text())
            saved.update({r["id"]:r for r in report["fixtures"]})
        rows = []
        for fid, r in saved.items():
            f = fixtures[fid]
            if f["checksumSHA256"] != r["fixtureChecksumSHA256"] or f.get("applicationChecksumSHA256") != r.get("applicationChecksumSHA256"):
                raise ValueError(f"Wrong fixture bytes in {fid}")
            row = dict(id=fid, experiment=f["experiment"], paced=r["paced"], drops=r["transcriptionDrops"],
                       audioSeconds=r["audioSeconds"], originalWER=r.get("wordErrorRate"))
            if f["experiment"] == "I":
                text, tail, markers = truth[fid]
                hyp = tokens(r["hypothesis"])
                base = tokens(text)
                candidates = []
                for k in range(len(tail)+1):
                    words = base+tail[:k]
                    edits = distance(words, hyp)
                    candidates.append(edits/len(words))
                row.update(wer=min(candidates) if not tail else None,
                           werRange=[min(candidates),max(candidates)], finalWordUncertain=bool(tail),
                           markerCount=len(markers), foundMinutes=marker_hits(r["segments"], markers))
            elif f["experiment"] in {"B","H","E2"}:
                row["excludedReason"] = {"B":"Unverified actual hard cut", "H":"Pause/stop oracle incompatible",
                                         "E2":"Mixed speaker order ambiguous"}[f["experiment"]]
            else:
                ref = f["referenceTranscript"]
                row["microphone"] = score(ref, r["microphoneHypothesis"])
                if f.get("applicationReferenceTranscript"):
                    row["application"] = score(f["applicationReferenceTranscript"], r["applicationHypothesis"])
                if not ref:
                    row["silenceWords"] = len(tokens(r["hypothesis"]))
            if row["drops"]:
                row["excludedReason"] = "Queue overflow"
            rows.append(row)
        reports[model] = rows
    return reports


def archive(root, destination, partial=False):
    root, destination = root.resolve(), destination.resolve()
    if destination.exists() or destination == root or root in destination.parents and not root/"History" in destination.parents:
        raise ValueError("Choose a NEW archive under History or outside the original suite")
    inventory(root, partial)
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as temp:
        stage = Path(temp)/"archive"
        stage.mkdir()
        raw = stage/"original"
        for name in ("Fixtures","work","Reports","Manifests","Configurations"):
            shutil.copytree(root/name,raw/name)
        hashes = {}
        for p in sorted(raw.rglob("*")):
            if p.is_file():
                rel = p.relative_to(raw)
                hashes[str(rel)] = digest(p)
                if digest(root/rel) != hashes[str(rel)]:
                    raise RuntimeError("Source changed during archival")
        for f in json.loads((raw/"Manifests/suite.json").read_text())["fixtures"]:
            for key,hkey in [("relativePath","checksumSHA256"),("applicationRelativePath","applicationChecksumSHA256")]:
                if f.get(key) and hashes.get(f[key]) != f[hkey]:
                    raise ValueError("Manifest checksum mismatch")
        inventory(root, partial)
        atomic(stage/"original-checksums.json", hashes)
        source = stage/"source-at-archive"
        source_hashes = {}
        for rel in ("Scripts/generate-asr-fixtures.py", "Scripts/compare-asr-results.py",
                    "Scripts/run-asr-benchmarks.zsh", "Sources/Diagnostics/ASRBaselineBenchmark.swift",
                    "Tests/ASRBaselineTests.swift"):
            origin = root.parent/rel
            if origin.is_file():
                dest = source/rel
                dest.parent.mkdir(parents=True,exist_ok=True)
                shutil.copyfile(origin,dest)
                source_hashes[rel] = digest(dest)
        atomic(stage/"source-at-archive-checksums.json",source_hashes)
        reports = rescore(raw)
        atomic(stage/"comparison-v2.json", {"scoring":"NFC, casefold, L/M/N word runs; literal script",
                                            "fixtures": reports})
        lines = ["# Corrected historical comparison", "", "Saved hypotheses, original model settings. WER on repeated synthetic speech.", "",
                 "| Model | Fixture | WER or final-word sensitivity | Markers |", "|---|---|---:|---:|"]
        for model, rows in reports.items():
            for r in rows:
                if r["experiment"] == "I":
                    low, high = r["werRange"]
                    value = f"{low:.2%}" if low==high else f"{low:.2%}–{high:.2%}"
                    lines.append(f"| {model} | {r['id']} | {value} | {len(r['foundMinutes'])}/{r['markerCount']} |")
        (stage/"comparison-v2.md").write_text("\n".join(lines)+"\n")
        os.rename(stage,destination)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("original", type=Path)
    parser.add_argument("destination", type=Path)
    parser.add_argument("--closed-partial", action="store_true",
                        help="Use only after confirming the original launcher exited without all eight rows")
    args = parser.parse_args()
    archive(args.original,args.destination,args.closed_partial)
