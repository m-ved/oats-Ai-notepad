# Accessibility Guide — Oats AI-Notepad UI Preview

## 1. Visual Contrast & Dynamic Appearance
- Primary text (`#1C1B18` on `#FAF9F5` light; `#F2F0E8` on `#151513` dark) exceeds **14:1 (WCAG AAA)**.
- Secondary text (`#5E5B53` light; `#A9A59B` dark) exceeds **6.3:1 (WCAG AA+)**.
- Primary accent buttons (`#2E6B47` light with white ink; `#63AD7F` dark with `#0E1A12` ink) exceed **6.0:1**.
- AI-enhanced surfaces (`MEColors.aiSurface` + `MEColors.aiBorder`) never rely on color alone: they pair subtle surface tinting with explicit text labels (`Enhanced locally`, `Human-written`, `Local AI`) and SF Symbol icons.

## 2. Keyboard Navigation & Focus
- Full window-scoped shortcuts (`⌘N`, `⇧⌘N`, `⌘K`, `⌘F`, `⌘,`, `⌘B`, `⌘I`, `Escape`) with zero invasive system-wide hotkeys.
- `CommandPaletteView` auto-focuses the search field on appearance and supports `↑`, `↓`, `Return`, and `Escape` end-to-end without touching the mouse.
- `OnboardingView` supports `Escape` dismissal and clear Back / Continue / Skip actions.

## 3. VoiceOver & Semantic Labeling
- Every icon-only button uses `MEIconButton`, which enforces both `.help(...)` tooltip text and `.accessibilityLabel(...)`.
- Decorative artwork (`MEBrandMark`, `MECompactWaveform`) is marked `.accessibilityHidden(true)` so VoiceOver reads meaningful status text rather than raw canvas primitives.
- Zero emoji used as UI controls — strictly semantic SF Symbols paired with clear labels.

## 4. Reduce Motion
- `MEAnimations` checks `@Environment(\.accessibilityReduceMotion)` and disables animated transitions cleanly when enabled.
- `MECompactWaveform` switches from animated bars to calm static bars under Reduce Motion.

## 5. Responsive Sizing & Text Safety
- Window enforces minimum size `980 × 640 pt`, uses collapsible sidebar and right context panel so `1280 × 800` MacBook Air screens remain spacious and readable without horizontal clipping.
- Long meeting titles, long participant lists, and multi-language transcripts (English, Hindi Devanagari, Hinglish) wrap or truncate cleanly with `.lineLimit` and `.textSelection(.enabled)`.
