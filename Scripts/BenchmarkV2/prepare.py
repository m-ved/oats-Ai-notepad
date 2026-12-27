"""Build a new immutable suite using local synthetic speech. Never writes to v1."""
import argparse
import array
import hashlib
import json
import math
import os
import re
import tempfile
import wave
from pathlib import Path

from common import RATE, atomic, digest, pcm, phrase


def write_wav(path, data):
    with wave.open(str(path), "wb") as f:
        f.setparams((1, 2, RATE, 0, "NONE", "PCM"))
        f.writeframes(data)


def sentence_assets(root, ref, actual_body):
    texts = re.findall(r"[^.]+\.", ref)
    chunks = []
    for text in texts:
        text = text.strip()
        name = hashlib.sha256(text.encode()).hexdigest()[:12]
        chunks.append((text, pcm(root / "work" / f"sent-{name}.wav")))
    if not chunks:
        raise ValueError("Missing reference sentences")
    assembled = bytes(round(0.28*RATE)*2).join(audio for _, audio in chunks)
    if len(assembled) > len(actual_body) or assembled.ljust(len(actual_body), bytes(1)) != actual_body:
        raise ValueError("Reference sentences do not reproduce the source body PCM")
    return chunks


def trimmed(audio):
    samples = array.array("h", audio)
    indices = [i for i, v in enumerate(samples) if abs(v) > 250]
    if not indices:
        raise ValueError("Target contains no voiced samples")
    return audio[2*indices[0]:2*(indices[-1]+1)]


def build(root, out, include=None):
    manifest = json.loads((root / "Manifests/suite.json").read_text())
    fixtures = manifest["fixtures"]
    by_id = {f["id"]: f for f in fixtures}
    body = by_id["A-en-30s"]
    body_path = root/body["relativePath"]
    if digest(body_path) != body["checksumSHA256"]:
        raise ValueError("Changed source body")
    sentences = sentence_assets(root, body["referenceTranscript"], pcm(body_path))
    rows = []

    def add(fid, exp, tracks, refs, **extra):
        files = {}
        for stream, data in tracks.items():
            file = out / f"{fid}-{stream}.wav"
            write_wav(file, data)
            files[stream] = {"file": file.name, "sha256": digest(file), "frames": len(data)//2}
        rows.append(dict(id=fid, experiment=exp, tracks=files, refs=refs, **extra))

    for f in fixtures:
        exp, fid = f["experiment"], f["id"]
        if include and exp not in include or exp in {"I", "B", "H"}:
            continue
        name = "application" if exp == "E2" else "microphone"
        tracks, refs = {}, {}
        for stream, key, hashkey, ref in [(name, "relativePath", "checksumSHA256", "referenceTranscript"),
                ("application", "applicationRelativePath", "applicationChecksumSHA256", "applicationReferenceTranscript")]:
            if f.get(key):
                path = root / f[key]
                if digest(path) != f[hashkey]:
                    raise ValueError(f"Changed input {fid}")
                tracks[stream], refs[stream] = pcm(path), f[ref]
        add(fid, exp, tracks, refs, language=f.get("language"))

    for minutes in (5, 15, 30, 60) if not include or "I" in include else ():
        # Write complete utterances only. Reserve exact minute boundaries for markers.
        audio = bytearray()
        anchors, markers = [], []
        for minute in range(minutes):
            markers.append({"frame": len(audio)//2, "minute": minute})
            pool = [(f"Timestamp check at minute {minute}.", pcm(root/"work"/f"marker-{minute}.wav"))]
            i = 0
            limit = (minute+1)*60*RATE*2
            while True:
                text, block = pool[0] if i == 0 else sentences[(i-1) % len(sentences)]
                if len(audio) + len(block) > limit:
                    break
                start = len(audio)//2
                audio.extend(block)
                anchors.append({"start": start, "end": len(audio)//2, "text": text})
                audio.extend(bytes(min(8000, limit-len(audio))))
                i += 1
            audio.extend(bytes(limit-len(audio)))
        add(f"I-endurance-{minutes}m", "I", {"microphone": audio},
            {"microphone": " ".join(a["text"] for a in anchors)}, markers=markers, utterances=anchors)

    for i in range(10) if not include or "B" in include else ():
        target = by_id[f"B-boundary-{i+1:02}"]["targetWord"]
        word = trimmed(pcm(root/"work"/f"b{i}-word.wav"))
        carrier = trimmed(pcm(root/"work"/f"b{i}-prefix.wav"))
        # Use a suffix that cannot repeat the scored target ("transcription"
        # occurs in the original suffix and would yield a false positive).
        _, tail = next((text, audio) for text, audio in reversed(sentences) if not phrase(text, target))
        for role, center in (("boundary", 6), ("control", 4)):
            start = center*RATE-len(word)//4
            lead = (carrier * math.ceil(2*start/len(carrier)))[:2*start]
            audio = lead + word + tail
            add(f"B-{role}-{i+1:02}", "B", {"microphone": audio}, {}, role=role,
                target=target, pair=i+1, interval=[start, start+len(word)//2])
    a, b, c = sentences[:3]
    audio = a[1] + b[1] + c[1]
    start, end = len(a[1])//2, (len(a[1])+len(b[1]))//2
    for kind in ("recordingPause", "transcriptionPause", "stop") if not include or "H" in include else ():
        pauses = [] if kind == "stop" else [{"start": start, "end": end, "kind": kind}]
        add("H-"+kind, "H", {"microphone": audio}, {"microphone": a[0] if kind=="stop" else a[0]+" "+c[0]},
            pauses=pauses, stopFrame=start if kind=="stop" else None, excluded=b[0], excludedPhrases=["both rings", "serial queue", "mono audio"])
    atomic(out/"suite.json", {"version": 2, "rate": RATE, "fixtures": rows,
                              "sourceManifest": digest(root/"Manifests/suite.json"),
                              "generatorSha256": digest(Path(__file__)),
                              "utilitiesSha256": digest(Path(__file__).with_name("common.py"))})


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("original", type=Path)
    parser.add_argument("destination", type=Path)
    parser.add_argument("--experiments", help="Optional comma-separated subset")
    args = parser.parse_args()
    out = args.destination.resolve()
    root = args.original.resolve()
    if out.exists() or (root in out.parents and root/"History" not in out.parents):
        parser.error("Choose a fresh directory outside v1 inputs, or under its History directory")
    out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as tmp:
        stage = Path(tmp)/"suite"
        stage.mkdir()
        build(args.original, stage, set(args.experiments.split(",")) if args.experiments else None)
        os.rename(stage, out)


if __name__ == "__main__":
    main()
