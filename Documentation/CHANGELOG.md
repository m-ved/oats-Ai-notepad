# Changes

## 2026-12-27 · Rebrand to Oats AI-Notepad

Renamed user-facing product branding to **Oats AI-Notepad**. Application bundles are now `Oats AI-Notepad.app`, `Oats AI-Notepad UI Preview.app` and `Oats AI-Notepad Benchmark Monitor.app`. Bundle identifiers, Application Support paths, model folders, Xcode project names, schemes and the Swift module name `MeetingEngine` stay unchanged so existing recordings, models and permissions continue to work.

## 2026-12-26 · Phase 0B.1 local speech recognition

Added the pinned WhisperKit 1.2.0 adapter, verified local bundle and tokenizer resolution, explicit model loading, two source-aware windowed sessions sharing one model, bounded demand-driven delivery, and retained timestamped partial/final text. Added local transcript copy/export, optional per-session JSON, network-denied generated-speech benchmarking and regression tests for control flow, backlog, degradation and finalization. AUHAL capture and Core Audio process filtering retain their 0A.2 implementations.

## 2026-12-26 · Phase 0B.0 offline AI transcription architecture & open-source foundation

Established Oats AI-Notepad's open-source, 100% offline-first direction, recorded successful Phase 0A.2 physical AirPods Pro validation (`780f602`), and built the model-independent offline transcription architecture:
- Added `Sources/Transcription/` (9 files, 0 third-party dependencies, 0 bundled model weights):
  - `TranscriptionTypes.swift`: stream/speaker/language/capability/segment/word/result/error/discontinuity/chunk models.
  - `TranscriptionProvider.swift`: `TranscriptionProvider`, `TranscriptionSession`, `BatchTranscriptionEngine`, and `BatchTranscriptionSessionAdapter`.
  - `AudioChunkScheduler.swift`: `VoiceActivityDetector` boundary, `BoundedAudioChunkChannel` backpressure queues, and dual-stream `AudioChunkScheduler`.
  - `TranscriptTimeline.swift`: canonical timeline actor with partial replacement, final commitment, deduplication, retroactive revisions, overlaps, chronological order, and speaker confirmation.
  - `ModelRegistry.swift` & `ModelManager.swift`: Application Support model registry, provisional WhisperKit Core ML catalog (`.notInstalled`), safe offline local directory import (rejecting executables/scripts/escaping symlinks), CryptoKit SHA-256 integrity validation, missing/corrupted detection, safe deletion, and fail-closed offline download guard.
  - `HardwareProfile.swift` & `ResourceMonitor.swift`: `LIGHTWEIGHT` / `BALANCED` / `PERFORMANCE` profiles from measured physical memory and resource pressure (no chip branding) with manual override support.
  - `TranscriptionManager.swift`: provider registry, explicit model loading, concurrent dual-stream session orchestration, cancellation, cleanup, and graceful failure isolation so audio recording continues safely on model error.
  - `TranscriptionBenchmark.swift`: independent benchmark runner with Levenshtein WER/CER, RTF, cold/warm start, latency, resource sampling, silence hallucination counting, and honest `pendingMetrics`.
- Wired minimal opt-in `audioConsumer`/`boundaryConsumer` hooks in `AudioPipeline.swift` and `RecordingWorker.swift` (`nil` by default -> zero steady-state overhead).
- Added 7 comprehensive deterministic test suites in `Tests/TranscriptionArchitectureTests.swift` (using test-only streaming and batch mock providers, bringing hosted XCTest to 42/42 passing cases) and sanitized personal device names in `Tests/RouteNegotiationTests.swift`.
- Researched `argmaxinc/argmax-oss-swift` (WhisperKit) and `argmaxinc/whisperkit-coreml`, audited future provider licenses and repository open-source readiness, measured Phase 0B.0 Release idle CPU/RAM (0.757% / 41.88 MB), and authored 8 new architecture/provider/model/offline/license/readiness docs under `Documentation/`.

## 2026-12-26 · Phase 0A.2 Bluetooth compatibility and audio route stabilization

Diagnosed and fixed the physical AirPods Pro `-10868` (`kAudioUnitErr_FormatNotSupported`) startup failure and unnecessary Bluetooth route churn observed on `ce191cf`:
- Added a real-time safe C Input-Only `AUHAL` bridge (`AUHALInputBridge`) and atomic `ring_next_sequence` in `Sources/Ring/CaptureRing.{h,c}` (preallocated, page-faulted `AudioBufferList` + scratch buffers; zero allocations/locks in the audio callback).
- Added `Sources/Capture/RouteNegotiation.swift` and read-only HAL route/format inspection in `Sources/Capture/CaptureDevices.swift`: selects Input-Only `AUHAL` automatically whenever Bluetooth is present on selected input, default input, or default output (or for non-default inputs) — avoiding `AVAudioEngine`'s `CADefaultDeviceAggregate` 48→24 kHz format race and keeping AirPods in uninterrupted 48 kHz A2DP when using the MacBook microphone.
- Repaired `AVAudioEngine` startup for standard non-Bluetooth default routes (`prepare()` before format query, `.AVAudioEngineConfigurationChange` observation, post-start validation, bounded reconstruction on `-10868`, and automatic fallback to Input-Only `AUHAL`).
- Reordered `HardwareCapture.start` to start and validate the microphone first (5 s `CaptureRing` absorbs startup audio with zero drops), wait a bounded Bluetooth settle window when activating a Bluetooth microphone, and create/start the system process tap second on the settled format.
- Installed non-blocking HAL property listeners (`StreamFormat`, `NominalSampleRate`, `DeviceIsAlive`, `DefaultOutputDevice`) with bounded mid-session reconfiguration and monotonic sequence continuation across rate/channel transitions (`8–384 kHz`, `1–32 ch`).
- Added structured diagnostic logging (`os.Logger`, `events.json` `"audioDiagnostic"`, `session_metadata.json["audioDiagnostics"]`), translated Core Audio `OSStatus` failures into actionable user-facing messages, fixed post-settle output tracking in `SessionController`, and expanded XCTest from 25 to 35 passing cases.

## 2026-12-26 · Phase 0A.1 audio engine stabilization

Diagnosed and fixed startup frame loss and elevated active UI/archiving CPU discovered in the first live Chrome capture:
- Replaced the fixed 16-slot `CaptureRing` with a lock-free plane-major circular frame buffer + 2,048-entry packet descriptor ring (~5 s per stream) and added `ring_create_with_capacity`.
- Split `HardwareCapture` into two-phase `prepare` + `startRunning`, preparing both streams before starting either IO path and starting the microphone before the process tap.
- Separated `startupOffsetMS` and retained `preRollFrames`/`preRollMS` from actual `droppedFrames`, `discontinuities`, and `relativeDriftMS`; preserved per-stream drop counters across pause/resume.
- Isolated live waveforms (`LiveCaptureState`), live diagnostics (`LiveDiagnosticsState`), and elapsed time (`ElapsedClock`) from `SessionController` so steady recording no longer triggers `App`/`MenuBarExtra` `NSStatusItem` replicant redraws; replaced AppKit `ProgressView` meters in `SignalView` with vector bars.
- Optimized `AudioPipeline` (reusable scratch buffers, specialized division-free downmix loops), `SessionArchive` (direct UTF-8 packet JSON formatting, 16 KB / 0.5 s buffered writes with crash-safe flushing), `RecordingWorker` (25 ms drain cadence), and `SessionController.tick()` (`CaptureDevices.isInputAlive`).
- Added per-stream drop/gap readouts and a completed `SessionSummary` card + `session_metadata.json` summary block. Expanded hosted XCTest from 17 to 25 passing cases.

## 2026-12-26 · Phase 0A prototype

Added the arm64 Xcode app, active-process and microphone selection, independent bounded capture paths, host-time diagnostics, recording controls, native window and menu bar controls. Added opt-in recoverable WAV and JSON archives, synthetic tests, a leakage harness and an idle process sampler. Reduced idle telemetry frequency and isolated resource readout updates after measuring elevated idle CPU. STATE.md records the latest acceptance status and outstanding hardware work.

## 2026-12-26 · Research handover

Imported the 16-document research snapshot and milestone specifications at 20b919d.
