#!/usr/bin/env python3
"""Measure speaker bleed from steady playback in a completed Phase 0A session."""
import argparse
import json
import math
from pathlib import Path
import struct
import tempfile
import wave

RATE = 16_000


def frame(seconds):
    if not math.isfinite(seconds) or seconds < 0:
        raise ValueError("times must be finite and nonnegative")
    return round(seconds * RATE)


def read_power(path, offset, count):
    total = squares = clipped = 0
    with wave.open(str(path), "rb") as audio:
        if (audio.getnchannels(), audio.getsampwidth(), audio.getframerate(),
                audio.getcomptype()) != (1, 2, RATE, "NONE"):
            raise ValueError(f"{path.name} must be mono 16 kHz PCM16")
        if offset + count > audio.getnframes():
            raise ValueError(f"window exceeds the length of {path.name}")
        audio.setpos(offset)
        remaining = count
        while remaining:
            requested = min(remaining, 8192)
            data = audio.readframes(requested)
            if len(data) != requested * 2:
                raise ValueError(f"truncated {path.name}")
            for (sample,) in struct.iter_unpack("<h", data):
                total += sample
                squares += sample * sample
                clipped += sample in (-32768, 32767)
            remaining -= requested
    # Subtract the interval mean so a DC offset cannot imitate audible leakage.
    power = (squares * count - total * total) / (count * count * 32768**2)
    return power, clipped


def db(power):
    return 10 * math.log10(power) if power > 0 else None


def measure(directory, system_start, mic_start, quiet_start, seconds):
    count = frame(seconds)
    if count < 2:
        raise ValueError("select at least two samples per window")
    system, mic, quiet = map(frame, (system_start, mic_start, quiet_start))
    if abs(mic - quiet) < count:
        raise ValueError("microphone playback and quiet windows must be separate")
    remote, remote_clips = read_power(directory / "system.wav", system, count)
    if remote == 0:
        raise ValueError("selected system playback window has no AC signal")
    microphone, mic_clips = read_power(directory / "microphone.wav", mic, count)
    background, quiet_clips = read_power(directory / "microphone.wav", quiet, count)
    excess = microphone - background
    clips = {"system": remote_clips, "microphone": mic_clips, "quiet": quiet_clips}
    status = "estimated" if excess > 0 else "at_or_below_measured_background"
    if any(clips.values()):
        status = "full_scale_samples_repeat_at_lower_gain"
    return {
        "status": status,
        "rateHz": RATE,
        "framesPerWindow": count,
        "startFrame": {"system": system, "microphone": mic, "quiet": quiet},
        "acRMSdBFS": {"system": db(remote), "microphone": db(microphone), "quiet": db(background)},
        "micOverSystemDB": db(microphone / remote),
        "backgroundCorrectedLeakageDB": db(excess / remote) if status == "estimated" else None,
        "fullScaleSamples": clips,
    }


def self_test():
    def fixture(path, samples):
        with wave.open(str(path), "wb") as audio:
            audio.setparams((1, 2, RATE, 0, "NONE", ""))
            audio.writeframes(struct.pack(f"<{len(samples)}h", *samples))

    def rejected(action, expected):
        try:
            action()
        except ValueError as error:
            if expected not in str(error):
                raise
        else:
            raise AssertionError(f"expected rejection: {expected}")

    def check(condition, message):
        if not condition:
            raise AssertionError(message)

    with tempfile.TemporaryDirectory() as tmp:
        directory = Path(tmp)
        # Different offsets plus independent orthogonal noise and DC offsets.
        signal = [10000, -10000, 10000, -10000] * (RATE // 4)
        noise = [100, 100, -100, -100] * (RATE // 4)
        leakage = [r // 10 + n + 33 for r, n in zip(signal, noise)]
        fixture(directory / "system.wav", [0] * RATE + signal)
        fixture(directory / "microphone.wav", noise + [0] * RATE + leakage)
        result = measure(directory, 1, 2, 0, 1)
        check(math.isclose(result["backgroundCorrectedLeakageDB"], -20, abs_tol=1e-9),
              "expected a −20 dB corrected ratio at different source offsets")
        floor = measure(directory, 1, 1, 0, 1)
        check(floor["status"] == "at_or_below_measured_background" and
              floor["backgroundCorrectedLeakageDB"] is None and floor["micOverSystemDB"] is None,
              "digital microphone silence should have no finite dB level")
        fixture(directory / "microphone.wav", noise + [32767, -32768] * (RATE // 2))
        clipped = measure(directory, 1, 1, 0, 1)
        check(clipped["fullScaleSamples"]["microphone"] == RATE and
              clipped["backgroundCorrectedLeakageDB"] is None, "clipped input")
        rejected(lambda: measure(directory, 0, 1, 0, 1), "no AC signal")
        rejected(lambda: measure(directory, 1, 0.5, 0, 1), "must be separate")
        rejected(lambda: measure(directory, 2, 1, 0, 1), "exceeds")
    print("PASS: known gain with noise/DC/offsets, silent microphone, clipped input, "
          "silent reference, overlapping windows, out-of-range window")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("self-test", help="run deterministic synthetic checks")
    capture = commands.add_parser("measure", help="analyze selected steady-state WAV intervals")
    capture.add_argument("session", type=Path)
    for name, description in [
        ("system-start", "playback start in system.wav"),
        ("mic-start", "corresponding steady playback start in microphone.wav"),
        ("quiet-start", "quiet baseline start in microphone.wav"),
        ("seconds", "duration of each window"),
    ]:
        capture.add_argument("--" + name, type=float, required=True, help=description + " (seconds)")
    args = parser.parse_args()
    if args.command == "self-test":
        self_test()
        return
    try:
        result = measure(args.session, args.system_start, args.mic_start, args.quiet_start, args.seconds)
    except (ValueError, OSError, EOFError, OverflowError, wave.Error) as error:
        parser.exit(2, f"Cannot measure leakage: {error}\n")
    print(json.dumps(result, indent=2, allow_nan=False))


if __name__ == "__main__":
    main()
