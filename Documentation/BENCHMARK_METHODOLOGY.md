# Transcription Benchmark Methodology

Oats AI-Notepad provides a provider-independent benchmark harness in [TranscriptionBenchmark.swift](../Sources/Transcription/TranscriptionBenchmark.swift) so all future local speech recognition engines (WhisperKit, FluidAudio/Parakeet, MLX Qwen3-ASR, whisper.cpp, Moonshine, and community providers) are evaluated on **identical local 16 kHz mono PCM16 audio fixtures** under reproducible conditions.

---

## 1. Epistemic & Reporting Rules

- **Never fabricate benchmark results.**
- Every report records the exact `providerID`, `modelID`, `fixtureID`, `category`, `HardwareProfile`, build configuration (`Release` required for real measurements), macOS version, and power/thermal state.
- Any metric that cannot be measured for a given fixture or provider (for example, `wordErrorRate` without a ground-truth transcript, `firstPartialLatencySeconds` on a batch-only provider, or `hallucinationsDuringSilenceCount` on a speech fixture) is left `nil` and listed explicitly in `pendingMetrics`.
- Synthetic mock-provider tests in XCTest validate **harness math and wiring only** — they are never reported as real speech recognition accuracy or speed.

---

## 2. Phase 0B.0 harness baseline and metric definitions (`TranscriptionBenchmarkReport`)

| Metric | Definition / Measurement Method | Current Status (Phase 0B.0) |
| --- | --- | --- |
| `modelLoadSeconds` | Wall time (`ProcessInfo.systemUptime`) to call `provider.loadModel(_:offlineOnly:)` from an unloaded state | Harness implemented; real model runs **pending Phase 0B.1** |
| `coldStartSeconds` | End-to-end wall time of the first inference pass immediately after `loadModel` | Harness implemented; **pending Phase 0B.1** |
| `warmStartSeconds` | End-to-end wall time of a second pass on the already-loaded model | Harness implemented; **pending Phase 0B.1** |
| `firstPartialLatencySeconds` | Wall time from session start to first `.partial` event (`nil` for batch-only engines) | Harness implemented; **pending Phase 0B.1** |
| `finalTranscriptLatencySeconds` | Wall time from session start to final committed transcript completion | Harness implemented; **pending Phase 0B.1** |
| `realTimeFactor` (RTF) | `processingSeconds / audioDurationSeconds` (lower is faster; `< 1.0` = faster than real time) | Harness implemented; **pending Phase 0B.1** |
| `averageCPUPercent` / `peakCPUPercent` | Process user + system CPU (`getrusage`) via `ResourceMonitor` across inference | Harness implemented; **pending Phase 0B.1** |
| `averageMemoryMB` / `peakMemoryMB` | Process `task_vm_info.phys_footprint` (decimal MB) via `ResourceMonitor` | Harness implemented; **pending Phase 0B.1** |
| `peakThermalState` | Highest `ProcessInfo.ThermalState` observed (`Nominal` → `Critical`) | Harness implemented; **pending Phase 0B.1** |
| `wordErrorRate` (WER) | Word-level Levenshtein edit distance / reference word count (`BenchmarkErrorRates.wordErrorRate`) | Harness implemented & unit-tested; **pending Phase 0B.1** |
| `characterErrorRate` (CER) | Character-level Levenshtein edit distance / reference character count (`BenchmarkErrorRates.characterErrorRate`) | Harness implemented & unit-tested; **pending Phase 0B.1** |
| `missingCoverageSeconds` | Audio duration lost to bounded backpressure or batch buffer eviction | Harness implemented; **pending Phase 0B.1** |
| `hallucinationsDuringSilenceCount` | Non-empty final segments emitted on zero-energy silence fixtures (`isSilenceFixture == true`) | Harness implemented & unit-tested; **pending Phase 0B.1** |
| `maxBacklogChunks` / `droppedChunks` | Peak queued audio backlog and dropped chunks during sustained submission | Harness implemented; **pending Phase 0B.1** |

---

The table records the 0B.0 harness baseline. Current 0B.1 measurements exercise the production scheduler and both source sessions in the signed offline development probe. See [the per-model results and scope](BENCHMARKS.md).

## 3. Target Evaluation Dataset Categories (`BenchmarkDatasetCategory`)

Real audio evaluation fixtures live locally outside Git (never commit private recordings or unlicensed audio datasets). Every candidate provider should be scored across all 11 categories:

1. **`english`** — General clear English speech.
2. **`indianEnglish`** — Indian English accents, pacing, and idioms.
3. **`hindi`** — Spoken Hindi (evaluating Devanagari and/or transliterated readability).
4. **`hinglish`** — Intra-sentence Hindi-English code-switching (e.g., engineering standups and product calls).
5. **`fastConversation`** — Rapid turn-taking and high words-per-minute speech.
6. **`backgroundNoise`** — Fan noise, keyboard typing, cafe/office ambient noise.
7. **`multipleSpeakers`** — Multi-participant remote mix on a single application audio stream.
8. **`overlappingSpeech`** — Concurrent microphone + application talk and remote cross-talk.
9. **`longMeeting`** — 30-minute and 60-minute endurance passes monitoring memory growth, thermal throttling, and backlog.
10. **`silence`** — Pure digital silence and quiet room tone to measure Whisper-family hallucination rates.
11. **`technicalVocabulary`** — API names, acronyms, proper nouns, and engineering terminology.

---

## 4. Standardized Hardware Benchmark Protocol (Phase 0B.1+)

1. Build in **Release (`-O`, arm64)** via `Scripts/check.sh build`.
2. Run the per-process network-denied benchmark from [OFFLINE_REQUIREMENTS.md](OFFLINE_REQUIREMENTS.md). Record AC vs. battery state, macOS version and hardware profile for each comparison.
3. Run each provider/model on the same fixture set in cold-start and warm-start modes, unloading models between runs so unified memory baselines match.
4. Record raw numbers in `Documentation/BENCHMARKS.md` alongside external `Scripts/measure-idle.c` / Instruments verification when measuring full-app active capture + transcription.
