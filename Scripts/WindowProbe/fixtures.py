"""Builds every benchmark recording from installed macOS voices and the AMI clips already on disk.

Everything is generated from fixed seeds and scripts. Audio stays in DerivedData, outside Git. The
manifest, with a checksum and the reference for each file, is what gets committed.
"""
import array
import hashlib
import json
import re
import subprocess
import sys
import threading
from concurrent.futures import ThreadPoolExecutor

import numpy as np

import score
import texts
from build import OUT, ROOT, sha

sys.path.insert(0, str(ROOT / "Scripts/SpeakerProbe"))
import importlib.util
spec = importlib.util.spec_from_file_location("speaker_fixtures", ROOT / "Scripts/SpeakerProbe/fixtures.py")
speech = importlib.util.module_from_spec(spec)
spec.loader.exec_module(speech)

RATE = 16000
ALONE = threading.Lock()
AUDIO = OUT / "audio"
VOICES = ROOT / "DerivedData/SpeakerProbe/voices"
AMI_SEEN = ["ES2004c", "TS3003b", "EN2002b"]
AMI_HELD_OUT = ["TS3003a", "ES2004b", "IS1009a"]
speech.VOICES.update({name: name for name in ("Evan (Enhanced)", "Karen", "Tessa", "Tara", "Aman", "Rishi", "Lekha", "Samantha", "Daniel", "Moira")})


def say(voice, text):
    text = score.spoken(text)
    for attempt in range(4):
        try:
            return np.array(speech.say(voice, text, VOICES), dtype=np.float32) / 32768
        except ValueError:
            # Siri voices sometimes write a silent file when several run at once. Render it again, alone.
            if attempt == 3:
                raise
            path = VOICES / (hashlib.sha256(f"{voice}|{text}".encode()).hexdigest()[:16] + ".wav")
            with ALONE:
                subprocess.run(["say", "-v", voice, "-o", path, "--data-format=LEI16@16000", text], check=True)


def brisk(samples, longest=0.18):
    """Shortens pauses, so nothing but the window decides where speech is cut."""
    data = array.array("h", (samples * 32768).astype(np.int16).tobytes())
    out, last = [], None
    for start, end in speech.speech_spans(data, gap=longest):
        if last is not None:
            out.append(samples[last:min(start, last + int(longest * RATE))])
        out.append(samples[start:end])
        last = end
    return np.concatenate(out)


def silence(seconds):
    return np.zeros(int(seconds * RATE), dtype=np.float32)


def noise(rng, length, level):
    """Room noise: mostly low frequencies, at the given RMS."""
    white = np.fft.rfft(rng.standard_normal(length))
    shaped = np.fft.irfft(white / np.sqrt(1 + (np.arange(len(white)) * RATE / length / 300) ** 2), length)
    return (shaped * level / np.sqrt(np.mean(shaped ** 2))).astype(np.float32)


def through_the_room(rng, samples, level):
    """The far side as the microphone hears it: small speaker, short echo in the room, much quieter."""
    tail = int(0.35 * RATE)
    room = rng.standard_normal(tail) * np.exp(-6.9 * np.arange(tail) / tail) * 0.05
    room[0] = 1
    size = len(samples) + tail
    spectrum = np.fft.rfft(samples, size) * np.fft.rfft(room, size)
    hz = np.fft.rfftfreq(size, 1 / RATE)
    spectrum *= 1 / np.sqrt(1 + (250 / np.maximum(hz, 1)) ** 4) / np.sqrt(1 + (hz / 6000) ** 4)
    return np.fft.irfft(spectrum, size)[:len(samples)].astype(np.float32) * 10 ** (level / 20)


def place(items, length=None):
    """items: (start second, samples). Returns one track and the spoken spans."""
    end = max((int(s * RATE) + len(x) for s, x in items), default=0)
    track = np.zeros(max(end, int((length or 0) * RATE)), dtype=np.float32)
    for start, x in items:
        at = int(start * RATE)
        track[at:at + len(x)] += x
    return track


def save(name, samples):
    AUDIO.mkdir(parents=True, exist_ok=True)
    path = AUDIO / f"{name}.pcm"
    path.write_bytes((np.clip(samples, -1, 1) * 32767).astype("<i2").tobytes())
    return {"file": path.name, "sha256": sha(path), "seconds": round(len(samples) / RATE, 3)}


def known_text():
    rows = []
    for voice in ("Samantha", "Daniel", "Rishi", "Moira"):
        rows.append({**save(f"seen-{voice.lower()}", brisk(say(voice, texts.SEEN))), "set": "seen", "voice": voice,
                     "pace": "brisk", "reference": texts.SEEN})
    for number, (text, voices) in enumerate(zip(texts.HELD_OUT, [("Evan (Enhanced)", "Karen"), ("Tessa", "Tara"),
                                                                 ("Karen", "Aman"), ("Aman", "Evan (Enhanced)")]), 1):
        for voice, pace in zip(voices, ("natural", "brisk")):
            audio = say(voice, text)
            name = f"heldout-{number}-{voice.split()[0].lower()}-{pace}"
            rows.append({**save(name, audio if pace == "natural" else brisk(audio)), "set": "held-out", "voice": voice,
                         "pace": pace, "reference": text})
    return rows


def real():
    """No licensed transcript is on this Mac, so these clips have no reference text."""
    rows = []
    for names, kind in ((AMI_SEEN, "seen"), (AMI_HELD_OUT, "held-out")):
        for name in names:
            source = ROOT / f"DerivedData/SpeakerProbe/fixtures-real/{name}.pcm"
            data = np.frombuffer(source.read_bytes()[600 * RATE * 2:690 * RATE * 2], dtype="<i2").astype(np.float32) / 32767
            rows.append({**save(f"ami-{name}", data), "set": kind, "source": f"AMI {name}, 600 to 690 s, CC BY 4.0", "reference": None})
    return rows


def languages():
    rows = []
    for language, content in texts.LANGUAGES.items():
        for kind in ("technical", "names", "numbers", "short"):
            for voice in content["voices"][:2]:
                items, at = [], 0.6
                for line in content[kind]:
                    audio = say(voice, line)
                    items.append((at, audio))
                    at += len(audio) / RATE + 0.9
                track = place(items, at)
                rng = np.random.default_rng(len(rows))
                rows.append({**save(f"lang-{language}-{kind}-{voice.split()[0].lower()}", track + noise(rng, len(track), 0.0005)),
                             "language": language, "kind": kind, "voice": voice, "reference": " ".join(content[kind])})
    return rows


ECHO_SETS = [ # script, remote voices, own voice, echo level in dB, seed
    ("tuning", ("Samantha", "Daniel"), "Rishi", -20, 1),
    ("held-out", ("Karen", "Evan (Enhanced)"), "Aman", -16, 2),
    ("held-out", ("Tessa", "Tara"), "Daniel", -24, 3),
    ("held-out hi", ("Lekha",), "Lekha", -20, 4),
    ("held-out hinglish", ("Lekha",), "Lekha", -20, 5),
]


def echo():
    sys.path.insert(0, str(ROOT / "Scripts/EchoProbe"))
    from cancel import cancel
    rows = []
    for script, remote, own, level, seed in ECHO_SETS:
        rng = np.random.default_rng(seed)
        far, near, own_spans, at = [], [], [], 1.0
        for i, (line, answer) in enumerate(texts.ECHO[script]):
            audio = say(remote[i % len(remote)], line)
            far.append((at, audio))
            at += len(audio) / RATE
            if answer:
                start = at + rng.uniform(0.3, 0.9)
                reply = say(own, answer)
                near.append((start, reply))
                own_spans.append({"start": start, "end": start + len(reply) / RATE, "text": answer})
                at = start + len(reply) / RATE
                if i % 3 == 0:
                    at -= 1.2  # the other side starts talking before the answer ends
            at += rng.uniform(0.6, 1.1)
        app = place(far, at + 1)
        delayed = np.concatenate([silence(rng.uniform(0.03, 0.09)), app])[:len(app)]
        mic = through_the_room(rng, delayed, level) + place(near, len(app) / RATE)[:len(app)] + noise(rng, len(app), 0.0008)
        name = f"echo-{seed}-{script.replace(' ', '-')}"
        rows.append({"set": script, "seed": seed, "echo_dB": level, "remote": remote, "own": own, "app": save(name + "-app", app),
                     "mic": save(name + "-mic", mic),
                     # The same microphone after the experimental canceller, for the feasibility check only.
                     "cancelled": save(name + "-cancelled", cancel(app.astype(float), mic.astype(float))[:len(mic)]), "own_speech": own_spans,
                     "lines": [line for line, _ in texts.ECHO[script]]})
    return rows


def meeting(minutes=30, seed=9):
    """Two channels, three remote voices, turns that sometimes overlap, and quiet stretches. Headphones, so no echo."""
    rng = np.random.default_rng(seed)
    pool = [s for t in [texts.SEEN, *texts.HELD_OUT] for s in re.split(r"(?<=[.?]) ", t)] + [a for a, _ in texts.ECHO["tuning"]]
    far, near, spans, at, cursor = [], [], [], 2.0, 0
    queues = {}
    while at < minutes * 60 - 25:
        own = rng.random() < 0.4
        voice = "Rishi" if own else ("Samantha", "Daniel", "Karen")[rng.integers(3)]
        queue = queues.setdefault(voice, [])
        for _ in range(rng.integers(1, 5)):
            if not queue:
                queue += [pool[i] for i in rng.permutation(len(pool))]
            text = queue.pop()
            audio = say(voice, text)
            (near if own else far).append((at, audio))
            spans.append({"stream": "mic" if own else "app", "start": round(at, 3), "end": round(at + len(audio) / RATE, 3), "text": text})
            at += len(audio) / RATE + rng.uniform(0.15, 0.6)
        choice = rng.random()
        at += -rng.uniform(1.0, 2.5) if choice < 0.25 else rng.uniform(3, 9) if choice > 0.92 else rng.uniform(0.2, 0.9)
        at = max(at, 2.0)
    length = minutes * 60
    mic = place(near, length)[:length * RATE]
    return {"app": save(f"meeting-{minutes}-app", place(far, length)[:length * RATE]),
            "mic": save(f"meeting-{minutes}-mic", mic + noise(rng, len(mic), 0.0008)), "minutes": minutes, "seed": seed, "speech": spans}


def main():
    # Voices first, several at a time. Everything after this reads the cache.
    lines = [(v, t) for t in [texts.SEEN] for v in ("Samantha", "Daniel", "Rishi", "Moira")]
    lines += [(v, t) for t in texts.HELD_OUT for v in ("Evan (Enhanced)", "Karen", "Tessa", "Tara", "Aman")]
    lines += [(v, t) for c in texts.LANGUAGES.values() for v in c["voices"] for k in ("technical", "names", "numbers", "short") for t in c[k]]
    lines += [(v, t) for script, remote, own, _, _ in ECHO_SETS for a, b in texts.ECHO[script]
              for v, t in [*((r, a) for r in remote), (own, b)] if t]
    pool = [s for t in [texts.SEEN, *texts.HELD_OUT] for s in re.split(r"(?<=[.?]) ", t)] + [a for a, _ in texts.ECHO["tuning"]]
    lines += [(v, t) for v in ("Rishi", "Samantha", "Daniel", "Karen") for t in pool]
    VOICES.mkdir(parents=True, exist_ok=True)
    with ThreadPoolExecutor(6) as workers:
        list(workers.map(lambda x: say(*x), dict.fromkeys(lines)))
    manifest = {"known text": known_text(), "real": real(), "languages": languages(), "echo": echo(),
                "meeting": meeting(30), "short meeting": meeting(2, seed=11)}
    (AUDIO / "manifest.json").write_text(json.dumps(manifest, indent=1, ensure_ascii=False))
    return manifest


if __name__ == "__main__":
    m = main()
    for key in ("known text", "real", "languages"):
        print(key, len(m[key]), "files", round(sum(r["seconds"] for r in m[key])), "s")
    print("echo", [(r["set"], r["app"]["seconds"]) for r in m["echo"]])
    total = lambda s: sum(x["end"] - x["start"] for x in m["meeting"]["speech"] if x["stream"] == s)
    print("meeting", round(total("app")), "s remote,", round(total("mic")), "s own, of", m["meeting"]["minutes"] * 60)
