# Model Compatibility, Hardware Adaptation & WhisperKit Evaluation

This document records Oats AI-Notepad's provisional hardware adaptation profiles and the Phase 0B.0 technical evaluation of **WhisperKit** (`argmaxinc/argmax-oss-swift`) and **`argmaxinc/whisperkit-coreml`** as the first planned reference provider (Phase 0B.1).

**Epistemic note:** Package metadata, model identifiers, and sizes below are publicly documented upstream values verified during Phase 0B.0 research. On-device M2 Pro / M1 8 GB RTF, WER, CPU, and peak RSS numbers for WhisperKit models were unmeasured at Phase 0B.0. The Phase 0B.1 evidence appears below and in BENCHMARKS.md.

---

## 1. Hardware Adaptation Profiles (`HardwareProfile.swift`)

Oats AI-Notepad targets Apple Silicon Macs generally (M1 and newer, macOS 14.2+), including entry-level 8 GB unified memory machines. Profile selection uses **measured physical memory (`ProcessInfo.physicalMemory`), live memory pressure, thermal state, and Low Power Mode** — **never** hardcoded chip marketing names (`M1`/`M2`/`M3`/`M4`).

| Profile | Unified Memory | Max Concurrent Inferences | Conservative Model RAM Budget | Intended Models |
| --- | --- | ---: | ---: | --- |
| **`LIGHTWEIGHT`** | < 14 GB (e.g., 8 GB Macs) | 1 | ~1.2 GB | Whisper Tiny, Whisper Base, Whisper Small (compressed 216 MB), Moonshine Tiny/Base |
| **`BALANCED`** | 14–23 GB (e.g., 16 GB Macs) | 2 | ~2.8 GB | Whisper Small, Whisper Large V3 Turbo Compressed (632 MB), Parakeet 0.6B, Qwen3-ASR compact |
| **`PERFORMANCE`** | ≥ 24 GB (24–128 GB Macs) | 2 | ~6.0 GB | Whisper Large V3 Turbo Standard, higher-capacity multilingual models |

**Adaptive guardrails:**
- Under macOS `.warning` memory pressure, `BALANCED` conservatively steps recommendations down to `LIGHTWEIGHT` (and `maxConcurrentInferences` drops to `1`). Under `.critical` pressure, all profiles step down to `LIGHTWEIGHT`.
- Users will always be able to apply an explicit manual override (`manualProfileOverride`), and MeetingEngine **never** downloads or loads any model without explicit user selection.

---

## 2. WhisperKit First-Provider Research Findings (Phase 0B.1 Candidate)

### Upstream Package & Platform Compatibility

- **Official Swift Repository:** `https://github.com/argmaxinc/argmax-oss-swift` (supersedes/unifies legacy `argmaxinc/WhisperKit`, housing `WhisperKit`, `TTSKit`, and `SpeakerKit` plus umbrella product `ArgmaxOSS`).
- **Official Core ML Model Repository:** `https://huggingface.co/argmaxinc/whisperkit-coreml`.
- **Swift Package Manager:** Supports SPM integration (baseline `from: "0.9.0"`, newer unified releases `1.x` available via `argmax-oss-swift`). Oats AI-Notepad will import only the narrow **`WhisperKit`** library product (not `ArgmaxOSS` umbrella) inside a dedicated provider adapter so the core architecture stays completely independent.
- **macOS Deployment Target:** The pinned package supports macOS 13 or later, compatible with Oats AI-Notepad's `MACOSX_DEPLOYMENT_TARGET = 14.2` and `arm64`-only build.
- **Apple Silicon & Core ML:** Compiles Whisper's `MelSpectrogram.mlmodelc`, `AudioEncoder.mlmodelc`, and `TextDecoder.mlmodelc` to run natively on Core ML / Apple Neural Engine (ANE) + GPU/CPU.
- **License:** **MIT License** for both `argmax-oss-swift` / WhisperKit code and OpenAI Whisper model weights (permissive, compatible with open-source distribution with attribution).
- **Dependency footprint & transitive graph:** `argmax-oss-swift` vendors `swift-transformers` (`Hub` and `Tokenizers`) internally to avoid external SPM version conflicts. Exact binary size delta will be measured when added in Phase 0B.1.

### Offline Loading, Local Tokenizers & Network Request Risks

- **Known upstream pitfall (`#81`, `#339`, `#340`):** Even when a local `modelFolder` is provided, WhisperKit / vendored `swift-transformers` (`HubApi`) has historically attempted background HTTP requests to Hugging Face (`openai/whisper-*`) to resolve tokenizer files or verify manifests unless explicitly configured for offline local directories.
- **Mandatory Phase 0B.1 mitigation:**
  1. Store compiled `.mlmodelc` bundles AND local tokenizer assets (`config.json`, `tokenizer.json`, `tokenizer_config.json`) together inside `~/Library/Application Support/MeetingEngine/Models/whisperkit/<model-id>/`.
  2. Initialize `WhisperKitConfig` with explicit **`modelFolder`**, explicit **`tokenizerFolder`**, and **`download: false`**.
  3. Verify true zero-network operation in Phase 0B.1 by running with Wi-Fi/Ethernet physically disabled (and inspecting socket/network traces).

### Streaming vs. Chunked Behavior

- Whisper is architecturally an encoder-decoder model over 30-second Mel windows, **not** a frame-synchronous streaming transducer.
- WhisperKit provides chunked/windowed incremental decoding (`AudioStreamTranscriber` + `EnergyVAD` + confirmation window). Therefore, the future `WhisperKitProvider` will honestly report:
  - `supportsStreaming: true`
  - `streamingMode: .chunkedWindowed` (NOT `.nativeStreaming`)
  - `supportsBatch: true`, `supportsPartialResults: true`, `supportsFinalResults: true`, `supportsSegmentTimestamps: true`, `supportsOfflineInference: true` (after verifying air-gapped behavior).

### Evaluated Core ML Model Variants (`argmaxinc/whisperkit-coreml`)

| Official Model Identifier | Approx. Disk Size (Public) | Quantization / Format | Provisional Hardware Tier | English / Hindi / Hinglish Notes |
| --- | ---: | --- | --- | --- |
| `openai_whisper-tiny` | ~76.6 MB | Core ML FP16 | `LIGHTWEIGHT` (8 GB) | Fast smoke testing & basic English; weak Hindi/Hinglish *(unmeasured locally)* |
| `openai_whisper-base` | ~147 MB | Core ML FP16 | `LIGHTWEIGHT` (8 GB) | Lightweight English; limited Hindi/Hinglish accuracy *(unmeasured locally)* |
| `openai_whisper-small` *(and `small_216MB` compressed)* | ~487 MB *(~216 MB compressed)* | Core ML FP16 / compressed | `LIGHTWEIGHT` / `BALANCED` | Strong 8 GB multilingual candidate *(unmeasured locally)* |
| `openai_whisper-large-v3-v20240930_turbo_632MB` | ~632 MB | 4-bit compressed (outlier decomposition) | `BALANCED` (16 GB; stretch test on 8 GB) | Primary offline multilingual candidate for English, Indian English, Hindi, and Hinglish *(unmeasured locally)* |
| `openai_whisper-large-v3-v20240930_turbo` | ~1.62 GB | Core ML FP16 standard | `BALANCED` / `PERFORMANCE` (16–24 GB+) | Highest-fidelity Whisper Core ML baseline; heavy on 8 GB Macs *(unmeasured locally)* |

### Redistribution Policy

Although WhisperKit and Whisper weights are MIT-licensed, Oats AI-Notepad will **not** bundle multi-hundred-megabyte weights inside the app binary or Git repository. Users import local model folders offline or opt into explicit on-demand downloads in a later milestone.

## Phase 0B.1 supported asset revisions

The reference adapter links only the WhisperKit library from the official Argmax Swift package at 1.2.0 (revision `a2e6e622cb6d26dda8df9f3182bd72575432e655`). The package declares macOS 13 and Swift tools 5.10 in its base manifest. Oats AI-Notepad keeps its arm64 macOS 14.2 deployment target.

| Local variant | Bytes in verified compiled bundles | Tokenizer revision |
| --- | ---: | --- |
| openai_whisper-small | 486,483,230 | OpenAI whisper-small `973afd24965f72e36ca33b3055d56a652f456b4d` |
| openai_whisper-large-v3-v20240930_turbo_632MB | 645,664,997 | OpenAI whisper-large-v3-turbo `41f01f3fe87f28c78e2fbf8b568835947dd65ed9` |

The supplied model files matched upstream tree metadata at `0f63a7800b00dd0226abd051b906c246e1907482` (19 files for Small, 22 for Turbo). Both tokenizers matched their pinned upstream JSON files. The loader checks the bundle manifest and tokenizer digests before handing files to Core ML. The supported set is restricted to these reference assets for this milestone. The optional Turbo context-prefill bundle is verified as part of this conversion. Upstream 1.2.0 executes the mel, encoder and decoder components. Timings and transcript quality belong to BENCHMARKS.md. Use the measured hardware and test conditions there when selecting a model.
