# Offline AI Transcription Architecture (Phase 0B.0)

Oats AI-Notepad is an open-source, offline-first, native Swift/SwiftUI macOS application for Apple Silicon (M1 and newer, macOS 14.2+). Phase 0B.0 establishes a **model-independent offline speech recognition architecture** cleanly decoupled from the verified Phase 0A dual-channel audio capture engine.

No individual AI framework (such as WhisperKit, FluidAudio, MLX Swift, whisper.cpp, or Moonshine) is a mandatory dependency of the core capture or transcription layers.

---

## 1. Subsystem Boundaries

```text
┌────────────────────────────────────────────────────────────────────────────┐
│ 1. AUDIO CAPTURE (Sources/Ring/, Sources/Capture/)                         │
│    • Input-Only AUHAL + Repaired AVAudioEngine (Microphone)                │
│    • Core Audio Process Tap + Private Aggregate (Application Audio)        │
│    • Lock-free 5 s SPSC CaptureRing + AUHALInputBridge (ZERO AI work)      │
└─────────────────────────────┬──────────────────────────────────────────────┘
                              │ Serial Processing Worker (RecordingWorker, 25 ms)
                              ▼
┌────────────────────────────────────────────────────────────────────────────┐
│ 2. AUDIO PREPROCESSING & STORAGE (Sources/Pipeline/)                       │
│    • Independent downmix + AVAudioConverter -> 16 kHz mono signed PCM16    │
│    • Source host time & sample time preserved; discontinuity flags emitted │
│    • Optional WAV + JSON journaling (SessionArchive)                       │
└──────────────┬────────────────────────────────────────┬────────────────────┘
               │ (WAV/JSON Archive — always protected)  │ Optional non-blocking hook
               ▼                                        ▼
        Local Disk Archive            ┌──────────────────────────────────────┐
                                      │ 3. AUDIO DISTRIBUTION & VAD BOUNDARY │
                                      │    (AudioChunkScheduler,             │
                                      │     BoundedAudioChunkChannel,        │
                                      │     VoiceActivityDetector)           │
                                      │    • Independent per-stream buffers  │
                                      │    • Bounded memory + explicit drops │
                                      └─────────────────┬────────────────────┘
                                                        │ AsyncStream<AudioChunk>
                                                        ▼
┌────────────────────────────────────────────────────────────────────────────┐
│ 4. SPEECH RECOGNITION LAYER (Sources/Transcription/)                       │
│    • TranscriptionManager (actor)                                          │
│    • Pluggable TranscriptionProvider / TranscriptionSession protocols      │
│    • BatchTranscriptionSessionAdapter (honest batch-only adapter)          │
│    • ModelRegistry + ModelManager (local-only / SHA-256 verified)          │
│    • HardwareProfile + ResourceMonitor (8 GB / 16 GB / 24 GB+ adaptation)  │
└─────────────────────────────┬──────────────────────────────────────────────┘
                              │ AsyncThrowingStream<TranscriptionEvent>
                              ▼
┌────────────────────────────────────────────────────────────────────────────┐
│ 5. TRANSCRIPT MANAGEMENT & FUTURE ATTRIBUTION (TranscriptTimeline)         │
│    • Partial replacement, final commitment, retroactive revisions          │
│    • Overlapping dual streams, chronological sort, deduplication           │
│    • Explicit separation: Microphone vs Application vs Unknown vs Confirmed│
└────────────────────────────────────────────────────────────────────────────┘
```

### Strict Layer Separation

| Boundary | Owned By | Key Guarantees |
| --- | --- | --- |
| **Audio capture** | `CaptureRing`, `CaptureDevices`, `RouteNegotiation`, `HardwareCapture` | Real-time callbacks strictly bounded and lock-free; zero AI inference, zero allocations, zero transcription coupling. |
| **Audio preprocessing** | `AudioPipeline` | Produces independent 16 kHz mono signed PCM16 streams, retains original Core Audio host/sample timestamps, and invokes `audioConsumer` / `boundaryConsumer` strictly on the serial worker. |
| **Voice activity detection** | `VoiceActivityDetector` (`EnergyVoiceActivityDetector` default) | Clean protocol boundary so future local VAD models (e.g., Silero VAD) plug in without modifying capture or ASR providers. |
| **Speech recognition** | `TranscriptionProvider`, `TranscriptionSession`, `TranscriptionManager` | Model-independent Swift protocols and actors using `AsyncThrowingStream` / `AsyncStream`. |
| **Transcript management** | `TranscriptTimeline` | Canonical meeting timeline supporting partial replacement, final commitment, retroactive revisions, overlapping streams, deduplication, and discontinuity references. |
| **Speaker attribution** | `SpeakerAttribution` (`sourceStream`, `unknown`, `confirmed`) | Never conflates a microphone or application mix with a single person; never fabricates speaker names. |
| **Model management** | `ModelRegistry`, `ModelManager` | Local-first metadata registry, offline directory import, executable-code rejection, SHA-256 verification, outside Git under Application Support. |
| **User interface & telemetry** | `SessionController`, `LiveCaptureState`, `LiveDiagnosticsState`, `ElapsedClock`, `ProcessTelemetry` | High-frequency readouts remain isolated from root `App`/`MenuBarExtra` state; idle footprint unaffected when transcription is inactive. |
| **Persistent storage** | `SessionArchive` (audio/diagnostics), `ModelRegistry` (`registry.json`) | Private `0700`/`0600` local ownership; zero cloud transmission or telemetry. |

---

## 2. Audio Pipeline Integration & Failure Isolation

1. **Zero overhead when inactive:** `AudioPipeline.audioConsumer` and `RecordingWorker.chunkScheduler` default to `nil`. When no transcription session is active, recording runs the exact Phase 0A.2 path with zero extra allocations or tasks.
2. **Non-blocking bounded distribution:** When attached, `AudioChunkScheduler.ingest(...)` accumulates 16 kHz mono PCM16 frames per stream independently (`microphone` and `application` are never merged and never assumed to start simultaneously) into immutable `AudioChunk` values carrying monotonic session-relative timestamps alongside verbatim `sourceHostTime` and `sourceSampleTime`.
3. **Explicit backpressure:** Each stream feeds a `BoundedAudioChunkChannel` (default 32 chunks per stream). If inference falls behind, enqueueing **never blocks** the serial audio worker: the oldest chunk is evicted, `droppedChunks` and `lostCoverageSeconds` increment, and a `backpressureDrop` `AudioDiscontinuityReference` is attached to the next delivered chunk.
4. **Pause, resume, and discontinuities:** `AudioPipeline` discontinuity flags (`formatChange`, `sequenceGap`, `sampleTimeGap`, `hostTimeGap`) and `boundary(_:)` pause events flush partial chunks and emit explicit `AudioDiscontinuityReference` records into both the provider session and `TranscriptTimeline`.
5. **Graceful model failure recovery:** Every provider session runs in isolated Swift concurrency tasks inside `TranscriptionManager`. If a provider throws or crashes during decoding, `TranscriptionManager` records the error on that stream, transitions to `.degraded`, cleans up the failed task, and **allows audio recording and WAV archival to continue uninterrupted**.

---

## 3. Core Data Model (`Sources/Transcription/TranscriptionTypes.swift`)

- **`AudioChunk`:** `sequence`, `sourceStream`, `sampleRate` (16 kHz), `channelCount` (1), `pcm16Data`, `frameCount`, `startTimeSeconds`, `durationSeconds`, `sourceHostTime`, `sourceSampleTime`, `discontinuities`, `rmsLevel`, `isSilence`, plus `float32Samples()` conversion helper.
- **`TranscriptionSegment`:** `id`, `meetingID`, `sourceStream`, `startTime`, `endTime`, `sourceHostTime`, `text`, `confidence`, `detectedLanguage`, `isFinal`, `revision`, `speakerAttribution`, `speakerID`, `speakerDisplayName`, `words`, `providerID`, `modelID`, `discontinuityReferences`.
- **`TranscriptionCapabilities`:** Explicitly declares all 12 verified capability flags (`supportsStreaming`, `streamingMode`, `supportsBatch`, `supportsPartialResults`, `supportsFinalResults`, `supportsWordTimestamps`, `supportsSegmentTimestamps`, `supportsLanguageDetection`, `supportsMultipleLanguages`, `supportsConfigurableDecoding`, `supportsCancellation`, `supportsOfflineInference`), defaulting to `unverifiedDefault` (all `false`) so providers never claim unverified features.

---

## 4. Provider roadmap

| Priority | Provider | Target Runtime | Typical Strengths |
| --- | --- | --- | --- |
| **Phase 0B.1 reference implementation** | **WhisperKit** (`argmax-oss-swift`) | Swift + Core ML (ANE) | Multilingual (English, Hindi, Hinglish), MIT license, mature Core ML models |
| Planned | **NVIDIA Parakeet** via **FluidAudio** | Swift + Core ML (ANE) | Very fast, high-accuracy English/European TDT with sharp timestamps |
| Planned | **Qwen3-ASR** via **MLX Swift** | Swift + MLX (Metal) | Apache-2.0 multilingual ASR on Apple Silicon |
| Planned | **whisper.cpp** | C/C++ + Metal / Core ML | Battle-tested quantized GGUF/GGML models, broad community support |
| Planned | **Moonshine** | Local runtime | Ultra-lightweight low-latency English/streaming models for 8 GB Macs |
| Planned | **Community providers** | Any conforming Swift adapter | Conforms to `TranscriptionProvider` without changing capture code |


## Current windowing, December 28, 2026

This replaces the six-second windows described in the next section. Results are in [Phase 1A.2](PHASE_1A2_RESULTS.md) and [the latency benchmark](LIVE_LATENCY_BENCHMARK.md).

- A window ends at a pause of 0.5 s once it holds speech and is 6 s long, when the sound stops altogether, or at 12 s. At 12 s it is cut at the quietest 0.2 s of its second half, and the audio after the cut opens the next window. Every sample is decoded in exactly one final window.
- Loudness does not decide what is recognized. Everything above −80 dB goes to the model. A pause is anything below 1.5 times the quietest level of the last ten seconds, limited to 0.001–0.005. Until December 28, 2026 audio under three times that level was discarded, which lost most quiet speech. See [quiet speech recovery](QUIET_SPEECH_RECOVERY.md).
- Quiet windows are made louder for the model only, to an RMS of 0.05, at most 30 times.
- The last second of a window is not read a second time, and a phrase repeated six times or more in a row is kept once.
- After silence, the 0.3 s before the first sound is included.
- The provisional text refreshes at a pause and after every 2 s of speech, or more slowly if decoding is slow, so previews use at most about a quarter of one stream's time.
- The transcript view looks for new text every 0.25 s.

## Phase 0B.1 windowed decoding

Recording uses 250 ms PCM16 chunks and a per-source 48-chunk buffer. Consumers pull on demand. A single loaded provider serves two independent utterance assemblers. Source timestamps anchor every decoded span. The energy gate skips leading silence; an uninterrupted utterance can produce a provisional decode after two seconds, followed by a final at the silence boundary or window cap. The final replaces the provisional by stable ID. Consecutive final windows have separate time ranges. Pause, sequence gaps and capture termination flush pending speech. Actual latency depends on inference and queue depth. The UI samples a changing timeline without observing it from the app or menu bar. See STATE.md for benchmark results and remaining quality checks.
