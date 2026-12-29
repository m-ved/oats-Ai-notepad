# Acoustic echo cancellation · Feasibility

December 28, 2026. Nothing here is in the app. No microphone was used. All echo is simulated.

## Answer

Cancelling the call's sound in the microphone is possible, but only with the two device clocks corrected first. An uncorrected difference of 20 parts per million, which is ordinary between two devices, cuts the benefit from 24.5 dB to 8 dB. At 100 ppm nothing useful is left.

Recommended order:

1. Test Apple's voice processing on a real Mac with a consented call. It is already in macOS, and there is outside evidence that it cancels other applications' sound.
2. If it fails, take WebRTC's canceller (AEC3) as a separate, optional component.
3. Do not finish the experimental filter in this repository. It is a measuring tool.

Whichever is chosen works only on the recognizer's copy of the microphone. Capture and kept recordings stay as they are, and the feature stays off until live tests show that it keeps the owner's speech.

## Measured: a reference filter under faults

`Scripts/EchoProbe/study.py` mixes five simulated meetings again under each fault, with echo, voice and noise known separately. The figure is how much quieter the echo got. More is better.

| Condition | Simple filter, call only | Both talking | Guarded filter, call only | Both talking |
|---|---:|---:|---:|---:|
| Ideal | 24.5 dB | 31.7 dB | 11.0 dB | 24.9 dB |
| Louder speakers (+10 dB) | 16.2 dB | 25.3 dB | 10.6 dB | 28.3 dB |
| Bluetooth, 250 ms late | 21.8 dB | 26.8 dB | 4.7 dB | 16.6 dB |
| Clocks 20 ppm apart | 8.1 dB | 6.5 dB | 5.7 dB | 6.6 dB |
| Clocks 100 ppm apart | 1.6 dB | −0.8 dB | 0.9 dB | −1.6 dB |
| 100 ppm, corrected to within 5 | 17.1 dB | 16.4 dB | 9.6 dB | 15.7 dB |
| Delay jumps 80 ms halfway | 9.3 dB | 15.7 dB | 7.0 dB | 15.9 dB |
| Laptop moves halfway | 12.5 dB | 20.7 dB | 8.8 dB | 19.9 dB |
| Speaker distorts | 12.9 dB | 12.5 dB | 8.5 dB | 11.4 dB |
| Likely laptop: some distortion, 5 ppm left, louder | 16.0 dB | 15.5 dB | 9.8 dB | 15.1 dB |

- **Clock drift** decides the outcome. The app already gives both channels host times, so the difference can be estimated and one channel resampled. That step has to exist before any filter.
- **The guarded filter**, meant to survive both people talking, was worse nearly everywhere. More care did not help.
- **Delay** costs little when it is steady, and much when it changes. A route change needs a restart of the filter.
- **"Both talking"** covers the few seconds where voices overlap, so those figures are less certain.
- **Speed** in Python was over 100 times real time on one core, so processor load is not the obstacle.

### Effect on the transcript

The same meetings transcribed with the new live session, before its last two repairs. A reply is lost when the words that set it apart from the call were not written.

| Microphone | Replies lost |
|---|---:|
| Echo left in | 9 of 36 |
| Cancelled, ideal conditions | 3 of 36 |
| Cancelled, 100 ppm corrected to within 5 | 3 of 36 |
| Cancelled, clocks 100 ppm apart | 7 of 36 |
| Cancelled, likely laptop | **8 of 36** |

The last row has louder and distorted echo, so it is not a like-for-like comparison with the first. It does show that 16 dB from a plain filter is not enough: AEC3 and Apple's processing also suppress what the filter leaves. That suppression is what could harm the owner's speech, and is what a real test has to measure.

## Options

| Option | For | Against | Not known |
|---|---|---|---|
| **Apple voice processing** (`VoiceProcessingIO`) | Part of macOS, no dependency. Handles its own clocks. A [public test on a virtual Mac](https://github.com/firemonster612/speecher/pull/274) played a tone from another program and saw it drop from 0.354 to 0.00087 in the microphone. | It replaces how the microphone is captured, which the owner asked not to change. It turns down other apps' sound; macOS 14 can only [set that to a minimum](https://developer.apple.com/videos/play/wwdc2023/10235/). The same test reports failure (−10875) with microphone and output on different devices. It also reduces noise and changes level, so recordings would differ. | Whether it works beside the app's audio tap, with Bluetooth, and while the meeting app uses it too. [Another project](https://github.com/falseinteger/TonePhone/pull/72) says it cancels only what the same unit plays. A steady tone is also easy to remove as noise, so the virtual Mac's result is not proof for speech. |
| **WebRTC AEC3** | Made for calls: finds the delay itself, watches for clock drift, suppresses what the filter leaves. Takes both channels as input, so capture stays as it is. [BSD license](https://webrtc.googlesource.com/src/+/refs/heads/main/LICENSE) with a separate patent grant. | A large C++ dependency to build, pin and update. Its suppressor can remove quiet speech while both talk. | Its effect on Whisper. Needs a source download, so the owner's approval. |
| **SpeexDSP** | Small C library, BSD license. | No drift handling. [Its author](https://lists.xiph.org/pipermail/speex-dev/2006-November/004988.html): one sample of drift makes it start again. | |
| **Own filter in Swift with Accelerate** | No dependency. | Drift, delay changes, distortion and leftover echo all need work that AEC3 already has. | |
| **Headphones** | Remove the problem. | The owner has to wear them. | |

Bluetooth headphones do not leak into the microphone. Bluetooth speakers do, late and on their own clock, which is the hardest case for every option.

## What a real test needs

1. The owner's consent and a call or video played through the Mac's speakers. Nothing was recorded for this report.
2. The same minutes with the feature on and off, on the built-in microphone, a USB microphone and a Bluetooth speaker.
3. Scored on the owner's words first. Echo left behind is the lesser fault.

## Reproduce

```bash
python3 Scripts/EchoProbe/study.py
```

It needs the recordings from `Scripts/WindowProbe/run.py fixtures`. Results: `Benchmarks/EchoCancelling1`.
