# Information Architecture — Oats AI-Notepad UI Preview

## 1. Structural Spatial Model

MeetingEngine follows a calm, predictable three-column macOS workspace where **content receives the majority of screen space** and secondary context opens only when requested:

```text
┌───────────────────┬───────────────────────────────────────────┬──────────────────────────┐
│  LEFT SIDEBAR     │         CENTRAL WORKSPACE                 │  RIGHT CONTEXT PANEL     │
│  (~244 pt,        │         (Flexible; 740–860 pt centered)   │  (~352 pt, collapsible)  │
│   collapsible)    │                                           │                          │
│                   │  • Home (editorial chronological history) │  • Live / Full Transcript│
│  • Identity + New │  • All Meetings / Favorites / Folders     │  • Ask About This Meeting│
│  • Search (⌘K)    │  • Calendar Agenda                        │  • Hidden by default on  │
│  • Home           │  • Ask Across All Meetings                │    completed meetings    │
│  • All Meetings   │  • Active Meeting Editor + Recording Bar  │                          │
│  • Favorites      │  • Completed Meeting Document             │                          │
│  • Calendar       │    (Enhanced | My Notes | Compare | Tx)   │                          │
│  • Ask All        │                                           │                          │
│  • Folders (CRUD) │  Overlays (Transient):                    │                          │
│  • Recent         │  • Command Palette (⌘K)                   │                          │
│  • Local Status   │  • Meeting Detection Banner (top)         │                          │
│  • Settings (⌘,)  │  • Floating Controls Pill (bottom-right)  │                          │
└───────────────────┴───────────────────────────────────────────┴──────────────────────────┘
```

## 2. Navigation Hierarchy

1. **Primary Destinations (Sidebar Top):**
   - `Home`: Personal landing workspace — Today's date, quick actions, live recording banner (when active), upcoming meetings strip, and chronological history (`Today`, `Yesterday`, `Previous 7 days`, `Earlier this month`).
   - `All meetings`: Complete searchable archive across folders.
   - `Favorites`: Pinned reference meetings.
   - `Calendar`: Optional calm agenda with one-click meeting note prep.
   - `Ask all meetings`: Cross-meeting grounded Q&A.
2. **Knowledge Organization (Sidebar Middle):**
   - Expandable `Folders` (`Product`, `Engineering`, `Research`, `Interviews`, `Clients`, `Personal`) with live counts, inline `+` creation, rename, and safe delete (meetings remain preserved in All Meetings).
   - Expandable `Recently opened` list with active recording indicator.
3. **System & Local Controls (Sidebar Footer + Window Chrome):**
   - Discreet local model status pill (`Local · Whisper Large V3 Turbo Compressed`) clicking directly into **Settings → AI Models**.
   - `Settings (⌘,)` modal with 7 logical categories: General, Audio, Transcription, AI Models, Privacy, Advanced, About.
   - Isolated `MenuBarExtra` (`Oats AI-Notepad UI Preview`) for ambient control without cluttering the Dock or interfering with the production app.

## 3. Progressive Disclosure Boundaries

- **Always visible:** Title, meeting notes, subtle local status, compact recording actions (during active calls).
- **One click away:** Formatting bar (`Format`), Live Transcript drawer, Ask AI drawer, Compare split view, Audio Source selector popover, Participants popover.
- **Tucked into Preferences:** Model storage, offline import, hardware performance profile, audio retention, verbose diagnostics.
