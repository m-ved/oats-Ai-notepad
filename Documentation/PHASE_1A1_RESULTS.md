# Phase 1A.1 · Transcription reliability and benchmark integrity

> Superseded in part by [Phase 1A.2](PHASE_1A2_RESULTS.md): the echo rule, the live session and the delay have changed since.

December 28, 2026. Compressed Turbo, M2 Pro 16 GB, macOS 27.2.1, network denied. An independent review of `84d1cbf` raised four issues. All four were real.

| Issue | Outcome |
|---|---|
| 1. The echo filter hid an opposing statement | Confirmed and worse than reported: 51 of 55 lines that must stay visible were hidden. Replaced. Now 0 of 55, and 0 of 36 on decoded audio, at the cost of hiding fewer real echoes. [Validation](ECHO_FILTER_VALIDATION.md) |
| 2. Reported figures did not match the saved report | Confirmed. The saved report predated the last setting, and the documented figures had no saved evidence. All variants were rerun from committed code. |
| 3. Latency was estimated, not measured | Measured from audio arriving to text drawn, both channels, 30 minutes. [Latency](LIVE_LATENCY_BENCHMARK.md) |
| 4. No multilingual evidence | First figures for English, Indian English, Hindi and Hinglish, on synthetic voices only |

## Accuracy

**Word error rate** compares with the script a synthetic voice read. **Disagreement** compares with the same model reading the whole passage at once. It is not an error rate, because that reading has mistakes of its own. No figure here is a word error rate for real people talking.

"Seen" recordings were used while the settings were chosen. "Held out" ones were not. The held-out text is four new passages in five other voices, and three AMI meetings. One of those meetings, IS1009a, supplied a different minute for tuning.

| Variant, each adding one change | WER, seen | WER, held out | Disagreement, seen | Disagreement, held out |
|---|---:|---:|---:|---:|
| 1. Original, 6 s, previews on | 3.60% (36/1000) | 5.35% (68/1270) | 40.94% (278/679) | 13.70% (83/606) |
| 2. 12 s window, cut at the quietest moment | 1.10% (11/1000) | 4.57% (58/1270) | 40.35% (274/679) | 14.85% (90/606) |
| 3. Level that follows the room | 1.10% (11/1000) | 4.57% (58/1270) | 16.79% (114/679) | 11.72% (71/606) |
| 4. 300 ms of lead-in | 1.10% (11/1000) | 4.57% (58/1270) | 15.17% (103/679) | 12.54% (76/606) |
| 5. The same again, `windowClipTime` 0 | 1.10% (11/1000) | 4.57% (58/1270) | 15.17% (103/679) | 12.54% (76/606) |
| 6. `windowClipTime` 0.5 | 0.30% (3/1000) | 3.15% (40/1270) | 14.14% (96/679) | 11.55% (70/606) |
| **7. Production, previews on** | **0.30% (3/1000)** | **3.15% (40/1270)** | **14.43% (98/679)** | **11.55% (70/606)** |
| Whole passage at once | 0.30% (3/1000) | 3.39% (43/1270) | reference | reference |

What to take from it:

- **The honest headline is 5.35% to 3.15% on new sentences**, not 3.4% to 0.3%. The 0.3% is reproducible, but only on text used for tuning.
- **Real speech improved much less on unseen clips.** The large gain on the seen clips came from quiet voices that the old fixed level missed. The unseen clips had fewer of them.
- **Lead-in did not help the unseen clips.** It cost five edits there and saved eleven on the seen ones. It stays for now. Neither difference is large enough to be sure of.
- **Live reading is now as accurate as reading the whole passage** on known text.
- **Of the 40 held-out errors, 13 are spelling**: "thirty" and "30", "coloured" and "colored". Without them, production is 2.13% and the original 4.33%.
- **18 are in one recording, by the Aman voice**, two of them spelling. Nearly the same errors appear in every variant and in the whole-passage reading, so the recording itself may be faulty. It stays in the totals.
- Steps 4 and 5 gave identical text for all 18 recordings, so runs without previews are repeatable.

The review's own figures, 16 of 1,000 and 108 of 681, are reproduced exactly by the new scorer from the old report, and a test keeps it so. The clips now count 679 words in place of 681 because their audio was written again with slightly different rounding.

### Processing

| Variant | Preview decode, s | Final decode, s | Share of audio time | Peak memory, MB |
|---|---:|---:|---:|---:|
| 1. Original | 0.54 / 0.58 / 0.64 | 0.67 / 0.80 / 1.27 | 21% | 452 |
| 2. 12 s window | off | 0.58 / 1.40 / 1.51 | 14% | 116 |
| 3. Adaptive level | off | 0.67 / 1.40 / 1.51 | 14% | 118 |
| 4. Lead-in | off | 0.69 / 1.40 / 1.50 | 14% | 119 |
| 5. Clip 0 | off | 0.68 / 1.40 / 1.51 | 14% | 105 |
| 6. Clip 0.5 | off | 0.66 / 1.04 / 1.48 | 12% | 693 |
| **7. Production** | 0.72 / 0.95 / 1.13 | 0.63 / 1.47 / 1.52 | 31% | 464 |

Times are median / 95th percentile / maximum, one channel, fed as fast as it could be read. Memory is the process footprint. It leaves out memory that macOS holds for the Neural Engine, and is high after a model has just loaded, so it does not rank the variants.

## Languages

Production settings, automatic language, macOS voices with clear pauses. Hindi and Hinglish use the only Hindi voice installed, Lekha. These are small samples: 102 to 292 words each.

| Word error rate | Technical | Names | Numbers | Short answers | All |
|---|---:|---:|---:|---:|---:|
| English | 0.0% | 3.0% | 6.1% | 0.0% | **2.2%** (6/270) |
| Indian English | 6.1% | 13.2% | 0.0% | 10.5% | **6.9%** (20/292) |
| Hindi | 12.8% | 23.1% | 12.1% | 40.0% | **18.2%** (22/121) |
| Hinglish | 15.4% | 25.0% | 25.0% | 26.7% | **21.6%** (22/102) |

The rules accept digits or words for numbers, and either script for English words in Hinglish. Other spelling differences count as errors, so part of the Hindi figure is spelling, such as अंजली for अंजलि.

- **Short answers are the weak point.** The app guesses the language for every line. "हाँ" was written as Japanese "はぁ?", "धन्यवाद" as Chinese, and an Indian English "No." as Russian "Но.".
- **Names** are often wrong: Ananya became "Anyar", नेहा ने became "निहानी".
- **A number was wrong:** "तीन लाख" (300,000) became "3,00,00", and सात (seven) became साथ (with).
- **Setting the language to Hindi is not a simple fix.** Hindi improved to 15.7%, with short answers at 20%. In Hinglish it made Whisper repeat one word dozens of times for "Done", which took the error to 100%.

This is a floor for problems, not an accuracy claim. Real accents, noise, several people and natural mixing are untested. No suitable labeled speech is on this Mac, and none was downloaded.

## Checks

| Check | Result |
|---|---|
| Working tree, hosted Debug tests | 114 of 114, with the real speaker-model test run separately below |
| Clean export of the code | 112 of 112, including the real speaker model |
| `check-recovery.zsh --profile`, `check-host-recovery.zsh` | Passed |
| Scoring rules, speaker and transcription | 13 and 5 passed |
| Echo cases through the old and new filter | 51 of 55 and 0 of 55 wrongly hidden |
| Release arm64 build | Succeeded, strict signature check passed, no models inside |

The new build is `DerivedData/Phase1A1-Validated/Oats AI-Notepad.app`. It was not launched by hand, to stay clear of the owner's library.

## Not covered

Real microphones and calls, real Hindi and Hinglish speakers, Whisper Small, 8 GB Macs, macOS 14.2, and any word error rate for real conversation.

## Next, in order

1. The owner repeats the speaker test, contradicting the video out loud.
2. Echo cancellation in the recognizer's copy of the microphone, as its own phase. It recovered replies that echo had overwritten.
3. A language setting with a guard against repeated words, tested on real Hindi and Hinglish speech.

Both AMI's own word transcripts and a labeled Hindi set would turn "disagreement" into a real error rate. Each needs the owner's approval to download.

## Evidence

`Benchmarks/Phase1A1` and `Benchmarks/Phase1A1-refresh` hold one read-only file per variant: decoded lines, settings, commit, model and input checksums, timings and memory. See the evidence notes (internal evidence).

## Reproduce

Rescoring the saved evidence needs no model and takes seconds:

```bash
python3 Scripts/WindowProbe/report.py Benchmarks/Phase1A1
```

```bash
python3 Scripts/WindowProbe/test_score.py
```

Running it again needs the Turbo model, the [AMI clips](SPEAKER_BENCHMARK_RESULTS.md), a Release build, and the SpeakerKit object from `Scripts/SpeakerProbe/run.sh`:

```bash
python3 Scripts/WindowProbe/run.py fixtures echo cancelled languages matrix paced meeting --out Benchmarks/another-folder
```

The full run takes about 75 minutes, 30 of them for the meeting. macOS prepares the model again for a newly built probe, which adds about three minutes.
