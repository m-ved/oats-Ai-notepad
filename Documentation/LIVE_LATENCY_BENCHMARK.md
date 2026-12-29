# Live latency

> The live session changed after this report. The same runs with the current version give 2.16 s, 3.90 s and 6.61 s for first text (median, 95th percentile, maximum), with no audio lost. See [Phase 1A.2](PHASE_1A2_RESULTS.md).

December 28, 2026. M2 Pro 16 GB, compressed Turbo, previews on, network denied. Times run from audio arriving in the app to text drawn in its own transcript view.

## Thirty-minute meeting

Two channels at the speed of speech: three remote voices (12.4 minutes of speech) and one microphone voice (13.8 minutes). Some turns overlap and some pauses are long.

| Seconds | Median | 95th percentile | Maximum |
|---|---:|---:|---:|
| **First text for a moment of speech** | **2.25** | **4.17** | **6.38** |
| Finished text for a moment of speech | 6.74 | 12.13 | 13.68 |
| Preview: its newest audio in, to drawn | 0.92 | 1.52 | 2.40 |
| Finished line: end of its speech, to drawn | 4.17 | 9.77 | 11.77 |
| Drawing one update | 0.03 | 0.03 | 0.06 |

The first row is what a person notices: how long after a word is said some text for it appears. Finished text takes longer because a line is finished only at a pause or after 12 s of continuous speech. Until then it is shown as a preview.

| Check | Result |
|---|---|
| Lost audio | None. All 7,200 chunks per channel were delivered, 0 dropped, 0 s lost. |
| Missed speech | None. Each of 3,162 half-second moments of speech has a finished line over it. |
| Backlog | At most 2.0 s, and 0.75 s or less 95% of the time. It does not grow. |
| Memory | Median 212 MB in the first five minutes, 225 MB in the last. Peak 293 MB, just after the start. |
| Processor | 8 to 9% of one core, leaving out the Neural Engine |
| Preview speed | 95th percentile 1.51 s at the start, 1.55 s at the end |
| Word errors | 2.87% application, 2.94% microphone. Mixed seen and unseen text, so not a held-out figure. |

Memory rose by about 13 MB over 25 minutes. The growing transcript and the benchmark's own log are both in that figure. A meeting of several hours was not run.

| Minutes | Memory MB, median / peak | Backlog s, 95th percentile / maximum | Preview s, 95th percentile |
|---|---:|---:|---:|
| 0–5 | 212 / 293 | 0.75 / 2.00 | 1.51 |
| 5–10 | 217 / 223 | 0.50 / 1.75 | 1.47 |
| 10–15 | 219 / 226 | 0.75 / 2.00 | 1.52 |
| 15–20 | 222 / 228 | 0.75 / 1.75 | 1.53 |
| 20–25 | 224 / 231 | 0.75 / 1.25 | 1.51 |
| 25–30 | 225 / 235 | 0.75 / 1.75 | 1.55 |

## Worst case: both sides talking without a pause

One minute per variant, previews on for all. Seconds, median / 95th percentile / maximum.

| Variant | Preview, audio in to drawn | Finished line, speech end to drawn | First text for a moment of speech | Largest backlog |
|---|---:|---:|---:|---:|
| 1. Original, 6 s | 1.28 / 1.80 / 1.80 | 2.00 / 5.82 / 6.72 | 2.44 / 4.95 / 5.50 | 1.25 |
| 2. 12 s window | 1.64 / 2.39 / 2.96 | 6.73 / 11.47 / 12.11 | 3.43 / 7.13 / 9.13 | 2.25 |
| 3. Adaptive level | 1.37 / 3.44 / 3.44 | 7.56 / 12.14 / 12.26 | 3.91 / 8.60 / 10.72 | 3.75 |
| 4. Lead-in | 1.50 / 3.86 / 3.86 | 7.25 / 11.55 / 12.09 | 4.08 / 10.40 / 12.90 | 2.50 |
| 5. Clip 0, repeated | 1.61 / 3.05 / 3.05 | 6.12 / 10.70 / 11.45 | 3.68 / 8.11 / 11.73 | 2.50 |
| 6. Clip 0.5 | 1.40 / 2.02 / 3.05 | 6.65 / 10.66 / 12.18 | 2.82 / 5.80 / 7.75 | 1.75 |
| 7. Production | 1.36 / 2.14 / 2.40 | 6.67 / 10.71 / 11.37 | 2.85 / 6.04 / 7.54 | 2.25 |
| **7. Production, faster view refresh** | **1.10 / 2.26 / 2.71** | **6.31 / 10.09 / 10.89** | **2.67 / 5.74 / 7.74** | **2.00** |

No variant lost audio.

- **In this stress case the original showed and finished text sooner.** The 12 s window trades that for fewer cut words. Lines finish later, and a crash can lose up to about 12 s of a line still in progress.
- **`windowClipTime` 0.5 also saves time**, because Whisper no longer reads leftover slivers.
- **The view used to look for new text every 0.75 s**, adding a median 0.44 s to each preview. It now looks every 0.25 s, which adds 0.17 s in the meeting.
- Steps 4 and 5 have the same settings, so the gap between them shows how much one minute varies. Do not read much into small differences.

## How it is measured

- Audio enters `AudioChunkScheduler` in 25 ms blocks, each at the moment its last sample would have been captured, on both channels. It then passes through the app's own queue, manager, decoder, timeline and `TranscriptSection` view.
- The view is laid out and drawn into a bitmap at each change, in a window that is never shown. The clock stops when drawing ends.
- For "a moment of speech", every half second of speech is followed until a line covering it is drawn. Whisper's line times are approximate, so 0.3 s is allowed either side.

Left out: microphone and system-audio delay, the capture buffer, the display's refresh, and other apps competing for the Mac. The app was measured alone. Real calls, 8 GB Macs and Whisper Small are untested.

## Reproduce

```bash
python3 Scripts/WindowProbe/run.py paced meeting --only 7-production --out Benchmarks/another-folder
```

```bash
python3 Scripts/WindowProbe/report.py Benchmarks/Phase1A1-refresh
```
