#!/usr/bin/env python3
"""Prepares six real AMI meetings for benchmark.py --real. Needs pyarrow. Contacts nothing.

AMI Meeting Corpus, CC BY 4.0. Setup and pinned sources: Documentation/SPEAKER_BENCHMARK_RESULTS.md.
Reference turns are the "only_words" RTTM files of BUTSpeechFIT/AMI-diarization-setup.
The labels shipped with the audio are used only to cross-check them."""
import hashlib
import io
import json
import sys
import wave
from pathlib import Path

from score import score

AUDIO_SHA256 = "d0d57a08d591f0eb22a039e9c7da87715735b6fe13ff87f79268a5d9bd960b1a"


def read_rttm(path):
    rows = [line.split() for line in path.read_text().splitlines() if line.startswith("SPEAKER")]
    return [(r[7], float(r[3]), float(r[3]) + float(r[4])) for r in rows if float(r[4]) > 0]


def build(root):
    import pyarrow.parquet as parquet
    source, out = root / "real", root / "fixtures-real"
    archive = source / "ami.parquet"
    with archive.open("rb") as f:
        if hashlib.file_digest(f, "sha256").hexdigest() != AUDIO_SHA256:
            sys.exit("ami.parquet differs from the pinned file")
    out.mkdir(exist_ok=True)
    manifest = []
    for batch in parquet.ParquetFile(archive).iter_batches(1):
        row = batch.to_pylist()[0]
        name = row["audio"]["path"].split(".")[0]
        with wave.open(io.BytesIO(row["audio"]["bytes"])) as f:
            if (f.getframerate(), f.getnchannels(), f.getsampwidth()) != (16000, 1, 2):
                sys.exit(f"unexpected audio format in {name}")
            data = f.readframes(f.getnframes())
        (out / f"{name}.pcm").write_bytes(data)
        turns = read_rttm(source / f"{name}.rttm")
        shipped = [t for t in zip(row["speakers"], row["timestamps_start"], row["timestamps_end"]) if t[2] > t[1]]
        check = score(turns, shipped)
        print(f'{name}: {len(data) / 32000 / 60:.1f} min, {check["referenceSpeakers"]} speakers, shipped labels differ '
              f'{100 * check["der"]:.1f}% (missed {check["missed"]:.0f} s, extra {check["falseAlarm"]:.0f} s, '
              f'speaker {check["confusion"]:.0f} s), names agree: {all(a == b for a, b in check["mapping"].items())}')
        manifest.append({"id": name, "tags": ["real"], "seconds": len(data) / 32000,
                         "speakers": check["referenceSpeakers"], "turns": turns})
    (out / "manifest.json").write_text(json.dumps(manifest, indent=1))


if __name__ == "__main__":
    build(Path(sys.argv[1]))
