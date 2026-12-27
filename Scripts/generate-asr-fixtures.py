#!/usr/bin/env python3
"""Generate deterministic 16 kHz mono PCM16 ASR baseline fixtures.

Uses only installed macOS voices and local tools. Does not download voices or
access private recordings. Generated WAV files stay outside Git.
"""
from __future__ import annotations

import argparse
import array
import hashlib
import json
import math
import os
import shutil
import struct
import subprocess
import sys
import wave
from pathlib import Path

PCM = array.array

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_OUT = ROOT / "Benchmarks"
CONFIG_PATH = ROOT / "Benchmarks/Configurations/baseline-0b11.json"

BOUNDARY_WORDS = [
    "Artificial intelligence",
    "Internationalization",
    "Microarchitecture",
    "Synchronization",
    "Infrastructure",
    "Interoperability",
    "Computational",
    "Transcription",
    "Configuration",
    "Accessibility",
]

CONTINUOUS_PARAS = [
    "Today we are reviewing the deployment pipeline and database architecture. "
    "The capture worker drains both rings on a serial queue and converts each stream to sixteen kilohertz mono audio. "
    "Please keep the microphone and application tracks independent so later attribution can stay honest.",
    "The transcription session currently waits for a short pause or a six second cap before it finalizes a window. "
    "That design is simple, but a long technical word can sit across the boundary. "
    "We need measured evidence before changing the decoder schedule.",
    "Core ML loads the selected local model only after an explicit user action. "
    "The tokenizer must also stay on disk. "
    "If the network is unavailable, inference should still complete from those local files.",
    "During the architecture review we compared batch decoding with a rolling buffer. "
    "The current baseline uses independent windows and an energy gate. "
    "This meeting is only a synthetic fixture, not a private recording.",
]


def run(cmd: list[str]) -> None:
    subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)


def say_voices() -> list[dict]:
    raw = subprocess.check_output(["say", "-v", "?"], text=True)
    voices = []
    for line in raw.splitlines():
        parts = line.split()
        if len(parts) < 2:
            continue
        name = parts[0]
        locale = parts[1]
        if "(" in line:
            # Multi-word voice names such as "Samantha (English (US))"
            locale_idx = next((i for i, p in enumerate(parts) if "_" in p and len(p) == 5), None)
            if locale_idx is None:
                continue
            name = " ".join(parts[:locale_idx])
            locale = parts[locale_idx]
        voices.append({"name": name, "locale": locale, "line": line})
    return voices


def pick_voice(voices: list[dict], preferred: str, locale_prefix: str) -> str | None:
    names = [v["name"] for v in voices]
    if preferred in names:
        return preferred
    for name in names:
        if name == preferred or name.startswith(preferred + " ") or name.startswith(preferred + "("):
            return name
    for v in voices:
        if v["locale"].startswith(locale_prefix) and not v["name"].startswith(("Bad ", "Good ", "Bubbles", "Cellos")):
            return v["name"]
    return None


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 16), b""):
            h.update(chunk)
    return h.hexdigest()


def wav_info(path: Path) -> tuple[int, int, int, float]:
    with wave.open(str(path), "rb") as wf:
        frames = wf.getnframes()
        rate = wf.getframerate()
        channels = wf.getnchannels()
        width = wf.getsampwidth()
        duration = frames / float(rate) if rate else 0.0
        return frames, rate, channels, duration if width == 2 else duration


def read_pcm16(path: Path) -> tuple[array.array, int]:
    with wave.open(str(path), "rb") as wf:
        if wf.getnchannels() != 1 or wf.getsampwidth() != 2:
            raise SystemExit(f"{path} is not mono PCM16")
        rate = wf.getframerate()
        data = wf.readframes(wf.getnframes())
    samples = array.array("h")
    samples.frombytes(data)
    if sys.byteorder != "little":
        samples.byteswap()
    return samples, rate


def write_pcm16(path: Path, samples: array.array, rate: int = 16000) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    payload = array.array("h", (max(-32768, min(32767, int(s))) for s in samples))
    if sys.byteorder != "little":
        payload.byteswap()
    with wave.open(str(path), "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(rate)
        wf.writeframes(payload.tobytes())


def silence(seconds: float, rate: int = 16000) -> array.array:
    return array.array("h", [0]) * int(round(seconds * rate))


def synthesize(text: str, voice: str, rate_wpm: int, dest: Path, work: Path) -> Path:
    dest.parent.mkdir(parents=True, exist_ok=True)
    aiff = work / (dest.stem + ".aiff")
    run(["say", "-v", voice, "-r", str(rate_wpm), "-o", str(aiff), text])
    run(["afconvert", "-f", "WAVE", "-d", "LEI16@16000", "-c", "1", str(aiff), str(dest)])
    aiff.unlink(missing_ok=True)
    return dest


def concat(parts: list[array.array]) -> array.array:
    out = array.array("h")
    for part in parts:
        out.extend(part)
    return out


def mix(a: array.array, b: array.array, offset_b: int = 0) -> array.array:
    n = max(len(a), offset_b + len(b))
    out = array.array("h", [0]) * n
    for i, s in enumerate(a):
        out[i] = max(-32768, min(32767, out[i] + s))
    for i, s in enumerate(b):
        out[offset_b + i] = max(-32768, min(32767, out[offset_b + i] + s))
    peak = max((abs(s) for s in out), default=1)
    if peak > 30000:
        scale = 30000 / peak
        out = array.array("h", (int(s * scale) for s in out))
    return out


def white_noise(seconds: float, amplitude: int, seed: int = 420) -> array.array:
    n = int(round(seconds * 16000))
    rng = seed
    out = array.array("h")
    for _ in range(n):
        rng = (rng * 1664525 + 1013904223) & 0xFFFFFFFF
        out.append(int(((rng >> 16) / 32768.0 - 1.0) * amplitude))
    return out


def office_noise(seconds: float) -> array.array:
    # Deterministic low rumble plus sparse click-like spikes. Not a recording.
    rumble = white_noise(seconds, 400, seed=7)
    clicks = array.array("h", [0]) * len(rumble)
    for i in range(0, len(clicks), 16000):
        if i + 40 < len(clicks):
            clicks[i] = 1800
            clicks[i + 1] = -1600
    return array.array("h", (max(-32768, min(32767, a + b)) for a, b in zip(rumble, clicks)))


def pad_to(samples: array.array, seconds: float) -> array.array:
    need = int(round(seconds * 16000))
    if len(samples) >= need:
        return samples[:need]
    return samples + silence((need - len(samples)) / 16000)


def fixture_record(**kwargs) -> dict:
    path: Path = kwargs.pop("path")
    frames, rate, channels, duration = wav_info(path)
    rec = {
        "id": kwargs["id"],
        "experiment": kwargs["experiment"],
        "referenceTranscript": kwargs.get("reference", ""),
        "language": kwargs.get("language", "en"),
        "voice": kwargs.get("voice", ""),
        "sampleRate": rate,
        "channels": channels,
        "durationSeconds": round(duration, 4),
        "speechRateWPM": kwargs.get("rate"),
        "expectedSpeakerCount": kwargs.get("speakers", 1),
        "channel": kwargs.get("channel", "microphone"),
        "expectedTimestamps": kwargs.get("timestamps", []),
        "silenceIntervals": kwargs.get("silence", []),
        "checksumSHA256": sha256_file(path),
        "relativePath": str(path.relative_to(kwargs["root"])),
        "generation": kwargs.get("generation", {}),
        "events": kwargs.get("events", []),
        "pairID": kwargs.get("pair_id"),
        "role": kwargs.get("role"),
        "targetWord": kwargs.get("target_word"),
        "boundarySeconds": kwargs.get("boundary"),
        "applicationRelativePath": kwargs.get("app_rel"),
        "applicationChecksumSHA256": kwargs.get("app_sum"),
        "applicationReferenceTranscript": kwargs.get("app_ref"),
        "blocked": kwargs.get("blocked", False),
        "blockedReason": kwargs.get("blocked_reason"),
    }
    return rec


def evaluate_avs_speech() -> dict:
    """Record whether AVSpeechSynthesizer is available. Synthesis for fixtures uses `say`."""
    script = r'''
import AVFoundation
let voices = AVSpeechSynthesisVoice.speechVoices()
let english = voices.filter { $0.language.hasPrefix("en") }.count
let hindi = voices.filter { $0.language.hasPrefix("hi") }.count
print("voices=\(voices.count) english=\(english) hindi=\(hindi)")
'''
    try:
        out = subprocess.check_output(["swift", "-e", script], text=True, stderr=subprocess.STDOUT, timeout=60)
        return {"available": True, "summary": out.strip(), "usedForFixtures": False,
                "reason": "Fixture generation uses the say CLI so scripts stay reproducible without a second app build."}
    except Exception as exc:
        return {"available": False, "summary": str(exc), "usedForFixtures": False}


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", default=str(DEFAULT_OUT))
    parser.add_argument("--skip-eval", action="store_true")
    parser.add_argument("--only", default="", help="Comma-separated experiment IDs to regenerate, e.g. A,I")
    args = parser.parse_args()
    only = {item.strip() for item in args.only.split(",") if item.strip()}
    out = Path(args.out).resolve()
    fixtures = out / "Fixtures"
    manifests = out / "Manifests"
    work = out / "work"
    fixtures.mkdir(parents=True, exist_ok=True)
    manifests.mkdir(parents=True, exist_ok=True)
    work.mkdir(parents=True, exist_ok=True)

    config = json.loads(CONFIG_PATH.read_text())
    voices = say_voices()
    samantha = pick_voice(voices, config["voices"]["americanEnglish"], "en_US")
    daniel = pick_voice(voices, config["voices"]["americanEnglishAlt"], "en_GB")
    rishi = pick_voice(voices, config["voices"]["indianEnglish"], "en_IN")
    aman = pick_voice(voices, config["voices"]["indianEnglishAlt"], "en_IN")
    lekha = pick_voice(voices, "Lekha", "hi_IN")

    evaluation = {
        "sayVoicesInstalled": [{"name": v["name"], "locale": v["locale"]} for v in voices],
        "selected": {
            "americanEnglish": samantha,
            "americanEnglishAlt": daniel,
            "indianEnglish": rishi,
            "indianEnglishAlt": aman,
            "hindi": lekha,
        },
        "avSpeechSynthesizer": None if args.skip_eval else evaluate_avs_speech(),
        "limitations": [
            "Synthetic macOS voices are not human meeting speech.",
            "Hindi and Hinglish fixtures use the installed Lekha voice; Roman Hinglish is pronounced as that voice interprets Latin text.",
            "No additional voices were installed.",
        ],
    }
    (manifests / "voice-evaluation.json").write_text(json.dumps(evaluation, indent=2) + "\n")

    records: list[dict] = []

    def add_wav(fid: str, samples: list[int], **meta) -> Path:
        path = fixtures / f"{fid}.wav"
        write_pcm16(path, samples)
        rec = fixture_record(path=path, root=out, id=fid, **meta)
        records.append(rec)
        return path

    def speak(fid: str, text: str, voice: str | None, rate: int, **meta) -> list[int]:
        if not voice:
            records.append({
                "id": fid, "experiment": meta.get("experiment"), "blocked": True,
                "blockedReason": "Required local voice is not installed.",
                "referenceTranscript": text, "language": meta.get("language", "en"),
            })
            return []
        path = fixtures / f"{fid}.wav"
        synthesize(text, voice, rate, path, work)
        samples, _ = read_pcm16(path)
        rec = fixture_record(path=path, root=out, id=fid, reference=text, voice=voice, rate=rate, **meta)
        records.append(rec)
        return samples

    def continuous_sentences() -> list[str]:
        sentences = []
        for para in CONTINUOUS_PARAS:
            buf = para.strip()
            parts = []
            current = ""
            for ch in buf:
                current += ch
                if ch in ".!?":
                    parts.append(current.strip())
                    current = ""
            if current.strip():
                parts.append(current.strip())
            sentences.extend(parts)
        return sentences

    sentence_cache: dict[str, array.array] = {}

    def sentence_pcm(text: str) -> array.array:
        if text not in sentence_cache:
            path = work / ("sent-" + hashlib.sha256(text.encode()).hexdigest()[:12] + ".wav")
            synthesize(text, samantha, 165, path, work)
            sentence_cache[text], _ = read_pcm16(path)
        return sentence_cache[text]

    # Experiment A — continuous speech assembled from complete sentences.
    # Speech is never truncated mid-utterance; trailing silence pads to the target duration.
    if not only or "A" in only:
        sentences = continuous_sentences()
        for seconds, fid in [(30, "A-en-30s"), (60, "A-en-60s"), (120, "A-en-120s")]:
            if not samantha:
                records.append({"id": fid, "experiment": "A", "blocked": True,
                                "blockedReason": "American English voice unavailable."})
                continue
            built = array.array("h")
            spoken: list[str] = []
            idx = 0
            target = seconds * 16000
            while idx < 400:
                sent = sentences[idx % len(sentences)]
                samples = sentence_pcm(sent)
                gap = silence(0.28) if built else array.array("h")
                if built and len(built) + len(gap) + len(samples) > target:
                    break
                built.extend(gap)
                built.extend(samples)
                spoken.append(sent)
                idx += 1
                if len(built) >= target:
                    break
            built = pad_to(built, seconds)
            add_wav(fid, built, experiment="A", reference=" ".join(spoken), language="en-US", voice=samantha,
                    rate=165, speakers=1,
                    generation={"method": "say-complete-sentences", "targetSeconds": seconds,
                                "sentenceCount": len(spoken), "truncatedSpeech": False})

    def want(experiment: str) -> bool:
        return not only or experiment in only

    # Experiment B — boundary vs control
    if want("B") and samantha:
        for idx, word in enumerate(BOUNDARY_WORDS):
            boundary = 6.0 * ((idx % 5) + 1)
            prefix = "Please review the following term carefully before the design meeting starts"
            suffix = "before we change the transcription schedule"
            prefix_path = work / f"b{idx}-prefix.wav"
            word_path = work / f"b{idx}-word.wav"
            suffix_path = work / f"b{idx}-suffix.wav"
            synthesize(prefix, samantha, 150, prefix_path, work)
            synthesize(word, samantha, 140, word_path, work)
            synthesize(suffix, samantha, 150, suffix_path, work)
            prefix_s, _ = read_pcm16(prefix_path)
            word_s, _ = read_pcm16(word_path)
            suffix_s, _ = read_pcm16(suffix_path)
            word_dur = len(word_s) / 16000
            # Place the target word so it straddles the boundary.
            start = max(0.15, boundary - word_dur / 2)
            lead = silence(start)
            boundary_audio = concat([lead, word_s, silence(0.25), suffix_s, silence(0.8)])
            # Control: same word fully inside a window, away from 6 s multiples.
            control_lead = silence(1.2 if boundary >= 6 else 0.4)
            # Keep control word away from the next boundary by starting at 1.2 s and ending well before 6 s when possible.
            if 1.2 + word_dur > 5.4:
                control_lead = silence(0.4)
            control_audio = concat([control_lead, word_s, silence(0.25), suffix_s, silence(0.8)])
            bid = f"B-boundary-{idx+1:02d}"
            cid = f"B-control-{idx+1:02d}"
            add_wav(bid, boundary_audio, experiment="B", reference=f"{word} {suffix}", language="en-US",
                    voice=samantha, rate=140, speakers=1, pair_id=f"B-{idx+1:02d}", role="boundary",
                    target_word=word, boundary=boundary,
                    timestamps=[{"word": word, "start": round(start, 3), "end": round(start + word_dur, 3)}],
                    generation={"method": "concat-measured", "prefix": prefix, "wordDuration": round(word_dur, 3)})
            add_wav(cid, control_audio, experiment="B", reference=f"{word} {suffix}", language="en-US",
                    voice=samantha, rate=140, speakers=1, pair_id=f"B-{idx+1:02d}", role="control",
                    target_word=word, boundary=boundary,
                    timestamps=[{"word": word, "start": round(len(control_lead) / 16000, 3),
                                 "end": round(len(control_lead) / 16000 + word_dur, 3)}],
                    generation={"method": "concat-measured", "wordDuration": round(word_dur, 3)})
    elif want("B"):
        records.append({"id": "B-blocked", "experiment": "B", "blocked": True,
                        "blockedReason": "American English voice unavailable."})

    # Experiment C — intentional repetition
    repeats = [
        ("C-repeat-01", "No, no, no, that's not what I meant."),
        ("C-repeat-02", "Very, very important."),
        ("C-repeat-03", "Yes, yes, I agree."),
        ("C-repeat-04", "We need to test the test environment."),
        ("C-repeat-05", "The deadline is Friday, Friday afternoon."),
    ]
    if want("C"):
        for fid, text in repeats:
            speak(fid, text, samantha, 155, experiment="C", language="en-US", speakers=1)

    # Experiment D — interruptions / backchannels on two streams
    if want("D") and samantha and daniel:
        mic = speak("D-mic-src",
                    "I think we should ship the capture fix today. Wait, let me finish the thought about the ring buffer.",
                    samantha, 165, experiment="D", language="en-US", channel="microphone")
        app = speak("D-app-src",
                    "Sorry to interrupt. Yes. The application track still needs the process tap check.",
                    daniel, 175, experiment="D", language="en-GB", channel="application")
        records[:] = [r for r in records if r.get("id") not in {"D-mic-src", "D-app-src"}]
        (fixtures / "D-mic-src.wav").unlink(missing_ok=True)
        (fixtures / "D-app-src.wav").unlink(missing_ok=True)
        # Application starts 1.1 s later to simulate a barge-in.
        app_offset = silence(1.1)
        app_track = concat([app_offset, app])
        mic_path = add_wav("D-interrupt-mic", mic, experiment="D",
                           reference="I think we should ship the capture fix today. Wait, let me finish the thought about the ring buffer.",
                           language="en-US", voice=samantha, rate=165, speakers=2, channel="microphone",
                           generation={"method": "dual-voice", "appOffsetSeconds": 1.1})
        app_path = fixtures / "D-interrupt-app.wav"
        write_pcm16(app_path, app_track)
        records[-1]["applicationRelativePath"] = str(app_path.relative_to(out))
        records[-1]["applicationChecksumSHA256"] = sha256_file(app_path)
        records[-1]["applicationReferenceTranscript"] = "Sorry to interrupt. Yes. The application track still needs the process tap check."
        records[-1]["id"] = "D-interrupt"
        records[-1]["relativePath"] = str(mic_path.relative_to(out))
    elif want("D"):
        records.append({"id": "D-interrupt", "experiment": "D", "blocked": True,
                        "blockedReason": "Need two distinct English voices."})

    # Experiment E1 — independent overlapping streams
    if want("E1") and samantha and rishi:
        mic = speak("E1-mic-src", "The microphone speaker is describing the capture ring and dropped frames.",
                    samantha, 160, experiment="E1", language="en-US")
        app = speak("E1-app-src", "The remote speaker is describing the process tap and application audio.",
                    rishi, 160, experiment="E1", language="en-IN")
        records[:] = [r for r in records if r.get("id") not in {"E1-mic-src", "E1-app-src"}]
        (fixtures / "E1-mic-src.wav").unlink(missing_ok=True)
        (fixtures / "E1-app-src.wav").unlink(missing_ok=True)
        for overlap, label in [(0.25, "250ms"), (0.5, "500ms"), (1.0, "1s"), (2.0, "2s"), (None, "full")]:
            if overlap is None:
                app_off = 0
            else:
                app_off = max(0, len(mic) - int(overlap * 16000))
            fid = f"E1-overlap-{label}"
            mic_path = add_wav(fid, mic, experiment="E1",
                               reference="The microphone speaker is describing the capture ring and dropped frames.",
                               language="en-US", voice=samantha, rate=160, speakers=2, channel="microphone",
                               generation={"overlapSeconds": overlap, "appOffsetFrames": app_off})
            app_track = concat([silence(app_off / 16000), app])
            app_path = fixtures / f"{fid}-app.wav"
            write_pcm16(app_path, app_track)
            records[-1]["applicationRelativePath"] = str(app_path.relative_to(out))
            records[-1]["applicationChecksumSHA256"] = sha256_file(app_path)
            records[-1]["applicationReferenceTranscript"] = "The remote speaker is describing the process tap and application audio."
    elif want("E1"):
        records.append({"id": "E1-blocked", "experiment": "E1", "blocked": True,
                        "blockedReason": "Need American and Indian English voices."})

    # Experiment E2 — mixed overlap on one application stream
    if want("E2") and samantha and daniel:
        a = speak("E2-a-src", "Please keep the first remote speaker audible in the mixed application track.",
                  samantha, 160, experiment="E2", language="en-US")
        b = speak("E2-b-src", "The second remote speaker is talking over the first remote speaker.",
                  daniel, 160, experiment="E2", language="en-GB")
        records[:] = [r for r in records if r.get("id") not in {"E2-a-src", "E2-b-src"}]
        (fixtures / "E2-a-src.wav").unlink(missing_ok=True)
        (fixtures / "E2-b-src.wav").unlink(missing_ok=True)
        for overlap, label in [(0.25, "250ms"), (0.5, "500ms"), (1.0, "1s"), (2.0, "2s"), (None, "full")]:
            off = 0 if overlap is None else max(0, len(a) - int(overlap * 16000))
            mixed = mix(a, b, off)
            fid = f"E2-mixed-{label}"
            add_wav(fid, mixed, experiment="E2",
                    reference="Please keep the first remote speaker audible in the mixed application track. The second remote speaker is talking over the first remote speaker.",
                    language="en", voice=f"{samantha}+{daniel}", rate=160, speakers=2, channel="application",
                    generation={"overlapSeconds": overlap, "mix": "single-channel"})
    elif want("E2"):
        records.append({"id": "E2-blocked", "experiment": "E2", "blocked": True,
                        "blockedReason": "Need two distinct English voices."})

    # Experiment F — silence and noise
    if want("F"):
        add_wav("F-silence-30s", silence(30), experiment="F", reference="", language="none", voice="",
                speakers=0, silence=[{"start": 0, "end": 30}], generation={"method": "digital-silence"})
        add_wav("F-silence-60s", silence(60), experiment="F", reference="", language="none", voice="",
                speakers=0, silence=[{"start": 0, "end": 60}], generation={"method": "digital-silence"})
        add_wav("F-white-noise", white_noise(12, 350), experiment="F", reference="", language="none",
                voice="", speakers=0, generation={"method": "deterministic-white-noise", "amplitude": 350})
        add_wav("F-office-noise", office_noise(12), experiment="F", reference="", language="none",
                voice="", speakers=0, generation={"method": "deterministic-office-noise"})
        if samantha:
            speech = speak("F-speech-src", "The review starts after a quiet lead in.", samantha, 155,
                           experiment="F", language="en-US")
            records[:] = [r for r in records if r.get("id") != "F-speech-src"]
            (fixtures / "F-speech-src.wav").unlink(missing_ok=True)
            add_wav("F-speech-then-silence", concat([speech, silence(8)]), experiment="F",
                    reference="The review starts after a quiet lead in.", language="en-US", voice=samantha,
                    rate=155, silence=[{"start": round(len(speech) / 16000, 3), "end": round(len(speech) / 16000 + 8, 3)}])
            add_wav("F-silence-then-speech", concat([silence(8), speech]), experiment="F",
                    reference="The review starts after a quiet lead in.", language="en-US", voice=samantha,
                    rate=155, silence=[{"start": 0, "end": 8}])
            short_pause = speak("F-short-a", "Please keep the first clause", samantha, 155, experiment="F", language="en-US")
            short_pause_b = speak("F-short-b", "and then finish the sentence.", samantha, 155, experiment="F", language="en-US")
            records[:] = [r for r in records if r.get("id") not in {"F-short-a", "F-short-b"}]
            (fixtures / "F-short-a.wav").unlink(missing_ok=True)
            (fixtures / "F-short-b.wav").unlink(missing_ok=True)
            add_wav("F-short-pause", concat([short_pause, silence(0.25), short_pause_b]), experiment="F",
                    reference="Please keep the first clause and then finish the sentence.", language="en-US",
                    voice=samantha, rate=155, silence=[{"start": round(len(short_pause) / 16000, 3),
                                                        "end": round(len(short_pause) / 16000 + 0.25, 3)}])
            add_wav("F-long-pause", concat([short_pause, silence(1.4), short_pause_b]), experiment="F",
                    reference="Please keep the first clause and then finish the sentence.", language="en-US",
                    voice=samantha, rate=155, silence=[{"start": round(len(short_pause) / 16000, 3),
                                                        "end": round(len(short_pause) / 16000 + 1.4, 3)}])

    # Experiment G — multilingual
    if want("G"):
        speak("G-en-us", "Today we are reviewing the deployment pipeline and database architecture.",
              samantha, 155, experiment="G", language="en-US")
        speak("G-en-in", "Today we are reviewing the deployment pipeline and database architecture.",
              rishi, 155, experiment="G", language="en-IN")
        speak("G-hi", "आज हमारी मीटिंग सुबह दस बजे है।", lekha, 145, experiment="G", language="hi")
        speak("G-hinglish", "आज हमें deployment pipeline का performance benchmark करना है।",
              lekha, 150, experiment="G", language="hi-Latn")
        speak("G-en-hi", "Today we are reviewing the deployment pipeline. आज हमारी मीटिंग सुबह दस बजे है।",
              lekha or samantha, 150, experiment="G", language="en+hi")
        speak("G-hi-en", "आज हमारी मीटिंग सुबह दस बजे है। Today we will review the database architecture.",
              lekha or samantha, 150, experiment="G", language="hi+en")
        speak("G-hi-tech", "आज हमें deployment pipeline का performance benchmark करना है और Core ML model load करना है।",
              lekha, 150, experiment="G", language="hi")
        speak("G-hinglish-latin", "Kal humne transcription engine ka testing kiya tha aur aaj hum accuracy improve karenge.",
              lekha or rishi, 150, experiment="G", language="hi-Latn")

    # Experiment H — pause / resume / stop
    if want("H") and samantha:
        h = speak("H-src", "The main reason we kept the current windowed decoder is to measure the baseline before changing it.",
                  samantha, 150, experiment="H", language="en-US")
        records[:] = [r for r in records if r.get("id") != "H-src"]
        (fixtures / "H-src.wav").unlink(missing_ok=True)
        add_wav("H-pause-silence", concat([silence(2), h, silence(2)]), experiment="H",
                reference="The main reason we kept the current windowed decoder is to measure the baseline before changing it.",
                language="en-US", voice=samantha, rate=150,
                events=[{"type": "transcriptionPause", "atSeconds": 1.0, "resumeAfterSeconds": 5.0}])
        add_wav("H-pause-sentence-tx", h, experiment="H",
                reference="The main reason we kept the current windowed decoder is to measure the baseline before changing it.",
                language="en-US", voice=samantha, rate=150,
                events=[{"type": "transcriptionPause", "atSeconds": 2.2, "resumeAfterSeconds": 5.0}])
        add_wav("H-pause-sentence-rec", h, experiment="H",
                reference="The main reason we kept the current windowed decoder is to measure the baseline before changing it.",
                language="en-US", voice=samantha, rate=150,
                events=[{"type": "recordingPause", "atSeconds": 2.2, "resumeAfterSeconds": 5.0}])
        add_wav("H-pause-multi", h, experiment="H",
                reference="The main reason we kept the current windowed decoder is to measure the baseline before changing it.",
                language="en-US", voice=samantha, rate=150,
                events=[
                    {"type": "transcriptionPause", "atSeconds": 1.5, "resumeAfterSeconds": 5.0},
                    {"type": "transcriptionPause", "atSeconds": 3.5, "resumeAfterSeconds": 5.0},
                ])
        add_wav("H-stop-mid", h, experiment="H",
                reference="The main reason we kept the current windowed decoder is to measure the baseline before changing it.",
                language="en-US", voice=samantha, rate=150,
                events=[{"type": "stop", "atSeconds": 2.4}])

    # Experiment I — endurance, generated as repeated meeting speech with minute markers
    if want("I") and samantha:
        marker_cache = {}
        def marker(minute: int) -> array.array:
            if minute not in marker_cache:
                p = work / f"marker-{minute}.wav"
                synthesize(f"Timestamp check at minute {minute}.", samantha, 150, p, work)
                marker_cache[minute], _ = read_pcm16(p)
            return marker_cache[minute]
        body_path = fixtures / "A-en-30s.wav"
        if not body_path.exists():
            raise SystemExit("Experiment I requires Fixtures/A-en-30s.wav")
        body, _ = read_pcm16(body_path)
        existing_manifest = manifests / "suite.json"
        body_reference = ""
        if existing_manifest.exists():
            previous = json.loads(existing_manifest.read_text())
            body_reference = next((f.get("referenceTranscript") or "" for f in previous.get("fixtures", [])
                                   if f.get("id") == "A-en-30s"), "")
        if not body_reference:
            body_reference = next((r.get("referenceTranscript") or "" for r in records if r.get("id") == "A-en-30s"), "")
        for minutes, fid in [(5, "I-endurance-5m"), (15, "I-endurance-15m"), (30, "I-endurance-30m"), (60, "I-endurance-60m")]:
            built = array.array("h")
            spoken: list[str] = []
            target = minutes * 60 * 16000
            minute = 0
            while len(built) < target:
                if len(built) == 0 or len(built) >= minute * 60 * 16000:
                    built.extend(marker(minute))
                    built.extend(silence(0.3))
                    spoken.append(f"Timestamp check at minute {minute}.")
                    minute += 1
                built.extend(body)
                built.extend(silence(0.25))
                if body_reference:
                    spoken.append(body_reference)
            built = built[:target]
            add_wav(fid, built, experiment="I",
                    reference=" ".join(spoken),
                    language="en-US", voice=samantha, rate=165, speakers=1,
                    generation={"method": "loop-body-plus-minute-markers", "minutes": minutes,
                                "truncatedAtTarget": True,
                                "note": "The last loop may be truncated at the exact duration; WER is secondary to coverage markers and resource measurements."})

    # Experiment J — technical vocabulary
    technical = [
        ("J-date", "The deadline is December twenty-sixth."),
        ("J-phone", "Call the test desk at five five five zero one four two."),
        ("J-money", "The quarterly budget is forty-two thousand dollars."),
        ("J-percent", "The error rate fell from twelve percent to three percent."),
        ("J-email", "Send the notes to reviewer at example dot com."),
        ("J-company", "The review includes Core ML, Apple Silicon, and Meeting Engine."),
        ("J-se", "We implemented a PyTorch inference pipeline using Core ML and Apple Silicon."),
        ("J-ai", "Artificial intelligence transcription still needs local model loading."),
        ("J-robot", "The robotics stack publishes joint states over the control bus."),
        ("J-langs", "The prototype used Swift, Python, and Rust before the native rewrite."),
        ("J-acronym", "The API latency decreased from 220 milliseconds to 75 milliseconds."),
    ]
    if want("J"):
        for fid, text in technical:
            speak(fid, text, samantha, 150, experiment="J", language="en-US")

    blocked = [r for r in records if r.get("blocked")]
    usable = [r for r in records if not r.get("blocked")]
    if only and (manifests / "suite.json").exists():
        previous = json.loads((manifests / "suite.json").read_text())
        kept = [f for f in previous.get("fixtures", []) if f.get("experiment") not in only]
        kept_blocked = [f for f in previous.get("blocked", []) if f.get("experiment") not in only]
        usable = kept + usable
        blocked = kept_blocked + blocked
    manifest = {
        "suiteID": config["suiteID"],
        "generatedAt": subprocess.check_output(["date", "-u", "+%Y-%m-%dT%H:%M:%SZ"], text=True).strip(),
        "sampleRate": 16000,
        "fixtureCount": len(usable),
        "blockedCount": len(blocked),
        "fixtures": usable,
        "blocked": blocked,
        "voiceEvaluation": evaluation["selected"],
    }
    (manifests / "suite.json").write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n")
    print(f"Wrote {len(usable)} fixtures, {len(blocked)} blocked, manifest {manifests / 'suite.json'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
