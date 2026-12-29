#!/usr/bin/env python3
"""How a reference-based echo canceller holds up when the conditions stop being ideal. Offline.

Every condition is simulated from the same speech, so the echo and the owner's voice are known
separately. "Reduction" is how much quieter the echo got: while only the call plays, and while both
talk. The owner's voice is never filtered by this design, so anything lost is leftover echo.
Usage: study.py [--save]. --save also writes the cleaned microphones for run.py to transcribe."""
import json
import sys
import time
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

import cancel as first
from cancel import AUDIO, BLOCK, RATE

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "WindowProbe"))


def shift(signal, ppm):
    """The same sound recorded by a clock that runs `ppm` parts per million fast."""
    at = np.arange(len(signal)) * (1 + ppm * 1e-6)
    return np.interp(at, np.arange(len(signal)), signal)


def guarded(far, near, parts=40, step=0.5):
    """Two filters. One always learns. The other does the work, and takes over what was learned only
    when that has been clearly better for a while, so the owner talking cannot spoil it."""
    far = np.concatenate([far, np.zeros(-len(far) % BLOCK)])
    near = np.concatenate([near, np.zeros(-len(near) % BLOCK)])
    learn, work = (np.zeros((parts, BLOCK + 1), complex) for _ in range(2))
    history = np.zeros((parts, BLOCK + 1), complex)
    power, out, last = np.full(BLOCK + 1, 1e-3), np.zeros_like(near), np.zeros(BLOCK)
    a = b = d2 = 1e-6
    better = 0
    for at in range(0, len(far), BLOCK):
        x, d = far[at:at + BLOCK], near[at:at + BLOCK]
        history[1:] = history[:-1].copy()
        history[0] = np.fft.rfft(np.concatenate([last, x]))
        last = x
        e = d - np.fft.irfft((learn * history).sum(0))[BLOCK:]
        w = d - np.fft.irfft((work * history).sum(0))[BLOCK:]
        a, b, d2 = (0.9 * p + 0.1 * float(np.mean(q ** 2)) for p, q in ((a, e), (b, w), (d2, d)))
        better = better + 1 if a < 0.8 * b and a < 0.9 * d2 else 0
        if better >= 4:
            work, b, better = learn.copy(), a, 0
        elif a > 4 * b:  # learning went wrong, start again from what works
            learn, a = work.copy(), b
        out[at:at + BLOCK] = w if b <= d2 * 1.05 else d
        energy = (np.abs(history) ** 2).sum(0)
        power = 0.9 * power + 0.1 * energy
        if np.abs(x).max() > 0.003:
            # Learn slowly when what is left is much louder than the echo could be.
            trust = min(1.0, 4 * float(np.mean((d - w) ** 2)) / (float(np.mean(e ** 2)) + 1e-9) + 0.05)
            change = np.fft.rfft(np.concatenate([np.zeros(BLOCK), e])) * history.conj() / (power + 1e-3)
            kernel = np.fft.irfft(change)
            kernel[:, BLOCK:] = 0
            learn = learn + step * trust * np.fft.rfft(kernel)
    return out


CONDITIONS = { # what the echo path does, and what the canceller is told
    "ideal": {},
    "louder speakers (+10 dB)": {"louder": 10},
    "Bluetooth, 250 ms late": {"late": 0.25},
    "device clocks 20 ppm apart": {"ppm": 20},
    "device clocks 100 ppm apart": {"ppm": 100},
    "100 ppm, corrected to within 5": {"ppm": 5},
    "delay jumps 80 ms halfway": {"jump": 0.08},
    "laptop moves halfway": {"moves": True},
    "speaker distorts": {"distort": 3.0},
    "likely laptop: distorts, 5 ppm left": {"distort": 1.5, "ppm": 5, "louder": 4},
}


def build(e, c):
    import fixtures as f
    rng = np.random.default_rng(e["seed"] + 100)
    far = np.frombuffer((AUDIO / e["app"]["file"]).read_bytes(), "<i2").astype(float) / 32768
    near = np.zeros(len(far))
    for s in e["own_speech"]:
        voice = f.say(e["own"], s["text"])
        at = int(s["start"] * RATE)
        near[at:at + len(voice)] += voice[:len(near) - at]
    played = far
    if "distort" in c:  # small speakers flatten loud peaks
        peak = np.abs(far).max()
        played = np.tanh(far / peak * c["distort"]) / np.tanh(c["distort"]) * peak
    level = e["echo_dB"] + c.get("louder", 0)
    path = lambda seed, x: f.through_the_room(np.random.default_rng(seed), x, level).astype(float)
    echo, half = path(e["seed"], played), len(far) // 2
    if c.get("moves"):
        echo[half:] = path(e["seed"] + 50, played)[half:]
    late = int((0.04 + c.get("late", 0)) * RATE)
    delayed = lambda n: np.concatenate([np.zeros(n), echo])[:len(echo)]
    out = delayed(late)
    if "jump" in c:
        out[half:] = delayed(late + int(c["jump"] * RATE))[half:]
    if "ppm" in c:
        out = shift(out, c["ppm"])
    noise = f.noise(rng, len(far), 0.0008)
    return far, near, out, noise


def measure(job):
    e, name, method = job
    far, near, echo, noise = build(e, CONDITIONS[name])
    mic = near + echo + noise
    start = time.process_time()
    clean = {"first": first.cancel, "guarded": guarded}[method](far, mic)[:len(mic)]
    took = time.process_time() - start
    left = clean - near - noise
    own = np.zeros(len(near), bool)
    for s in e["own_speech"]:
        own[int(s["start"] * RATE):int(s["end"] * RATE)] = True
    active = np.convolve(np.abs(echo), np.ones(1600) / 1600, "same") > 0.0003
    active[:10 * RATE] = False
    sums = [float(np.sum(x[k] ** 2)) for k in (active & ~own, active & own) for x in (echo, left)]
    return name, method, e["seed"], sums, took, len(mic) / RATE, clean


def main():
    m = json.loads((AUDIO / "manifest.json").read_text())
    jobs = [(e, name, method) for name in CONDITIONS for method in ("first", "guarded") for e in m["echo"]]
    with ProcessPoolExecutor(4) as pool:
        done = list(pool.map(measure, jobs))
    print("| Condition | First filter, call only | both talking | Guarded filter, call only | both talking |\n|---|---:|---:|---:|---:|")
    for name in CONDITIONS:
        cells = []
        for method in ("first", "guarded"):
            t = np.sum([r[3] for r in done if r[:2] == (name, method)], 0)
            cells += [f"{10 * np.log10(t[0] / t[1]):.1f} dB", f"{10 * np.log10(t[2] / t[3]):.1f} dB"]
        print(f"| {name} | {' | '.join(cells)} |")
    results = {name: {method: [float(v) for v in np.sum([r[3] for r in done if r[:2] == (name, method)], 0)] for method in ("first", "guarded")} for name in CONDITIONS}
    (AUDIO / "aec-energy.json").write_text(json.dumps({"order": ["echo, call only", "left", "echo, both talking", "left"], "conditions": results}, indent=1))
    print("Speed in Python:", {k: round(sum(r[5] for r in done if r[1] == k) / sum(r[4] for r in done if r[1] == k), 1) for k in ("first", "guarded")}, "times real time")
    if "--save" in sys.argv:
        import fixtures as f
        rows = [{"seed": seed, "condition": name, **f.save(f"aec-{seed}-{list(CONDITIONS).index(name)}", clean)}
                for name, method, seed, _, _, _, clean in done if method == "first"]
        (AUDIO / "aec.json").write_text(json.dumps(rows, indent=1))


if __name__ == "__main__":
    main()
