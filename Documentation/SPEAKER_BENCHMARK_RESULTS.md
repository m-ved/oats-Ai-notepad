# Speaker benchmark results

2026-12-28, M2 Pro 16 GB, macOS 27.2.1.

**SpeakerKit works well on real meetings and poorly on some synthetic voices.** On six real meetings it gave 4.0% of speech to the wrong person. The synthetic failures below appear to say more about computer voices than about people. The app offers it as an opt-in experiment.

## Real meetings

Six meetings from the AMI Meeting Corpus, 184 minutes, four speakers each, mostly non-native English. Headset microphones mixed into one channel. Default settings, network denied. Two runs scored the same.

| Meeting | Minutes | Error | With collar | Missed s | False s | Confused s | Speakers found / actual | One-label baseline |
|---|---:|---:|---:|---:|---:|---:|---|---:|
| EN2002b | 29.8 | 23.1% | 17.4% | 225.4 | 80.8 | 143.6 | 4 / 4 | 59.2% |
| TS3003a | 25.1 | 16.2% | 11.1% | 115.1 | 33.2 | 18.2 | 4 / 4 | 17.1% |
| ES2004c | 38.9 | 14.2% | 7.1% | 124.7 | 110.5 | 83.6 | 5 / 4 | 64.0% |
| ES2004b | 39.1 | 14.2% | 7.0% | 142.6 | 88.9 | 86.7 | 6 / 4 | 66.6% |
| TS3003b | 36.8 | 11.9% | 6.3% | 87.1 | 105.8 | 24.0 | 4 / 4 | 58.1% |
| IS1009a | 14.0 | 20.4% | 12.4% | 57.7 | 46.3 | 37.9 | 4 / 4 | 40.7% |
| **Pooled** | 184 | **16.2%** | | | | | 4 of 6 exact | 56.1% |

The baseline here is granted perfect speech detection, so it is a strict comparison. The reference marks every pause between words, which inflates the figure without a collar.

What a reader would see, over 1,679 six-second lines with the app's 25% rule:

| Label shown | Lines |
|---|---:|
| The main speaker | 79.2% |
| Several speakers, including the main one | 18.6% |
| Wrong | 2.2% |

This uses fixed six-second lines, not real transcript lines.

- **Extra speakers** in the two miscounted meetings held 69, 68 and 8 seconds of speech. The app's merge action fixes that.
- **Supplying the true count** gave 6 of 6 exact counts and 15.5% error.
- **Call-style compression:** the same audio passed through Opus at about 20 kbit/s scored 16.4%, with 2.4% of lines wrong. This covers the codec only, not packet loss, echo or noise suppression.
- **Heavy overlap** is the hardest case: EN2002b has overlap in 26% of its speech time and the highest error.
- **Speed and memory:** about 0.3% of audio length, and up to 1,305 MB across the run.

### Limits of this evidence

- The segmentation model comes from a family trained partly on other AMI meetings, so these figures may be optimistic.
- Every meeting has four people in a room wearing headsets. Real calls, laptop microphones, two-person calls, Hindi and Hinglish are untested.
- The audio mirror's labels match the published ones exactly. They share an origin, so this proves the copy is faithful, not that the labels are perfect.

### Sources

AMI Meeting Corpus, [CC BY 4.0](https://groups.inf.ed.ac.uk/ami/corpus/license.shtml). Both sources are pinned, and the files stay in the ignored `DerivedData/SpeakerProbe/real`.

- Audio: [diarizers-community/ami](https://huggingface.co/datasets/diarizers-community/ami) at `8cdaae2eaf968f3b000b6eb1204ab9b8db006ed0`, file `ihm/test-00000-of-00003.parquet`, 294,805,285 bytes, saved as `ami.parquet`. `real_speech.py` checks its hash.
- Labels: [AMI-diarization-setup](https://github.com/BUTSpeechFIT/AMI-diarization-setup) at `2509d8933721023fab4def2618aabd5c28eb82e9`, `only_words/rttms/test/<meeting>.rttm`, Apache-2.0 repository.

With those files in place and `pyarrow` installed:

```bash
python3 Scripts/SpeakerProbe/real_speech.py DerivedData/SpeakerProbe
```

```bash
Scripts/SpeakerProbe/run.sh LocalModels/SpeakerKit --real
```

## Synthetic voices

Model `speakerkit-coreml@556fc52a`, W8A16 segmenter, default clustering, overlap enabled, network denied. Two runs gave identical turns.

| Fixture | Error | With collar | Missed s | False s | Confused s | Speakers found / actual | One-label baseline |
|---|---:|---:|---:|---:|---:|---|---:|
| one-speaker | 11.5% | 0.7% | 0.0 | 4.1 | 0.0 | 1 / 1 | 0.0% |
| two-alternating | 3.5% | 1.2% | 0.0 | 1.1 | 0.4 | 2 / 2 | 48.0% |
| two-similar | **61.4%** | 49.5% | 0.0 | 5.1 | 20.3 | **1 / 2** | 49.0% |
| four-speakers | **28.2%** | 25.6% | 0.1 | 2.4 | 17.0 | **5 / 4** | 72.5% |
| six-speakers | 9.1% | 5.5% | 0.1 | 4.9 | 4.2 | 6 / 6 | 82.0% |
| overlap | 3.4% | 0.7% | 1.0 | 0.8 | 0.0 | 2 / 2 | 48.0% |
| interruptions | **22.5%** | 13.6% | 0.4 | 8.8 | 6.7 | 2 / 2 | 6.4% |
| long-silence | **51.8%** | 48.5% | 0.0 | 1.1 | 12.0 | **1 / 2** | 47.3% |
| silence-only | n/a | n/a | 0.0 | 0.0 | 0.0 | 0 / 0 | n/a |
| noise-only | n/a | n/a | 0.0 | 0.0 | 0.0 | 0 / 0 | 30 s false |
| two-noisy | 3.3% | 1.1% | 0.1 | 1.1 | 0.3 | 2 / 2 | 64.5% |
| hindi-english | 4.5% | 0.0% | 0.0 | 1.7 | 0.0 | 2 / 2 | 34.5% |
| **Pooled** | **18.1%** | | | | | 9 of 12 exact | 55.1% |

Longer meetings, with speakers in random order:

| Fixture | Error | With collar | Confused s | Speakers found / actual | One-label baseline |
|---|---:|---:|---:|---|---:|
| 5min-two | 5.0% | 2.5% | 5.6 | 3 / 2 | 50.5% |
| 5min-two-similar | **53.5%** | 49.5% | 120.4 | 2 / 2 | 50.6% |
| 5min-four | **33.9%** | 30.5% | 75.6 | 4 / 4 | 73.1% |
| 5min-four-other | **31.1%** | 27.9% | 59.4 | 5 / 4 | 71.4% |
| 5min-six | 18.5% | 15.5% | 34.4 | 8 / 6 | 79.1% |
| 60min-four | 12.7% | 9.2% | 186.5 | 5 / 4 | 73.9% |

### What goes wrong

Finding speech works. Grouping voices does not. Two voices, Samantha and Karen, are put under one label nearly all the time, even with five minutes of speech. Their pitch, spectrum and audio were checked and are distinct, so this is not a duplicated voice. Other voices are sometimes split in two.

A correct speaker count can hide this: 5min-two-similar reports two speakers and still puts both people in one group.

### Tuning does not fix the synthetic failures

Tried on all the recordings above that contain speech, except the hour. These are pooled over the same fixtures, so they are optimistic.

| Setting | Pooled error | Exact speaker count, of 15 |
|---|---:|---:|
| Default threshold 0.6 | 25.2% | 9 |
| 0.4 | 23.6% | 9 |
| 0.5 | 23.0% | 8 |
| 0.7 or 0.8 | 26.7% | 9 or 10 |
| Correct speaker count supplied | 23.1% | 15 |

Each threshold improves some recordings and harms others. Supplying the count repairs long-silence but not the merged pair.

### Speed and memory

| Measure | Result |
|---|---|
| Model load | 9.9 s the first time, about 0.1 s afterwards |
| Clips under two minutes | 0.6% to 1.0% of audio length |
| 62-minute recording, run alone | 12.5 s, using about 7.8 cores |
| Peak memory, 62-minute recording | 1,585 MB for the whole probe, including the audio |

The memory figure is just over the 1.5 GB gate and is a real concern for 8 GB Macs.

## Test equipment

| Part | Status |
|---|---|
| Scorer | Verified: 13 tests, including hand-worked answers and 40 random timelines against a separate brute-force implementation |
| Fixtures | Verified: 12 recordings, reference turns taken from sample positions |
| App adapter and probe against pinned SpeakerKit | Verified: loads and runs with the network denied |
| Missing-model behavior | Verified: exits with code 2 before loading, no network fallback |
| Network block | Verified: a connection attempt from a stand-in probe was refused |
| Report path | Verified with a stand-in that returns the reference turns under different names: 0% error, as it should be |

## Scoring rules

- Error rate = (missed speech + false alarm + confusion) / reference speech.
- Overlapping speech counts once per speaker. Speakers are matched one to one by the assignment with the most shared time, so label names don't matter.
- The primary figure has no collar. A second figure ignores 0.25 s either side of each reference boundary.
- Silent and noise-only recordings have no rate. False alarm seconds are reported.
- Reference turns join pauses shorter than 0.3 s within one utterance.

## Baseline: one label for all application audio

This is what a transcript offers today without manual labels. Simple energy detection finds the speech, and everything gets one speaker. It is the number a model must beat.

| Fixture | Error | With collar | Missed s | False s | Confused s | Speakers found / actual |
|---|---:|---:|---:|---:|---:|---|
| one-speaker | 0.0% | 0.0% | 0.0 | 0.0 | 0.0 | 1 / 1 |
| two-alternating | 48.0% | 47.7% | 0.0 | 0.0 | 20.3 | 1 / 2 |
| two-similar | 49.0% | 48.8% | 0.0 | 0.0 | 20.3 | 1 / 2 |
| four-speakers | 72.5% | 72.1% | 0.0 | 0.0 | 49.9 | 1 / 4 |
| six-speakers | 82.0% | 81.9% | 0.0 | 0.0 | 82.5 | 1 / 6 |
| overlap | 48.0% | 46.9% | 13.2 | 0.0 | 11.1 | 1 / 2 |
| interruptions | 6.4% | 1.2% | 4.5 | 0.0 | 0.0 | 1 / 2 |
| long-silence | 47.3% | 47.0% | 0.0 | 0.0 | 12.0 | 1 / 2 |
| silence-only | n/a | n/a | 0.0 | 0.0 | 0.0 | 0 / 0 |
| noise-only | n/a | n/a | 0.0 | 30.0 | 0.0 | 1 / 0 |
| two-noisy | 64.5% | 53.0% | 0.0 | 7.0 | 20.3 | 1 / 2 |
| hindi-english | 34.5% | 34.7% | 0.0 | 0.0 | 13.2 | 1 / 2 |

Pooled: 55.1% over 516 s of speech. Speaker count exact in 2 of 12.

Two cautions:

- The baseline uses the same energy detector that produced the reference turns, so its near-zero missed and false figures on clean audio are built in. Only its confusion figures are informative.
- The interruptions case scores a low 6.4% while finding one of two speakers. Read speaker count beside the error rate.

## What these fixtures cannot show

They use installed macOS voices speaking scripted lines. There is no room sound, call compression, laughter, accent variety or natural turn-taking, and "similar" voices are only two English female voices. A good score here is necessary, not sufficient. The real-meeting results above show they are also unfairly hard on grouping. Use them to catch regressions, not to judge accuracy.

## Reproduce

From the repository root, after a Release build has produced `DerivedData/Build/Products/Release`:

```bash
Scripts/SpeakerProbe/run.sh
```

The longer meetings, about 50 s:

```bash
Scripts/SpeakerProbe/run.sh LocalModels/SpeakerKit --long
```

Exit 0 means the model ran. Exit 2 means it was unavailable and only the baseline was scored. Full output goes to the ignored `DerivedData/SpeakerProbe/report.json` and `report-long.json`. `SPEAKER_COUNT` and `SPEAKER_THRESHOLD` set the two experimental options.
