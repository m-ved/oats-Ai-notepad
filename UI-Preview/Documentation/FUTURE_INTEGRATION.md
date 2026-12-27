# Future Integration Plan — Bridging MeetingEngine-UI to Production MeetingEngine

This document defines the exact contract mapping, missing backend interfaces, isolation invariants, migration risks, and phased sequence for transferring this UI prototype into the production `MeetingEngine` repository in a future authorized milestone.

**Status:** Planning and contract mapping only. **Zero production files were modified during this UI prototype milestone.**

---

## 1. Architectural Rule: Preserve High-Frequency Observable Isolation

Production `MeetingEngine` achieved its `<10%` active CPU budget (verified at `8.64%` avg on M2 Pro with AirPods Pro) by **isolating high-frequency observables from `SessionController` and `MenuBarExtra`**:
- `LiveCaptureState` (8 Hz audio level/waveform updates)
- `LiveDiagnosticsState` (2 Hz drop/drift/pre-roll updates)
- `ElapsedClock` (1 Hz `wholeSeconds`)
- `ProcessTelemetry` (1 Hz / 5 s CPU/memory/thermal)
- `TranscriptWorkspace` (observed strictly by transcript pane — never by `MenuBarExtra` or root window chrome)

**Critical Integration Requirement:** When transferring `MeetingEngine-UI` views into production, **do NOT bind `RootWorkspaceView` or `MenuBarExtra` to a single monolithic store that receives 8 Hz waveform or decoder updates.** Split `WorkspaceStore` into discrete observable adapters matching the production stores below so `MenuBarExtra` and the sidebar remain at **0 invalidations/s** during steady recording.

---

## 2. Component-to-Production Interface Mapping

| UI Prototype Component / Protocol | Production Component (Read-Only Inventory) | Required Data Contracts & Bindings |
| --- | --- | --- |
| `RecordingSessionPresenting` / `ActiveMeetingView` bottom recording bar / `FloatingMeetingPillView` | `SessionController` (`Sources/Control/SessionController.swift`), `LiveCaptureState`, `ElapsedClock` (`Sources/Control/Performance.swift`) | Map `SessionPhase` (`idle`, `checkingPermissions`, `preparing`, `ready`, `recording`, `paused`, `interrupted`, `recovering`, `stopping`, `completed`, `failed`) → `RecordingLifecyclePhase`. Bind elapsed readout strictly to `session.clock` (`ElapsedClock`) and compact waveform strictly to `session.live` (`LiveCaptureState`). Keep explicit consent gating before `session.start()`. |
| Audio Source Popover / Settings → Audio | `CaptureDevices` (`Sources/Capture/CaptureDevices.swift`), `SessionController.inputs`, `SessionController.applications`, `input`, `process` | Populate microphone picker from `CaptureDevices.inputs()` (`InputChoice`) and application audio picker from `CaptureDevices.applications()` (`AppChoice`). Preserve explicit single-process PID selection and `refresh()`. |
| `TranscriptStreamPresenting` / `LiveTranscriptPanelView` | `TranscriptWorkspace` (`Sources/UI/TranscriptWorkspace.swift`) & `TranscriptTimeline` (`Sources/Transcription/TranscriptTimeline.swift`) | Map `TranscriptionSegment` (`id`, `sourceStream`, `startTime`, `endTime`, `text`, `isFinal`, `speakerAttribution`, `speakerDisplayName`, `discontinuityReferences`) → `TranscriptEntry`. Wire inline speaker rename to `TranscriptTimeline.confirmSpeaker(segmentIDs:speakerID:displayName:)`. |
| `ModelCatalogPresenting` / `ModelManagerView` / Settings → AI Models | `ModelRegistry`, `ModelManager` (`Sources/Transcription/ModelRegistry.swift`, `ModelManager.swift`), `LocalWhisperModels` (`Sources/Providers/LocalWhisperModels.swift`), `TranscriptWorkspace` (`chooseFolder`, `selectFolder`, `load`, `cancelLoading`, `unload`) | Bind model list to `ModelRegistry.allModels()` + `LocalWhisperModels.discover(in:)`. Wire "Import local folder…" to `NSOpenPanel` → `ModelManager.importLocalModel(from:descriptor:)` with SHA-256 verification and safe bundle checks. Keep `load`/`unload` strictly explicit and user-initiated. |
| Settings → Advanced (Performance Profile & Hardware Summary) | `HardwareProfile`, `ResourceMonitor` (`Sources/Transcription/HardwareProfile.swift`), `ProcessTelemetry` | Map `HardwareProfileTier` (`LIGHTWEIGHT`, `BALANCED`, `PERFORMANCE`) ↔ `ModelPerformanceTier`, bind `HardwareProfile.detect(...)` with `manualOverride`, and surface `LiveDiagnosticsState` / `SessionSummary` under progressive disclosure in Advanced Diagnostics. |
| `MenuBarPreviewView` | `MeetingEngineApp.MenuBarExtra` (`Sources/UI/MeetingEngineApp.swift`) | Observe ONLY discrete `SessionController.phase` (never `LiveCaptureState` or `TranscriptWorkspace`) to prevent `NSStatusItem _updateReplicants` CPU regressions. |

---

## 3. Existing Production Interfaces vs. Missing Future Interfaces

### Already Available in Production (`MeetingEngine/`)
- Dual-stream Core Audio capture (`AUHAL` + `AVAudioEngine` + `CATapDescription`) with Bluetooth route stabilization and zero-drop 5 s ring.
- Pluggable `TranscriptionProvider` / `TranscriptionManager` / `WhisperKitProvider` / `TranscriptTimeline` / `TranscriptWorkspace`.
- Local `ModelRegistry`, `ModelManager` (offline import + SHA-256), `LocalWhisperModels`, and `HardwareProfile`.
- Recoverable per-session WAV + JSON archive (`SessionArchive`).

### Missing Future Interfaces Required Before Full UI Transfer
1. **Local Meeting & Note Persistence Store (`MeetingLibraryStore` — SQLite / GRDB + FTS5):**
   - Persists meeting metadata, folders, favorites, user-written notes (with undo history), transcript segments, speaker renames, highlights, and enhanced summaries locally under Application Support.
2. **Local Note Enhancement Engine (Phase 0G):**
   - Offline summarization/synthesis service (e.g., local MLX Swift LLM respecting 16 GB mutual-exclusion RAM choreography) producing structured `EnhancedNotesDocument` with verifiable `TranscriptCitation` segment IDs.
3. **Local Search & Cross-Meeting Chat Index (Phase 2):**
   - Local FTS5 + optional local embedding retrieval powering `CommandPaletteView` and `MeetingChatView` ("Ask across all meetings") strictly offline.
4. **Optional Local Calendar & Meeting Detection Adapter (Phase 0F):**
   - Strictly opt-in `EventKit` read-only agenda provider and passive active-call hint detector feeding `CalendarWorkspaceView` and `MeetingDetectionBannerView` without automatic capture start.
5. **Markdown / Plain-Text Export Service:**
   - Local `NSSavePanel` export of user notes, enhanced notes, and transcripts.

---

## 4. Migration Risks & Mitigations

| Risk | Impact | Mitigation |
| --- | --- | --- |
| **Regressing active CPU (`<10%` target)** | Binding waveforms or live transcripts onto root `SessionController` triggers 8 Hz `MenuBarExtra` redraws | Keep `LiveCaptureState`, `ElapsedClock`, `LiveDiagnosticsState`, and `TranscriptWorkspace` as separate `@ObservedObject` leaves on compact subviews only |
| **Breaking explicit consent & single-app PID scope** | Hiding consent or source pickers could cause silent taps or unexpected capture | Surface explicit consent confirmation and selected microphone/application pill before starting live capture |
| **Memory contention on 8 GB Macs** | Running local enhancement LLM while WhisperKit is still resident causes swap thrashing | Enforce `TranscriptWorkspace.unload()` before loading any post-meeting local enhancement model |
| **Data loss on crash during active note editing** | Unsaved edits in SwiftUI `TextEditor` lost if app exits | Autosave debounced note drafts to local SQLite/file archive alongside `SessionArchive` journaling |

---

## 5. Recommended Integration Sequence

1. **Stage 1 (Design System & Shell):** Move `Sources/DesignSystem/` tokens/components into production and restyle the existing capture window + transcript pane while keeping `SessionController` and `TranscriptWorkspace` observables untouched. Verify `<10%` active CPU and `<2%` idle CPU via `measure-idle.c`.
2. **Stage 2 (Local Model Manager & Settings):** Connect `ModelManagerView` and `SettingsView` to `ModelRegistry`, `ModelManager`, `LocalWhisperModels`, and `HardwareProfile`.
3. **Stage 3 (Meeting Library & Editor Persistence):** Introduce local SQLite persistence backing `HomeView`, `SidebarView`, `Folders`, `ActiveMeetingView`, `CompletedMeetingView`, and `CommandPaletteView` (`⌘K`).
4. **Stage 4 (Optional Local Enhancement, Calendar & Meeting Suggestions):** Connect Phase 0F/0G/2 local services to `EnhancedNotesDocument`, `MeetingChatView`, `CalendarWorkspaceView`, and `MeetingDetectionBannerView`.
