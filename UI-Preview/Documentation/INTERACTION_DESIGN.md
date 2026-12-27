# Interaction Design — Oats AI-Notepad UI Preview

## 1. Motion & Timing Principles (`MEAnimations.swift`)
- **Short and intentional:** `0.14 s easeOut` for micro-states (tabs, hover, formatting strip, pill expand) and `0.20 s easeInOut` for structural panel collapse/expansion (sidebar, right inspector).
- **Zero decorative noise:** No bouncy springs, no shimmering skeleton gradients, no pulsing ambient backgrounds, and no 60 fps redraw loops.
- **Low-power simulation cadence:** The preview recording timer ticks at **1 Hz** (with `0.15 s` tolerance) rather than high-frequency frame loops so preview CPU stays minimal even while active.
- **Reduce Motion first-class:** Every animated transition checks `@Environment(\.accessibilityReduceMotion)` and disables animation cleanly; `MECompactWaveform` renders calm static bars when Reduce Motion is enabled.

## 2. Hover & Progressive Affordances
- **Editorial meeting rows:** Hairline divider softly fades on hover while a warm neutral fill (`MEColors.subtleSurface`) frames the row; right-click opens native context menu (Open, Favorite, Move to folder, Delete).
- **Transcript rows:** Highlight and Rename Speaker icon buttons appear cleanly on hover without cluttering reading density; clicking a speaker name opens a focused inline rename sheet.
- **Note formatting:** Hidden behind a single compact `Format` toggle pill until the user wants headings, checklists, bold, italic, or links.
- **Citation traceability:** Hovering an enhanced bullet citation pill previews the spoken quote; clicking it opens the transcript drawer, scrolls directly to the timestamped segment, and outlines it in `MEColors.accent`.

## 3. Keyboard Shortcuts (Window-Scoped Only — Zero Global Hotkeys)
- `⌘N` — Create a new blank note
- `⇧⌘N` — Start a new simulated meeting note
- `⌘K` — Open/toggle Command Palette
- `⌘F` — Focus search via Command Palette
- `⌘,` — Open Preferences
- `⌘B` / `⌘I` — Insert bold / italic formatting markers in active note
- `↑` / `↓` / `↩` — Navigate and activate Command Palette items
- `Escape` — Dismiss Command Palette or Onboarding modal

## 4. Safe Destructive Flows
Deleting a meeting, deleting a folder, removing a local AI model, or simulating local data deletion all require an explicit macOS `.confirmationDialog` explaining exact impact (e.g., deleting a folder never deletes the meetings inside it).
