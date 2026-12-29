# Live transcription: cut words, missed speech and echo

December 28, 2026. Compressed Turbo, M2 Pro 16 GB, network denied. Prompted by the owner's first real test, a video played through the Mac's speakers.

## What the test showed

| Seen | Cause |
|---|---|
| Lines breaking at 1.1, 7.1, 13.1, 19.1 and 25.1 s, with a word missing at a break | Continuous speech was cut every 6 s, even inside a word |
| The same video as two people, "You" and "Speaker 1" | The microphone heard the speakers |
| Live text late | One preview after 2 s, then nothing until the window ended |

## Results

**Superseded.** An independent review found that this page reported figures without a saved result behind them, and that the saved report predated the final setting. The benchmark was rerun from committed code, every variant was saved, and new test sentences were added. Use [Phase 1A.1 results](PHASE_1A1_RESULTS.md).

| Claim made here before | What the rerun shows |
|---|---|
| Known-text word errors 3.4% to 0.3% | 3.60% to 0.30% on that text, which was used for tuning. On **new sentences: 5.35% to 3.15%**. |
| Disagreement on real meetings 41.1% to 14.4% | 40.9% to 14.4% on those clips. On **unseen clips: 13.7% to 11.6%**, a much smaller gain. |
| Live text trails by two to three seconds | True at the median when both sides talk without a pause. The worst moments took over seven seconds. See [latency](LIVE_LATENCY_BENCHMARK.md). |
| Echo: 19 of 20 repeated lines hidden | That filter also hid people's objections. It is replaced, and hides fewer lines. See [echo validation](ECHO_FILTER_VALIDATION.md). |

## Reproduce

See [Phase 1A.1 results](PHASE_1A1_RESULTS.md#reproduce).
