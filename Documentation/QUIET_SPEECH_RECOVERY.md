# Quiet speech recovery

December 28, 2026. Real meetings from the AMI corpus with human transcripts, Whisper large-v3 turbo, M2 Pro 16 GB, network denied.

## Result

The live session no longer throws audio away by loudness. On recordings set aside before the work began:

| One person talking, untouched recordings | Before | After | Same audio in one full pass | Target |
|---|---:|---:|---:|---|
| Table microphone, 2,484 words | 41.7% (34.8–49.6) | **18.0%** (13.4–23.9) | 18.2% | under 20%: met |
| Headsets, 3,259 words | 15.3% (13.0–18.1) | **13.2%** (10.7–16.2) | 12.7% | under 10%: **not met** |
| With overlapping speech, table | 44.7% | 22.5% | 22.5% | |
| With overlapping speech, headsets | 25.3% | 23.1% | 23.7% | |
| Words spoken into discarded audio | 12.8% | **0%** | | |
| Lines written over noise (3.7 min) | 25 | **0** | 2 | no more: met |

The released version, with two later repairs, scores the same on these recordings: 18.0% and 13.2%, no lines on noise. That was a second look, so the first one stands as the evaluation.

Live transcription now does as well as the model reading the whole recording at once. What remains on headsets is the model's own error on this audio, so no further change to the live path can reach 10% there. One meeting, EN2002b, holds most of it: 23.5%, fast talk with constant interruptions. The other two are at 12.9% and 7.9%.

## Cause

Audio reached the model only while it was louder than three times the quietest moment of the last ten seconds. People across a table are often quieter than that: 73% and 48% of their words fell below the level in two meetings. Whatever passed was cut into short pieces. Of 343 windows, 215 were under two seconds, and the model misreads those and writes "Thank you." for noise.

Where the error came from, on the development table recordings:

| Source | Share of the 46.6% |
|---|---|
| Audio discarded or chopped by the loudness gate | about 31 points: removing the gate alone gives 15.1% |
| Level of the audio given to the model | about 1 point |
| Window length | under 1 point: 20 s windows give 14.4% against 15.1% |
| Overlapping speakers | separate, about half of the words spoken over someone else are lost |
| Model and room noise | the remaining 14 points |

Decoder settings were not varied. The full pass uses the same ones, so they do not explain the gap between live and full.

## Experiments

One change at a time against the session of `87ac513`, on 20 minutes of development speech and 7 minutes of noise. Word error rate while one person talks.

| Variant | Table | Headsets | Missed / wrong / added | Words in discarded audio | Lines on noise | Processor s per min | Times real time |
|---|---:|---:|---:|---:|---:|---:|---:|
| A. App before | 46.6% | 11.4% | 486 / 219 / 31 | 21.4% | 43 | 1.0 | 7.5 |
| B. Lower level, 1.5 times the quietest moment | 24.4% | 8.8% | 175 / 206 / 78 | 2.2% | 80 | 1.1 | 6.8 |
| C. No gate | 15.1% | 9.0% | 232 / 93 / 32 | 0% | 9 | 0.8 | 13.6 |
| D. 1 s of lead-in | 40.8% | 11.6% | 460 / 189 / 32 | 21.4% | 28 | 0.9 | 7.2 |
| E. Hold on once speech has started | 31.1% | 9.6% | 360 / 168 / 21 | 13.2% | 34 | 0.9 | 9.2 |
| F. Apple's sound classifier as the gate | 24.0% | 10.8% | 311 / 145 / 22 | 10.1% | **0** | 1.3 | 11.3 |
| G. Windows overlap by 2 s | 46.6% | 11.4% | 486 / 219 / 31 | 21.4% | 43 | 1.0 | 7.4 |
| H. Quiet windows made louder | 42.2% | 11.2% | 463 / 184 / 32 | 21.4% | 9 | 0.9 | 7.4 |

Then what helps once nothing is discarded, on the same audio and on 20 further development minutes:

| Variant | Table | Headsets | Lines on noise | Table, second set | Headsets, second set |
|---|---:|---:|---:|---:|---:|
| A. App before | 46.6% | 11.4% | 43 | 39.8% | 19.1% |
| C. No gate | 15.1% | 9.0% | 9 | 15.8% | 10.5% |
| I. C, a pause ends windows of 3 s or more | 17.0% | 9.9% | 22 | | |
| J. C, a pause ends windows of 6 s or more | 16.4% | 9.7% | 12 | | |
| K. C and louder | 14.4% | **8.0%** | 2 | **14.1%** | **10.2%** |
| L. C and overlap | 20.6% | 16.9% | 9 | | |
| M. C with 20 s windows | 14.4% | 8.7% | 5 | | |
| N. I and louder | 16.7% | 8.9% | 8 | 15.0% | 11.0% |
| **O. J and louder, chosen** | **14.2%** | 8.1% | **1** | 14.8% | 11.4% |

- **O was chosen** because it equals K within the uncertainty (differences of 0.1 to 1.1 points, every interval includes zero) and still lets a pause finish a line.
- **The sound classifier** never wrote text over noise, but lost one word in ten. It could serve later to skip silence and save power.
- **Overlap** repeats words at the seams. The app has no word times to remove them exactly, so this tests a rough version of the idea.
- **Noise counts in the second set** are too high for every variant. Its "noise" holds real speech that the transcript leaves out, such as someone explaining a projector.

## What changed in the app

In `WindowedTranscriptionSession` and `WhisperKitProvider`:

1. Everything goes to the model except silence below −80 dB: a muted microphone, or an application playing nothing.
2. Loudness only decides where a window may end: at a pause of half a second, once the window has speech and is 6 s long. The longest window is still 12 s.
3. Quiet windows are raised to an ordinary speaking level, at most 30 times and never clipped. This is done on the model's copy. Recordings and level meters are untouched.
4. A pause brings a preview at once, so a short answer does not wait for the window to end.
5. A preview replaces the final reading only if nothing but a short pause followed it.
6. After the final evaluation, two repairs: the last second of a window is not read a second time, which had produced invented phrases after pauses, and a phrase repeated six or more times in a row is kept once.

Capture, recordings, retention and the model files are unchanged.

## Side effects

The wider check after the change found two problems, both on synthetic voices, and both repaired (point 6):

| Synthetic check | Before | First version | Released |
|---|---:|---:|---:|
| English sentences never used in tuning, 1,270 words | 3.15% | 3.15% | **3.15%** |
| English, short and technical lines | 2.2% | 5.6% | 3.3% |
| Indian English | 6.8% | 7.2% | 6.2% |
| Hindi | 18.2% | 12.4% | **12.4%** |
| Hinglish | 21.6% | 45.1% | 21.6% |
| Owner's lines wrongly hidden by the echo filter | 0 of 36 | 0 of 37 | **0 of 37** |
| Echoes hidden, and marked as possible | 31 and 7 of 51 | 29 and 5 of 55 | 30 and 4 of 50 |

- **First version, English:** invented phrases in the pause after a sentence, such as "I don't know."
- **First version, Hinglish:** one clip of short answers repeated a word 22 times.
- **Released, English:** the remaining difference is three words of about 90, "345" for "3:45" and a spelling.
- **Hinglish short answers** are slightly worse, 6 errors against 4 in 15 words. That is one clip.
- These recordings have now been looked at, so they are no longer unseen.

## Limits

- **Two table recordings**, from meetings also used in development, though other minutes. New rooms and other microphones are untested. The interval on the 18.0% reaches above 20%.
- **The final recordings were read twice.** The choice was made before the first reading. The two repairs came from synthetic recordings, and their effect on the final set was only reported, not used.
- **More work for the processor**, since a quiet room is now read too: the model is busy 11% of the time in a soft fan's noise, from 0%. Louder noise costs the same as before. See [noisy rooms](NOISY_ROOM_LOAD.md).
- **Text on noise is reduced, not gone.** Longer runs with a loud fan on both channels gave 8 lines in two minutes, from 24.
- Nothing here was tested on the owner's calls or on live audio.

## Reproduce

Tables from the saved evidence, no model needed:

```bash
python3 Scripts/QuietProbe/report.py development
```

```bash
python3 Scripts/QuietProbe/report.py final
```

Evidence: `Benchmarks/QuietSpeech1`, one read-only file per variant with settings, commit, checksums and text. Running again needs the recordings in [real speech results](REAL_SPEECH_RESULTS.md) and another folder with `--out`.
