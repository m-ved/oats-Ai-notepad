"""Development and final recordings for the quiet-speech work. Reads only what is on disk.

The minutes in FINAL were set aside before any experiment ran. No model had read them, and nothing
may be chosen by looking at them. They come from the same meetings as some development minutes, so
they test new speech in known rooms, not new rooms."""
import hashlib
import importlib
import io
import re
import sys
import tarfile
import wave
import zipfile
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Scripts/RealSpeech"))
import ami
import rules
from common import DOWNLOADS, save

RATE = 16000
DEVELOPMENT = [("TS3003a", "room", 900, 1200), ("ES2004b", "room", 900, 1200), ("TS3003a", "headset", 900, 1200), ("TS3003b", "headset", 900, 1200)]
CHECK = [(m, k, 1200, 1500) for m, k, _, _ in DEVELOPMENT]  # for combinations of what development suggested
FINAL = [("TS3003a", "room", 0, 600), ("ES2004b", "room", 1500, 2100), ("TS3003a", "headset", 0, 600), ("ES2004b", "headset", 1500, 2100),
         ("EN2002b", "headset", 0, 540)]


def audio(meeting, microphone, start, end):
    if microphone == "headset":
        data = np.frombuffer((ROOT / f"DerivedData/SpeakerProbe/fixtures-real/{meeting}.pcm").read_bytes(), "<i2")
        return data[start * RATE:end * RATE]
    with wave.open(str(DOWNLOADS / f"ami-room/{meeting}.Array1-01.wav")) as f:
        f.setpos(start * RATE)
        return np.frombuffer(f.readframes((end - start) * RATE), "<i2")


def silent_stretches(meeting, start, end, least=3.0):
    """Moments with no word, laugh, cough or other marked sound from anyone, with half a second to spare."""
    spans = []
    with zipfile.ZipFile(DOWNLOADS / "ami-text/ami_public_manual_1.6.2.zip") as z:
        for name in (n for n in z.namelist() if n.startswith(f"words/{meeting}.")):
            spans += [(float(a), float(b)) for a, b in re.findall(r'starttime="([\d.]+)" endtime="([\d.]+)"', z.read(name).decode("latin-1"))]
    out, reach = [], start
    for a, b in [*sorted(s for s in spans if s[1] > start and s[0] < end), (end, end)]:
        if a - reach >= least + 1:
            out.append((reach + 0.5, a - 0.5))
        reach = max(reach, b)
    return out


def noises(name, seed, levels):
    rng = np.random.default_rng(seed)
    n = 30 * RATE
    white = rng.standard_normal(n)
    low = np.fft.irfft(np.fft.rfft(rng.standard_normal(n)) / np.sqrt(1 + (np.arange(n // 2 + 1) / 30 / 300) ** 2), n)
    t = np.arange(n) / RATE
    hum = sum(np.sin(2 * np.pi * 60 * k * t + k) / k for k in range(1, 9)) + 0.1 * white
    keys = np.zeros(n)
    for at in rng.uniform(0, 29.8, 90):
        k = int(at * RATE)
        keys[k:k + 800] += rng.standard_normal(800) * np.exp(-np.arange(800) / 120) * rng.uniform(0.3, 1)
    scale = lambda x, level: x * level / np.sqrt(np.mean(x ** 2))
    made = {**{f"fan-{level}": scale(low, level) for level in levels}, "hiss": scale(white, levels[0]), "hum": scale(hum, levels[1]),
            "keys": scale(keys, levels[1]) + scale(low, levels[0])}
    return [{**save(f"{name}-noise-{k}", np.clip(v * 32767, -32768, 32767)), "microphone": "noise", "meeting": k, "reference": []} for k, v in made.items()]


def short(clips=60):
    """Real utterances of up to two seconds, each alone in its own recording, as an answer in a meeting is."""
    order = lambda text: hashlib.sha256(text.encode()).hexdigest()
    pad = np.zeros(RATE // 2, np.int16)
    out, text, found = [], {}, []
    with tarfile.open(DOWNLOADS / "mucs-hien/Hindi-English_test.tar.gz") as tar:
        for member in tar:
            if member.isfile() and "/transcripts/" in member.name:
                text[member.name.rsplit("/", 1)[-1]] = tar.extractfile(member).read().decode()
        said = dict(line.split(" ", 1) for line in text["text"].splitlines() if " " in line)
        for line in text["segments"].splitlines():
            name, recording, a, b = line.split()
            if float(a) >= 180 and float(b) - float(a) <= 2 and said.get(name, "").strip():  # the first minutes were used before
                found.append((order(name), recording, float(a), float(b), said[name]))
        chosen = {}
        for _, recording, a, b, words in sorted(found)[:clips]:
            chosen.setdefault(recording, []).append((a, b, words))
        tar.members = []
    with tarfile.open(DOWNLOADS / "mucs-hien/Hindi-English_test.tar.gz") as tar:
        for member in tar:
            recording = member.name.rsplit("/", 1)[-1].removesuffix(".wav")
            if member.name.endswith(".wav") and recording in chosen:
                with wave.open(io.BytesIO(tar.extractfile(member).read())) as f:
                    data = np.frombuffer(f.readframes(f.getnframes()), "<i2")
                for a, b, words in chosen[recording]:
                    cut = data[int(a * RATE):int(b * RATE)]
                    out.append({**save(f"short-mucs-{recording}-{int(a)}", np.concatenate([pad, cut, pad])), "microphone": "Hindi and English", "reference": words})
    replies = []
    for meeting in ("ES2004c", "TS3003b", "EN2002b", "IS1009a"):
        words = ami.said(meeting)
        runs = []
        for w in words:  # everyone's words in one line, split where nobody speaks for a while
            if runs and w["start"] - max(x["end"] for x in runs[-1]) < 0.6:
                runs[-1].append(w)
            else:
                runs.append([w])
        for r in runs:
            a, b = r[0]["start"], max(x["end"] for x in r)
            if len({x["speaker"] for x in r}) == 1 and 0.2 <= b - a <= 1.5 and not any(x["broken"] for x in r) and rules.words(" ".join(x["word"] for x in r)):
                replies.append((order(f"{meeting}{a}"), meeting, a, b, " ".join(x["word"] for x in r)))
    for _, meeting, a, b, words in sorted(replies)[:clips]:
        cut = audio(meeting, "headset", 0, 4000)[int((a - 0.2) * RATE):int((b + 0.3) * RATE)]
        out.append({**save(f"short-ami-{meeting}-{int(a * 100)}", np.concatenate([pad, cut, pad])), "microphone": "English", "reference": words})
    return out


def rows(which):
    if which == "short":
        return short()
    if which in ("fleurs", "mucs"):  # recorded with other language settings by Scripts/RealSpeech
        return [{**r, "microphone": which} for r in importlib.import_module(which).prepare()]
    windows = {"development": DEVELOPMENT, "check": CHECK, "final": FINAL}[which]
    out = []
    for meeting, microphone, start, end in windows:
        inside = [w for w in ami.alone(ami.said(meeting)) if start <= (w["start"] + w["end"]) / 2 < end]
        out.append({**save(f"{which}-{meeting}-{microphone}", audio(meeting, microphone, start, end)), "microphone": microphone, "meeting": meeting,
                    "from": start, "reference": [[w["word"], round(w["start"] - start, 2), w["alone"], round(w["end"] - start, 2)] for w in inside if not w["broken"]]})
    # Real rooms while nobody talks. Development uses other minutes than the final set.
    parts = [("TS3003a", 600, 1500)] if which == "development" else [("ES2004b", 0, 1500)] if which == "check" else [("TS3003a", 0, 600), ("ES2004b", 1500, 2300)]
    pieces = [audio(m, "room", 0, 3000)[int(a * RATE):int(b * RATE)] for m, s, e in parts for a, b in silent_stretches(m, s, e)]
    out.append({**save(f"{which}-noise-room", np.concatenate(pieces)), "microphone": "noise", "meeting": f"{len(pieces)} pauses in real rooms", "reference": []})
    return out + noises(which, *{"development": (1, (0.0015, 0.004, 0.01)), "check": (3, (0.001, 0.003, 0.02)), "final": (2, (0.002, 0.005, 0.015))}[which])


if __name__ == "__main__":
    for which in sys.argv[1:] or ("development", "check", "final"):
        for r in rows(which):
            print(r["file"], r["seconds"], "s", len(r["reference"]) if isinstance(r["reference"], list) else r["reference"])
