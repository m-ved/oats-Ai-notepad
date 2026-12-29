# Phase 1A.2 · Quiet speech recovery and echo reliability

December 28, 2026. M2 Pro 16 GB, Whisper large-v3 turbo, network denied. Nothing was recorded, published or pushed.

## In short

| Asked for | Outcome |
|---|---|
| Finish the running benchmarks | Done and kept with checksums. [Real speech](REAL_SPEECH_RESULTS.md) |
| Table microphone under 20% word errors | **Met: 18.0%**, from 41.7%, on untouched recordings. The uncertainty (13.4–23.9%) reaches above 20%. |
| Headsets under 10% | **Not met: 13.2%**, from 15.3%. One full pass by the same model gives 12.7%, so the live path has little left to gain. |
| No regression on new synthetic sentences | Met: 3.15% before and after |
| No sustained backlog | Met: at most 2.0 s waiting in 30 minutes, no growth, no audio lost |
| No more text invented on noise | Met on the evaluation recordings: 0 lines, from 25. **Later runs found more:** a loud fan gave 8 lines in two minutes, from 24. [Noisy rooms](NOISY_ROOM_LOAD.md) |
| Two echo filter failures | Fixed, with the requested regression tests. Neither line is hidden now, both are marked "Possible echo". [Echo filter](ECHO_FILTER_VALIDATION.md) |
| Echo cancellation feasibility | Studied, not added to the app. [Report](ACOUSTIC_ECHO_FEASIBILITY.md) |
| Language comparison | Done. "English or Hindi" beats both automatic and always Hindi. [Report](MULTILINGUAL_RESULTS.md) |
| Separate application | Built from committed source, below |

## What changed in the app

1. **Quiet speech is no longer discarded.** Loudness only decides where a line may end. Quiet audio is made louder for the model alone. [Cause, experiments and choice](QUIET_SPEECH_RECOVERY.md)
2. **The echo filter hides whole sentences only**, with the same words and word breaks. Uncertain lines stay and are marked "Possible echo".
3. **Invented phrases after a pause and endless repetitions** are prevented. Both had become more common with longer windows.
4. **Language detection can be limited to chosen languages** in the code. The app still allows all, and has no setting for it.

Capture, recordings, notes, retention, the storage format and the models are unchanged.

## Live speed

The 30-minute meeting of [the latency benchmark](LIVE_LATENCY_BENCHMARK.md), both channels at the speed of speech, previews on.

| Seconds: median / 95th percentile / maximum | Before | Now |
|---|---:|---:|
| First text for a moment of speech | 2.25 / 4.17 / 6.38 | **2.16 / 3.90 / 6.61** |
| Preview: audio in, to drawn | 0.92 / 1.52 / 2.40 | 0.92 / 1.51 / 2.39 |
| Finished line: end of its speech, to drawn | 4.17 / 9.77 / 11.77 | 4.32 / 9.68 / 12.07 |
| Both sides talking without a pause, first text | 2.67 / 5.74 / 7.74 | 2.67 / 5.54 / 7.15 |

| 30 minutes | Before | Now |
|---|---:|---:|
| Audio lost, chunks dropped | 0, 0 | 0, 0 |
| Longest wait in the queue | 2.0 s | 2.0 s |
| Memory, first and last five minutes | 212 and 225 MB | 213 and 224 MB |
| Processor, one core | 8–9% | 9–10% |
| Word errors, application and microphone | 2.87%, 2.94% | 1.98%, 2.55% |

The meeting is synthetic and its quiet parts are nearly silent. [Noisy rooms](NOISY_ROOM_LOAD.md) were measured afterwards: this Mac keeps up with constant sound on both channels, with the model busy 60% of the time. A simulated Mac three times slower lost most of the microphone's audio.

## Tests

| Check | Result |
|---|---|
| Hosted tests, working folder | 123 of 123. Three belong to another contributor's uncommitted work. The real speaker model test ran in the clean export. |
| Hosted tests, clean export of the source, with the real speaker model | 121 of 121 |
| Storage and application crash recovery | passed |
| Scoring tests | 5 real-speech, 5 window and the speaker scorer's, all passed |
| Checksums of `Phase1A1`, `Phase1A1-refresh`, `RealSpeech1` | all match |
| Release build | arm64, macOS 14.2 or later, strict signature check passed (ad hoc), no models inside |

## Open the new build

Quit the older Oats first. The first model load can take several minutes, because macOS prepares the model again for a new build. From the repository root:

```bash
open "DerivedData/Phase1A2-Validated/Oats AI-Notepad.app"
```

It was built and checked, but not opened, to stay clear of the owner's library.

## Remaining limits

- **Not tried on live audio.** Every figure comes from files.
- **Table microphone:** two recordings, from meetings also used in development. Other rooms and a Mac's own microphone are untested.
- **People talking over each other:** about half of those words are lost, in the live path and the full pass alike.
- **Echo still corrupts recognition.** In simulation 9 of 36 replies lost the word that mattered before any filter ran. Headphones are the remedy.
- **More copies of the call stay visible** than before, by design, above all in Hindi.
- **Hindi and Hinglish are weak:** about half the words wrong as the app is set today, about a third with two languages allowed. No recording was a real Hindi or Hinglish conversation.
- **Indian English on real speakers, Whisper Small, 8 GB Macs, macOS 14.2 and power use** are untested.

## Next, in order

1. The owner tries the new build: quiet speech away from the microphone, then the video through the speakers while contradicting it.
2. A setting for the languages of a meeting. The measured gain is large and the code is ready.
3. Apple's voice processing on a consented call, as [the report](ACOUSTIC_ECHO_FEASIBILITY.md) describes.
4. How the app recovers when it falls behind, before supporting slower Macs. See [noisy rooms](NOISY_ROOM_LOAD.md).

## Evidence

| Folder | Holds |
|---|---|
| `Benchmarks/RealSpeech1` | real meetings, Hindi and Hinglish before this work |
| `Benchmarks/QuietSpeech1` | all quiet-speech and language experiments, and the final evaluation |
| `Benchmarks/Phase1A2`, `Benchmarks/Phase1A2-release` | synthetic checks before and after the repairs, and the live runs |
| `Benchmarks/EchoCancelling1` | the echo simulations |
