"""Real Hindi-English software tutorials: the first three minutes of 16. Reads only what is on disk.

MUCS 2021 sub-task 2 test set, OpenSLR 104, CC BY-SA 4.0. One prepared speaker each, not conversation."""
import hashlib
import io
import tarfile
import wave

import numpy as np

from common import DOWNLOADS, save

SECONDS, TUNING, HELD_OUT = 180, 4, 12


def prepare():
    audio, text = {}, {}
    with tarfile.open(DOWNLOADS / "mucs-hien/Hindi-English_test.tar.gz") as tar:
        for member in tar:  # read in memory, nothing is unpacked
            if member.isfile():
                name, data = member.name.rsplit("/", 1)[-1], tar.extractfile(member).read()
                (audio if name.endswith(".wav") else text)[name.removesuffix(".wav")] = data
    said = dict(line.split(" ", 1) for line in text["text"].decode().splitlines() if " " in line)
    parts, speaker = {}, {}
    for line in text["segments"].decode().splitlines():
        utterance, recording, start, end = line.split()
        parts.setdefault(recording, []).append((float(start), float(end), said.get(utterance, "")))
        speaker[recording] = utterance.split("_")[0]
    rows, tuning = [], set()
    for recording in sorted(parts, key=lambda r: hashlib.sha256(r.encode()).hexdigest()):  # an order that knows nothing of the content
        kind = "tuning" if len(tuning) < TUNING and speaker[recording] not in tuning else "held-out"
        if kind == "held-out" and (speaker[recording] in tuning or sum(r["set"] == kind for r in rows) == HELD_OUT):
            continue
        if kind == "tuning":
            tuning.add(speaker[recording])
        inside = [p for p in sorted(parts[recording]) if p[1] <= SECONDS]
        with wave.open(io.BytesIO(audio[recording])) as f:
            assert (f.getframerate(), f.getnchannels(), f.getsampwidth()) == (16000, 1, 2)
            f.setpos(int(inside[0][0] * 16000))
            data = np.frombuffer(f.readframes(int((inside[-1][1] - inside[0][0]) * 16000)), "<i2")
        rows.append({**save("mucs-" + recording, data), "set": kind, "speaker": speaker[recording], "reference": " ".join(p[2] for p in inside)})
    assert sum(r["set"] == "tuning" for r in rows) == TUNING
    return sorted(rows, key=lambda r: r["file"])
