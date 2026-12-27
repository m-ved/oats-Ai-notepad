# Capture reliability and benchmark acceptance

## Historical endurance rescore

The original launcher finished at 09:52 UTC on 27 December 2026. Both model reports contain all four real-time-paced endurance fixtures. All eight rows recorded zero ASR queue drops and zero lost queue coverage. The experiment used synthetic file inputs, M2 Pro / 16 GB, the original Release benchmark binary and the original six-second policy.

The local archive contains 203 checksummed original files, plus separate copies and hashes of five available generator/runner/test source files at archival time. There are 75 unique fixture IDs per model after merging earlier paced and accelerated rows. References and saved hypotheses were rescored offline. The preserved original JSON retains the original scores and segments. The corrected machine-readable report includes exclusions for invalid exposure, incompatible pause references, ambiguous mixed-speaker ordering and overflow.

| Duration | Small corrected WER | Turbo compressed corrected WER | Timed unique markers, Small / Turbo |
|---|---:|---:|---:|
| 5 min | 9.85–11.79% | 6.39–8.27% | 5/5 · 5/5 |
| 15 min | 9.17% | 6.81% | 14/15 · 15/15 |
| 30 min | 8.59% | 6.98% | 28/30 · 30/30 |
| 60 min | 8.68–8.77% | 6.88–6.96% | 54/60 · 60/60 |

The five- and sixty-minute WAVs end during a sentence. Each range covers every prefix of that clipped sentence. Final-word annotation would narrow it. The 15- and 30-minute endpoints are unambiguous. Missing marker matches include recognition or phrase/timing mismatches and do not by themselves prove missing audio. For the 60-minute fixture, sampled process footprint peaked at 303.9 MB Small and 307.9 MB Turbo in a runner holding full tracks. Neither value establishes a physical live-capture or 8 GB memory requirement.

Local evidence: [corrected report](../Benchmarks/History/original-and-rescore-v2/comparison-v2.md), [full comparison](../Benchmarks/History/original-and-rescore-v2/comparison-v2.json), [original checksums](../Benchmarks/History/original-and-rescore-v2/original-checksums.json). Transfer the ignored evidence separately when moving machines.

## Corrected fixture and capture verification

The versioned suite has 73 fixtures across 79 mono 16 kHz PCM16 WAV files. All output hashes were checked against the manifest. Every endurance utterance ends inside its fixture and every marker begins at its recorded minute frame. Rebuilding with the source-body verification guard produced identical fixture records. The 20 paired B files also passed a lightweight frame-level RMS simulation. The native inference smoke exercised the Microarchitecture pair on both models.

| Model | Actual 6-second cap | Target centered on cap | Matched target centered at 4 s |
|---|---:|---|---|
| Small | Frame 96,000 | “F-microarchive” | “micro architecture” |
| Turbo compressed | Frame 96,000 | “microarchive” followed by “architecture” in the next segment | “micro-architecture” |

The exact whole-token scorer rejects all four spellings for the target “Microarchitecture.” The two controls retain a recognizable compound, while both true-cut transcripts introduce “microarchive.” One pair warrants testing the remaining nine with a separately defined orthographic-equivalence score. It does not establish a population-wide seam error rate. No rolling buffer or recognition policy was changed.

Both pause modes and early Stop use source-frame oracles. The fixture contains 255,209 frames, of which 101,618 fall in the paused interval. The ASR-eligible duration is 153,591 frames for both pause modes. The recording-pause fixture simulates retaining 153,591 recorded frames; the ASR-only pause simulates retaining all 255,209 recorded frames. Early Stop permits 63,529 frames. Those file-probe checks supplement hosted worker tests. The physical operator matrix remains open.

The isolated Release product is thin arm64, deployment target 14.2, SDK 27.3, verified with codesign --verify --strict. The first hosted run exposed eight assertions in one drift fixture that treated an entire straddling packet as pre-roll. Correcting its expected count to the host-time cutoff gave 57 passing tests in 4.524 seconds, including both new capture regressions. The 277 ms physical startup gap has no newly established cause.

Open the prepared capture app under DerivedData/Phase0B12-Validated only when ready for [operator acceptance](PHYSICAL_TRANSCRIPTION_VALIDATION.md). The standalone Benchmark Monitor in the same directory opens a local run folder and needs no runtime model. The archive, prepared suite and local test receipts are under Benchmarks/History.

## Real probe and handoff checks

Both local models completed the paired boundary/control and all three H fixtures in the sandboxed Release probe. All 10 results passed exposure or coverage validation, with zero scheduler drops. Both models had zero WER on the eligible pause/stop scripts and zero excluded-phrase hits. The correct source-frame counts were observed in every H run. Reopening the identical completed run preserved every attempt ID and result digest and started zero additional inference attempts. The on-disk combined report, exact smoke manifest, snapshots and checkpoint ledger remain local. [Observed comparison](../Benchmarks/History/acceptance-0b12/observed-comparison/comparison.md)

An additional isolated copy included Grok's uncommitted benchmark source and three test methods. The combined hosted XCTest suite passed **60/60** in 4.535 s. Grok's files remain outside the Codex commit. The six lightweight Python tests cover Unicode and edit distance, timed whole markers, actual cap exposure, eligible duration, stale-reference rejection and checkpoint recovery.

To reproduce the monitor comparison, build the signed probe granting a fresh common run parent, then run A-en-30s once in each of two new child directories with the same explicitly selected Small model. Use paced mode. Keep the monitor closed for the first run and point the standalone monitor at the second directory. Compare consumed frames, final text, drops, sampled backlog and final RTF. Use Scripts/measure-idle.c to sample the monitor PID and its exact executable path at one-second intervals for 30 seconds. A single paired run tests for a gross regression on this setup; energy and repeatability require a larger study.

The matched Small A-en-30s run consumed exactly 30.000 s with zero drops and identical output in both conditions (3 edits / 76 reference words). RTF was 1.001335 with the observer closed and 1.001744 with it open, a difference of about 12 ms over 30 s. The observer averaged 1.678% of one CPU core and 25.333 MB process footprint in a separate 30.005 s sample during the open condition. Peak one-second CPU was 25.301%, peak footprint 26.117 MB and measured disk writes were zero. These are one-pair results on this host. [Paired measurements](../Benchmarks/History/acceptance-0b12/monitor-ab.json)

The corrected [73-fixture manifest](../Benchmarks/History/suite-v2/suite.json) and the [completed progress ledger](../Benchmarks/History/acceptance-0b12/observed-run/ledger.json) are available locally. Physical validation remains the next milestone and requires operator consent.
