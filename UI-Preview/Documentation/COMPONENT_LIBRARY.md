# Component Library — Oats AI-Notepad UI Preview

Reusable SwiftUI primitives under `Sources/DesignSystem/Components/MEComponents.swift` and feature components ensure visual consistency across all 14 screens.

| Component | File | Purpose & Design Notes |
| --- | --- | --- |
| `MEBrandMark` | `MEComponents.swift` | Vector `Canvas` app emblem (editorial page lines + 3 acoustic wave bars); crisp at 16–48 pt |
| `METagPill` | `MEComponents.swift` | Capsule metadata token with optional SF Symbol, semantic tint & soft background |
| `MEShortcutBadge` | `MEComponents.swift` | Monospace keyboard shortcut badge (`⌘K`, `⌘N`, `Esc`) with hairline border |
| `MELocalStatusBadge` | `MEComponents.swift` | Discreet green-dot local processing indicator (`Local · <Model>`) with privacy tooltip |
| `MEPrimaryButton` | `MEComponents.swift` | Forest-sage primary button with subtle hover darkening and accessible white/dark ink contrast |
| `MESecondaryButton` | `MEComponents.swift` | Elevated neutral button with 1 pt hairline border and hover wash |
| `MEIconButton` | `MEComponents.swift` | 28×28 icon-only chrome button with hover/active tint, tooltip, and explicit `accessibilityLabel` |
| `MESegmentedTabs` | `MEComponents.swift` | Warm pill-style segmented switcher used in Completed Meeting (`Enhanced / My Notes / Compare / Transcript`) |
| `MECompactWaveform` | `MEComponents.swift` | Lightweight capsule bar visualizer respecting `accessibilityReduceMotion` |
| `MEEmptyStateView` | `MEComponents.swift` | Calm centered empty state with symbol, message, and optional single primary action |
| `MEAvatarChip` | `MEComponents.swift` | Circular initials chip drawn from the 6-tone editorial speaker palette |
| `EditorialMeetingRow` | `HomeView.swift` | Clean border-separated meeting row (title, star, folder pill, 1-line preview, metadata, overlapping avatars, context menu) |
| `RichNoteEditorView` | `RichNoteEditorView.swift` | Distraction-free note editor with collapsible contextual formatting bar and local undo/redo |
| `TranscriptEntryRow` | `LiveTranscriptPanelView.swift` | Editorial typeset transcript entry with inline speaker rename, channel/overlap/language pills, highlight wash, and citation highlight border |
| `FloatingMeetingPillView` | `FloatingMeetingPillView.swift` | Compact & expandable material pill covering all 7 lifecycle states |
| `MeetingDetectionBannerView` | `MeetingDetectionBannerView.swift` | Compact in-app notification banner covering all 5 detection/warning states |
