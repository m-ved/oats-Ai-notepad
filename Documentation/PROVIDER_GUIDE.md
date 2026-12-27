# Transcription Provider Contributor Guide

Oats AI-Notepad is designed so contributors can add a new offline speech recognition provider **without modifying the Core Audio capture engine, ring buffer, or audio pipeline**.

---

## 1. Required Protocols

All provider interfaces live in [TranscriptionProvider.swift](../Sources/Transcription/TranscriptionProvider.swift) and [TranscriptionTypes.swift](../Sources/Transcription/TranscriptionTypes.swift).

### `TranscriptionProvider`

Implement an actor or thread-safe class conforming to `TranscriptionProvider`:

- `id: String` — Stable lowercase identifier (e.g., `"whisperkit"`, `"fluidaudio-parakeet"`, `"whisper-cpp"`).
- `displayName: String` — Human-readable name.
- `capabilities: TranscriptionCapabilities` — Report **only** capabilities verified by tests on your provider.
  - Set `streamingMode` honestly:
    - `.nativeStreaming` for frame-synchronous streaming models (e.g., streaming RNN-T / transducer).
    - `.chunkedWindowed` for encoder-decoder models using sliding/VAD windows (e.g., WhisperKit, whisper.cpp).
    - `.none` for batch-only providers wrapped with `BatchTranscriptionSessionAdapter`.
- `loadedModelID: String?` — Currently resident model ID, or `nil` when unloaded.
- `discoverModels() async -> [TranscriptionModel]` — Return provider-specific model descriptors (never auto-downloading).
- `loadModel(_ model: TranscriptionModel, offlineOnly: Bool) async throws` — Load model strictly from `model.location`. When `offlineOnly == true`, **zero network requests** are permitted.
- `unloadModel() async` — Release model weights from unified memory immediately.
- `makeSession(configuration: TranscriptionConfiguration) async throws -> any TranscriptionSession` — Create an independent per-stream session (MeetingEngine creates separate sessions for `.microphone` and `.application`).
- `cleanup() async` — Release all sessions, buffers, and loaded weights.

### `TranscriptionSession`

For streaming or chunked-windowed providers, implement `TranscriptionSession`:

- `id: UUID`
- `configuration: TranscriptionConfiguration`
- `events: AsyncThrowingStream<TranscriptionEvent, Error>`
- `submit(_ chunk: AudioChunk) async throws` — Receives 16 kHz mono signed PCM16 chunks (`chunk.float32Samples()` provides normalized Float32 samples in `[-1, 1]`).
- `markDiscontinuity(_ reference: AudioDiscontinuityReference) async` — Notification of audio gaps, Bluetooth format transitions, pause boundaries, or backpressure drops.
- `finish() async throws -> TranscriptionResult` — Flush final output, emit remaining `.final` / `.revision` events, emit `.completed(result)`, and finish `events`.
- `cancel() async` — Abort work promptly and finish `events` with `TranscriptionError.cancelled`.

### Wrapping a Batch-Only Engine (`BatchTranscriptionSessionAdapter`)

If your engine transcribes accumulated audio windows rather than streaming partials, **do not fabricate fake streaming partials**. Instead:

1. Declare `supportsStreaming: false`, `streamingMode: .none`, `supportsBatch: true`, `supportsPartialResults: false`.
2. Conform a lightweight helper to `BatchTranscriptionEngine`:
   ```swift
   struct MyBatchEngine: BatchTranscriptionEngine {
       let providerID = "my-provider"
       func transcribeBatch(chunks: [AudioChunk],
                            discontinuities: [AudioDiscontinuityReference],
                            configuration: TranscriptionConfiguration) async throws -> [TranscriptionSegment] {
           // Concatenate chunks or process per discontinuity-delimited span,
           // returning finalized TranscriptionSegment values with preserved timestamps.
       }
   }
   ```
3. Return `BatchTranscriptionSessionAdapter(configuration: configuration, engine: MyBatchEngine())` from `makeSession(configuration:)`.

---

## 2. Minimal Executable Example

See the complete, tested, **test-only** reference implementations in [TranscriptionArchitectureTests.swift](../Tests/TranscriptionArchitectureTests.swift):
- `TestOnlyStreamingProvider` + `TestOnlyStreamingSession` (chunked partial/final/revision/cancellation example)
- `TestOnlyBatchProvider` + `TestOnlyBatchEngine` (batch adapter example)

**Important:** Test-only mock providers must stay inside `Tests/` and must **never** be exposed as real speech recognition in the production application target.

---

## 3. Contributor Checklist for New Providers

1. **Offline enforcement:** Verify `loadModel(..., offlineOnly: true)` and inference succeed with Wi-Fi / Ethernet completely disconnected (including tokenizer loading).
2. **Audio contract:** Accept 16 kHz mono PCM16 `AudioChunk`s; validate format and throw `TranscriptionError.invalidAudioFormat` on mismatch.
3. **Stream independence:** Do not share mutable decoder state between `.microphone` and `.application` sessions unless guarded and isolated per `configuration.sourceStream`.
4. **Honest speaker attribution:** Default every emitted segment to `.sourceStream(configuration.sourceStream)` or `.unknown`. Never fabricate personal speaker names.
5. **Memory stewardship:** Unload weights completely in `unloadModel()` and `cleanup()` so idle RSS stays minimal on 8 GB and 16 GB Macs.
6. **Licensing & assets:** Document code and weight licenses in [DEPENDENCY_LICENSES.md](DEPENDENCY_LICENSES.md). Never commit model weights into Git.
7. **Benchmark & tests:** Add deterministic unit tests and run [TranscriptionBenchmarkRunner](../Sources/Transcription/TranscriptionBenchmark.swift) on local fixtures before claiming performance or accuracy numbers.
