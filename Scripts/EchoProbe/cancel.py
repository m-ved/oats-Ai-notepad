#!/usr/bin/env python3
"""Feasibility check for acoustic echo cancellation, offline, on the simulated speaker recordings.

A textbook partitioned frequency-domain adaptive filter learns the path from the application channel to
the microphone and subtracts it. Adaptation pauses while the owner is talking (Geigel detector).
The simulated room is linear, still, and has one clock, so this is the best case, not a prediction
for a real laptop. fixtures.py saves the cleaned microphone files. This prints the reduction."""
import json
import sys
import time

import numpy as np

import echo

AUDIO = echo.ROOT / "DerivedData/WindowProbe/audio"
RATE, BLOCK, PARTS = 16000, 256, 28  # 28 blocks cover 0.45 s


def cancel(far, near, step=0.4):
    far = np.concatenate([far, np.zeros(-len(far) % BLOCK)])
    near = np.concatenate([near, np.zeros(-len(near) % BLOCK)])
    weights = np.zeros((PARTS, BLOCK + 1), complex)
    history = np.zeros((PARTS, BLOCK + 1), complex)
    power = np.full(BLOCK + 1, 1e-3)
    recent = np.zeros(PARTS)
    out, last, hold = np.zeros_like(near), np.zeros(BLOCK), 0
    for at in range(0, len(far), BLOCK):
        x, d = far[at:at + BLOCK], near[at:at + BLOCK]
        history = np.roll(history, 1, axis=0)
        history[0] = np.fft.rfft(np.concatenate([last, x]))
        recent = np.roll(recent, 1)
        recent[0] = np.abs(x).max()
        last = x
        error = d - np.fft.irfft((weights * history).sum(0))[BLOCK:]
        out[at:at + BLOCK] = error
        power = 0.9 * power + 0.1 * (np.abs(history) ** 2).sum(0)
        # The microphone is louder than this echo can be: someone near it is talking.
        hold = 20 if np.abs(d).max() > 0.5 * recent.max() else max(0, hold - 1)
        if hold == 0 and recent.max() > 0.01:
            change = np.fft.rfft(np.concatenate([np.zeros(BLOCK), error])) * history.conj() / (power + 1e-3)
            kernel = np.fft.irfft(change)
            kernel[:, BLOCK:] = 0
            weights += step * np.fft.rfft(kernel)
    return out


def main():
    m = json.loads((AUDIO / "manifest.json").read_text())
    read = lambda name: np.frombuffer((AUDIO / name).read_bytes(), "<i2").astype(float) / 32768
    for e in m["echo"]:
        far, near = read(e["app"]["file"]), read(e["mic"]["file"])
        start = time.perf_counter()
        clean = cancel(far, near)[:len(near)]
        took = time.perf_counter() - start
        own = np.zeros(len(near), bool)
        for s in e["own_speech"]:
            own[int(s["start"] * RATE):int(s["end"] * RATE)] = True
        only = ~own & (np.abs(np.convolve(np.abs(far), np.ones(1600) / 1600, "same")) > 0.005)
        only[:10 * RATE] = False  # after ten seconds of learning
        db = lambda a: 10 * np.log10(np.mean(a ** 2))
        print(f'{e["set"]:18} echo {db(near[only]):.1f} dB, after {db(clean[only]):.1f} dB, reduced by {db(near[only]) - db(clean[only]):.1f} dB; '
              f'own speech changed by {db(clean[own]) - db(near[own]):+.1f} dB; {took:.1f} s for {len(near) / RATE:.0f} s')


if __name__ == "__main__":
    main()
