"""Local benchmark storage and language-aware scoring. No third-party dependencies."""
import hashlib
import json
import os
import tempfile
import unicodedata
import wave
from pathlib import Path

RATE = 16000


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def atomic(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
        try:
            f.write(json.dumps(data, ensure_ascii=False, sort_keys=True, indent=2).encode())
            f.flush()
            os.fsync(f.fileno())
            os.replace(f.name, path)
        finally:
            Path(f.name).unlink(missing_ok=True)


def pcm(path):
    with wave.open(str(path)) as f:
        if (f.getsampwidth(), f.getnchannels(), f.getframerate()) != (2, 1, RATE):
            raise ValueError(f"Unexpected PCM format in {path.name}")
        data = f.readframes(f.getnframes())
        if len(data) != f.getnframes() * 2:
            raise ValueError(f"Incomplete PCM in {path.name}")
        return data


def tokens(s):
    normalized = unicodedata.normalize("NFC", s.casefold())
    return "".join(c if unicodedata.category(c)[0] in "LMN" else " " for c in normalized).split()


def distance(reference, hypothesis):
    # Myers bit-vector Levenshtein; avoids a word/character matrix on long runs.
    if not hypothesis:
        return len(reference)
    masks = {}
    for i, token in enumerate(hypothesis):
        masks[token] = masks.get(token, 0) | (1 << i)
    size = len(hypothesis)
    top = 1 << (size - 1)
    vp, vn, score = ~0, 0, size
    for token in reference:
        eq = masks.get(token, 0)
        xv = eq | vn
        xh = (((eq & vp) + vp) ^ vp) | eq
        plus, minus = vn | ~(xh | vp), vp & xh
        score += bool(plus & top) - bool(minus & top)
        plus = (plus << 1) | 1
        vp, vn = (minus << 1) | ~(xv | plus), plus & xv
    return score


def score(ref, hyp):
    a, b = tokens(ref), tokens(hyp)
    chars = "".join(a)
    errors = distance(a, b)
    return {"words": len(a), "edits": errors, "wer": errors / len(a) if a else None,
            "cer": distance(chars, "".join(b)) / len(chars) if chars else None}


def phrase(text, target):
    words, term = tokens(text), tokens(target)
    return bool(term) and any(words[i:i+len(term)] == term for i in range(len(words)))


def marker_hits(segments, markers):
    # Match both 'timestamp' and 'time stamp' plus an exact whole number. Segment
    # times bound the phrase, including when it crosses a segment boundary.
    units = "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen".split()
    tens = ["", "", "twenty", "thirty", "forty", "fifty", "sixty"]
    words = []
    for s in sorted(segments, key=lambda x: x["start"]):
        words.extend((w, s["start"], s["end"]) for w in tokens(s["text"]))
    flat = [w[0] for w in words]
    cursor = 0
    found = []
    for marker in markers:
        n = marker["minute"]
        spoken = [units[n]] if n < 20 else [tens[n//10]] + ([units[n%10]] if n%10 else [])
        for i in range(cursor, len(words)):
            match = None
            for prefix in (["timestamp"], ["time", "stamp"]):
                for number in ([str(n)], spoken):
                    pattern = prefix + ["check", "at", "minute"] + number
                    end = i + len(pattern)
                    if flat[i:end] != pattern:
                        continue
                    if end < len(flat) and (flat[end] in units + tens or flat[end].isdecimal()):
                        continue
                    t = marker["frame"] / RATE
                    if words[i][1] - 2 <= t <= words[end-1][2] + 2:
                        match = end
            if match:
                found.append(n)
                cursor = match
                break
    return found
