# Load in a noisy room

December 28, 2026. The live session of `41e2ae6` at the speed of speech, both channels, previews on, Whisper large-v3 turbo, M2 Pro 16 GB, network denied. Noise is generated and speech is synthetic. Nothing was recorded and the app was not changed.

## Answer

- **This Mac keeps up.** With speech that never stops over a crowd of voices on both channels, the model is busy 60% of the time. In ten minutes no audio was lost and no backlog grew.
- **A much slower Mac may not, and the app then fails badly.** With every decode made three times longer, constant crowd noise overflowed the microphone's queue after 91 s, and the app lost 7 min 39 s of that channel in ten minutes. It said so at the end. This needs a fix before 8 GB or slower Macs are supported.

## Results

| Both channels | Session | Length | Model busy | First text, median / 95% / max | Longest wait in queue | Audio lost | Processor, one core |
|---|---|---:|---:|---:|---:|---:|---:|
| Quiet meeting | now | 2 min | 29% | 2.19 / 3.87 / 4.63 s | 1.5 s | 0 | 7% |
| Soft fan (RMS 0.0018) | now | 2 min | 11% | | 0.5 s | 0 | 2% |
| | `87ac513` | 2 min | 0% | | 0 | 0 | 1% |
| Loud fan (0.005) | now | 2 min | 56% | | 2.5 s | 0 | 7% |
| | `87ac513` | 2 min | 58% | | 0.75 s | 0 | 7% |
| Crowd of voices (0.01) | now | 2 min | 57% | | 4.5 s | 0 | 12% |
| | `87ac513` | 2 min | 56% | | 3.25 s | 0 | 9% |
| Nonstop speech over the crowd | now | 2 min | 58% | 2.82 / 5.91 / 7.86 s | 2.25 s | 0 | 16% |
| | `87ac513` | 2 min | 57% | 2.83 / 5.87 / 7.60 s | 2.0 s | 0 | 16% |
| | **now** | **10 min** | **60%** | **2.85 / 6.01 / 8.62 s** | **3.0 s** | **0** | **17%** |

The cost of recognizing quiet audio is the soft fan: 11% where the previous session did nothing. Louder noise already counted as speech before, so it costs the same. Memory stayed between 130 and 235 MB, and macOS reported no thermal warning.

## Slower Macs, simulated

Every decode was made longer. This is a guide, not a measurement of another Mac.

| Decodes | Sound | Length | Model busy | First text, median / 95% / max | Longest wait | Audio lost |
|---|---|---:|---:|---:|---:|---:|
| 1.5 times longer | speech over crowd | 2 min | 62% | 4.89 / 9.42 / 12.27 s | 4.25 s | 0 |
| 2 times longer | speech over crowd | 2 min | 69% | 6.34 / 11.69 / 13.93 s | 5.5 s | 0 |
| 3 times longer | speech over crowd | 2 min | 80% | 9.95 / 15.01 / 17.15 s | 9.5 s | 0 |
| 3 times longer | crowd only | 2 min | 75% | | 10.0 s | 0 |
| **3 times longer** | **crowd only** | **10 min** | **95%** | | **12.0 s, full** | **459 s, all microphone** |

Previews become rarer when decoding is slow, so text comes later before anything is lost. That works up to a point.

### Why it does not recover

1. The queue holds 12 s per channel. When it is full, the oldest quarter second is dropped and the next piece is marked as following a gap.
2. A gap ends the current line, because audio from before and after it does not belong together. So the model runs on whatever has been collected.
3. While it runs, more audio is dropped, and the next quarter second is again marked as following a gap. The model then runs once for each quarter second. At three times the length that takes 1.6 s for 0.25 s of sound.
4. The other channel had no gap and went on normally, so the whole loss fell on the microphone, the owner's voice.

The trigger was one decode of 9 s on the crowd noise, where the model wrote a long invented passage. The code that marks gaps is the same in `87ac513`, so this is not new.

**One interruption at full speed does not cause it.** With a single decode delayed by 15 s, the app lost 2.75 s and 3.75 s on the two channels, then caught up. One such run is not proof that it always does. The app reported "about 4 seconds", the larger channel, not the sum.

### Recommended fix

When a queue overflows, drop several seconds at once, down to half full for example. That gives one gap instead of one for every quarter second, and lets the model catch up. Then repeat these runs. A limit on how long one decode may take would remove the trigger.

## Text invented on noise

The Phase 1A.2 report said that nothing was written over noise. That was true of its recordings and is not true in general.

| Two minutes on both channels | `87ac513` | Now |
|---|---:|---:|
| Soft fan | 0 lines | 0 lines |
| Loud fan | 24 | **8** |
| Crowd of voices | 28 | 28 |

On the fan the model writes phrases such as "ご視聴ありがとうございました" ("thanks for watching"). On the crowd it writes sentences nobody said. The crowd is made of real words, so text there is not all invented, but none of it is useful. Apple's sound classifier wrote nothing over noise in [the earlier experiments](QUIET_SPEECH_RECOVERY.md) and could veto such lines without discarding quiet speech.

## Power

Not settled. The Mac's own reading moved between 6 and 45 W, with and without the test, because other programs used two to four processor cores the whole time, among them macOS photo analysis. A figure needs an idle Mac on battery. The same load makes the delays above slightly pessimistic.

## Limits

Synthetic speech at one level, generated noise, one run per case, one Mac. No 8 GB Mac was tested, and memory pressure there could matter more than speed. Whisper Small would be lighter and was not tried.

## Reproduce

```bash
python3 Scripts/LoadProbe/report.py Benchmarks/NoisyRoom1
```

```bash
python3 Scripts/LoadProbe/report.py Benchmarks/NoisyRoom2
```

`Scripts/LoadProbe/run.py` repeats the runs, about 35 minutes, and with `--follow-up` 18 more.
