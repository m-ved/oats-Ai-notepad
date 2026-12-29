# Oats AI-Notepad roadmap

Oats AI-Notepad is an **open-source, fully offline-first** native Swift/SwiftUI macOS assistant for Apple Silicon (M1+, including 8 GB models, macOS 14.2+). All core functionality runs locally without mandatory internet access, accounts, API keys, subscriptions, telemetry, cloud inference, Python, or Ollama.

## Current development preview

The integrated workspace, local note recovery, optional speaker labels and quiet-speech updates are included. See [Phase 1A.2](Documentation/PHASE_1A2_RESULTS.md) for measured results. The next reliability priority is recovery from sustained decoder overload. Physical capture validation and lower-memory testing remain open.

## Earlier planning snapshot

The table below records the original plan. Refer to the README for current capabilities.

| Milestone | Dependency | Acceptance | Progress |
| --- | --- | --- | --- |
| Research 1 and 2 | Local static study and independent design | Preserved evidence, design alternatives and unknowns | Snapshot imported at `20b919d` |
| 0A / 0A.1 / 0A.2 audio foundation | Research and public capture APIs | Native arm64 app, separate streams, opt-in archives, zero-drop 5 s ring, isolated UI (<10% active CPU), Bluetooth/AUHAL route stability, reproducible tests (35 cases) | Core verified on AirPods Pro M2 Pro (`780f602`); extended hardware matrix & ~277 ms BT startup discontinuity check ongoing |
| **0B.0 offline transcription architecture** | Verified 0A.2 capture | Model-independent provider/session protocols, batch adapter, bounded audio chunk distribution, `TranscriptTimeline`, offline `ModelRegistry`/`ModelManager` (SHA-256 + safe local import), `HardwareProfile`/`ResourceMonitor`, `TranscriptionBenchmark`, WhisperKit/license/open-source docs, deterministic tests (42 cases total) | Implemented at 41a5b05 |
| 0B.1 WhisperKit reference provider | 0B.0 architecture + approval | Optional `argmax-oss-swift` (`WhisperKit`) provider adapter, verified air-gapped local model + tokenizer loading (`download: false`), real M2 Pro & 8 GB benchmarks (English, Indian English, Hindi, Hinglish, silence) | Authorized; see STATE.md for measured outcomes |
| 0B.1.1 baseline integrity | Grok audit and REA research 16–25 | Archive both models' 5/15/30/60-minute paced fixtures and reconstruct the reference from actual samples | Historical runs completed, corrected results in Documentation/PHASE_0B12_RESULTS.md |
| 0B.1.2 capture reliability and observability | Independent capture and fixture audit | Worker-owned failure teardown, pre-roll accounting, verified decoder cuts, local progress and checkpoint recovery | Implementation and acceptance in STATE.md. Physical dual-source operator matrix remains open |
| 0B.2 alternative ASR benchmarks | 0B.1 baseline | Compare Parakeet/FluidAudio, Qwen3-ASR 0.6B/1.7B, whisper.cpp and Moonshine on identical local fixtures | Pending authorization |
| 0B.3 production model manager | Provider benchmarks | Explicit downloads/import, removal, storage, recommendations and local benchmarking | Pending |
| 0B.4 production live transcript | Validated models and timings | Accessible live editing, stable revisions and long-session usability | Pending |
| 0C channel attribution | 0B and validated separate tracks | Attribute local/remote speech cleanly, quantify speaker bleed, suppress acoustic duplication | Pending |
| 0D diarization | Validated speech segments | Session-only local clustering (zero persistent biometrics), overlap handling, correction/DER measurements | Pending |
| 0E speaker naming | 0D and consented local signals | Confidence-based suggestions, explicit confirmation, unknown fallback, retroactive edits | Pending |
| 0F meeting detection | Stable capture lifecycle | Suggestions from authorized local signals and explicit user start | Pending |
| 0G local note enhancement | Timestamped transcripts | Grounded offline summaries, decisions, actions, and follow-up drafts | Pending |
| 1 open-source desktop product | Validated offline foundations + license selection | Library, editor, local search, onboarding, model settings, public open-source release (after `OPEN_SOURCE_READINESS.md` checklist) | Pending |
| 2 local meeting intelligence | Searchable local history | Cited retrieval within/across meetings and inspectable transcript evidence | Pending |
| 3 open-source distribution | Stable offline product and owner-selected license | Release engineering, reproducible distribution, contribution process and optimization | Pending |
