#!/usr/bin/env python3
"""Synthetic multi-speaker recordings with reference timelines taken from the samples.

Uses installed macOS voices only. Every voice is mixed into one 16 kHz mono channel, as
remote participants are in an application capture. Output stays outside Git.
"""
import array
import hashlib
import json
import random
import subprocess
import sys
import wave
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

RATE = 16000
VOICES = {"samantha": "Samantha", "daniel": "Daniel", "karen": "Karen", "rishi": "Rishi",
          "moira": "Moira", "tara": "Tara", "lekha": "Lekha", "aman": "Aman"}
LINES = [
    "Good morning everyone. Let us start with the release plan for next week.",
    "I finished the storage review yesterday and found two problems we should discuss.",
    "Could you explain the first problem in a little more detail before we decide?",
    "The backup job stops when the disk is nearly full, and nobody gets a warning.",
    "That sounds serious. We should fix it before we invite any more testers.",
    "I agree. I can write the change today and ask someone to review it tomorrow.",
    "Please also update the setup guide, because three people asked me about it.",
    "The second problem is smaller. Search feels slow after the first thousand notes.",
    "Let us measure it properly first, and then choose between the two designs.",
    "Fine with me. I will share the numbers with the whole group by Thursday.",
]
HINDI = ["नमस्ते, आज हम अगले हफ्ते की योजना पर बात करेंगे।", "मुझे लगता है कि हमें पहले पुरानी समस्या ठीक करनी चाहिए।",
         "ठीक है, मैं कल तक इसका जवाब सबको भेज दूँगी।"]
SHORT = ["Yes.", "Right.", "Okay.", "I see.", "Exactly."]


def speech_spans(samples, threshold=100, gap=0.3):
    """Audible stretches as sample ranges. Pauses shorter than `gap` stay inside a turn."""
    step = RATE // 100
    spans = []
    for start in range(0, len(samples), step):
        block = samples[start:start + step]
        if sum(x * x for x in block) / len(block) >= threshold ** 2:
            if spans and start - spans[-1][1] < gap * RATE:
                spans[-1][1] = start + len(block)
            else:
                spans.append([start, start + len(block)])
    return [tuple(s) for s in spans]


def mix(placed, length, noise=0, seed=1):
    out = array.array("i", [0]) * length
    turns = []
    for speaker, offset, samples in placed:
        if offset + len(samples) > length:
            raise ValueError("utterance runs past the fixture")
        for i, value in enumerate(samples, offset):
            out[i] += value
        turns += [(speaker, (offset + a) / RATE, (offset + b) / RATE) for a, b in speech_spans(samples)]
    if noise:
        rng = random.Random(seed)
        out = [x + int(rng.gauss(0, noise)) for x in out]
    return array.array("h", (max(-32768, min(32767, x)) for x in out)), sorted(turns, key=lambda t: t[1:])


def say(voice, text, cache):
    path = cache / (hashlib.sha256(f"{voice}|{text}".encode()).hexdigest()[:16] + ".wav")
    if not path.exists():
        part = path.with_suffix(".part.wav")
        subprocess.run(["say", "-v", VOICES[voice], "-o", part, "--data-format=LEI16@16000", text], check=True)
        part.rename(path)
    with wave.open(str(path)) as f:
        if (f.getframerate(), f.getnchannels(), f.getsampwidth()) != (RATE, 1, 2):
            raise ValueError(f"unexpected format from {voice}")
        samples = array.array("h", f.readframes(f.getnframes()))
    spans = speech_spans(samples)
    if not spans:
        raise ValueError(f"voice {voice} produced no audio")
    return samples[spans[0][0]:spans[-1][1]]


def scripts():
    """name -> (tags, [(speaker, text, gap before the line in seconds)], noise RMS)

    A negative gap starts the line before the previous one ends."""
    def alternate(voices, count, gap=0.5):
        return [(voices[i % len(voices)], LINES[i % len(LINES)], gap) for i in range(count)]
    two, four = ["samantha", "daniel"], ["samantha", "daniel", "karen", "rishi"]
    six = four + ["moira", "tara"]
    return {
        "one-speaker": (["single"], alternate(["daniel"], 8), 0),
        "two-alternating": (["alternating"], alternate(two, 10), 0),
        "two-similar": (["alternating", "similar"], alternate(["samantha", "karen"], 10), 0),
        "four-speakers": (["multiple"], alternate(four, 16), 0),
        "six-speakers": (["multiple"], alternate(six, 24), 0),
        "overlap": (["overlap"], alternate(two, 12, -1.2), 0),
        "interruptions": (["interruptions"], [x for i in range(8) for x in (
            ("samantha", LINES[i], 0.5), ("daniel", SHORT[i % 5], -1.5), ("samantha", LINES[(i + 3) % 10], 0.6))], 0),
        "long-silence": (["silence"], alternate(two, 6, 12), 0),
        "silence-only": (["silence"], [], 0),
        "noise-only": (["noise"], [], 300),
        "two-noisy": (["noise", "alternating"], alternate(two, 10), 300),
        "hindi-english": (["multilingual"], [x for i in range(3) for x in (
            ("lekha", HINDI[i], 0.5), ("rishi", LINES[i], 0.5), ("lekha", LINES[i + 3], 0.5))], 0),
    }


def long_scripts():
    """Longer meetings in random speaker order, plus one hour for speed and memory."""
    def random_order(seed, voices, count):
        rng, lines = random.Random(seed), []
        for _ in range(count):
            voice = rng.choice([v for v in voices if not lines or v != lines[-1][0]])
            lines.append((voice, rng.choice(LINES), rng.choice([-0.4, 0.2, 0.5, 0.9, 2])))
        return lines
    return {
        "5min-two": (["long"], random_order(1, ["daniel", "moira"], 62), 0),
        "5min-two-similar": (["long", "similar"], random_order(2, ["samantha", "karen"], 62), 0),
        "5min-four": (["long"], random_order(3, ["samantha", "daniel", "karen", "rishi"], 62), 0),
        "5min-four-other": (["long"], random_order(4, ["moira", "rishi", "tara", "daniel"], 62), 0),
        "5min-six": (["long"], random_order(5, ["samantha", "daniel", "karen", "rishi", "moira", "tara"], 62), 0),
        "60min-four": (["long", "hour"], random_order(6, ["samantha", "daniel", "karen", "rishi"], 760), 0),
    }


def build(root, plans=None, folder="fixtures"):
    cache, out = root / "voices", root / folder
    cache.mkdir(parents=True, exist_ok=True)
    out.mkdir(exist_ok=True)
    plans = plans or scripts()
    jobs = sorted({(voice, text) for _, lines, _ in plans.values() for voice, text, _ in lines})
    with ThreadPoolExecutor(6) as pool:
        audio = dict(zip(jobs, pool.map(lambda j: say(*j, cache), jobs)))
    manifest = []
    for name, (tags, lines, noise) in plans.items():
        cursor, placed = RATE, []
        for voice, text, gap in lines:
            samples = audio[voice, text]
            offset = max(0, cursor + int(gap * RATE))
            placed.append((voice, offset, samples))
            cursor = max(cursor, offset + len(samples))
        length = cursor + RATE if placed else 30 * RATE
        samples, turns = mix(placed, length, noise)
        data = samples.tobytes()
        (out / f"{name}.pcm").write_bytes(data)
        manifest.append({"id": name, "tags": tags, "seconds": length / RATE, "speakers": len({t[0] for t in turns}),
                         "sha256": hashlib.sha256(data).hexdigest(), "turns": turns})
    (out / "manifest.json").write_text(json.dumps(manifest, indent=1, ensure_ascii=False))
    return manifest


if __name__ == "__main__":
    for item in build(Path(sys.argv[1])):
        overlap = sum(e - s for _, s, e in item["turns"])
        print(f'{item["id"]:16} {item["seconds"]:6.1f} s  {item["speakers"]} speakers  {overlap:6.1f} s speech')
